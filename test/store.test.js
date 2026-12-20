'use strict';
// node test/store.test.js
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('assert');
const S = require('../src/store');

let pass = 0; let fail = 0;
function test(name, fn) {
  try { fn(); pass++; } catch (e) { fail++; console.log(`✗ ${name}\n  ${e.stack.split('\n').slice(0, 3).join('\n  ')}`); }
}
function tmpdir() { return fs.mkdtempSync(path.join(process.env.TMPDIR || os.tmpdir(), 'ylog-test-')); }
function clock(iso) {
  let t = new Date(iso).getTime();
  const c = () => new Date(t);
  c.set = (s) => { t = new Date(s).getTime(); };
  c.add = (sec) => { t += sec * 1000; };
  return c;
}
function mk(iso) { const dir = tmpdir(); const now = clock(iso); return { dir, now, st: S.createStore(dir, { now }) }; }
const read = (dir, f) => fs.readFileSync(path.join(dir, f), 'utf8');

const SAMPLE = `---
timezone: +09:00
created: 2026-12-20T21:11:30+09:00
---

### 231112
好奇心はどのように生まれるのか。

### 231240
でも全く知らないものは気にならない。  
少し知っているものの隣にある未知が、一番気になる。

### 231502
[1/23:12:40](#231240) 既知との距離が近すぎても遠すぎてもだめ。

-

### 232005
近すぎる＝退屈、遠すぎる＝無関心。

---

### 233011
話題が変わった。
`;

test('読み書きして元に戻る', () => {
  const p = S.parsePage(SAMPLE);
  assert.strictEqual(S.serializePage(p), SAMPLE);
});

test('吹き出しの見出し ### 231240 と、行末スペース2つ', () => {
  const p = S.parsePage(SAMPLE);
  const b = p.blocks[1];
  assert.strictEqual(b.type, 'bubble');
  assert.strictEqual(b.time, '231240');
  assert.strictEqual(b.text, 'でも全く知らないものは気にならない。\n少し知っているものの隣にある未知が、一番気になる。');
  assert.deepStrictEqual(p.blocks.map((x) => x.type), ['bubble', 'bubble', 'bubble', 'small', 'bubble', 'big', 'bubble']);
});

test('仕様にないブロックが残る', () => {
  const t = SAMPLE.replace('-\n\n', '-\n\n> 引用文\n> 二行目\n\n## 見出し\n\n');
  const p = S.parsePage(t);
  assert.ok(p.blocks.some((b) => b.type === 'raw' && b.text === '> 引用文\n> 二行目'));
  assert.strictEqual(S.serializePage(p), t);
});

test('書く: 最初のページを作る・空行はまとめる', () => {
  const { dir, st } = mk('2026-12-20T21:11:30+09:00');
  const r = st.appendBubble('一行目\n\n\n二行目');
  assert.deepStrictEqual(r, { date: '2026-12-20', time: '211130' });
  const t = read(dir, '2026-12-20.md');
  assert.ok(t.startsWith('---\ntimezone: +09:00\ncreated: 2026-12-20T21:11:30+09:00\n---\n\n### 211130\n一行目  \n二行目\n'));
});

test('同じ秒の衝突は +1 秒', () => {
  const { st } = mk('2026-12-20T21:11:30+09:00');
  st.appendBubble('a'); st.appendBubble('b'); const r = st.appendBubble('c');
  assert.strictEqual(r.time, '211132');
});

test('日付またぎ: 0時すぎは同じページ・翌日として読む', () => {
  const { now, st } = mk('2026-12-20T23:50:00+09:00');
  st.appendBubble('夜');
  now.set('2026-12-21T00:10:00+09:00');
  const r = st.appendBubble('0時すぎ');
  assert.strictEqual(r.date, '2026-12-20');
  const p = st.readPage('2026-12-20');
  assert.deepStrictEqual(p.blocks.map((b) => b.day), [0, 1]);
});

test('Ctrl+K: 最新が今日より前なら今日のページを作る（先頭に --- を入れない）', () => {
  const { dir, now, st } = mk('2026-12-20T23:50:00+09:00');
  st.appendBubble('夜');
  now.set('2026-12-21T00:10:00+09:00');
  const r = st.addSeparator('big');
  assert.deepStrictEqual(r, { date: '2026-12-21', created: true });
  assert.ok(!/\n---\n\n/.test(read(dir, '2026-12-21.md').split('---\n').slice(2).join('---\n')));
  assert.strictEqual(st.readPage('2026-12-21').blocks.length, 0);
  st.appendBubble('翌日');
  assert.strictEqual(st.latestPage(), '2026-12-21');
});

test('Ctrl+K / Ctrl+L: 同じ種類を重ねない・Ctrl+L は日付をまたがない', () => {
  const { now, st } = mk('2026-12-20T10:00:00+09:00');
  st.appendBubble('a');
  st.addSeparator('big'); st.addSeparator('big');
  st.addSeparator('small'); st.addSeparator('small');
  assert.deepStrictEqual(st.readPage('2026-12-20').blocks.map((b) => b.type), ['bubble', 'big', 'small']);
  now.set('2026-12-22T10:00:00+09:00');
  st.addSeparator('small');
  assert.deepStrictEqual(st.listPages(), ['2026-12-20']);
});

test('リンクの形: 同じページは #231240、別のページはファイル名つき・読むときはどちらも', () => {
  assert.strictEqual(S.linkTarget('2026-12-20', '2026-12-20', '231240'), '#231240');
  assert.strictEqual(S.linkTarget('2026-12-21', '2026-12-20', '231240'), '2026-12-20.md#231240');
  assert.deepStrictEqual(S.parseTarget('#231240'), { file: null, time: '231240' });
  assert.deepStrictEqual(S.parseTarget('2026-12-20.md#231240'), { file: '2026-12-20.md', time: '231240' });
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  assert.strictEqual(st.linkFor('2026-12-21', '2026-12-20', '231240'), '[1/23:12:40](2026-12-20.md#231240)');
  assert.strictEqual(st.linkFor('2026-12-20', '2026-12-20', '231240'), '[1/23:12:40](#231240)');
  const v = st.pageView('2026-12-20');
  assert.strictEqual(v.links['#231240'].exists, true);
  assert.strictEqual(v.links['#231240'].date, '2026-12-20');
  assert.strictEqual(st.linkInfo(null, '2026-12-20.md#231240').exists, true);
});

test('IDの解決（秒あり・なし・複数・ない）', () => {
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE.replace('### 232005', '### 231201'));
  assert.deepStrictEqual(st.resolveId('1/23:12:40').map((x) => x.time), ['231240']);
  assert.deepStrictEqual(st.resolveId('1/23:12').map((x) => x.time), ['231240', '231201']);
  assert.deepStrictEqual(st.resolveId('1/23:11').map((x) => x.label), ['1/23:11:12']);
  assert.deepStrictEqual(st.resolveId('1/23:59:59'), []);
  assert.deepStrictEqual(st.resolveId('2/23:11:12'), []);
  assert.deepStrictEqual(st.resolveId('これは違う'), []);
});

test('ページ番号は日記のある日だけ数える', () => {
  const { dir, st } = mk('2026-12-26T10:00:00+09:00');
  for (const d of ['2026-12-20', '2026-12-24', '2026-12-26']) fs.writeFileSync(path.join(dir, `${d}.md`), '---\ntimezone: +09:00\n---\n');
  assert.strictEqual(st.pageNumber('2026-12-24'), 2);
  assert.strictEqual(st.idLabel('2026-12-26', '091003'), '3/09:10:03');
});

test('編集で時刻（ID）は変わらない・削除はそのブロックだけ', () => {
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  st.editBubble('2026-12-20', '231240', '書き換えた\n二行');
  assert.strictEqual(st.getBubble('2026-12-20', '231240').text, '書き換えた\n二行');
  st.deleteBubble('2026-12-20', '231112');
  const p = st.readPage('2026-12-20');
  assert.strictEqual(p.blocks.length, 6);
  assert.ok(read(dir, '2026-12-20.md').includes('### 231240\n書き換えた  \n二行\n'));
});

test('添付: 時刻の名前・衝突は +1 秒・リンクの文字は元の名前', () => {
  const { dir, st } = mk('2026-12-20T14:15:00+09:00');
  const a = st.saveAttachment({ data: [1, 2, 3], name: 'shot.PNG' });
  const b = st.saveAttachment({ data: [1], name: 'x.png' });
  assert.strictEqual(a.file, '20261220-141500.png');
  assert.strictEqual(a.md, '![](20261220-141500.png)');
  assert.strictEqual(b.file, '20261220-141501.png');
  const src = path.join(dir, '資料.pdf'); fs.writeFileSync(src, 'pdf');
  const c = st.saveAttachment({ srcPath: src });
  assert.strictEqual(c.md, '[資料.pdf](20261220-141500.pdf)');
  assert.ok(fs.existsSync(src));
});

const GROUP = `---
name: 思考法
type: group
created: 2026-12-20T13:05:00+09:00
---

# 思考法

- 好奇心の条件 [1/23:12:40](2026-12-20.md#231240) [3/09:10:03](2026-12-26.md#091003)
- 距離 [1/23:20:05](2026-12-20.md#232005)
- [2/18:03:11](2026-12-24.md#180311)
- [好奇心](20261221-090000.md)
- あとで本と比べる
`;

test('グループ: 読み書きして元に戻る・行の形', () => {
  const g = S.parseGroup(GROUP, '20261220-130500.md');
  assert.strictEqual(S.serializeGroup(g), GROUP);
  assert.strictEqual(g.name, '思考法');
  assert.deepStrictEqual(g.lines.map((l) => l.kind), ['item', 'item', 'item', 'child', 'item']);
  assert.strictEqual(g.lines[0].keyword, '好奇心の条件');
  assert.strictEqual(g.lines[0].refs.length, 2);
  assert.strictEqual(g.lines[2].keyword, '');
  assert.strictEqual(g.lines[3].file, '20261221-090000.md');
  assert.deepStrictEqual(g.lines[4].refs, []);
});

const INDEX = `---
type: index
---

### 20261220-180000 · 思考法/疑問
言語化と理解は同じか？  
二行目 [1/23:12:40](2026-12-20.md#231240)

### 20261220-180100
IDだけの項目でもいい
`;

test('インデックス: 読み書きして元に戻る・見出しにトピック', () => {
  const ix = S.parseIndex(INDEX);
  assert.strictEqual(S.serializeIndex(ix), INDEX);
  assert.strictEqual(ix.items.length, 2);
  assert.strictEqual(ix.items[0].id, '20261220-180000');
  assert.strictEqual(ix.items[0].topic, '思考法/疑問');
  assert.strictEqual(ix.items[0].text, '言語化と理解は同じか？\n二行目 [1/23:12:40](2026-12-20.md#231240)');
  assert.strictEqual(ix.items[1].topic, '');
  assert.strictEqual(S.normTopic(' 思考法 // 疑問 /'), '思考法/疑問');
  assert.strictEqual(S.normTopic('a · b'), 'a ・ b');
});

test('インデックス: 新規・追加・時系列は変わらない・ID は作った時刻', () => {
  const { dir, now, st } = mk('2026-12-20T23:40:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  const a = st.addItem({ text: '好奇心の条件', refs: [{ date: '2026-12-20', time: '231240' }] });
  assert.strictEqual(a, '20261220-234000');
  const b = st.addItem({ text: 'IDなし', topic: '思考法' });
  assert.strictEqual(b, '20261220-234001');     // 同じ秒は +1 秒
  now.add(60);
  const c = st.addItem({ refs: [{ date: '2026-12-20', time: '232005' }] });
  assert.throws(() => st.addItem({ text: '  ' }));
  st.addRefs(a, [{ date: '2026-12-20', time: '232005' }, { date: '2026-12-20', time: '231240' }]);
  let ix = st.readIndex();
  assert.strictEqual(ix.items[0].text, '好奇心の条件 [1/23:12:40](2026-12-20.md#231240) [1/23:20:05](2026-12-20.md#232005)');
  assert.strictEqual(ix.items[2].text, '[1/23:20:05](2026-12-20.md#232005)');
  st.setTopic([a, c], '思考法/好奇心');
  st.editItem(b, '書き換えた');
  ix = st.readIndex();
  assert.deepStrictEqual(ix.items.map((i) => i.id), [a, b, c]);   // 分類しても順は変わらない
  assert.deepStrictEqual(ix.items.map((i) => i.topic), ['思考法/好奇心', '思考法', '思考法/好奇心']);
  assert.ok(read(dir, 'index.md').includes(`### ${a} · 思考法/好奇心\n好奇心の条件 [1/23:12:40]`));
  // 分類済み: 項目から指されている吹き出し
  assert.deepStrictEqual(st.classified(), { '2026-12-20#231240': 1, '2026-12-20#232005': 2 });
  st.deleteItems([c]);
  assert.deepStrictEqual(st.classified(), { '2026-12-20#231240': 1, '2026-12-20#232005': 1 });
  assert.ok(st.getBubble('2026-12-20', '232005'));   // 吹き出しは消えない
});

test('トピック: 階層・数・じかに・名前順・名前変更・移動・統合・削除', () => {
  const { st } = mk('2026-12-20T10:00:00+09:00');
  const ids = [
    st.addItem({ text: 'a', topic: '思考法' }),
    st.addItem({ text: 'b', topic: '思考法/疑問' }),
    st.addItem({ text: 'c', topic: '思考法/疑問/言語化' }),
    st.addItem({ text: 'd', topic: '思考法/記憶/復習' }),
    st.addItem({ text: 'e' }),
    st.addItem({ text: 'f', topic: 'あいう' }),
  ];
  const t = st.topics();
  assert.deepStrictEqual(t.map((x) => x.path), ['あいう', '思考法', '思考法/記憶', '思考法/記憶/復習', '思考法/疑問', '思考法/疑問/言語化']);
  const g = (p) => t.find((x) => x.path === p);
  assert.deepStrictEqual([g('思考法').count, g('思考法').direct, g('思考法').hasChildren], [4, 1, true]);
  assert.deepStrictEqual([g('思考法/記憶').count, g('思考法/記憶').direct], [1, 0]);
  // 名前変更（下もついてくる）
  st.renameTopic('思考法/疑問', '思考法/問い');
  assert.deepStrictEqual(st.readIndex().items.map((i) => i.topic), ['思考法', '思考法/問い', '思考法/問い/言語化', '思考法/記憶/復習', '', 'あいう']);
  // 別の親へ移す
  st.renameTopic('思考法/問い', 'あいう/問い');
  assert.strictEqual(st.readIndex().items[2].topic, 'あいう/問い/言語化');
  assert.throws(() => st.renameTopic('あいう', 'あいう/下'));
  // 統合（同じ名前へ）
  assert.strictEqual(st.topicExists('思考法/記憶'), true);
  st.renameTopic('あいう/問い', '思考法/記憶');
  assert.deepStrictEqual(st.readIndex().items.map((i) => i.topic), ['思考法', '思考法/記憶', '思考法/記憶/言語化', '思考法/記憶/復習', '', 'あいう']);
  // 削除: その段だけ抜く
  st.deleteTopic('思考法/記憶');
  assert.deepStrictEqual(st.readIndex().items.map((i) => i.topic), ['思考法', '思考法', '思考法/言語化', '思考法/復習', '', 'あいう']);
  st.deleteTopic('あいう');
  assert.strictEqual(st.readIndex().items[5].topic, '');
  st.setTopic([ids[0]], '');
  assert.strictEqual(st.readIndex().items[0].topic, '');
  assert.deepStrictEqual(st.readIndex().items.map((i) => i.id), ids);
});

test('あとで整理: 印・外す・全部外す・登録とは別', () => {
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  const x = { date: '2026-12-20', time: '232005' };
  const y = { date: '2026-12-20', time: '231112' };
  st.setLater([x, y], true);
  st.setLater([x], true);
  assert.strictEqual(read(dir, 'later.md'), '---\ntype: later\n---\n\n- [1/23:11:12](2026-12-20.md#231112)\n- [1/23:20:05](2026-12-20.md#232005)\n');
  assert.deepStrictEqual(st.laterView().map((s) => s.blocks.map((b) => b.time)), [['231112', '232005']]);
  st.addItem({ text: '登録', refs: [x] });
  assert.deepStrictEqual(st.marks().later, ['2026-12-20#231112', '2026-12-20#232005']);   // 登録しても印は残る
  st.setLater([x], false);
  assert.deepStrictEqual(st.marks().later, ['2026-12-20#231112']);
  st.clearLater();
  assert.deepStrictEqual(st.readLater(), []);
});

test('連なり: 先頭のリンクだけを続きとみなす・日付をまたぐ・時系列', () => {
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  fs.writeFileSync(path.join(dir, '2026-12-21.md'), `---
timezone: +09:00
---

### 090000
[1/23:15:02](2026-12-20.md#231502) 翌日の続き

### 090100
途中のリンク [1/23:11:12](2026-12-20.md#231112) は続きではない

### 090200
[2/09:00:00](#090000) さらに続き
`);
  const keys = (v) => v.map((s) => s.blocks.map((b) => `${s.date.slice(8)}#${b.time}`)).flat();
  assert.deepStrictEqual(keys(st.threadView('2026-12-21', '090200')), ['20#231240', '20#231502', '21#090000', '21#090200']);
  assert.deepStrictEqual(keys(st.threadView('2026-12-20', '231112')), ['20#231112']);
  assert.deepStrictEqual(S.replyTargets('2026-12-21', '[a](#090000) [b](2026-12-20.md#231112) 本文 [c](#1)'), [{ date: '2026-12-21', time: '090000' }, { date: '2026-12-20', time: '231112' }]);
});

test('移行: グループ → インデックス（名前はトピック・子は 親/子）・元は old-groups へ', () => {
  const { dir, st } = mk('2026-12-21T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  fs.writeFileSync(path.join(dir, '20261220-130500.md'), GROUP);
  fs.writeFileSync(path.join(dir, '20261221-090000.md'), '---\nname: 好奇心\ntype: group\ncreated: 2026-12-21T09:00:00+09:00\n---\n\n# 好奇心\n\n- 距離 [1/23:20:05](2026-12-20.md#232005)\n');
  fs.writeFileSync(path.join(dir, '20261222-090000.md'), '---\nname: 空\ntype: group\ncreated: 2026-12-22T09:00:00+09:00\n---\n\n# 空\n');
  const r = st.migrateGroups();
  assert.deepStrictEqual(r, { groups: 3, items: 5 });
  const ix = st.readIndex();
  assert.deepStrictEqual(ix.items.map((i) => i.topic), ['思考法', '思考法', '思考法', '思考法', '思考法/好奇心']);
  assert.strictEqual(ix.items[0].text, '好奇心の条件 [1/23:12:40](2026-12-20.md#231240) [3/09:10:03](2026-12-26.md#091003)');
  assert.strictEqual(ix.items[3].text, 'あとで本と比べる');
  assert.deepStrictEqual(ix.items.map((i) => i.id).slice(0, 2), ['20261220-130500', '20261220-130501']);
  assert.ok(!fs.existsSync(path.join(dir, '20261220-130500.md')));
  assert.strictEqual(read(dir, 'old-groups/20261220-130500.md'), GROUP);
  assert.ok(fs.existsSync(path.join(dir, 'old-groups/20261222-090000.md')));
  assert.deepStrictEqual(st.migrateGroups(), { groups: 0, items: 0 });   // 2回目は何もしない
});

test('検索: インデックスを先に・本文はブロック・フィルター', () => {
  const { dir, st } = mk('2026-12-26T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  fs.writeFileSync(path.join(dir, '2026-12-26.md'), '---\ntimezone: +09:00\n---\n\n### 091003\n好奇心の続き\n');
  st.addItem({ text: '好奇心の距離', topic: '思考法/好奇心', refs: [{ date: '2026-12-20', time: '232005' }] });
  let r = st.search('好奇心');
  assert.deepStrictEqual(r.items.map((x) => x.text.slice(0, 6)), ['好奇心の距離']);
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-26', '2026-12-20']);
  assert.strictEqual(r.blocks[1].blocks.length, 5);   // 大区切りまでのブロックごと
  assert.deepStrictEqual(r.blocks[1].hits, ['231112']);
  r = st.search('in:text 好奇心');
  assert.strictEqual(r.items.length, 0);
  r = st.search('in:index 距離');
  assert.strictEqual(r.items.length, 1); assert.strictEqual(r.blocks.length, 0);
  r = st.search('好奇心 -続き');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-20']);
  r = st.search('date:2026-12-26 好奇心');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-26']);
  r = st.search('date:2026-12-01..2026-12-21 好奇心');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-20']);
  r = st.search('"遠すぎる＝無関心"');
  assert.deepStrictEqual(r.blocks[0].hits, ['232005']);
  r = st.search('topic:思考法 遠すぎ');
  assert.deepStrictEqual(r.blocks.map((b) => b.hits), [['232005']]);
  r = st.search('topic:料理 遠すぎ');
  assert.deepStrictEqual(r.blocks, []);
  assert.deepStrictEqual(st.search('').blocks, []);
});

test('別のアプリが同時に変えても壊さない（毎回読み直す）', () => {
  const { dir, st } = mk('2026-12-20T10:00:00+09:00');
  st.appendBubble('a');
  const f = path.join(dir, '2026-12-20.md');
  fs.appendFileSync(f, '\n外から足した行\n');
  st.appendBubble('b');
  assert.ok(read(dir, '2026-12-20.md').includes('外から足した行'));
});

console.log(`${pass} 通過 / ${fail} 失敗`);
process.exit(fail ? 1 : 0);
