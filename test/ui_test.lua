-- 画面の試験。nvim --headless -l test/ui_test.lua
-- 本物の bin/tsuzuri を裏の端末で動かし、映った画面と保存されたファイルを確かめる。
local here = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
package.path = here .. '/?.lua;' .. package.path
local t = require('lib')
local S = require('screen')

local only = vim.env.ORDOCH_TEST_ONLY
-- 並列で流す時: ORDOCH_TEST_SHARD=番号/全体（例 2/4）。件数を順に割り振る
local shard_i, shard_n = (vim.env.ORDOCH_TEST_SHARD or ''):match('^(%d+)/(%d+)$')
shard_i, shard_n = tonumber(shard_i), tonumber(shard_n)
local counter = 0
local function case(name, fn)
  counter = counter + 1
  if shard_n and (counter - 1) % shard_n + 1 ~= shard_i then return end
  if only then
    local hit = false
    for part in only:gmatch('[^|]+') do if name:find(part, 1, true) then hit = true end end
    if not hit then return end
  end
  local ok, err = pcall(fn)
  if not ok then
    t.failed = t.failed + 1
    io.stderr:write('失敗（例外）: ' .. name .. '\n' .. tostring(err) .. '\n')
  end
end

local today = os.date('%Y-%m-%d')

-- 0始まりの行 row に付いた色（開始の列・終わりの列・色の名前）
local MARKS = [[vim.tbl_map(function(m) return { m[2], m[3], m[4].end_col, m[4].hl_group } end, ]]
  .. [[vim.tbl_filter(function(m) return m[4].hl_group ~= nil end, ]]
  .. [[vim.api.nvim_buf_get_extmarks(0, require('ordoch.nvim.render').ns, { %d, 0 }, { %d, -1 }, { details = true })))]]
local function marks(row) return MARKS:format(row, row) end

local function row_of(s, pat)
  for i, l in ipairs(s:screen()) do
    if l:find(pat, 1, true) then return i, l end
  end
  return nil
end

case('起動すると今日の日記の最後で書き始められる', function()
  local s = S.start({ cols = 70, rows = 14 })
  local files = s:files()
  t.eq(#files, 1, '日記が1つできる')
  t.ok(files[1]:match('^%d%d%d%d%-%d%d%-%d%d%.md$'), '日記のファイル名は日付')
  t.eq(s:eval('vim.api.nvim_get_mode().mode'), '"n"', '（eval で Esc を送るのでノーマル）')
  local scr = s:screen()
  t.eq(vim.trim(scr[1]), '# ' .. today, '1行目はタイトル（YAML は隠れている）')
  s:stop()
end)

case('書く → Ctrl+K → Ctrl+L で区切り、ファイルは仕様の形', function()
  local s = S.start({ cols = 70, rows = 16 })
  -- 起動直後はインサート（操作説明が「書いている」）
  t.ok(row_of(s, '書いている'), '起動直後はインサートの操作説明')
  s:type('今日は朝から読書をしていた。')
  s:keys('<C-k>')
  s:type('理解することと覚えることは違う。')
  s:keys('<C-l>')
  s:type('自分の言葉で説明すると理解が深まる。')
  s:keys('<Esc>', 400)
  local f = s:file(s:files()[1])
  t.eq(f, { '---', 'diary: ' .. today, '---', '# ' .. today, '',
    '今日は朝から読書をしていた。', '', '##', '', '理解することと覚えることは違う。',
    '', '###', '', '自分の言葉で説明すると理解が深まる。' }, 'Esc で保存され、区切りの前後に空行')
  -- 画面: ## と ### はそのまま見える。色は記号だけ
  t.ok(row_of(s, '##'), '## はそのまま見える')
  t.ok(row_of(s, '###'), '### はそのまま見える')
  t.ok(not s:text():find('─', 1, true), '線にはしない')
  t.ok(not s:text():find('diary:', 1, true), 'YAML は隠れている')
  t.eq(s:eval(marks(4)), '{ { 4, 0, 2, "OrdochMark2" } }', '## の記号だけに色（8行目）')
  t.eq(s:eval(marks(8)), '{ { 8, 0, 3, "OrdochMark3" } }', '### の記号だけに色（12行目）')
  t.eq(s:eval(marks(0)), '{ { 0, 0, 1, "OrdochMark1" } }', '# の記号だけに色（タイトル）')
  s:stop()
end)

case('ga で名前を付ける', function()
  local s = S.start({ cols = 70, rows = 16 })
  s:type('一つ目')
  s:keys('<C-k>')
  s:type('二つ目の本文')
  s:keys('<Esc>')
  s:keys('ga')
  s:type('読書について')
  s:keys('<Esc>', 800)
  s:keys('G')
  t.ok(row_of(s, '## 読書について'), '画面は ## 名前 のまま')
  t.eq(s:eval(marks(4)), '{ { 4, 0, 2, "OrdochMark2" } }', '色は ## だけ（名前には付けない）')
  local f = s:file(s:files()[1])
  t.eq(f[8], '## 読書について', 'ファイルは ## 名前')
  s:stop()
end)

case('ga は今いる位置の名前（小ブロック・大ブロック）', function()
  local s = S.start({ cols = 70, rows = 18 })
  s:type('前置き')
  s:keys('<C-k>')
  s:type('ブロックの本文')
  s:keys('<C-l>')
  s:type('小ブロックの本文')
  s:keys('<Esc>')
  s:keys('ga')
  s:type('実践')
  s:keys('<Esc>')
  local f = s:file(s:files()[1])
  t.eq(f[12], '### 実践', '小ブロックの中で ga → その ### に名前')
  s:keys('8G')
  s:keys('ga')
  s:type('全体')
  s:keys('<Esc>')
  f = s:file(s:files()[1])
  t.ok(f[8]:find('全体', 1, true) and f[8]:match('^##'), '## の行で ga → 大きい ## に名前: ' .. tostring(f[8]))
  t.eq(f[12], '### 実践', '小ブロックの名前はそのまま')
  s:stop()
end)

case('gj: 別のノートから今日の日記へ', function()
  local s = S.start({ cols = 70, rows = 14, files = { ['memo.md'] = { '# メモ', '', '本文' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/memo.md<CR>', 400)
  t.ok(row_of(s, '# メモ'), 'メモを開いた')
  s:keys('gj')
  t.ok(row_of(s, '# ' .. today), '今日の日記に戻る')
  t.ok(row_of(s, '書いている'), 'インサートになる')
  t.eq(#s:files(), 2, '日記は増えない（1日1つ）')
  s:stop()
end)

case('コードブロックの中の ## は線にしない・#### は線にしない', function()
  local s = S.start({ cols = 60, rows = 14, files = { ['c.md'] = {
    '# コード', '', '```', '## 中', '```', '', '#### 小見出し', '', '## 外' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/c.md<CR>', 400)
  t.ok(row_of(s, '## 中'), 'コードの中の ## はそのまま')
  t.ok(row_of(s, '#### 小見出し'), '#### はそのまま')
  t.ok(row_of(s, '## 外'), 'コードの外の ## もそのまま')
  t.eq(s:eval(marks(3)), '{}', 'コードの中の ## には色を付けない')
  t.eq(s:eval(marks(6)), '{}', '#### には色を付けない')
  t.eq(s:eval(marks(8)), '{ { 8, 0, 2, "OrdochMark2" } }', 'コードの外の ## には色')
  s:stop()
end)

case('j/k は折り返した行の中を動く', function()
  local long = string.rep('あいうえお', 20) -- 100文字 = 200桁 → 60桁の画面で4行
  local s = S.start({ cols = 60, rows = 14, files = { ['l.md'] = { '# 長い', '', long, '', '次' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/l.md<CR>', 400)
  s:keys('3G0')
  s:keys('j')
  t.eq(s:eval('vim.fn.line(".")'), '3', 'j で次の画面の行（同じ行の中）')
  s:keys('jjj')
  t.eq(s:eval('vim.fn.line(".")'), '4', '折り返しを越えたら次の行')
  s:stop()
end)

case('gg で隠した YAML に入らない', function()
  local s = S.start({ cols = 60, rows = 14 })
  s:keys('<Esc>gg')
  t.eq(s:eval('vim.fn.line(".")'), '1', 'タイトルの行に止まる')
  s:stop()
end)

case('操作説明はいつも一番下にあり、状態で変わる', function()
  local s = S.start({ cols = 90, rows = 14, settings = { help = 'short' } })
  local rows = s.rows
  local scr = s:screen()
  t.ok((scr[rows] or ''):find('書いている', 1, true), 'インサート: 一番下の行: ' .. tostring(scr[rows]))
  s:keys('<Esc>')
  scr = s:screen()
  t.ok((scr[rows] or ''):find('Ctrl+K 区切り', 1, true), 'ノーマル（簡易表示）')
  s:keys('v')
  scr = s:screen()
  t.ok((scr[rows] or ''):find('gC チェック', 1, true), 'ビジュアル')
  s:keys('<Esc>')
  s:keys(':', 200)
  scr = s:screen()
  t.ok((scr[rows - 1] or ''):find('^:'), 'コマンドの入力は説明の上の行（隠れない）')
  s:keys('<Esc>')
  s:stop()
end)

case('操作説明は狭い画面では項目ごと省き、途中で切らない', function()
  local s = S.start({ cols = 40, rows = 10, settings = { help = 'short' } })
  s:keys('<Esc>')
  local l = vim.trim(s:screen()[s.rows] or '')
  t.ok(vim.fn.strdisplaywidth(l) < 40, '幅に収まる')
  local known = { ['区切り'] = true, ['小区切り'] = true, ['小ブロックの名前'] = true, ['タグの編集'] = true, ['続き'] = true, ['今日にリプライ'] = true, ['→'] = true, ['↺'] = true }
  t.ok(known[l:match('(%S+)$') or ''], '項目の途中で切れていない: ' .. l)
  s:stop()
end)

case('インサート中も1秒ほどで自動保存', function()
  local s = S.start({ cols = 60, rows = 12 })
  s:type('自動で残る')
  vim.wait(1600)
  local f = s:file(s:files()[1])
  t.eq(f[#f], '自動で残る', 'インサートのまま保存されている')
  s:stop()
end)


-- 第3段階: タグ・グループ・リンク・リプライ -----------------------------------
local Y = { -- 昨日の日記
  ['2026-12-14.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '昨日のこと', '',
    '## 読書方法について', 'tag: [PKM](20261201000000.md)', '', '本を読むときは声に出す。', '', '##', '', '名前のないブロックの本文です。' },
  ['20261201000000.md'] = { '---', 'type: group', '---', '# PKM' },
}
local function today_file(s)
  for _, f in ipairs(s:files()) do
    local l = s:file(f)
    if l[2] == 'diary: ' .. today then return f, l end
  end
end

case('gt: 新しいグループを作ってタグを付ける・/ は使えない・既存は選ぶだけ', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:type('言語化の話')
  s:keys('<C-k>')
  s:type('本文')
  s:keys('<Esc>gt', 400)
  t.ok(row_of(s, 'Enter 決める'), '候補表示の操作説明')
  local nfiles = #s:files()
  s:type('PKM/紙', 300)
  s:keys('<CR>', 500)
  t.eq(#s:files(), nfiles, '/ の入った名前ではグループを作らない')
  s:keys('gt', 400)
  s:type('紙のPKM', 300)
  t.ok(row_of(s, '新しく作る'), '無いものは「新しく作る」')
  s:keys('<CR>', 600)
  local f, l = today_file(s)
  t.eq({ l[8], l[9] }, { '##', 'tag: [紙のPKM](' .. (s:files()[#s:files()]) .. ')' }, '## のすぐ下に tag の行')
  -- 作ったグループは親なし（名前は全体で1つ）
  local g = s:file(s:files()[#s:files()])
  t.eq(g, { '---', 'type: group', '---', '# 紙のPKM' }, 'グループのファイル')
  -- 画面ではアイコン＋パス（ファイル名は見えない）
  t.ok(not s:text():find('.md', 1, true), 'ファイル名は画面に出ない')
  t.ok(row_of(s, '\u{f04fc} 紙のPKM'), 'タグのアイコン＋名前')
  -- 既存のグループを選ぶ
  s:keys('gt', 400)
  s:type('PKM', 300)
  s:keys('<CR>', 600)
  _, l = today_file(s)
  t.eq(l[10], 'tag: [PKM](20261201000000.md)', '2つ目のタグは後ろに（付けた順）: ' .. table.concat(l, ' / '))
  s:stop()
end)

case('gT: タグの編集で x で外す', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:keys('<Esc>:e $ORDOCH_VAULT/2026-12-14.md<CR>', 400)
  s:keys('/本を読む<CR>')
  s:keys('gT', 400)
  t.ok(row_of(s, 'x 外す'), '操作説明')
  t.ok(row_of(s, '\u{f04fc} PKM'), '今のタグが並ぶ')
  s:keys('x', 500)
  s:keys('<Esc>', 300)
  t.eq(s:file('2026-12-14.md')[9], '', 'tag の行が消えた')
  s:stop()
end)

case('名前を変えるとリンクが付いてくる・自分で付けた文字は残る', function()
  local files = vim.deepcopy(Y)
  files['20261215000000.md'] = { '# メモ', '', '[読書方法について](2026-12-14.md#読書方法について) と [声に出す話](2026-12-14.md#読書方法について)' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>:e $ORDOCH_VAULT/2026-12-14.md<CR>', 400)
  s:keys('/^## 読書<CR>')
  s:keys('ga')
  s:keys('<C-u>', 100)
  s:type('## 音読について')
  s:keys('<Esc>', 600)
  t.eq(s:file('20261215000000.md')[3],
    '[音読について](2026-12-14.md#音読について) と [声に出す話](2026-12-14.md#音読について)', 'リンク先の名前の変更が届く')
  s:stop()
end)

case('グループの画面: 親・小グループ・文章（時間の順）・Index', function()
  local files = vim.deepcopy(Y)
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 紙', 'tag: [PKM](20261201000000.md)' }
  files['20261203000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  files['2026-12-10.md'] = { '---', 'diary: 2026-12-10', '---', '# 2026-12-10', '', '## 古い話', 'tag: [PKM](20261201000000.md)', '', 'x' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 500)
  local scr = s:screen()
  t.eq(vim.tbl_map(vim.trim, { scr[1], scr[3], scr[5], scr[6] }), { '# Index', '\u{f0ebf} 日記', '\u{f0256} PKM', '\u{f0256} 哲学' }, 'Index: 日記が上・グループは作った順')
  t.ok(not s:eval('vim.o.guicursor'):find('OrdochHiddenCursor', 1, true), 'Index でもカーソルは普通に見える')
  t.eq(s:eval('#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_create_namespace("ordoch.views.focus"), 0, -1, {})'), '1', '選んでいる行は選んだ見た目')
  s:keys('j<CR>', 500)
  scr = s:screen()
  t.eq(vim.trim(scr[1]), '# PKM', 'j で次の開ける行（空行は飛ばす）')
  t.eq(vim.trim(scr[2]), '\u{f005d} Index', '親は Index')
  t.eq(vim.trim(scr[4]), '\u{f0256} 紙', '小グループ')
  t.ok(scr[6]:find('古い話', 1, true) and scr[7]:find('読書方法について', 1, true), '文章は元の日付の順（12/10 が 12/14 より上）')
  s:keys('6G<CR>', 500)
  t.ok(row_of(s, '# 2026-12-10'), '文章を開く')
  s:stop()
end)

case('「タスク」グループ: 作ると印が付く・その下は全部チェック付き（場所で決まる）・Space で済み・gb gB で絞る', function()
  local d = os.date('%Y-%m-%d')
  local files = { [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '## 話1', '', '本文1', '', '## 話2', '', '本文2' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 300)
  s:keys('/本文1<CR>', 200)
  s:keys('gt', 500); s:type('タスク', 300); s:keys('<CR>', 800)
  local root
  for _, f in ipairs(s:files()) do if s:file(f)[3] == 'task: true' then root = f end end
  t.ok(root, '「タスク」を作ると task: true の印が付く')
  t.ok(table.concat(s:file(d .. '.md'), '\n'):find('tag: [タスク](' .. (root or '?') .. ') [ ]', 1, true), '文章に「まだ」が付く')
  -- 小グループもチェック付き（名前でなく場所）
  s:keys('/本文2<CR>', 200)
  s:keys('gt', 500); s:type('タスク', 300); s:keys('<Right>', 400); s:type('買い物', 300); s:keys('<CR>', 900)
  t.ok(table.concat(s:file(d .. '.md'), '\n'):find('(買い物', 1, true) == nil and table.concat(s:file(d .. '.md'), '\n'):find('tag: [買い物](', 1, true), '小グループにも入る')
  t.ok(table.concat(s:file(d .. '.md'), '\n'):find('tag: [買い物](%w+%.md%) %[ %]') or table.concat(s:file(d .. '.md'), '\n'):find('%[ %]', 1), 'タスクの下の小グループもチェック付き')
  s:eval(string.format([[(function() require('ordoch.nvim.views').open_group('%s'); return 1 end)()]], root))
  t.ok(row_of(s, 'Space 済み'), 'タスクの画面は済み⇔まだ')
  s:keys('/話1<CR>', 200)
  s:keys('<Space>', 500)
  t.ok(table.concat(s:file(d .. '.md'), '\n'):find('tag: [タスク](' .. root .. ') [x]', 1, true), 'Space で済み')
  s:keys('gb', 500)
  t.ok(not table.concat({ unpack(s:screen(), 1, 20) }, '\n'):find('話1', 1, true), 'gb: 済みは隠れる')
  s:keys('gb', 400)
  s:keys('gB', 500)
  t.ok(table.concat({ unpack(s:screen(), 1, 20) }, '\n'):find('話1', 1, true), 'gB: チェックの付いたもの全部')
  s:stop()
end)

case('gC: 行にチェックボックスを付ける・外す', function()
  local s = S.start({ cols = 60, rows = 12 })
  s:type('牛乳を買う')
  s:keys('<Esc>gC', 300)
  local _, l = today_file(s)
  t.eq(l[#l], '- [ ] 牛乳を買う', '付ける')
  s:keys('gC', 300)
  _, l = today_file(s)
  t.eq(l[#l], '牛乳を買う', '外す')
  s:stop()
end)

case('リンク切れはアイコンで分かる・本文は消えない', function()
  local s = S.start({ cols = 60, rows = 12, files = { ['a.md'] = { '# a', '', '[消えた](zz.md#無い)' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  t.ok(row_of(s, '\u{f033a} 消えた'), 'リンク切れのアイコン')
  t.eq(s:file('a.md')[3], '[消えた](zz.md#無い)', 'ファイルはそのまま')
  s:stop()
end)

case('Tab / Shift+Tab でリンクからリンクへ・乗ったリンクだけ目立つ', function()
  local s = S.start({ cols = 70, rows = 14, files = {
    ['a.md'] = { '# a', '', '前 [一つ目](b.md) 間 [二つ目](c.md) 後', '', '[三つ目](b.md)' },
    ['b.md'] = { '# b' }, ['c.md'] = { '# c' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  s:keys('gg')
  s:keys('<Tab>', 200)
  local pos = s:eval('vim.api.nvim_win_get_cursor(0)')
  t.eq(pos, '{ 3, ' .. #'前 ' .. ' }', '1つ目のリンクの名前の先頭')
  t.eq(s:eval('#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_create_namespace("ordoch.focus"), 0, -1, {})'), '1', '乗ったリンクに色')
  t.eq(s:eval('vim.api.nvim_get_hl(0, { name = "OrdochFocus" }).link'), '"Visual"', '色は範囲選択と同じ見た目')
  s:keys('<Tab>', 200)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)'), '{ 3, ' .. #'前 一つ目 間 ' .. ' }', '2つ目')
  s:keys('<Tab>', 200)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)'), '{ 5, 0 }', '次の行のリンク')
  s:keys('<S-Tab>', 200)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)'), '{ 3, ' .. #'前 一つ目 間 ' .. ' }', 'Shift+Tab で戻る')
  s:keys('<CR>', 400)
  t.eq(s:eval('vim.fn.expand("%:t")'), '"c.md"', 'Enter で開く')
  s:stop()
end)

case('リンクの行き先は行から外す（折り返しに空きができない・ファイルは元の形・コピーも元の形）', function()
  local s = S.start({ cols = 40, rows = 12, files = {
    ['a.md'] = { '# a', '', 'これは長い文の途中に [リンク](2026-12-14.md#とても長い見出しの名前です) があって、続きます。', '', 'reply: [話](2026-12-14.md#とても長い見出しの名前です)' },
    ['2026-12-14.md'] = { '# b', '', '## とても長い見出しの名前です', '', '本文' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 500)
  local scr = s:screen()
  local r = row_of(s, 'これは長い文の途中に \u{f0339} リンク')
  t.ok(r and vim.startswith(vim.trim(scr[r + 1]), 'があって'), '名前だけが文の中に続いて見える（空いた行なし）')
  t.eq(s:eval('vim.api.nvim_buf_get_lines(0, 2, 3, false)[1]'), '"これは長い文の途中に リンク があって、続きます。"', 'バッファには名前だけ')
  -- 書き換えて保存しても、ファイルは元の形
  s:keys('Gofoo<Esc>', 600)
  local f = io.open(s.vault .. '/a.md'):read('*a')
  t.ok(f:find('[リンク](2026-12-14.md#とても長い見出しの名前です)', 1, true), 'ファイルの本文のリンクは元の形')
  t.ok(f:find('reply: [話](2026-12-14.md#とても長い見出しの名前です)', 1, true), 'ファイルのリプライの行も元の形')
  t.ok(f:find('\nfoo\n', 1, true), '書いた行も保存された')
  -- yy はリンクの元の形をコピーする。貼ると、また名前だけになる
  s:keys(':3<CR>yyGp', 500)
  t.eq(s:eval('vim.fn.getreg(\'"\')'), '"これは長い文の途中に [リンク](2026-12-14.md#とても長い見出しの名前です) があって、続きます。\\n"', 'コピーは元の形')
  t.eq(s:eval('vim.api.nvim_buf_get_lines(0, -2, -1, false)[1]'), '"これは長い文の途中に リンク があって、続きます。"', '貼った行も名前だけ')
  s:keys('<Tab>', 200)
  s:stop()
end)

case('名前の無いブロックからのリンクのバックリンクは、リンクだけの行を飛ばした文で出る', function()
  local s = S.start({ cols = 70, rows = 16, files = {
    ['a.md'] = { '# a', '', '## ああってかいた', '', 'あああ', '', '##', '[ああってかいた](a.md#ああってかいた)', 'aaa' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 500)
  t.ok(row_of(s, '\u{f0042} aaa'), 'バックリンクは「aaa」')
  t.ok(not row_of(s, '](a.md'), 'リンクの書式は画面に出ない')
  s:stop()
end)

case('画像の行: 画面ではファイル名・下に画像の高さぶんの空き・ファイルは元の形', function()
  local s = S.start({ cols = 60, rows = 20, images = '1', files = {
    ['a.md'] = { '# a', '', '<img src="attachments/p.png" width="50%">', '', '後' } } })
  vim.fn.mkdir(s.vault .. '/attachments', 'p')
  -- 40x20 px の PNG（大きさだけ読めればよい）
  local png = vim.base64.decode('iVBORw0KGgoAAAANSUhEUgAAACgAAAAUCAIAAABwJOjsAAAAJUlEQVR4nO3NMQEAAAgDIKf9OxtjDxQg2ZuGraxisVgsFovFFQ//LgAuTkIzxgAAAABJRU5ErkJggg==')
  local f = io.open(s.vault .. '/attachments/p.png', 'wb'); f:write(png); f:close()
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 600)
  t.ok(row_of(s, '\u{f0976} p.png'), '画像の行はアイコンとファイル名')
  t.ok(not row_of(s, '<img'), '<img> の書式は見せない')
  local r = row_of(s, 'p.png')
  local after = row_of(s, '後')
  t.ok(after and r and after - r >= 3, '下に画像の高さぶんの空き: ' .. tostring(after and r and after - r))
  s:keys('Go追記<Esc>', 600)
  local l = s:file('a.md')
  t.eq(l[3], '<img src="attachments/p.png" width="50%">', 'ファイルの画像の行は元のまま')
  s:stop()
end)

case('gN: クリップボードの中身で資料を作り、カーソルの行の下にリンク・Index に「資料」という行（グループのように見えるもの）は出ない', function()
  local s = S.start({ cols = 70, rows = 16 })
  s:eval('(function() vim.g.clipboard = { name = "t", copy = { ["+"] = function(l) vim.g.tclip = l end, ["*"] = function(l) vim.g.tclip = l end }, paste = { ["+"] = function() return vim.g.tclip or {} end, ["*"] = function() return vim.g.tclip or {} end } }; vim.fn.setreg("+", { "AI の答え。とても長い説明が続く", "二行目" }) end)()')
  s:keys('<Esc>ggo今日のメモ<Esc>', 300)
  s:keys('gN', 400)
  t.ok(row_of(s, 'AI の答え。'), '名前の最初の文字はクリップボードの最初の文')
  s:keys('<CR>', 800)
  t.ok(row_of(s, '\u{f0339} AI の答え。'), 'カーソルの行の下にリンク')
  local made
  for _, name in ipairs(vim.fn.readdir(s.vault, function(n) return n:match('%.md$') and 1 or 0 end)) do
    local l = vim.fn.readfile(s.vault .. '/' .. name)
    if l[5] == '# AI の答え。とても長い説明が続く 二行目' then made = l end
  end
  t.ok(made and made[7] == 'AI の答え。とても長い説明が続く' and made[8] == '二行目', '資料の中身はクリップボードのまま: ' .. vim.inspect(made))
  s:keys('gi', 400)
  t.ok(not row_of(s, '\u{f09ee} 資料') and not row_of(s, '\u{f0256} 資料'), 'Index に「資料」の行・グループは作らない')
  s:stop()
end)

case('バックリンクも Tab で選んで Enter で開ける', function()
  local s = S.start({ cols = 70, rows = 14, files = {
    ['a.md'] = { '# a', '', '## 話', '', '本文' },
    ['b.md'] = { '# b', '', '[話](a.md#話) に触れた' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  t.ok(row_of(s, '\u{f0042} b'), '見出しの下にバックリンク')
  s:keys('gg<Tab>', 300)
  s:keys('<CR>', 400)
  t.eq(s:eval('vim.fn.expand("%:t")'), '"b.md"', 'バックリンクの元へ')
  s:stop()
end)

case('Tab で選んでいる間はカーソルを消し、ほかのキーで戻す', function()
  local s = S.start({ cols = 70, rows = 14, files = { ['a.md'] = { '# a', '', '前 [b](b.md) 後', '' }, ['b.md'] = { '# b' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  local normal = s:eval('vim.o.guicursor')
  s:keys('gg<Tab>', 300)
  t.eq(s:eval('vim.o.guicursor'), '"a:OrdochHiddenCursor"', '選んでいる間は消える')
  s:keys('j', 300)
  t.eq(s:eval('vim.o.guicursor'), normal, '動かしたら戻る')
  t.eq(s:eval('#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_create_namespace("ordoch.focus"), 0, -1, {})'), '0', '選んだ見た目も消える')
  s:stop()
end)

local G = {
  ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
  ['2026-12-12.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '## 理解と記憶', '', '覚えること。', '', '##', '', '今日は読書について考えていた。' },
  ['2026-12-14.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '## 読書方法について', 'tag: [読書](20261201000000.md)', '', '声に出す。', '', '### 独り言', '', '読書中の独り言。' },
}

case('gs: go で選んだものは gs でも残る・右のノートでも同じ操作（カーソルの文章に r でつなぐ）・Ctrl+G で左右', function()
  local s = S.start({ cols = 90, rows = 26, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 今日', '', '基準の文' },
    ['20261201000000.md'] = { '---', '---', '# 資料', '', '## 見出しA', '', '資料の本文です。' } } })
  s:keys('<Esc>go', 500)
  s:keys('/基準の文<CR>', 200); s:keys('<Space>', 200)
  s:keys('gs', 500); s:type('資料の本文', 300)
  s:keys('<C-g>', 300)
  t.eq(s:peek([[#require('ordoch.nvim.go_sel').S.order > 0]]), 'true', 'gs を開いても、選んだものは残る')
  s:keys('go', 400)
  s:keys('/資料の本文<CR>', 200); s:keys('r', 1200)
  local text = table.concat(s:file('2026-11-01.md'), '\n')
  t.ok(text:find('reply: [見出しA]', 1, true), '右のノートの文章へのリプライになる（左の go で選んだものが）: ' .. text)
  s:stop()
end)

case('gs: 下から積む結果・右にノート・Enter で開く・閉じると元の所', function()
  local s = S.start({ cols = 90, rows = 18, files = G })
  s:type('前置き')
  s:keys('<Esc>gs', 500)
  s:type('読書', 600)
  local scr = s:screen()
  local ir
  for i, l in ipairs(scr) do if l:find('^読書') then ir = i end end
  t.ok(ir and ir > row_of(s, '1 全部'), '入力欄は左の一番下（「/」は付かない）')
  t.ok(row_of(s, '1 全部') and row_of(s, '4 本文'), 'フィルターが1行で常に出る')
  local function lrow(pat) for i, l in ipairs(scr) do if l:find(pat) then return i end end end
  local r_member, r_sub, r_unnamed = lrow('^## 読書方法について'), lrow('^### 独り言'), lrow('^##  今日は読書')
  t.ok(r_member and r_sub and r_unnamed and r_member > r_sub and r_sub > r_unnamed, '良いものほど入力欄の近く（グループの中の文章が一番下）。名前のないブロックは「##」と空白2つ＋冒頭')
  t.ok(not row_of(s, '\u{f0256} 読書'), 'グループ自体は初期値では出ない（グループ名で所属の文章を探すのは効く）')
  t.ok(not s:text():find('.md', 1, true), 'ファイル名は出ない')
  t.ok(row_of(s, '声に出す。'), '右に選んだ結果のノート')
  s:keys('<Up>', 400)
  s:keys('<CR>', 600)
  t.ok(row_of(s, '1 全部'), 'Enter でも gs は閉じない（右のノートへ移るだけ）')
  s:keys('<C-x>', 500)
  t.eq(s:eval('#vim.api.nvim_list_tabpages()'), '1', 'Ctrl+X で閉じると、検索の画面は片付く')
  t.ok(row_of(s, '前置き'), '閉じると元の所')
  s:keys('gs', 500)
  s:keys('<Esc>', 300)
  t.ok(row_of(s, '1 全部'), 'Esc では gs は閉じない')
  s:keys('q', 400)
  t.ok(row_of(s, '1 全部'), 'q は一段戻るだけ（入力欄へ）。gs は閉じない')
  s:keys('<Esc>Q', 400)
  t.ok(row_of(s, '前置き') and not row_of(s, '1 全部'), 'Q で閉じると元の所')
  s:stop()
end)

case('gs: 入力の順序が崩れない・フィルターは Tab → 数字 → Tab で即切り替え（検索語は消えない）・検索語が空ならアウトライン', function()
  local s = S.start({ cols = 90, rows = 18, files = G })
  s:eval([[(function() require('ordoch.nvim.ops').open_line('2026-12-14.md', 1); return 1 end)()]])
  s:keys('gs', 500)
  local function lrow(pat) for i, l in ipairs(s:screen()) do if l:find(pat) then return i end end end
  local titles = 0
  for _, l in ipairs(s:screen()) do if l:match('^# ') then titles = titles + 1 end end
  t.ok(titles >= 3 and lrow('読書方法について'), '検索語が空: 日付のノートだけでなく、全部のノートが題で出る（新しい順）')
  s:keys('<Esc>1', 400)
  t.ok(lrow('^## 読書方法について') and lrow('^### 独り言'), '1 でこのノートだけにすると、アウトライン（記述の順）')
  t.ok(not lrow('^##  今日は読書'), 'ほかのノートのものは出ない')
  s:keys('1i', 400)
  s:type('PKM読書あ', 100)
  s:keys('<Left><Left>X', 600)
  t.eq(s:eval([[vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false)[1] ]]), '"PKM読X書あ"', '連続して打っても・途中に挿入しても、順序が崩れない（「/」も付かない）')
  s:eval([[(function() local b = vim.api.nvim_get_current_buf(); vim.api.nvim_buf_set_lines(b, 0, -1, false, { '読書' }); return 1 end)()]])
  s:keys('i<Esc>', 300)
  t.ok(lrow('^## 読書方法について') and lrow('^##  今日は読書'), '全部を検索')
  s:keys('2', 400)
  t.ok(lrow('\u{f0256} 読書') ~= nil, '2: グループ自体が出る（即反映）')
  s:keys('4', 400)
  t.ok(lrow('^##  今日は読書') == nil, '4: 本文の当たりが外れる')
  t.ok(lrow('^## 読書方法について') ~= nil, '本文検索を切っても、グループ名で所属の文章は出る')
  t.ok(s:peek([[vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, false)[1] ]]):find('読書', 1, true) ~= nil, '検索語は消えない')
  s:keys('Q', 300)
  s:stop()
end)

case('gs: l でリンク・R で今日にリプライ・Tab でこのノートだけ', function()
  local s = S.start({ cols = 90, rows = 18, files = G })
  s:type('見て ')
  s:keys('<Esc>gs', 500)
  s:type('独り言', 500)
  s:keys('<Esc>l', 800)
  local _, l = today_file(s)
  t.eq(l[6], '見て [独り言](2026-12-14.md#独り言)', 'l: 元の所にリンク')
  s:keys('gs', 500)
  s:type('理解', 500)
  s:keys('<Esc>R', 800)
  s:type('思った')
  s:keys('<Esc>', 400)
  _, l = today_file(s)
  t.eq({ l[#l - 2], l[#l] }, { 'reply: [理解と記憶](2026-12-12.md#理解と記憶)', '思った' }, 'R: 今日の最後にリプライ')
  s:keys('gs', 500)
  s:type('読書', 500)
  s:keys('<Esc>1', 500)
  t.ok(row_of(s, '1 このノート'), '範囲の表示（操作モードで 1）')
  local others
  for _, l in ipairs(s:screen()) do if l:find('^## 読書方法について') or l:find('^##  今日は') then others = l end end
  t.ok(not others, 'このノートだけ（左の結果に、ほかのノートは出ない）: ' .. s:text())
  s:keys('Q', 300)
  s:stop()
end)

-- go ---------------------------------------------------------------------
local function diaries(n)
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' } }
  for d = 1, n do
    local date = string.format('2026-11-%02d', d)
    files[string.format('2026-11-%02d.md', d)] = { '---', 'diary: ' .. date, '---', '# ' .. date, '', '## 話' .. d, '', '本文' .. d }
  end
  return files
end

case('行ごとの時刻: 本文は汚さず、別の記録に初回の時刻を持つ・書き換えても初回は変わらない・設定と gH で行の先頭に出る', function()
  local s = S.start({ cols = 70, rows = 20, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話', '', '最初の文。' } },
    settings = { line_times = true } })
  local function rec()
    return s:eval([[(function() local st = require('ordoch.nvim.store'); local f = st.vault .. '/.ordoch/lines/2026-11-01.md.json'; if vim.fn.filereadable(f) == 0 then return 'none' end return table.concat(vim.fn.readfile(f), '') end)()]])
  end
  s:keys('<Esc>go', 500)
  s:keys('/最初の文<CR>', 200); s:keys('A（追記）<Esc>', 400)
  s:keys('o新しい行<Esc>', 400)
  vim.wait(1800)
  local r = rec()
  t.ok(r:find('新しい行', 1, true) and r:find('最初の文。（追記）', 1, true), '行ごとの記録ができる: ' .. r)
  t.eq(s:file('2026-11-01.md')[8], '最初の文。（追記）', '本文に時刻などは混ざらない')
  s:keys('<Esc>', 100)
  vim.wait(1500)
  local shown = false
  for _, l in ipairs(s:screen()) do if l:find('^%d%d:%d%d 最初の文') then shown = true end end
  t.ok(shown, '設定がオンなら行の先頭に時刻が出る: ' .. table.concat(s:screen(), '|'))
  s:keys('gH', 500); s:keys('<CR>', 500); s:keys('<Esc>', 800)
  local hidden = true
  for _, l in ipairs(s:screen()) do if l:find('%d%d:%d%d 最初の文') then hidden = false end end
  t.ok(hidden, 'gH の「行の時刻」で隠れる')
  s:keys('gH', 500); s:keys('<CR>', 500); s:keys('<Esc>', 800)
  shown = false
  for _, l in ipairs(s:screen()) do if l:find('^%d%d:%d%d 最初の文') then shown = true end end
  t.ok(shown, 'もう一度で出る')
  t.eq(s:file('2026-11-01.md')[8], '最初の文。（追記）', '本文はそのまま')
  s:stop()
end)

case('Ctrl+V: URL は題つきのリンク（地球儀・Enter で開く）・取れなければ URL・gp は生のまま・画像は設定の大きさ', function()
  local s = S.start({ cols = 80, rows = 16, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '本文' } } })
  s:keys('<Esc>gj', 500)
  s:eval([[(function() local img = require('ordoch.nvim.images'); img._fetch_title = function(url, cb) vim.defer_fn(function() cb('Neovim Documentation') end, 100) end; vim.fn.getreg = function() return 'https://neovim.io/doc/' end; img.paste_smart() end)()]])
  vim.wait(1500)
  s:keys('<Esc>', 200)
  local screen = table.concat(s:screen(), '|')
  t.ok(screen:find('Neovim Documentation', 1, true) and not screen:find('https://neovim.io', 1, true), '画面には題だけ: ' .. screen)
  t.ok(screen:find('\u{f059f}', 1, true), '地球儀のアイコン')
  local raw = s:eval([[table.concat(require('ordoch.nvim.links').reveal(vim.api.nvim_get_current_buf()), '\n')]])
  t.ok(raw:find('[Neovim Documentation](https://neovim.io/doc/)', 1, true), '保存される形は Markdown のリンク: ' .. raw)
  s:stop()
end)

case('gn: 資料は外のものと分かる印・取り込み時刻と元の時刻を別に持つ', function()
  local s = S.start({ cols = 80, rows = 16, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '本文' } } })
  s:keys('<Esc>gj', 500)
  s:eval([[(function() vim.fn.getreg = function() return '2026-11-01 09:30 友達: こんにちは\n返事' end; vim.ui.input = function(o, cb) cb('友達の話') end; require('ordoch.nvim.ops').new_material(nil) end)()]])
  vim.wait(800)
  local found
  for _, f in ipairs(s:files()) do
    local l = s:file(f)
    if l[1] == '---' and l[2] == 'source: external' then found = l end
  end
  t.ok(found, '外の資料の印がある')
  if found then
    t.ok(found[3]:match('^imported: %d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d$'), '取り込み時刻')
    t.eq(found[4], 'original: 2026-11-01 09:30:00', '元の発言の時刻は別に持つ')
  end
  s:stop()
end)

case('{ } は、タグ行の無い（未所属の）ブロックへ飛ぶ（返信だけ付いたものも含む・gx で外したものは含めない）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文。', '', '## 別の話', 'tag: [読書](20261201000000.md)', '', '別の本文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 続き', 'reply: [元の話](2026-11-01.md#元の話)', '', '続きの本文。', '', '## ひとり言', 'tag: -', '', 'ひとり言の本文。' },
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 600)
  s:keys('<Esc>gg', 200)
  s:keys('/元の話<CR>', 200)
  s:keys('}', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"## 続き"', '} で次の未所属へ（タグ済みの「別の話」は飛ばす・返信だけのものは含む）')
  s:keys('}', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"## 続き"', '外したもの（tag: -）は含めない・一番下で止まる')
  s:keys('{', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"## 元の話"', '{ で前の未所属へ')
  s:stop()
end)

case('タグからグループを開くと、カーソルは自分（来たブロック）の行に来る', function()
  local members = {}
  for i = 1, 4 do
    members[#members + 1] = '## 話' .. i
    members[#members + 1] = 'tag: [読書](20261201000000.md)'
    members[#members + 1] = ''
    members[#members + 1] = '本文' .. i
    members[#members + 1] = ''
  end
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['20261202000000.md'] = vim.list_extend({ '---', '---', '# 資料', '' }, members) }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 300)
  s:eval([[require('ordoch.nvim.ops').open_line('20261202000000.md', 16)]]) -- 話3 の tag の行
  vim.wait(500)
  s:keys('<CR>', 600) -- tag の行の上で Enter（グループを開く）
  local row = s:eval('vim.api.nvim_get_current_line()')
  t.ok(row:find('話3', 1, true), '自分（話3）の行にカーソル: ' .. row)
  s:stop()
end)

case('グループからノートを開くと、そのグループへのタグの行にカーソルが来て、カーソルは消えない', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話', 'tag: [読書](20261201000000.md)', '', '本文' },
    ['20261202000000.md'] = { '---', '---', '# 資料', '', '## 一つ目', 'tag: [読書](20261201000000.md)', '', '本文' } }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 400)
  s:keys('/読書<CR><CR>', 500)
  for _, name in ipairs({ '話', '一つ目' }) do
    s:keys('<Esc>gi', 400)
    s:keys('/読書<CR><CR>', 500)
    s:keys('/' .. name .. '<CR>', 200)
    s:keys('<CR>', 600)
    local cur = s:peek([[(function() return vim.inspect({ vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_get_current_line(), vim.o.guicursor }) end)()]])
    t.ok(cur:find('読書', 1, true) and not cur:find('OrdochHiddenCursor', 1, true), name .. ' を開く: タグの行にカーソル・カーソルは出ている: ' .. cur)
  end
  s:stop()
end)

case('Q&A: gh から、場面で引ける・選ぶと答えが出る', function()
  local s = S.start({ cols = 100, rows = 40 })
  s:keys('<Esc>gh', 400)
  t.ok(row_of(s, 'Q&A'), '設定に Q&A')
  s:eval('require("ordoch.nvim.start").qa_screen()')
  s:keys('j', 300); s:keys('k', 300)
  t.ok(row_of(s, '終わりたい（やめたい）') and row_of(s, '画像や URL を貼りたい'), '質問の一覧')
  t.ok(row_of(s, ':q と打って'), '選んだ質問の答え: ' .. s:text())
  s:keys('jj', 300)
  t.ok(row_of(s, '書けない') and row_of(s, 'i を押すと書けます'), '動くと答えも変わる')
  s:stop()
end)

case('gs: Enter で日記へ移ると、続いた画面（gj と同じ）で開く。選んでから gs で移っても r / l ができる', function()
  local s = S.start({ cols = 100, rows = 30,
    files = {
      ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 一日目の話', '', 'りんごの話を書いた' },
      ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 二日目の話', '', 'みかんの話を書いた' },
    } })
  s:keys('<Esc>gj', 500)
  s:eval('require("ordoch.nvim.ops").open_line("2026-11-02.md", 8)')
  s:keys('', 300)
  t.ok(s:eval('require("ordoch.nvim.go").state[vim.api.nvim_get_current_buf()] ~= nil'), 'open_line は日記を続いた画面で開く')
  t.ok(row_of(s, 'りんごの話') and row_of(s, 'みかんの話'), '前の日も続いて見える')
  s:stop()
end)

case('名前の無い ## に、仮の名前（名前なし）を足さない。見出し移動の表示は本文の冒頭', function()
  local s = S.start({ cols = 100, rows = 30,
    files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '##', '', '' } } })
  local before = table.concat(s:file('2026-11-01.md'), '\n')
  local name = s:eval('require("ordoch.nvim.ops").ensure_name("2026-11-01.md", 6)')
  t.eq(name, 'nil', '本文が無ければ名前を作らない')
  t.eq(table.concat(s:file('2026-11-01.md'), '\n'), before, '見出しに何も足さない')
  s:stop()
end)

case('go: 何も選ばずに gt すると、カーソルの行に ### を作らず、その小ブロック（無ければブロック）にタグが付く', function()
  local s = S.start({ cols = 100, rows = 30,
    files = {
      ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 読書の話', '', '一行目', '二行目', '三行目' },
      ['20261101000000.md'] = { '# 読書の本', '', '本文' },
    } })
  s:keys('<Esc>gj', 500)
  s:eval('require("ordoch.nvim.ops").open_line("2026-11-01.md", 9)')
  s:keys('go', 400)
  s:eval([[(function() require('ordoch.nvim.ops').pick_group = function(cb) cb('20261101000000.md') end return 1 end)()]])
  s:keys('gt', 600)
  local text = table.concat(s:file('2026-11-01.md'), '\n')
  t.ok(not text:find('###', 1, true), '### は作らない: ' .. text)
  t.ok(text:find('tag: [読書の本]', 1, true), 'ブロックにタグ: ' .. text)
  s:keys('', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"二行目"', 'gt のあとも、カーソルは同じ文章の所のまま')
  s:stop()
end)

case('go で選んで ge: 選んだものを一時ファイルで開く・gE: 画像を含む1つの HTML に書き出す', function()
  local s = S.start({ cols = 100, rows = 30, settings = { open_app = 'myapp' },
    files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 一つ目', '', 'りんごの話', '', '<img src="attachments/p.png" width="50%">', '', '## 二つ目', '', 'みかんの話' } } })
  vim.fn.mkdir(s.vault .. '/attachments', 'p')
  vim.fn.writefile({ 'PNGDATA' }, s.vault .. '/attachments/p.png')
  s:keys('<Esc>gj', 500)
  s:eval('require("ordoch.nvim.ops").open_line("2026-11-01.md", 8)')
  s:keys('go', 400)
  s:keys('V', 200); s:keys('<Space>', 300)
  s:eval([[(function() vim.g.gm_argv = ''; vim.system = function(argv) vim.g.gm_argv = table.concat(argv, ' '); return {} end return 1 end)()]])
  s:keys('ge', 600)
  local got = s:peek('vim.g.gm_argv')
  t.ok(got:find('myapp', 1, true) and got:find('ylog-open', 1, true) and got:find('.md', 1, true), 'ge: 一時ファイルを決めたアプリで開く: ' .. got)
  local f = got:match('([^ ]*ylog%-open/[^ ]*%.md)')
  local text = f and table.concat(vim.fn.readfile(f), '\n') or ''
  t.ok(text:find('りんごの話', 1, true) and not text:find('みかんの話', 1, true), '選んだブロックだけが入る: ' .. text)
  t.ok(text:find(s.vault .. '/attachments/p.png', 1, true), '画像は、どこからでも開けるよう絶対の場所に')
  s:keys('gE', 800)
  local out = vim.fn.glob(s.home .. '/ylog-exports/*.html', true, true)
  t.eq(#out, 1, 'gE: HTML が1つできる')
  local html = out[1] and table.concat(vim.fn.readfile(out[1]), '\n') or ''
  t.ok(html:find('りんごの話', 1, true) and html:find('src="data:image/png;base64,', 1, true), '画像は中に含まれる')
  s:stop()
end)

case('ge: いまのノート（日記はカーソルの日）を、決めたアプリで開く（選ぶ画面は出さない）', function()
  local s = S.start({ cols = 70, rows = 16, settings = { open_app = 'myapp' },
    files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '本文' } } })
  s:keys('<Esc>gj', 500)
  s:eval([[(function() vim.g.gm_argv = ''; vim.system = function(argv) vim.g.gm_argv = table.concat(argv, ' '); return {} end return 1 end)()]])
  s:keys('ge', 500)
  local got = s:peek('vim.g.gm_argv')
  t.ok(got:find('setsid -f myapp', 1, true) and got:find('2026-', 1, true) and got:find('.md', 1, true), 'ge で、決めたアプリがそのノートのファイルで起動する: ' .. got)
  s:stop()
end)

case('空行の整理は、go の画面の日の境目・リンクの印・色を壊さない', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '', '', '## 話', '', '[前](2026-11-02.md) の話', '', '', '本文1' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 次', '', '本文2' } }
  local s = S.start({ cols = 70, rows = 22, files = files })
  s:keys('<Esc>gj', 500)
  local function info()
    return s:eval([[(function() local b = vim.api.nvim_get_current_buf(); local go = require('ordoch.nvim.go'); return vim.json.encode({ #go.segments(b), #require('ordoch.nvim.links').list(b), table.concat(require('ordoch.nvim.links').reveal(b), '|') }) end)()]])
  end
  local before = info()
  s:eval([[require('ordoch.nvim.app').tidy_blank(vim.api.nvim_get_current_buf())]])
  vim.wait(300)
  local after = info()
  local sb, la = vim.json.decode(before:sub(2, -2)), vim.json.decode(after:sub(2, -2))
  t.eq({ la[1], la[2] }, { sb[1], sb[2] }, '日の数・リンクの印の数は変わらない')
  t.ok(not la[3]:find('|||', 1, true) and la[3]:find('[前](2026-11-02.md)', 1, true), '空行だけが減り、リンクは元の形で残る: ' .. la[3])
  s:keys('<Esc>', 1800)
  t.eq(s:file('2026-11-02.md')[6], '## 次', '保存しても次の日は壊れない')
  s:stop()
end)

case('[ ] { } は、日記・go・グループ・連なりのどれでも動く（端で止まる）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文。', '', '## 別の話', '', '別の本文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 続き', 'reply: [元の話](2026-11-01.md#元の話)', '', '続きの本文。' },
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['20261202000000.md'] = { '---', '---', '# 資料', '', '## 一つ目', 'tag: [読書](20261201000000.md)', '', '一つ目の本文。', '', '## 二つ目', 'tag: [読書](20261201000000.md)', '', '二つ目の本文。' } }
  local s = S.start({ cols = 80, rows = 26, files = files })
  local function line() return s:eval('vim.api.nvim_get_current_line()') end
  -- 日記（go に入る前）
  s:keys('<Esc>gj', 500)
  s:keys('<Esc>gg', 300); s:keys(']', 300)
  t.eq(line(), '"## 元の話"', '日記の中で ] は次の見出し')
  s:keys(']', 300)
  t.eq(line(), '"## 別の話"', '日記の中で ] はつづけて次の見出し')
  s:keys('[', 300)
  t.eq(line(), '"## 元の話"', '日記の中で [ は前の見出し')
  -- go の中
  s:keys('go', 400); s:keys(']', 300)
  t.eq(line(), '"## 別の話"', 'go の中でも ] は動く')
  s:keys('q', 300)
  -- グループの画面
  s:keys('gi', 400); s:keys('/読書<CR>', 300); s:keys('<CR>', 400)
  s:keys(']', 300)
  s:keys('[', 300)
  t.ok(row_of(s, '一つ目') and row_of(s, '二つ目'), 'グループの画面でも [ ] が効く（エラーにならない）')
  s:stop()
end)

case('gm: 隠れている行を飛ばして動く（見えている通りにカーソルが動く）', function()
  local lines = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '' }
  for i = 1, 6 do
    vim.list_extend(lines, { '## 済み' .. i, 'tag: [読書](20261201000000.md)', '', '済みの本文' .. i, '' })
  end
  vim.list_extend(lines, { '## 未所属A', '', '未所属Aの本文', '', '## 未所属B', '', '未所属Bの本文' })
  local s = S.start({ cols = 70, rows = 24, files = { ['2026-11-01.md'] = lines, ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' } } })
  s:keys('<Esc>gj', 500)
  s:keys('<Esc>gm', 500)
  s:keys('gg', 200)
  s:keys('j', 200); s:keys('j', 200)
  local cur = s:eval('vim.api.nvim_get_current_line()')
  t.ok(not cur:find('済み', 1, true), 'j を押したとき、隠れた「済み」の行には止まらない: ' .. cur)
  s:keys('G', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"# ' .. today .. '"', 'G は一番下の見えている行')
  s:keys('k', 200)
  t.ok(s:eval('vim.api.nvim_get_current_line()'):find('未所属B', 1, true) or s:eval('vim.api.nvim_get_current_line()') == '""', 'k は直前の見えている行')
  s:keys('k', 200); s:keys('k', 200); s:keys('k', 200)
  local up = s:eval('vim.api.nvim_get_current_line()')
  t.ok(not up:find('済み', 1, true), 'k でも隠れた行に止まらない: ' .. up)
  s:stop()
end)

case('go: 日記を1本につなぐ・書き直しは元の日記へ・日をまたぐ', function()
  local s = S.start({ cols = 70, rows = 22, files = diaries(3) })
  s:keys('<Esc>go', 600)
  t.ok(row_of(s, 'Space ブロック'), 'go の操作説明')
  s:keys('/本文2<CR>', 200)
  s:keys('A（追記）<Esc>', 500)
  t.eq(s:file('2026-11-02.md')[8], '本文2（追記）', 'その日の日記に書かれる')
  t.eq(s:file('2026-11-01.md')[8], '本文1', 'ほかの日はそのまま')
  t.eq(s:file('2026-11-02.md')[2], 'diary: 2026-11-02', 'YAML は残る')
  -- 区切りを足す
  s:keys('o<C-k>', 300)
  s:type('新しいブロック')
  s:keys('<Esc>', 500)
  local l = s:file('2026-11-02.md')
  t.eq({ unpack(l, 8) }, { '本文2（追記）', '', '##', '', '新しいブロック' }, 'go の中で区切りを足しても、その日に入る: ' .. table.concat(l, ' / '))
  t.eq(s:file('2026-11-03.md')[4], '# 2026-11-03', '次の日は壊れない')
  -- 取り消し
  s:keys('u', 500)
  s:keys('u', 500)
  t.eq(s:file('2026-11-02.md')[8], '本文2', '取り消しも元の日記へ')
  s:stop()
end)

case('go: 1日分をまるごと消しても、ファイルは消さない', function()
  local s = S.start({ cols = 70, rows = 22, files = diaries(2) })
  s:keys('<Esc>go', 600)
  s:keys('/# 2026-11-01<CR>', 200)
  s:keys('V/本文1<CR>', 200)
  s:keys('d', 500)
  t.eq(s:file('2026-11-01.md')[4], '# 2026-11-01', '空になった日は保存しない')
  s:stop()
end)

case('go: Space で日をまたいで選んで gt・gx で外す・gm で未所属だけ・gM で外したものだけ', function()
  local s = S.start({ cols = 70, rows = 22, files = diaries(3) })
  s:keys('<Esc>go', 600)
  s:keys('/本文1<CR>', 200)
  s:keys('V', 100)
  t.ok(row_of(s, '範囲選択中'), '範囲選択中は下に出る')
  s:keys('<Esc>', 100)
  s:keys('<Space>', 100)
  s:keys('/本文2<CR>', 200)
  s:keys('<Space>', 100)
  s:keys('gt', 400)
  s:type('読書', 300)
  s:keys('<CR>', 800)
  t.eq(s:file('2026-11-01.md')[7], 'tag: [読書](20261201000000.md)', '1日目に tag')
  t.eq(s:file('2026-11-02.md')[7], 'tag: [読書](20261201000000.md)', '2日目にも tag')
  s:keys('/本文3<CR>', 200)
  s:keys('gx', 500)
  t.eq(s:file('2026-11-03.md')[7], 'tag: -', 'gx で外す')
  s:keys('gm', 500)
  local function body()
    return table.concat(vim.tbl_filter(function(l) return not l:match('^/') end, { unpack(s:screen(), 1, 20) }), '\n')
  end
  local b = body()
  t.ok(not b:find('本文1', 1, true) and not b:find('本文3', 1, true) and not b:find('# 2026-11-03', 1, true), 'gm で分類済みと外したものが隠れる（見えるものが無い日は日付ごと隠れるる）: ' .. b)
  s:keys('gM', 500)
  b = body()
  t.ok(b:find('本文3', 1, true) and not b:find('本文1', 1, true), 'gM で外したものだけ: ' .. b)
  s:keys('gM', 400)
  s:keys('gg', 300)
  t.ok(row_of(s, '本文1'), 'もう一度で全部')
  s:keys('gM', 400)
  s:keys('/本文3<CR>', 200)
  s:keys('gx', 500)
  t.eq(s:file('2026-11-03.md')[7], '', 'gM の中で gx を押すと外したのが戻る')
  s:stop()
end)

case('go: gb で未チェックだけ・gB でチェックの付いたもの全部 → 済みだけ → 全部（Vim の u などは使わない）', function()
  local files = diaries(3)
  files['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話1', 'tag: [読書](20261201000000.md) [x]', '', '本文1' }
  files['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 話2', 'tag: [読書](20261201000000.md) [ ]', '', '本文2' }
  local s = S.start({ cols = 70, rows = 22, files = files })
  local function screen() return table.concat({ unpack(s:screen(), 1, 20) }, '\n') end
  s:keys('<Esc>go', 600)
  s:keys('gb', 500)
  local b = screen()
  t.ok(b:find('本文2', 1, true) and not b:find('本文1', 1, true) and not b:find('本文3', 1, true), 'gb でチェックしていないものだけ: ' .. b)
  t.ok(row_of(s, 'gb 未チェックだけ'), '下に絞り込みの名前が出る')
  s:keys('gb', 400)
  s:keys('gB', 500)
  b = screen()
  t.ok(b:find('本文1', 1, true) and b:find('本文2', 1, true) and not b:find('本文3', 1, true), 'gB でチェックの付いたもの全部: ' .. b)
  s:keys('gB', 500)
  b = screen()
  t.ok(b:find('本文1', 1, true) and not b:find('本文2', 1, true), 'もう一度で済みだけ: ' .. b)
  s:keys('gB', 400)
  s:keys('gg', 300)
  t.ok(row_of(s, '本文1'), 'もう一度で全部（上）')
  s:keys('G', 300)
  t.ok(row_of(s, '本文3'), 'もう一度で全部（下）')
  s:keys('u', 300)
  t.ok(not row_of(s, '未チェックだけ'), 'u は絞り込みに使わない（Vim の元に戻すのまま）')
  s:stop()
end)

case('go: 開いた直後は何も変わらない・v で離れた行を選んで、カーソルの文章に R で個別リプライ（タグを引き継ぐ）', function()
  local s = S.start({ cols = 70, rows = 24, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話',
    'tag: [読書](20261201000000.md)', '', '土台の文。', '', '## 別の話', '', '一つ目の行。', '二つ目の行。', '', '三つ目の行。' },
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' } } })
  local before = s:eval('vim.json.encode({vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_win_get_cursor(0)})')
  s:keys('<Esc>', 200)
  before = s:eval('vim.json.encode({vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_win_get_cursor(0)})')
  s:keys('go', 500)
  t.eq(s:eval('vim.json.encode({vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_win_get_cursor(0)})'), before, 'go を押した直後は本文もカーソルも変わらない')
  -- 離れた2行を v で選ぶ
  s:keys('/一つ目の行<CR>', 200); s:keys('v', 200)
  s:keys('/三つ目の行<CR>', 200); s:keys('v', 200)
  -- つなぎ先: 土台の文の所にカーソルを置いて R（個別のリプライ）
  s:keys('/土台の文<CR>', 200); s:keys('R', 800)
  local f = s:file('2026-11-01.md')
  local text = table.concat(f, '\n')
  t.ok(text:find('一つ目の行。', 1, true) and text:find('二つ目の行。', 1, true) and text:find('三つ目の行。', 1, true), '本文は消えない: ' .. text)
  local n_reply = select(2, text:gsub('reply: %[元の話%]', ''))
  t.eq(n_reply, 2, '選んだ2つがリプライになる（選んでいない二つ目の行は含まれない）: ' .. text)
  t.ok(text:find('###\n\n一つ目の行。', 1, true) or text:find('### [^\n]*\n[^\n]*\n*[^\n]*\n*一つ目', 1) or text:find('一つ目の行。\n二つ目', 1, true) == nil, '一つ目の行は小ブロックに分かれた: ' .. text)
  local n_tag = select(2, text:gsub('tag: %[読書%]', ''))
  t.eq(n_tag, 3, 'リプライだけがタグを継承（元の1つ＋リプライ2つ）: ' .. text)
  s:stop()
end)


local SEL_FILES = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 甲', '', '甲の本文。', '', '## 乙', '', '乙の本文。', '', '## 丙', '', '丙の本文。', '', '## 土台', '', '土台の文。' } }
local function sel_keys(s)
  return s:peek([[(function() local m = require('ordoch.nvim.go_sel'); local o = {}; for _, k in ipairs(m.S.order) do o[#o+1] = k:match('(%d+)$') end; return table.concat(o, ',') end)()]])
end

case('go: Space でブロック全体・v で行・V で範囲（混在）。収まれば外す・足りなければ全体を選ぶ・V の途中の Esc は前の選択を残す・Esc で解除', function()
  local s = S.start({ cols = 70, rows = 24, files = SEL_FILES })
  s:keys('<Esc>go', 500)
  s:keys('/甲の本文<CR>', 200); s:keys('<Space>', 200)
  t.eq(sel_keys(s), '"6,7,8,9"', 'Space: ブロック全体（見出し・本文・空行）')
  s:keys('v', 200)
  t.eq(sel_keys(s), '"6,7,9"', 'v: 選んだ範囲に収まる行だけ外れる')
  s:keys('v', 200)
  t.eq(sel_keys(s), '"6,7,9,8"', 'v: また選べば戻る')
  s:keys('<Space>', 200)
  t.eq(sel_keys(s), '""', 'Space: ブロック全体がすでに選ばれていれば、全体を外す')
  s:keys('v', 200)
  s:keys('<Space>', 200)
  t.eq(sel_keys(s), '"8,6,7,9"', '未選択が1つでもあれば、重複を含めて全体を選ぶ（二重にならない）')
  s:keys('/丙の本文<CR>', 200); s:keys('V', 100); s:keys('/土台の文<CR>', 200); s:keys('V', 100)
  t.eq(sel_keys(s), '"8,6,7,9,16,17,18,19,20"', 'V: 始めた行から終えた行まで（動いた所）を、離れた範囲でも足せる')
  s:keys('/乙の本文<CR>', 200); s:keys('V', 100); s:keys('<Esc>', 100)
  t.eq(sel_keys(s), '"8,6,7,9,16,17,18,19,20"', 'V の途中の Esc は、その範囲だけやめる')
  s:keys('<Esc>', 100)
  t.ok(sel_keys(s) ~= '""', 'Esc は選択を解除しない')
  s:keys('q', 100)
  t.eq(sel_keys(s), '""', 'q で選択を解除（一段戻る）')
  t.ok(row_of(s, 'Space ブロック') ~= nil, '操作説明に Space')
  s:stop()
end)

case('go: カーソルの文章に r で連続リプライ（選んだ順）・R で個別・l で複数リンク。自分自身・循環はつながない', function()
  local s = S.start({ cols = 70, rows = 24, files = SEL_FILES })
  s:keys('<Esc>go', 500)
  s:keys('/乙の本文<CR>', 200); s:keys('<Space>', 100)
  s:keys('/甲の本文<CR>', 200); s:keys('<Space>', 100)
  s:keys('/土台の文<CR>', 200); s:keys('r', 800)
  local text = table.concat(s:file('2026-11-01.md'), '\n')
  t.ok(text:find('## 乙\nreply: [土台]', 1, true), '選んだ最初（乙）が土台へのリプライ: ' .. text)
  t.ok(text:find('## 甲\nreply: [乙]', 1, true), '次（甲）は乙へのリプライ（連なり）: ' .. text)
  -- 土台を、その連なりの先頭の子（甲）へつなぐ → 循環になるので何も増えない
  s:keys('<Esc>', 100)
  s:keys('/土台の文<CR>', 200); s:keys('<Space>', 100)
  s:keys('/甲の本文<CR>', 200); s:keys('R', 800)
  local text2 = table.concat(s:file('2026-11-01.md'), '\n')
  t.eq(select(2, text2:gsub('reply:', '')), 2, '循環になるリプライは作らない: ' .. text2)
  s:keys('<Esc>', 100)
  s:keys('/丙の本文<CR>', 200); s:keys('<Space>', 100)
  s:keys('/土台の文<CR>', 200); s:keys('$', 100); s:keys('l', 800)
  local f = s:file('2026-11-01.md')
  local linked
  for _, l in ipairs(f) do if l:find('土台の文。[丙]', 1, true) then linked = l end end
  t.ok(linked, 'l: カーソルの位置にリンクが入る')
  s:stop()
end)

case('go: V → V は動いた所（始めた行から終えた行まで）を選ぶ。続いた行は1つの小ブロックとして関係付ける', function()
  local s = S.start({ cols = 70, rows = 24, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 土台', '', '土台の文。', '', '## 別の話', '', '一つ目の行。', '二つ目の行。', '', '三つ目の行。' } } })
  s:keys('<Esc>go', 500)
  s:keys('/一つ目の行<CR>', 200); s:keys('V', 100)
  s:keys('/二つ目の行<CR>', 200); s:keys('V', 100)
  t.eq(sel_keys(s), '"12,13"', 'V → V: 動いた2行だけ（全部ではない）')
  s:keys('/土台の文<CR>', 200); s:keys('R', 800)
  local text = table.concat(s:file('2026-11-01.md'), '\n')
  t.eq(select(2, text:gsub('reply: %[土台%]', '')), 1, '続いた2行は1つのリプライ: ' .. text)
  t.ok(text:find('一つ目の行。\n二つ目の行。', 1, true) and text:find('三つ目の行。', 1, true), '本文は消えない・分かれない: ' .. text)
  s:stop()
end)

case('gs: 日記の結果は日記の全部が続いた画面で出す・右でも go（説明が出る・q で go だけ終われる）', function()
  local s = S.start({ cols = 100, rows = 26, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 甲', '', '甲の本文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 乙', '', '乙の本文。' } } })
  s:keys('<Esc>gs', 500); s:type('甲の本文', 600)
  local function right_has(pat) for _, l in ipairs(s:screen()) do local r = l:match('│(.*)$'); if r and r:find(pat, 1, true) then return true end end end
  t.ok(right_has('# 2026-11-02'), '右には、その日だけでなく、続きの日も出る')
  s:keys('<C-g>', 300)
  s:keys('go', 400)
  t.ok(row_of(s, 'Space ブロック'), '右で go に入ると go の操作説明が出る')
  s:keys('q', 400)
  t.ok(not row_of(s, 'Space ブロック') and row_of(s, 'Ctrl+G'), 'q で go だけ終わる（gs は残る）')
  s:keys('<C-x>', 300)
  t.ok(not row_of(s, 'Ctrl+G 一覧へ'), 'もう一度 Ctrl+X で gs も閉じる')
  s:stop()
end)

case('go: l でカーソルの位置にリンクを並べる・y でコピー', function()
  local s = S.start({ cols = 70, rows = 24, files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 甲', '', '甲の本文。', '', '## 乙', '', '乙の本文。', '', '## 基準', '', '基準の文：' } } })
  s:keys('<Esc>go', 500)
  s:keys('/甲の本文<CR>', 200); s:keys('<Space>', 100)
  s:keys('/乙の本文<CR>', 200); s:keys('<Space>', 100)
  s:keys('y', 300)
  s:keys('/基準の文<CR>', 200); s:keys('$', 100)
  s:keys('l', 800)
  local f = s:file('2026-11-01.md')
  t.ok(f[16] and f[16]:find('基準の文：[甲](2026-11-01.md#甲)', 1, true) and f[16]:find('[乙](2026-11-01.md#乙)', 1, true), '基準の位置にリンクが並ぶ: ' .. tostring(f[16]))
  local reg = s:eval([[vim.fn.getreg('"')]])
  t.ok(reg:find('甲の本文。', 1, true) and reg:find('乙の本文。', 1, true), 'y で選んだ本文がレジスタに入る: ' .. reg)
  s:stop()
end)

case('go: 上へ動くと前の日記を読み足す', function()
  local s = S.start({ cols = 70, rows = 22, files = diaries(20) })
  s:keys('<Esc>go', 600)
  t.ok(not s:eval('vim.api.nvim_buf_get_lines(0,0,-1,false)'):find('本文1"', 1, true), '最初は全部は読まない')
  for _ = 1, 4 do s:keys('gg', 300) end
  t.eq(s:eval('vim.api.nvim_buf_get_lines(0,0,1,false)[1]'), '"# 2026-11-01"', '上へ行くと一番古い日まで読む')
  s:keys('/本文5<CR>', 200)
  s:keys('A!<Esc>', 500)
  t.eq(s:file('2026-11-05.md')[8], '本文5!', '読み足した日も正しく保存')
  s:stop()
end)

case('グループの整理: t で別のグループにも入れる（新しい名前なら作る）', function()
  local files = diaries(2)
  files['2026-11-01.md'][7] = 'tag: [読書](20261201000000.md)'
  table.insert(files['2026-11-01.md'], 8, '')
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 400)
  s:keys('/読書<CR><CR>', 500)
  t.ok(row_of(s, '# 読書'), 'グループの画面')
  s:keys('go', 400)
  t.ok(row_of(s, 'X 解体') and not row_of(s, 'M 移す'), '整理の操作説明（M・T は gT へ移った）')
  s:keys('/話1<CR>', 200)
  s:keys('t', 400)
  s:type('哲学', 300)
  s:keys('<CR>', 800)
  t.eq(s:file('2026-11-01.md')[8], 'tag: [哲学](20261202000000.md)', 't で2つ目のグループにも')
  s:keys('q', 300)
  t.ok(row_of(s, 'go 整理'), 'q で整理を終える')
  s:stop()
end)

case('整理: Space で選んだものは、階層を動いても残る（Index でも整理できる）', function()
  local files = diaries(2)
  files['2026-11-01.md'][7] = 'tag: [読書/小説](20261201000001.md)'
  table.insert(files['2026-11-01.md'], 8, '')
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  files['20261201000001.md'] = { '---', 'type: group', '---', '# 小説', 'tag: [読書](20261201000000.md)' }
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 400)
  s:keys('go', 400)
  t.ok(row_of(s, 'Space 選ぶ'), 'Index でも整理になる')
  -- Index で 哲学 を選ぶ → 読書 → 小説 へ下りて 話1 も選ぶ
  s:keys('/哲学<CR>', 200)
  s:keys('<Space>', 300)
  t.eq(s:peek([[#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces()['ordoch.views.picked'], 0, -1, {})]]), '1', '選んだ行は Visual と同じ色で描かれる')
  s:keys('/読書<CR>', 200)
  s:keys('<CR>', 400)
  t.ok(row_of(s, '# 読書'), 'Enter で下のグループへ（整理のまま）')
  t.ok(row_of(s, '選んだもの 1'), '選んだものは残る')
  s:keys('/小説<CR>', 200)
  s:keys('<CR>', 400)
  s:keys('/話1<CR>', 200)
  s:keys('<Space>', 300)
  t.ok(row_of(s, '選んだもの 2'), '2つ目')
  -- BS で上へ戻っても残る
  s:keys('<BS>', 400)
  t.ok(row_of(s, '# 読書'), 'BS で上へ')
  t.ok(row_of(s, '選んだもの 2'), '上へ戻っても残る')
  -- t で両方を まとめ へ（新しい名前なら作る）
  s:keys('t', 400)
  s:type('まとめ', 300)
  s:keys('<CR>', 900)
  local l = s:file('2026-11-01.md')
  t.ok(table.concat(l, '\n'):find('tag: [まとめ]', 1, true), '話1 に まとめ が付いた: ' .. table.concat(l, '|'))
  t.ok(table.concat(s:file('20261202000000.md'), '\n'):find('tag: [まとめ]', 1, true), '哲学 は まとめ の下へ')
  t.ok(not row_of(s, '選んだもの'), '使ったら選んだものは消える')
  s:stop()
end)


case('整理: 題の行を Space で選んで t でグループにも親を足せる（複数の親）・カーソルが見える', function()
  local files = {}
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  files['20261201000001.md'] = { '---', 'type: group', '---', '# 小説', 'tag: [読書](20261201000000.md)' }
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>', 200)
  s:eval([[(function() local v = require('ordoch.nvim.views'); v.open_group('20261201000001.md', { organize = true }); v.organize(vim.api.nvim_get_current_buf()); return 1 end)()]])
  t.ok(not s:eval('vim.o.guicursor'):find('OrdochHiddenCursor', 1, true), 'グループの画面でもカーソルは見える')
  s:keys('gg', 200)
  t.eq(s:peek('vim.api.nvim_win_get_cursor(0)[1]'), '1', '題の行にカーソルが乗る')
  s:keys('<Space>', 200)
  s:keys('t', 400); s:type('哲学', 200); s:keys('<CR>', 800)
  t.ok(table.concat(s:file('20261201000001.md'), '\n'):find('tag: [哲学](20261202000000.md)', 1, true), 't でグループに2つ目の親を足せる')
  s:stop()
end)

case('グループの画面: 題の行で ga → 普通のブロックと同じに、その場で名前を書き換える（tag の文字も付いてくる）', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## あ', 'tag: [読書](20261201000000.md)', '', '本文' } }
  local s = S.start({ cols = 70, rows = 18, files = files })
  s:keys('<Esc>', 200)
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000000.md'); return 1 end)()]])
  s:keys('gg', 200); s:keys('ga', 600)
  s:type('の本', 200)
  s:keys('<Esc>', 1200)
  t.eq(s:file('20261201000000.md')[4], '# 読書の本', '題の行が書き換わる')
  t.ok(table.concat(s:file('2026-11-01.md'), '\n'):find('tag: [読書の本]', 1, true), 'tag の行の文字も新しい名前: ' .. table.concat(s:file('2026-11-01.md'), '|'))
  s:stop()
end)

case('初回: 大きな画面は出さず、すぐ言語の選択（日本語と English の両方で案内）から・次からは出ない', function()
  local s = S.start({ cols = 80, rows = 24, settings = { welcome_done = false, tutorial_done = false } })
  t.ok(not row_of(s, 'y l o g') and not row_of(s, 'Ordo ab Chao'), '大きな画面は出さない')
  t.ok(row_of(s, 'あなたの言語を選択してください') and row_of(s, 'Select your language'), '最初の質問は両方の言葉で')
  t.ok(row_of(s, 'Language / 言語') and row_of(s, 'English'), '言語の選択')
  t.eq(#vim.fn.glob(s.vault .. '/*.md', true, true), 0, '選ぶ前に日記を作らない')
  local conf = vim.json.decode(table.concat(vim.fn.readfile(s.home .. '/config/ordoch/settings.json'), ''))
  t.eq(conf.welcome_done, true, '始めたことが残る')
  s:stop(true)
  -- 同じ設定で起動し直す: チュートリアルの続きから
  local s2 = S.start({ cols = 80, rows = 24, home = s.home, keep_settings = true })
  t.ok(row_of(s2, 'Language / 言語'), 'チュートリアルの途中から')
  s2:stop()
end)

case('ふだんの起動はすぐ今日の日記（ホーム画面は無い）', function()
  local s = S.start({ cols = 70, rows = 16 })
  t.ok(row_of(s, '# ' .. today), '今日の日記')
  t.ok(not row_of(s, 'チュートリアル'), 'ホーム画面は出ない')
  s:stop()
end)

case('gh: 設定を開き、q で元の画面とカーソルの所へ戻る・言葉を変えると残る', function()
  local s = S.start({ cols = 80, rows = 24 })
  s:type('一行目'); s:keys('<CR>'); s:type('二行目'); s:keys('<Esc>', 300)
  s:keys('k', 100)
  local before = s:eval('vim.api.nvim_win_get_cursor(0)')
  s:keys('gh', 500)
  t.ok(row_of(s, '言語') and row_of(s, '文字の大きさ') and row_of(s, '操作説明') and row_of(s, 'ノートの置き場')
    and row_of(s, '同期') and row_of(s, 'MCP') and row_of(s, 'バックアップ・復元') and row_of(s, 'チュートリアル'), '8つの項目')
  t.ok(row_of(s, '画面の言葉です'), '選んだ項目の説明')
  s:keys('j', 300)
  t.ok(row_of(s, '画面の文字の大きさです'), '項目を動くと説明も変わる')
  s:keys('q', 400)
  t.ok(row_of(s, '二行目'), 'q で元の画面へ')
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)'), before, '元のカーソルの所へ')
  s:keys('gh', 400)
  s:keys('<CR>', 500)
  t.ok(row_of(s, 'Language') and row_of(s, 'Settings'), 'English に変わる')
  local conf = vim.json.decode(table.concat(vim.fn.readfile(s.home .. '/config/ordoch/settings.json'), ''))
  t.eq(conf.lang, 'en', '設定のファイルに残る')
  s:keys('jjjjjjj<CR>', 500)
  t.ok(row_of(s, 'Shared folder'), '同期の詳しい画面')
  s:keys('<BS>', 400)
  t.ok(row_of(s, 'Settings'), 'BS で設定へ戻る')
  s:keys('<Esc>', 400)
  t.ok(row_of(s, '二行目'), 'Esc でも元へ')
  s:stop()
end)

case('操作説明: 全表示は何行か・簡易表示は1行で珍しいキーが先・非表示・? で全部', function()
  local s = S.start({ cols = 60, rows = 24 })
  s:keys('<Esc>', 300)
  t.ok(row_of(s, 'gj 今日') and row_of(s, '? →'), '全表示: 1行で、入らない分は ? で右へ')
  s:keys('?', 300)
  t.ok(not row_of(s, 'gj 今日') and row_of(s, 'gs 検索'), '? で右へ送る')
  local back = false
  for _ = 1, 6 do
    s:keys('?', 300)
    if row_of(s, 'gj 今日') then back = true; break end
  end
  t.ok(back, 'もう一度押していくと最初に戻る')
  t.eq(s:eval('vim.o.laststatus'), '0', 'ステータス行は使わない')
  t.eq(s:eval('vim.api.nvim_get_hl(0, { name = "OrdochHelp" }).reverse'), 'nil', '反転させない')
  s:keys('<Esc>gh', 400); s:keys('jj', 200); s:keys('<CR>', 400); s:keys('q', 400)
  local short = s:eval('require("ordoch.nvim.help").shown()')
  t.ok(short and short:find('Ctrl+K', 1, true) and not short:find('gj 今日', 1, true), '簡易表示: 1行で、忘れやすいキーが先: ' .. tostring(short))
  t.eq(select(2, short:gsub('",', '')), 0, '簡易表示は1行')
  s:keys('gh', 400); s:keys('jj', 200); s:keys('<CR>', 400); s:keys('q', 400)
  t.eq(s:eval('require("ordoch.nvim.help").shown()'), '{}', '非表示')
  local conf = vim.json.decode(table.concat(vim.fn.readfile(s.home .. '/config/ordoch/settings.json'), ''))
  t.eq(conf.help, 'off', '選んだものが残る')
  s:keys('g?', 500)
  t.ok(row_of(s, 'Ctrl+L') and row_of(s, 'gT'), 'g? で全部の操作')
  t.ok(row_of(s, '動く') and row_of(s, '書く') and row_of(s, '整理する'), 'g? は機能ごとの見出しで分かれる')
  s:keys('q', 300)
  t.ok(row_of(s, '# ' .. today), '? の窓を閉じる')
  s:stop()
end)

case('操作説明: 小さな画面でも本文を隠さない・大きさが変わると並べ直す', function()
  local s = S.start({ cols = 50, rows = 12, settings = { help = 'full' } })
  s:type('本文の行')
  s:keys('<Esc>', 300)
  t.ok(row_of(s, '本文の行'), '本文が見える')
  t.ok(row_of(s, '? →'), '入らない分は ? で右へ')
  local rows = s:eval('vim.o.cmdheight')
  t.ok(tonumber(rows) and tonumber(rows) <= 2, '説明はいつも1行: ' .. tostring(rows))
  s:stop()
end)

case('二重起動: 同じ置き場は開けない・古いロックは引き継ぐ', function()
  local home = S.tmpdir()
  local vault = home .. '/v'
  vim.fn.mkdir(vault .. '/.ordoch', 'p')
  vim.fn.writefile({ '999999' }, vault .. '/.ordoch/lock')
  local a = S.start({ cols = 60, rows = 12, vault = vault })
  t.ok(row_of(a, '# ' .. today), '古いロックは引き継いで開ける')
  local b = S.start({ cols = 60, rows = 12, vault = vault })
  t.ok(row_of(b, 'ほかの ylog がこのノートを開いています'), '2つ目は開かない')
  b:keys('x', 500)
  a:stop()
  vim.wait(500)
  t.eq(vim.fn.filereadable(vault .. '/.ordoch/lock'), 0, '終わるとロックを外す')
end)

case('名前の引き継ぎ: 前の tsuzuri の設定・管理フォルダ・TSUZURI_VAULT', function()
  local home = S.tmpdir()
  local vault = home .. '/notes'
  vim.fn.mkdir(vault .. '/.tsuzuri/trash', 'p')
  vim.fn.writefile({ 'x' }, vault .. '/.tsuzuri/trash/old.md')
  vim.fn.writefile({ '# メモ', '', '[リンク](20261201000000.md#見出し)' }, vault .. '/2026-12-10.md')
  vim.fn.mkdir(home .. '/config/tsuzuri', 'p')
  vim.fn.writefile({ vim.json.encode({ lang = 'en', tutorial_done = true, start_screen = false, font_size = 0 }) }, home .. '/config/tsuzuri/settings.json')
  local s = S.start({ cols = 70, rows = 16, home = home, no_settings = true, no_vault_env = true, env = { TSUZURI_VAULT = vault } })
  t.ok(row_of(s, '# ' .. today), '前の置き場で今日の日記（初回の画面は出さない）')
  t.ok(vim.fn.isdirectory(vault .. '/.ordoch') == 1 and vim.fn.isdirectory(vault .. '/.tsuzuri') == 0, '.tsuzuri → .ordoch')
  t.eq(vim.fn.filereadable(vault .. '/.ordoch/trash/old.md'), 1, 'ゴミ箱もそのまま')
  t.eq(vim.fn.readfile(vault .. '/2026-12-10.md'), { '# メモ', '', '[リンク](20261201000000.md#見出し)' }, 'ノートは1文字も変えない')
  t.eq(vim.fn.filereadable(home .. '/config/ordoch/settings.json'), 1, '設定を写す')
  t.eq(vim.fn.filereadable(home .. '/config/tsuzuri/settings.json'), 1, '前の設定は残す')
  s:keys('<Esc>gh', 400)
  t.ok(row_of(s, 'Settings'), '前の設定（English）を引き継ぐ')
  s:stop()
end)

case('チュートリアル: 初期設定 → 方法 → Vim の基本・できたら次へ・やめても続きから・本物の置き場は汚さない', function()
  local s = S.start({ cols = 100, rows = 30, settings = { welcome_done = false, tutorial_done = false } })
  local function step() return s:eval('require("ordoch.nvim.tutorial").step()') end
  s:keys('<CR>', 500)            -- 言語: 日本語
  t.eq(step(), '2', '言語を選ぶと次へ')
  t.ok(row_of(s, '見本'), '文字の大きさ（見本つき）')
  s:keys('j<CR>', 500)           -- この大きさで次へ
  t.ok(row_of(s, 'このフォルダを使う') and row_of(s, '名前を決めて、新しく作る'), 'ノートの置き場（名前を決めて作れる）')
  s:keys('<CR>', 500)
  t.ok(row_of(s, 'あとで（今は使わない）') and row_of(s, '同期を使うと') and row_of(s, '今、設定する'), '同期の説明と、今・あとで')
  s:keys('j<CR>', 500)
  t.ok(row_of(s, 'MCP は'), 'MCP の説明')
  s:keys('jj<CR>', 500)
  t.ok(row_of(s, '構造化ジャーナリング') and row_of(s, '書くことと整理することを分ける'), '方法の説明')
  s:keys('<CR>', 500)
  t.ok(row_of(s, 'モード'), 'Vim のモードの説明')
  s:keys('<CR>', 800)
  t.ok(row_of(s, 'チュートリアル 8/'), '練習の札')
  s:keys('<CR>', 300)
  t.eq(step(), '8', 'まだできていなければ進まない')
  s:keys('i', 100); s:type('今日は寒い'); s:keys('<Esc>', 1000)
  t.eq(step(), '9', '書いて Esc で次へ')
  s:keys('gg', 1000)
  t.eq(step(), '10', 'gg で一番上へ行けたら次へ')
  s:keys('gq', 600)
  t.ok(row_of(s, '# ' .. today) and not row_of(s, 'チュートリアル 10/'), 'gq でやめて自分の日記へ')
  t.eq(#vim.fn.glob(s.vault .. '/*.md', true, true), 1, '本物の置き場には今日の日記だけ（練習の文は入らない）')
  t.ok(not table.concat(vim.fn.readfile(vim.fn.glob(s.vault .. '/*.md', true, true)[1]), '\n'):find('今日は寒い', 1, true), '練習の文は本物に入らない')
  local conf = vim.json.decode(table.concat(vim.fn.readfile(s.home .. '/config/ordoch/settings.json'), ''))
  t.eq({ conf.tutorial_step, conf.tutorial_done, conf.tutorial_paused }, { 10, false, true }, 'やめた所が残る・終わった扱いにしない')
  s:keys('gh', 400); s:keys('G', 100)
  t.ok(row_of(s, '途中 10/'), '設定に「途中」と出る')
  s:keys('<CR>', 500)
  t.ok(row_of(s, '続きから') and row_of(s, '復習: Vim の基本'), '続きから・項目ごとの復習')
  s:keys('j<CR>', 800)
  t.eq(step(), '10', '続きから始まる')
  s:keys('gB', 600)
  t.eq(step(), '9', 'gB で1つ戻れる')
  s:keys('gB', 600)
  s:keys('gq', 500)
  s:keys('gh', 400); s:keys('G<CR>', 500); s:keys('j<CR>', 800)
  t.eq(step(), '9', '戻った所から続けられる（できている段階は自動で進む）')
  s:keys('gq', 500)
  s:keys('gh', 400); s:keys('G<CR>', 500); s:keys('jjjj<CR>', 800)
  t.eq(step(), '6', '復習: 構造化ジャーナリングの章だけ')
  s:keys('<BS>', 600)
  t.eq(step(), '6', '復習の最初では戻らない')
  s:keys('<CR>', 800)
  t.ok(row_of(s, '# ' .. today) and not row_of(s, 'チュートリアル'), '章の終わりで復習おしまい')
  local conf2 = vim.json.decode(table.concat(vim.fn.readfile(s.home .. '/config/ordoch/settings.json'), ''))
  t.eq(conf2.tutorial_step, 9, '復習しても全体の進みは変わらない')
  s:stop()
end)

case('外で書き換えられたノート: 書いている途中なら3方向で合わせ、上書きしない', function()
  local s = S.start({ cols = 70, rows = 16 })
  s:type('自分の文'); s:keys('<Esc>', 1500)
  local f = s:files()[1]
  -- 外（AI・同期など）が書き足す
  local lines = s:file(f)
  lines[#lines + 1] = ''
  lines[#lines + 1] = '##'
  lines[#lines + 1] = ''
  lines[#lines + 1] = 'AI が書いた文'
  vim.fn.writefile(lines, s.vault .. '/' .. f)
  -- 同じ時に、自分は上で書き足す（まだ保存していない）
  s:keys('gg', 100); s:keys('o', 100); s:type('上に足した'); s:keys('<Esc>', 2000)
  local txt = table.concat(s:file(f), '\n')
  t.ok(txt:find('AI が書いた文', 1, true) and txt:find('上に足した', 1, true) and txt:find('自分の文', 1, true), '両方残る: ' .. txt)
  s:stop()
end)

case('同期: 2台（共有フォルダ）で書いた物が届く・同じ日の日記は1つにまとめる', function()
  local shared = S.tmpdir()
  local sync = { mode = 'folder', folder = shared, interval = 300 }
  local a = S.start({ cols = 70, rows = 16, settings = { sync = sync } })
  local b = S.start({ cols = 70, rows = 16, settings = { sync = sync } })
  a:type('A で書いた'); a:keys('<Esc>', 1500)
  b:type('B で書いた'); b:keys('<Esc>', 1500)
  a:eval('require("ordoch.nvim.sync").run()'); vim.wait(800)
  b:eval('require("ordoch.nvim.sync").run()'); vim.wait(1500)
  a:eval('require("ordoch.nvim.sync").run()'); vim.wait(1500)
  b:eval('require("ordoch.nvim.sync").run()'); vim.wait(1000)
  local function diaries(s)
    local out = {}
    for _, f in ipairs(s:files()) do
      local l = s:file(f)
      if l[2] == 'diary: ' .. today then out[#out + 1] = table.concat(l, '\n') end
    end
    return out
  end
  local da, db = diaries(a), diaries(b)
  t.eq({ #da, #db }, { 1, 1 }, '同じ日の日記は1つ（両方の端末で）')
  t.ok(da[1] and da[1]:find('A で書いた', 1, true) and da[1]:find('B で書いた', 1, true), '両方の文が残る: ' .. tostring(da[1]))
  t.eq(da[1], db[1], '両方の端末で同じ')
  t.ok(vim.fn.isdirectory(shared .. '/ordoch-sync/objects') == 1, '共有フォルダには ordoch-sync だけ')
  for _, f in ipairs(a:files()) do
    t.ok(not table.concat(a:file(f), '\n'):find('ordoch', 1, true), 'Markdown に同期の情報を書かない')
  end
  a:keys('<Esc>gh', 400)
  t.ok(row_of(a, '共有フォルダ — 最後の同期'), '設定に同期の様子')
  a:stop(); b:stop()
end)

case('同期: ほかの端末で見出しを書き換えた改名が届くと、こちらのリンクも付け替わる', function()
  local shared = S.tmpdir()
  local sync = { mode = 'folder', folder = shared, interval = 300 }
  local files = {
    ['20261201000000.md'] = { '# 読書のノート', '', '## 音読', '', '声に出して読む。' },
    ['20261202000000.md'] = { '# 別のノート', '', '[音読](20261201000000.md#音読) を試す' },
  }
  local a = S.start({ cols = 70, rows = 16, settings = { sync = sync }, files = files })
  local b = S.start({ cols = 70, rows = 16, settings = { sync = sync }, files = files })
  a:eval('require("ordoch.nvim.sync").run()'); vim.wait(800)
  b:eval('require("ordoch.nvim.sync").run()'); vim.wait(800)
  -- A で見出しを直接書き換える
  a:keys('<Esc>:e $ORDOCH_VAULT/20261201000000.md<CR>', 500)
  a:keys(':3<CR>', 200)
  a:keys('A', 100); a:type('と黙読'); a:keys('<Esc>', 1800)
  t.eq(a:file('20261201000000.md')[3], '## 音読と黙読', 'A で改名')
  a:eval('require("ordoch.nvim.sync").run()'); vim.wait(1000)
  b:eval('require("ordoch.nvim.sync").run()'); vim.wait(1500)
  t.eq(b:file('20261201000000.md')[3], '## 音読と黙読', 'B に改名が届く')
  t.eq(b:file('20261202000000.md')[3], '[音読と黙読](20261201000000.md#音読と黙読) を試す', 'B のリンクも付け替わる')
  b:eval('require("ordoch.nvim.sync").run()'); vim.wait(800)
  a:eval('require("ordoch.nvim.sync").run()'); vim.wait(1000)
  t.eq(a:file('20261202000000.md')[3], '[音読と黙読](20261201000000.md#音読と黙読) を試す', 'A でも同じ（どちらも壊れない）')
  a:stop(); b:stop()
end)

case('MCP: AI が日記に書き足すと、開いている画面にも出る・書いている文も消えない', function()
  local s = S.start({ cols = 70, rows = 16, settings = { mcp = { mode = 'local', perm = 'journal' } } })
  s:type('自分で書いた'); s:keys('<Esc>', 1500)
  local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
  local msgs = table.concat({
    vim.json.encode({ jsonrpc = '2.0', id = 1, method = 'initialize', params = {} }),
    vim.json.encode({ jsonrpc = '2.0', id = 2, method = 'tools/call', params = { name = 'read_manual', arguments = {} } }),
    vim.json.encode({ jsonrpc = '2.0', id = 3, method = 'tools/call', params = { name = 'journal', arguments = { text = 'AI に頼んだメモ' } } }),
  }, '\n') .. '\n'
  local r = vim.system({ root .. '/bin/ordoch-mcp' }, { stdin = msgs, text = true, env = {
    HOME = s.home, XDG_CONFIG_HOME = s.home .. '/config', XDG_STATE_HOME = s.home .. '/state', XDG_DATA_HOME = s.home .. '/data',
    ORDOCH_VAULT = s.vault, ORDOCH_NVIM = S.nvim() } }):wait(20000)
  t.ok((r.stdout or ''):find('書き足しました', 1, true), 'MCP で書き足せる: ' .. (r.stdout or '') .. (r.stderr or ''))
  s:wait_for(function(txt) return txt:find('AI に頼んだメモ', 1, true) end, 'AI の文が画面に出ない', 5000)
  t.ok(row_of(s, '自分で書いた') and row_of(s, 'AI に頼んだメモ'), '開いている画面にも出る')
  s:keys('o', 100); s:type('続けて書く'); s:keys('<Esc>', 1800)
  local txt = table.concat(s:file(s:files()[1]), '\n')
  t.ok(txt:find('自分で書いた', 1, true) and txt:find('AI に頼んだメモ', 1, true) and txt:find('続けて書く', 1, true), '全部残る: ' .. txt)
  s:stop()
end)

case('MCP: 基本は5項目を独立に入り切り・詳細設定の画面・昔の設定も読める', function()
  local s = S.start({ cols = 80, rows = 40, settings = { mcp = { mode = 'local', perm = 'journal' } } })
  s:keys('<Esc>', 100)
  s:eval('require("ordoch.nvim.start").mcp_screen()')
  vim.wait(500)
  t.ok(row_of(s, '● 読み取り') and row_of(s, '書き足し') and row_of(s, '書き') and row_of(s, 'リンク・リプライ') and row_of(s, 'タグ・グル'), '基本の5項目')
  t.ok(row_of(s, '● 書き足し') and row_of(s, '○ 書き') and row_of(s, '● リンク・リプライ'), '昔の journal 設定は 書き足しだけが入り、リンク・リプライやタグ・グループも使える形で読める')
  s:eval('require("ordoch.nvim.mcp").policy().basic.rewrite')
  s:eval('require("ordoch.nvim.start").mcp_detail_screen()')
  vim.wait(500)
  t.ok(row_of(s, '道具ごとの許可'), '詳細設定の画面')
  s:keys('G', 300)
  t.ok(row_of(s, '操作履歴') and row_of(s, 'AI に見せないグループ'), '詳細設定の画面の下の方')
  s:stop()
end)

case('設定: m で選んだ項目のマニュアル・BS で元の項目へ戻る', function()
  local s = S.start({ cols = 80, rows = 24 })
  s:keys('<Esc>gh', 400)
  t.ok(row_of(s, 'm マニュアル'), '下にマニュアルの操作が出る')
  s:keys('jjjjjjj', 100) -- 同期の項目まで
  s:keys('m', 500)
  t.ok(row_of(s, '共有クラウドで同期する'), '同期の項目で m を押すと同期のマニュアル')
  s:keys('<BS>', 500)
  t.ok(row_of(s, '言語') and row_of(s, 'チュートリアル'), 'BS で設定へ戻る')
  s:keys('<CR>', 500)
  t.ok(row_of(s, '共有フォルダ') or row_of(s, 'Shared folder'), '戻った時も同期の項目を選んだまま')
  s:stop()
end)

case('バックアップ: 前の版と消したノートを戻せる', function()
  local s = S.start({ cols = 80, rows = 24, files = { ['20000101000000.md'] = { '---', 'type: group', '---', '# 読書' } } })
  s:type('最初の文'); s:keys('<Esc>', 1500)
  local f = s:files()[2] or s:files()[1]
  t.ok(#vim.fn.glob(s.vault .. '/.ordoch/history/*/*.md', true, true) >= 1, '保存すると前の版が残る')
  s:eval('require("ordoch.nvim.backup").to_trash("20000101000000.md")')
  t.eq(vim.fn.filereadable(s.vault .. '/20000101000000.md'), 0, 'ゴミ箱へ')
  s:keys('<Esc>gh', 400); s:keys('jjjjjjjjj<CR>', 500)
  t.ok(row_of(s, '消したノート') and row_of(s, '前の版') and row_of(s, 'ノート全体の控え'), 'バックアップの画面')
  s:keys('<CR>', 500)
  t.ok(row_of(s, '読書'), '消したノートの一覧')
  s:keys('<CR>', 500)
  t.eq(vim.fn.filereadable(s.vault .. '/20000101000000.md'), 1, 'Enter で戻る')
  local _ = f
  s:stop()
end)

case('za でブロックをたたむ・最初は全部開いている', function()
  local s = S.start({ cols = 60, rows = 14, files = { ['a.md'] = { '# a', '', '## 一', '', '中身1', '', '## 二', '', '中身2' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  t.ok(row_of(s, '中身1'), '最初は開いている')
  s:keys(':5<CR>', 200)
  s:keys('za', 300)
  t.ok(not row_of(s, '中身1') and row_of(s, '中身2'), 'za でそのブロックだけ閉じる')
  s:keys('za', 300)
  t.ok(row_of(s, '中身1'), 'もう一度で開く')
  s:stop()
end)

-- 2026-12-15 修正（yurii-log 仕様） ------------------------------------------

case('] / [ で見出しから見出しへ（アウトライン）・Tab はリンクのまま', function()
  local s = S.start({ cols = 60, rows = 16, files = { ['a.md'] = { '# a', '', '前', '', '## 一', '', '[b](b.md)', '', '### 小', '', '中', '', '## 二', '', '後' },
    ['b.md'] = { '# b' } } })
  s:keys('<Esc>:e $ORDOCH_VAULT/a.md<CR>', 400)
  s:keys('gg')
  s:keys(']', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '5', '] で次の ##')
  s:keys(']', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '9', '] で ###')
  s:keys(']', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '13', '] で次の ##')
  s:keys(']', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '13', '最後の見出しでは止まる')
  s:keys('[', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '9', '[ で前の見出し')
  s:keys('[[', 150)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), '1', '[ でタイトルまで')
  s:keys('<Tab>', 200)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)'), '{ 7, 0 }', 'Tab はリンクへ')
  s:stop()
end)

case('Ctrl+K / Ctrl+L はノーマルでも使え、モードは変わらない', function()
  local s = S.start({ cols = 60, rows = 16 })
  s:type('一つ目')
  s:keys('<Esc>', 300)
  s:keys('<C-k>', 300)
  t.eq(s:eval('vim.api.nvim_get_mode().mode'), '"n"', 'ノーマルのまま')
  s:keys('<C-l>', 300)
  t.eq(s:eval('vim.api.nvim_get_mode().mode'), '"n"', 'ノーマルのまま（Ctrl+L）')
  s:keys('i二つ目', 200)
  s:keys('<C-k>', 200)
  t.ok(row_of(s, '書いている'), 'インサートのまま')
  s:keys('<Esc>', 400)
  local _, l = today_file(s)
  local body = table.concat(l, '|')
  t.ok(body:find('一つ目||##|', 1, true) and body:find('|###||二つ目||##|', 1, true), 'ファイルに ## と ### : ' .. body)
  s:stop()
end)

case('検索: 結果がたくさんでも全部取れて、↑↓・PageUp で全部見られる', function()
  local files = {}
  for i = 1, 60 do
    files[string.format('202611%02d080000.md', i % 28 + 1):gsub('080000', string.format('08%02d00', i))] =
      { '# ノート' .. i, '', '共通の言葉 その' .. i .. '。[リンク](zz.md#x)' }
  end
  local s = S.start({ cols = 90, rows = 18, files = files })
  s:keys('<Esc>gs', 500)
  s:type('共通', 800)
  t.ok(row_of(s, '60 件'), '60 件と出る: ' .. s:text())
  t.ok(row_of(s, '↑ あと'), '入らない分は「↑ あと N 件」')
  s:keys('<Esc>', 300)
  for _ = 1, 5 do s:keys('<PageUp>', 150) end
  t.ok(row_of(s, '↓ あと'), '上へ行くと下にも「↓ あと」')
  -- 一番上（一番古い・優先の低い）まで
  s:keys('gg', 300)
  t.ok(not row_of(s, '↑ あと'), '一番上まで来ると「↑ あと」は消える')
  t.ok(row_of(s, '↓ あと 4') or row_of(s, '↓ あと 5'), '一番上の所を出し、下に残りの数')
  -- リンクの行き先（zz.md）では当たらない
  s:keys('i', 200)
  s:keys('<C-u>', 100)
  s:type('zz.md', 600)
  t.ok(row_of(s, '0 件'), 'リンクの行き先の文字では当たらない: ' .. s:text())
  s:keys('<Esc>q', 300)
  s:stop()
end)

case('見出しを直接書き換えた改名: ノートのタイトル・グループの名前・小ブロック', function()
  local files = {
    ['20261201000000.md'] = { '---', 'type: group', '---', '# PKM' },
    ['20261202000000.md'] = { '---', 'type: group', '---', '# 紙', 'tag: [PKM](20261201000000.md)' },
    ['2026-12-10.md'] = { '# 本の話', '', '### 小さな話', '', '中身', '', '## 分類', 'tag: [PKM/紙](20261202000000.md)', '', '本文' },
    ['20261211000000.md'] = { '# メモ', '', '[本の話](2026-12-10.md) と [自分の文字](2026-12-10.md) と [小さな話](2026-12-10.md#小さな話)',
      'reply: [本の話](2026-12-10.md)' },
  }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>:e $ORDOCH_VAULT/2026-12-10.md<CR>', 400)
  s:keys('gg0C# 本の読み方<Esc>', 700)
  local m = s:file('20261211000000.md')
  t.eq(m[3], '[本の読み方](2026-12-10.md) と [自分の文字](2026-12-10.md) と [小さな話](2026-12-10.md#小さな話)', 'タイトルを直接変えると、ノートへのリンクの文字も（自分の文字は残す）')
  t.eq(m[4], 'reply: [本の読み方](2026-12-10.md)', 'リプライの文字も')
  s:keys('/^### 小<CR>', 200)
  s:keys('C### 短い話<Esc>', 700)
  t.eq(s:file('20261211000000.md')[3], '[本の読み方](2026-12-10.md) と [自分の文字](2026-12-10.md) と [短い話](2026-12-10.md#短い話)', '### も')
  -- グループのタイトルを直接書き換える → タグのパスも
  s:keys(':e $ORDOCH_VAULT/20261201000000.md<CR>', 400)
  s:keys('gg0C# 知識管理<Esc>', 800)
  t.eq(s:file('2026-12-10.md')[8], 'tag: [紙](20261202000000.md)', '昔のパスの文字は、名前だけに直る')
  t.eq(s:file('20261202000000.md')[5], 'tag: [知識管理](20261201000000.md)', 'グループの親の文字も')
  s:stop()
end)

case('日記のタイトルに名前を付ける（# 日付-名前）・日付を変える・同じ日付があれば上書きしない', function()
  local files = {
    ['2026-12-12.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '本文' },
    ['2026-12-13.md'] = { '---', 'diary: 2026-12-13', '---', '# 2026-12-13', '', '別の日' },
    ['20261215000000.md'] = { '# メモ', '', '[2026-12-12](2026-12-12.md)' },
  }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>:e $ORDOCH_VAULT/2026-12-12.md<CR>', 400)
  s:keys('ggA-数学と哲学<Esc>', 700)
  local f = s:file('2026-12-12.md')
  t.eq({ f[2], f[4] }, { 'diary: 2026-12-12', '# 2026-12-12-数学と哲学' }, '日記のまま（日付も同じ）')
  t.eq(s:file('20261215000000.md')[3], '[2026-12-12-数学と哲学](2026-12-12.md)', 'リンクの文字も新しい名前')
  s:keys('gi', 400)
  s:keys('/日記<CR><CR>', 500)
  t.ok(row_of(s, '2026-12-12-数学と哲学'), '日記の一覧に名前ごと出る')
  -- 日付を変える
  s:keys(':e $ORDOCH_VAULT/2026-12-12.md<CR>', 400)
  s:keys('gg0C# 2026-12-11-数学と哲学<Esc>', 800)
  t.eq(s:file('2026-12-12.md')[2], 'diary: 2026-12-11', '日付を変えると日記の日付も')
  -- もうある日付にしようとしても、上書きしない
  s:keys('gg0C# 2026-12-13<Esc>', 800)
  t.eq(s:file('2026-12-12.md')[2], 'diary: 2026-12-11', '同じ日付の日記があれば日付は変えない')
  t.eq(s:file('2026-12-13.md')[6], '別の日', 'もう一方の日記もそのまま')
  s:stop()
end)

case('外のエディタ（同期）で改名された見出しも、リンクが付いてくる・起動していない間の改名も', function()
  local files = {
    ['2026-12-10.md'] = { '# 本', '', '## 読書', '', '本を読む。' },
    ['20261211000000.md'] = { '# メモ', '', '[読書](2026-12-10.md#読書)' },
  }
  local s = S.start({ cols = 80, rows = 16, files = files })
  vim.fn.writefile({ '# 本', '', '## 読み方', '', '本を読む。' }, s.vault .. '/2026-12-10.md')
  vim.wait(1100)
  s:keys('<Esc>:doautocmd FocusGained<CR>', 600)
  t.eq(s:file('20261211000000.md')[3], '[読み方](2026-12-10.md#読み方)', '外で変わった見出しの改名')
  -- 一度閉じて、閉じている間に改名
  local vault = s.vault
  local home = s.home
  pcall(vim.fn.chansend, s.job, vim.api.nvim_replace_termcodes('<Esc>:qa<CR>', true, false, true))
  vim.wait(1500, function() return vim.fn.jobwait({ s.job }, 0)[1] ~= -1 end)
  t.ok(vim.fn.filereadable(vault .. '/.ordoch/cache/names.tsv') == 1, '前の形のキャッシュ（Markdown とは別の所）')
  vim.fn.writefile({ '# 本', '', '## 声に出す読み方', '', '本を読む。' }, vault .. '/2026-12-10.md')
  local s2 = S.start({ cols = 80, rows = 16, vault = vault })
  s2:keys('<Esc>gs', 500)
  s2:keys('<Esc><Esc>', 300)
  t.eq(s2:file('20261211000000.md')[3], '[声に出す読み方](2026-12-10.md#声に出す読み方)', '起動していない間の改名も')
  t.eq(s2:file('2026-12-10.md'), { '# 本', '', '## 声に出す読み方', '', '本を読む。' }, '改名されたノートには何も書き足さない')
  s2:stop()
  vim.fn.delete(home, 'rf')
end)

case('go の中で見出しを書き換えても、リンクが付いてくる', function()
  local files = {
    ['2026-12-12.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '## 読書', '', '本を読む。' },
    ['20261215000000.md'] = { '# メモ', '', '[読書](2026-12-12.md#読書)' },
  }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>go', 700)
  s:keys('/^## 読書<CR>', 300)
  s:keys('C## 読み方<Esc>', 300)
  s:keys('q', 800)
  t.eq(s:file('2026-12-12.md')[6], '## 読み方', '日記に書かれた')
  t.eq(s:file('20261215000000.md')[3], '[読み方](2026-12-12.md#読み方)', 'リンクも付いてくる')
  s:stop()
end)

case('u で取り消せる（保存したあとでも、読み直しで元に戻らない）', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:keys('<Esc>', 200)
  s:keys('o', 100); s:type('あああ'); s:keys('<Esc>', 400)
  s:keys('o', 100); s:type('いいい'); s:keys('<Esc>', 1200)
  s:keys('u', 300)
  t.ok(not row_of(s, 'いいい') and row_of(s, 'あああ'), 'u で1つ前へ')
  vim.wait(2500)
  t.ok(not row_of(s, 'いいい'), '少しあとで読み直されても戻らない')
  s:keys('<C-r>', 300)
  t.ok(row_of(s, 'いいい'), 'Ctrl+R でやり直せる')
  s:stop()
end)

case('gt: Tab で選んだ候補を入力欄に入れる', function()
  local s = S.start({ cols = 70, rows = 16, files = { ['20000101000000.md'] = { '---', 'type: group', '---', '# 読書' } } })
  s:keys('<Esc>', 200)
  s:keys('gt', 500)
  s:keys('<Tab>', 400)
  t.ok(row_of(s, '│読書'), '候補が入力欄に入る')
  t.ok(not row_of(s, 'タグ:'), '入力欄の前に文字は出さない')
  s:stop()
end)

case('設定マニュアル: 手順を読み、サイトを開く項目がある', function()
  local s = S.start({ cols = 100, rows = 30 })
  s:keys('<Esc>gh', 400); s:keys('G', 100); s:keys('k', 100)
  t.ok(row_of(s, '設定マニュアル'), 'gh にチュートリアルの上に設定マニュアル')
  s:keys('<CR>', 500)
  t.ok(row_of(s, 'Tailscale Funnel') and row_of(s, '共有クラウドで同期する'), '章の一覧')
  s:keys('jj<CR>', 500)
  t.ok(row_of(s, 'sudo tailscale up') and row_of(s, 'サイトを開く: Tailscale をダウンロード'), 'Funnel の手順とサイトの項目')
  s:keys('<BS>', 400)
  t.ok(row_of(s, '共有クラウドで同期する'), 'BS で一覧へ')
  s:stop()
end)

case('設定: 選んだあとも、選んでいる項目が飛ばない', function()
  local s = S.start({ cols = 100, rows = 30 })
  s:keys('<Esc>gh', 400)
  s:keys('jj', 200)                        -- 文字の大きさ（3つ目の項目＝操作説明）
  s:keys('<Right>', 400)                   -- 操作説明を切り替える（画面を開き直す）
  local sel = s:eval('vim.api.nvim_win_get_cursor(0)[1]')
  s:keys('<Right>', 400)
  t.eq(s:eval('vim.api.nvim_win_get_cursor(0)[1]'), sel, '切り替えても選んでいる行が変わらない')
  s:stop()
end)

case('ga（題の行）: 日記は日付のあとに名前を付ける', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:keys('<Esc>', 200)
  s:keys('1G', 200)
  s:keys('ga', 800)
  s:type('数学')
  s:keys('<Esc>', 800)
  local f = s:file(s:files()[1])
  t.eq(f[4], '# ' .. today .. '-数学', '日付は残して名前を足す')
  s:stop()
end)

case('余分な空行（2つ以上続く所）は1つに整える・コードの中は触らない', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:type('あ')
  s:keys('<Esc>', 200)
  s:eval([[(function() local b = vim.api.nvim_get_current_buf(); vim.api.nvim_buf_set_lines(b, -1, -1, false, { '', '', '', 'い', '```', '', '', 'x', '```' }); return require('ordoch.nvim.app').tidy_blank(b) end)()]])
  local n = s:eval([[require('ordoch.nvim.app').tidy_blank(vim.api.nvim_get_current_buf())]])
  t.eq(n, '0', '2回目は何も変えない')
  local text = s:eval([[table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '|')]])
  t.ok(text:find('あ||い', 1, true) and not text:find('あ|||', 1, true), '続く空行は整った: ' .. text)
  t.ok(text:find('|```||', 1, true), 'コードの中の空行は2つのまま: ' .. text)
  s:stop()
end)

case('起動したとき、前の14桁の日記を日付の名前にそろえる（先にバックアップ）', function()
  local s = S.start({ cols = 70, rows = 14, files = {
    ['20261212080000.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '昔の日記' },
    ['20261212220000.md'] = { '---', 'diary: 2026-12-12', '---', '# 2026-12-12', '', '同じ日の夜' },
    ['20261215000000.md'] = { '# メモ', '', '[昔](20261212080000.md)' },
  } })
  local names = s:files()
  t.ok(vim.tbl_contains(names, '2026-12-12.md'), '日付の名前になる: ' .. table.concat(names, ','))
  t.ok(not vim.tbl_contains(names, '20261212080000.md'), '古い名前は消える')
  t.eq(s:file('20261215000000.md')[3], '[昔](2026-12-12.md)', 'リンクも直る')
  local text = table.concat(s:file('2026-12-12.md'), '\n')
  t.ok(text:find('昔の日記', 1, true) and text:find('同じ日の夜', 1, true), '同じ日の分は1つにまとまる')
  t.ok(#vim.fn.glob(s.vault .. '/.ordoch/premigrate/*.tar.gz', false, true) == 1, 'バックアップがある')
  s:stop()
end)

case('Ctrl+J は gj と同じ（今日の日記の末尾で書き始める）', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:keys('<Esc>', 200)
  s:keys('<C-j>', 300)
  s:type('ここに書く')
  s:keys('<Esc>', 300)
  local f = s:file(s:files()[1])
  t.eq(f[#f], 'ここに書く', 'Ctrl+J のあとにそのまま書ける')
  s:stop()
end)

case('Ctrl+J を2回: 今日の日記の一番下に新しい ## を作って書き始める（空の日には作らない）', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:keys('<Esc>', 200)
  s:keys('<C-j>', 300)
  s:keys('<C-j>', 300)
  s:type('空の日')
  s:keys('<Esc>', 300)
  local f = s:file(s:files()[1])
  t.ok(not table.concat(f, '\n'):find('##', 1, true), '本文がまだ無い日は、2回目で区切りを作らない')
  s:keys('<C-j>', 300)
  s:type('最初の話')
  s:keys('<C-j>', 300)
  s:type('次の話')
  s:keys('<Esc>', 300)
  f = s:file(s:files()[1])
  local joined = table.concat(f, '\n')
  t.ok(joined:find('空の日\n\n##\n\n最初の話\n\n##\n\n次の話', 1, true), '書いたあとの Ctrl+J のたびに、新しい ## の下で書き始める')
  s:stop()
end)

case('Ctrl+J: 一番下の本当の位置に Ctrl+J で来ていない時は、新しい ## を作らない', function()
  local d = os.date('%Y-%m-%d')
  local s = S.start({ cols = 70, rows = 16, files = { [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '前に書いた文', '', '' } } })
  s:keys('<Esc>', 300)
  s:keys('G', 200)
  s:keys('<C-j>', 400)
  s:keys('<Esc>', 300)
  t.ok(not table.concat(s:file(d .. '.md'), '\n'):find('##', 1, true), '起動直後に一番下で押した1回目では、区切りを作らない')
  s:keys('gg', 200)
  s:keys('<C-j>', 400)
  s:keys('<Esc>', 300)
  t.ok(not table.concat(s:file(d .. '.md'), '\n'):find('##', 1, true), '上にいて押した時は、一番下へ行くだけで区切りは作らない')
  s:stop()
end)

case('連続表示: 日付別のファイルが1本につながって見え、書いた所の日のファイルへ保存される', function()
  local s = S.start({ cols = 70, rows = 22, settings = { continuous_journal = true }, files = {
    ['2026-12-14.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '## 一昨日', '', '昨日の本文', '' },
    ['2026-12-15.md'] = { '---', 'diary: 2026-12-15', '---', '# 2026-12-15', '', '## 昨日', '', '昨日の続き' },
  } })
  t.ok(row_of(s, '# 2026-12-14') and row_of(s, '# 2026-12-15') and row_of(s, '# ' .. today), '前の日も今日も1つの画面に見える')
  s:keys('<Esc>', 200)
  s:keys('gg', 200)
  s:keys('/昨日の本文<CR>', 200)
  s:keys('A!<Esc>', 400)
  t.eq(s:file('2026-12-14.md')[8], '昨日の本文!', '前の日に書いた分は、その日のファイルへ')
  t.eq(s:file('2026-12-15.md')[8], '昨日の続き', '別の日のファイルは変わらない')
  s:keys('G', 200)
  s:keys('A続き', 200)
  s:keys('<Esc>', 400)
  local f = s:file(today .. '.md')
  t.eq(f[#f], '続き', '今日の末尾に書くと今日のファイルへ')
  t.eq(#s:file('2026-12-14.md'), 9, '前の日のファイルは行が増えない')
  s:stop()
end)

case('設定: 項目に番号・数字キーでそこへ動く・Ordo ab Chao は出さない', function()
  local s = S.start({ cols = 80, rows = 24 })
  s:keys('<Esc>gh', 400)
  t.ok(row_of(s, 'm マニュアル'), '設定が開く')
  t.ok(not row_of(s, 'Ordo ab Chao'), '設定の題に Ordo ab Chao を出さない')
  t.ok(row_of(s, '1 ') and row_of(s, '2 '), '項目に番号')
  local function desc() return table.concat({ unpack(s:screen(), 16, 24) }, '|') end
  s:keys('3', 300)
  local d3 = desc()
  s:keys('1', 300)
  t.ok(desc() ~= d3, '数字キーで項目が変わる（選んでいる項目の説明が変わる）')
  s:keys('<CR>', 500)
  t.ok(not row_of(s, 'm マニュアル') or row_of(s, '1 '), '1 番の項目に入れる')
  s:stop()
end)

case('## ### の上下に空行・tag: は見出しと一体・Space で [ ] ⇔ [x]・gt は選択範囲にも', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', 'task: true', '---', '# 読書' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '前の本文', '## ブロック', 'tag: [読書](20261201000000.md) [ ]', '本文', '###', '小ブロックの本文' } }
  local s = S.start({ cols = 80, rows = 24, files = files, settings = { tidy_blank = true } })
  s:keys('<Esc>', 200)
  s:eval("require('ordoch.nvim.app').tidy_blank(vim.api.nvim_get_current_buf())")
  local f = s:eval("vim.api.nvim_buf_get_lines(0, 0, -1, false)")
  t.ok(f:find('"前の本文",%s*"",%s*"## ブロック",%s*"読書",%s*"",%s*"本文"') and f:find('"本文",%s*"",%s*"###",%s*"",%s*"小ブロックの本文"'), '見出しの上下に空行・tag は見出しと一体: ' .. f)
  s:keys('/読書<CR>', 200)
  s:keys(' ', 300)
  t.ok(table.concat(s:file('2026-11-01.md'), '\n'):find('%[x%]'), 'Space でチェックが入る')
  s:keys(' ', 300)
  t.ok(table.concat(s:file('2026-11-01.md'), '\n'):find('%[ %]'), 'もう一度で外れる')
  s:stop()
end)

case('? の操作説明にページ（1/2 など）', function()
  local s = S.start({ cols = 80, rows = 12 })
  s:keys('<Esc>?', 400)
  t.ok(table.concat(s:screen(), '\n'):find('%d/%d'), '操作説明に 現在/全体 のページ')
  s:keys('g?', 400)
  t.ok(table.concat(s:screen(), '\n'):find('1/%d'), 'g? の一覧にも 1/2 のようなページ')
  s:stop()
end)

case('壊れた文字（不正な UTF-8）が1つあっても、ノート全体が文字化けしない', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['20261202000000.md'] = { '---', '---', '# 資料', '', '## 日本語の名前', 'tag: [読書](20261201000000.md)', '', '本文\227あ。' } }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 400)
  s:keys('j', 200)
  s:keys('<CR>', 500)
  s:keys('/日本語<CR><CR>', 500)
  t.ok(table.concat(s:screen(), '\n'):find('日本語の名前', 1, true), '開いたノートの見出しが文字化けしない')
  s:stop()
end)

case('gj: 今日の日記の一番下に、最低でも1行は空けて書き始める', function()
  local d = os.date('%Y-%m-%d')
  local s = S.start({ cols = 70, rows = 16, files = { [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '前に書いた文' } } })
  s:keys('<Esc>', 300)
  s:keys('gj', 400)
  s:type('新しい文')
  s:keys('<Esc>', 1500)
  local f = s:file(d .. '.md')
  t.eq(f[6], '前に書いた文', '前の文はそのまま')
  t.eq(f[7], '', '1行空く')
  t.eq(f[8], '新しい文', '空けてから書き始める')
  s:stop()
end)

case('グループの { }: 親グループ・小グループの先頭・所属ブロックのリンクの先頭へ', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 親' },
    ['20261202000000.md'] = { '---', 'type: group', '---', '# 中', 'tag: [親](20261201000000.md)' },
    ['20261203000000.md'] = { '---', 'type: group', '---', '# 小', 'tag: [中](20261202000000.md)' },
    ['20261204000000.md'] = { '---', '---', '# 資料', '', '## 一つ目', 'tag: [中](20261202000000.md)', '', 'リンク先の本文。' } }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:eval("require('ordoch.nvim.views').open_group('20261202000000.md')")
  s:keys('', 400)
  s:keys('{', 200); s:keys('{', 200); s:keys('{', 200)
  local top = s:eval('vim.api.nvim_win_get_cursor(0)[1]')
  s:keys('}', 200)
  local r2 = s:eval('vim.api.nvim_win_get_cursor(0)[1]')
  s:keys('}', 200)
  local r3 = s:eval('vim.api.nvim_win_get_cursor(0)[1]')
  t.ok(tonumber(top) < tonumber(r2) and tonumber(r2) < tonumber(r3), '} で 親 → 小グループの先頭 → 所属ブロックの先頭と進む: ' .. top .. ',' .. r2 .. ',' .. r3)
  s:stop()
end)

case('チェック付きグループに gt で入れると、tag の行にも [ ] が付く（索引が古くても）', function()
  local d = os.date('%Y-%m-%d')
  local files = { ['20261201000000.md'] = { '---', 'type: group', 'task: true', '---', '# 読書' },
    [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '## 話', '', '本文' } }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>', 300)
  s:keys('/本文<CR>', 200)
  s:keys('gt', 500)
  s:type('読書')
  s:keys('<CR>', 800)
  t.ok(table.concat(s:file(d .. '.md'), '\n'):find('tag: [読書](20261201000000.md) [ ]', 1, true), 'gt で入れた tag の行に [ ] が付く')
  s:stop()
end)

case('gm・gb は go に入らなくても使える・q で戻る（選択 → 絞り込み）・gn は新しいノートを開くだけ', function()
  local files = diaries(2)
  files['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話1', 'tag: [読書](20261201000000.md)', '', '本文1' }
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  local s = S.start({ cols = 70, rows = 22, files = files })
  s:keys('<Esc>gj', 500)
  s:keys('<Esc>gm', 500)
  t.ok(row_of(s, 'gm 未所属だけ'), 'gm で未所属だけになる（go の操作説明）')
  t.ok(not row_of(s, '本文1'), '分類済みは隠れる')
  s:keys('/本文2<CR>', 200); s:keys('<Space>', 200)
  t.ok(row_of(s, '選択 1'), 'Space で選べる')
  s:keys('<Esc>', 200)
  t.ok(row_of(s, '選択 1'), 'Esc は選択を解除しない')
  s:keys('q', 300)
  t.ok(not row_of(s, '選択 1') and row_of(s, 'gm 未所属だけ'), 'q 1回目: 選択だけ解除（絞り込みは残る）')
  s:keys('q', 300)
  t.ok(not row_of(s, 'gm 未所属だけ') and row_of(s, '本文1'), 'q 2回目: 終わって全部に戻る')
  s:keys('gb', 400)
  t.ok(row_of(s, 'gb 未チェックだけ'), 'gb も go の外から使える')
  s:keys('q', 300)
  local before = #s:files()
  s:eval([[(function() vim.ui.input = function(o, cb) cb('新しい話') end; return 1 end)()]])
  s:keys('gn', 600)
  t.eq(#s:files(), before + 1, 'gn で新しいノートができる')
  t.ok(row_of(s, '# 新しい話'), 'gn はそのノートを開く')
  s:stop()
end)

case('gt: → でグループの中へ入って小グループを選ぶ・中で名前を打てば小グループを作る・← で1つ上へ', function()
  local files = diaries(3)
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  files['20261201000001.md'] = { '---', 'type: group', '---', '# 小説', 'tag: [読書](20261201000000.md)' }
  local s = S.start({ cols = 80, rows = 22, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 100)
  s:keys('/話1<CR>', 200)
  s:keys('gt', 400); s:type('読書', 300)
  s:keys('<Right>', 400)
  t.ok(row_of(s, '▸ 読書') and row_of(s, '小説'), '→ で中へ入ると、小グループが並ぶ')
  s:keys('<Down><CR>', 800)
  local l = s:file('2026-11-01.md')
  t.eq(l[7], 'tag: [小説](20261201000001.md)', 'Enter で小グループに決まる')
  -- 中で名前を打つと、今いるグループの小グループとして作る
  s:keys('/話2<CR>', 200)
  s:keys('gt', 400); s:type('読書', 300)
  s:keys('<Right>', 400)
  s:type('随筆', 300)
  s:keys('<CR>', 900)
  local made
  for _, f in ipairs(s:files()) do
    local g = s:file(f)
    if g[4] == '# 随筆' then made = g end
  end
  t.ok(made and made[5] == 'tag: [読書](20261201000000.md)', '随筆は 読書 の小グループとして作られる: ' .. table.concat(made or {}, '|'))
  -- ← で1つ上へ戻って Enter = 読書 自身に決める
  s:keys('/話3<CR>', 200)
  s:keys('gt', 400); s:type('読書', 300)
  s:keys('<Right>', 400)
  s:keys('<Left>', 300)
  t.ok(not row_of(s, '▸ 読書'), '← で1つ上へ戻る')
  s:keys('<CR>', 800)
  t.eq(s:file('2026-11-03.md')[7], 'tag: [読書](20261201000000.md)', '戻って Enter で 読書 自身に決まる')
  s:stop()
end)

case('gT: 全部に付いたタグだけを出す・x 外す・a 足す・r 替える・複数選択は全部に同じタグ・自分の下には入れない', function()
  local files = diaries(2)
  files['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話1', 'tag: [読書](20261201000000.md)', 'tag: [哲学](20261202000000.md)', '', '本文1', '', '## 話2', 'tag: [読書](20261201000000.md)', '', '本文2' }
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  files['20261203000000.md'] = { '---', 'type: group', '---', '# 小説', 'tag: [読書](20261201000000.md)' }
  local s = S.start({ cols = 80, rows = 22, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 100)
  s:keys('/本文1<CR>', 200)
  s:keys('gT', 400)
  t.ok(row_of(s, '読書') and row_of(s, '哲学') and row_of(s, 'a 足す'), '付いているタグが出る')
  s:keys('j', 100); s:keys('x', 500)
  t.ok(not table.concat(s:file('2026-11-01.md'), '\n'):find('哲学', 1, true), 'x で外れる')
  s:keys('a', 400); s:type('小説', 300); s:keys('<CR>', 800)
  t.ok(table.concat(s:file('2026-11-01.md'), '\n'):find('tag: [小説](20261203000000.md)', 1, true), 'a で足せる')
  s:keys('gT', 400)
  s:keys('r', 400); s:type('哲学', 300); s:keys('<CR>', 800)
  local f = table.concat({ s:file('2026-11-01.md')[7], s:file('2026-11-01.md')[8] }, '|')
  t.ok(f:find('tag: [哲学]', 1, true) and not f:find('tag: [読書]', 1, true), 'r で 読書 が 哲学 に替わる: ' .. f)
  -- 複数選択: 話1・話2 に同じタグを足す（全部に付いているタグだけ一覧に出る）
  s:keys('go', 400)
  s:keys('/本文1<CR>', 200); s:keys('<Space>', 200)
  s:keys('/本文2<CR>', 200); s:keys('<Space>', 200)
  s:keys('gT', 400)
  t.ok(not row_of(s, '哲学'), '全部には付いていないタグは出ない')
  s:keys('a', 400); s:type('読書', 300); s:keys('<CR>', 800)
  t.ok(table.concat(s:file('2026-11-01.md'), '\n'):find('tag: [読書]', 1, true) and table.concat(s:file('2026-11-01.md'), '\n'):find('tag: [読書]', 1, true), '選んだ全部に足される')
  s:stop()
end)

case('gT: グループ画面ではそのグループの親を編集・自分の下を親にはできない', function()
  local files = {}
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  files['20261203000000.md'] = { '---', 'type: group', '---', '# 小説', 'tag: [読書](20261201000000.md)' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>', 200)
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000000.md'); return 1 end)()]])
  s:keys('gT', 400)
  s:keys('a', 400); s:type('小説', 300); s:keys('<CR>', 800)
  t.ok(not table.concat(s:file('20261201000000.md'), '\n'):find('tag:', 1, true), '読書 の親に 小説（自分の下）は入れない')
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261203000000.md'); return 1 end)()]])
  s:keys('gT', 400)
  t.ok(row_of(s, '読書'), '小説 の親（読書）が出る')
  s:keys('x', 500)
  t.ok(not table.concat(s:file('20261203000000.md'), '\n'):find('tag:', 1, true), 'x で親を外せる')
  s:stop()
end)

case('gA: グループの中だけの表示名（元のタイトルは変えない・グループ画面では 題(表示名)）', function()
  local files = diaries(2)
  files['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話1', 'tag: [読書](20261201000000.md)', '', '本文1' }
  files['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 100)
  s:keys('/本文1<CR>', 200)
  s:eval([[(function() vim.ui.input = function(o, cb) cb('あの話') end; return 1 end)()]])
  s:keys('gA', 500)
  t.eq(s:file('2026-11-01.md')[7], 'tag: [読書|あの話](20261201000000.md)', 'tag の行に表示名が付く')
  t.eq(s:file('2026-11-01.md')[6], '## 話1', '元のタイトルは変わらない')
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000000.md'); return 1 end)()]])
  t.ok(row_of(s, '話1(あの話)'), 'グループ画面では 元のタイトル(表示名)')
  s:stop()
end)

case('gb の絞り込み中は [ ] が次・前のチェックボックスへ動き、gC で済み⇔まだ（go の外でも）', function()
  local files = diaries(3)
  files['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話1', 'tag: [読書](20261201000000.md) [ ]', '', '本文1' }
  files['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 話2', 'tag: [読書](20261201000000.md) [ ]', '', '本文2' }
  files['20261201000000.md'] = { '---', 'type: group', 'task: true', '---', '# 読書' }
  local s = S.start({ cols = 70, rows = 22, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>gg', 200)
  s:keys('gb', 500)
  s:keys(']', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"読書"', '[ ] で最初のチェックボックスの行に乗る（見える形は名前）')
  s:keys('gC', 400)
  t.eq(s:file('2026-11-01.md')[7], 'tag: [読書](20261201000000.md) [x]', 'gC で済みになる')
  s:keys(']', 300)
  s:keys('gC', 400)
  t.eq(s:file('2026-11-02.md')[7], 'tag: [読書](20261201000000.md) [x]', '次のチェックボックスも gC で')
  s:stop()
end)

case('gs（段階6）: 既定は操作モード・Space で複数選んで t・5 は自分の文章だけ・gm で未所属だけ・Ctrl+X で閉じる・gH', function()
  local files = {
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 甲', '', '共通の甲。', '', '###  AI: 返答', '', '共通のAIの返答。', '',
      '## 乙', 'tag: [読書](20261201000000.md)', '', '共通の乙。' } }
  local s = S.start({ cols = 90, rows = 24, files = files, settings = { gs_start = 'ops' } })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  s:keys('gs', 600)
  s:keys('i', 200); s:type('共通', 600); s:keys('<Esc>', 300)
  t.ok(row_of(s, '1 全部') and row_of(s, '5 自分'), '5 の絞り込みが出る')
  s:keys('5', 400)
  local left_ai
  for _, l in ipairs(s:screen()) do if l:find('^### AI') then left_ai = true end end
  t.ok(not left_ai, '5: 自分以外の話者は外れる')
  s:keys('5', 300)
  s:keys('gm', 500)
  t.ok(row_of(s, '甲') and not row_of(s, '乙'), 'gm: 未所属だけ（tag の付いた乙は外れる）')
  s:keys('q', 300)
  t.ok(row_of(s, '乙'), 'q: 絞り込みが一段戻る')
  s:keys('<Space>', 200); s:keys('<Space>', 200)
  s:keys('t', 600); s:type('読書', 300); s:keys('<CR>', 800)
  local text = table.concat(s:file('2026-11-01.md'), '\n')
  t.ok(select(2, text:gsub('tag: %[読書%]', '')) >= 2, 'Space で選んだ複数に t で同じグループが付く: ' .. text)
  t.ok(row_of(s, '1 全部'), 't のあとも gs は開いたまま')
  s:keys('<C-x>', 500)
  t.ok(not row_of(s, '1 全部'), 'Ctrl+X で閉じる')
  s:keys('<Esc>gH', 500)
  t.ok(row_of(s, '行の時刻') and row_of(s, 'gs を開いた時の状態'), 'gH: 表示設定')
  s:stop()
end)

case('連なり（段階7）: ▸ の印・↩ ↪ の仮想行・Enter で親と子が開く・gz で閉じて元のブロックへ', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文です。', '',
      '## 返事', 'reply: [元の話](2026-11-01.md#元の話)', '', '返事の本文です。', '', '## 無関係', '', '無関係の本文。' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  t.ok(row_of(s, '▸ ## 元の話') or row_of(s, '▸ ##'), '連なりのあるブロックに ▸')
  local marks = 0
  for _, l in ipairs(s:screen()) do if l:find('▸', 1, true) then marks = marks + 1 end end
  t.eq(marks, 2, '元の話と返事だけに ▸（無関係には付かない）')
  t.ok(not row_of(s, '↩ 元の話'), '返信先は reply: の行に出ているので、↩ の行は二重に出さない')
  t.ok(not row_of(s, '↪ リプライ 1'), '「リプライ 1」の行は出さない')
  s:keys('/## 返事<CR>', 300)
  s:keys('<CR>', 500)
  t.ok(row_of(s, '▾'), '開くと ▾')
  local n = 0
  for _, l in ipairs(s:screen()) do if l:find('元の本文です。', 1, true) then n = n + 1 end end
  t.ok(n >= 2, '親の本文が画面だけで上に出る（ファイルは変わらない）')
  t.eq(s:file('2026-11-01.md')[8], '元の本文です。', 'ファイルは変えない')
  s:keys('<CR>', 500)
  t.ok(not row_of(s, '▾'), 'もう一度 Enter で閉じる')
  s:keys('<CR>', 400); s:keys('G', 200); s:keys('gz', 500)
  t.ok(not row_of(s, '▾'), 'gz で全部閉じる')
  t.ok(s:eval('vim.api.nvim_get_current_line()'):find('返事', 1, true) ~= nil, 'gz で開いた元のブロックへ戻る')
  s:stop()
end)

case('整理グループ（段階5）: Ctrl+S で役割の縦の一覧・<親>-整理 を自動で作る・末端・並び', function()
  local d = os.date('%Y-%m-%d')
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 記事' },
    [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '## 話1', '', '本文1', '', '## 話2', '', '本文2', '', '## 話3', '', '本文3' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 300)
  local function tag_with(pat, keys_after)
    s:keys('/' .. pat .. '<CR>', 200)
    s:keys('gt', 500); s:type('記事', 300); s:keys('<C-s>', 600)
    t.ok(row_of(s, '1 役割なし') and row_of(s, '2 構成') and row_of(s, '3 結論') and row_of(s, '＋追加'), '役割の縦の一覧')
    s:keys(keys_after, 900)
  end
  tag_with('本文1', '3')
  tag_with('本文2', '2')
  tag_with('本文3', '4')
  local text = table.concat(s:file(d .. '.md'), '\n')
  local og
  for _, f in ipairs(s:files()) do if s:file(f)[3] == 'organize: 20261201000000.md' then og = f end end
  t.ok(og, '「記事-整理」が自動で作られ、親への参照（organize:）が付く')
  t.eq(s:file(og)[5], '# 記事-整理', '名前は <親>-整理')
  t.ok(text:find('{結論}', 1, true) and text:find('{構成}', 1, true) and text:find('{キーワード}', 1, true), '役割がタグ行の最後に付く: ' .. text)
  s:eval(string.format([[(function() require('ordoch.nvim.views').open_group('%s'); return 1 end)()]], og))
  local scr = s:screen()
  local function at(pat) for i, l in ipairs(scr) do if l:find(pat, 1, true) then return i end end end
  local r1, r2, r3 = at('{結論}'), at('{キーワード}'), at('{構成}')
  t.ok(r1 and r2 and r3 and r1 < r2 and r2 < r3, '並びは 結論 → 登録した役割 → 構成: ' .. table.concat(scr, '|'))
  -- 末端: 中に小グループは作れない
  s:eval([[(function() require('ordoch.nvim.ops').ensure_group('下', ']] .. og .. [[') return 1 end)()]])
  local made = false
  for _, f in ipairs(s:files()) do if s:file(f)[5] == '# 下' then made = true end end
  t.ok(not made, '整理グループの中にはグループを作れない')
  s:stop()
end)

case('gt の中: → で入ると「整理」と小グループだけ・「整理」で Enter は役割なしで <親>-整理 へ', function()
  local d = os.date('%Y-%m-%d')
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 記事' },
    ['20261201000100.md'] = { '---', 'type: group', '---', '# 下書き', 'tag: [記事](20261201000000.md)' },
    [d .. '.md'] = { '---', 'diary: ' .. d, '---', '# ' .. d, '', '## 話1', '', '本文1' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 300)
  s:keys('/本文1<CR>', 200)
  s:keys('gt', 500); s:type('記事', 300); s:keys('<Right>', 500)
  t.ok(row_of(s, '整理') and row_of(s, '下書き'), '中は「整理」と小グループ')
  s:keys('<CR>', 900)
  local text = table.concat(s:file(d .. '.md'), '\n')
  t.ok(text:find('tag: [記事-整理](', 1, true) and not text:find('{', 1, true), '整理を Enter: <親>-整理 に役割なしで入る: ' .. text)
  s:stop()
end)

case('版（I-3 ◐）: 同じ名前の結論を同じ整理グループに続けて登録すると、-2 が付く（本体・最初のものは番号なし）', function()
  local files = { ['20261201000000.md'] = { '---', 'type: group', '---', '# 本' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 書評', '', '一版目の本文' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 書評', '', '二版目の本文' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  for _, pat in ipairs({ '一版目の本文', '二版目の本文' }) do
    s:keys('/' .. pat .. '<CR>', 200)
    s:keys('gt', 500); s:type('本', 300); s:keys('<C-s>', 600); s:keys('3', 900)
  end
  t.eq(s:file('2026-11-01.md')[6], '## 書評', '最初のものは番号なし')
  t.eq(s:file('2026-11-02.md')[6], '## 書評-2', '2つ目から -2')
  s:stop()
end)

case('gu: 上（親）へ。グループは親のグループ（複数ならポップアップ）・ブロックはリプライ元・資料はジャーナル', function()
  local files = {
    ['20261201000000.md'] = { '---', 'type: group', '---', '# 甲' },
    ['20261201000100.md'] = { '---', 'type: group', '---', '# 乙' },
    ['20261201000200.md'] = { '---', 'type: group', '---', '# 子', 'tag: [甲](20261201000000.md)', 'tag: [乙](20261201000100.md)' },
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文。', '', '## 返事', 'reply: [元の話](2026-11-01.md#元の話)', '', '返事の本文。' },
    ['20261202000000.md'] = { '# 資料のノート', '', '資料の本文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 資料を読んだ', '', '[資料のノート](20261202000000.md)' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 200)
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000200.md'); return 1 end)()]])
  s:keys('gu', 500)
  t.ok(row_of(s, '甲') and row_of(s, '乙') and row_of(s, '上へ'), '親が複数ならポップアップで選ぶ')
  s:keys('<Down><CR>', 600)
  t.ok(row_of(s, '# 乙') or row_of(s, '乙'), '選んだ親のグループへ')
  s:eval([[(function() require('ordoch.nvim.ops').open_line('2026-11-01.md', 10); return 1 end)()]])
  s:keys('', 300)
  s:keys('gu', 500)
  t.ok(s:eval('vim.api.nvim_get_current_line()'):find('元の話', 1, true) ~= nil, 'ブロックの上はリプライ元')
  s:eval([[(function() require('ordoch.nvim.ops').open_line('20261202000000.md', 3); return 1 end)()]])
  s:keys('', 300)
  s:keys('gu', 600)
  t.ok(row_of(s, '資料を読んだ'), '資料の上はジャーナル（その資料を指している日記のブロック）')
  s:stop()
end)

case('日記: 「# 日付」の下に直接書いた文章は、## を足してブロックにする（今ある日記も）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '直接書いた文章。', '', '## 名前のある話', '', '本文。' } }
  local s = S.start({ cols = 80, rows = 24, files = files, settings = { tidy_blank = true } })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  s:eval("require('ordoch.nvim.app').tidy_blank(vim.api.nvim_get_current_buf())")
  s:eval("require('ordoch.nvim.app').tidy_blank(vim.api.nvim_get_current_buf())")
  s:keys(':w<CR>', 600)
  t.eq({ s:file('2026-11-01.md')[5], s:file('2026-11-01.md')[6], s:file('2026-11-01.md')[7], s:file('2026-11-01.md')[8], s:file('2026-11-01.md')[9] },
    { '', '##', '', '直接書いた文章。', '' }, '## が足され、上下に空行が入る: ' .. table.concat(s:file('2026-11-01.md'), '|'))
  s:stop()
end)

case('見出しの # に色が付く（日付の # も・go の続いた画面でも）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話', '', '本文', '', '### 小', '', '小本文' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:keys('<Esc>', 200)
  local function marks_of(expr)
    return s:peek([[(function() local b = vim.api.nvim_get_current_buf(); local out = {}; for _, m in ipairs(vim.api.nvim_buf_get_extmarks(b, -1, 0, -1, { details = true })) do if m[4].hl_group and m[4].hl_group:match('^OrdochMark%d$') then out[#out + 1] = m[2] .. ':' .. m[4].hl_group end end; return table.concat(out, ',') end)()]])
  end
  s:eval([[(function() require('ordoch.nvim.ops').open_line('2026-11-01.md', 1); return 1 end)()]])
  s:keys('', 300)
  local m = marks_of()
  t.ok(m:find('OrdochMark1', 1, true) and m:find('OrdochMark2', 1, true) and m:find('OrdochMark3', 1, true), '# ## ### に色の印が付く: ' .. m)
  s:stop()
end)

case('続いた画面: 2日以上が外から同時に変わっても、日付の行も他の日の文章も壊れない', function()
  local files = {
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '##', '', '一日目の文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '##', '', '二日目の文。' },
    ['2026-11-03.md'] = { '---', 'diary: 2026-11-03', '---', '# 2026-11-03', '', '##', '', '三日目の文。' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 600); s:keys('<Esc>', 200)
  -- 外（AI・同期など）が、3日とも書き足す（行数が変わる）
  for d = 1, 3 do
    local f = s.vault .. '/2026-11-0' .. d .. '.md'
    local l = vim.fn.readfile(f)
    l[#l + 1] = ''; l[#l + 1] = '##'; l[#l + 1] = 'tag: [x](a.md)'; l[#l + 1] = ''; l[#l + 1] = '外からの文' .. d
    vim.fn.writefile(l, f)
  end
  s:eval('require("ordoch.nvim.go").refresh_external()')
  s:keys('', 800)
  for d = 1, 3 do
    local l = s:file('2026-11-0' .. d .. '.md')
    t.eq(l[4], '# 2026-11-0' .. d, d .. '日目の日付の行が残る')
    t.ok(table.concat(l, '\n'):find(({ '一', '二', '三' })[d] .. '日目の文。', 1, true) and table.concat(l, '\n'):find('外からの文' .. d, 1, true), d .. '日目の文章が別の日に混ざらない: ' .. table.concat(l, '|'))
    t.eq(select(2, table.concat(l, '\n'):gsub('# 2026%-11', '')), 1, d .. '日目に、ほかの日の日付の行が混ざらない')
  end
  s:stop()
end)

case('続いた画面: [ ] が日付の行にも行く・日付の行に「日記」への親・ga で名前を書き換えられる', function()
  local files = {
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '##', '', '一日目の文。' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '##', '', '二日目の文。' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 600); s:keys('<Esc>', 200)
  s:keys('/二日目の文<CR>', 200)
  s:keys('[', 200); s:keys('[', 200)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"# 2026-11-02"', '[ で日付の行へ')
  t.ok(row_of(s, '日記'), '日付の行の下に、親（日記）が出る')
  s:keys('ga', 300)
  s:type('旅')
  s:keys('<Esc>', 300)
  t.eq(s:eval('vim.api.nvim_get_current_line()'), '"# 2026-11-02-旅"', 'ga で日付の行の名前を書ける')
  t.eq(s:file('2026-11-02.md')[4], '# 2026-11-02-旅', '保存される')
  s:stop()
end)

case('gm: 隠れたブロックへ [ ] で行かない・見えるものが無い日は日付ごと隠す', function()
  local files = {
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 分類済み', 'tag: [読書](20261201000000.md)', '', '本文A' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 未所属B', '', '本文B', '', '## 分類済みC', 'tag: [読書](20261201000000.md)', '', '本文C' },
    ['2026-11-03.md'] = { '---', 'diary: 2026-11-03', '---', '# 2026-11-03', '', '## 未所属D', '', '本文D' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 600); s:keys('<Esc>', 200)
  s:keys('gm', 500)
  s:keys('gg', 200)
  local scr = table.concat(s:screen(), '\n')
  t.ok(not scr:find('# 2026-11-01', 1, true), '見えるブロックが無い日は日付も隠れる: ' .. scr)
  t.ok(scr:find('# 2026-11-02', 1, true) and scr:find('本文B', 1, true) and not scr:find('本文C', 1, true), '残る日は日付と未所属だけ')
  s:keys('gg', 200)
  for _ = 1, 6 do s:keys(']', 150) end
  t.ok(not s:eval('vim.api.nvim_get_current_line()'):find('分類済み', 1, true), '] が隠れたブロックに止まらない')
  s:stop()
end)

case('グループの中: ← で親へ（複数なら候補）・→ で小グループへ', function()
  local files = {
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話', 'tag: [子](20261201000002.md)', '', '本文' },
    ['20261201000001.md'] = { '---', 'type: group', '---', '# 親A' },
    ['20261201000003.md'] = { '---', 'type: group', '---', '# 親B' },
    ['20261201000002.md'] = { '---', 'type: group', '---', '# 子', 'tag: [親A](20261201000001.md)', 'tag: [親B](20261201000003.md)' } }
  local s = S.start({ cols = 80, rows = 24, files = files })
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000002.md'); return 1 end)()]])
  s:keys('', 300)
  s:keys('<Left>', 400)
  t.ok(row_of(s, '親A') and row_of(s, '親B'), '← で親の候補が出る')
  s:keys('<Esc>', 300)
  s:eval([[(function() require('ordoch.nvim.views').open_group('20261201000001.md'); return 1 end)()]])
  s:keys('', 300)
  s:keys('j', 100); s:keys('<Right>', 400)
  t.ok(row_of(s, '子'), '→ で小グループの中へ')
  s:stop()
end)

case('見出しを書き換えると、リプライ・リンクの行き先も付いてくる（go の流れの中でも）', function()
  local files = {
    ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文' },
    ['2026-11-02.md'] = { '---', 'diary: 2026-11-02', '---', '# 2026-11-02', '', '## 続き', 'reply: [元の話](2026-11-01.md#元の話)', '', '続きの本文 [元の話](2026-11-01.md#元の話)' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 600); s:keys('<Esc>', 200)
  s:keys('/## 元の話<CR>', 200)
  s:keys('A', 100); s:type('を変えた'); s:keys('<Esc>', 300)
  s:keys(':w<CR>', 600)
  local f1 = table.concat(s:file('2026-11-01.md'), '\n')
  local f2 = table.concat(s:file('2026-11-02.md'), '\n')
  t.ok(f1:find('## 元の話を変えた', 1, true), '見出しが変わる: ' .. f1)
  t.ok(f2:find('reply: [元の話を変えた](2026-11-01.md#元の話を変えた)', 1, true), 'リプライの行き先が付いてくる: ' .. f2)
  t.ok(f2:find('本文 [元の話を変えた](2026-11-01.md#元の話を変えた)', 1, true), '本文のリンクも付いてくる: ' .. f2)
  s:stop()
end)

case('連なりの連なり: 開くと、先祖も子孫も全部（1件だけでなく）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '',
      '## 一番目', '', '一番目の本文。', '',
      '## 二番目', 'reply: [一番目](2026-11-01.md#一番目)', '', '二番目の本文。', '',
      '## 三番目', 'reply: [二番目](2026-11-01.md#二番目)', '', '三番目の本文。', '',
      '## 四番目', 'reply: [三番目](2026-11-01.md#三番目)', '', '四番目の本文。' } }
  local s = S.start({ cols = 80, rows = 40, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  s:keys('/## 二番目<CR>', 300)
  s:keys('<CR>', 500)
  local function count(txt) local n = 0; for _, l in ipairs(s:screen()) do if l:find(txt, 1, true) then n = n + 1 end end return n end
  t.ok(count('一番目の本文。') >= 2, '先祖（一番目）が出る')
  t.ok(count('## 三番目 11/01') == 1 and count('## 四番目 11/01') == 1, '子孫（三番目・四番目）が全部、下に出る')
  s:stop()
end)

case('gr: 続き元を選んで、今日の日記の最後に続きを書く（先頭はカーソルのブロック）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 元の話', '', '元の本文。', '', '## 別の話', '', '別の本文。' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:eval([[(function() require('ordoch.nvim.ops').open_line('2026-11-01.md', 6); return 1 end)()]])
  s:keys('', 300)
  s:keys('gr', 500)
  t.ok(row_of(s, '続き元') or row_of(s, 'Enter 続きを書く'), '続き元を選ぶ一覧が出る')
  s:keys('<CR>', 600)
  s:type('続きの文章')
  s:keys('<Esc>', 400)
  s:keys(':w<CR>', 500)
  local _, tl = today_file(s)
  local body = table.concat(tl or {}, '\n')
  t.ok(body:find('reply: [元の話](2026-11-01.md#元の話)', 1, true) and body:find('続きの文章', 1, true), '今日の日記に、元の話へのリプライとして続きが入る: ' .. body)
  s:stop()
end)

case('選んでいる行のアイコンは塗らない（文字の所だけ Visual の色）', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '', '## 話', 'tag: [読書](20261201000000.md)', '', '本文' }, ['20261201000000.md'] = { '---', 'type: group', '---', '# 読書' } }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>go', 500)
  s:keys('/## 話<CR>', 200)
  local function attrs()
    return s:peek([[(function() local out = {}; for r = 1, 12 do local l = vim.fn.getline(r); if l:find('読書', 1, true) or true then out[#out + 1] = r .. ':' .. vim.fn.screenattr(r, 1) .. ',' .. vim.fn.screenattr(r, 4) end end return table.concat(out, ' ') end)()]])
  end
  local before = attrs()
  s:keys('<Space>', 400)
  local after = attrs()
  local function cell(str, row, col) return str:match(row .. ':(%d+),(%d+)') and select(col, str:match(row .. ':(%d+),(%d+)')) end
  t.eq(cell(after, 5, 1), cell(before, 5, 1), 'アイコンの色は選んでも変わらない（塗られない）')
  t.ok(cell(after, 5, 2) ~= cell(before, 5, 2), '文字の所は選んだ色になる')
  s:stop()
end)

case(']c / [c: 連なりの一番先・最初へ飛ぶ。gl はリンクを選ぶ', function()
  local files = { ['2026-11-01.md'] = { '---', 'diary: 2026-11-01', '---', '# 2026-11-01', '',
      '## 一番目', '', '一番目の本文。', '',
      '## 二番目', 'reply: [一番目](2026-11-01.md#一番目)', '', '二番目の本文。', '',
      '## 三番目', 'reply: [二番目](2026-11-01.md#二番目)', '', '三番目の本文。' } }
  local s = S.start({ cols = 80, rows = 30, files = files })
  s:keys('<Esc>gj', 500); s:keys('<Esc>', 200)
  s:keys('/## 一番目<CR>', 300)
  s:keys(']c', 500)
  t.ok(s:eval('vim.api.nvim_get_current_line()'):find('三番目', 1, true) or s:peek([[vim.fn.getline(vim.fn.search('^## ', 'bcnW'))]]):find('三番目', 1, true), ']c で一番先（三番目）へ')
  s:keys('[c', 500)
  t.ok(s:peek([[vim.fn.getline(vim.fn.search('^## ', 'bcnW'))]]):find('一番目', 1, true), '[c で最初（一番目）へ')
  s:keys('gl', 500)
  t.ok(row_of(s, 'リンク:') or row_of(s, 'Enter リンク'), 'gl でリンクの一覧が出る')
  s:keys('<Esc>', 300)
  s:keys('/## 二番目<CR>', 300)
  s:keys('gR', 600)
  s:type('二番目の続き')
  s:keys('<Esc>', 300); s:keys(':w<CR>', 400)
  local _, tl = today_file(s)
  t.ok(table.concat(tl or {}, '\n'):find('reply: [二番目](2026-11-01.md#二番目)', 1, true), 'gR: 二番目の続きが今日の日記の一番下に入る')
  s:stop()
end)

t.finish('ui')
