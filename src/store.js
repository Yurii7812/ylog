'use strict';
// ylog のファイル形式（仕様 3 章）を扱う。Electron に依存しない、ふつうの Node のコード。
// 画面（Electron・あとで Android など）からは、この関数だけを使う。

const fs = require('fs');
const path = require('path');

const PAGE_RE = /^(\d{4}-\d{2}-\d{2})\.md$/;
const GROUP_RE = /^(\d{8}-\d{6})\.md$/;
const LINK_RE = /(!?)\[([^\]\n]*)\]\(([^)\s]*)\)/g;
const ID_RE = /^(\d+)\/(\d{1,2}):(\d{2})(?::(\d{2}))?$/;

// ---------- 時刻・日付 ----------

const pad = (n, w = 2) => String(n).padStart(w, '0');
const ymd = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const hms = (d) => `${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`;
const stamp = (d) => `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${hms(d)}`;

function tzOffset(d) {
  const m = -d.getTimezoneOffset();
  const s = m >= 0 ? '+' : '-';
  const a = Math.abs(m);
  return `${s}${pad(Math.floor(a / 60))}:${pad(a % 60)}`;
}
const isoLocal = (d) => `${ymd(d)}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}${tzOffset(d)}`;

function secs(t) { return (+t.slice(0, 2)) * 3600 + (+t.slice(2, 4)) * 60 + (+t.slice(4, 6)); }
function fromSecs(s) {
  s = ((s % 86400) + 86400) % 86400;
  return pad(Math.floor(s / 3600)) + pad(Math.floor(s / 60) % 60) + pad(s % 60);
}
const colon = (t) => `${t.slice(0, 2)}:${t.slice(2, 4)}:${t.slice(4, 6)}`;

function addDays(date, n) {
  const [y, m, d] = date.split('-').map(Number);
  const x = new Date(y, m - 1, d + n);
  return ymd(x);
}

// ---------- YAML（この形式で使う、単純な key: value だけ） ----------

function splitFront(text) {
  const t = text.replace(/\r\n/g, '\n');
  if (t.startsWith('---\n')) {
    const end = t.indexOf('\n---\n', 4);
    const end2 = t.endsWith('\n---') ? t.length - 4 : -1;
    const e = end >= 0 ? end : end2;
    if (e >= 0) {
      const yaml = t.slice(4, e);
      const body = t.slice(e + 5);
      return { yaml, body };
    }
  }
  return { yaml: null, body: t };
}
function parseYaml(y) {
  const out = [];
  for (const line of (y || '').split('\n')) {
    const m = line.match(/^([A-Za-z_][\w-]*):\s?(.*)$/);
    out.push(m ? { key: m[1], value: m[2] } : { raw: line });
  }
  return out;
}
function yget(items, k) { const x = items.find((i) => i.key === k); return x ? x.value : undefined; }
function yset(items, k, v) {
  const x = items.find((i) => i.key === k);
  if (x) x.value = v; else items.push({ key: k, value: v });
}
function yamlText(items) { return items.map((i) => (i.raw !== undefined ? i.raw : `${i.key}: ${i.value}`)).join('\n'); }

// ---------- 日記ファイル ----------

function parsePage(text) {
  const { yaml, body } = splitFront(text);
  const meta = parseYaml(yaml);
  const chunks = [];
  let cur = [];
  for (const line of body.split('\n')) {
    if (line.trim() === '') { if (cur.length) { chunks.push(cur); cur = []; } } else cur.push(line);
  }
  if (cur.length) chunks.push(cur);
  const blocks = chunks.map((lines) => {
    const h = lines[0].match(/^### (\d{6})\s*$/);
    if (h) {
      return { type: 'bubble', time: h[1], text: lines.slice(1).map((l) => l.replace(/ {2,}$/, '')).join('\n') };
    }
    if (lines.length === 1 && lines[0].trim() === '---') return { type: 'big' };
    if (lines.length === 1 && lines[0].trim() === '-') return { type: 'small' };
    return { type: 'raw', text: lines.join('\n') };
  });
  // 0時すぎ: 時刻が前の吹き出しより戻ったところから翌日
  let day = 0; let prev = -1;
  for (const b of blocks) {
    if (b.type !== 'bubble') continue;
    const s = secs(b.time);
    if (prev >= 0 && s < prev) day++;
    b.day = day; prev = s;
  }
  return { meta, blocks };
}

function cleanText(text) {
  // 吹き出しの中に空行は入れない（連続する改行は1つに）
  return String(text).replace(/\r\n/g, '\n').split('\n').map((l) => l.replace(/\s+$/, ''))
    .filter((l) => l !== '').join('\n');
}

function serializePage(page) {
  const out = ['---', yamlText(page.meta), '---', ''];
  const parts = page.blocks.map((b) => {
    if (b.type === 'bubble') {
      const lines = cleanText(b.text).split('\n').filter((l) => l !== '');
      return [`### ${b.time}`, ...lines.map((l, i) => (i < lines.length - 1 ? l + '  ' : l))].join('\n');
    }
    if (b.type === 'big') return '---';
    if (b.type === 'small') return '-';
    return b.text;
  });
  return out.join('\n') + '\n' + parts.join('\n\n') + (parts.length ? '\n' : '');
}

// ---------- グループファイル ----------

function parseLinks(s) {
  const r = [];
  let m; LINK_RE.lastIndex = 0;
  while ((m = LINK_RE.exec(s))) r.push({ image: !!m[1], label: m[2], target: m[3], index: m.index, length: m[0].length });
  return r;
}

function parseGroupLine(raw) {
  const m = raw.match(/^\s*[-*+]\s(.*)$/);
  if (!m) {
    if (raw.trim() === '') return { kind: 'blank', raw };
    return { kind: 'item', keyword: raw.trim(), refs: [], raw };
  }
  const body = m[1];
  const links = parseLinks(body);
  const onlyLink = links.length === 1 && body.trim() === body.slice(links[0].index, links[0].index + links[0].length);
  if (onlyLink && GROUP_RE.test(links[0].target)) {
    return { kind: 'child', file: links[0].target, name: links[0].label, raw };
  }
  let keyword = body;
  const refs = [];
  for (const l of links.slice().reverse()) {
    const t = parseTarget(l.target);
    if (t && !l.image) {
      refs.unshift({ label: l.label, file: t.file, time: t.time });
      keyword = keyword.slice(0, l.index) + keyword.slice(l.index + l.length);
    }
  }
  return { kind: 'item', keyword: keyword.replace(/\s+/g, ' ').trim(), refs, raw };
}

function groupLineText(line) {
  if (line.kind === 'child') return `- [${line.name}](${line.file})`;
  if (line.kind === 'blank') return '';
  const parts = [];
  if (line.keyword) parts.push(line.keyword);
  for (const r of line.refs) parts.push(`[${r.label}](${r.file}#${r.time})`);
  return '- ' + parts.join(' ');
}

function parseGroup(text, file) {
  const { yaml, body } = splitFront(text);
  const meta = parseYaml(yaml);
  const lines = body.split('\n');
  while (lines.length && lines[lines.length - 1].trim() === '') lines.pop();
  // 先頭の空行と `# 名前` は、アプリが管理する（表示しない）
  let i = 0;
  while (i < lines.length && lines[i].trim() === '') i++;
  if (i < lines.length && /^# /.test(lines[i])) { i++; while (i < lines.length && lines[i].trim() === '') i++; }
  const items = lines.slice(i).map(parseGroupLine);
  return { file, meta, name: yget(meta, 'name') || '', created: yget(meta, 'created') || '', type: yget(meta, 'type'), lines: items };
}

function serializeGroup(g) {
  yset(g.meta, 'name', g.name);
  const out = ['---', yamlText(g.meta), '---', '', `# ${g.name}`, ''];
  const body = g.lines.map((l) => (l.raw !== undefined && !l.dirty ? l.raw : groupLineText(l)));
  return out.join('\n') + '\n' + (body.length ? body.join('\n') + '\n' : '');
}

// ---------- リンク ----------

// `#231240` / `2026-12-20.md#231240` → {file|null, time}
function parseTarget(target) {
  let m = target.match(/^#(\d{6})$/);
  if (m) return { file: null, time: m[1] };
  m = target.match(/^(\d{4}-\d{2}-\d{2}\.md)#(\d{6})$/);
  if (m) return { file: m[1], time: m[2] };
  return null;
}
function linkTarget(fromDate, toDate, time) {
  return fromDate === toDate ? `#${time}` : `${toDate}.md#${time}`;
}

function nameEscape(s) { return String(s).replace(/[\[\]\n]/g, ' ').trim(); }

// ---------- ストア ----------

function createStore(dir, opts = {}) {
  const now = opts.now || (() => new Date());
  const cache = new Map(); // file -> {mtimeMs, size, data}

  const p = (f) => path.join(dir, f);

  function readCached(file, parse) {
    let st;
    try { st = fs.statSync(p(file)); } catch { cache.delete(file); return null; }
    const c = cache.get(file);
    if (c && c.mtimeMs === st.mtimeMs && c.size === st.size) return c.data;
    const data = parse(fs.readFileSync(p(file), 'utf8'), file);
    cache.set(file, { mtimeMs: st.mtimeMs, size: st.size, data });
    return data;
  }
  function clone(x) { return JSON.parse(JSON.stringify(x)); }

  function writeAtomic(file, text) {
    const tmp = p(`.${file}.${process.pid}.${Date.now()}.tmp`);
    fs.writeFileSync(tmp, text);
    fs.renameSync(tmp, p(file));
    cache.delete(file);
  }

  function files() { try { return fs.readdirSync(dir); } catch { return []; } }

  // ---- ページ ----
  function listPages() { return files().map((f) => (f.match(PAGE_RE) || [])[1]).filter(Boolean).sort(); }
  function pageNumber(date) { const i = listPages().indexOf(date); return i < 0 ? null : i + 1; }
  function readPage(date) {
    const d = readCached(`${date}.md`, (t) => parsePage(t));
    return d ? clone(d) : null;
  }
  function writePage(date, page) { writeAtomic(`${date}.md`, serializePage(page)); }
  function newPage(date) {
    const d = now();
    return { meta: [{ key: 'timezone', value: tzOffset(d) }, { key: 'created', value: isoLocal(d) }], blocks: [] };
  }
  function latestPage() { const ps = listPages(); return ps.length ? ps[ps.length - 1] : null; }

  // 変更は、いつも読み直して → 変えて → 書き戻す
  function modifyPage(date, fn) {
    const page = readPage(date);
    if (!page) throw new Error(`ページがない: ${date}`);
    const r = fn(page);
    writePage(date, page);
    return r;
  }

  function uniqueTime(page, t) {
    const used = new Set(page.blocks.filter((b) => b.type === 'bubble').map((b) => b.time));
    let s = secs(t);
    let x = t;
    for (let i = 0; i < 86400 && used.has(x); i++) x = fromSecs(++s);
    return x;
  }

  function ensureLatest() {
    let date = latestPage();
    if (!date) { date = ymd(now()); writePage(date, newPage(date)); }
    return date;
  }

  // 書く: いつも最新のページの一番下
  function appendBubble(text) {
    const date = ensureLatest();
    const time = modifyPage(date, (page) => {
      const t = uniqueTime(page, hms(now()));
      page.blocks.push({ type: 'bubble', time: t, text: cleanText(text) });
      return t;
    });
    return { date, time };
  }

  // Ctrl+K / Ctrl+L
  function addSeparator(kind) {
    const today = ymd(now());
    let date = latestPage();
    if (kind === 'big' && date && date < today) {
      writePage(today, newPage(today));
      return { date: today, created: true };
    }
    if (!date) { date = today; writePage(date, newPage(date)); return { date, created: true }; }
    const added = modifyPage(date, (page) => {
      const last = page.blocks[page.blocks.length - 1];
      if (!last) return false;
      if (last.type === kind) return false;
      page.blocks.push({ type: kind });
      return true;
    });
    return { date, added };
  }

  function findIndex(page, time) { return page.blocks.findIndex((b) => b.type === 'bubble' && b.time === time); }

  function editBubble(date, time, text) {
    return modifyPage(date, (page) => {
      const i = findIndex(page, time);
      if (i < 0) throw new Error('吹き出しがない');
      page.blocks[i].text = cleanText(text);
    });
  }
  function deleteBubble(date, time) {
    return modifyPage(date, (page) => {
      const i = findIndex(page, time);
      if (i >= 0) page.blocks.splice(i, 1);
    });
  }
  function deleteBlockAt(date, index, type) {
    return modifyPage(date, (page) => {
      if (page.blocks[index] && page.blocks[index].type === type) page.blocks.splice(index, 1);
    });
  }
  function getBubble(date, time) {
    const page = readPage(date);
    if (!page) return null;
    const b = page.blocks.find((x) => x.type === 'bubble' && x.time === time);
    return b ? { date, time, text: b.text, day: b.day } : null;
  }

  // ---- ID ----
  function idLabel(date, time) {
    const n = pageNumber(date);
    return n ? `${n}/${colon(time)}` : null;
  }
  // `1/23:11:12` / `1/23:11` → 候補の一覧 [{date,time,label}]
  function resolveId(label) {
    const m = String(label).trim().match(ID_RE);
    if (!m) return [];
    const ps = listPages();
    const date = ps[+m[1] - 1];
    if (!date) return [];
    const page = readPage(date);
    const hh = pad(+m[2]);
    const prefix = hh + m[3] + (m[4] || '');
    return page.blocks.filter((b) => b.type === 'bubble' && b.time.startsWith(prefix))
      .map((b) => ({ date, time: b.time, label: `${+m[1]}/${colon(b.time)}` }));
  }
  function linkFor(fromDate, toDate, time, label) {
    return `[${label || idLabel(toDate, time)}](${linkTarget(fromDate, toDate, time)})`;
  }

  // ---- 添付 ----
  function uniqueStampName(ext) {
    const d = now();
    let t = d.getTime();
    for (;;) {
      const name = `${stamp(new Date(t))}${ext}`;
      if (!fs.existsSync(p(name))) return name;
      t += 1000;
    }
  }
  function saveAttachment({ srcPath, data, name }) {
    const orig = name || (srcPath ? path.basename(srcPath) : 'file');
    let ext = path.extname(orig).toLowerCase();
    if (!/^\.[a-z0-9]{1,8}$/.test(ext)) ext = '';
    const file = uniqueStampName(ext);
    if (srcPath) fs.copyFileSync(srcPath, p(file)); else fs.writeFileSync(p(file), Buffer.from(data));
    const image = /^\.(png|jpe?g|gif|webp|bmp|svg|avif)$/.test(ext);
    return { file, image, name: orig, md: image ? `![](${file})` : `[${nameEscape(orig) || file}](${file})` };
  }

  // ---- 旧グループ（読むだけ。インデックスへ移すときに使う） ----
  function listGroupFiles() { return files().filter((f) => GROUP_RE.test(f)).sort(); }
  function readGroup(file) {
    const g = readCached(file, (t, f) => parseGroup(t, f));
    return g ? clone(g) : null;
  }
  function listGroups() {
    return listGroupFiles().map(readGroup).filter((g) => g && g.type === 'group');
  }
  function childrenOf(g) { return g.lines.filter((l) => l.kind === 'child').map((l) => l.file); }
  // 一覧の木: どこからも指されていないものが上の階層
  function groupTree(all) {
    const map = new Map(all.map((g) => [g.file, g]));
    const pointed = new Set();
    for (const g of all) for (const c of childrenOf(g)) if (map.has(c) && c !== g.file) pointed.add(c);
    const build = (g, seen) => ({
      file: g.file, name: g.name,
      children: childrenOf(g).filter((c) => map.has(c) && !seen.has(c)).map((c) => build(map.get(c), new Set([...seen, c]))),
    });
    const roots = all.filter((g) => !pointed.has(g.file));
    if (!roots.length && all.length) roots.push(all[0]);
    return roots.map((g) => build(g, new Set([g.file])));
  }

  // グループ → インデックスの項目（グループ名はトピックに。子のグループは 親/子）。
  // 元のファイルは消さずに old-groups/ へ移す
  function migrateGroups() {
    const groups = listGroups();
    if (!groups.length) return { groups: 0, items: 0 };
    const paths = new Map();
    const walk = (nodes, prefix) => {
      for (const n of nodes) {
        const pth = normTopic((prefix ? prefix + '/' : '') + String(n.name).replace(/\//g, '／'));
        if (!paths.has(n.file)) paths.set(n.file, pth);
        walk(n.children, pth);
      }
    };
    walk(groupTree(groups), '');
    const add = [];
    for (const g of groups) {
      let base = Date.parse(g.created);
      if (!Number.isFinite(base)) base = fs.statSync(p(g.file)).mtimeMs;
      let k = 0;
      for (const l of g.lines) {
        if (l.kind !== 'item') continue;
        const text = (l.raw !== undefined ? l.raw.replace(/^\s*[-*+]\s/, '') : groupLineText(l).replace(/^- /, '')).trim();
        if (!text) continue;
        add.push({ t: base + 1000 * k++, topic: paths.get(g.file) || normTopic(g.name), text });
      }
    }
    add.sort((a, b) => a.t - b.t);
    if (add.length) {
      modifyIndex((ix) => {
        for (const a of add) ix.items.push({ id: freeId(ix, a.t), topic: a.topic, text: cleanText(a.text) });
      });
    }
    const old = p('old-groups');
    fs.mkdirSync(old, { recursive: true });
    for (const f of listGroupFiles()) {
      let dest = path.join(old, f);
      for (let i = 2; fs.existsSync(dest); i++) dest = path.join(old, f.replace(/\.md$/, `-${i}.md`));
      fs.renameSync(p(f), dest);
      cache.delete(f);
    }
    return { groups: groups.length, items: add.length };
  }

  // ---- インデックス（index.md・ひとつだけ） ----
  function readIndex() {
    const d = readCached(INDEX_FILE, (t) => parseIndex(t));
    return d ? clone(d) : { meta: [{ key: 'type', value: 'index' }], pre: '', items: [] };
  }
  function writeIndex(ix) { writeAtomic(INDEX_FILE, serializeIndex(ix)); }
  function modifyIndex(fn) { const ix = readIndex(); const r = fn(ix); writeIndex(ix); return r; }
  function freeId(ix, t) {
    const used = new Set(ix.items.map((i) => i.id));
    for (;;) { const id = stamp(new Date(t)); if (!used.has(id)) return id; t += 1000; }
  }
  function findItem(ix, id) {
    const it = ix.items.find((x) => x.id === id);
    if (!it) throw new Error('項目がない');
    return it;
  }
  const refKey = (r) => `${r.date}#${r.time}`;
  function refLink(r) {
    const label = idLabel(r.date, r.time) || `${r.date} ${colon(r.time)}`;
    return `[${label}](${r.date}.md#${r.time})`;
  }
  // 文の後ろにリンクを足す（もうあるものは足さない）
  function appendRefs(text, refs) {
    const have = new Set(refsOf(text).map(refKey));
    const add = [];
    for (const r of refs) { const k = refKey(r); if (!have.has(k)) { have.add(k); add.push(refLink(r)); } }
    if (!add.length) return text;
    return text ? `${text} ${add.join(' ')}` : add.join(' ');
  }

  function addItem({ text = '', topic = '', refs = [] } = {}) {
    const body = appendRefs(cleanText(text).trim(), refs);
    if (!body) throw new Error('空の項目は作れない');
    return modifyIndex((ix) => {
      const id = freeId(ix, now().getTime());
      ix.items.push({ id, topic: normTopic(topic), text: body });
      return id;
    });
  }
  function addRefs(id, refs) {
    modifyIndex((ix) => { const it = findItem(ix, id); it.text = appendRefs(it.text, refs); });
  }
  function editItem(id, text) {
    const t = cleanText(text).trim();
    if (!t) throw new Error('空にはできない（消すときは右クリック）');
    modifyIndex((ix) => { findItem(ix, id).text = t; });
  }
  function deleteItems(ids) {
    const set = new Set(ids);
    modifyIndex((ix) => { ix.items = ix.items.filter((i) => !set.has(i.id)); });
  }
  function setTopic(ids, topic) {
    const t = normTopic(topic);
    const set = new Set(ids);
    modifyIndex((ix) => { for (const it of ix.items) if (set.has(it.id)) it.topic = t; });
  }

  const under = (t, pth) => t === pth || t.startsWith(pth + '/');
  // トピックの一覧（階層の順・同じ階層は名前順）。count は下を含む数、direct はじかに付いている数
  function topics() {
    const ix = readIndex();
    const all = new Set();
    for (const it of ix.items) {
      if (!it.topic) continue;
      const parts = it.topic.split('/');
      for (let i = 1; i <= parts.length; i++) all.add(parts.slice(0, i).join('/'));
    }
    const list = [...all].sort(topicCompare);
    return list.map((pth) => ({
      path: pth,
      count: ix.items.filter((it) => under(it.topic, pth)).length,
      direct: ix.items.filter((it) => it.topic === pth).length,
      hasChildren: list.some((x) => x.startsWith(pth + '/')),
    }));
  }
  // 名前を変える・別の親へ移す・統合する（同じ名前があれば一緒になる）。下のトピックもついてくる
  function renameTopic(from, to) {
    from = normTopic(from); to = normTopic(to);
    if (!from || !to) throw new Error('名前が空');
    if (from === to) return;
    if (to.startsWith(from + '/')) throw new Error('自分の下には移せない');
    modifyIndex((ix) => {
      for (const it of ix.items) if (under(it.topic, from)) it.topic = to + it.topic.slice(from.length);
    });
  }
  // 削除: そのトピックの段だけ抜く（じかに付いていた項目は一つ上へ、下のトピックは一つ上がる）
  function deleteTopic(pth) {
    pth = normTopic(pth);
    const parent = pth.includes('/') ? pth.slice(0, pth.lastIndexOf('/')) : '';
    modifyIndex((ix) => {
      for (const it of ix.items) {
        if (!under(it.topic, pth)) continue;
        it.topic = normTopic(parent + it.topic.slice(pth.length));
      }
    });
  }
  function topicExists(pth) { pth = normTopic(pth); return topics().some((t) => t.path === pth); }

  // どの吹き出しが、いくつの項目から指されているか
  function classified() {
    const c = {};
    for (const it of readIndex().items) for (const r of refsOf(it.text)) c[refKey(r)] = (c[refKey(r)] || 0) + 1;
    return c;
  }
  function indexView() {
    const ix = readIndex();
    const infos = {};
    for (const it of ix.items) {
      for (const l of parseLinks(it.text)) if (!infos[l.target]) infos[l.target] = linkInfo(null, l.target);
    }
    return { items: ix.items, links: infos };
  }

  // ---- あとで整理（later.md） ----
  function readLater() {
    const d = readCached(LATER_FILE, (t) => refsOf(splitFront(t).body));
    return d ? clone(d) : [];
  }
  function writeLater(list) {
    const seen = new Set();
    const xs = list.filter((r) => { const k = refKey(r); if (seen.has(k)) return false; seen.add(k); return true; })
      .sort((a, b) => (refKey(a) < refKey(b) ? -1 : refKey(a) > refKey(b) ? 1 : 0));
    writeAtomic(LATER_FILE, `---\ntype: later\n---\n\n${xs.map((r) => `- ${refLink(r)}`).join('\n')}${xs.length ? '\n' : ''}`);
  }
  function setLater(refs, on) {
    const keys = new Set(refs.map(refKey));
    const cur = readLater().filter((r) => !keys.has(refKey(r)));
    writeLater(on ? cur.concat(refs.map((r) => ({ date: r.date, time: r.time }))) : cur);
  }
  function clearLater() { writeLater([]); }
  function marks() {
    return { later: readLater().map(refKey), classified: classified() };
  }

  // 吹き出しの集まり → 日付ごとの表示
  function sectionsFor(refs) {
    const by = new Map();
    for (const r of refs) { if (!by.has(r.date)) by.set(r.date, new Set()); by.get(r.date).add(r.time); }
    const out = [];
    for (const date of [...by.keys()].sort()) {
      const v = pageView(date);
      if (!v) continue;
      const set = by.get(date);
      const blocks = v.blocks.filter((b) => b.type === 'bubble' && set.has(b.time));
      if (blocks.length) out.push({ date, number: v.number, blocks, links: v.links });
    }
    return out;
  }
  function laterView() { return sectionsFor(readLater()); }
  function refsView(refs) { return sectionsFor(refs || []); }

  // ---- 連なり（吹き出しの先頭のリンク＝続き） ----
  function pageData(date) { return readCached(`${date}.md`, (t) => parsePage(t)); }
  function threadOf(date, time) {
    const adj = new Map();
    const link = (a, b) => {
      if (!adj.has(a)) adj.set(a, new Set());
      if (!adj.has(b)) adj.set(b, new Set());
      adj.get(a).add(b); adj.get(b).add(a);
    };
    for (const d of listPages()) {
      const pg = pageData(d);
      if (!pg) continue;
      for (const b of pg.blocks) {
        if (b.type !== 'bubble') continue;
        for (const r of replyTargets(d, b.text)) link(`${d}#${b.time}`, refKey(r));
      }
    }
    const start = `${date}#${time}`;
    const seen = new Set([start]);
    const st = [start];
    while (st.length) for (const n of adj.get(st.pop()) || []) if (!seen.has(n)) { seen.add(n); st.push(n); }
    return [...seen].map((k) => ({ date: k.slice(0, 10), time: k.slice(11) }));
  }
  function threadView(date, time) { return sectionsFor(threadOf(date, time)); }

  // ---- 表示用 ----
  function bubbleText(text) {
    // 画面で見える文字（リンクは文字だけ）
    return text.replace(LINK_RE, (_, img, label, target) => (img ? '' : label)).replace(/\s+/g, ' ').trim();
  }
  function snippet(text, n = 30) {
    let t = String(text);
    while (LEAD_RE.test(t)) t = t.replace(LEAD_RE, '');   // 先頭の引用は除く
    const s = bubbleText(t);
    return s.length > n ? s.slice(0, n) + '…' : s;
  }
  // 吹き出しの中のリンクの、指す先の情報
  function linkInfo(fromFile, target) {
    const t = parseTarget(target);
    if (t) {
      const date = t.file ? t.file.slice(0, 10) : (fromFile ? fromFile.slice(0, 10) : null);
      if (!date) return { kind: 'bubble', exists: false };
      const b = getBubble(date, t.time);
      return { kind: 'bubble', date, time: t.time, exists: !!b, snippet: b ? snippet(b.text) : '' };
    }
    if (GROUP_RE.test(target)) {
      const g = readGroup(target);
      return { kind: 'group', file: target, exists: !!g, name: g ? g.name : '' };
    }
    if (/^[\w.-]+$/.test(target) && !target.startsWith('.')) {
      return { kind: 'file', file: target, exists: fs.existsSync(p(target)) };
    }
    return { kind: 'url', href: target };
  }

  function pageView(date) {
    const page = readPage(date);
    if (!page) return null;
    const infos = {};
    page.blocks.forEach((b, i) => {
      b.index = i;
      if (b.type !== 'bubble') return;
      b.id = idLabel(date, b.time);
      for (const l of parseLinks(b.text)) {
        if (!infos[l.target]) infos[l.target] = linkInfo(`${date}.md`, l.target);
      }
    });
    return { date, number: pageNumber(date), blocks: page.blocks, links: infos };
  }


  // ---- 検索 ----
  function parseQuery(q) {
    const r = { words: [], not: [], in: null, topic: null, date: null };
    const re = /(-?)"([^"]*)"|(\S+)/g;
    let m;
    while ((m = re.exec(q))) {
      if (m[2] !== undefined) { if (!m[2]) continue; (m[1] ? r.not : r.words).push(m[2].toLowerCase()); continue; }
      const w = m[3];
      let x;
      if ((x = w.match(/^in:(index|text)$/i))) r.in = x[1].toLowerCase();
      else if ((x = w.match(/^topic:(.+)$/i))) r.topic = normTopic(x[1]);
      else if ((x = w.match(/^date:(\d{4}-\d{2}(?:-\d{2})?)(?:\.\.(\d{4}-\d{2}(?:-\d{2})?))?$/i))) r.date = [x[1], x[2] || null];
      else if (w.startsWith('-') && w.length > 1) r.not.push(w.slice(1).toLowerCase());
      else r.words.push(w.toLowerCase());
    }
    return r;
  }
  function dateOk(date, range) {
    if (!range) return true;
    const [a, b] = range;
    if (!b) return date.startsWith(a);
    const lo = a.length === 7 ? a + '-01' : a;
    const hi = b.length === 7 ? b + '-31' : b;
    return date >= lo && date <= hi;
  }
  function textOk(s, q) {
    const t = s.toLowerCase();
    return q.words.every((w) => t.includes(w)) && !q.not.some((w) => t.includes(w));
  }
  function search(query) {
    const q = parseQuery(query);
    const empty = !q.words.length && !q.not.length && !q.topic && !q.date;
    if (!String(query).trim() || (empty && !q.in)) return { items: [], blocks: [], words: [] };
    const out = { items: [], blocks: [], words: q.words };
    const items = readIndex().items;
    const topicHit = (t) => q.topic && (under(t, q.topic) || t.split('/').some((s) => s.includes(q.topic)));
    if (q.in !== 'text' && (q.words.length || q.not.length || q.topic)) {
      for (const it of items.slice().reverse()) {
        if (q.topic && !topicHit(it.topic)) continue;
        if (textOk(`${bubbleText(it.text)} ${it.topic}`, q)) out.items.push({ id: it.id, topic: it.topic, text: it.text });
      }
    }
    if (q.in === 'index') return out;
    let allowed = null;
    if (q.topic) {
      allowed = new Set();
      for (const it of items) if (topicHit(it.topic)) for (const r of refsOf(it.text)) allowed.add(refKey(r));
    }
    const pages = listPages().filter((d) => dateOk(d, q.date)).reverse();
    for (const date of pages) {
      const v = pageView(date);
      // ブロック（大区切りの間）に分ける
      const blocks = [];
      let cur = [];
      for (const b of v.blocks) {
        if (b.type === 'big') { if (cur.length) blocks.push(cur); cur = []; } else cur.push(b);
      }
      if (cur.length) blocks.push(cur);
      for (const blk of blocks.reverse()) {
        const hits = blk.filter((b) => b.type === 'bubble'
          && (!allowed || allowed.has(`${date}#${b.time}`))
          && textOk(bubbleText(b.text), q));
        if (hits.length) out.blocks.push({ date, blocks: blk, hits: hits.map((b) => b.time), links: v.links });
      }
    }
    return out;
  }

  function isOwnFile(f) { return PAGE_RE.test(f) || GROUP_RE.test(f) || f === INDEX_FILE || f === LATER_FILE; }

  return {
    dir, listPages, pageNumber, readPage, latestPage, pageView, appendBubble, addSeparator,
    editBubble, deleteBubble, deleteBlockAt, getBubble, idLabel, resolveId, linkFor, saveAttachment,
    listGroups, migrateGroups,
    readIndex, indexView, addItem, addRefs, editItem, deleteItems, setTopic, topics, renameTopic, deleteTopic, topicExists,
    classified, readLater, setLater, clearLater, marks, laterView, refsView, threadOf, threadView,
    search, parseQuery, snippet, bubbleText, linkInfo, isOwnFile, today: () => ymd(now()),
  };
}

// ---------- インデックスのファイル ----------

const INDEX_FILE = 'index.md';
const LATER_FILE = 'later.md';
const ITEM_RE = /^### (\d{8}-\d{6})(?:\s+·\s+(.*?))?\s*$/;

// トピック: `/` で階層。前後の空白・空の段は取る。` · ` は見出しの区切りなので使わない
function normTopic(s) {
  return String(s || '').replace(/[\r\n]+/g, ' ').replace(/·/g, '・')
    .split('/').map((x) => x.replace(/\s+/g, ' ').trim()).filter(Boolean).join('/');
}
function topicCompare(a, b) {
  const A = a.split('/'); const B = b.split('/');
  for (let i = 0; i < Math.min(A.length, B.length); i++) {
    const c = A[i].localeCompare(B[i], 'ja');
    if (c) return c;
  }
  return A.length - B.length;
}

function parseIndex(text) {
  const { yaml, body } = splitFront(text);
  const meta = yaml === null ? [{ key: 'type', value: 'index' }] : parseYaml(yaml);
  const items = [];
  const pre = [];
  let cur = null;
  for (const line of body.split('\n')) {
    const m = line.match(ITEM_RE);
    if (m) { cur = { id: m[1], topic: normTopic(m[2] || ''), lines: [] }; items.push(cur); continue; }
    (cur ? cur.lines : pre).push(line);
  }
  const trim = (ls) => { while (ls.length && !ls[ls.length - 1].trim()) ls.pop(); while (ls.length && !ls[0].trim()) ls.shift(); return ls; };
  for (const it of items) {
    it.text = trim(it.lines).map((l) => l.replace(/ {2,}$/, '')).join('\n');
    delete it.lines;
  }
  return { meta, pre: trim(pre).join('\n'), items };
}

function serializeIndex(ix) {
  const parts = [];
  if (ix.pre) parts.push(ix.pre);
  for (const it of ix.items) {
    const lines = cleanText(it.text).split('\n').filter((l) => l !== '');
    parts.push([`### ${it.id}${it.topic ? ` · ${it.topic}` : ''}`, ...lines.map((l, i) => (i < lines.length - 1 ? l + '  ' : l))].join('\n'));
  }
  return ['---', yamlText(ix.meta), '---', ''].join('\n') + '\n' + parts.join('\n\n') + (parts.length ? '\n' : '');
}

// 文の中の、吹き出しへのリンク（ファイル名つきのもの）
function refsOf(text) {
  const out = [];
  for (const l of parseLinks(String(text))) {
    if (l.image) continue;
    const t = parseTarget(l.target);
    if (t && t.file) out.push({ date: t.file.slice(0, 10), time: t.time });
  }
  return out;
}

// 先頭のリンク（続き）の指す先
const LEAD_RE = /^\s*\[[^\]\n]*\]\(((?:\d{4}-\d{2}-\d{2}\.md)?#\d{6})\)/;
function replyTargets(date, text) {
  const out = [];
  let rest = String(text);
  let m;
  while ((m = rest.match(LEAD_RE))) {
    const t = parseTarget(m[1]);
    out.push({ date: t.file ? t.file.slice(0, 10) : date, time: t.time });
    rest = rest.slice(m[0].length);
  }
  return out;
}

module.exports = {
  createStore, parsePage, serializePage, parseGroup, serializeGroup, parseTarget, linkTarget, parseLinks,
  parseIndex, serializeIndex, normTopic, topicCompare, refsOf, replyTargets,
  cleanText, PAGE_RE, GROUP_RE, ID_RE, addDays, ymd, hms,
};
