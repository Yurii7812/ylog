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


-- 第3段階: タグ・グループ・リンク・リプライ -----------------------------------
local Y = { -- 昨日の日記
  ['20261214080000.md'] = { '---', 'diary: 2026-12-14', '---', '# 2026-12-14', '', '昨日のこと', '',
    '## 読書方法について', 'tag: [PKM](20261201000000.md)', '', '本を読むときは声に出す。', '', '##', '', '名前のないブロックの本文です。' },
  ['20261201000000.md'] = { '---', 'type: group', '---', '# PKM' },
}
local function today_file(s)
  for _, f in ipairs(s:files()) do
    local l = s:file(f)
    if l[2] == 'diary: ' .. today then return f, l end
  end
end

case('gt: 新しいグループを親/子で作ってタグを付ける・既存は選ぶだけ', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:type('言語化の話')
  s:keys('<C-k>')
  s:type('本文')
  s:keys('<Esc>gt', 400)
  t.ok(row_of(s, 'Enter 付ける'), '候補表示の操作説明')
  s:type('PKM/紙のPKM', 300)
  t.ok(row_of(s, '新しく作る'), '無いものは「新しく作る」')
  s:keys('<CR>', 600)
  local f, l = today_file(s)
  t.eq({ l[8], l[9] }, { '##', 'tag: [PKM/紙のPKM](' .. (s:files()[#s:files()]) .. ')' }, '## のすぐ下に tag の行')
  -- 作ったグループは PKM の下
  local g = s:file(s:files()[#s:files()])
  t.eq(g, { '---', 'type: group', '---', '# 紙のPKM', 'tag: [PKM](20261201000000.md)' }, 'グループのファイル')
  -- 画面ではアイコン＋パス（ファイル名は見えない）
  t.ok(not s:text():find('.md', 1, true), 'ファイル名は画面に出ない')
  t.ok(row_of(s, '\u{f02b} PKM/紙のPKM'), 'タグのアイコン＋パス')
  -- 既存のグループを選ぶ
  s:keys('gt', 400)
  s:type('PKM', 300)
  s:keys('<Down><CR>', 600)
  _, l = today_file(s)
  t.eq(l[10], 'tag: [PKM](20261201000000.md)', '2つ目のタグは後ろに（付けた順）: ' .. table.concat(l, ' / '))
  s:stop()
end)

case('gT: タグの編集で x で外す', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:keys('<Esc>:e $TSUZURI_VAULT/20261214080000.md<CR>', 400)
  s:keys('/本を読む<CR>')
  s:keys('gT', 400)
  t.ok(row_of(s, 'x 外す'), '操作説明')
  t.ok(row_of(s, '\u{f02b} PKM'), '今のタグが並ぶ')
  s:keys('x', 500)
  s:keys('<Esc>', 300)
  t.eq(s:file('20261214080000.md')[9], '', 'tag の行が消えた')
  s:stop()
end)

case('gl: リンクを入れる・名前のないブロックには名前が付く・Enter で開く', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:type('ここで ')
  s:keys('<Esc>gl', 400)
  s:type('名前のない', 300)
  s:keys('<CR>', 600)
  local _, l = today_file(s)
  t.eq(l[6], 'ここで [名前のないブロックの本文です。](20261214080000.md#名前のないブロックの本文です。)', 'リンクの形')
  t.eq(s:file('20261214080000.md')[13], '## 名前のないブロックの本文です。', 'リンク先に冒頭から名前が付いた')
  t.ok(row_of(s, 'ここで \u{f0c1} 名前のないブロックの本文です。'), '画面は「アイコン 名前」')
  s:keys('<CR>', 500)
  t.eq(s:eval('vim.fn.expand("%:t")'), '"20261214080000.md"', 'Enter でリンク先へ')
  t.eq(s:eval('vim.fn.line(".")'), '13', 'その見出しの行')
  t.ok(row_of(s, '\u{f090} '), 'リンク先にバックリンクが出る')
  s:keys('<C-o>', 400)
  t.ok(row_of(s, '# ' .. today), 'Ctrl+O で戻る')
  s:stop()
end)

case('gr: リプライを書き始める・タグを引き継ぐ・gT で外せる', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:type('前置き')
  s:keys('<Esc>gr', 400)
  s:type('読書方法', 300)
  s:keys('<CR>', 600)
  t.ok(row_of(s, '書いている'), 'インサートで書き始められる')
  s:type('リプライの本文')
  s:keys('<Esc>', 400)
  local _, l = today_file(s)
  t.eq({ unpack(l, 8, 12) }, { '##', 'reply: [読書方法について](20261214080000.md#読書方法について)',
    'tag: [PKM](20261201000000.md)', '', 'リプライの本文' }, 'リプライ・引き継いだタグ・本文')
  t.ok(row_of(s, '\u{f112} 読書方法について'), 'リプライのアイコン')
  s:keys('gT', 400)
  s:keys('x', 400)
  s:keys('<Esc>', 300)
  _, l = today_file(s)
  t.eq(l[10], '', '引き継いだタグを外せた')
  s:stop()
end)

case('gR: 読んでいる文章へのリプライを今日の日記の最後に', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:type('今日の前置き')
  s:keys('<Esc>:e $TSUZURI_VAULT/20261214080000.md<CR>', 400)
  s:keys('/本を読む<CR>')
  s:keys('gR', 600)
  s:type('思い出した')
  s:keys('<Esc>', 400)
  local _, l = today_file(s)
  t.eq({ unpack(l, 6) }, { '今日の前置き', '', '##', 'reply: [読書方法について](20261214080000.md#読書方法について)',
    'tag: [PKM](20261201000000.md)', '', '思い出した' }, '今日の最後にリプライのブロック')
  s:stop()
end)

case('名前を変えるとリンクが付いてくる・自分で付けた文字は残る', function()
  local files = vim.deepcopy(Y)
  files['20261215000000.md'] = { '# メモ', '', '[読書方法について](20261214080000.md#読書方法について) と [声に出す話](20261214080000.md#読書方法について)' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>:e $TSUZURI_VAULT/20261214080000.md<CR>', 400)
  s:keys('/^## 読書<CR>')
  s:keys('ga')
  s:keys('<C-u>', 100)
  s:type('## 音読について')
  s:keys('<Esc>', 600)
  t.eq(s:file('20261215000000.md')[3],
    '[音読について](20261214080000.md#音読について) と [声に出す話](20261214080000.md#音読について)', 'リンク先の名前の変更が届く')
  s:stop()
end)

case('グループの画面: 親・小グループ・文章（時間の順）・Index', function()
  local files = vim.deepcopy(Y)
  files['20261202000000.md'] = { '---', 'type: group', '---', '# 紙', 'tag: [PKM](20261201000000.md)' }
  files['20261203000000.md'] = { '---', 'type: group', '---', '# 哲学' }
  files['20261210000000.md'] = { '---', 'diary: 2026-12-10', '---', '# 2026-12-10', '', '## 古い話', 'tag: [PKM](20261201000000.md)', '', 'x' }
  local s = S.start({ cols = 80, rows = 20, files = files })
  s:keys('<Esc>gi', 500)
  local scr = s:screen()
  t.eq(vim.tbl_map(vim.trim, { scr[1], scr[3], scr[5], scr[6] }), { '# Index', '\u{f02d} 日記', '\u{f07b} PKM', '\u{f07b} 哲学' }, 'Index: 日記が上・グループは作った順')
  s:keys('jj<CR>', 500)
  scr = s:screen()
  t.eq(vim.trim(scr[1]), '# PKM', 'グループの題')
  t.eq(vim.trim(scr[2]), '\u{f148} Index', '親は Index')
  t.eq(vim.trim(scr[4]), '\u{f07b} 紙', '小グループ')
  t.ok(scr[6]:find('古い話', 1, true) and scr[7]:find('読書方法について', 1, true), '文章は元の日付の順（12/10 が 12/14 より上）')
  s:keys('6G<CR>', 500)
  t.ok(row_of(s, '# 2026-12-10'), '文章を開く')
  s:stop()
end)

case('チェック付きのグループ: gC で切り替え・Space で済み', function()
  local s = S.start({ cols = 80, rows = 20, files = Y })
  s:keys('<Esc>gi', 400)
  s:keys('5G<CR>', 400)
  s:keys('gC', 500)
  t.eq(s:file('20261201000000.md')[2], 'check: true', 'グループがチェック付きに')
  t.eq(s:file('20261214080000.md')[9], 'tag: [PKM](20261201000000.md) [ ]', '文章に「まだ」')
  s:keys('4G<Space>', 500)
  t.eq(s:file('20261214080000.md')[9], 'tag: [PKM](20261201000000.md) [x]', 'Space で済み')
  s:keys('gC', 400)
  t.ok(row_of(s, 'yes'), '済みがあると yes を聞く')
  s:type('no')
  s:keys('<CR>', 400)
  t.eq(s:file('20261201000000.md')[2], 'check: true', 'yes でなければ外さない')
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
  s:keys('<Esc>:e $TSUZURI_VAULT/a.md<CR>', 400)
  t.ok(row_of(s, '\u{f127} 消えた'), 'リンク切れのアイコン')
  t.eq(s:file('a.md')[3], '[消えた](zz.md#無い)', 'ファイルはそのまま')
  s:stop()
end)

t.finish('ui')
