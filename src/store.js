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

  // ---- グループ ----
  function listGroupFiles() { return files().filter((f) => GROUP_RE.test(f)).sort(); }
  function readGroup(file) {
    const g = readCached(file, (t, f) => parseGroup(t, f));
    return g ? clone(g) : null;
  }
  function listGroups() {
    return listGroupFiles().map(readGroup).filter((g) => g && g.type === 'group');
  }
  function writeGroup(g) { writeAtomic(g.file, serializeGroup(g)); }
  function modifyGroup(file, fn) {
    const g = readGroup(file);
    if (!g) throw new Error('グループがない');
    const r = fn(g);
    writeGroup(g);
    return r;
  }
  function groupByName(name) { return listGroups().find((g) => g.name === name) || null; }

  function createGroup(name) {
    name = nameEscape(name);
    if (!name) throw new Error('名前が空');
    if (groupByName(name)) throw new Error(`同じ名前のグループがある: ${name}`);
    const file = uniqueStampName('.md');
    const g = { file, name, meta: [{ key: 'name', value: name }, { key: 'type', value: 'group' }, { key: 'created', value: isoLocal(now()) }], lines: [] };
    writeGroup(g);
    return file;
  }

  function childrenOf(g) { return g.lines.filter((l) => l.kind === 'child').map((l) => l.file); }
  function descendants(file, all) {
    const map = new Map(all.map((g) => [g.file, g]));
    const seen = new Set();
    const st = [file];
    while (st.length) {
      const f = st.pop();
      const g = map.get(f);
      if (!g) continue;
      for (const c of childrenOf(g)) if (!seen.has(c)) { seen.add(c); st.push(c); }
    }
    return seen;
  }
  function canAddChild(parent, child) {
    if (parent === child) return false;
    return !descendants(child, listGroups()).has(parent);
  }
  function addChild(parent, child) {
    if (!canAddChild(parent, child)) throw new Error('ぐるぐる回る形になる');
    const c = readGroup(child);
    if (!c) throw new Error('グループがない');
    modifyGroup(parent, (g) => { g.lines.push({ kind: 'child', file: child, name: c.name, dirty: true }); });
  }
  function removeChild(parent, child) {
    modifyGroup(parent, (g) => { g.lines = g.lines.filter((l) => !(l.kind === 'child' && l.file === child)); });
  }
  function createChildGroup(parent, name) {
    const f = createGroup(name);
    addChild(parent, f);
    return f;
  }

  function renameGroup(file, name) {
    name = nameEscape(name);
    if (!name) throw new Error('名前が空');
    const other = groupByName(name);
    if (other && other.file !== file) throw new Error(`同じ名前のグループがある: ${name}`);
    modifyGroup(file, (g) => { g.name = name; });
    for (const g of listGroups()) {
      if (g.lines.some((l) => l.kind === 'child' && l.file === file)) {
        modifyGroup(g.file, (x) => { for (const l of x.lines) if (l.kind === 'child' && l.file === file) { l.name = name; l.dirty = true; } });
      }
    }
  }
  function countReferences(file) {
    let n = 0;
    for (const g of listGroups()) n += g.lines.filter((l) => l.kind === 'child' && l.file === file).length;
    return n;
  }
  function deleteGroup(file) {
    for (const g of listGroups()) {
      if (g.file !== file && g.lines.some((l) => l.kind === 'child' && l.file === file)) removeChild(g.file, file);
    }
    try { fs.unlinkSync(p(file)); } catch {}
    cache.delete(file);
  }

  // 入力の文（`キーワード [1/..](..)`、打った ID も）→ 行
  function lineFromText(text) {
    const l = parseGroupLine('- ' + String(text).replace(/\n/g, ' '));
    if (l.kind === 'child') return { kind: 'child', file: l.file, name: l.name, dirty: true };
    // 打った ID の文字（`1/23:11:12` `1/23:11`）。1つに決まるものだけリンクにする
    const words = l.keyword.split(' ');
    const kw = [];
    const refs = l.refs.map((r) => ({ ...r, file: r.file }));
    for (const w of words) {
      const c = ID_RE.test(w) ? resolveId(w) : [];
      if (c.length === 1) refs.push({ label: c[0].label, file: `${c[0].date}.md`, time: c[0].time });
      else if (w) kw.push(w);
    }
    return { kind: 'item', keyword: kw.join(' '), refs: refs.map((r) => ({ label: r.label, file: r.file || '', time: r.time })), dirty: true };
  }
  function addLine(file, text) {
    const line = typeof text === 'string' ? lineFromText(text) : { ...text, dirty: true };
    if (line.kind === 'child') { addChild(file, line.file); return; }
    if (!line.keyword && !line.refs.length) return;
    modifyGroup(file, (g) => { g.lines.push(line); });
  }
  function addBubbles(file, keyword, items) {
    const refs = items.map((it) => ({ label: idLabel(it.date, it.time), file: `${it.date}.md`, time: it.time }));
    modifyGroup(file, (g) => { g.lines.push({ kind: 'item', keyword: nameEscape(keyword || ''), refs, dirty: true }); });
  }
  function editLine(file, index, text) {
    const line = lineFromText(text);
    modifyGroup(file, (g) => {
      if (!g.lines[index]) throw new Error('行がない');
      if (line.kind === 'child') {
        if (!canAddChild(file, line.file)) throw new Error('ぐるぐる回る形になる');
      }
      g.lines[index] = line;
    });
  }
  function removeLines(file, indexes) {
    const set = new Set(indexes);
    modifyGroup(file, (g) => { g.lines = g.lines.filter((_, i) => !set.has(i)); });
  }
  function getLines(file, indexes) {
    const g = readGroup(file);
    return indexes.map((i) => g.lines[i]).filter(Boolean);
  }
  // 行を、ほかのグループへ（移す / コピー）。一番下に足す
  function transferLines(from, indexes, to, move) {
    const lines = getLines(from, indexes).filter((l) => l.kind !== 'blank');
    for (const l of lines) if (l.kind === 'child' && !canAddChild(to, l.file)) throw new Error('ぐるぐる回る形になる');
    modifyGroup(to, (g) => { for (const l of lines) g.lines.push({ ...l, dirty: true }); });
    if (move && from !== to) removeLines(from, indexes);
    else if (move && from === to) {
      // 同じグループへ移す: 元を消して下へ
      const n = lines.length;
      modifyGroup(to, (g) => {
        const set = new Set(indexes);
        const head = g.lines.slice(0, g.lines.length - n).filter((_, i) => !set.has(i));
        g.lines = head.concat(g.lines.slice(g.lines.length - n));
      });
    }
  }
  function pasteLines(to, lines) {
    for (const l of lines) if (l.kind === 'child' && !canAddChild(to, l.file)) throw new Error('ぐるぐる回る形になる');
    modifyGroup(to, (g) => { for (const l of lines) g.lines.push({ ...l, dirty: true }); });
  }

  // 一覧の木: どこからも指されていないものが上の階層
  function tree() {
    const all = listGroups();
    const map = new Map(all.map((g) => [g.file, g]));
    const pointed = new Set();
    for (const g of all) for (const c of childrenOf(g)) if (map.has(c) && c !== g.file) pointed.add(c);
    const build = (g, seen) => ({
      file: g.file, name: g.name, created: g.created,
      count: g.lines.filter((l) => l.kind === 'item').length,
      children: childrenOf(g).filter((c) => map.has(c) && !seen.has(c)).map((c) => build(map.get(c), new Set([...seen, c]))),
    });
    const roots = all.filter((g) => !pointed.has(g.file));
    // ぐるぐる回る形しかない（外から作られた）ものも、見えるように上に出す
    const reach = new Set();
    for (const r of roots) { reach.add(r.file); for (const d of descendants(r.file, all)) reach.add(d); }
    for (const g of all) if (!reach.has(g.file)) { roots.push(g); reach.add(g.file); for (const d of descendants(g.file, all)) reach.add(d); }
    return roots.map((g) => build(g, new Set([g.file])));
  }
  function groupSubtreeFiles(file) { return new Set([file, ...descendants(file, listGroups())]); }

  // ---- 表示用 ----
  function bubbleText(text) {
    // 画面で見える文字（リンクは文字だけ）
    return text.replace(LINK_RE, (_, img, label, target) => (img ? '' : label)).replace(/\s+/g, ' ').trim();
  }
  function snippet(text, n = 30) {
    const s = bubbleText(text);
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

  function groupView(file) {
    const g = readGroup(file);
    if (!g) return null;
    const infos = {};
    for (const l of g.lines) {
      if (l.kind === 'item') for (const r of l.refs) {
        const k = `${r.file}#${r.time}`;
        if (!infos[k]) infos[k] = linkInfo(null, k);
      }
      if (l.kind === 'child') { const c = readGroup(l.file); l.exists = !!c; if (c) l.name = c.name; }
    }
    return { file, name: g.name, created: g.created, lines: g.lines, links: infos };
  }

  // ---- 検索 ----
  function parseQuery(q) {
    const r = { words: [], not: [], in: null, group: null, date: null };
    const re = /(-?)"([^"]*)"|(\S+)/g;
    let m;
    while ((m = re.exec(q))) {
      if (m[2] !== undefined) { if (!m[2]) continue; (m[1] ? r.not : r.words).push(m[2].toLowerCase()); continue; }
      const w = m[3];
      let x;
      if ((x = w.match(/^in:(group|text)$/i))) r.in = x[1].toLowerCase();
      else if ((x = w.match(/^group:(.+)$/i))) r.group = x[1];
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
    const empty = !q.words.length && !q.not.length && !q.group && !q.date;
    if (!String(query).trim() || (empty && !q.in)) return { groups: [], blocks: [], words: [] };
    const out = { groups: [], blocks: [], words: q.words };
    const groups = listGroups();
    if (q.in !== 'text' && (q.words.length || q.not.length)) {
      for (const g of groups) {
        const nameHit = textOk(g.name, q);
        const lines = g.lines.filter((l) => l.kind === 'item' && textOk(l.keyword, q)).map((l) => l.keyword);
        if (nameHit || lines.length) out.groups.push({ file: g.file, name: g.name, lines });
      }
    }
    if (q.in === 'group') return out;
    let allowed = null;
    if (q.group) {
      const g = groups.find((x) => x.name === q.group) || groups.find((x) => x.name.includes(q.group));
      allowed = new Set();
      if (g) {
        const files = groupSubtreeFiles(g.file);
        for (const x of groups) if (files.has(x.file)) for (const l of x.lines) if (l.kind === 'item') for (const r of l.refs) allowed.add(`${r.file.slice(0, 10)}#${r.time}`);
      }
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

  // ---- 日記一覧（カレンダー用） ----
  function isOwnFile(f) { return PAGE_RE.test(f) || GROUP_RE.test(f); }

  return {
    dir, listPages, pageNumber, readPage, latestPage, pageView, appendBubble, addSeparator,
    editBubble, deleteBubble, deleteBlockAt, getBubble, idLabel, resolveId, linkFor, saveAttachment,
    listGroups, readGroup, groupView, createGroup, renameGroup, deleteGroup, countReferences,
    addChild, removeChild, createChildGroup, canAddChild, addLine, addBubbles, editLine, removeLines,
    getLines, transferLines, pasteLines, tree, groupSubtreeFiles, search, parseQuery, snippet, bubbleText,
    linkInfo, isOwnFile, today: () => ymd(now()),
  };
}

module.exports = {
  createStore, parsePage, serializePage, parseGroup, serializeGroup, parseTarget, linkTarget, parseLinks,
  cleanText, PAGE_RE, GROUP_RE, ID_RE, addDays, ymd, hms,
};
