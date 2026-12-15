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
local text = load_pure('tsuzuri.core.text')
local parse = load_pure('tsuzuri.core.parse')
local journal = load_pure('tsuzuri.core.journal')
local edit = load_pure('tsuzuri.core.edit')
local rel = load_pure('tsuzuri.core.rel')
load_pure('tsuzuri.core.rename')
local Index = load_pure('tsuzuri.core.index')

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
  local rename = require('tsuzuri.core.rename')
  local Index = require('tsuzuri.core.index')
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
t.eq({ name, created }, { '20261215073000.md', true }, '無ければ作る（14桁の名前）')
t.eq(files['/v/20261215073000.md'], { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '' }, '新しい日記の中身')
name, created = journal.ensure(fs, '/v', '2026-12-15', now)
t.eq({ name, created }, { '20261215073000.md', false }, '2回目は同じものを開く（1日1つ）')
files['/v/20261216073000.md'] = { 'x' }
name = journal.ensure(fs, '/v', '2026-12-16', os.time({ year = 2026, month = 12, day = 16, hour = 7, min = 30, sec = 0 }))
t.eq(name, '20261216073001.md', '名前がぶつかったら1秒ずらす')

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
t.eq(idx:path('20261202000000.md'), 'PKM/紙', 'グループのパス')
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
t.eq(idx:path('20261204000000.md'), 'B/A', '循環しても止まる')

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

t.finish('core')
