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

test('グループ: 作る・同じ名前は作れない・行の追加・外す・移す・コピー', () => {
  const { dir, now, st } = mk('2026-12-20T23:30:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  const a = st.createGroup('思考法');
  assert.strictEqual(a, '20261220-233000.md');
  assert.throws(() => st.createGroup('思考法'));
  const b = st.createGroup('料理');
  assert.strictEqual(b, '20261220-233001.md');
  assert.ok(read(dir, a).includes('\n# 思考法\n'));
  st.addLine(a, '好奇心の条件 [1/23:12:40](2026-12-20.md#231240)');
  st.addLine(a, '距離 1/23:20:05 1/23:59');   // 打った ID: 1つに決まるものだけリンク
  st.addLine(a, 'メモだけ');
  st.addBubbles(a, '', [{ date: '2026-12-20', time: '233011' }]);
  let g = st.readGroup(a);
  assert.strictEqual(g.lines[1].keyword, '距離 1/23:59');
  assert.deepStrictEqual(g.lines[1].refs.map((r) => r.time), ['232005']);
  assert.ok(read(dir, a).includes('- 距離 1/23:59 [1/23:20:05](2026-12-20.md#232005)\n'));
  assert.ok(read(dir, a).includes('- [1/23:30:11](2026-12-20.md#233011)\n'));
  st.transferLines(a, [0, 2], b, true);
  assert.deepStrictEqual(st.readGroup(a).lines.map((l) => l.keyword), ['距離 1/23:59', '']);
  assert.deepStrictEqual(st.readGroup(b).lines.map((l) => l.keyword), ['好奇心の条件', 'メモだけ']);
  st.transferLines(b, [0], a, false);
  assert.strictEqual(st.readGroup(b).lines.length, 2);
  assert.strictEqual(st.readGroup(a).lines[2].keyword, '好奇心の条件');
  st.removeLines(a, [0]);
  assert.strictEqual(st.readGroup(a).lines.length, 2);
  st.editLine(b, 1, '書き換えたメモ');
  assert.strictEqual(st.readGroup(b).lines[1].keyword, '書き換えたメモ');
  assert.ok(st.getBubble('2026-12-20', '231240'));  // 元の吹き出しは消えない
  now.add(10);
});

test('下位グループ: 親が2つ・木の組み立て・ぐるぐる回る形を作らせない', () => {
  const { now, st } = mk('2026-12-20T13:00:00+09:00');
  const learn = st.createGroup('学習');
  const think = st.createGroup('思考法');
  const idea = st.createGroup('思想');
  const cur = st.createChildGroup(think, '好奇心');
  st.addChild(learn, think);
  st.addChild(idea, think);
  const t = st.tree();
  assert.deepStrictEqual(t.map((x) => x.name), ['学習', '思想']);
  assert.deepStrictEqual(t[0].children.map((x) => x.name), ['思考法']);
  assert.deepStrictEqual(t[1].children[0].children.map((x) => x.name), ['好奇心']);
  assert.throws(() => st.addChild(cur, learn));
  assert.throws(() => st.addChild(think, think));
  assert.throws(() => st.addChild(cur, think));
  assert.strictEqual(st.canAddChild(learn, cur), true);
  st.removeChild(idea, think);
  assert.deepStrictEqual(st.tree().map((x) => x.name), ['学習', '思想']);
  assert.strictEqual(st.tree()[1].children.length, 0);
  now.add(1);
});

test('下位グループ: 名前を変えると指している行も・削除すると指している行も消える', () => {
  const { dir, st } = mk('2026-12-20T13:00:00+09:00');
  const a = st.createGroup('親A');
  const b = st.createGroup('親B');
  const c = st.createGroup('子');
  st.addChild(a, c); st.addChild(b, c);
  st.renameGroup(c, '新しい子');
  assert.ok(read(dir, a).includes(`- [新しい子](${c})`));
  assert.ok(read(dir, c).includes('name: 新しい子') && read(dir, c).includes('# 新しい子'));
  assert.strictEqual(st.countReferences(c), 2);
  st.deleteGroup(c);
  assert.ok(!fs.existsSync(path.join(dir, c)));
  assert.strictEqual(st.readGroup(a).lines.length, 0);
  assert.strictEqual(st.readGroup(b).lines.length, 0);
});

test('グループ: 入力で子のグループを指す行', () => {
  const { st } = mk('2026-12-20T13:00:00+09:00');
  const a = st.createGroup('A'); const b = st.createGroup('B');
  st.addLine(a, `[B](${b})`);
  assert.strictEqual(st.readGroup(a).lines[0].kind, 'child');
  assert.throws(() => st.addLine(b, `[A](${a})`));
});

test('検索: グループを先に・本文はブロック・フィルター', () => {
  const { dir, st } = mk('2026-12-26T10:00:00+09:00');
  fs.writeFileSync(path.join(dir, '2026-12-20.md'), SAMPLE);
  fs.writeFileSync(path.join(dir, '2026-12-26.md'), '---\ntimezone: +09:00\n---\n\n### 091003\n好奇心の続き\n');
  const g = st.createGroup('好奇心');
  st.addLine(g, '距離 [1/23:20:05](2026-12-20.md#232005)');
  let r = st.search('好奇心');
  assert.deepStrictEqual(r.groups.map((x) => x.name), ['好奇心']);
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-26', '2026-12-20']);
  assert.strictEqual(r.blocks[1].blocks.length, 5);   // 大区切りまでのブロックごと
  assert.deepStrictEqual(r.blocks[1].hits, ['231112']);
  r = st.search('in:text 好奇心');
  assert.strictEqual(r.groups.length, 0);
  r = st.search('in:group 距離');
  assert.strictEqual(r.groups.length, 1); assert.strictEqual(r.blocks.length, 0);
  r = st.search('好奇心 -続き');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-20']);
  r = st.search('date:2026-12-26 好奇心');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-26']);
  r = st.search('date:2026-12-01..2026-12-21 好奇心');
  assert.deepStrictEqual(r.blocks.map((b) => b.date), ['2026-12-20']);
  r = st.search('"遠すぎる＝無関心"');
  assert.deepStrictEqual(r.blocks[0].hits, ['232005']);
  r = st.search('group:好奇心 遠すぎ');
  assert.deepStrictEqual(r.blocks.map((b) => b.hits), [['232005']]);
  const child = st.createChildGroup(g, '子');
  st.addLine(child, '話題 [1/23:30:11](2026-12-20.md#233011)');
  r = st.search('group:好奇心 話題');
  assert.deepStrictEqual(r.blocks.map((b) => b.hits), [['233011']]);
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
