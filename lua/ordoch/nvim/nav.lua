-- リンクからリンクへ移る（Tab / Shift+Tab）。
-- Tab で選んだリンクは「文字を選んだ」見た目にして、その間はカーソルを消す（利用者の要望 2026-12-15）。
-- ほかのキーでカーソルが動いたら、選んだ状態をやめてカーソルを戻す。
-- 止まる所:
--   本文のリンク・reply/tag の行（ファイルにあるもの）
--   画面だけにあるもの（上へ・バックリンク）
local rel = require('ordoch.core.rel')
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.focus')
M.ns = ns

-- 画面だけにある止まる所。render が作る: virtual[buf] = { {row=0始まりの行, label, open=function} }
M.virtual = {}
-- 選んでいる所: sel[buf] = { virtual = 何番目, row } か { row, col, e }（本文のリンク）
M.sel = {}

---------------------------------------------------------------------------
-- カーソルを消す・戻す
---------------------------------------------------------------------------
local saved_guicursor
function M.hide_cursor()
  if saved_guicursor then return end
  saved_guicursor = vim.o.guicursor
  vim.o.guicursor = 'a:OrdochHiddenCursor'
end
function M.show_cursor()
  if not saved_guicursor then return end
  vim.o.guicursor = saved_guicursor
  saved_guicursor = nil
end

---------------------------------------------------------------------------
-- 止まる所
---------------------------------------------------------------------------
local function real_stops(buf)
  local links = require('ordoch.nvim.links')
  links.hide(buf, true)
  local out = {}
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, m in ipairs(links.list(buf)) do
    if m.d.whole then
      out[#out + 1] = { row = m.row, col = 0, e = #(lines[m.row + 1] or ''), link = m }
    else
      out[#out + 1] = { row = m.row, col = m.col, e = m.end_col, link = m }
    end
  end
  return out
end

--- 上から順の全部の止まる所。画面だけの所は、その行の後ろ（下に出るので）
local function stops(buf)
  local out = real_stops(buf)
  for vi, v in ipairs(M.virtual[buf] or {}) do
    out[#out + 1] = { row = v.row, col = math.huge, virtual = vi }
  end
  table.sort(out, function(a, b)
    if a.row ~= b.row then return a.row < b.row end
    if a.col ~= b.col then return a.col < b.col end
    return (a.virtual or 0) < (b.virtual or 0)
  end)
  return out
end

local function same(a, b)
  if not a or not b then return false end
  if a.virtual or b.virtual then return a.virtual == b.virtual end
  return a.row == b.row and a.col == b.col
end

local moving = false
local function select(buf, st)
  moving = true
  M.sel[buf] = st
  if st.virtual then
    api.nvim_win_set_cursor(0, { st.row + 1, 0 })
  else
    api.nvim_win_set_cursor(0, { st.row + 1, st.col })
  end
  M.paint(buf)
  vim.schedule(function() moving = false end)
end

--- d = 1 で次、-1 で前
function M.jump(d)
  local buf = api.nvim_get_current_buf()
  local list = stops(buf)
  if #list == 0 then return end
  local cur = M.sel[buf]
  local idx
  if cur then
    for i, st in ipairs(list) do if same(st, cur) then idx = i end end
  end
  if not idx then
    -- 選んでいなければ、カーソルの位置から数える
    local c = api.nvim_win_get_cursor(0)
    local row, col = c[1] - 1, c[2]
    if d > 0 then
      for _, st in ipairs(list) do
        if st.row > row or (st.row == row and st.col > col) then return select(buf, st) end
      end
      return -- 一番下まで行ったら、そこで止まる
    else
      for i = #list, 1, -1 do
        local st = list[i]
        if st.row < row or (st.row == row and st.col < col and not st.virtual) then return select(buf, st) end
      end
      return -- 一番上まで行ったら、そこで止まる
    end
  end
  local n = idx + d
  if n < 1 or n > #list then return end -- 端で止まる（回り込まない）
  select(buf, list[n])
end

--- Enter: 選んでいる画面だけの所を開く。無ければ false（本文のリンクは ops.follow が開く）
function M.open_focus()
  local buf = api.nvim_get_current_buf()
  local st = M.sel[buf]
  if not st or not st.virtual then return false end
  local v = (M.virtual[buf] or {})[st.virtual]
  if not v then return false end
  M.clear(buf)
  v.open()
  return true
end

--- 選んだ見た目を描く（本文のリンクはここ、画面だけの所は render が描く）
function M.paint(buf)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local st = M.sel[buf]
  if st then
    M.hide_cursor()
    if not st.virtual then
      pcall(api.nvim_buf_set_extmark, buf, ns, st.row, st.col, { end_col = st.e, hl_group = 'OrdochFocus', priority = 200 })
    end
  else
    M.show_cursor()
  end
  require('ordoch.nvim.render').render(buf)
end

function M.clear(buf)
  if M.sel[buf] then
    M.sel[buf] = nil
    M.paint(buf)
  end
  M.show_cursor()
end

--- カーソルが Tab 以外で動いたら、選んだ状態をやめる
function M.on_cursor_moved(buf)
  if moving then return end
  if M.sel[buf] then M.clear(buf) end
end

--- ] / [: 次・前の見出し（# ・## ・###）へ。アウトラインの順に動く（コードの中の # は数えない）
--- 行 rows（昇順）の中で、カーソルの前後の行へ。端で止まる（回り込まない）
local function jump_rows(rows, d, msg)
  table.sort(rows)
  local cur = api.nvim_win_get_cursor(0)[1]
  local target
  if d > 0 then
    for _, l in ipairs(rows) do if l > cur then target = l; break end end
  else
    for i = #rows, 1, -1 do if rows[i] < cur then target = rows[i]; break end end
  end
  if not target then
    api.nvim_echo({ { d > 0 and (msg .. '一番下です') or (msg .. '一番上です'), 'OrdochHelp' } }, false, {})
    return
  end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { target, 0 })
end

--- { }: 前後の「未所属」のブロック（タグ行が1つも無いもの）へ。端で止まる。
--- reply: だけ付いていて tag: の無いものも含む。gx で外したもの（tag: -）は含めない
function M.ungrouped(d)
  local buf = api.nvim_get_current_buf()
  local lines = require('ordoch.nvim.links').reveal(buf)
  local doc = require('ordoch.core.parse').parse(lines)
  local rows = {}
  for l, h in pairs(doc.headings) do
    if h.level == 2 then
      local tagged, j = false, l + 1
      while lines[j] and (lines[j]:match('^tag:') or lines[j]:match('^reply:')) do
        if lines[j]:match('^tag:') then tagged = true end
        j = j + 1
      end
      if not tagged then rows[#rows + 1] = l end
    end
  end
  jump_rows(rows, d, '未所属は')
end

--- { }: グループの画面では 題・親・小グループ・リンク一覧の先頭、それ以外は未所属のブロック
function M.structural(d)
  local buf = api.nvim_get_current_buf()
  local rows = {}
  local views = require('ordoch.nvim.views')
  local vr = views.rows[buf]
  if vr then
    -- グループの画面: 題 → 親グループ → 小グループの先頭 → 所属しているブロックのリンクの先頭
    local title, parent, first_group, first_member
    for row, r in pairs(vr) do
      if r.selfgroup then title = row end
      if r.up and (not parent or row < parent) then parent = row end
      if r.group and not r.up and (not first_group or row < first_group) then first_group = row end
      if r.member and (not first_member or row < first_member) then first_member = row end
    end
    for _, r in ipairs({ title, parent, first_group, first_member }) do if r then rows[#rows + 1] = r end end
    local seen = {}
    local uniq = {}
    for _, r in ipairs(rows) do if not seen[r] then seen[r] = true; uniq[#uniq + 1] = r end end
    return jump_rows(uniq, d, '')
  end
  M.ungrouped(d)
end

--- グループ・Index・連なりの画面で、[ ] が動く行（開ける項目・見出し）
local function item_rows(buf)
  local rows = {}
  local vr = require('ordoch.nvim.views').rows[buf]
  if vr then
    for row, r in pairs(vr) do if r.group or r.member or r.up or r.action then rows[#rows + 1] = row end end
    return rows
  end
end
M.item_rows = item_rows

--- [ ] { } を、どの画面（ノート・日記・go・グループ・Index・連なり・gs の左右）でも同じに使えるようにする。
--- 画面（バッファ）に入るたび、その画面にだけ付ける（nowait のため、Neovim 標準の [x 系を待たない）
function M.setup_keys()
  local g = api.nvim_create_augroup('ordoch.navkeys', { clear = true })
  local function put(buf)
    if not api.nvim_buf_is_valid(buf) then return end
    local bt = vim.bo[buf].buftype
    if bt == 'terminal' or bt == 'prompt' or vim.b[buf].ordoch_navkeys then return end
    vim.b[buf].ordoch_navkeys = true
    local o = { buffer = buf, nowait = true }
    vim.keymap.set({ 'n', 'x' }, ']', function() M.heading(1) end, o)
    vim.keymap.set({ 'n', 'x' }, '[', function() M.heading(-1) end, o)
    vim.keymap.set('n', '}', function() M.structural(1) end, o)
    vim.keymap.set('n', '{', function() M.structural(-1) end, o)
  end
  api.nvim_create_autocmd({ 'BufEnter', 'BufWinEnter' }, { group = g, callback = function(a) put(a.buf) end })
  put(api.nvim_get_current_buf())
end

--- gb / gB の絞り込み中は、[ ] が次・前のチェックボックス（チェック付きの tag の行）へ動く
local function checkbox_rows(buf)
  local st = require('ordoch.nvim.go').state[buf]
  local want = st and require('ordoch.nvim.go').CHECK_MODES[st.mode]
  if want == nil then return nil end
  local rows = {}
  for i, l in ipairs(require('ordoch.nvim.links').reveal(buf)) do
    local r = rel.parse_line(l)
    if r and r.kind == 'tag' and r.check ~= nil and (want == 'any' or r.check == want) then rows[#rows + 1] = i end
  end
  return rows
end

function M.heading(d)
  local buf = api.nvim_get_current_buf()
  local boxes = checkbox_rows(buf)
  if boxes then return jump_rows(boxes, d, 'チェックボックスは') end
  local special = item_rows(buf)
  if special then return jump_rows(special, d, '') end
  if api.nvim_get_mode().mode:match('^[vV\22]') == nil then M.clear(buf) end
  local doc = require('ordoch.core.parse').parse(require('ordoch.nvim.links').reveal(buf))
  local rows, seen = {}, {}
  for l, h in pairs(doc.headings) do
    if h.level <= 3 then rows[#rows + 1] = l; seen[l] = true end
  end
  -- 日付（ノートの題。「# 」の行）にも行く。続いた画面の、2日目以降の日付も
  local fence = false
  for i, l in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if l:match('^%s*```') then fence = not fence end
    if not fence and l:match('^# ') and not seen[i] then rows[#rows + 1] = i; seen[i] = true end
  end
  table.sort(rows)
  -- 絞り込み（gm など）で隠れた行には行かない
  local okh, hidden = pcall(function() return require('ordoch.nvim.go').hidden_rows(buf) end)
  if okh and next(hidden) then
    local vis = {}
    for _, l in ipairs(rows) do if not hidden[l] then vis[#vis + 1] = l end end
    rows = vis
  end
  local cur = api.nvim_win_get_cursor(0)[1]
  local target
  if d > 0 then
    for _, l in ipairs(rows) do if l > cur then target = l; break end end
  else
    for i = #rows, 1, -1 do if rows[i] < cur then target = rows[i]; break end end
  end
  if not target then
    api.nvim_echo({ { d > 0 and '一番下の見出しです' or '一番上の見出しです', 'OrdochHelp' } }, false, {})
    return
  end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { target, 0 })
  -- 中身が見えるよう、見出しをなるべく画面の上に置く
  if api.nvim_get_mode().mode:match('^[vV\22]') == nil then pcall(vim.cmd, 'normal! zt') end
  -- どこへ来たか分かるように、何番目かを出す
  local n = 0
  for i, l in ipairs(rows) do if l == target then n = i end end
  local text = (api.nvim_buf_get_lines(0, target - 1, target, false)[1] or ''):gsub('^%s*#+%s*', '')
  if text == '' then
    -- 名前の無い見出し: 本文の冒頭 40 文字（ファイルには書かない）
    local body = {}
    local all = api.nvim_buf_get_lines(0, target, math.min(target + 30, api.nvim_buf_line_count(0)), false)
    for _, l in ipairs(all) do
      if l:match('^%s*#+%s') or l:match('^%s*#+$') then break end
      body[#body + 1] = l
    end
    text = require('ordoch.core.text').title(body, 40)
  end
  api.nvim_echo({ { ('見出し %d/%d  %s'):format(n, #rows, text), 'OrdochHelp' } }, false, {})
end

function M.focused_virtual(buf)
  local st = M.sel[buf]
  return st and st.virtual
end

return M
