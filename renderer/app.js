'use strict';
/* global ylog */
// ylog の画面。ファイルの読み書きは、全部 main（src/store.js）に頼む。
// 右: ジャーナル（日付別／全期間・あとで整理・連なり）。左: インデックス（ひとつだけ・トピックで絞り込む）。

const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const call = (name, ...a) => ylog.call(name, ...a);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const LINK_RE = /(!?)\[([^\]\n]*)\]\(([^)\s]*)\)/g;
const ID_RE = /^(\d+)\/(\d{1,2}):(\d{2})(?::(\d{2}))?$/;
const GROUP_RE = /^\d{8}-\d{6}\.md$/;
const isImg = (f) => /\.(png|jpe?g|gif|webp|bmp|svg|avif)$/i.test(f);
const hm = (t) => `${t.slice(0, 2)}:${t.slice(2, 4)}`;
const key = (date, time) => `${date}#${time}`;
const PEN_ICON = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/></svg>';
// タグの形（トピックを付けるボタン）
const TAG_ICON = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.6 13.4 13.4 20.6a2 2 0 0 1-2.8 0L3 13V3h10l7.6 7.6a2 2 0 0 1 0 2.8z"/><circle cx="7.5" cy="7.5" r="1.5"/></svg>';

const S = {
  dir: '', dirUrl: '', pages: [], date: null,
  mode: 'day', allCount: 10, later: false, thread: null, cls: false,
  view: [], // 表示中の [{date, number, blocks, links}]
  quotes: [], atts: [],
  multi: false, picked: new Map(), // key → {date,time}
  marks: { later: new Set(), classified: {} },
  ix: { items: [], links: {} }, filter: { kind: 'all' },
  addTo: null, addEd: null, topicView: false, jump: {},
  draftRefs: [], ixSel: new Set(), ixAnchor: null,
  picking: null, topics: [],
  autoCommit: true, editing: 0, pendingRefresh: false,
};

// ---------- 小物 ----------

let toastTimer = null;
function toast(msg, ms = 1600) {
  const t = $('#toast');
  t.textContent = msg; t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, ms);
}
const FAIL = Symbol('fail');
async function safe(fn) {
  try { return await fn(); } catch (e) { toast(t(e.message)); return FAIL; }
}
const fileUrl = (f) => `${S.dirUrl}/${encodeURIComponent(f)}`;
const isNarrow = () => window.innerWidth < 760;
function textSnippet(t, n = 30) {
  const s = String(t).replace(LINK_RE, (_, img, label) => (img ? '' : label)).replace(/\s+/g, ' ').trim();
  return s.length > n ? s.slice(0, n) + '…' : s;
}
function normTopic(s) {
  return String(s || '').replace(/[\r\n]+/g, ' ').replace(/·/g, '・')
    .split('/').map((x) => x.replace(/\s+/g, ' ').trim()).filter(Boolean).join('/');
}
const under = (t, p) => t === p || t.startsWith(p + '/');
// 項目の見出し（リンクを除いた文。文がなければリンクの文字）
function itemTitle(it, n = 24) {
  const s = String(it.text).replace(LINK_RE, '').replace(/\s+/g, ' ').trim();
  return s ? textSnippet(s, n) : textSnippet(it.text, n);
}

// ---------- 入力欄（contenteditable）とリンクの札 ----------

function chipEl({ label, date, time, md }) {
  const s = document.createElement('span');
  s.className = 'lk';
  s.contentEditable = 'false';
  s.textContent = label;
  if (date) { s.dataset.date = date; s.dataset.time = time; }
  if (md) s.dataset.md = md;
  s.dataset.label = label;
  return s;
}

// 編集欄の中身 → md。dest = 書く先の日付（グループなら 'group'）
function serialize(el, dest) {
  let out = '';
  const walk = (n, top) => {
    for (const c of n.childNodes) {
      if (c.nodeType === 3) out += c.nodeValue.replace(/ /g, ' ');
      else if (c.nodeType === 1) {
        if (c.classList.contains('lk')) {
          const d = c.dataset;
          if (d.date) {
            const target = dest === 'group' || dest !== d.date ? `${d.date}.md#${d.time}` : `#${d.time}`;
            out += `[${d.label}](${target})`;
          } else out += d.md || c.textContent;
        } else if (c.tagName === 'BR') out += '\n';
        else if (c.tagName === 'DIV' || c.tagName === 'P') {
          if (out && !out.endsWith('\n')) out += '\n';
          walk(c, false);
        } else walk(c, false);
      }
    }
  };
  walk(el, true);
  return out.replace(/\n+$/, '');
}

// md → 編集欄（リンクは札に）
function fillEditor(el, md, ctxDate) {
  el.textContent = '';
  const lines = md.split('\n');
  lines.forEach((line, i) => {
    if (i) el.appendChild(document.createElement('br'));
    let last = 0; let m;
    LINK_RE.lastIndex = 0;
    while ((m = LINK_RE.exec(line))) {
      if (m.index > last) el.appendChild(document.createTextNode(line.slice(last, m.index)));
      const [all, img, label, target] = m;
      const bt = target.match(/^(?:(\d{4}-\d{2}-\d{2})\.md)?#(\d{6})$/);
      if (bt && !img) el.appendChild(chipEl({ label, date: bt[1] || ctxDate, time: bt[2] }));
      else el.appendChild(chipEl({ label: img ? (target) : label, md: all }));
      last = m.index + all.length;
    }
    if (last < line.length) el.appendChild(document.createTextNode(line.slice(last)));
  });
  if (lines.length > 1 || md.endsWith('\n')) el.appendChild(document.createElement('br'));
}

function caretRange(el) {
  const sel = getSelection();
  if (sel.rangeCount && el.contains(sel.getRangeAt(0).startContainer)) return sel.getRangeAt(0);
  const r = document.createRange(); r.selectNodeContents(el); r.collapse(false); return r;
}
function edgeChar(frag, last) {
  let n = last ? frag.lastChild : frag.firstChild;
  while (n) {
    if (n.nodeType === 3) {
      if (n.nodeValue === '') { n = last ? n.previousSibling : n.nextSibling; continue; }
      return last ? n.nodeValue.slice(-1) : n.nodeValue[0];
    }
    if (n.tagName === 'BR') return '\n';
    if (n.classList && n.classList.contains('lk')) return 'x';
    if (n.firstChild) { n = last ? n.lastChild : n.firstChild; continue; }
    n = last ? n.previousSibling : n.nextSibling;
  }
  return '';
}
// 札を入れる（前後のスペースを自動で）
function insertChips(el, chips) {
  const r = caretRange(el);
  r.deleteContents();
  const pre = document.createRange(); pre.setStart(el, 0); pre.setEnd(r.startContainer, r.startOffset);
  const post = document.createRange(); post.setStart(r.endContainer, r.endOffset); post.setEnd(el, el.childNodes.length);
  const before = edgeChar(pre.cloneContents(), true);
  const after = edgeChar(post.cloneContents(), false);
  const frag = document.createDocumentFragment();
  if (before && !/\s/.test(before)) frag.appendChild(document.createTextNode(' '));
  chips.forEach((c, i) => { if (i) frag.appendChild(document.createTextNode(' ')); frag.appendChild(c); });
  let tail = null;
  if (after && !/\s/.test(after)) { tail = document.createTextNode(' '); frag.appendChild(tail); }
  const lastNode = frag.lastChild;
  r.insertNode(frag);
  const s = getSelection(); const nr = document.createRange();
  nr.setStartAfter(lastNode); nr.collapse(true);
  s.removeAllRanges(); s.addRange(nr);
  el.dispatchEvent(new Event('input'));
}
function insertText(text) { document.execCommand('insertText', false, text); }

// 貼り付け: ID はリンクに。見つからない ID は、ふつうの文字
async function pasteInto(el, e, { allowImage } = {}) {
  const cd = e.clipboardData;
  const files = [...(cd.files || [])];
  if (allowImage && files.length) {
    e.preventDefault();
    for (const f of files) {
      const p = ylog.pathForFile(f);
      if (p) addAtt(await call('saveAttachment', { srcPath: p }));
      else addAtt(await call('saveAttachment', { data: new Uint8Array(await f.arrayBuffer()), name: f.name || 'paste.png' }));
    }
    return;
  }
  const text = cd.getData('text/plain');
  if (!text && allowImage) {
    e.preventDefault();
    const a = await call('pasteImage');
    if (a) addAtt(a);
    return;
  }
  e.preventDefault();
  const words = text.trim().split(/\s+/);
  if (text.trim() && words.every((w) => ID_RE.test(w))) {
    const chips = [];
    for (const w of words) {
      const c = await call('resolveId', w);
      if (c.length !== 1) { chips.length = 0; break; }
      chips.push(chipEl({ label: w, date: c[0].date, time: c[0].time }));
    }
    if (chips.length) { el.focus(); insertChips(el, chips); return; }
  }
  insertText(text);
}

function setupEditor(el, { onEnter, onEsc, allowImage, onInput }) {
  el.addEventListener('keydown', (e) => {
    if (e.isComposing || e.keyCode === 229) return;
    if (e.key === 'Enter') {
      e.preventDefault();
      if (e.shiftKey) document.execCommand('insertLineBreak');
      else onEnter && onEnter();
    } else if (e.key === 'Escape' && onEsc) { e.preventDefault(); e.stopPropagation(); onEsc(); }
    else if (e.ctrlKey && ['b', 'i', 'u'].includes(e.key.toLowerCase())) e.preventDefault();
  });
  el.addEventListener('paste', (e) => pasteInto(el, e, { allowImage }));
  el.addEventListener('drop', (e) => { if (!e.dataTransfer.types.includes('Files')) e.preventDefault(); });
  el.addEventListener('input', () => {
    if (!el.textContent && !el.querySelector('.lk, img')) el.textContent = '';
    onInput && onInput();
  });
}

// ---------- 吹き出しの表示 ----------

// md の1行 → HTML。links: target → 情報
function renderLine(line, ctx) {
  let html = ''; let last = 0; let m;
  LINK_RE.lastIndex = 0;
  while ((m = LINK_RE.exec(line))) {
    html += hl(line.slice(last, m.index), ctx.words);
    const [, img, label, target] = m;
    const info = ctx.links && ctx.links[target];
    if (img) html += `<img class="att" src="${esc(fileUrl(target))}" data-file="${esc(target)}" alt="">`;
    else if (/^(?:\d{4}-\d{2}-\d{2}\.md)?#\d{6}$/.test(target)) {
      const bt = target.match(/^(?:(\d{4}-\d{2}-\d{2})\.md)?#(\d{6})$/);
      const date = bt[1] || ctx.date;
      const bad = info && !info.exists ? ' bad' : '';
      html += `<span class="lk${bad}" data-date="${date}" data-time="${bt[2]}">${hl(label, ctx.words)}</span>`;
    } else if (GROUP_RE.test(target)) html += `<span class="lk" data-group="${esc(target)}">${hl(label, ctx.words)}</span>`;
    else if (/^https?:\/\//.test(target)) html += `<span class="lk" data-url="${esc(target)}">${hl(label || target, ctx.words)}</span>`;
    else if (/^[\w.-]+$/.test(target)) html += `<span class="fc" data-file="${esc(target)}">${esc(label || target)}</span>`;
    else html += hl(m[0], ctx.words);
    last = m.index + m[0].length;
  }
  html += hl(line.slice(last), ctx.words);
  return html;
}
function hl(text, words) {
  let h = esc(text);
  if (!words || !words.length) return h;
  for (const w of words) {
    if (!w) continue;
    const re = new RegExp(esc(w).replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi');
    h = h.replace(re, (x) => `<mark>${x}</mark>`);
  }
  return h;
}
// 先頭のリンク（引用）を分ける
function splitQuotes(text) {
  const quotes = [];
  let rest = text;
  const re = /^\s*\[([^\]\n]*)\]\(((?:\d{4}-\d{2}-\d{2}\.md)?#\d{6})\)/;
  let m;
  while ((m = rest.match(re))) { quotes.push({ label: m[1], target: m[2] }); rest = rest.slice(m[0].length); }
  return { quotes, rest: rest.replace(/^[ \t]+/, '') };
}

// ---------- 吹き出し ----------

function bubbleEl(b, ctx) {
  const row = document.createElement('div');
  row.className = 'r';
  row.dataset.date = ctx.date; row.dataset.time = b.time;
  const hb = document.createElement('span');
  hb.className = 'hb'; hb.textContent = '↩'; hb.title = t('続きを書く（Ctrl+クリック）');
  const el = document.createElement('div');
  el.className = 'b';
  if (S.picked.has(key(ctx.date, b.time))) el.classList.add('sel');
  el._b = b; el._ctx = ctx;
  fillBubble(el, b, ctx);
  row.append(hb, el);
  return row;
}
function fillBubble(el, b, ctx) {
  const { quotes, rest } = splitQuotes(b.text);
  let html = '';
  for (const q of quotes) {
    const info = ctx.links[q.target];
    const bt = q.target.match(/^(?:(\d{4}-\d{2}-\d{2})\.md)?#(\d{6})$/);
    const date = bt[1] || ctx.date;
    const sn = info ? (info.exists ? info.snippet : t('（見つからない）')) : q.label;
    html += `<div class="q" data-date="${date}" data-time="${bt[2]}"><span>${esc(sn || q.label)}</span><span class="thr" title="${t('この続きのつながりだけを出す')}">${t('連なり')}</span></div>`;
  }
  html += '<div class="tx">' + rest.split('\n').map((l) => renderLine(l, ctx)).join('<br>') + '</div>';
  const long = rest.length > 300 || rest.split('\n').length > 6;
  if (ctx.fold && long) html += `<div class="more">${t('…全文')}</div>`;
  html += `<div class="ft"><span class="regn"></span><span class="st" title="${t('あとで整理')}">☆</span><span class="t" title="${esc(ctx.id || '')}${t('（クリックで ID をコピー）')}">${hm(b.time)}</span></div>`;
  el.innerHTML = html;
  el.classList.toggle('fold', !!(ctx.fold && long));
  decorateBubble(el);
}
// 印・分類済みの表示だけを直す
function decorateBubble(el) {
  const k = key(el._ctx.date, el._b.time);
  const marked = S.marks.later.has(k);
  const n = S.marks.classified[k] || 0;
  const st = $('.st', el);
  if (st) { st.textContent = marked ? '★' : '☆'; st.classList.toggle('on', marked); }
  el.classList.toggle('reg', n > 0);
  const rg = $('.regn', el);
  if (rg) rg.textContent = S.later && n ? t('登録済み {n}', { n }) : '';
}
function decorateAll() { $$('#stream .b, #dialogs .b').forEach((el) => { if (el._b) decorateBubble(el); }); }

function sepEl(b, ctx) {
  const d = document.createElement('div');
  d.className = `sep ${b.type === 'big' ? 'big' : 'sm'}`;
  d.title = b.type === 'big' ? t('区切り（---）') : t('小区切り（-）');
  d.dataset.index = b.index; d.dataset.type = b.type; d.dataset.date = ctx.date;
  d.innerHTML = `<span class="ln"></span><span class="x" title="${t('この区切りを消す')}">×</span>`;
  return d;
}
async function deleteSep(sep) {
  if (await safe(() => call('deleteBlockAt', sep.dataset.date, +sep.dataset.index, sep.dataset.type)) === FAIL) return;
  await loadStream({ keep: true });
}

// ---------- ジャーナルの表示 ----------

async function refreshPages() { S.pages = await call('listPages'); }
async function refreshMarks() {
  const m = await call('marks');
  S.marks = { later: new Set(m.later), classified: m.classified };
  decorateAll();
  updateBar();
}

const stream = $('#stream');
const nearBottom = () => stream.scrollHeight - stream.scrollTop - stream.clientHeight < 40;

// 今見えている一番上の吹き出し（表示を切り替えても、同じ所を見せるため）
function visibleAnchor() {
  if (nearBottom()) return null;
  const top = stream.getBoundingClientRect().top;
  for (const r of $$('#streamInner .r[data-time]')) {
    const y = r.getBoundingClientRect().top - top;
    if (y >= -4) return { date: r.dataset.date, time: r.dataset.time, offset: y };
  }
  return null;
}
function rowOf(date, time) { return $(`#streamInner .r[data-date="${date}"][data-time="${time}"]`); }

let loading = false;
async function loadStream({ scroll = 'bottom', keep = false, anchor = null } = {}) {
  const atBottom = nearBottom();
  const prevTop = stream.scrollTop; const prevH = stream.scrollHeight;
  loading = true;
  try {
    let sections = [];
    if (S.thread) sections = await call('threadView', S.thread.date, S.thread.time);
    else if (S.later) sections = await call('laterView');
    else if (S.topicView) sections = await call('refsView', S.ix.items.filter((i) => matchFilter(i.topic)).flatMap(itemRefs));
    else if (S.mode === 'all') {
      for (const d of S.pages.slice(-S.allCount)) { const v = await call('pageView', d); if (v) sections.push(v); }
    } else if (S.date) { const v = await call('pageView', S.date); if (v) sections.push(v); }
    S.view = sections;
    renderStream();
    if (anchor) {
      const row = rowOf(anchor.date, anchor.time);
      if (!row) stream.scrollTop = stream.scrollHeight;
      else if (anchor.offset !== undefined) stream.scrollTop += row.getBoundingClientRect().top - stream.getBoundingClientRect().top - anchor.offset;
      else flashBubble(anchor.date, anchor.time);
    } else if (keep === 'prepend') stream.scrollTop = stream.scrollHeight - prevH + prevTop;
    else if (keep) stream.scrollTop = atBottom ? stream.scrollHeight : prevTop;
    else if (scroll === 'bottom') stream.scrollTop = stream.scrollHeight;
    else if (scroll) flashBubble(S.date, scroll);
  } finally { loading = false; }
  updateDateLabel();
}
// 日付別で、ある日を開く
async function loadPage(date, opts = {}) {
  S.date = date;
  if (S.mode === 'all') ensureLoaded(date);
  await loadStream(opts);
}
function ensureLoaded(date) {
  const i = S.pages.indexOf(date);
  if (i >= 0) S.allCount = Math.max(S.allCount, S.pages.length - i);
}

function renderStream() {
  const inner = $('#streamInner');
  inner.textContent = '';
  if (S.mode === 'all' && !S.later && !S.thread && S.pages.length > S.allCount) {
    const more = document.createElement('div');
    more.className = 'pill'; more.textContent = t('上へ進むと前の日'); more.style.opacity = '.6';
    inner.appendChild(more);
  }
  for (const sec of S.view) {
    const pill = document.createElement('div');
    pill.className = 'pill'; pill.textContent = sec.date; pill.dataset.date = sec.date;
    inner.appendChild(pill);
    for (const b of sec.blocks) {
      const ctx = { date: sec.date, links: sec.links, id: b.id, fold: S.later || !!S.thread };
      if (b.type === 'bubble') inner.appendChild(bubbleEl(b, ctx));
      else if (b.type === 'big' || b.type === 'small') inner.appendChild(sepEl(b, ctx));
      else if (b.type === 'raw') {
        const r = document.createElement('div');
        r.className = 'r';
        r.innerHTML = `<div class="b" style="background:var(--btn);cursor:default">${b.text.split('\n').map((l) => esc(l)).join('<br>')}</div>`;
        inner.appendChild(r);
      }
    }
  }
  if ((S.later || S.thread) && !S.view.length) {
    const e = document.createElement('div');
    e.className = 'pill'; e.textContent = S.later ? t('印の付いた吹き出しはない') : t('見つからない');
    inner.appendChild(e);
  }
  updateBar();
}

function updateBar() {
  const special = S.later || !!S.thread || S.topicView;
  $('#dayNav').hidden = special;
  $('#prev').hidden = $('#next').hidden = S.mode === 'all';
  const i = S.pages.indexOf(S.date);
  $('#prev').disabled = i <= 0;
  $('#next').disabled = i < 0 || i >= S.pages.length - 1;
  $('#modeBtn').textContent = S.mode === 'day' ? t('日付別') : t('全期間');
  const n = S.marks.later.size;
  $('#laterBtn').textContent = n ? t('あとで整理 {n}', { n }) : t('あとで整理');
  $('#laterBtn').classList.toggle('on', S.later);
  $('#clsBtn').classList.toggle('on', S.cls);
  document.body.classList.toggle('cls', S.cls);
  const band = $('#band');
  band.hidden = !special;
  if (S.thread) {
    const c = $$('#streamInner .r[data-time]').length;
    $('#bandText').textContent = t('連なり（{c}件・日付をまたいで時系列）', { c });
  } else if (S.later) $('#bandText').textContent = t('あとで整理（{n}件）', { n });
  else if (S.topicView) $('#bandText').textContent = t('「{x}」の吹き出しだけ（{c}件）', { x: filterLabel(), c: $$('#streamInner .b').length });
  $('#unmarkAll').hidden = !S.later || !!S.thread || !n;
  updateDateLabel();
}
function updateDateLabel() {
  let d = S.date;
  if (S.mode === 'all') {
    const top = stream.getBoundingClientRect().top;
    const pills = $$('#streamInner .pill[data-date]');
    for (const p of pills) { if (p.getBoundingClientRect().top - top <= 30) d = p.dataset.date; }
    if (!pills.some((p) => p.getBoundingClientRect().top - top <= 30) && pills[0]) d = pills[0].dataset.date;
  }
  $('#dateLabel').textContent = d || '—';
}

// 全期間: 上まで来たら前の日を足す
stream.addEventListener('scroll', () => {
  updateDateLabel();
  if (loading || S.mode !== 'all' || S.later || S.thread) return;
  if (stream.scrollTop < 80 && S.pages.length > S.allCount) {
    S.allCount += 10;
    loadStream({ keep: 'prepend' });
  }
});

function flashBubble(date, time) {
  const row = rowOf(date, time);
  if (!row) return false;
  row.scrollIntoView({ block: 'center' });
  const b = $('.b', row);
  b.classList.add('flash');
  setTimeout(() => b.classList.remove('flash'), 1000);
  return true;
}

async function goTo(date, time) {
  await refreshPages();
  if (!S.pages.includes(date)) { toast(t('見つからない')); return; }
  if (S.topicView && rowOf(date, time)) { flashBubble(date, time); return; }
  if (S.later || S.thread || S.topicView) { S.later = false; S.thread = null; S.topicView = false; }
  S.date = date;
  if (S.mode === 'all') ensureLoaded(date);
  if (!rowOf(date, time) || S.mode === 'day') await loadStream({ anchor: { date, time } });
  else flashBubble(date, time);
  if (isNarrow()) closePanelOverlay();
}

async function toggleMode() {
  const a = visibleAnchor();
  S.mode = S.mode === 'day' ? 'all' : 'day';
  if (a) S.date = a.date;
  if (!S.date) S.date = S.pages[S.pages.length - 1] || null;
  if (S.mode === 'all' && S.date) ensureLoaded(S.date);
  S.later = false; S.thread = null;
  await loadStream({ anchor: a });
}
async function setLaterView(on) {
  S.later = on; S.thread = null; if (on) S.topicView = false;
  await loadStream({ scroll: 'bottom' });
}
let threadBack = null;
async function openThread(date, time) {
  if (!S.thread) threadBack = { later: S.later, anchor: { date, time } };
  S.thread = { date, time };
  await loadStream({ anchor: { date, time } });
}
async function closeThread() {
  const back = threadBack || { later: false };
  S.thread = null; S.later = back.later; threadBack = null;
  await loadStream({ anchor: back.anchor || null });
}

// ---------- 吹き出しの操作 ----------

// 左に書いているとき（か ✎ のとき）は、吹き出しに乗せると、入る先も一緒に光る
function glowTarget(on) {
  const tgt = on ? effectiveTarget() : null;
  ixInput.classList.toggle('glow', tgt === 'new');
  $$('#ixInner .ix').forEach((x) => x.classList.toggle('glow', Array.isArray(tgt) && tgt.includes(x.dataset.id)));
}
function flashAdded(bb) { bb.classList.add('added'); setTimeout(() => bb.classList.remove('added'), 900); }
stream.addEventListener('mouseover', (e) => { if (e.target.closest('.b')) glowTarget(true); });
stream.addEventListener('mousedown', (e) => { if (S.addEd && e.target.closest('.b')) e.preventDefault(); });
stream.addEventListener('mouseout', (e) => { if (e.target.closest('.b')) glowTarget(false); });
// Ctrl を押しているあいだ ← を + に
const setCtrl = (on) => document.body.classList.toggle('ctrl', on);
addEventListener('keydown', (e) => { if (e.key === 'Control' || e.key === 'Meta') setCtrl(true); }, true);
addEventListener('keyup', (e) => { if (e.key === 'Control' || e.key === 'Meta') setCtrl(false); }, true);
addEventListener('blur', () => setCtrl(false));
addEventListener('mousemove', (e) => { if (document.body.classList.contains('ctrl') !== (e.ctrlKey || e.metaKey)) setCtrl(e.ctrlKey || e.metaKey); });
function bubbleFromEl(el) { const b = el.closest('.b'); return b && b._b ? b : null; }

stream.addEventListener('click', (e) => onBubbleAreaClick(e));
function onBubbleAreaClick(e, { inSearch } = {}) {
  const tg = e.target;
  const sx = tg.closest('.sep .x');
  if (sx && !inSearch) { deleteSep(sx.parentElement); return; }
  const hbEl = tg.closest('.hb');
  if (hbEl) { const b = $('.b', hbEl.parentElement); addQuote(b._ctx.date, b._b.time); return; }
  const bEl = bubbleFromEl(tg);
  if (!bEl) return;
  if (bEl.querySelector('.ed')) return; // 編集中
  const date = bEl._ctx.date; const time = bEl._b.time;
  const ref = [{ date, time }];
  if (tg.closest('.st')) { toggleLater(ref); return; }
  if (tg.closest('.thr')) { const q = tg.closest('.q'); if (inSearch) closeDialogs(); openThread(q.dataset.date, q.dataset.time); return; }
  if (tg.closest('.more')) { bEl.classList.remove('fold'); tg.closest('.more').remove(); return; }
  if (S.multi && !inSearch) { togglePick(date, time, bEl); return; }
  // 左に書いているとき（か ✎ のとき）: クリックでそのまま入れる（印を外す）・Ctrl+クリックは印を残す
  if (!inSearch && effectiveTarget() && !tg.closest('.st, .t')) {
    e.preventDefault();
    glowTarget(false);
    addToTarget(ref, !(e.ctrlKey || e.metaKey)).then(() => flashAdded(bEl));
    return;
  }
  if (e.ctrlKey) { e.preventDefault(); addQuote(date, time); return; }
  if (tg.closest('.t')) { copyId(bEl); return; }
  const lk = tg.closest('.lk, .q');
  if (lk) {
    if (inSearch) closeDialogs();
    if (lk.dataset.time) goTo(lk.dataset.date, lk.dataset.time);
    else if (lk.dataset.group) toast(t('グループはインデックスに移した（元のファイルは old-groups/）'));
    else if (lk.dataset.url) window.open(lk.dataset.url);
    return;
  }
  if (tg.matches('img.att')) { openViewer(fileUrl(tg.dataset.file)); return; }
  const fc = tg.closest('.fc');
  if (fc) { call('openFile', fc.dataset.file); return; }
  if (String(getSelection()).length) return;
  startEdit(bEl);
}

async function copyId(bEl) {
  const id = await call('idLabel', bEl._ctx.date, bEl._b.time);
  await navigator.clipboard.writeText(id);
  toast(t('コピーした'));
}

async function addQuote(date, time) {
  if (S.quotes.some((q) => q.date === date && q.time === time)) return;
  const b = await call('getBubble', date, time);
  S.quotes.push({ date, time, snippet: b ? textSnippet(b.text) : '' });
  renderChips();
  $('#input').focus();
}

// あとで整理の印（全部付いていれば外す）
async function toggleLater(refs) {
  const on = !refs.every((r) => S.marks.later.has(key(r.date, r.time)));
  if (await safe(() => call('setLater', refs, on)) === FAIL) return;
  await refreshMarks();
  if (S.later && !on && !S.thread) await loadStream({ keep: true });
}

// インデックスの追加先へ入れる。left: 「あとで整理」の印も外す
async function addToTarget(refs, left) {
  const tgt = effectiveTarget();
  if (!tgt) { toast(t('左で項目を選ぶか、書き始めてから')); return; }
  if (tgt === 'new') {
    for (const r of refs) {
      if (S.draftRefs.some((x) => x.date === r.date && x.time === r.time)) continue;
      S.draftRefs.push({ date: r.date, time: r.time, label: await call('idLabel', r.date, r.time) });
    }
    renderIxChips();
  } else if (S.addEd && tgt.length === 1 && tgt[0] === S.addEd.id) {
    const { ed } = S.addEd;
    for (const r of refs) {
      const label = await call('idLabel', r.date, r.time);
      const last = ed.lastChild;
      if (last && !(last.nodeType === 3 && /\s$/.test(last.nodeValue))) ed.appendChild(document.createTextNode(' '));
      ed.appendChild(chipEl({ label, date: r.date, time: r.time }));
    }
    ed.focus();
    const rg = document.createRange(); rg.selectNodeContents(ed); rg.collapse(false); getSelection().removeAllRanges(); getSelection().addRange(rg);
  } else {
    for (const id of tgt) if (await safe(() => call('addRefs', id, refs)) === FAIL) return;
  }
  const marked = refs.filter((r) => S.marks.later.has(key(r.date, r.time)));
  if (left && marked.length) await safe(() => call('setLater', marked, false));
  if (tgt === 'new') {
    if (S.autoCommit) { await commitIx({ select: true }); toast(t('項目を作った') + (left && marked.length ? t('・印を外した') : '')); }
    else toast(t('新しい項目に入れた（Enter で確定）') + (left && marked.length ? t('・印を外した') : ''));
  } else if (S.addEd) {
    toast(t('入れた（Enter で保存）') + (left && marked.length ? t('・印を外した') : ''));
  } else {
    await refreshIndex();
    const it = S.ix.items.find((x) => x.id === tgt[0]);
    toast((tgt.length > 1 ? t('{n}個の項目に入れた', { n: tgt.length }) : t('「{x}」に入れた', { x: it ? itemTitle(it, 16) : '' })) + (left && marked.length ? t('・印を外した') : ''));
  }
  await refreshMarks();
  if (S.later && left && marked.length && !S.thread) await loadStream({ keep: true });
}

function startEdit(bEl) {
  const b = bEl._b; const ctx = bEl._ctx;
  S.editing++;
  const ed = document.createElement('div');
  ed.className = 'ed'; ed.contentEditable = 'true'; ed.spellcheck = false;
  fillEditor(ed, b.text, ctx.date);
  bEl.textContent = '';
  bEl.classList.remove('fold');
  bEl.appendChild(ed);
  let done = false;
  const finish = async (save) => {
    if (done) return; done = true;
    S.editing--;
    let changed = false;
    if (save) {
      const text = serialize(ed, ctx.date);
      if (text !== b.text) {
        if (await safe(() => call('editBubble', ctx.date, b.time, text)) !== FAIL) { b.text = text; changed = true; }
        if (ctx.onSaved) ctx.onSaved();
      }
    }
    fillBubble(bEl, b, ctx);
    if (changed && !ctx.inSearch) await loadStream({ keep: true });
    if (!S.editing && S.pendingRefresh) { S.pendingRefresh = false; onFilesChanged([]); }
  };
  setupEditor(ed, { onEnter: () => finish(true), onEsc: () => finish(false) });
  ed.addEventListener('blur', () => setTimeout(() => { if (!ed.contains(document.activeElement)) finish(true); }, 0));
  ed.focus();
  const r = document.createRange(); r.selectNodeContents(ed); r.collapse(false);
  getSelection().removeAllRanges(); getSelection().addRange(r);
}

async function deleteBubbles(items) {
  const ok = await confirmBox(items.length > 1 ? t('{n}個の吹き出しを削除する？', { n: items.length }) : t('この吹き出しを削除する？'));
  if (!ok) return;
  for (const it of items) await safe(() => call('deleteBubble', it.date, it.time));
  S.picked.clear();
  await refreshPages();
  if (S.date && !S.pages.includes(S.date)) S.date = S.pages[S.pages.length - 1] || null;
  await loadStream({ keep: true });
  await refreshMarks();
}

stream.addEventListener('contextmenu', (e) => {
  const sep = e.target.closest('.sep');
  if (sep) {
    e.preventDefault();
    showMenu(e, [[t('この区切りを消す'), () => deleteSep(sep)]]);
    return;
  }
  const bEl = bubbleFromEl(e.target);
  if (!bEl) return;
  e.preventDefault();
  const it = { date: bEl._ctx.date, time: bEl._b.time };
  const items = S.multi && S.picked.size ? [...S.picked.values()] : [it];
  const noTarget = !effectiveTarget();
  const q = $('.q', bEl);
  showMenu(e, [
    [t('← インデックスに入れて印を外す'), () => addToTarget(items, true), noTarget],
    [t('+ インデックスに入れる'), () => addToTarget(items, false), noTarget],
    [items.every((x) => S.marks.later.has(key(x.date, x.time))) ? t('あとで整理の印を外す') : t('あとで整理の印を付ける'), () => toggleLater(items)],
    [t('引用（続きを書く）'), () => items.forEach((x) => addQuote(x.date, x.time))],
    [t('連なりを表示'), () => openThread(q ? q.dataset.date : it.date, q ? q.dataset.time : it.time)],
    [t('編集'), () => startEdit(bEl), S.multi],
    [t('複数選択'), () => setMulti(true)],
    [t('削除'), () => deleteBubbles(items)],
  ]);
});

// 複数選択モード
function setMulti(on) {
  S.multi = on;
  document.body.classList.toggle('multi', on);
  if (!on) { S.picked.clear(); $$('.b.sel').forEach((b) => b.classList.remove('sel')); }
  $('#selband').hidden = !on;
  updateSelBand();
}
function togglePick(date, time, bEl) {
  const k = key(date, time);
  if (S.picked.has(k)) { S.picked.delete(k); bEl.classList.remove('sel'); } else { S.picked.set(k, { date, time }); bEl.classList.add('sel'); }
  updateSelBand();
}
function updateSelBand() {
  $('#selCount').textContent = t('{n}個 選択中', { n: S.picked.size });
  const noTarget = !effectiveTarget();
  $('#selLeft').disabled = noTarget || !S.picked.size;
}
const pickedList = () => [...S.picked.values()].sort((a, b) => (key(a.date, a.time) < key(b.date, b.time) ? -1 : 1));
$('#selLeft').onclick = async (e) => { if (S.picked.size) { await addToTarget(pickedList(), !(e.ctrlKey || e.metaKey)); setMulti(false); } };
$('#selMark').onclick = async () => { if (S.picked.size) { await toggleLater(pickedList()); setMulti(false); } };
$('#selQuote').onclick = () => { pickedList().forEach((x) => addQuote(x.date, x.time)); setMulti(false); };
$('#selDelete').onclick = async () => { if (S.picked.size) { await deleteBubbles(pickedList()); setMulti(false); } };
$('#selClose').onclick = () => setMulti(false);

// ---------- 入力バー ----------

const input = $('#input');
setupEditor(input, { onEnter: send, allowImage: true });

function renderChips() {
  const box = $('#chips');
  box.textContent = '';
  S.quotes.forEach((q, i) => {
    const c = document.createElement('span');
    c.className = 'chip';
    c.innerHTML = `<span>↩ ${esc(q.snippet)}</span><span class="x" title="${t('外す')}">×</span>`;
    $('.x', c).onclick = () => { S.quotes.splice(i, 1); renderChips(); };
    box.appendChild(c);
  });
  S.atts.forEach((a, i) => {
    const c = document.createElement('span');
    c.className = 'chip';
    c.innerHTML = (a.image ? `<img src="${esc(fileUrl(a.file))}" alt="">` : '') + `<span>${esc(a.name)}</span><span class="x" title="${t('外す')}">×</span>`;
    $('.x', c).onclick = () => { S.atts.splice(i, 1); renderChips(); };
    box.appendChild(c);
  });
}
function addAtt(a) { if (a && typeof a === 'object') { S.atts.push(a); renderChips(); } }

// 書いたものが今の表示に出るか
const showsLatest = (date) => !S.later && !S.thread && (S.mode === 'all' || !S.date || S.date === date || S.date === S.pages[S.pages.length - 1]);

let sending = false;
async function send() {
  if (sending) return;
  const text = serialize(input, '__dest__');
  if (!text.trim() && !S.quotes.length && !S.atts.length) return;
  sending = true;
  try {
    const dest = (await call('latestPage')) || (await call('today'));
    // 書く先が決まってから、リンクの形を決める
    let body = serialize(input, dest).trim();
    const q = [];
    for (const x of S.quotes) q.push(await call('linkFor', dest, x.date, x.time));
    const lines = [];
    const first = [...q, body].filter(Boolean).join(' ');
    if (first) lines.push(first);
    for (const a of S.atts) lines.push(a.md);
    body = lines.join('\n');
    const shows = showsLatest(dest);
    const r = await call('appendBubble', body);
    input.textContent = '';
    S.quotes = []; S.atts = []; renderChips();
    await refreshPages();
    if (shows) { if (S.mode === 'day') S.date = r.date; await loadStream({ scroll: 'bottom' }); }
    else toast(t('{d} に追加した', { d: r.date.slice(5) }));
  } catch (e) { toast(e.message); } finally { sending = false; }
}

async function separator(kind) {
  const latestBefore = S.pages[S.pages.length - 1];
  const r = await safe(() => call('addSeparator', kind));
  if (r === FAIL) return;
  await refreshPages();
  const shows = showsLatest(r.date) || (!S.later && !S.thread && S.date === latestBefore);
  if (shows && (r.created || r.added || S.date === r.date)) { if (S.mode === 'day') S.date = r.date; await loadStream({ scroll: 'bottom' }); }
  else if (r.added || r.created) toast(t('{d} に追加した', { d: r.date.slice(5) }));
}

$('#bigBtn').onclick = () => separator('big');
$('#smallBtn').onclick = () => separator('small');
$('#attachBtn').onclick = async () => { const list = await safe(() => call('pickAttachments')); if (list !== FAIL) list.forEach(addAtt); input.focus(); };

// ドラッグで添付
document.addEventListener('dragover', (e) => { if (e.dataTransfer.types.includes('Files')) e.preventDefault(); });
document.addEventListener('drop', async (e) => {
  if (!e.dataTransfer.types.includes('Files')) return;
  e.preventDefault();
  for (const f of e.dataTransfer.files) {
    const p = ylog.pathForFile(f);
    if (p) addAtt(await safe(() => call('saveAttachment', { srcPath: p })));
  }
  input.focus();
});

// ---------- 上のバー・カレンダー ----------

$('#prev').onclick = () => { const i = S.pages.indexOf(S.date); if (i > 0) loadPage(S.pages[i - 1]); };
$('#next').onclick = () => { const i = S.pages.indexOf(S.date); if (i >= 0 && i < S.pages.length - 1) loadPage(S.pages[i + 1]); };
$('#today').onclick = async () => { await refreshPages(); loadPage(S.pages[S.pages.length - 1] || null); };
$('#modeBtn').onclick = () => toggleMode();
$('#laterBtn').onclick = () => setLaterView(!S.later);
$('#clsBtn').onclick = () => { S.cls = !S.cls; updateBar(); };
$('#bandClose').onclick = () => (S.thread ? closeThread() : S.topicView ? setTopicView(false) : setLaterView(false));
$('#unmarkAll').onclick = async () => {
  const n = S.marks.later.size;
  if (!n || !(await confirmBox(t('「あとで整理」の印を {n}個 全部外す？', { n })))) return;
  await safe(() => call('clearLater'));
  await refreshMarks();
  await loadStream({ scroll: 'bottom' });
};
$('#searchBtn').onclick = () => openSearch();
$('#panelBtn').onclick = () => togglePanel();

let calMonth = null;
$('#dateLabel').onclick = (e) => {
  e.stopPropagation();
  const cal = $('#cal');
  if (!cal.hidden) { cal.hidden = true; return; }
  const d = $('#dateLabel').textContent.match(/^\d{4}-\d{2}-\d{2}$/) ? $('#dateLabel').textContent : (S.date || new Date().toISOString().slice(0, 10));
  calMonth = [+d.slice(0, 4), +d.slice(5, 7)];
  const r = $('#dateLabel').getBoundingClientRect();
  cal.style.left = `${Math.max(8, r.left - 40)}px`; cal.style.top = `${r.bottom + 8}px`;
  renderCal(); cal.hidden = false;
};
async function renderCal() {
  const [y, m] = calMonth;
  const today = await call('today');
  const pages = new Set(S.pages);
  const first = new Date(y, m - 1, 1);
  const days = new Date(y, m, 0).getDate();
  const lead = (first.getDay() + 6) % 7;
  let h = `<div class="mh"><span id="cPrev">‹</span><b>${t('{y}年{m}月', { y, m })}</b><span id="cNext">›</span></div><div class="grid">`;
  for (const w of t('月火水木金土日')) h += `<div class="wd">${w}</div>`;
  for (let i = 0; i < lead; i++) h += '<div></div>';
  for (let d = 1; d <= days; d++) {
    const ds = `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
    const cls = ['d', pages.has(ds) ? 'has' : '', ds === today ? 'today' : '', ds === S.date ? 'cur' : ''].join(' ');
    h += `<div class="${cls}" data-d="${ds}">${d}</div>`;
  }
  const cal = $('#cal');
  cal.innerHTML = h + '</div>';
  $('#cPrev').onclick = (e) => { e.stopPropagation(); calMonth = m === 1 ? [y - 1, 12] : [y, m - 1]; renderCal(); };
  $('#cNext').onclick = (e) => { e.stopPropagation(); calMonth = m === 12 ? [y + 1, 1] : [y, m + 1]; renderCal(); };
  $$('.d.has', cal).forEach((el) => {
    el.onclick = async () => {
      cal.hidden = true;
      if (S.mode === 'all') {
        S.date = el.dataset.d; ensureLoaded(S.date);
        await loadStream({ keep: true });
        const pill = $(`#streamInner .pill[data-date="${S.date}"]`);
        if (pill) pill.scrollIntoView({ block: 'start' });
      } else loadPage(el.dataset.d);
    };
  });
}
document.addEventListener('click', (e) => {
  const cal = $('#cal');
  if (!cal.hidden && !cal.contains(e.target)) cal.hidden = true;
  if (!$('#menu').hidden && !$('#menu').contains(e.target)) $('#menu').hidden = true;
});

// ---------- メニュー・小さい画面 ----------

function showMenu(e, items) {
  const m = $('#menu');
  m.textContent = '';
  for (const [label, fn, dis] of items) {
    const d = document.createElement('div');
    d.textContent = label;
    if (dis) d.className = 'dis';
    else d.onclick = () => { m.hidden = true; fn(); };
    m.appendChild(d);
  }
  m.hidden = false;
  const w = m.offsetWidth; const h = m.offsetHeight;
  m.style.left = `${Math.min(e.clientX, innerWidth - w - 4)}px`;
  m.style.top = `${Math.min(e.clientY, innerHeight - h - 4)}px`;
}

function dialog(html, { wide } = {}) {
  const back = document.createElement('div');
  back.className = 'dlgback';
  back.innerHTML = `<div class="dlg${wide ? ' wide' : ''}">${html}</div>`;
  $('#dialogs').appendChild(back);
  const close = () => back.remove();
  back.addEventListener('mousedown', (e) => { if (e.target === back) { back._cancel ? back._cancel() : close(); } });
  return { back, dlg: $('.dlg', back), close };
}
function topDialog() { const l = $$('#dialogs .dlgback'); return l[l.length - 1]; }
function closeDialogs() { $$('#dialogs .dlgback').forEach((d) => (d._cancel ? d._cancel() : d.remove())); }

function confirmBox(msg) {
  return new Promise((res) => {
    const { back, dlg, close } = dialog(`<div>${esc(msg)}</div><div class="btns"><button class="no">${t('やめる')}</button><button class="yes on">${t('はい')}</button></div>`);
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(false);
    $('.no', dlg).onclick = () => done(false);
    $('.yes', dlg).onclick = () => done(true);
    $('.yes', dlg).focus();
    dlg.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); done(true); } });
  });
}
function promptBox(title, value = '') {
  return new Promise((res) => {
    const { back, dlg, close } = dialog(`<div class="s">${esc(title)}</div><input type="text"><div class="btns"><button class="no">${t('やめる')}</button><button class="yes on">${t('決める')}</button></div>`);
    const inp = $('input', dlg); inp.value = value;
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    $('.no', dlg).onclick = () => done(null);
    $('.yes', dlg).onclick = () => done(inp.value.trim() || null);
    inp.addEventListener('keydown', (e) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'Enter') { e.preventDefault(); done(inp.value.trim() || null); }
    });
    inp.focus(); inp.select();
  });
}

// 画像を窓いっぱいに
function openViewer(src) { const v = $('#viewer'); $('img', v).src = src; v.hidden = false; }
$('#viewer').onclick = () => { $('#viewer').hidden = true; };

// リンクに乗せると、指す先の先頭30文字と日付
const tipCache = new Map();
document.addEventListener('mouseover', async (e) => {
  const lk = e.target.closest('.lk[data-time], .q');
  const tip = $('#tip');
  if (!lk || e.target.closest('.thr')) { tip.hidden = true; return; }
  const k = key(lk.dataset.date, lk.dataset.time);
  let txt = tipCache.get(k);
  if (txt === undefined) {
    const b = await call('getBubble', lk.dataset.date, lk.dataset.time);
    txt = b ? `${lk.dataset.date}　${textSnippet(b.text)}` : t('見つからない');
    tipCache.set(k, txt);
  }
  if (!lk.matches(':hover')) return;
  tip.textContent = txt; tip.hidden = false;
  const r = lk.getBoundingClientRect();
  tip.style.left = `${Math.max(4, Math.min(r.left, innerWidth - tip.offsetWidth - 4))}px`;
  tip.style.top = `${r.top - tip.offsetHeight - 4 < 0 ? r.bottom + 4 : r.top - tip.offsetHeight - 4}px`;
});

// ---------- パネル（インデックス） ----------

function togglePanel() {
  if (isNarrow()) {
    if (document.body.classList.contains('panel-open')) closePanelOverlay();
    else { document.body.classList.add('panel-open'); document.body.classList.remove('nopanel'); }
  } else document.body.classList.toggle('nopanel');
}
function closePanelOverlay() { document.body.classList.remove('panel-open'); }
$('#scrim').onclick = closePanelOverlay;

const ixInput = $('#ixInput');
const ixList = $('#ixList');
const ixHasText = () => !!(ixInput.textContent.trim() || ixInput.querySelector('.lk'));
// 追加先は、いつもひとつ: 選んだ項目か、書いている新しい項目
function selIds() { return [...S.ixSel].filter((id) => S.ix.items.some((i) => i.id === id)); }
// 入れる先: 左に書いている途中なら新しい項目、そうでなければ選んだ項目（複数なら全部）
function effectiveTarget() {
  if (ixHasText() || S.draftRefs.length) return 'new';
  return S.addTo && S.ix.items.some((i) => i.id === S.addTo) ? [S.addTo] : null;
}
function syncTarget() {
  const tgt = effectiveTarget();
  document.body.classList.toggle('has-target', !!tgt);
  $$('#ixInner .ix').forEach((x) => {
    x.classList.toggle('sel', S.ixSel.has(x.dataset.id));
    x.classList.toggle('adding', x.dataset.id === S.addTo && tgt !== 'new');
  });
  if (S.multi) updateSelBand();
}
function setAddTo(id) { S.addTo = id; syncTarget(); }
function setSel(ids) { S.ixSel = new Set(ids); syncTarget(); }
function clearTarget() {
  if (S.addEd) { S.addEd.ed.blur(); return true; }
  if (S.addTo) { setAddTo(null); return true; }
  if (S.ixSel.size) { setSel([]); return true; }
  if (S.draftRefs.length) { S.draftRefs = []; renderIxChips(); return true; }
  return false;
}

function filterLabel() {
  const f = S.filter;
  if (f.kind === 'all') return t('すべて');
  if (f.kind === 'none') return t('トピック未設定');
  return f.path.split('/').join(' › ') + (f.direct ? ` › ${t('未細分化')}` : '');
}
function matchFilter(t) {
  const f = S.filter;
  if (f.kind === 'all') return true;
  if (f.kind === 'none') return !t;
  return f.direct ? t === f.path : under(t, f.path);
}
function setFilter(f) {
  S.filter = f;
  S.ixSel.clear();
  renderIndex({ scroll: 'bottom' });
  syncTopicView();
}
// 右の日記も、いまのトピックの項目が指す吹き出しだけにする
function syncTopicView() {
  const on = S.filter.kind !== 'all';
  $('#tvBtn').hidden = !on;
  $('#tvBtn').classList.toggle('on', S.topicView);
  if (!on && S.topicView) setTopicView(false);
  else if (S.topicView) loadStream({ scroll: 'bottom' });
}
async function setTopicView(on) {
  S.topicView = on; S.later = false; S.thread = null;
  $('#tvBtn').classList.toggle('on', on);
  await loadStream({ scroll: 'bottom' });
}
$('#tvBtn').onclick = () => setTopicView(!S.topicView);

async function refreshIndex(opts) {
  S.ix = await call('indexView');
  renderIndex(opts);
}
function renderIndex({ scroll } = {}) {
  const atBottom = ixList.scrollHeight - ixList.scrollTop - ixList.clientHeight < 30;
  const prevTop = ixList.scrollTop;
  const inner = $('#ixInner');
  inner.textContent = '';
  for (const it of S.ix.items) {
    if (!matchFilter(it.topic)) continue;
    const row = document.createElement('div');
    row.className = 'ix';
    row.dataset.id = it.id;
    if (S.ixSel.has(it.id)) row.classList.add('sel');
    // 上から: トピック（小さく）・見出し（リンクを除いた文）・ID（リンク）
    const ids = [];
    const head = it.text.replace(LINK_RE, (m, img) => { if (!img) ids.push(m); return ''; })
      .split('\n').map((l) => l.replace(/\s+/g, ' ').trim()).filter(Boolean);
    let html = it.topic ? `<div class="tp" title="${esc(it.topic)}${t('（クリックで絞り込む）')}">${esc(topicShown(it.topic))}</div>` : '';
    if (head.length) html += `<div class="tt">${head.map((l) => esc(l)).join('<br>')}</div>`;
    if (ids.length) html += '<div class="ids">' + ids.map((m) => renderLine(m, { date: null, links: S.ix.links })).join('') + '</div>';
    html += `<span class="ibtn"><span class="ie" title="${t('編集（文を直す・吹き出しをクリックで足す）')}">${PEN_ICON}</span><span class="tpe" title="${t('トピックを付ける・変える（/ でも）')}">${TAG_ICON}</span></span>`;
    row.innerHTML = html;
    inner.appendChild(row);
  }
  if (!inner.children.length) {
    const e = document.createElement('div');
    e.className = 's'; e.style.padding = '8px';
    e.textContent = S.ix.items.length ? t('このトピックの項目はない') : t('下に書くと、ここに並ぶ');
    inner.appendChild(e);
  }
  const tb = $('#topicBtn');
  tb.textContent = filterLabel();
  tb.classList.toggle('f', S.filter.kind !== 'all');
  ixInput.dataset.ph = S.filter.kind === 'path' ? t('{x} に書く（/ でトピック）', { x: S.filter.path.split('/').join(' › ') }) : t('タイトル・要点・疑問（/ でトピック）');
  if (scroll === 'bottom' || atBottom) ixList.scrollTop = ixList.scrollHeight; else ixList.scrollTop = prevTop;
  syncTarget();
}
// 項目に出すトピック名: 今の絞り込みの下なら、その下の部分だけ
function topicShown(t) {
  const f = S.filter;
  if (f.kind === 'path' && t.startsWith(f.path + '/')) return t.slice(f.path.length + 1).split('/').join(' › ');
  return t.split('/').join(' › ');
}
function flashItem(id) {
  const row = $(`#ixInner .ix[data-id="${id}"]`);
  if (!row) return;
  row.scrollIntoView({ block: 'center' });
  row.classList.add('flash');
  setTimeout(() => row.classList.remove('flash'), 1200);
}

function renderIxChips() {
  const box = $('#ixChips');
  box.textContent = '';
  S.draftRefs.forEach((r, i) => {
    const c = document.createElement('span');
    c.innerHTML = `<span class="lk" data-date="${r.date}" data-time="${r.time}">${esc(r.label)}</span><span class="x" title="${t('外す')}">×</span>`;
    $('.x', c).onclick = () => { S.draftRefs.splice(i, 1); renderIxChips(); };
    $('.lk', c).onclick = () => goTo(r.date, r.time);
    box.appendChild(c);
  });
  syncTarget();
}

// 項目: クリック＝リンク先へ飛ぶ（押すたびに次）・Ctrl＝選ぶ（複数）・Shift＝範囲・✎＝この項目に入れる・文の編集は右クリック
function itemRefs(it) { return [...it.text.matchAll(/\]\((\d{4}-\d{2}-\d{2})\.md#(\d{6})\)/g)].map((m) => ({ date: m[1], time: m[2] })); }
$('#ixInner').addEventListener('click', (e) => {
  const row = e.target.closest('.ix');
  if (!row || row.querySelector('.ed')) return;
  const id = row.dataset.id;
  const lk = e.target.closest('.lk[data-time]');
  if (lk && !e.ctrlKey && !e.shiftKey) { goTo(lk.dataset.date, lk.dataset.time); return; }
  if (e.target.closest('.ie')) { editItem(row); return; }
  if (e.target.closest('.tpe')) {
    openPicker(S.ixSel.has(id) ? [...S.ixSel] : [id]);
    return;
  }
  if (e.target.closest('.tp') && !e.ctrlKey && !e.shiftKey) {
    const it = S.ix.items.find((x) => x.id === id);
    setFilter({ kind: 'path', path: it.topic });
    return;
  }
  const rows = $$('#ixInner .ix').map((x) => x.dataset.id);
  if (e.shiftKey && S.ixAnchor) {
    const a = rows.indexOf(S.ixAnchor); const b = rows.indexOf(id);
    if (a >= 0 && b >= 0) { S.ixSel = new Set(rows.slice(Math.min(a, b), Math.max(a, b) + 1)); }
  } else if (e.ctrlKey || e.metaKey) {
    if (S.ixSel.has(id)) S.ixSel.delete(id); else S.ixSel.add(id);
    S.ixAnchor = id;
  } else {
    if (S.ixSel.size) setSel([]);
    S.ixAnchor = id;
    const it = S.ix.items.find((x) => x.id === id);
    const refs = it ? itemRefs(it) : [];
    if (refs.length) {
      const n = (S.jump.id === id ? S.jump.n + 1 : 0) % refs.length;
      S.jump = { id, n };
      $$('.lk[data-time]', row).forEach((x, k) => x.classList.toggle('cur', k === n && refs.length > 1));
      goTo(refs[n].date, refs[n].time);
    }
    return;
  }
  syncTarget();
  if (S.ixSel.size && inEditable(document.activeElement)) document.activeElement.blur();   // / でトピックを付けられるように
});
$('#ixInner').addEventListener('dblclick', (e) => {
  const row = e.target.closest('.ix');
  if (row) e.preventDefault();
});
$('#ixInner').addEventListener('contextmenu', (e) => {
  const row = e.target.closest('.ix');
  if (!row) return;
  e.preventDefault();
  const id = row.dataset.id;
  if (!S.ixSel.has(id)) setSel([id]);
  const ids = [...S.ixSel];
  const one = ids.length === 1;
  showMenu(e, [
    [t('編集'), () => editItem(row), !one],
    [one ? t('トピックを付ける…') : t('トピックを付ける…（{n}件）', { n: ids.length }), () => openPicker(ids)],
    [t('トピックを外す'), async () => { await safe(() => call('setTopic', ids, '')); S.ixSel.clear(); await refreshIndex(); }],
    [t('削除'), async () => {
      if (!(await confirmBox(one ? t('この項目を削除する？（日記の吹き出しは消えない）') : t('{n}件の項目を削除する？（日記の吹き出しは消えない）', { n: ids.length })))) return;
      await safe(() => call('deleteItems', ids));
      S.ixSel.clear();
      await refreshIndex(); await refreshMarks();
    }],
  ]);
});

function editItem(row) {
  const it = S.ix.items.find((x) => x.id === row.dataset.id);
  if (!it) return;
  S.editing++;
  const ed = document.createElement('div');
  ed.className = 'ed'; ed.contentEditable = 'true'; ed.spellcheck = false;
  fillEditor(ed, it.text, null);
  row.textContent = ''; row.appendChild(ed);
  S.addEd = { id: it.id, ed };
  setAddTo(it.id);
  let done = false;
  const finish = async (save) => {
    if (done) return; done = true; S.editing--;
    S.addEd = null; setAddTo(null);
    if (save) {
      await resolveTypedIds(ed);
      const text = serialize(ed, 'group').trim();
      if (text && text !== it.text) await safe(() => call('editItem', it.id, text));
    }
    await refreshIndex(); await refreshMarks();
    if (!S.editing && S.pendingRefresh) { S.pendingRefresh = false; onFilesChanged([]); }
  };
  setupEditor(ed, { onEnter: () => finish(true), onEsc: () => finish(true) });
  ed.addEventListener('blur', () => setTimeout(() => { if (!ed.contains(document.activeElement)) finish(true); }, 0));
  ed.focus();
  const r = document.createRange(); r.selectNodeContents(ed); r.collapse(false); getSelection().removeAllRanges(); getSelection().addRange(r);
}

// 打った ID（`1/23:11:12` `1/23:11`）をリンクに。秒のないものが複数あれば選ぶ
async function resolveTypedIds(el) {
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  const nodes = []; while (walker.nextNode()) nodes.push(walker.currentNode);
  for (const tn of nodes) {
    const parts = tn.nodeValue.split(/(\s+)/);
    let changed = false;
    const frag = document.createDocumentFragment();
    for (const p of parts) {
      if (ID_RE.test(p)) {
        const c = await call('resolveId', p);
        let pick = c.length === 1 ? c[0] : null;
        if (c.length > 1) pick = await pickCandidate(c);
        if (pick) { frag.appendChild(chipEl({ label: pick.label, date: pick.date, time: pick.time })); changed = true; continue; }
      }
      frag.appendChild(document.createTextNode(p));
    }
    if (changed) tn.replaceWith(frag);
  }
}
function pickCandidate(cands) {
  return new Promise(async (res) => {
    const items = [];
    for (const c of cands) { const b = await call('getBubble', c.date, c.time); items.push({ ...c, sn: b ? textSnippet(b.text) : '' }); }
    const { back, dlg, close } = dialog(`<div class="s">${t('どれ？')}</div><div class="list">${items.map((c, i) => `<div class="opt" data-i="${i}">${esc(c.label)}<span class="sub">${esc(c.sn)}</span></div>`).join('')}</div>`);
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    $$('.opt', dlg).forEach((el) => { el.onclick = () => done(items[+el.dataset.i]); });
  });
}

// インデックスの入力欄
setupEditor(ixInput, { onEnter: () => commitIx(), onInput: onIxInput });
ixInput.addEventListener('keydown', (e) => {
  if (e.isComposing || e.keyCode === 229) return;
  if ((e.key === '/' || e.key === '／') && !ixHasText()) { e.preventDefault(); openPicker(pickTargets()); }
});
function onIxInput() {
  syncTarget();
  semicolon(ixInput);
}
let committing = false;
// select: 確定した項目を、そのまま追加先にする（続けて ← / + で入れられる）
async function commitIx({ select = false } = {}) {
  if (committing) return;
  committing = true;
  try {
    await resolveTypedIds(ixInput);
    const text = serialize(ixInput, 'group').trim();
    if (!text && !S.draftRefs.length) return;
    const topic = S.filter.kind === 'path' ? S.filter.path : '';
    const id = await safe(() => call('addItem', { text, topic, refs: S.draftRefs.map((r) => ({ date: r.date, time: r.time })) }));
    if (id === FAIL) return;
    ixInput.textContent = '';
    S.draftRefs = []; S.addTo = null;
    renderIxChips();
    await refreshIndex({ scroll: 'bottom' });
    await refreshMarks();
  } finally { committing = false; }
}

// `;` で吹き出しを探して、ID を入れる
function semicolon(el) {
  const sel = getSelection();
  if (!sel.rangeCount) return;
  const r = sel.getRangeAt(0);
  const n = r.startContainer;
  if (n.nodeType !== 3) return;
  const before = n.nodeValue.slice(0, r.startOffset);
  if (!/[;；]$/.test(before)) return;
  n.nodeValue = before.slice(0, -1) + n.nodeValue.slice(r.startOffset);
  const nr = document.createRange(); nr.setStart(n, r.startOffset - 1); nr.collapse(true);
  sel.removeAllRanges(); sel.addRange(nr);
  const saved = nr.cloneRange();
  quickFind().then((pick) => {
    el.focus();
    const s2 = getSelection(); s2.removeAllRanges(); s2.addRange(saved);
    if (pick) insertChips(el, [chipEl({ label: pick.label, date: pick.date, time: pick.time })]);
  });
}
function quickFind() {
  return new Promise((res) => {
    const { back, dlg, close } = dialog(`<input type="text" placeholder="${t('吹き出しを探す')}"><div class="list"></div>`);
    const q = $('input', dlg); const list = $('.list', dlg);
    let opts = []; let act = 0; let timer = null;
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    const render = () => {
      list.innerHTML = opts.map((o, i) => `<div class="opt${i === act ? ' act' : ''}" data-i="${i}"><span class="lk">${esc(o.label)}</span><span class="sub">${esc(o.sn)}</span></div>`).join('');
      $$('.opt', list).forEach((el) => { el.onclick = () => done(opts[+el.dataset.i]); });
    };
    const run = async () => {
      const t = q.value.trim();
      if (!t) { opts = []; render(); return; }
      const r = await call('search', `in:text ${t}`);
      opts = [];
      for (const blk of r.blocks) for (const b of blk.blocks) if (blk.hits.includes(b.time)) {
        opts.push({ date: blk.date, time: b.time, label: b.id || await call('idLabel', blk.date, b.time), sn: textSnippet(b.text) });
        if (opts.length > 40) break;
      }
      act = 0; render();
    };
    q.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(run, 150); });
    q.addEventListener('keydown', (e) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'ArrowDown') { e.preventDefault(); act = Math.min(act + 1, opts.length - 1); render(); }
      else if (e.key === 'ArrowUp') { e.preventDefault(); act = Math.max(act - 1, 0); render(); }
      else if (e.key === 'Enter') { e.preventDefault(); if (opts[act]) done(opts[act]); }
    });
    q.focus();
  });
}

// ---------- トピックを選ぶ（パネル全体が切り替わる） ----------

const pq = $('#pq');
$('#topicBtn').onclick = () => openPicker(null);   // 左上のボタンは、いつも絞り込み
$('#pClose').onclick = () => closePicker();

// / で付ける先: 選んだ項目（Ctrl/Shift）か、追加先の項目。どちらもなければ絞り込み
function pickTargets() {
  const ids = selIds();
  if (ids.length) return ids;
  return S.addTo && S.ix.items.some((i) => i.id === S.addTo) ? [S.addTo] : null;
}
async function openPicker(assign) {
  S.picking = { assign: assign && assign.length ? assign : null, act: 0, rows: [] };
  S.topics = await call('topics');
  document.body.classList.add('picking');
  $('#picker').hidden = false;
  $('#pTitle').textContent = S.picking.assign ? t('トピックを付ける（{n}件）', { n: S.picking.assign.length }) : t('トピック');
  pq.value = '';
  renderPicker();
  pq.focus();
}
function closePicker() {
  if (!S.picking) return;
  S.picking = null;
  document.body.classList.remove('picking');
  $('#picker').hidden = true;
  ixInput.focus();
}
function pickerRows() {
  const q = normTopic(pq.value);
  const ql = q.toLowerCase();
  const rows = [];
  const items = S.ix.items;
  if (!q) {
    if (S.picking.assign) rows.push({ kind: 'unset', name: t('トピックを外す'), spec: true });
    else {
      rows.push({ kind: 'all', name: t('すべて'), count: items.length, spec: true });
      rows.push({ kind: 'none', name: t('トピック未設定'), count: items.filter((i) => !i.topic).length, spec: true });
    }
    rows.push({ sep: true });
  }
  for (const t of S.topics) {
    if (q && !t.path.toLowerCase().includes(ql)) continue;
    const parts = t.path.split('/');
    rows.push({ kind: 'path', path: t.path, name: q ? parts.join(' / ') : parts[parts.length - 1], depth: q ? 0 : parts.length - 1, count: t.count, direct: t.hasChildren ? t.direct : null });
  }
  if (q && !S.topics.some((t) => t.path === q)) rows.push({ kind: 'new', path: q, name: t('＋ 新しいトピック「{x}」', { x: q.split('/').join(' / ') }) });
  return rows;
}
function renderPicker() {
  const P = S.picking;
  P.rows = pickerRows();
  const sel = P.rows.map((r, i) => (r.sep ? -1 : i)).filter((i) => i >= 0);
  if (!sel.includes(P.act)) P.act = sel[0] ?? 0;
  const list = $('#pList');
  list.textContent = '';
  const f = S.filter;
  P.rows.forEach((r, i) => {
    if (r.sep) { const s = document.createElement('div'); s.className = 'psep'; list.appendChild(s); return; }
    const el = document.createElement('div');
    el.className = 'po' + (i === P.act ? ' act' : '') + (r.spec ? ' spec' : '');
    const cur = !P.assign && ((r.kind === f.kind && r.kind !== 'path') || (r.kind === 'path' && f.kind === 'path' && f.path === r.path && !f.direct));
    if (cur) el.classList.add('cur');
    el.style.paddingLeft = `${8 + (r.depth || 0) * 20}px`;
    el.innerHTML = `<span class="nm">${esc(r.name)}</span>${r.direct !== null && r.direct !== undefined && !P.assign ? `<span class="dr${f.kind === 'path' && f.direct && f.path === r.path ? ' act' : ''}" title="${t('下に分けていない項目だけ')}">${t('未細分化')} ${r.direct}</span>` : ''}${r.count !== undefined ? `<span class="c">${r.count}</span>` : ''}`;
    el.onclick = (e) => choosePicker(r, !!e.target.closest('.dr'));
    if (r.kind === 'path') el.oncontextmenu = (e) => { e.preventDefault(); topicMenu(e, r.path); };
    list.appendChild(el);
  });
  const a = $('.po.act', list);
  if (a) a.scrollIntoView({ block: 'nearest' });
}
pq.addEventListener('input', () => { if (S.picking) { S.picking.act = 0; renderPicker(); } });
pq.addEventListener('keydown', (e) => {
  if (e.isComposing || e.keyCode === 229 || !S.picking) return;
  const P = S.picking;
  const sel = P.rows.map((r, i) => (r.sep ? -1 : i)).filter((i) => i >= 0);
  const k = sel.indexOf(P.act);
  if (e.key === 'ArrowDown') { e.preventDefault(); P.act = sel[Math.min(k + 1, sel.length - 1)]; renderPicker(); }
  else if (e.key === 'ArrowUp') { e.preventDefault(); P.act = sel[Math.max(k - 1, 0)]; renderPicker(); }
  else if (e.key === 'Enter') { e.preventDefault(); if (P.rows[P.act]) choosePicker(P.rows[P.act], false); }
  else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closePicker(); }
});
async function choosePicker(r, direct) {
  const P = S.picking;
  if (!P || !r) return;
  if (P.assign) {
    const topic = r.kind === 'unset' ? '' : r.path;
    if (await safe(() => call('setTopic', P.assign, topic)) === FAIL) return;
    toast(topic ? t('「{x}」にした', { x: topic }) : t('トピックを外した'));
    S.ixSel.clear();
    closePicker();
    await refreshIndex();
    return;
  }
  if (r.kind === 'all') S.filter = { kind: 'all' };
  else if (r.kind === 'none') S.filter = { kind: 'none' };
  else S.filter = { kind: 'path', path: r.path, direct: r.kind === 'path' && direct };
  S.ixSel.clear();
  closePicker();
  renderIndex({ scroll: 'bottom' });
}
function topicMenu(e, path) {
  showMenu(e, [
    [t('名前を変える・移す…'), async () => {
      const to = normTopic(await promptBox(t('新しい名前（/ で階層。別の親の下へ移すときは、親から書く）'), path) || '');
      if (!to || to === path) return;
      if (S.topics.some((t) => t.path === to) && !(await confirmBox(t('「{x}」はもうある。一緒にする？', { x: to })))) return;
      if (await safe(() => call('renameTopic', path, to)) === FAIL) return;
      if (S.filter.kind === 'path' && under(S.filter.path, path)) S.filter = { ...S.filter, path: to + S.filter.path.slice(path.length) };
      await afterTopicChange();
    }],
    [t('この下に作る…'), async () => {
      const name = normTopic(await promptBox(t('「{x}」の下に作るトピック', { x: path })) || '');
      if (!name) return;
      pq.value = `${path}/${name}`; S.picking.act = 0; renderPicker(); pq.focus();
    }],
    [t('削除'), async () => {
      const parent = path.includes('/') ? path.slice(0, path.lastIndexOf('/')) : '';
      if (!(await confirmBox(t('トピック「{x}」を削除する？ じかに付いている項目は{p}へ、下のトピックは一つ上へ移る（項目は消えない）', { x: path, p: parent ? `「${parent}」` : t('未設定') })))) return;
      if (await safe(() => call('deleteTopic', path)) === FAIL) return;
      if (S.filter.kind === 'path' && under(S.filter.path, path)) S.filter = { kind: 'all' };
      await afterTopicChange();
    }],
  ]);
}
async function afterTopicChange() {
  S.topics = await call('topics');
  S.ix = await call('indexView');
  renderIndex();
  if (S.picking) renderPicker();
}

// ---------- 検索 ----------

function openSearch() {
  if ($('#dialogs .search')) { $('#dialogs .search').focus(); return; }
  const { back, dlg, close } = dialog(`<input type="text" class="search" placeholder="${esc(t('探す（in:index in:text topic: date: "…" -除く）'))}"><div class="sug"></div><div class="list res"></div>`, { wide: true });
  const q = $('input', dlg); const res = $('.res', dlg); const sug = $('.sug', dlg);
  back._cancel = close;
  let timer = null;
  const run = async () => {
    const qv = q.value;
    suggest();
    if (!qv.trim()) { res.textContent = ''; return; }
    const r = await call('search', qv);
    if (q.value !== qv) return;
    res.textContent = '';
    if (r.items.length) {
      res.insertAdjacentHTML('beforeend', `<div class="sec">${t('インデックス')}</div>`);
      for (const it of r.items) {
        const d = document.createElement('div');
        d.className = 'gres';
        d.innerHTML = `<div>${hl(textSnippet(it.text, 80), r.words)}</div>${it.topic ? `<div class="sub">${hl(it.topic, r.words)}</div>` : ''}`;
        d.onclick = () => {
          close();
          if (!matchFilter(it.topic)) S.filter = { kind: 'all' };
          renderIndex();
          if (isNarrow()) document.body.classList.add('panel-open'); else document.body.classList.remove('nopanel');
          flashItem(it.id);
        };
        res.appendChild(d);
      }
    }
    if (r.blocks.length) {
      res.insertAdjacentHTML('beforeend', `<div class="sec">${t('本文')}</div>`);
      for (const blk of r.blocks) {
        const box = document.createElement('div');
        box.className = 'blk';
        const dh = document.createElement('div');
        dh.className = 'dh'; dh.textContent = blk.date;
        dh.onclick = () => { close(); goTo(blk.date, blk.hits[0]); };
        box.appendChild(dh);
        for (const b of blk.blocks) {
          const ctx = { date: blk.date, links: blk.links, words: r.words, id: b.id, inSearch: true, onSaved: () => loadStream({ keep: true }) };
          if (b.type === 'bubble') box.appendChild(bubbleEl(b, ctx));
          else if (b.type === 'small') box.appendChild(sepEl(b, ctx));
        }
        res.appendChild(box);
      }
    }
    if (!r.items.length && !r.blocks.length) res.innerHTML = `<div class="s">${t('見つからない')}</div>`;
  };
  const suggest = async () => {
    const m = q.value.match(/(\S*)$/);
    const w = m ? m[1] : '';
    let list = [];
    if (/^in:/.test(w)) list = ['in:index', 'in:text'];
    else if (/^topic:/.test(w)) list = (await call('topics')).map((x) => `topic:${x.path}`);
    else if (/^date:/.test(w)) list = [...new Set(S.pages.map((p) => p.slice(0, 7)))].reverse().map((x) => `date:${x}`);
    list = list.filter((x) => x.startsWith(w) && x !== w).slice(0, 20);
    sug.innerHTML = list.map((x) => `<span>${esc(x)}</span>`).join('');
    $$('span', sug).forEach((s) => { s.onclick = () => { q.value = q.value.replace(/(\S*)$/, s.textContent + ' '); q.focus(); run(); }; });
  };
  q.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(run, 150); });
  q.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !e.isComposing) { e.preventDefault(); e.stopPropagation(); close(); } });
  res.addEventListener('click', (e) => onBubbleAreaClick(e, { inSearch: true }));
  q.focus();
}

// ---------- キー ----------

function inEditable(el) { return el && (el.isContentEditable || el.tagName === 'INPUT' || el.tagName === 'TEXTAREA'); }

// Esc: 小さいものから順に閉じる
async function onEscape() {
  if (!$('#viewer').hidden) { $('#viewer').hidden = true; return; }
  if (!$('#menu').hidden) { $('#menu').hidden = true; return; }
  const d = topDialog(); if (d) { d._cancel ? d._cancel() : d.remove(); return; }
  if (!$('#cal').hidden) { $('#cal').hidden = true; return; }
  if (S.picking) { closePicker(); return; }
  if (S.multi) { setMulti(false); return; }
  if (S.addEd) { S.addEd.ed.blur(); return; }
  if (S.addTo) { setAddTo(null); return; }
  if (S.ixSel.size) { setSel([]); return; }
  if (S.topicView) { await setTopicView(false); return; }
  if (S.filter.kind !== 'all') { setFilter({ kind: 'all' }); return; }
  if (S.thread) { await closeThread(); return; }
  if (clearTarget()) return;
  if (S.later) { await setLaterView(false); return; }
  if (document.body.classList.contains('panel-open')) closePanelOverlay();
}

document.addEventListener('keydown', async (e) => {
  if (e.isComposing || e.keyCode === 229) return;
  const k = e.key.toLowerCase();
  const ae = document.activeElement;
  if (e.key === 'Escape') { onEscape(); return; }
  if ((e.key === '/' || e.key === '／') && !e.ctrlKey && !inEditable(ae) && !topDialog()) {
    e.preventDefault(); openPicker(pickTargets()); return;
  }
  if (!e.ctrlKey || e.altKey || e.metaKey) return;
  if (topDialog() && !['f'].includes(k)) return;
  if (k === 'k') { e.preventDefault(); separator('big'); }
  else if (k === 'l') { e.preventDefault(); separator('small'); }
  else if (k === 'i') {
    // 右の入力欄 ⇄ 左の入力欄（左が閉じていれば開く）
    e.preventDefault();
    if (S.picking) closePicker();
    if (ae === ixInput) { input.focus(); if (isNarrow()) closePanelOverlay(); return; }
    if (isNarrow()) document.body.classList.add('panel-open'); else document.body.classList.remove('nopanel');
    ixInput.focus();
    const r = document.createRange(); r.selectNodeContents(ixInput); r.collapse(false); getSelection().removeAllRanges(); getSelection().addRange(r);
  }
  else if (k === 'p') { e.preventDefault(); togglePanel(); }
  else if (k === 'f') { e.preventDefault(); openSearch(); }
  else if (k === 'm') { e.preventDefault(); setMulti(!S.multi); }
});

// ---------- 外からの変更 ----------

let changeTimer = null;
async function onFilesChanged(list) {
  if (S.editing) { S.pendingRefresh = true; return; }
  clearTimeout(changeTimer);
  changeTimer = setTimeout(async () => {
    const all = !list.length;
    const pages = all || list.some((f) => /^\d{4}-\d{2}-\d{2}\.md$/.test(f));
    tipCache.clear();
    if (pages) {
      await refreshPages();
      if (S.date && !S.pages.includes(S.date)) S.date = S.pages[S.pages.length - 1] || null;
      if (!S.date && S.pages.length) S.date = S.pages[S.pages.length - 1];
      await loadStream({ keep: true });
    }
    if (all || list.includes('index.md')) { await refreshIndex(); if (S.picking) { S.topics = await call('topics'); renderPicker(); } }
    if (all || list.includes('index.md') || list.includes('later.md')) {
      await refreshMarks();
      if (!pages && S.later && list.includes('later.md')) await loadStream({ keep: true });
    }
  }, 100);
}
ylog.onChanged((list) => onFilesChanged(list));

// ---------- パネルの幅（境目をドラッグ） ----------

const panel = $('#panel');
function setPanelWidth(w) {
  const max = Math.max(280, Math.floor(window.innerWidth * 0.7));
  w = Math.min(max, Math.max(260, Math.round(w)));
  panel.style.width = `${w}px`;
  return w;
}
$('#resizer').addEventListener('mousedown', (e) => {
  e.preventDefault();
  const x0 = e.clientX; const w0 = panel.getBoundingClientRect().width;
  document.body.classList.add('resizing');
  const move = (ev) => setPanelWidth(w0 + ev.clientX - x0);
  const up = () => {
    document.removeEventListener('mousemove', move); document.removeEventListener('mouseup', up);
    document.body.classList.remove('resizing');
    call('saveUi', { panelWidth: Math.round(panel.getBoundingClientRect().width) });
  };
  document.addEventListener('mousemove', move); document.addEventListener('mouseup', up);
});
$('#resizer').addEventListener('dblclick', () => { panel.style.width = ''; call('saveUi', { panelWidth: null }); });

// ---------- 設定 ----------

async function openSettings() {
  if ($('#dialogs .setg')) return;
  const v = await call('vaultInfo');
  const { back, dlg, close } = dialog(`<div class="setg">
    <h2>${t('設定')}</h2>
    <div class="row"><div class="lbl">${t('日記のフォルダ')}</div>
      <div class="path">${esc(v.dir || '')}</div>
      <div class="btns l"><button class="pick">${t('別のフォルダに変える…')}</button><button class="reveal">${t('フォルダを開く')}</button></div>
      ${v.fixed ? `<div class="s">${t('いまは環境変数 YLOG_DIR のフォルダを使っている')}</div>` : ''}
    </div>
    ${v.recent.length ? `<div class="row"><div class="lbl">${t('前に使ったフォルダ')}</div><div class="list recent">${v.recent.map((d, i) => `<div class="opt" data-i="${i}">${esc(d)}</div>`).join('')}</div></div>` : ''}
    <div class="row"><div class="lbl">${t('言語')}</div>
      <select class="lang"><option value="ja">日本語</option><option value="en">English</option></select></div>
    <div class="row"><div class="lbl">${t('使い方')}</div>
      <div class="btns l"><button class="prac">${t('練習する（触りながら覚える）')}</button></div>
      </div>
    <div class="btns"><button class="cls on">${t('閉じる')}</button></div></div>`);
  back._cancel = () => { close(); input.focus(); };
  $('.cls', dlg).onclick = back._cancel;
  $('.pick', dlg).onclick = () => call('pickVault');
  $('.reveal', dlg).onclick = () => call('revealVault');
  $$('.recent .opt', dlg).forEach((el) => { el.onclick = () => safe(() => call('openVault', v.recent[+el.dataset.i])); });
  const sel = $('.lang', dlg);
  sel.value = LANG;
  sel.onchange = () => call('setLang', sel.value);
  $('.prac', dlg).onclick = () => { close(); offerPractice(); };
  $('.cls', dlg).focus();
}
$('#setBtn').onclick = () => openSettings();

// ---------- 使い方: 初めて開いたとき ----------

// welcome=true: 初めて開いたとき（「あとで」で閉じると、次からは出さない）
function offerPractice({ welcome = false } = {}) {
  if ($('#dialogs .offer') || S.practice) return;
  const { back, dlg, close } = dialog(`<div class="setg offer"><h2>${welcome ? t('ylog へようこそ') : t('練習')}</h2>
    <p>${t('実際に触りながら使い方を覚えられます（5分くらい）。練習で書いたものを残しますか？')}</p>
    <div class="list"><div class="opt keep0"><b>${t('残さない')}</b><span class="sub">${t('練習用の一時フォルダで練習する。本物の日記には書かない。終わると消える。')}</span></div>
    <div class="opt keep1"><b>${t('残す')}</b><span class="sub">${t('いまの日記でそのまま練習する。書いたもの・区切り・印・インデックスの項目は残る。')}</span></div></div>
    <div class="btns"><button class="no">${welcome ? t('あとで') : t('やめる')}</button></div></div>`);
  const seen = () => { if (welcome) call('saveUi', { tutorialSeen: true }); };
  back._cancel = () => { close(); seen(); input.focus(); };
  $('.no', dlg).onclick = back._cancel;
  $('.keep0', dlg).onclick = () => { close(); seen(); call('startPractice'); };
  $('.keep1', dlg).onclick = () => { close(); seen(); startCoach({ keep: true }); };
}

// ---------- 練習（触りながら覚える） ----------
// 段ごとに、光らせる所・説明・「できた」の判定。判定が真になると次へ進む。

const PRACTICE = [
  { el: '#input', text: '下の欄に、いま思っていることを何か書いて Enter で送ってください（改行は Shift+Enter）。',
    done: (c) => more(c, 'bubbles') },
  { el: '#input', text: 'もう一つ書いてみましょう。書いたものは、いつも一番下に足されます。',
    done: (c) => more(c, 'bubbles') },
  { el: '#bigBtn', text: '話が変わったら区切りを入れます。Ctrl+K を押してください（上の「大区切り」でも）。',
    done: (c) => more(c, 'big') },
  { el: '#smallBtn', text: '少しだけ話が変わったときは小区切り。Ctrl+L を押してください。線に乗せると出る × で消せます。',
    done: (c) => more(c, 'small') },
  { el: () => lastBubble(), text: 'あとで見返したい吹き出しに印を付けます。吹き出しにマウスを乗せて、右下の ☆ を押してください。',
    done: (c) => more(c, 'marks') },
  { el: '#ixInput', text: '左はインデックスです。左下の欄に要点や疑問を一言書いて（Enter は押さずに）、右の吹き出しをクリックしてください。その吹き出しへのリンクごと項目になります（Ctrl+クリックなら「あとで整理」の印を残す）。あとから直したり足したりするときは、項目に乗せて出る ✎ を押します（文を直せて、吹き出しをクリックすると足せる。Enter で保存）。項目をクリックすると、指している吹き出しへ飛びます。',
    done: (c) => more(c, 'linked') },
  { el: () => $('#ixInner .ix'), text: '項目にトピック（分類）を付けます。項目に乗せて右上のタグの形を押し、名前を打って Enter（新しく作れます）。/ で階層にできます（例: 練習/はじめて）。',
    done: (c) => more(c, 'topics') },
  { el: '#topicBtn', text: '左上のボタンで、トピックごとに絞り込めます。押してトピックを選び、そのあと「すべて」に戻してください。',
    done: (c) => { if (S.filter.kind === 'path') c.seen = true; return c.seen && S.filter.kind === 'all'; } },
  { el: () => lastBubble(), text: '吹き出しの続きを書けます。吹き出しを Ctrl+クリック（または左に出る ↩）して、下の欄に続きを書いて送ってください。',
    done: (c) => more(c, 'quotes') },
  { el: () => $('#streamInner .b .q'), text: '続きの吹き出しの引用に乗せて「連なり」を押すと、つながった吹き出しだけが並びます。押してみてください。',
    done: () => !!S.thread },
  { el: '#bandClose', text: 'Esc（または ×）で元に戻ります。',
    done: () => !S.thread },
  { el: '#laterBtn', text: '「あとで整理」を押すと、☆ の印を付けた吹き出しだけが出ます。押して、見たら Esc で戻ってください。',
    done: (c) => { if (S.later) c.seen = true; return c.seen && !S.later; } },
  { el: '#searchBtn', text: 'Ctrl+F で検索します。押して何か探し、Esc で閉じてください。',
    done: (c) => { if ($('#dialogs input.search')) c.seen = true; return c.seen && !$('#dialogs input.search'); } },
  { el: '#setBtn', text: 'おしまいです。日記のフォルダや言語は、右上の ⚙ で変えられます。「終わる」で練習用のフォルダを消して、本物の日記に戻ります。',
    keepText: 'おしまいです。日記のフォルダや言語は、右上の ⚙ で変えられます。練習で書いたものは、そのまま残っています（要らなければ右クリックで消せます）。',
    last: true },
];

// 数えるもの。段を始めたときの数と比べて、増えたら「できた」
function counts() {
  return {
    bubbles: $$('#streamInner .b').length, big: $$('#streamInner .sep.big').length, small: $$('#streamInner .sep.sm').length,
    marks: S.marks.later.size, linked: S.ix.items.filter((i) => /\]\(/.test(i.text)).length,
    topics: S.ix.items.filter((i) => i.topic).length, quotes: $$('#streamInner .b .q').length,
  };
}
function more(c, k) { return counts()[k] > c.base[k]; }
function lastBubble() { const l = $$('#streamInner .b'); return l[l.length - 1] || null; }

function startCoach({ keep = false } = {}) {
  if ($('#coach')) return;
  const card = document.createElement('div');
  card.id = 'coach';
  const ring = document.createElement('div');
  ring.id = 'coachRing';
  document.body.append(ring, card);
  let i = 0; let ctx = {};
  let timer = null;
  const finish = () => {
    if (!keep) { call('endPractice'); return; }
    clearInterval(timer); card.remove(); ring.remove(); S.practice = false; document.body.classList.remove('practice'); input.focus();
  };
  const next = () => { if (i < PRACTICE.length - 1) { i++; show(); } };
  const show = () => {
    const st = PRACTICE[i];
    ctx = { base: counts() }; if (st.init) st.init(ctx);
    card.innerHTML = `<div class="hd"><b>${t('練習')}</b><span class="s">${i + 1} / ${PRACTICE.length}</span><span class="sp"></span>
      <button class="tb skip">${t('飛ばす')}</button><button class="tb end">${t('練習をやめる')}</button></div>
      <p>${esc(t(keep && st.keepText ? st.keepText : st.text))}</p>${st.last ? `<div class="btns"><button class="on fin">${t('終わる')}</button></div>` : ''}`;
    $('.skip', card).onclick = next;
    $('.end', card).onclick = finish;
    if (st.last) { $('.skip', card).hidden = true; $('.fin', card).onclick = finish; }
    card.classList.remove('ok');
  };
  let passing = false;
  const tick = () => {
    const st = PRACTICE[i];
    const el = typeof st.el === 'function' ? st.el() : $(st.el);
    if (el && el.offsetParent !== null) {
      const r = el.getBoundingClientRect();
      Object.assign(ring.style, { display: 'block', left: `${r.left - 4}px`, top: `${r.top - 4}px`, width: `${r.width + 8}px`, height: `${r.height + 8}px` });
      // カードは、光らせた所にかぶらない側へ（上にかぶるなら下へ）
      card.classList.toggle('low', r.top < 100 + card.offsetHeight + 10 && r.bottom > 100 && r.right > window.innerWidth - 400);
    } else ring.style.display = 'none';
    if (!passing && st.done && (() => { try { return st.done(ctx); } catch { return false; } })()) {
      passing = true; card.classList.add('ok');
      setTimeout(() => { passing = false; next(); }, 700);
    }
  };
  S.practice = true;
  if (!keep) document.body.classList.add('practice');
  show();
  timer = setInterval(tick, 250);
}

$('#helpBtn').onclick = () => { if (!S.practice) offerPractice(); };

// ---------- 起動 ----------

(async function init() {
  document.documentElement.lang = LANG;
  translateStatic();
  S.dir = await call('dir');
  S.dirUrl = (await call('fileUrl', 'x')).replace(/\/x$/, '');
  const st = await call('settings');
  S.autoCommit = st.indexAutoCommit !== false;
  if (st.panelWidth) setPanelWidth(st.panelWidth);
  await refreshPages();
  S.date = S.pages[S.pages.length - 1] || null;
  const m = await call('marks');
  S.marks = { later: new Set(m.later), classified: m.classified };
  await loadStream({ scroll: 'bottom' });
  await refreshIndex({ scroll: 'bottom' });
  input.focus();
  if (st.practice) startCoach();
  else if (!st.tutorialSeen) offerPractice({ welcome: true });
  if (st.migrated) toast(t('グループ {g}個を インデックスへ移した（{n}項目・元は old-groups/）', { g: st.migrated.groups, n: st.migrated.items }), 5000);
})();
