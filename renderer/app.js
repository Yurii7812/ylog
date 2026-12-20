'use strict';
/* global ylog */
// ylog の画面。ファイルの読み書きは、全部 main（src/store.js）に頼む。

const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const call = (name, ...a) => ylog.call(name, ...a);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const LINK_RE = /(!?)\[([^\]\n]*)\]\(([^)\s]*)\)/g;
const ID_RE = /^(\d+)\/(\d{1,2}):(\d{2})(?::(\d{2}))?$/;
const GROUP_RE = /^\d{8}-\d{6}\.md$/;
const isImg = (f) => /\.(png|jpe?g|gif|webp|bmp|svg|avif)$/i.test(f);
const hm = (t) => `${t.slice(0, 2)}:${t.slice(2, 4)}`;
const colon = (t) => `${t.slice(0, 2)}:${t.slice(2, 4)}:${t.slice(4, 6)}`;
const FOLDER = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="M3 6.5A1.5 1.5 0 0 1 4.5 5H9l2 2.5h8.5A1.5 1.5 0 0 1 21 9v9.5a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 18.5z"/></svg>';

const S = {
  dir: '', dirUrl: '', pages: [], date: null, view: null,
  quotes: [], atts: [],
  multi: false, picked: new Map(), // key `${date}#${time}` → {date,time}
  tab: 'groups', group: null, gview: null, expanded: new Set(), flashFile: null,
  recent: [], sort: { by: 'inserted', dir: 'desc' }, insertedAt: {},
  lineSel: new Set(), lineAnchor: null, lineClip: null,
  editing: 0, pendingRefresh: false, groupsCache: [],
};

// ---------- 小物 ----------

let toastTimer = null;
function toast(msg) {
  const t = $('#toast');
  t.textContent = msg; t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, 1600);
}
const FAIL = Symbol('fail');
async function safe(fn) {
  try { return await fn(); } catch (e) { toast(e.message); return FAIL; }
}
const fileUrl = (f) => `${S.dirUrl}/${encodeURIComponent(f)}`;
const isNarrow = () => window.innerWidth < 760;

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

function bubbleEl(b, ctx) {
  const row = document.createElement('div');
  row.className = 'r';
  row.dataset.date = ctx.date; row.dataset.time = b.time;
  const hb = document.createElement('span');
  hb.className = 'hb'; hb.textContent = '↩'; hb.title = '引用（Ctrl+クリック）';
  const el = document.createElement('div');
  el.className = 'b';
  if (S.picked.has(`${ctx.date}#${b.time}`)) el.classList.add('sel');
  fillBubble(el, b, ctx);
  row.append(hb, el);
  el._b = b; el._ctx = ctx;
  return row;
}
function fillBubble(el, b, ctx) {
  const { quotes, rest } = splitQuotes(b.text);
  let html = '';
  for (const q of quotes) {
    const info = ctx.links[q.target];
    const bt = q.target.match(/^(?:(\d{4}-\d{2}-\d{2})\.md)?#(\d{6})$/);
    const date = bt[1] || ctx.date;
    const sn = info ? (info.exists ? info.snippet : '（見つからない）') : q.label;
    html += `<div class="q" data-date="${date}" data-time="${bt[2]}">${esc(sn || q.label)}</div>`;
  }
  html += '<div class="tx">' + rest.split('\n').map((l) => renderLine(l, ctx)).join('<br>') + '</div>';
  html += `<div class="t" title="${esc(ctx.id || '')}">${hm(b.time)}</div>`;
  el.innerHTML = html;
}

function sepEl(b, ctx) {
  const d = document.createElement('div');
  d.className = b.type === 'big' ? 'big' : 'sm';
  d.title = b.type === 'big' ? '---' : '-';
  d.dataset.index = b.index; d.dataset.type = b.type; d.dataset.date = ctx.date;
  return d;
}

// ---------- ページ ----------

async function refreshPages() { S.pages = await call('listPages'); }

async function loadPage(date, { scroll = 'bottom', keep = false } = {}) {
  if (!date) { S.date = null; S.view = null; renderStream(); return; }
  const st = $('#stream');
  const atBottom = st.scrollHeight - st.scrollTop - st.clientHeight < 40;
  const prevTop = st.scrollTop;
  S.date = date;
  S.view = await call('pageView', date);
  renderStream();
  if (keep) { if (atBottom) st.scrollTop = st.scrollHeight; else st.scrollTop = prevTop; }
  else if (scroll === 'bottom') st.scrollTop = st.scrollHeight;
  else if (scroll) flashBubble(date, scroll);
}

function renderStream() {
  const inner = $('#streamInner');
  inner.textContent = '';
  $('#dateLabel').textContent = S.date || '—';
  const i = S.pages.indexOf(S.date);
  $('#prev').disabled = i <= 0;
  $('#next').disabled = i < 0 || i >= S.pages.length - 1;
  if (!S.view) return;
  const pill = document.createElement('div');
  pill.className = 'pill'; pill.textContent = S.date;
  inner.appendChild(pill);
  for (const b of S.view.blocks) {
    const ctx = { date: S.date, links: S.view.links, id: b.id };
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

function flashBubble(date, time) {
  const row = $(`#stream .r[data-date="${date}"][data-time="${time}"]`);
  if (!row) return;
  row.scrollIntoView({ block: 'center' });
  const b = $('.b', row);
  b.classList.add('flash');
  setTimeout(() => b.classList.remove('flash'), 1000);
}

async function goTo(date, time) {
  await refreshPages();
  if (!S.pages.includes(date)) { toast('見つからない'); return; }
  if (S.date !== date) await loadPage(date, { scroll: time });
  else flashBubble(date, time);
  if (isNarrow()) closePanelOverlay();
}

// ---------- 吹き出しの操作 ----------

function bubbleFromEl(el) { const b = el.closest('.b'); return b && b._b ? b : null; }

$('#stream').addEventListener('click', (e) => onBubbleAreaClick(e));
function onBubbleAreaClick(e) {
  const t = e.target;
  const hbEl = t.closest('.hb');
  if (hbEl) { const b = $('.b', hbEl.parentElement); addQuote(b._ctx.date, b._b.time); return; }
  const bEl = bubbleFromEl(t);
  if (!bEl) return;
  if (bEl.querySelector('.ed')) return; // 編集中
  const date = bEl._ctx.date; const time = bEl._b.time;
  if (S.multi) { togglePick(date, time, bEl); return; }
  if (e.ctrlKey) { e.preventDefault(); addQuote(date, time); return; }
  if (t.closest('.t')) { copyId(bEl); return; }
  const lk = t.closest('.lk, .q');
  if (lk) {
    if (lk.dataset.time) goTo(lk.dataset.date, lk.dataset.time);
    else if (lk.dataset.group) openGroup(lk.dataset.group);
    else if (lk.dataset.url) window.open(lk.dataset.url);
    return;
  }
  if (t.matches('img.att')) { openViewer(fileUrl(t.dataset.file)); return; }
  const fc = t.closest('.fc');
  if (fc) { call('openFile', fc.dataset.file); return; }
  if (String(getSelection()).length) return;
  startEdit(bEl);
}

async function copyId(bEl) {
  const id = await call('idLabel', bEl._ctx.date, bEl._b.time);
  await navigator.clipboard.writeText(id);
  toast('コピーした');
}

async function addQuote(date, time) {
  if (S.quotes.some((q) => q.date === date && q.time === time)) return;
  const b = await call('getBubble', date, time);
  const snippet = b ? textSnippet(b.text) : '';
  S.quotes.push({ date, time, snippet });
  renderChips();
  $('#input').focus();
}
function textSnippet(t) {
  const s = t.replace(LINK_RE, (_, img, label) => (img ? '' : label)).replace(/\s+/g, ' ').trim();
  return s.length > 30 ? s.slice(0, 30) + '…' : s;
}

function startEdit(bEl) {
  const b = bEl._b; const ctx = bEl._ctx;
  S.editing++;
  const ed = document.createElement('div');
  ed.className = 'ed'; ed.contentEditable = 'true'; ed.spellcheck = false;
  fillEditor(ed, b.text, ctx.date);
  bEl.textContent = '';
  bEl.appendChild(ed);
  let done = false;
  const finish = async (save) => {
    if (done) return; done = true;
    S.editing--;
    if (save) {
      const text = serialize(ed, ctx.date);
      if (text !== b.text) {
        await safe(() => call('editBubble', ctx.date, b.time, text));
        b.text = text;
        if (ctx.onSaved) ctx.onSaved();
      }
    }
    const info = ctx.date === S.date && S.view ? S.view.links : ctx.links;
    fillBubble(bEl, b, { ...ctx, links: info || {} });
    if (save && ctx.date === S.date && !ctx.inSearch) await loadPage(S.date, { keep: true });
    if (!S.editing && S.pendingRefresh) { S.pendingRefresh = false; onFilesChanged([]); }
  };
  setupEditor(ed, { onEnter: () => finish(true), onEsc: () => finish(false) });
  ed.addEventListener('blur', () => setTimeout(() => { if (!ed.contains(document.activeElement)) finish(true); }, 0));
  ed.focus();
  const r = document.createRange(); r.selectNodeContents(ed); r.collapse(false);
  getSelection().removeAllRanges(); getSelection().addRange(r);
}

async function deleteBubbles(items) {
  const ok = await confirmBox(items.length > 1 ? `${items.length}個の吹き出しを削除する？` : 'この吹き出しを削除する？');
  if (!ok) return;
  for (const it of items) await safe(() => call('deleteBubble', it.date, it.time));
  S.picked.clear();
  await refreshPages();
  if (S.date) await loadPage(S.pages.includes(S.date) ? S.date : S.pages[S.pages.length - 1], { keep: true });
}

$('#stream').addEventListener('contextmenu', (e) => {
  const sep = e.target.closest('.big, .sm');
  if (sep) {
    e.preventDefault();
    showMenu(e, [['削除', async () => {
      await safe(() => call('deleteBlockAt', sep.dataset.date, +sep.dataset.index, sep.dataset.type));
      await loadPage(S.date, { keep: true });
    }]]);
    return;
  }
  const bEl = bubbleFromEl(e.target);
  if (!bEl) return;
  e.preventDefault();
  const it = { date: bEl._ctx.date, time: bEl._b.time };
  const items = S.multi && S.picked.size ? [...S.picked.values()] : [it];
  showMenu(e, [
    ['引用', () => items.forEach((x) => addQuote(x.date, x.time))],
    ['グループに入れる…', () => putInGroup(items)],
    ['編集', () => startEdit(bEl), S.multi],
    ['複数選択', () => setMulti(true)],
    ['削除', () => deleteBubbles(items)],
  ]);
});

// 複数選択モード
function setMulti(on) {
  S.multi = on;
  document.body.classList.toggle('multi', on);
  if (!on) { S.picked.clear(); $$('.b.sel').forEach((b) => b.classList.remove('sel')); }
  $('#selband').hidden = !on;
  updateBand();
}
function togglePick(date, time, bEl) {
  const k = `${date}#${time}`;
  if (S.picked.has(k)) { S.picked.delete(k); bEl.classList.remove('sel'); } else { S.picked.set(k, { date, time }); bEl.classList.add('sel'); }
  updateBand();
}
function updateBand() { $('#selCount').textContent = `${S.picked.size}個 選択中`; }
$('#selQuote').onclick = () => { [...S.picked.values()].forEach((x) => addQuote(x.date, x.time)); setMulti(false); };
$('#selGroup').onclick = async () => { if (S.picked.size) { await putInGroup([...S.picked.values()]); setMulti(false); } };
$('#selDelete').onclick = async () => { if (S.picked.size) { await deleteBubbles([...S.picked.values()]); setMulti(false); } };
$('#selClose').onclick = () => setMulti(false);

async function putInGroup(items) {
  const r = await pickGroup({ title: 'グループに入れる', keyword: true });
  if (!r) return;
  await safe(() => call('addBubbles', r.file, r.keyword, items));
  markInserted(r.file);
  toast(`「${r.name}」に入れた`);
  await refreshPanel();
}

// ---------- 入力バー ----------

const input = $('#input');
setupEditor(input, { onEnter: send, allowImage: true });

function renderChips() {
  const box = $('#chips');
  box.textContent = '';
  S.quotes.forEach((q, i) => {
    const c = document.createElement('span');
    c.className = 'chip';
    c.innerHTML = `<span>↩ ${esc(q.snippet)}</span><span class="x" title="外す">×</span>`;
    $('.x', c).onclick = () => { S.quotes.splice(i, 1); renderChips(); };
    box.appendChild(c);
  });
  S.atts.forEach((a, i) => {
    const c = document.createElement('span');
    c.className = 'chip';
    c.innerHTML = (a.image ? `<img src="${esc(fileUrl(a.file))}" alt="">` : '') + `<span>${esc(a.name)}</span><span class="x" title="外す">×</span>`;
    $('.x', c).onclick = () => { S.atts.splice(i, 1); renderChips(); };
    box.appendChild(c);
  });
}
function addAtt(a) { if (a && typeof a === 'object') { S.atts.push(a); renderChips(); } }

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
    const wasLatest = !S.date || S.date === S.pages[S.pages.length - 1];
    const r = await call('appendBubble', body);
    input.textContent = '';
    S.quotes = []; S.atts = []; renderChips();
    await refreshPages();
    if (wasLatest || S.date === r.date) await loadPage(r.date, { scroll: 'bottom' });
    else toast(`${r.date.slice(5)} に追加した`);
  } catch (e) { toast(e.message); } finally { sending = false; }
}

async function separator(kind) {
  const latestBefore = S.pages[S.pages.length - 1];
  const r = await safe(() => call('addSeparator', kind));
  if (r === FAIL) return;
  await refreshPages();
  if (r.created) await loadPage(r.date, { scroll: 'bottom' });
  else if (S.date === r.date || S.date === latestBefore || !S.date) await loadPage(r.date, { scroll: 'bottom' });
  else if (r.added) toast(`${r.date.slice(5)} に追加した`);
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
$('#today').onclick = async () => { await refreshPages(); loadPage(S.pages[S.pages.length - 1]); };
$('#searchBtn').onclick = () => openSearch();
$('#panelBtn').onclick = () => togglePanel();

let calMonth = null;
$('#dateLabel').onclick = (e) => {
  e.stopPropagation();
  const cal = $('#cal');
  if (!cal.hidden) { cal.hidden = true; return; }
  const d = S.date || new Date().toISOString().slice(0, 10);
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
  let h = `<div class="mh"><span id="cPrev">‹</span><b>${y}年${m}月</b><span id="cNext">›</span></div><div class="grid">`;
  for (const w of '月火水木金土日') h += `<div class="wd">${w}</div>`;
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
  $$('.d.has', cal).forEach((el) => { el.onclick = () => { cal.hidden = true; loadPage(el.dataset.d); }; });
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

function confirmBox(msg) {
  return new Promise((res) => {
    const { back, dlg, close } = dialog(`<div>${esc(msg)}</div><div class="btns"><button class="no">やめる</button><button class="yes on">はい</button></div>`);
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
    const { back, dlg, close } = dialog(`<div class="s">${esc(title)}</div><input type="text"><div class="btns"><button class="no">やめる</button><button class="yes on">決める</button></div>`);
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

// グループを選ぶ（検索つき・新しいグループも）
function pickGroup({ title, keyword, exclude } = {}) {
  return new Promise(async (res) => {
    const groups = (await call('listGroups')).filter((g) => !exclude || !exclude.has(g.file));
    const { back, dlg, close } = dialog(`<div class="s">${esc(title)}</div><input type="text" class="gq" placeholder="グループを探す">
      <div class="list"></div>${keyword ? '<input type="text" class="kw" placeholder="キーワード（なくてもいい）">' : ''}`);
    const q = $('.gq', dlg); const list = $('.list', dlg); const kw = $('.kw', dlg);
    let act = 0; let opts = [];
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    const choose = async (o) => {
      if (!o) return;
      let file = o.file; let name = o.name;
      if (o.create) {
        file = await safe(() => call('createGroup', o.name));
        if (file === FAIL) return;
      }
      done({ file, name, keyword: kw ? kw.value.trim() : '' });
    };
    const render = () => {
      const t = q.value.trim().toLowerCase();
      opts = groups.filter((g) => !t || g.name.toLowerCase().includes(t)).map((g) => ({ file: g.file, name: g.name }));
      if (t && !groups.some((g) => g.name === q.value.trim())) opts.push({ create: true, name: q.value.trim() });
      if (!t) opts.push({ create: true, name: '', hint: true });
      act = Math.min(act, opts.length - 1);
      list.innerHTML = opts.map((o, i) => `<div class="opt${i === act ? ' act' : ''}" data-i="${i}">${o.create ? (o.hint ? '<span class="s">＋ 新しいグループ（名前を打つ）</span>' : `＋ 新しいグループ「${esc(o.name)}」`) : esc(o.name)}</div>`).join('');
      $$('.opt', list).forEach((el) => { el.onclick = () => { const o = opts[+el.dataset.i]; if (o.hint) q.focus(); else choose(o); }; });
    };
    q.addEventListener('input', () => { act = 0; render(); });
    const keys = (e) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'ArrowDown') { e.preventDefault(); act = Math.min(act + 1, opts.length - 1); render(); }
      else if (e.key === 'ArrowUp') { e.preventDefault(); act = Math.max(act - 1, 0); render(); }
      else if (e.key === 'Enter') { e.preventDefault(); const o = opts[act]; if (o && !o.hint) choose(o); }
    };
    q.addEventListener('keydown', keys);
    if (kw) kw.addEventListener('keydown', keys);
    render();
    q.focus();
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
  if (!lk) { tip.hidden = true; return; }
  const k = `${lk.dataset.date}#${lk.dataset.time}`;
  let txt = tipCache.get(k);
  if (txt === undefined) {
    const b = await call('getBubble', lk.dataset.date, lk.dataset.time);
    txt = b ? `${lk.dataset.date}　${textSnippet(b.text)}` : '見つからない';
    tipCache.set(k, txt);
  }
  if (!lk.matches(':hover')) return;
  tip.textContent = txt; tip.hidden = false;
  const r = lk.getBoundingClientRect();
  tip.style.left = `${Math.max(4, Math.min(r.left, innerWidth - tip.offsetWidth - 4))}px`;
  tip.style.top = `${r.top - tip.offsetHeight - 4 < 0 ? r.bottom + 4 : r.top - tip.offsetHeight - 4}px`;
});

// ---------- パネル ----------

function togglePanel() {
  if (isNarrow()) {
    if (document.body.classList.contains('panel-open')) closePanelOverlay();
    else { document.body.classList.add('panel-open'); document.body.classList.remove('nopanel'); }
  } else document.body.classList.toggle('nopanel');
}
function closePanelOverlay() { document.body.classList.remove('panel-open'); }
$('#scrim').onclick = closePanelOverlay;
$('#tabRecent').onclick = () => { S.tab = 'recent'; S.group = null; renderPanel(); };
$('#tabGroups').onclick = () => { S.tab = 'groups'; S.group = null; renderPanel(); };

function saveUi() { call('saveUi', { recent: S.recent, sort: S.sort, insertedAt: S.insertedAt }); }
function markInserted(file) { S.insertedAt[file] = Date.now(); saveUi(); }

async function refreshPanel() {
  if (S.group) await renderGroup({ keepScroll: true }); else await renderPanel();
}

async function renderPanel() {
  $('#tabRecent').classList.toggle('on', S.tab === 'recent');
  $('#tabGroups').classList.toggle('on', S.tab === 'groups');
  if (S.group) return renderGroup();
  const body = $('#panelBody');
  const groups = await call('listGroups');
  S.groupsCache = groups;
  if (S.tab === 'recent') {
    const names = new Map(groups.map((g) => [g.file, g.name]));
    S.recent = S.recent.filter((f) => names.has(f));
    body.innerHTML = '<div class="tree recent"></div>';
    const box = $('.tree', body);
    for (const f of S.recent) {
      const n = document.createElement('div');
      n.className = 'node'; n.textContent = names.get(f);
      n.onclick = () => openGroup(f);
      box.appendChild(n);
    }
    return;
  }
  const t = await call('tree');
  const created = new Map(groups.map((g) => [g.file, g.created]));
  const key = (n) => (S.sort.by === 'inserted' ? (S.insertedAt[n.file] || Date.parse(created.get(n.file)) || 0) : (Date.parse(created.get(n.file)) || 0));
  t.sort((a, b) => (S.sort.dir === 'desc' ? key(b) - key(a) : key(a) - key(b)));
  const sortLabel = `${S.sort.by === 'inserted' ? '入れた順' : '作った順'} ${S.sort.dir === 'desc' ? '↓' : '↑'}`;
  body.innerHTML = `<div class="listtools"><button class="sb" title="並べ方">${S.sort.by === 'inserted' ? '入れた順' : '作った順'}</button><button class="sd" title="昇順／降順">${S.sort.dir === 'desc' ? '↓' : '↑'}</button><span class="sp"></span><button class="add" title="新しいグループ">＋</button></div><div class="tree"></div>`;
  void sortLabel;
  $('.sb', body).onclick = () => { S.sort.by = S.sort.by === 'inserted' ? 'created' : 'inserted'; saveUi(); renderPanel(); };
  $('.sd', body).onclick = () => { S.sort.dir = S.sort.dir === 'desc' ? 'asc' : 'desc'; saveUi(); renderPanel(); };
  $('.add', body).onclick = async () => {
    const name = await promptBox('新しいグループの名前');
    if (name) { await safe(() => call('createGroup', name)); renderPanel(); }
  };
  const box = $('.tree', body);
  const walk = (nodes, depth, parent, pathKey) => {
    for (const n of nodes) {
      const k = `${pathKey}/${n.file}`;
      const el = document.createElement('div');
      el.className = 'node';
      el.style.paddingLeft = `${8 + depth * 22}px`;
      const open = S.expanded.has(k);
      el.innerHTML = `<span class="tw">${n.children.length ? (open ? '▼' : '▶') : ''}</span><span>${esc(n.name)}</span><span class="cnt">${n.count || ''}</span>`;
      el.dataset.file = n.file; el.dataset.key = k;
      $('.tw', el).onclick = (e) => { e.stopPropagation(); if (!n.children.length) return; if (open) S.expanded.delete(k); else S.expanded.add(k); renderPanel(); };
      el.onclick = () => openGroup(n.file);
      el.oncontextmenu = (e) => { e.preventDefault(); treeMenu(e, n, parent); };
      el.draggable = true;
      el.ondragstart = (e) => { e.dataTransfer.setData('text/ylog-group', n.file); e.dataTransfer.effectAllowed = 'link'; };
      el.ondragover = (e) => { if (e.dataTransfer.types.includes('text/ylog-group')) { e.preventDefault(); el.classList.add('drop'); } };
      el.ondragleave = () => el.classList.remove('drop');
      el.ondrop = async (e) => {
        el.classList.remove('drop');
        const child = e.dataTransfer.getData('text/ylog-group');
        if (!child || child === n.file) return;
        e.preventDefault(); e.stopPropagation();
        const r = await safe(() => call('addChild', n.file, child));
        if (r !== FAIL) { S.expanded.add(k); renderPanel(); }
      };
      if (S.flashFile === n.file) el.classList.add('flash');
      box.appendChild(el);
      if (open) walk(n.children, depth + 1, n.file, k);
    }
  };
  walk(t, 0, null, '');
  if (S.flashFile) {
    const el = $(`.node.flash`, box);
    if (el) el.scrollIntoView({ block: 'center' });
    const f = S.flashFile; S.flashFile = null;
    setTimeout(() => { $$('.node.flash').forEach((x) => { if (x.dataset.file === f) x.classList.remove('flash'); }); }, 1500);
  }
}

function treeMenu(e, n, parent) {
  showMenu(e, [
    ['下位グループを作る…', async () => {
      const name = await promptBox(`「${n.name}」の下に作るグループの名前`);
      if (name && (await safe(() => call('createChildGroup', n.file, name))) !== FAIL) { expandTo(n.file); renderPanel(); }
    }],
    ['親を足す…', async () => {
      const r = await pickGroup({ title: `「${n.name}」の親にするグループ`, exclude: new Set([n.file]) });
      if (r && (await safe(() => call('addChild', r.file, n.file))) !== FAIL) renderPanel();
    }],
    ['この親から外す', async () => { await safe(() => call('removeChild', parent, n.file)); renderPanel(); }, !parent],
    ['名前を変える', async () => {
      const name = await promptBox('新しい名前', n.name);
      if (name && name !== n.name) { await safe(() => call('renameGroup', n.file, name)); renderPanel(); }
    }],
    ['削除', async () => {
      const c = await call('countReferences', n.file);
      const ok = await confirmBox(`「${n.name}」を削除する？${c ? `（ほかのグループの ${c} か所の行も消える）` : ''}`);
      if (ok) { await safe(() => call('deleteGroup', n.file)); S.recent = S.recent.filter((f) => f !== n.file); saveUi(); renderPanel(); }
    }],
  ]);
}

// ある グループ を木の中で開いた状態にする（最初に見つかった場所）
async function expandTo(file) {
  const t = await call('tree');
  const find = (nodes, pathKey, chain) => {
    for (const n of nodes) {
      const k = `${pathKey}/${n.file}`;
      if (n.file === file) return chain;
      const r = find(n.children, k, [...chain, k]);
      if (r) return r;
    }
    return null;
  };
  const chain = find(t, '', []) || [];
  for (const k of chain) S.expanded.add(k);
}

async function openGroup(file) {
  S.group = file; S.tab = 'groups'; S.lineSel.clear();
  S.recent = [file, ...S.recent.filter((f) => f !== file)].slice(0, 30);
  saveUi();
  if (isNarrow()) { document.body.classList.add('panel-open'); }
  else document.body.classList.remove('nopanel');
  $('#tabRecent').classList.remove('on'); $('#tabGroups').classList.add('on');
  await renderGroup({ focus: true });
}
async function backToList() {
  const f = S.group;
  S.group = null; S.lineSel.clear();
  await expandTo(f);
  S.flashFile = f;
  renderPanel();
}

async function renderGroup({ focus, keepScroll } = {}) {
  const v = await call('groupView', S.group);
  if (!v) { S.group = null; return renderPanel(); }
  S.gview = v;
  const body = $('#panelBody');
  const oldList = $('.glist', body);
  const oldTop = oldList ? oldList.scrollTop : 0;
  const oldAtBottom = oldList ? oldList.scrollHeight - oldList.scrollTop - oldList.clientHeight < 30 : true;
  const keepInput = $('.gin', body) && S.group === body.dataset.group ? $('.gin', body) : null;
  body.dataset.group = S.group;
  body.innerHTML = `<div class="ghead"><button class="back" title="一覧へ">◀</button><b>${esc(v.name)}</b></div><div class="glist"><div class="inner"></div></div><div class="clipband" hidden></div>`;
  $('.back', body).onclick = backToList;
  const inner = $('.glist .inner', body);
  v.lines.forEach((l, i) => {
    if (l.kind === 'blank') return;
    const el = document.createElement('div');
    el.dataset.i = i;
    if (l.kind === 'child') {
      el.className = 'gl child' + (l.exists ? '' : ' missing');
      el.innerHTML = `${FOLDER}<span>${esc(l.name)}</span>`;
    } else {
      el.className = 'gl';
      const ids = l.refs.map((r) => {
        const info = v.links[`${r.file}#${r.time}`];
        return `<span class="lk${info && !info.exists ? ' bad' : ''}" data-date="${r.file.slice(0, 10)}" data-time="${r.time}">${esc(r.label)}</span>`;
      }).join('');
      el.innerHTML = `<div class="row"><span class="kw">${esc(l.keyword)}</span>${ids ? `<span class="ids">${ids}</span>` : ''}</div>`;
    }
    if (S.lineSel.has(i)) el.classList.add('sel');
    inner.appendChild(el);
  });
  // 入力欄（中身は残す）
  let gin = keepInput;
  if (!gin) {
    gin = document.createElement('div');
    gin.className = 'ed f gin'; gin.contentEditable = 'true'; gin.spellcheck = false; gin.dataset.ph = 'キーワードと ID（; で探す）';
    setupEditor(gin, { onEnter: () => addGroupLine(gin), onInput: () => semicolon(gin) });
  }
  body.appendChild(gin);
  renderClipBand();
  layoutLines();
  const list = $('.glist', body);
  if (keepScroll && !oldAtBottom) list.scrollTop = oldTop; else list.scrollTop = list.scrollHeight;
  if (focus) { gin.focus(); }
}

// 1行に収まるか測って、収まらなければ2段
function layoutLines() {
  for (const el of $$('#panelBody .gl:not(.child)')) {
    el.classList.remove('two');
    const kw = $('.kw', el); const ids = $('.ids', el);
    if (!kw || !ids || !kw.textContent) continue;
    if (kw.scrollWidth > kw.clientWidth + 1) el.classList.add('two');
  }
}
new ResizeObserver(() => { if (S.group) layoutLines(); }).observe($('#panel'));

function renderClipBand() {
  const band = $('#panelBody .clipband');
  if (!band) return;
  if (!S.lineClip) { band.hidden = true; return; }
  band.hidden = false;
  band.innerHTML = `<span>${S.lineClip.lines.length}行 ${S.lineClip.move ? '切り取り中' : 'コピー中'}</span><button title="取り消す">×</button>`;
  $('button', band).onclick = () => { S.lineClip = null; renderClipBand(); };
}

async function addGroupLine(gin) {
  // 打った ID の、秒のないもの: 複数あれば選ぶ
  const walker = document.createTreeWalker(gin, NodeFilter.SHOW_TEXT);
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
  const text = serialize(gin, 'group').replace(/\n/g, ' ').trim();
  if (!text) return;
  const r = await safe(() => call('addLine', S.group, text));
  if (r === FAIL) return;
  if (/\]\(\d{4}-\d{2}-\d{2}\.md#/.test(text)) markInserted(S.group);
  gin.textContent = '';
  await renderGroup({ focus: true });
}

function pickCandidate(cands) {
  return new Promise(async (res) => {
    const items = [];
    for (const c of cands) { const b = await call('getBubble', c.date, c.time); items.push({ ...c, sn: b ? textSnippet(b.text) : '' }); }
    const { back, dlg, close } = dialog(`<div class="s">どれ？</div><div class="list">${items.map((c, i) => `<div class="opt" data-i="${i}">${esc(c.label)}<span class="sub">${esc(c.sn)}</span></div>`).join('')}</div>`);
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    $$('.opt', dlg).forEach((el) => { el.onclick = () => done(items[+el.dataset.i]); });
  });
}

// `;` で探す
function semicolon(gin) {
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
  quickFind().then(async (pick) => {
    gin.focus();
    const s2 = getSelection(); s2.removeAllRanges(); s2.addRange(saved);
    if (!pick) return;
    if (pick.group) {
      const ok = await safe(() => call('addChild', S.group, pick.group));
      if (ok !== FAIL) await renderGroup({ focus: true });
    } else insertChips(gin, [chipEl({ label: pick.label, date: pick.date, time: pick.time })]);
  });
}
function quickFind() {
  return new Promise((res) => {
    const { back, dlg, close } = dialog('<input type="text" placeholder="探す（グループ・吹き出し）"><div class="list"></div>');
    const q = $('input', dlg); const list = $('.list', dlg);
    let opts = []; let act = 0; let timer = null;
    const done = (v) => { close(); res(v); };
    back._cancel = () => done(null);
    const render = () => {
      list.innerHTML = opts.map((o, i) => `<div class="opt${i === act ? ' act' : ''}" data-i="${i}">${o.group ? FOLDER + ' ' + esc(o.name) : `<span class="lk">${esc(o.label)}</span><span class="sub">${esc(o.sn)}</span>`}</div>`).join('');
      $$('.opt', list).forEach((el) => { el.onclick = () => done(opts[+el.dataset.i]); });
    };
    const run = async () => {
      const t = q.value.trim();
      if (!t) { opts = []; render(); return; }
      const r = await call('search', t);
      opts = [];
      for (const g of r.groups) if (g.file !== S.group) opts.push({ group: g.file, name: g.name });
      for (const blk of r.blocks) for (const b of blk.blocks) if (blk.hits.includes(b.time)) {
        const label = await call('idLabel', blk.date, b.time);
        opts.push({ date: blk.date, time: b.time, label, sn: textSnippet(b.text) });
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

// グループの行: 押す・選ぶ
$('#panelBody').addEventListener('click', (e) => {
  if (!S.group) return;
  const lk = e.target.closest('.lk[data-time]');
  const el = e.target.closest('.gl');
  if (!el || el.querySelector('.ed')) return;
  const i = +el.dataset.i;
  if (lk && !e.ctrlKey && !e.shiftKey) { goTo(lk.dataset.date, lk.dataset.time); return; }
  if (el.classList.contains('child') && !e.ctrlKey && !e.shiftKey) { const l = S.gview.lines[i]; if (l.exists) openGroup(l.file); return; }
  if (e.shiftKey && S.lineAnchor !== null) {
    const [a, b] = [Math.min(S.lineAnchor, i), Math.max(S.lineAnchor, i)];
    S.lineSel = new Set(); for (let k = a; k <= b; k++) if (S.gview.lines[k] && S.gview.lines[k].kind !== 'blank') S.lineSel.add(k);
  } else if (e.ctrlKey) { if (S.lineSel.has(i)) S.lineSel.delete(i); else S.lineSel.add(i); S.lineAnchor = i; }
  else { const only = S.lineSel.size === 1 && S.lineSel.has(i); S.lineSel = only ? new Set() : new Set([i]); S.lineAnchor = i; }
  $$('#panelBody .gl').forEach((x) => x.classList.toggle('sel', S.lineSel.has(+x.dataset.i)));
  if (S.lineSel.size) document.activeElement.blur();
});
$('#panelBody').addEventListener('contextmenu', (e) => {
  if (!S.group) return;
  const el = e.target.closest('.gl');
  if (!el) return;
  e.preventDefault();
  const i = +el.dataset.i;
  if (!S.lineSel.has(i)) { S.lineSel = new Set([i]); $$('#panelBody .gl').forEach((x) => x.classList.toggle('sel', S.lineSel.has(+x.dataset.i))); }
  const idx = [...S.lineSel].sort((a, b) => a - b);
  showMenu(e, [
    ['編集', () => editLine(el, i), idx.length > 1],
    ['移す…', () => moveLinesTo(idx, true)],
    ['コピー…', () => moveLinesTo(idx, false)],
    ['外す', async () => { await safe(() => call('removeLines', S.group, idx)); S.lineSel.clear(); renderGroup({ keepScroll: true }); }],
  ]);
});

function editLine(el, i) {
  const l = S.gview.lines[i];
  let md;
  if (l.kind === 'child') md = `[${l.name}](${l.file})`;
  else md = [l.keyword, ...l.refs.map((r) => `[${r.label}](${r.file}#${r.time})`)].filter(Boolean).join(' ');
  S.editing++;
  const ed = document.createElement('div');
  ed.className = 'ed'; ed.contentEditable = 'true'; ed.spellcheck = false;
  fillEditor(ed, md, null);
  el.textContent = ''; el.appendChild(ed);
  let done = false;
  const finish = async (save) => {
    if (done) return; done = true; S.editing--;
    if (save) {
      const text = serialize(ed, 'group').replace(/\n/g, ' ').trim();
      if (text && text !== md) await safe(() => call('editLine', S.group, i, text));
    }
    renderGroup({ keepScroll: true });
  };
  setupEditor(ed, { onEnter: () => finish(true), onEsc: () => finish(false) });
  ed.addEventListener('blur', () => setTimeout(() => { if (!ed.contains(document.activeElement)) finish(true); }, 0));
  ed.focus();
  const r = document.createRange(); r.selectNodeContents(ed); r.collapse(false); getSelection().removeAllRanges(); getSelection().addRange(r);
}

async function moveLinesTo(idx, move) {
  const r = await pickGroup({ title: move ? '移す先のグループ' : 'コピーする先のグループ' });
  if (!r) return;
  const from = S.group;
  if (await safe(() => call('transferLines', from, idx, r.file, move)) === FAIL) return;
  markInserted(r.file);
  S.lineSel.clear();
  toast(`「${r.name}」へ${move ? '移した' : 'コピーした'}`);
  renderGroup({ keepScroll: true });
}

async function clipLines(move) {
  const idx = [...S.lineSel].sort((a, b) => a - b);
  const lines = await call('getLines', S.group, idx);
  S.lineClip = { move, from: S.group, idx, lines };
  renderClipBand();
}
async function pasteLines() {
  const c = S.lineClip;
  if (!c || !S.group) return;
  let r;
  if (c.move) r = await safe(() => call('transferLines', c.from, c.idx, S.group, true));
  else r = await safe(() => call('pasteLines', S.group, c.lines));
  if (r === FAIL) return;
  markInserted(S.group);
  if (c.move) S.lineClip = null;
  S.lineSel.clear();
  renderGroup();
}

// ---------- 検索 ----------

function openSearch() {
  if ($('#dialogs .search')) { $('#dialogs .search input').focus(); return; }
  const { back, dlg, close } = dialog('<input type="text" class="search"><div class="sug"></div><div class="list res"></div>', { wide: true });
  const q = $('input', dlg); const res = $('.res', dlg); const sug = $('.sug', dlg);
  back._cancel = close;
  let timer = null;
  const run = async () => {
    const t = q.value;
    suggest();
    if (!t.trim()) { res.textContent = ''; return; }
    const r = await call('search', t);
    if (q.value !== t) return;
    res.textContent = '';
    if (r.groups.length) {
      res.insertAdjacentHTML('beforeend', '<div class="sec">グループ</div>');
      for (const g of r.groups) {
        const d = document.createElement('div');
        d.className = 'gres';
        d.innerHTML = `<div>${hl(g.name, r.words)}</div>${g.lines.length ? `<div class="sub">${g.lines.map((x) => hl(x, r.words)).join('　')}</div>` : ''}`;
        d.onclick = () => { close(); openGroup(g.file); };
        res.appendChild(d);
      }
    }
    if (r.blocks.length) {
      res.insertAdjacentHTML('beforeend', '<div class="sec">本文</div>');
      for (const blk of r.blocks) {
        const box = document.createElement('div');
        box.className = 'blk';
        const dh = document.createElement('div');
        dh.className = 'dh'; dh.textContent = blk.date;
        dh.onclick = () => { close(); goTo(blk.date, blk.hits[0]); };
        box.appendChild(dh);
        for (const b of blk.blocks) {
          const ctx = { date: blk.date, links: blk.links, words: r.words, id: b.id, inSearch: true, onSaved: () => { if (S.date === blk.date) loadPage(S.date, { keep: true }); } };
          if (b.type === 'bubble') box.appendChild(bubbleEl(b, ctx));
          else if (b.type === 'small') box.appendChild(sepEl(b, ctx));
        }
        res.appendChild(box);
      }
    }
    if (!r.groups.length && !r.blocks.length) res.innerHTML = '<div class="s">見つからない</div>';
  };
  const suggest = async () => {
    const m = q.value.match(/(\S*)$/);
    const w = m ? m[1] : '';
    let list = [];
    if (/^in:/.test(w)) list = ['in:group', 'in:text'];
    else if (/^group:/.test(w)) list = (await call('listGroups')).map((g) => `group:${g.name}`);
    else if (/^date:/.test(w)) list = [...new Set(S.pages.map((p) => p.slice(0, 7)))].reverse().map((x) => `date:${x}`);
    list = list.filter((x) => x.startsWith(w) && x !== w).slice(0, 20);
    sug.innerHTML = list.map((x) => `<span>${esc(x)}</span>`).join('');
    $$('span', sug).forEach((s) => { s.onclick = () => { q.value = q.value.replace(/(\S*)$/, s.textContent + ' '); q.focus(); run(); }; });
  };
  q.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(run, 150); });
  q.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !e.isComposing) { e.preventDefault(); close(); } });
  res.addEventListener('click', (e) => {
    const t = e.target;
    const bEl = bubbleFromEl(t);
    if (!bEl || bEl.querySelector('.ed')) return;
    if (t.closest('.t')) { copyId(bEl); return; }
    const lk = t.closest('.lk, .q');
    if (lk) { if (lk.dataset.time) { close(); goTo(lk.dataset.date, lk.dataset.time); } else if (lk.dataset.group) { close(); openGroup(lk.dataset.group); } return; }
    if (t.matches('img.att')) { openViewer(fileUrl(t.dataset.file)); return; }
    const fc = t.closest('.fc'); if (fc) { call('openFile', fc.dataset.file); return; }
    if (e.ctrlKey) { addQuote(bEl._ctx.date, bEl._b.time); return; }
    if (String(getSelection()).length) return;
    startEdit(bEl);
  });
  q.focus();
}

// ---------- キー ----------

function inEditable(el) { return el && (el.isContentEditable || el.tagName === 'INPUT' || el.tagName === 'TEXTAREA'); }

document.addEventListener('keydown', async (e) => {
  if (e.isComposing || e.keyCode === 229) return;
  const k = e.key.toLowerCase();
  const ae = document.activeElement;
  if (e.key === 'Escape') {
    if (!$('#viewer').hidden) { $('#viewer').hidden = true; return; }
    if (!$('#menu').hidden) { $('#menu').hidden = true; return; }
    const d = topDialog(); if (d) { d._cancel ? d._cancel() : d.remove(); return; }
    if (!$('#cal').hidden) { $('#cal').hidden = true; return; }
    if (S.multi) { setMulti(false); return; }
    if (S.lineSel.size) { S.lineSel.clear(); $$('#panelBody .gl.sel').forEach((x) => x.classList.remove('sel')); return; }
    if (document.body.classList.contains('panel-open')) { closePanelOverlay(); return; }
    return;
  }
  if (!e.ctrlKey || e.altKey || e.metaKey) return;
  if (topDialog() && !['f'].includes(k)) return;
  if (k === 'k') { e.preventDefault(); separator('big'); }
  else if (k === 'l') { e.preventDefault(); separator('small'); }
  else if (k === 'i') { e.preventDefault(); input.focus(); }
  else if (k === 'p') { e.preventDefault(); togglePanel(); }
  else if (k === 'f') { e.preventDefault(); openSearch(); }
  else if (k === 'm') { e.preventDefault(); setMulti(!S.multi); }
  else if (S.group && (k === 'x' || k === 'c') && S.lineSel.size && !inEditable(ae)) { e.preventDefault(); clipLines(k === 'x'); }
  else if (S.group && k === 'v' && S.lineClip) {
    const gin = $('#panelBody .gin');
    const inGin = ae === gin;
    if (!inEditable(ae) || (inGin && !gin.textContent.trim())) { e.preventDefault(); pasteLines(); }
  }
});

// ---------- 外からの変更 ----------

let changeTimer = null;
async function onFilesChanged(list) {
  if (S.editing) { S.pendingRefresh = true; return; }
  clearTimeout(changeTimer);
  changeTimer = setTimeout(async () => {
    await refreshPages();
    tipCache.clear();
    if (S.date && (!list.length || list.includes(`${S.date}.md`) || list.some((f) => /^\d{4}-\d{2}-\d{2}\.md$/.test(f)))) {
      if (S.pages.includes(S.date)) await loadPage(S.date, { keep: true });
      else await loadPage(S.pages[S.pages.length - 1]);
    } else if (!S.date && S.pages.length) await loadPage(S.pages[S.pages.length - 1]);
    else renderStream();
    if (list.some((f) => /^\d{8}-\d{6}\.md$/.test(f)) || !list.length) await refreshPanel();
  }, 100);
}
ylog.onChanged((list) => onFilesChanged(list));

// ---------- 起動 ----------

(async function init() {
  S.dir = await call('dir');
  S.dirUrl = (await call('fileUrl', 'x')).replace(/\/x$/, '');
  const st = await call('settings');
  S.recent = st.recent || []; if (st.sort) S.sort = st.sort; S.insertedAt = st.insertedAt || {};
  await refreshPages();
  await loadPage(S.pages[S.pages.length - 1] || null);
  await renderPanel();
  input.focus();
})();
