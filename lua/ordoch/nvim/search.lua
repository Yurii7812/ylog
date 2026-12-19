-- gs: 検索（仕様書 13。利用者「gs は普通に検索。でも複雑すぎないシンプルなものに」）
--
--   左: 検索結果（1件1行・下から積む・良いものほど下の入力欄の近く）＋ 一番下に入力欄
--   右: 選んだ結果のノート（普通のノートの画面そのもの。当たった語に色）
--
-- 入力モード: 文字は検索語 / ↑↓ 選ぶ / Enter 開く / Tab か Esc で操作モードへ
-- 操作モード: 文字はコマンド・数字はフィルター（1 全部⇔このノート・2 グループ・3 題・4 本文）/ j/k 選ぶ / Tab で入力モードへ
-- 一覧:    j/k 選ぶ / Enter 開く / l リンク / r リプライ / R 今日にリプライ / → 本文へ / i 入力欄 / q 終わる（Esc では閉じない）
-- 本文（右）: 普通に動いて、gl / gr / gR でその場所をリンク・リプライの相手にする / Esc 一覧へ
--
-- 新しいタブの中に作るので、閉じると gs を開いた元の場所にそのまま戻る（元の窓の移動の履歴も汚さない）。
local Index = require('ordoch.core.index')
local store = require('ordoch.nvim.store')
local icons = require('ordoch.nvim.icons')
local help = require('ordoch.nvim.help')
local i18n = require('ordoch.nvim.i18n')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.search')

-- 今の検索（1つだけ）
local S
local detach_right, to_input, to_right

local function valid(w) return w and api.nvim_win_is_valid(w) end

--- 結果の1行。名前のあるものは「## 名前」、名前のないものは「##  本文の冒頭」（記号の後ろに空白2つ）
local function row_text(it)
  local n, u = it.note, it.unit
  if it.kind == 'group' then
    return icons.char('group') .. ' ' .. store.index:group_label(n.file), nil, #icons.char('group') + 1
  end
  local mark = string.rep('#', u.level)
  local label, prefix
  if u.level == 1 then
    label, prefix = n.title, mark .. ' '
  elseif u.name then
    label, prefix = u.name, mark .. ' '
  else
    label, prefix = Index.label(n, u), mark .. '  '
  end
  local date = n.date and n.date:sub(6):gsub('%-', '/') or nil
  return prefix .. label, date, #prefix
end

--- 一覧を描く
local function draw()
  if not S then return end
  local width = api.nvim_win_get_width(S.list)
  local height = api.nvim_win_get_height(S.list)
  local lines, rows = {}, {}
  -- 下から積む: 良いもの（1番目）が一番下。
  -- 窓に入らないほど多いときは、選んでいる所が見えるように一部だけ出し、上下に「あと N 件」を出す
  -- （全部の結果は S.items にある。↑↓・PageUp/PageDown で全部見られる）
  local n = #S.items
  local room_rows = math.max(height, 1)
  local lo, hi = 1, n
  local more_above, more_below = 0, 0
  if n > room_rows then
    S.off = S.off or 0
    local cap = math.max(room_rows - 2, 1)
    if S.sel - 1 < S.off then S.off = S.sel - 1 end
    if S.sel > S.off + cap then S.off = S.sel - cap end
    S.off = math.max(0, math.min(S.off, n - cap))
    lo, hi = S.off + 1, math.min(S.off + cap, n)
    more_above, more_below = n - hi, lo - 1
  else
    S.off = 0
  end
  local pad = math.max(room_rows - (hi - lo + 1) - (more_above > 0 and 1 or 0) - (more_below > 0 and 1 or 0), 0)
  for _ = 1, pad do lines[#lines + 1] = '' end
  local info = {}
  if more_above > 0 then
    lines[#lines + 1] = i18n.t('↑ あと') .. ' ' .. more_above .. ' ' .. i18n.t('件')
    info[#lines] = true
  end
  local deco = {}
  for i = hi, lo, -1 do
    local it = S.items[i]
    local text, date, plen = row_text(it)
    local right = date and ('  ' .. date) or ''
    -- 折り返さない。長ければ切って、日付は右端に
    local room = width - 1 - vim.fn.strdisplaywidth(right)
    if vim.fn.strdisplaywidth(text) > room then
      text = vim.fn.strcharpart(text, 0, math.max(room - 1, 1))
      while vim.fn.strdisplaywidth(text) > room - 1 do text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1) end
      text = text .. '…'
    end
    local gap = math.max(room - vim.fn.strdisplaywidth(text), 0)
    lines[#lines + 1] = text .. string.rep(' ', gap) .. right
    rows[#lines] = i
    deco[#lines] = { it = it, plen = plen, text = text, right = right }
  end
  if more_below > 0 then
    lines[#lines + 1] = i18n.t('↓ あと') .. ' ' .. more_below .. ' ' .. i18n.t('件')
    info[#lines] = true
  end
  S.rows = rows
  -- 結果は結果だけの別のバッファ。入力欄（別のバッファ）には触らない
  vim.bo[S.buf].modifiable = true
  api.nvim_buf_set_lines(S.buf, 0, -1, false, lines)
  vim.bo[S.buf].modifiable = false
  api.nvim_buf_clear_namespace(S.buf, ns, 0, -1)
  for row in pairs(info) do
    api.nvim_buf_set_extmark(S.buf, ns, row - 1, 0, { end_col = #lines[row], hl_group = 'OrdochHelp' })
  end
  local words = S.words or {}
  for row, d in pairs(deco) do
    local r0 = row - 1
    local line = lines[row]
    local it = d.it
    if it.kind == 'group' then
      api.nvim_buf_set_extmark(S.buf, ns, r0, 0, { end_col = #icons.char('group'), hl_group = icons.hl('group') })
    else
      local lvl = it.unit.level
      api.nvim_buf_set_extmark(S.buf, ns, r0, 0, { end_col = lvl, hl_group = 'OrdochMark' .. lvl })
    end
    if d.right ~= '' then
      api.nvim_buf_set_extmark(S.buf, ns, r0, #line - #d.right, { end_col = #line, hl_group = 'OrdochHelp' })
    end
    -- 名前に当たった所だけ色（本文だけに当たったものは名前に色を付けない）
    if it.title_hit or it.kind == 'group' then
      local low = d.text:lower()
      for _, w in ipairs(words) do
        local from = d.plen + 1
        while true do
          local s, e = low:find(w, from, true)
          if not s then break end
          api.nvim_buf_set_extmark(S.buf, ns, r0, s - 1, { end_col = e, hl_group = 'Search' })
          from = e + 1
        end
      end
    end
    if rows[row] == S.sel then
      api.nvim_buf_set_extmark(S.buf, ns, r0, 0, { line_hl_group = 'OrdochFocus', priority = 10 })
    end
  end
  -- 一番下が見えるように
  api.nvim_win_set_cursor(S.list, { #lines, 0 })
  api.nvim_win_call(S.list, function() vim.cmd('normal! zb') end)
  M.draw_filters()
end

--- フィルター（検索欄の上に1行・いつも出す）。操作モードで数字キーを押すと即、切り替わる
function M.draw_filters()
  if not S or not S.fbuf or not api.nvim_buf_is_valid(S.fbuf) then return end
  local f = S.f
  local function mark(on) return on and '●' or '○' end
  local t = i18n.t
  local parts = {
    '1 ' .. t(f.scope == 'note' and 'このノート' or '全部'),
    '2 ' .. t('グループ') .. mark(f.groups),
    '3 ' .. t('題') .. mark(f.titles),
    '4 ' .. t('本文') .. mark(f.body),
  }
  local line = table.concat(parts, '  ')
  vim.bo[S.fbuf].modifiable = true
  api.nvim_buf_set_lines(S.fbuf, 0, -1, false, { line })
  vim.bo[S.fbuf].modifiable = false
  api.nvim_buf_clear_namespace(S.fbuf, ns, 0, -1)
  -- 件数は入力欄の右（入力欄のバッファは書き換えず、飾りだけ）
  api.nvim_buf_clear_namespace(S.ibuf, ns, 0, -1)
  api.nvim_buf_set_extmark(S.ibuf, ns, 0, 0, { virt_text = { { #S.items .. ' ' .. t('件'), 'OrdochHelp' } }, virt_text_pos = 'right_align' })
  local col = 0
  for i, p in ipairs(parts) do
    local on = (i == 1 and f.scope == 'note') or (i == 2 and f.groups) or (i == 3 and f.titles) or (i == 4 and f.body)
    api.nvim_buf_set_extmark(S.fbuf, ns, 0, col, { end_col = col + #p, hl_group = on and 'OrdochFocus' or 'OrdochHelp' })
    col = col + #p + 2
  end
end

local function current() return S and S.items[S.sel] end

--- 日記の当たりの行（本文に当たったなら、当たった行。見出しに当たったなら見出しの行）
local function diary_hit_line(it)
  local line = it.unit.line or it.unit.first or 1
  if S and S.words and #S.words > 0 and not it.title_hit then
    local lines = store.read(it.note.file) or {}
    local found
    for _, w in ipairs(S.words) do
      for i = it.unit.first, it.unit.stop or it.unit.first do
        if (lines[i] or ''):lower():find(w, 1, true) then found = math.min(found or math.huge, i); break end
      end
    end
    if found then line = found end
  end
  return line
end

--- 右に選んだ結果を見せる
local function preview()
  local it = current()
  if not valid(S.right) then return end
  if not it then
    -- 結果が無ければ元のノート
    if api.nvim_buf_is_valid(S.origin_buf) then api.nvim_win_set_buf(S.right, S.origin_buf) end
    api.nvim_win_call(S.right, function() vim.fn.clearmatches() end)
    return
  end
  detach_right()
  api.nvim_win_call(S.right, function()
    if it.kind == 'group' then
      require('ordoch.nvim.views').open_group(it.note.file, { preview = true })
    elseif it.note.kind == 'diary' then
      -- 日記は、その日だけでなく、日記の全部が続いた画面（gj と同じ）のその場所を出す
      local line = diary_hit_line(it)
      local ok = require('ordoch.nvim.go').show_diary(it.note.file, line, false)
      if ok then vim.cmd('normal! zz') end
    else
      -- 同じノートなら開き直さない（:edit はファイルを読み直してしまう）
      local path = store.path(it.note.file)
      if api.nvim_buf_get_name(0) ~= path then
        vim.cmd('keepjumps keepalt edit ' .. vim.fn.fnameescape(path))
      end
      local line = it.unit.line or it.unit.first or 1
      -- 本文に当たったなら、当たった行へ
      if S.words and #S.words > 0 and not it.title_hit then
        local lines = api.nvim_buf_get_lines(0, it.unit.first - 1, it.unit.stop, false)
        local found
        for _, w in ipairs(S.words) do
          for i, l in ipairs(lines) do
            if l:lower():find(w, 1, true) then found = math.min(found or math.huge, i); break end
          end
        end
        if found then line = it.unit.first + found - 1 end
      end
      pcall(require('ordoch.nvim.render').render, api.nvim_get_current_buf())
      pcall(api.nvim_win_set_cursor, 0, { line, 0 })
      vim.cmd('normal! zz')
    end
    -- 当たった語に色
    vim.fn.clearmatches()
    for _, w in ipairs(S.words or {}) do
      pcall(vim.fn.matchadd, 'Search', '\\c\\V' .. vim.fn.escape(w, '\\'))
    end
  end)
  -- 右で開いたバッファの操作説明が出ないように、一覧の操作説明に戻す
  help.update()
end

local function refresh()
  local idx = store.refresh()
  local opts = {}
  if S.f.scope == 'note' or S.query:match('^%s*$') then opts.file = S.origin_file end
  opts.groups, opts.titles, opts.body = S.f.groups, S.f.titles, S.f.body
  S.items, S.words = idx:search(S.query, opts)
  S.sel = 1
  S.off = 0
  -- 検索語が空（アウトライン）なら、今いる単位を選んでおく
  if S.query:match('^%s*$') and S.origin_line then
    for i, it in ipairs(S.items) do
      local u = it.unit
      if S.origin_line >= (u.first or 1) and S.origin_line <= (u.stop or u.first or 1) then S.sel = i end
    end
  end
  draw()
  preview()
end

local function move(d)
  if #S.items == 0 then return end
  S.sel = math.max(1, math.min(#S.items, S.sel + d))
  draw()
  preview()
end

local function page(d)
  local h = valid(S.list) and api.nvim_win_get_height(S.list) or 10
  move(d * math.max(h - 3, 1))
end

--- 閉じて、元の窓に戻る。then_fn は元の窓で動かすもの
function M.close(then_fn)
  if not S then return end
  detach_right()
  local s = S
  S = nil
  help.pop()
  vim.cmd('stopinsert')
  -- 右の窓の色を消す
  if valid(s.right) then api.nvim_win_call(s.right, function() vim.fn.clearmatches() end) end
  if api.nvim_tabpage_is_valid(s.tab) then
    if #api.nvim_list_tabpages() > 1 then
      api.nvim_set_current_tabpage(s.tab)
      vim.cmd('tabclose')
    end
  end
  if valid(s.origin_win) then api.nvim_set_current_win(s.origin_win) end
  if api.nvim_buf_is_valid(s.buf) then pcall(api.nvim_buf_delete, s.buf, { force = true }) end
  if then_fn then vim.schedule(then_fn) end
end

--- Enter: 選んだものを元の窓で開く
local function open_selected()
  local it = current()
  if not it then return end
  -- 検索語が空（このノートのアウトライン）・このノートの中の当たり: 元の窓のまま、その所へ
  if S.goto_line and it.kind ~= 'group' and it.note.file == S.origin_file then
    local s = S
    return M.close(function()
      vim.cmd("normal! m'")
      s.goto_line(it.unit.line or it.unit.first)
    end)
  end
  local hit_line = it.kind ~= 'group' and it.note.kind == 'diary' and diary_hit_line(it) or nil
  M.close(function()
    if it.kind == 'group' then
      require('ordoch.nvim.views').open_group(it.note.file)
    elseif hit_line then
      vim.cmd("normal! m'")
      -- 日記は、その日だけの画面ではなく、日記の全部が続いた画面（gj と同じ）で開く。
      -- go で選んでから gs で探して移動しても、そのまま r / l などができる
      if not require('ordoch.nvim.go').show_diary(it.note.file, hit_line, false) then
        require('ordoch.nvim.ops').open_line(it.note.file, hit_line)
      end
      require('ordoch.nvim.nav').show_cursor()
      vim.cmd('normal! zz')
    else
      require('ordoch.nvim.ops').open_line(it.note.file, it.unit.line or it.unit.first)
    end
  end)
end

--- l / r / R を、h（索引の当たり）を相手にして、元の場所で行う
local function act(kind, h)
  if not h then return end
  local s = S
  M.close(function()
    local ops = require('ordoch.nvim.ops')
    if kind == 'link' then
      if api.nvim_buf_is_valid(s.origin_buf) then
        ops.insert_link(s.origin_buf, s.origin_win, s.origin_pos, h)
      end
    elseif kind == 'reply' then
      api.nvim_win_set_cursor(0, s.origin_pos)
      ops.reply_here(s.origin_buf, h)
    else
      ops.reply_today_to(h)
    end
  end)
end

--- gs の右の本文で go: 右の普通のノートの上で go（選択・基準・関係付け）。gs の右でなければ false
function M.right_go()
  if not S or api.nvim_get_current_win() ~= S.right then return false end
  local buf = api.nvim_get_current_buf()
  local go = require('ordoch.nvim.go')
  if go.state[buf] then return false end -- 日記（続いた画面）はそのまま go に入れる
  local file = store.file_of_buf(buf)
  if not file then return true end
  local peer = S.origin_buf
  if not (go.state[peer] and go.state[peer].active) then peer = nil end
  go.attach_note(buf, file, peer)
  M.refresh_help()
  return true
end

detach_right = function()
  if not S or not valid(S.right) then return end
  local b = api.nvim_win_get_buf(S.right)
  require('ordoch.nvim.go').detach_note(b)
end

--- Ctrl+G: 左右を行き来する
function M.switch_pane()
  if api.nvim_get_current_win() == S.right then
    to_input()
  else
    to_right()
  end
end

--- 入力欄へ（入力モード）
function to_input()
  api.nvim_set_current_win(S.input)
  api.nvim_win_set_cursor(S.input, { 1, #S.query })
  vim.cmd('startinsert!')
end

--- 入力欄のまま、操作モードへ（Neovim のノーマルに当たる。日本語入力は InsertLeave で英語に戻る）
local function to_ops()
  api.nvim_set_current_win(S.input)
  if api.nvim_get_mode().mode:sub(1, 1) == 'i' then vim.cmd('stopinsert') end
end

function to_right()
  if not valid(S.right) then return end
  vim.cmd('stopinsert')
  api.nvim_set_current_win(S.right)
end

local LIST_HELP = { '操作', '1-4 フィルター', 'j/k 選ぶ', 'Enter 開く', 'l リンク', 'r リプライ', 'R 今日にリプライ', '→ 本文へ', 'Tab 入力へ', 'q 終わる' }
local INPUT_HELP = { '入力', 'Enter 開く', '↑↓ 選ぶ', 'Tab 操作へ' }
--- 右の窓の操作説明: go に入っていれば go の説明（q で go を終われる）、そうでなければ gs の右の説明
function M.refresh_help()
  if not S or api.nvim_get_current_win() ~= S.right then return end
  local st = require('ordoch.nvim.go').state[api.nvim_get_current_buf()]
  if st and st.active then help.pop() else M.set_right_help() end
  vim.schedule(help.update)
end

local RIGHT_HELP = { 'go 選ぶ・つなぐ', 'Ctrl+G 一覧へ', 'Esc 一覧へ' }

local function set_help(items)
  help.pop()
  help.push(items)
end
function M.set_right_help() set_help(RIGHT_HELP) end

--- gs
function M.open()
  if S then return end
  local ops = require('ordoch.nvim.ops')
  ops.save_current()
  local origin_win = api.nvim_get_current_win()
  local origin_buf = api.nvim_get_current_buf()
  local pos = api.nvim_win_get_cursor(origin_win)
  S = {
    origin_win = origin_win, origin_buf = origin_buf,
    origin_pos = pos,
    origin_file = store.file_of_buf(origin_buf),
    origin_line = pos[1],
    query = '', f = { scope = 'all', groups = false, titles = false, body = true }, sel = 1, items = {},
    goto_line = function(l)
      if valid(origin_win) then pcall(api.nvim_win_set_cursor, origin_win, { l, 0 }) end
    end,
  }
  -- go の中: 今の日のノートを相手にし、行は go の画面の行に直す
  local go = require('ordoch.nvim.go')
  if go.state[origin_buf] then
    local file, fline = go.file_pos(origin_buf, pos[1])
    S.origin_file, S.origin_line = file, fline
    S.goto_line = function(l)
      local row = go.buf_line(origin_buf, file, l)
      if row and valid(origin_win) then pcall(api.nvim_win_set_cursor, origin_win, { row, 0 }) end
    end
  end
  -- 新しいタブ: 右は今のノート、左に一覧
  vim.cmd('tab split')
  S.tab = api.nvim_get_current_tabpage()
  S.right = api.nvim_get_current_win()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  S.buf = buf
  local LIST = LIST_HELP
  local width = math.max(38, math.floor(vim.o.columns * 0.42))
  vim.cmd('topleft vertical ' .. width .. 'split')
  S.list = api.nvim_get_current_win()
  api.nvim_win_set_buf(S.list, buf)
  vim.bo[buf].modifiable = false
  local function plain(w)
    local wo = vim.wo[w]
    wo.wrap = false; wo.number = false; wo.relativenumber = false; wo.cursorline = false
    wo.signcolumn = 'no'; wo.foldcolumn = '0'; wo.list = false; wo.winfixwidth = true
  end
  plain(S.list)
  local full = api.nvim_win_get_height(S.list)
  -- 結果（上）・フィルター（1行）・入力欄（1行）は、それぞれ別のバッファ。入力欄は結果の更新で書き換わらない
  local function small(from)
    api.nvim_set_current_win(from)
    vim.cmd('belowright 1split')
    local w = api.nvim_get_current_win()
    local b = api.nvim_create_buf(false, true)
    vim.bo[b].buftype = 'nofile'
    vim.bo[b].bufhidden = 'wipe'
    api.nvim_win_set_buf(w, b)
    plain(w)
    vim.wo[w].winfixheight = true
    return w, b
  end
  S.fwin, S.fbuf = small(S.list)
  S.input, S.ibuf = small(S.fwin)
  api.nvim_win_set_height(S.fwin, 1)
  api.nvim_win_set_height(S.input, 1)
  api.nvim_win_set_height(S.list, math.max(full - 2, 1))
  vim.bo[S.fbuf].modifiable = false
  vim.b[buf].ordoch_help = { n = LIST, i = INPUT_HELP }
  vim.b[S.ibuf].ordoch_help = { n = LIST, i = INPUT_HELP }

  local o = { buffer = S.ibuf, nowait = true }
  local map = vim.keymap.set
  -- 入力モード（Neovim のインサート）: 文字は検索語・数字は数字・上下は結果を動く・Tab で操作モードへ
  map('i', '<CR>', open_selected, o)
  map('i', '<Up>', function() move(1) end, o)
  map('i', '<Down>', function() move(-1) end, o)
  map('i', '<C-p>', function() move(1) end, o)
  map('i', '<C-n>', function() move(-1) end, o)
  map('i', '<Tab>', to_ops, o)
  map('i', '<Esc>', to_ops, o)
  map('i', '<C-c>', function() M.close() end, o)
  map({ 'n', 'i' }, '<PageUp>', function() page(1) end, o)
  map({ 'n', 'i' }, '<PageDown>', function() page(-1) end, o)
  map({ 'n', 'i' }, '<C-x>', function() M.close() end, o)
  -- 操作モード（Neovim のノーマル）: 文字はコマンド・数字はフィルター・上下は結果を動く・Tab で入力モードへ
  local function filter(n)
    local f = S.f
    if n == 1 then f.scope = f.scope == 'all' and 'note' or 'all'
    elseif n == 2 then f.groups = not f.groups
    elseif n == 3 then f.titles = not f.titles
    else f.body = not f.body end
    refresh()
  end
  for n = 1, 4 do map('n', tostring(n), function() filter(n) end, o) end
  map('n', 'k', function() move(1) end, o)
  map('n', 'j', function() move(-1) end, o)
  map('n', '<Up>', function() move(1) end, o)
  map('n', '<Down>', function() move(-1) end, o)
  map('n', '<C-u>', function() page(1) end, o)
  map('n', '<C-d>', function() page(-1) end, o)
  map('n', 'gg', function() move(#S.items) end, o)
  map('n', 'G', function() move(-#S.items) end, o)
  map('n', '<CR>', open_selected, o)
  map('n', 'l', function() act('link', current()) end, o)
  map('n', 'r', function() act('reply', current()) end, o)
  map('n', 'R', function() act('reply_today', current()) end, o)
  map('n', '<Right>', to_right, o)
  map('n', '<Tab>', to_input, o)
  map('n', 'i', to_input, o)
  map('n', 'a', to_input, o)
  map('n', '<Esc>', function() end, o)
  map('n', 'q', function() M.close() end, o)

  local g = api.nvim_create_augroup('ordoch.search', { clear = true })
  -- 入力欄の文字が変わったら検索する（入力欄の文字は、検索の結果の描き直しで変わらない）
  api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, { group = g, buffer = S.ibuf, callback = function()
    if not S then return end
    local q = (api.nvim_buf_get_lines(S.ibuf, 0, 1, false)[1] or '')
    if q ~= S.query then S.query = q; refresh() end
  end })
  api.nvim_create_autocmd('WinEnter', { group = g, callback = function()
    if not S then return true end
    local w = api.nvim_get_current_win()
    if w == S.right then
      require('ordoch.nvim.nav').show_cursor()
      M.refresh_help()
    elseif w == S.input then
      set_help(api.nvim_get_mode().mode:sub(1, 1) == 'i' and INPUT_HELP or LIST)
    elseif w == S.list or w == S.fwin then
      to_ops()
    end
  end })
  api.nvim_create_autocmd('ModeChanged', { group = g, callback = function()
    if S and api.nvim_get_current_win() == S.input then
      set_help(api.nvim_get_mode().mode:sub(1, 1) == 'i' and INPUT_HELP or LIST)
    end
  end })
  -- タブを閉じられたら片付ける
  api.nvim_create_autocmd('TabClosed', { group = g, callback = function()
    if S and not api.nvim_tabpage_is_valid(S.tab) then
      local s = S
      S = nil
      help.pop()
          if valid(s.origin_win) then api.nvim_set_current_win(s.origin_win) end
    end
  end })

  help.push(INPUT_HELP)
  refresh()
  to_input()
end

--- 右の本文で Esc: 一覧へ戻る。gs の右でなければ false
function M.escape()
  if not S or api.nvim_get_current_win() ~= S.right then return false end
  to_ops()
  return true
end

function M.active() return S ~= nil end

--- Ctrl+X（右の本文）: go が内側なら go を終え、そうでなければ gs を閉じる
function M.exit_right()
  if not S then return false end
  M.close()
  return true
end

return M
