-- データ管理（純粋な Lua）の試験。nvim -l test/core_test.lua
local root = arg[0]:match('(.*)/test/') or '.'
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. root .. '/test/?.lua;' .. package.path
local t = require('lib')

-- 純粋な Lua であることを確かめる: vim の見えない環境で読み込む（触れたら失敗）
local pure_env = setmetatable({}, { __index = function(_, k)
  if k == 'vim' then error('データ管理の部分で vim.* を使っている', 2) end
  return _G[k]
end })
local function load_pure(mod)
  local chunk = assert(loadfile(root .. '/lua/' .. mod:gsub('%.', '/') .. '.lua'))
  setfenv(chunk, pure_env)
  local m = chunk()
  package.loaded[mod] = m
  return m
end
local text = load_pure('ordoch.core.text')
local parse = load_pure('ordoch.core.parse')
local journal = load_pure('ordoch.core.journal')
local edit = load_pure('ordoch.core.edit')
local rel = load_pure('ordoch.core.rel')
load_pure('ordoch.core.rename')
local merge = load_pure('ordoch.core.merge')
local Sync = load_pure('ordoch.core.sync')
load_pure('ordoch.core.thread')
local Mcp = load_pure('ordoch.core.mcp')
local Index = load_pure('ordoch.core.index')

local function split(s)
  local out = {}
  for l in (s .. '\n'):gmatch('(.-)\n') do out[#out + 1] = l end
  return out
end

-- 見出しの判定
t.eq({ parse.heading('## 読書について') }, { 2, '読書について' }, '名前つき ##')
t.eq({ parse.heading('##') }, { 2, nil }, '## だけ')
t.eq({ parse.heading('##   ') }, { 2, nil }, '## と空白だけ')
t.eq({ parse.heading('### 実践') }, { 3, '実践' }, '###')
t.eq({ parse.heading('# 2026-12-15') }, { 1, '2026-12-15' }, '#')
t.eq({ parse.heading('##名前') }, {}, '空白の無い ##名前 は見出しではない（Markdown と同じ）')
t.eq({ parse.heading('#タグ') }, {}, '#タグ は見出しではない')
t.eq({ parse.heading('## C# の話') }, { 2, 'C# の話' }, '途中の # は名前の一部')
t.eq({ parse.heading('## 名前 ##') }, { 2, '名前' }, '閉じの ## は取る')
t.eq({ parse.heading('#### 小見出し') }, { 4, '小見出し' }, '#### はレベル4')
t.eq({ parse.heading('    ## 字下げ') }, {}, '4つ字下げはコード')

-- 仕様書 3.1 の例
local ex = split([[---
diary: 2026-12-15
---
# 2026-12-15

今日は朝から読書をしていた。

##

理解することと覚えることは違う。

###

自分の言葉で説明することによって、
理解が深まるのではないか。

### 実践について

実際に試してみたい。

## 哲学について

信仰について考えた。]])
local d = parse.parse(ex)
t.eq(d.frontmatter.fields.diary, '2026-12-15', 'YAML の diary')
t.eq({ d.frontmatter.first, d.frontmatter.last }, { 1, 3 }, 'YAML の範囲')
t.eq(d.title, { line = 4, text = '2026-12-15' }, 'タイトル')
t.eq(#d.blocks, 3, 'ブロックは 先頭・名前なし・哲学 の3つ')
t.eq({ d.blocks[1].kind, d.blocks[1].first, d.blocks[1].last }, { 'intro', 5, 7 }, '先頭のブロック')
t.eq({ d.blocks[2].line, d.blocks[2].name, d.blocks[2].last }, { 8, nil, 20 }, '名前なしのブロック')
t.eq(#d.blocks[2].subs, 2, '小ブロックは2つ')
t.eq({ d.blocks[2].subs[1].line, d.blocks[2].subs[1].name, d.blocks[2].subs[1].last }, { 12, nil, 16 }, '名前なしの小ブロック')
t.eq({ d.blocks[2].subs[2].line, d.blocks[2].subs[2].name, d.blocks[2].subs[2].last }, { 17, '実践について', 20 }, '名前つきの小ブロック')
t.eq({ d.blocks[3].line, d.blocks[3].name, d.blocks[3].last }, { 21, '哲学について', 23 }, '名前つきのブロック')
t.eq(parse.body(ex, d.blocks[2]), { '', '理解することと覚えることは違う。', '' }, 'ブロックの本文は ### の前まで')

local b, s = parse.at(d, 14)
t.eq({ b.line, s.line }, { 8, 12 }, '14行目は 名前なしのブロック > 名前なしの小ブロック')
b, s = parse.at(d, 10)
t.eq({ b.line, s }, { 8, nil }, '10行目はブロックの本体')
b = parse.at(d, 6)
t.eq(b.kind, 'intro', '6行目は先頭のブロック')

-- コードブロックの中の ## は区切りではない
local code = split([[# ノート

```markdown
## これは区切りではない
```

~~~
### これも
~~~

## 本当の区切り]])
d = parse.parse(code)
t.eq(#d.blocks, 2, 'コードの中の見出しを数えない')
t.eq(d.blocks[2].name, '本当の区切り', 'コードの後の ## は区切り')
t.eq(#d.blocks[1].subs, 0, 'コードの中の ### を数えない')

-- 閉じていないコードブロックは最後まで続く
d = parse.parse(split("# a\n```\n## x\n## y"))
t.eq(#d.blocks, 1, '閉じていないコードは最後まで')

-- 先頭以外の --- は YAML ではない（区切りでもない）
d = parse.parse(split("# a\n\n---\n\nb"))
t.eq(d.frontmatter, nil, '途中の --- は YAML ではない')
t.eq(#d.blocks, 1, '--- は区切りではない')

-- 閉じていない YAML は YAML ではない
d = parse.parse(split("---\ndiary: x\n# a"))
t.eq(d.frontmatter, nil, '閉じていない YAML')

-- 2つ目の # はタイトルではなく本文
d = parse.parse(split("# 題\n\n## a\n\n# 本文の中の見出し"))
t.eq(d.title.text, '題', 'タイトルは最初の #')
t.eq(d.headings[5], nil, '2つ目の # は区切りとして記録しない')

-- タイトルが無いノート
d = parse.parse(split("本文だけ\n\n## a"))
t.eq(d.title, nil, 'タイトル無し')
t.eq({ d.blocks[1].first, d.blocks[1].last }, { 1, 2 }, 'タイトル無しの先頭ブロック')

-- 空のノート
d = parse.parse({})
t.eq(#d.blocks, 1, '空のノートにも先頭のブロック')

-- 冒頭の文
t.eq(text.title({ '', '短い。', '続き' }), '短い。 続き', '短い本文はあるだけ')
do
  local src = '自分の言葉で説明すると理解が深まる。そして次の話へ進む。さらに別の話もある。最後にもう一つ書いておく。'
  t.eq(text.title({ src }), table.concat(text.chars(src), '', 1, 40), '句読点では切らず 40 字')
  t.ok(#text.chars(src) > 40, '（試験の文は 40 字より長い）')
end
t.eq(text.title({ string.rep('あ', 50) }), string.rep('あ', 40), '40 字（バイトではなく文字）')
t.eq(#text.chars(text.title({ string.rep('漢', 100) })), 40, '日本語も 40 文字')
t.eq(text.title({ 'abc' }), 'abc', '30 字未満はあるだけ')
t.eq(text.title({ '', '  ' }), '', '本文なし')
t.eq(text.title({ '[ああってかいた](a.md#ああってかいた)', 'aaa' }), 'aaa', 'リンクだけの行は飛ばす')
t.eq(text.title({ 'これは[本](20261214080000.md#とても長い見出しの名前です)の話' }), 'これは本の話', 'リンクの行き先は数えない')
t.eq(text.title({ string.rep('い', 35) .. '[リンク](20261214080000.md#長い長い名前)' .. string.rep('う', 10) }),
  string.rep('い', 35) .. 'リンクうう', 'リンクの行き先を除いて 40 字')
t.eq(text.title({ '[本](b.md)' }), '→ 本', 'リンクしか無い')
t.eq(text.title({ '- [ ] 牛乳を買う' }), '牛乳を買う', 'チェックボックスの印は数えない')
t.eq(text.title({ '<img src="attachments/a.png" width="50%">', '写真の話' }), '写真の話', '画像は数えない')
t.eq(text.auto_name({ 'AI の答え。とても長い説明が続く', '二行目' }), 'AI の答え。とても長い説明が続く 二行目', 'gn の名前の初期値も同じ決まり')
t.eq(text.auto_name({ 'https://x.org/a 見た [本](b.md) の話。' }), '見た 本 の話。', 'URL とリンクの行き先は数えない')

-- 改名の見つけ方（core/rename.lua）
do
  local rename = require('ordoch.core.rename')
  local Index = require('ordoch.core.index')
  local function snap(lines) return rename.snapshot(Index.summarize('a.md', lines)) end
  local base = { '# 題', '', '## 読書', '', '本を読む。', '', '### 小', '', '小さい話', '', '## 哲学', '', '信仰' }
  local function with(i, v) local c = { unpack(base) }; c[i] = v; return c end
  t.eq(rename.diff(snap(base), snap(with(3, '## 読書の方法'))), { { kind = 'heading', old = '読書', new = '読書の方法' } }, '本文が同じ見出しの名前だけ変わった')
  local both = with(3, '## 読み方'); both[5] = '本を声に出して読む。'
  t.eq(rename.diff(snap(base), snap(both)), { { kind = 'heading', old = '読書', new = '読み方' } }, '同じ位置で名前と本文が少し変わっても改名')
  t.eq(rename.diff(snap(base), snap(with(1, '# 新しい題'))), { { kind = 'title', old = '題', new = '新しい題' } }, 'タイトルの改名')
  local moved = { '# 題', '', '## 哲学', '', '信仰', '', '## 別の話', '', 'まったく別の本文' }
  t.eq(rename.diff(snap(base), snap(moved)), {}, '消えて別のものができたのは改名ではない')
  local twins = { '# 題', '', '## a', '', '同じ', '', '## b', '', '同じ' }
  local twins2 = { '# 題', '', '## x', '', '同じ', '', '## y', '', '同じ', '', '## z', '', '別' }
  t.eq(rename.diff(snap(twins), snap(twins2)), {}, '本文が同じものが2つあって決められなければ改名にしない')
  t.eq(rename.diff(snap(base), snap(with(7, '###'))), {}, '名前を消しただけは改名ではない')
  local lines = rename.serialize({ ['a.md'] = snap(base) }, { ['a.md'] = 123 })
  local back, mt = rename.parse(lines)
  t.eq(back['a.md'], snap(base), 'キャッシュに書いて読み戻せる')
  t.eq(mt['a.md'], 123, '更新時刻も')
  t.eq(rename.parse({ 'ゴミ' }), {}, '壊れたキャッシュは空')
  -- 索引: ファイルの外で変わった時だけ改名を集める
  local disk = { ['/v/a.md'] = base }
  local ffs = { list = function() return { 'a.md' } end, read = function(p) return disk[p] end,
    mtime = function(p) return #table.concat(disk[p], '\n') end }
  local idx = Index.new(ffs, '/v')
  idx:refresh()
  t.eq(idx:take_renames(), {}, '初めて読んだ時は改名なし')
  disk['/v/a.md'] = with(11, '## 信仰について')
  idx:refresh()
  t.eq(idx:take_renames(), { { file = 'a.md', kind = 'note', diffs = { { kind = 'heading', old = '哲学', new = '信仰について' } } } }, '外で変わった時に改名を見つける')
  idx:update('a.md', with(11, '## 哲学2'))
  t.eq(idx:take_renames(), {}, 'アプリの中の書き換え（update）では集めない（画面の側で扱う）')
  -- キャッシュから: 起動し直した時、閉じている間の改名を見つける
  local idx2 = Index.new(ffs, '/v')
  idx2:load_snapshots(rename.serialize({ ['a.md'] = snap(base) }, {}))
  disk['/v/a.md'] = with(3, '## 本の読み方')
  idx2:refresh()
  t.eq(#idx2:take_renames(), 1, '閉じている間の改名も見つける')
  -- タイトルへのリンクの文字
  t.eq({ rel.retitle_in_line('[題](a.md) と [自分の文字](a.md) と [題](a.md#読書)', 'a.md', '題', '新しい題') },
    { '[新しい題](a.md) と [自分の文字](a.md) と [題](a.md#読書)', true }, 'ノートへのリンクの文字だけ（自分の文字・見出しへのリンクは変えない）')
end

-- 日記
local files = {}
local fs = {
  list = function() local o = {} for k in pairs(files) do o[#o + 1] = k:match('[^/]+$') end return o end,
  head = function(p, n) local l = files[p]; if not l then return nil end local o = {} for i = 1, math.min(n, #l) do o[i] = l[i] end return o end,
  write = function(p, lines) files[p] = lines end,
  exists = function(p) return files[p] ~= nil end,
}
files['/v/20261214080000.md'] = { '---', 'diary: 2026-12-14', '---', '# 昨日の題を変えた' }
files['/v/20261214090000.md'] = { '# 普通のノート' }
t.eq(journal.find(fs, '/v', '2026-12-14'), '20261214080000.md', '題を変えても diary: で見つかる')
t.eq(journal.find(fs, '/v', '2026-12-15'), nil, '無い日')
local now = os.time({ year = 2026, month = 12, day = 15, hour = 7, min = 30, sec = 0 })
local name, created = journal.ensure(fs, '/v', '2026-12-15', now)
t.eq({ name, created }, { '2026-12-15.md', true }, '無ければ作る（日付の名前）')
t.eq(files['/v/2026-12-15.md'], { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '' }, '新しい日記の中身')
name, created = journal.ensure(fs, '/v', '2026-12-15', now)
t.eq({ name, created }, { '2026-12-15.md', false }, '2回目は同じものを開く（1日1つ）')
files['/v/20261216073000.md'] = { '---', 'diary: 2026-12-16', '---', '# 2026-12-16' }
name = journal.ensure(fs, '/v', '2026-12-16', now)
t.eq(name, '20261216073000.md', '前の名前（14桁）の日記も見つける（移行前）')

-- 日記のファイル名を日付にそろえる
do
  local DM = require('ordoch.core.diary_migrate')
  local parse = require('ordoch.core.parse')
  local f2 = {}
  local fs2 = {
    list = function() local o = {} for k in pairs(f2) do o[#o + 1] = k:match('[^/]+$') end return o end,
    head = function(p, n) local l = f2[p]; if not l then return nil end local o = {} for i = 1, math.min(n, #l) do o[i] = l[i] end return o end,
    read = function(p) local l = f2[p]; if not l then return nil end return { unpack(l) } end,
    write = function(p, lines) f2[p] = lines end,
    exists = function(p) return f2[p] ~= nil end,
    remove = function(p) f2[p] = nil end,
  }
  f2['/v/20261215090000.md'] = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '## 朝', '', '朝の文' }
  f2['/v/20261215210000.md'] = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '## 夜', '', '夜の文' }
  f2['/v/20261216090000.md'] = { '---', 'diary: 2026-12-16', '---', '# 2026-12-16', '', '今日' }
  f2['/v/2026-12-17.md'] = { '---', 'diary: 2026-12-17', '---', '# 2026-12-17' }
  f2['/v/memo.md'] = { '# メモ', '', '[朝](20261215090000.md#朝) と [夜](20261215210000.md) と [今日](20261216090000.md)', 'tag: [x](other.md)' }
  local plan = DM.plan(fs2, '/v')
  t.eq(#plan, 2, '直すのは日付の名前でない日記だけ（2日分）')
  local res = DM.run(fs2, '/v', parse, plan)
  t.eq(f2['/v/20261215090000.md'], nil, '古い名前は無くなる')
  t.ok(f2['/v/2026-12-15.md'] and f2['/v/2026-12-16.md'] and f2['/v/2026-12-17.md'], '日付の名前になる')
  local text = table.concat(f2['/v/2026-12-15.md'], '\n')
  t.ok(text:find('朝の文', 1, true) and text:find('夜の文', 1, true), '同じ日の日記は中身を失わず1つに: ' .. text)
  t.eq(f2['/v/memo.md'][3], '[朝](2026-12-15.md#朝) と [夜](2026-12-15.md) と [今日](2026-12-16.md)', 'リンクの行き先も直る')
  t.eq(f2['/v/memo.md'][4], 'tag: [x](other.md)', '関係のない行はそのまま')
  t.eq({ res.merged, res.links }, { 1, 1 }, '数')
  t.eq(#DM.plan(fs2, '/v'), 0, '2回目は何もしない')
end

-- 区切りを入れる位置
t.eq(edit.sep_after({ 'a' }, 1, 2), { after = 1, insert = { '', '##', '', '' }, cursor = 5 }, '最後の行の下に ##（下に空行・その下で書く）')
t.eq(edit.sep_after({ 'a', '' }, 1, 2), { after = 1, insert = { '', '##', '' }, cursor = 5 }, '下の空行で書き始める')
t.eq(edit.sep_after({ '', 'b' }, 1, 3), { after = 1, insert = { '###', '' }, cursor = 4 }, '空行の上なら前の空行を入れない')
t.eq(edit.sep_after({ 'a', 'b' }, 1, 2), { after = 1, insert = { '', '##', '' }, cursor = 5 }, '途中で分けるとカーソルは続きの本文')
t.eq(edit.heading_before({ 'x', 'a' }, 2, 3), { after = 1, insert = { '', '### ', '' }, cursor = 3 }, '本文の前に ### ')
t.eq(edit.heading_before({ 'a' }, 1, 3), { after = 0, insert = { '### ', '' }, cursor = 1 }, '最初の行の前')
t.eq(edit.heading_before({ 'x', '', 'a' }, 2, 2), { after = 2, insert = { '## ', '' }, cursor = 3 }, '空行の上で押した')

-- 関係の行
t.eq(rel.parse_line('reply: [読書方法について](a.md#読書方法について)'),
  { kind = 'reply', text = '読書方法について', file = 'a.md', anchor = '読書方法について' }, 'reply の行')
t.eq(rel.parse_line('tag: [PKM|別名](g.md) [x]'), { kind = 'tag', text = 'PKM', alias = '別名', file = 'g.md', check = true }, 'tag の表示名（|）とチェック')
t.eq(rel.format_line(rel.parse_line('tag: [PKM|別名](g.md) [x]')), 'tag: [PKM|別名](g.md) [x]', '表示名は書き戻しても残る')
t.eq(rel.parse_line('tag: [記事-整理](g.md) {結論}'), { kind = 'tag', text = '記事-整理', file = 'g.md', role = '結論' }, '役割は行の最後の {}')
t.eq(rel.parse_line('tag: [やる-整理](g.md) [ ] {構成}'), { kind = 'tag', text = 'やる-整理', file = 'g.md', check = false, role = '構成' }, 'チェックと役割は両方付けられる')
t.eq(rel.format_line(rel.parse_line('tag: [やる-整理](g.md) [x] {キーワード}')), 'tag: [やる-整理](g.md) [x] {キーワード}', '役割は書き戻しても残る')
t.eq(rel.parse_line('tag: [PKM/紙](g.md)'), { kind = 'tag', text = 'PKM/紙', file = 'g.md' }, 'tag の行')
t.eq(rel.parse_line('tag: [やること](g.md) [x]').check, true, 'チェック済み')
t.eq(rel.parse_line('tag: [やること](g.md) [ ]').check, false, 'チェックまだ')
t.eq(rel.parse_line('tag: [a](g.md) 余計な文字'), nil, '後ろに文字があれば関係の行ではない')
t.eq(rel.parse_line('memo: [a](g.md)'), nil, '知らない種類は関係の行ではない')
t.eq(rel.parse_line('reply: [a b](x.md#a%20b)').anchor, 'a b', '空白は %20')
t.eq(rel.format_line({ kind = 'reply', text = 'a b', file = 'x.md', anchor = 'a b' }), 'reply: [a b](x.md#a%20b)', '書き出し')
t.eq(rel.format_line({ kind = 'tag', text = 'T', file = 'g.md', check = false }), 'tag: [T](g.md) [ ]', 'チェック付きの書き出し')

local L = { '## 名前', 'reply: [r](x.md#r)', 'tag: [A](a.md)', '', '本文' }
local nl, at = rel.add(L, 1, { kind = 'tag', text = 'B', file = 'b.md' })
t.eq({ nl[3], nl[4], at }, { 'tag: [A](a.md)', 'tag: [B](b.md)', 4 }, '新しいタグは最後（付けた順）')
nl, at = rel.add(L, 1, { kind = 'reply', text = 'q', file = 'y.md', anchor = 'q' })
t.eq({ nl[2], nl[3], nl[4] }, { 'reply: [r](x.md#r)', 'reply: [q](y.md#q)', 'tag: [A](a.md)' }, 'reply は tag より前')
nl, at = rel.add(L, 1, { kind = 'tag', text = 'A', file = 'a.md' })
t.eq(at, nil, '同じタグは足さない')
nl, at = rel.add({ '##', '', 'x' }, 1, { kind = 'tag', text = 'A', file = 'a.md' })
t.eq(nl, { '##', 'tag: [A](a.md)', '', 'x' }, '関係の行が無い見出しの下')

local links = rel.links_in('前 [読書](a.md#読書) と ![図](p.png) と [外](https://x.md) と [ノート](b.md)')
t.eq(#links, 2, '画像と外のURLは数えない')
t.eq({ links[1].text, links[1].file, links[1].anchor, links[2].file, links[2].anchor }, { '読書', 'a.md', '読書', 'b.md', nil }, 'リンクの中身')

t.eq({ rel.rename_in_line('見て [旧](a.md#旧) と [自分の言葉](a.md#旧) と [旧](b.md#旧)', 'a.md', '旧', '新') },
  { '見て [新](a.md#新) と [自分の言葉](a.md#新) と [旧](b.md#旧)', true }, '名前の変更: 同じ文字は変え、自分で付けた文字は残す・ほかのファイルは触らない')
t.eq({ rel.rename_in_line('reply: [旧](a.md#旧)', 'a.md', '旧', '新') }, { 'reply: [新](a.md#新)', true }, 'reply の行も')

-- 索引
local vault = {
  ['20261201000000.md'] = { '---', 'type: group', '---', '# PKM' },
  ['20261202000000.md'] = { '---', 'type: group', '---', '# 紙', 'tag: [PKM](20261201000000.md)' },
  ['20261203000000.md'] = { '---', 'type: group', '---', '# 哲学' },
  ['20261210000000.md'] = { '---', 'diary: 2026-12-10', '---', '# 2026-12-10', '', '##', 'tag: [PKM/紙](20261202000000.md)', '', '古い文章を後から分類した', '', '## 二つ目', 'tag: [PKM/紙](20261202000000.md)', '', '同じ日の後ろ' },
  ['20261214000000.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '## 読書', 'tag: [PKM/紙](20261202000000.md)', '', '新しい文章' },
  ['20261215000000.md'] = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '##', 'reply: [読書](20261214000000.md#読書)', '', '続き', '', '本文で [読書](20261214000000.md#読書) にも触れる' },
}
local vfs = {
  list = function() local o = {} for k in pairs(vault) do o[#o + 1] = k end return o end,
  read = function(p) return vault[p:match('[^/]+$')] end,
  mtime = function() return 1 end,
}
local idx = Index.new(vfs, '/v')
idx:refresh()
t.eq(idx:group_label('20261202000000.md'), '(PKM)紙', 'グループの表示は (親)名前')
t.eq(idx:group_label('20261201000000.md'), 'PKM', '親なしは名前だけ')
t.eq(idx:find_group(' ｐｋｍ '), '20261201000000.md', '名前は全角半角・大文字小文字・前後の空白を同じとみなす')
t.eq(idx:find_group('PKM', '20261201000000.md'), nil, '自分自身は除く')
local tops = {}
for _, g in ipairs(idx:top_groups()) do tops[#tops + 1] = g.title end
t.eq(tops, { 'PKM', '哲学' }, '一番上のグループは作った順')
local subs = {}
for _, g in ipairs(idx:subgroups('20261201000000.md')) do subs[#subs + 1] = g.title end
t.eq(subs, { '紙' }, '小グループ')
local mem = {}
for _, m in ipairs(idx:members('20261202000000.md')) do mem[#mem + 1] = Index.label(m.note, m.unit) end
t.eq(mem, { '古い文章を後から分類した', '二つ目', '読書' }, 'グループの中は元の記述の時間の順（同じ日はノートの中の順）')
local bl = idx:backlinks('20261214000000.md', '読書')
t.eq(#bl, 1, '同じブロックからのリプライとリンクは1件にまとめる')
t.eq(bl[1].kind, 'reply', 'リプライとして数える')
local cands = idx:candidates('読書', { units = true })
t.eq(Index.label(cands[1].note, cands[1].unit), '読書', '名前に当たったものが先')
-- 循環した親でも止まる
vault['20261204000000.md'] = { '---', 'type: group', '---', '# A', 'tag: [B](20261205000000.md)' }
vault['20261205000000.md'] = { '---', 'type: group', '---', '# B', 'tag: [A](20261204000000.md)' }
idx:refresh()
t.ok(idx:group_label('20261204000000.md'):find('A', 1, true), '循環していても表示は止まる')

-- 検索（優先と並び）
do
  local v2 = {
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['20261212000000.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '## 理解', '', '読書で覚える', '', '##', '', '今日は読書について' },
    ['20261214000000.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '## 方法', 'tag: [読書](20261201000000.md)', '', '声に出す', '', '### 読書の独り言', '', 'x' },
  }
  local f2 = {
    list = function() local o = {} for k in pairs(v2) do o[#o + 1] = k end return o end,
    read = function(p) return v2[p:match('[^/]+$')] end,
    mtime = function() return 1 end,
  }
  local ix = Index.new(f2, '/v')
  ix:refresh()
  local r = ix:search('読書')
  local got = {}
  for _, h in ipairs(r) do got[#got + 1] = h.rank .. ':' .. Index.label(h.note, h.unit) end
  t.eq(got, { '1:読書', '2:方法', '3:読書の独り言', '4:今日は読書について', '4:理解' },
    '検索の優先: グループ > グループの中 > 名前 > 本文（同じ中は新しい順・同じ単位は1回）')
  t.eq(#ix:search('読書 覚える'), 1, '空白で区切ると全部を含むものだけ')
  t.eq(#ix:search('読書', { file = '20261212000000.md' }), 2, 'このノートだけ')
  local outline = ix:search('', { file = '20261214000000.md' })
  t.eq(Index.label(outline[#outline].note, outline[#outline].unit), '2026-12-14', '空ならアウトライン（下から積むので逆順）')
end

-- 3方向の合わせ ----------------------------------------------------------------
do
  local base = { '# d', '', '## a', 'A1', '', '## b', 'B1', '' }
  local x = { '# d', '', '## a', 'A1 変えた', '', '## b', 'B1', '' }
  local y = { '# d', '', '## a', 'A1', '', '## b', 'B1 こっちも', '' }
  local m, ok = merge.merge3(base, x, y)
  t.eq({ ok, m }, { true, { '# d', '', '## a', 'A1 変えた', '', '## b', 'B1 こっちも', '' } }, '違うブロックの編集は両方入る')
  local x2 = { '# d', '', '## a', 'A1', '', '## b', 'B1', '', '## c', 'X の追記' }
  local y2 = { '# d', '', '## a', 'A1', '', '## b', 'B1', '', '## c', 'Y の追記' }
  local m1 = merge.merge3(base, x2, y2)
  local m2 = merge.merge3(base, y2, x2)
  t.eq(m1, m2, '同じ所への追記は、どちらから合わせても同じ結果')
  t.ok(table.concat(m1, '\n'):find('X の追記', 1, true) and table.concat(m1, '\n'):find('Y の追記', 1, true), '同じ所への追記は両方残る')
  local _, ok3 = merge.merge3(base, { '# d', '', '## a', 'A1 x', '', '## b', 'B1', '' }, { '# d', '', '## a', 'A1 y', '', '## b', 'B1', '' })
  t.eq(ok3, false, '同じ行を違うように変えたら合わせられない')
  t.eq(merge.merge3(base, x, x), x, '同じ変更は1つ')
end

-- 同期（端末をメモリの中に作って試す） -------------------------------------------------
local function hash(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
  return string.format('%08x%08x', h, #s)
end
local function shared_store()
  local files = {}
  local self = { files = files }
  function self.read(p) return files[p] end
  function self.write(p, d) files[p] = d end
  function self.exists(p) return files[p] ~= nil end
  function self.list(dir)
    local out, seen = {}, {}
    for p in pairs(files) do
      local rest = p:sub(#dir + 2)
      if p:sub(1, #dir + 1) == dir .. '/' then
        local name = rest:match('^([^/]+)')
        if name and not seen[name] then seen[name] = true; out[#out + 1] = name end
      end
    end
    table.sort(out)
    return out
  end
  return self
end
local clock = 0
local function device(name, shared)
  local files, trash, state = {}, {}, nil
  local d = { files = files, trash = trash, name = name }
  local vault = {
    list = function() local o = {}; for p in pairs(files) do o[#o + 1] = p end; table.sort(o); return o end,
    read = function(p) return files[p] end,
    write = function(p, data) clock = clock + 1; files[p] = data end,
    remove = function(p) trash[#trash + 1] = { p, files[p] }; files[p] = nil end,
    stat = function(p) if files[p] then return { mtime = tonumber(hash(files[p]):sub(1, 8), 16), size = #files[p] } end end,
  }
  d.sync = Sync.new({ vault = vault, shared = shared, device = name, hash = hash,
    now = function() return '2026-12-15T00:00:' .. clock end,
    state = { read = function() return state end, write = function(s) state = s end } })
  function d.cycle(skip) return d.sync:cycle(skip) end
  return d
end
local function lines(s) return Sync.split_lines(s) end
do
  local sh = shared_store()
  local A, B = device('A', sh), device('B', sh)
  A.files['n.md'] = '# n\n\n## a\nA1\n\n## b\nB1\n'
  A.cycle(); B.cycle()
  t.eq(B.files['n.md'], A.files['n.md'], '片方で作ったノートが届く')
  -- 違うブロックを同時に
  A.files['n.md'] = '# n\n\n## a\nA1 A が変えた\n\n## b\nB1\n'
  B.files['n.md'] = '# n\n\n## a\nA1\n\n## b\nB1 B が変えた\n'
  A.cycle(); B.cycle(); A.cycle()
  t.eq(A.files['n.md'], '# n\n\n## a\nA1 A が変えた\n\n## b\nB1 B が変えた\n', '違うブロックの同時編集: 両方入る（A）')
  t.eq(B.files['n.md'], A.files['n.md'], '違うブロックの同時編集: 両方同じになる（B）')
  -- 同じブロックの同じ行を同時に
  A.files['n.md'] = A.files['n.md']:gsub('A1 A が変えた', 'A1 は A')
  B.files['n.md'] = B.files['n.md']:gsub('A1 A が変えた', 'A1 は B')
  local ra = A.cycle(); local rb = B.cycle(); A.cycle()
  t.eq(B.files['n.md'], A.files['n.md'], '同じ所の同時編集: どちらも同じ版になる')
  t.eq(#rb.conflicts, 1, '同じ所の同時編集: 合わせられなかった記録が残る')
  local cl = A.sync:conflict_list()
  t.eq(#cl, 1, '合わせられなかった記録は全部の端末から見える')
  local both = { A.sync:get_object(cl[1].winner), A.sync:get_object(cl[1].loser) }
  t.ok(both[1] and both[2] and (both[1] .. both[2]):find('A1 は A', 1, true) and (both[1] .. both[2]):find('A1 は B', 1, true), '両方の版が残る（消えない）')
  local _ = ra
  -- 消すと書き換え: 書いた方が残る
  A.files['n.md'] = nil
  B.files['n.md'] = B.files['n.md'] .. '\n書き足した\n'
  A.cycle(); B.cycle(); A.cycle()
  t.ok(A.files['n.md'] and A.files['n.md']:find('書き足した', 1, true), '消すと書き換えが重なったら、書いた方を残す（A）')
  t.ok(B.files['n.md'] and B.files['n.md']:find('書き足した', 1, true), '消すと書き換えが重なったら、書いた方を残す（B）')
  -- 消しただけ: 相手ではゴミ箱へ
  A.files['x.md'] = 'x\n'
  A.cycle(); B.cycle()
  B.files['x.md'] = nil
  B.cycle(); A.cycle()
  t.eq({ A.files['x.md'], A.trash[#A.trash][1] }, { nil, 'x.md' }, '消したノートは、ほかの端末ではゴミ箱へ（消えない）')
  -- 画像（文字でないファイル）も届く
  A.files['attachments/p.png'] = '\137PNG\0\1\2'
  A.cycle(); B.cycle()
  t.eq(B.files['attachments/p.png'], '\137PNG\0\1\2', '画像・添付も届く')
  -- 長いあいだ離れて書いた（何回も変えてから、まとめて）
  for i = 1, 5 do A.files['n.md'] = A.files['n.md'] .. 'A' .. i .. '\n'; A.cycle() end
  for i = 1, 3 do B.files['m.md'] = (B.files['m.md'] or '') .. 'B' .. i .. '\n' end
  B.cycle(); A.cycle()
  t.ok(B.files['n.md']:find('A5', 1, true) and A.files['m.md'] == 'B1\nB2\nB3\n', '離れて書いたものも、つないだ時に全部届く')
end
do
  -- 編集中のファイルは書かない（次の回に回す）
  local sh = shared_store()
  local A, B = device('A', sh), device('B', sh)
  A.files['n.md'] = 'a\n'
  A.cycle(); B.cycle()
  A.files['n.md'] = 'a\nA\n'
  A.cycle()
  local r = B.cycle(function(p) return p == 'n.md' end)
  t.eq({ B.files['n.md'], r.deferred }, { 'a\n', 1 }, '開いて編集中のファイルは書き換えない（次に回す）')
  B.files['n.md'] = 'B\na\n' -- 編集を保存した
  B.cycle(); A.cycle()
  t.eq({ B.files['n.md'], A.files['n.md'] }, { 'B\na\nA\n', 'B\na\nA\n' }, '保存した後で、両方の変更を合わせる')
end
do
  -- 途中で止まった（記録の書きかけ）: 次の回に読む
  local sh = shared_store()
  local A, B = device('A', sh), device('B', sh)
  A.files['n.md'] = 'a\n'
  A.cycle()
  local path = 'changes/A/00000001.tsv'
  local full = sh.files[path]
  sh.files[path] = full:sub(1, #full - 5)
  B.cycle()
  t.eq(B.files['n.md'], nil, '書きかけの記録は読まない')
  sh.files[path] = full
  B.cycle()
  t.eq(B.files['n.md'], 'a\n', '届き終わったら読む')
end
do
  -- 同じ名前（同じ秒）で別のノート
  local sh = shared_store()
  local A, B = device('A', sh), device('B', sh)
  A.files['20261215090000.md'] = '# A のノート\n'
  A.files['d1.md'] = '[A のノート](20261215090000.md)\n'
  B.files['20261215090000.md'] = '# B のノート\n'
  B.files['d2.md'] = '[B のノート](20261215090000.md#x)\n'
  A.cycle(); B.cycle(); A.cycle(); B.cycle()
  local names = {}
  for p in pairs(A.files) do if p:match('^2026') then names[#names + 1] = p end end
  table.sort(names)
  t.eq(#names, 2, '同じ名前で作った別のノートは、両方残る')
  local same = true
  for p, d in pairs(A.files) do if B.files[p] ~= d then same = false end end
  for p in pairs(B.files) do if A.files[p] == nil then same = false end end
  t.ok(same, '同じ名前で作った別のノート: 両方の端末が同じになる')
  local function target_of(link_file)
    local f = A.files[link_file]:match('%]%(([^#%)]+)')
    return A.files[f]
  end
  t.eq(target_of('d1.md'), '# A のノート\n', '移したノートへのリンクも付け替わる（A が書いたリンク）')
  t.eq(target_of('d2.md'), '# B のノート\n', '移したノートへのリンクも付け替わる（B が書いたリンク）')
end
do
  -- 同じ日付の日記を2台で作った
  local keep = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', 'A で書いた', '', '## 読書', 'tag: [読書](g.md)', '本' }
  local other = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15-数学', '', 'B で書いた', '', '## 散歩', 'reply: [読書](x.md#読書)', '歩いた' }
  local m = journal.merge_same_date(keep, other, parse)
  t.eq(m, { '---', 'diary: 2026-12-15', '---', '# 2026-12-15-数学', '', 'A で書いた', '', '## 読書', 'tag: [読書](g.md)', '本',
    '', '##', '', 'B で書いた', '', '## 散歩', 'reply: [読書](x.md#読書)', '歩いた' }, '同じ日付の日記を1つにまとめる（ブロック・順序・タグ・リプライを残す）')
  local again = journal.merge_same_date(m, other, parse)
  t.eq(again, m, 'もうまとめた日記を、もう一度まとめても二重にならない')
  local more = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15-数学', '', 'B で書いた', '', '## 散歩', 'reply: [読書](x.md#読書)', '歩いた', '', '##', '', '後で書いた' }
  local m3 = journal.merge_same_date(m, more, parse)
  t.eq(#m3, #m + 4, '後から書いた所だけ足す')
  t.eq(m3[#m3], '後で書いた', '後から書いた所だけ足す（中身）')
  t.eq(journal.retarget('見て [散歩](b.md#散歩) と [b](b.md) と [c](bb.md)', 'b.md', 'a.md'),
    '見て [散歩](a.md#散歩) と [b](a.md) と [c](bb.md)', 'まとめた日記へのリンクを付け替える')
end

-- MCP（AI の入口） -------------------------------------------------------------
do
  local files = {
    ['/v/20261213000000.md'] = { '---', 'diary: 2026-12-13', '---', '# 2026-12-13', '', '## 読書の方法', 'tag: [読書](20000101000000.md)', '声に出して読む。' },
    ['/v/20261214000000.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '## 続き', 'reply: [読書の方法](20261213000000.md#読書の方法)', '黙読も試す。' },
    ['/v/20000101000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['/v/20000102000000.md'] = { '---', 'type: group', '---', '# 散歩' },
  }
  local mem = {
    list = function(dir) local o = {}; for p in pairs(files) do local n = p:match('^' .. dir .. '/([^/]+)$'); if n then o[#o + 1] = n end end; table.sort(o); return o end,
    head = function(p, n) local f = files[p]; if not f then return nil end; local o = {}; for i = 1, math.min(n, #f) do o[i] = f[i] end; return o end,
    read = function(p) local f = files[p]; if not f then return nil end; local o = {}; for i, l in ipairs(f) do o[i] = l end; return o end,
    mtime = function(p) return files[p] and #table.concat(files[p], '\n') or nil end,
    exists = function(p) return files[p] ~= nil end,
    write = function(p, lines) files[p] = lines end,
  }
  local pol = { basic = { read = true } }
  local asked, hist = {}, {}
  local srv = Mcp.new({ fs = mem, vault = '/v', hash = hash, today = function() return '2026-12-15' end,
    now = function() return os.time({ year = 2026, month = 12, day = 15, hour = 9 }) end, policy = function() return pol end,
    ask = function(name) asked[#asked + 1] = name; return pol.answer end, log = function(e) hist[#hist + 1] = e end })
  local function call(name, args, client)
    local r = srv:rpc({ jsonrpc = '2.0', id = 1, method = 'tools/call', params = { name = name, arguments = args } }, client or 'c')
    return r.result.content[1].text, r.result.isError
  end
  local init = srv:rpc({ jsonrpc = '2.0', id = 0, method = 'initialize', params = {} }, 'c')
  t.eq(init.result.serverInfo.name, 'ylog', 'MCP: 名乗り')
  t.eq(srv:rpc({ jsonrpc = '2.0', method = 'notifications/initialized' }, 'c'), nil, 'MCP: 知らせには返事しない')
  local _, err = call('search', { query = '読書' })
  t.eq(err, true, 'MCP: マニュアルを読む前はほかの道具を断る')
  local man = call('read_manual', {})
  t.ok(man:find('Write yourself', 1, true) and man:find('読み取り', 1, true), 'MCP: マニュアルと、許していること')
  local s = call('search', { query = '読書' })
  t.ok(s:find('グループ 読書', 1, true) and s:find('20261213000000.md#', 1, true), 'MCP: 検索')
  t.ok(call('read_note', { file = '20261213000000.md', heading = '読書の方法' }):find('声に出して', 1, true), 'MCP: 見出しの所を読む')
  t.ok(call('groups', {}):find('読書（1）', 1, true), 'MCP: グループの一覧')
  t.ok(call('members', { group = '読書' }):find('読書の方法', 1, true), 'MCP: グループの中')
  t.ok(call('related', { file = '20261213000000.md#読書の方法' }):find('リプライ: 続き', 1, true), 'MCP: つながり（バックリンクのリプライ）')
  local th = call('thread', { file = '20261214000000.md', heading = '続き' })
  t.ok(th:find('声に出して', 1, true) and th:find('黙読', 1, true) and th:find('声に出して', 1, true) < th:find('黙読', 1, true), 'MCP: 連なりを時間の順に')
  local _, e2 = call('journal', { text = 'AI に頼んだメモ' })
  t.eq(e2, true, 'MCP: 読むだけの時は書かない')
  pol.basic = { read = true, append = true, relate = true }
  local j = call('journal', { text = 'AI に頼んだメモ' })
  local today
  for p, f in pairs(files) do if f[2] == 'diary: 2026-12-15' then today = p end end
  t.ok(j:find('書き足しました', 1, true) and today and table.concat(files[today], '\n'):find('AI に頼んだメモ', 1, true), 'MCP: 今日の日記に書き足す')
  call('journal', { text = '二つ目' })
  t.ok(table.concat(files[today], '\n'):find('AI に頼んだメモ\n\n##\n\n二つ目', 1, true), 'MCP: 次の書き足しは新しいブロック')
  call('journal', { text = '主張の本文', title = '無駄を減らすと洗練される' })
  t.ok(table.concat(files[today], '\n'):find('## 無駄を減らすと洗練される\n主張の本文', 1, true), 'MCP: journal に title を付けると ## の見出しになる')
  local un = call('unorganized', {})
  t.ok(un:find('主張の本文', 1, true) or un:find('二つ目', 1, true), 'MCP: unorganized は、タグもリプライも無い手書きのブロックを返す: ' .. un)
  local _, e3 = call('journal', { text = 'tag: [読書](20000101000000.md)' })
  t.eq(e3, true, 'MCP: 関係の行（分類）は書けない')
  call('reply', { file = '20261213000000.md', heading = '読書の方法', text = 'AI と話して考えた' })
  t.ok(table.concat(files[today], '\n'):find('##\nreply: [読書の方法](20261213000000.md#読書の方法) ~ai\nAI と話して考えた', 1, true), 'MCP: リプライを日記に')
  local _, e4 = call('add_tag', { file = '20261214000000.md', heading = '続き', group = '散歩' })
  t.eq(e4, true, 'MCP: タグは organize を許した時だけ')
  pol.basic.organize = true
  call('add_tag', { file = '20261214000000.md', heading = '続き', group = '散歩' })
  t.ok(table.concat(files['/v/20261214000000.md'], '\n'):find('reply: %[読書の方法%]%(20261213000000.md#読書の方法%)\ntag: %[散歩%]%(20000102000000.md%)'), 'MCP: タグは reply の下に足す')
  local _, e5 = call('add_tag', { file = '20261214000000.md', heading = '続き', group = '新しいグループ' })
  t.eq(e5, true, 'MCP: 新しいグループは作らない')
  local _, e4b = call('journal', { text = ' tag: [散歩](20000102000000.md)' })
  t.eq(e4b, true, 'MCP: 行頭に空白があっても、タグの行は書けない')
  -- 名前のないブロック・消す・改行
  local tf = today:match('[^/]+$')
  local _, ed = call('delete_block', { file = tf, heading = '#1' })
  t.eq(ed, true, 'MCP: 消すのは rewrite を許した時だけ')
  pol.basic.rewrite = true
  local rd = call('read_note', { file = tf, heading = '#1' })
  t.ok(rd:find('二つ目', 1, true), 'MCP: 名前のないブロックを「#1」（上から1番目）で読める')
  t.ok(call('search', { query = '二つ目' }):find(tf .. '##1', 1, true), 'MCP: 検索結果に、名前のないブロックの場所（##1）が出る')
  local ok1 = call('delete_block', { file = tf, heading = '#1' })
  t.ok(ok1:find('消しました', 1, true) and not table.concat(files[today], '\n'):find('二つ目', 1, true), 'MCP: 名前のないブロックを消せる')
  local _, e6 = call('delete_block', { file = tf, heading = '' })
  t.eq(e6, true, 'MCP: ノートの題は消せない')
  call('journal', { text = '一行目\n二行目\n\n空行のあと\n  字下げ' })
  t.ok(table.concat(files[today], '\n'):find('一行目\n二行目\n\n空行のあと\n  字下げ', 1, true), 'MCP: 追記しても、利用者の改行・空白はそのまま')
  local _, e4c = call('rewrite', { file = '20000102000000.md', heading = '', text = '直す' })
  t.eq(e4c, true, 'MCP: グループのノートは書き換えられない')
  pol.basic.organize = false
  local _, e4d = call('add_tag', { file = '20261214000000.md', heading = '続き', group = '散歩' })
  t.eq(e4d, true, 'MCP: タグ・グループの操作は、設定でオフなら断る')
  pol.basic.organize = true
  -- 中身が変わっていたら書かない
  local before = mem.read(today)
  local okw = pcall(srv.cas_write, srv, today:sub(4), { 'ちがう中身' }, { 'x' })
  t.eq({ okw, files[today] }, { false, before }, 'MCP: 読んだ時と中身が違えば書かない（編集中の文章を上書きしない）')
  -- マニュアルが変わったら読み直し
  files['/v/AGENTS.md'] = { '利用者の決まり' }
  local _, e6 = call('search', { query = 'x' })
  t.eq(e6, true, 'MCP: マニュアルが変わったら読み直すまで断る')
  t.ok(call('read_manual', {}):find('利用者の決まり', 1, true), 'MCP: vault の AGENTS.md もマニュアルに入る')
  local _, e7 = call('search', { query = 'x' }, 'other')
  t.eq(e7, true, 'MCP: 接続ごとに読む')
  -- 文字の途中で切れた（不正な UTF-8 の）文字を返さない（ChatGPT など厳しい相手がつながらなくなる）
  local function bad_utf8(str) return str:find('[\192-\255][^\128-\191]') ~= nil or str:find('[\224-\255][\128-\191][^\128-\191]') ~= nil end
  local listed = srv:rpc({ jsonrpc = '2.0', id = 9, method = 'tools/list' }, 'c')
  t.ok(not bad_utf8(vim.json.encode(listed)), 'MCP: 道具の一覧は正しい UTF-8')
  pol.basic = { read = true, append = true, rewrite = true, relate = true, organize = true }
  t.ok(not bad_utf8(srv:summary()) and srv:summary():find('書き換え', 1, true), 'MCP: 許していることの言い表しも文字が切れない')
  pol.basic = { read = true }
  t.eq(Mcp.utf8_clean('あ\227\129・い'), 'あ\239\191\189・い', 'MCP: 壊れたバイトは置き換えて返す（AI が読めずに止まらない）')
  t.eq(Mcp.utf8_clean('日本語 abc 🙂'), '日本語 abc 🙂', 'MCP: 正しい文字はそのまま')
  -- 権限の仕組み（13.2）
  call('read_manual', {})
  pol.basic = { read = true, append = true }
  local _, e8 = call('reply', { file = '20261213000000.md', heading = '読書の方法', text = 'x' })
  t.eq(e8, true, 'MCP: 基本の5項目は独立（relate だけ切れば reply だけ断る）')
  t.eq((select(2, call('journal', { text = '三つ目' }))), nil, 'MCP: append は通る')
  pol.ops = { journal = 'deny' }
  t.eq((select(2, call('journal', { text = '四つ目' }))), true, 'MCP: 詳細: 道具ごとの禁止が基本より優先')
  pol.ops = { new_note = 'deny', set_custom_instructions = 'deny', rewrite = 'deny' }
  t.eq((select(2, call('new_note', { title = 'x', text = 'y' }))), true, 'MCP: 新しいノートの作成も、道具ごとに禁止できる')
  t.eq((select(2, call('set_custom_instructions', { text = 'z' }))), true, 'MCP: カスタム指示の変更も、道具ごとに禁止できる')
  t.eq((select(2, call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = 'w' }))), true, 'MCP: 書き換えも、道具ごとに禁止できる')
  pol.ops = { journal = 'ask' }
  pol.answer = false
  local _, e9 = call('journal', { text = '五つ目' })
  t.eq({ e9, asked[#asked] }, { true, 'journal' }, 'MCP: 都度確認で断られたら書かない')
  pol.answer = true
  t.eq((select(2, call('journal', { text = '六つ目' }))), nil, 'MCP: 都度確認で許されたら書く')
  pol.ops = nil
  pol.clients = { remote = { basic = { read = true } } }
  srv.origin = 'remote'
  t.eq((select(2, call('journal', { text = '七つ目' }))), true, 'MCP: 接続先ごとの権限（リモートは読むだけ）')
  srv.origin = 'local'
  t.eq((select(2, call('journal', { text = '八つ目' }))), nil, 'MCP: ローカルは基本どおり')
  pol.clients = nil
  pol.deny_groups = { '20000102000000.md' }
  local s2 = call('search', { query = '続き' })
  t.ok(not s2:find('20261214000000.md', 1, true), 'MCP: 見せないグループのノートは検索に出ない')
  local _, e10 = call('read_note', { file = '20261214000000.md' })
  t.eq(e10, true, 'MCP: 見せないグループのノートは読めない')
  pol.deny_groups = nil
  pol.basic.rewrite = true
  local _, e11 = call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = '直した' })
  t.ok(not e11, 'MCP: 書き換えを許せば、利用者のノートも頼まれた範囲を書き換えられる')
  t.ok(table.concat(files['/v/20261213000000.md'], '\n'):find('直した', 1, true), 'MCP: 書き換えた')
  local _, e12 = call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = '## 別の見出し' })
  t.eq(e12, true, 'MCP: 書き換えで見出しは変えられない')
  local nn = call('new_note', { title = '新しい考え', text = '一行目\n二行目' })
  local nf = nn:match('%d+%.md')
  t.ok(nf and table.concat(files['/v/' .. nf], '\n'):find('# 新しい考え\n\n一行目\n二行目', 1, true), 'MCP: 日記と別の新しいノートを作れる')
  -- AI チャットの資料のノート（K-1〜K-6）
  local saved_basic = pol.basic
  pol.basic = { read = true, chat = true }
  local c1 = call('append_chat', { ai = 'Claude', role = 'user', text = '質問です\n二行目', title = '最初の質問' })
  local cf = c1:match('%d+%.md')
  t.ok(cf, 'MCP: append_chat は「AI の資料のノートにだけ追記」だけで通る（書き足しは不要）')
  local ctext = table.concat(files['/v/' .. cf], '\n')
  t.ok(ctext:find('chat: Claude', 1, true) and ctext:find('by: ai', 1, true) and ctext:find('chat_at: ', 1, true), 'MCP: チャットの印と作った時刻が付く')
  local jtext = ''
  for pth, l in pairs(files) do if l[2] == 'diary: 2026-12-15' then jtext = table.concat(l, '\n') end end
  t.ok(jtext:find('## 最初の質問\n\n[', 1, true) and jtext:find('](' .. cf .. ')', 1, true) and jtext:find('質問です\n二行目', 1, true), 'MCP: 日記の最後に「## 題・資料へのリンク・書いてと言った言葉」が普通のブロックで入る（グループには入れない）')
  t.ok(ctext:find('### 自分: 最初の質問\n質問です\n二行目', 1, true), 'MCP: 利用者の発言は話者「自分」の小ブロックで、言ったとおりに入る')
  call('append_chat', { ai = 'Claude', role = 'ai', text = '答えです', title = '答え' })
  ctext = table.concat(files['/v/' .. cf], '\n')
  t.ok(ctext:find('### Claude: 答え\n答えです', 1, true), 'MCP: 同じチャットは同じノートの末尾に追記（作ったノートを覚えている）')
  local bulk = call('append_chat', { ai = 'Claude', new = true, entries = { { role = 'ai', text = '一つ目', title = '甲' }, { role = 'ai', text = '二つ目', title = '乙' } } })
  local bf = bulk:match('%d+%.md')
  local btext = bf and table.concat(files['/v/' .. bf], '\n') or ''
  t.ok(btext:find('### Claude: 甲\n一つ目', 1, true) and btext:find('### Claude: 乙\n二つ目', 1, true), 'MCP: entries で会話を1回にまとめて追記できる')
  srv.chats = {}
  local _, e_ask = call('append_chat', { ai = 'Claude', role = 'ai', text = '続き' })
  t.eq(e_ask, true, 'MCP: 覚えていなければ、確かめるまで書かない')
  local ok_note = call('append_chat', { ai = 'Claude', role = 'ai', text = '続き', note = cf })
  t.ok(table.concat(files['/v/' .. cf], '\n'):find('### Claude: 続き', 1, true) and ok_note, 'MCP: ノートを指せば続けられる')
  local _, e_rel = call('append_chat', { ai = 'Claude', role = 'ai', text = 'tag: [x](a.md)', note = cf })
  t.eq(e_rel, true, 'MCP: 本文に tag: / reply: の行は書けない')
  local _, e_plain = call('append_chat', { ai = 'Claude', role = 'ai', text = 'x', note = '20261213000000.md' })
  t.eq(e_plain, true, 'MCP: AI チャットでないノートには追記できない')
  local _, e_jr = call('journal', { text = 'x' })
  t.eq(e_jr, true, 'MCP: 「資料のノートにだけ追記」では、日記には書けない')
  call('write_manual', { text = 'いつも日本語で答える' })
  local mf
  for f, l in pairs(files) do if table.concat(l, '\n'):find('# AI向けマニュアル', 1, true) then mf = f end end
  t.ok(mf and table.concat(files[mf], '\n'):find('いつも日本語で答える', 1, true), 'MCP: AI 向けマニュアルだけは AI が書ける（L-5）')
  pol.basic = { read = true }
  local _, e_off = call('append_chat', { ai = 'Claude', role = 'ai', text = 'x', note = cf })
  t.eq(e_off, true, 'MCP: 許していなければ追記できない')
  pol.basic = saved_basic
  -- 新しいグループ・AI の印・まとめて確認（L-1〜L-3。2026-12-19 決定）
  pol.basic = { read = true, relate = true, organize = true }
  call('read_manual', {})
  pol.answer = false
  local _, e_ng = call('add_tag', { file = '20261213000000.md', heading = '読書の方法', group = '新しい棚', new_group = true })
  t.eq(e_ng, true, 'MCP: 新しいグループは、利用者が許可しなければ作らない')
  pol.answer = true
  call('add_tag', { file = '20261213000000.md', heading = '読書の方法', group = '新しい棚', new_group = true })
  local made
  for _, l in pairs(files) do if l[4] == '# 新しい棚' then made = true end end
  t.ok(made, 'MCP: 確認が取れれば新しいグループを作って入れる')
  local n_ask = #asked
  call('add_tag', { file = '20261214000000.md', heading = '続き', group = '別の棚', new_group = true })
  t.eq(#asked, n_ask, 'MCP: 新しいグループの確認は最初の1回だけ')
  local ch = call('ai_changes', {})
  t.ok(ch:find('タグ%d') and ch:find('これでいいですか', 1, true) and ch:find('1. ', 1, true), 'MCP: AI が作ったものを「タグN・リプライN」のようにまとめて番号つきで見せる: ' .. ch)
  call('confirm_ai_changes', { undo = { tonumber(ch:match('(%d+)%. [^\n]*別の棚')) } })
  t.eq(call('ai_changes', {}), 'AI が作って、まだ確認されていない変更はありません', 'MCP: 確認すると印が消える')
  local all = ''
  for _, l in pairs(files) do all = all .. table.concat(l, '\n') end
  t.ok(all:find('tag: [新しい棚]', 1, true) and not all:find('tag: [別の棚]', 1, true) and not all:find('~ai', 1, true), 'MCP: 番号で指した変更だけ取り消し、残りは印なしで確定')
  pol.basic = saved_basic
  -- 増えたグループ → 分ける（案を見せて OK のあとだけ split_group）
  pol.basic = { read = true, relate = true, organize = true }
  call('read_manual', {})
  local saved_big = Mcp.BIG_GROUP
  Mcp.BIG_GROUP = 1
  local bg = call('big_groups', {})
  t.ok(bg:find('読書', 1, true) and bg:find('分けるか', 1, true), 'MCP: 増えているグループが分かる（文章の数が目印以上）')
  t.ok(call('groups', {}):find('増えています', 1, true), 'MCP: groups の一覧にも「増えています」と出る')
  call('split_group', { group = '読書', parts = { { name = '朗読', items = { '20261213000000.md#読書の方法' } } } })
  local sub_made, moved_ok
  for _, l in pairs(files) do
    if l[4] == '# 朗読' then sub_made = true end
    local tx = table.concat(l, '\n')
    if tx:find('## 読書の方法', 1, true) and tx:find('tag: [朗読](', 1, true) and not tx:find('tag: [読書](', 1, true) then moved_ok = true end
  end
  t.ok(sub_made and moved_ok, 'MCP: 小グループを作り、タグを読書から朗読へ付け替える')
  call('add_tag', { file = '20261214000000.md', heading = '続き', group = '朗読' })
  local alt = call('ai_changes', {})
  t.ok(alt:find('タグ「朗読」を付けました', 1, true) and alt:find('他候補: ', 1, true) and alt:find('読書', 1, true), 'MCP: 「付けたタグ」と「他候補:」（親・兄弟のグループ）を見せる: ' .. alt)
  call('journal', { text = '前に話したことの続き' })
  pol.basic = { read = true, append = true, relate = true, organize = true }
  call('read_manual', {})
  call('journal', { text = '前に話したことの続き' })
  local lk = call('add_link', { file = '20261213000000.md', heading = '読書の方法' })
  t.ok(lk:find('リンクを足しました', 1, true), 'MCP: 「前に話した」時のリンクを今日の日記の最後のブロックに足せる')
  local ch2 = call('ai_changes', {})
  t.ok(ch2:find('リンク%d') and ch2:find('へのリンクを付けました', 1, true), 'MCP: リンクも確認の一覧に出る: ' .. ch2)
  local jr = call('journal', { text = '続きの話', reply_to = '20261213000000.md#読書の方法' })
  t.ok(jr:find('続きとして', 1, true), 'MCP: 過去の文章の続きなら reply_to でリプライでつなぐ')
  local bulk_tag = call('add_tag', { group = '一括', new_group = true, items = { '20261214000000.md#続き', '20261213000000.md#読書の方法' } })
  t.ok(select(2, bulk_tag:gsub('一括', '')) >= 2, 'MCP: items でまとめてグループに入れられる: ' .. bulk_tag)
  Mcp.BIG_GROUP = saved_big
  pol.basic = saved_basic
  pol.custom = 'いつも敬語で'
  srv.seen = {}
  t.ok(call('read_manual', {}):find('いつも敬語で', 1, true), 'MCP: カスタム指示がマニュアルに入る')
  pol.custom = nil
  srv.set_custom = function(x) pol.custom = x end
  call('read_manual', {})
  call('set_custom_instructions', { text = '短く答える' })
  t.eq(pol.custom, '短く答える', 'MCP: AI が頼まれてカスタム指示を変えられる')
  call('read_manual', {})
  call('set_custom_instructions', { text = '' })
  call('read_manual', {})
  t.eq(pol.custom, nil, 'MCP: カスタム指示を消せる')
  call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = '直した', target = '直した' })
  call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = '二度直した', target = '直した' })
  t.ok(table.concat(files['/v/20261213000000.md'], '\n'):find('二度直した', 1, true), 'MCP: 指定した文章だけを書き換えられる')
  local _, e13 = call('rewrite', { file = '20261213000000.md', heading = '読書の方法', text = 'x', target = '存在しない文章' })
  t.eq(e13, true, 'MCP: 指定した文章が無ければ断る')
  t.ok(#hist > 5 and hist[1].tool, 'MCP: 操作の履歴が残る')
end

do -- 先頭の diary: が無くても、ファイル名が日付なら日記（資料に混ざらない）
  local files = {
    ['2026-12-15.md'] = { '# 2026-12-15-名前付き', '', '## 話', '', '本文' },
    ['20261201000000.md'] = { '---', '---', '# 資料', '', '本文' },
  }
  local fs2 = { list = function() local o = {} for k in pairs(files) do o[#o + 1] = k end return o end,
    read = function(p) return files[p:match('[^/]+$')] end, mtime = function() return 1 end }
  local ix = Index.new(fs2, '/v')
  ix:refresh()
  t.eq({ ix.notes['2026-12-15.md'].kind, ix.notes['2026-12-15.md'].date }, { 'diary', '2026-12-15' }, '日付のファイル名は、diary: が無くても日記')
  t.eq(ix.notes['20261201000000.md'].kind, 'note', 'type: group の無い普通のノートは、グループではなくノート')
end

do -- Markdown → HTML（gX の書き出し）
  local H = load_pure('ordoch.core.md_html')
  local html = H.body({ '## 題', '', '本文 **太字** と [名前](x.md) と [外](https://e.com)', '', '- [ ] まだ', '- [x] 済み', '', '<img src="attachments/a.png" width="50%">', '', '```', '<b>', '```' },
    { img = function(src) return 'data:image/png;base64,AAAA' end })
  t.ok(html:find('<h2>題</h2>', 1, true), 'HTML: 見出し')
  t.ok(html:find('<strong>太字</strong>', 1, true), 'HTML: 太字')
  t.ok(html:find('<span class="link">名前</span>', 1, true) and html:find('<a href="https://e.com">外</a>', 1, true), 'HTML: ノートへのリンクは飛ばない・外のリンクは飛ぶ')
  t.ok(html:find('type="checkbox" disabled>', 1, true) and html:find('checked>', 1, true), 'HTML: チェック')
  t.ok(html:find('src="data:image/png;base64,AAAA"', 1, true) and html:find('max%-width:50%%'), 'HTML: 画像は中に含める・大きさも')
  t.ok(html:find('&lt;b&gt;', 1, true) and not html:find('<b>', 1, true), 'HTML: コードの中は文字として')
  t.ok(H.document({ '本文' }, { title = 'x' }):find('<!DOCTYPE html>', 1, true), 'HTML: 1つの文書')
end

do -- gm: ノートを外のアプリで開くコマンド
  local O = load_pure('ordoch.core.openapp')
  t.eq(O.argv('', '/n/a.md', 'linux'), { 'xdg-open', '/n/a.md' }, 'gm: 決めていなければ、その OS の既定のアプリ（Linux）')
  t.eq(O.argv('typora', '/n/a.md', 'linux')[4], 'sh', 'gm: Linux は決めたアプリを切り離して起動する')
  t.ok(O.argv('typora', '/n/a.md', 'linux')[3]:find('setsid -f typora', 1, true), 'gm: setsid で切り離す')
  t.eq(O.argv('Typora', '/n/a.md', 'darwin'), { 'open', '-a', 'Typora', '/n/a.md' }, 'gm: macOS はアプリ名なら open -a')
  t.eq(O.argv('', 'C:\\n\\a.md', 'windows'), { 'cmd.exe', '/c', 'start', '', 'C:\\n\\a.md' }, 'gm: Windows の既定のアプリ')
  t.eq(O.argv('code', 'C:\\n\\a.md', 'windows')[5], 'code', 'gm: Windows は決めたアプリで')
end

do -- MCP の初期設定（2026-12-19 決定）: リンク・リプライとタグ・グループは、はじめから使える。書き足し・書き換えは切れている
  local d = Mcp.policy_from(nil).basic
  t.eq({ d.read, d.append, d.rewrite, d.relate, d.organize }, { true, true, false, true, true }, 'MCP: 初期は、書き換え以外は使える（書き足しは頼まれた時だけ使う決まり）')
  local o = Mcp.policy_from({ perm = 'organize' }).basic
  t.eq({ o.relate, o.organize }, { true, true }, 'MCP: 昔の設定を読んでも、リンク・リプライとタグ・グループは使える')
end

do -- 選んだものの集合（Space / v / V が通る規則）
  local Sel = require('ordoch.core.selection')
  local sel = Sel.new()
  t.eq(Sel.apply(sel, { 'a', 'b', 'c' }), 'added', '選ぶ')
  t.eq(Sel.apply(sel, { 'b' }), 'removed', '選んだ所にすっかり収まる範囲は、その範囲だけ外す')
  t.eq(table.concat(sel.order, ','), 'a,c', '外した所以外は残る（選んだ順のまま）')
  t.eq(Sel.apply(sel, { 'c', 'd' }), 'added', '未選択が1つでもあれば、重複部分も含めて全体を選ぶ')
  t.eq(table.concat(sel.order, ','), 'a,c,d', '部分的な重複で、すでに選んだものは外れない・二重にならない')
  t.eq(Sel.apply(sel, {}), nil, '空の範囲は何もしない')
  Sel.clear(sel)
  t.eq(Sel.count(sel), 0, '全部外す')
end

t.ok(Mcp.MANUAL:find('自分の判断で利用者の文章を書き換えてはならない', 1, true) and Mcp.MANUAL:find('自動的な修正・要約・添削はしない', 1, true)
  and Mcp.MANUAL:find('指摘する', 1, true), 'AI向けマニュアルに、書き換えの原則が書いてある')

t.finish('core')
