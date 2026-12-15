-- 画面の試験。nvim --headless -l test/ui_test.lua
-- 本物の bin/tsuzuri を裏の端末で動かし、映った画面と保存されたファイルを確かめる。
local here = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
package.path = here .. '/?.lua;' .. package.path
local t = require('lib')
local S = require('screen')

local only = vim.env.TSUZURI_TEST_ONLY
local function case(name, fn)
  if only and not name:find(only, 1, true) then return end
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
  .. [[vim.api.nvim_buf_get_extmarks(0, require('tsuzuri.nvim.render').ns, { %d, 0 }, { %d, -1 }, { details = true })))]]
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
  t.ok(files[1]:match('^%d%d%d%d%d%d%d%d%d%d%d%d%d%d%.md$'), 'ファイル名は14桁')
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
  t.eq(s:eval(marks(7)), '{ { 7, 0, 2, "TsuzuriMark2" } }', '## の記号だけに色（8行目）')
  t.eq(s:eval(marks(11)), '{ { 11, 0, 3, "TsuzuriMark3" } }', '### の記号だけに色（12行目）')
  t.eq(s:eval(marks(3)), '{ { 3, 0, 1, "TsuzuriMark1" } }', '# の記号だけに色（タイトル）')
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
  s:keys('<Esc>')
  s:keys('G')
  t.ok(row_of(s, '## 読書について'), '画面は ## 名前 のまま')
  t.eq(s:eval(marks(7)), '{ { 7, 0, 2, "TsuzuriMark2" } }', '色は ## だけ（名前には付けない）')
  local f = s:file(s:files()[1])
  t.eq(f[8], '## 読書について', 'ファイルは ## 名前')
  s:stop()
end)

case('gA: 小ブロックの中なら名前、外なら ### を入れる', function()
  local s = S.start({ cols = 70, rows = 18 })
  s:type('前置き')
  s:keys('<C-k>')
  s:type('ブロックの本文')
  s:keys('<C-l>')
  s:type('小ブロックの本文')
  s:keys('<Esc>')
  s:keys('gA')
  s:type('実践')
  s:keys('<Esc>')
  local f = s:file(s:files()[1])
  t.eq(f[12], '### 実践', '小ブロックの中で gA → その ### に名前')
  -- ブロックの本文の行で gA → その行の前に ### を入れて名前
  s:keys('/^ブロックの本文<CR>')
  s:keys('gA')
  s:type('はじめ')
  s:keys('<Esc>')
  f = s:file(s:files()[1])
  t.eq({ f[8], f[9], f[10], f[11], f[12] }, { '##', '', '### はじめ', '', 'ブロックの本文' }, '本文の前に ### 名前')
  s:stop()
end)

case('Ctrl+J: 最後のブロックが空なら区切りを増やさない', function()
  local s = S.start({ cols = 70, rows = 14 })
  s:keys('<C-j>')
  s:keys('<C-j>')
  s:type('書いた')
  s:keys('<Esc>')
  local f = s:file(s:files()[1])
  t.eq(f, { '---', 'diary: ' .. today, '---', '# ' .. today, '', '書いた' }, '空の日記では区切りを入れない')
  s:keys('<C-j>')
  s:type('次の話')
  s:keys('<C-j>')
  s:keys('<C-j>')
  s:type('さらに次')
  s:keys('<Esc>')
  f = s:file(s:files()[1])
  t.eq({ unpack(f, 6) }, { '書いた', '', '##', '', '次の話', '', '##', '', 'さらに次' }, '書いたブロックの後にだけ区切り')
  s:stop()
end)

case('gj: 別のノートから今日の日記へ', function()
  local s = S.start({ cols = 70, rows = 14, files = { ['memo.md'] = { '# メモ', '', '本文' } } })
  s:keys('<Esc>:e $TSUZURI_VAULT/memo.md<CR>', 400)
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
  s:keys('<Esc>:e $TSUZURI_VAULT/c.md<CR>', 400)
  t.ok(row_of(s, '## 中'), 'コードの中の ## はそのまま')
  t.ok(row_of(s, '#### 小見出し'), '#### はそのまま')
  t.ok(row_of(s, '## 外'), 'コードの外の ## もそのまま')
  t.eq(s:eval(marks(3)), '{}', 'コードの中の ## には色を付けない')
  t.eq(s:eval(marks(6)), '{}', '#### には色を付けない')
  t.eq(s:eval(marks(8)), '{ { 8, 0, 2, "TsuzuriMark2" } }', 'コードの外の ## には色')
  s:stop()
end)

case('j/k は折り返した行の中を動く', function()
  local long = string.rep('あいうえお', 20) -- 100文字 = 200桁 → 60桁の画面で4行
  local s = S.start({ cols = 60, rows = 14, files = { ['l.md'] = { '# 長い', '', long, '', '次' } } })
  s:keys('<Esc>:e $TSUZURI_VAULT/l.md<CR>', 400)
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
  t.eq(s:eval('vim.fn.line(".")'), '4', 'タイトルの行に止まる')
  s:stop()
end)

case('操作説明はいつも一番下にあり、状態で変わる', function()
  local s = S.start({ cols = 90, rows = 14 })
  local rows = s.rows
  local scr = s:screen()
  t.ok(scr[rows - 1]:find('書いている', 1, true), 'インサート: 下から2行目（メッセージ欄の上）')
  s:keys('<Esc>')
  scr = s:screen()
  t.ok(scr[rows - 1]:find('gj 今日', 1, true), 'ノーマル')
  s:keys('v')
  scr = s:screen()
  t.ok(scr[rows - 1]:find('y コピー', 1, true), 'ビジュアル')
  s:keys('<Esc>')
  s:stop()
end)

case('操作説明は狭い画面では項目ごと省き、途中で切らない', function()
  local s = S.start({ cols = 40, rows = 10 })
  s:keys('<Esc>')
  local l = s:screen()[s.rows - 1]
  t.ok(vim.fn.strdisplaywidth(vim.trim(l)) < 40, '幅に収まる')
  t.ok(vim.trim(l):match('区切り$') or vim.trim(l):match('今日$') or vim.trim(l):match('小区切り$'), '項目の途中で切れていない: ' .. l)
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

t.finish('ui')
