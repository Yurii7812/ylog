-- リンクからリンクへ移る（Tab / Shift+Tab）と、カーソルの乗ったリンクを目立たせる。
-- 移る先（止まる所）:
--   本文のリンク・reply/tag の行（ファイルにあるもの）
--   画面だけにあるもの（上へ・バックリンク）。カーソルは置けないので、その行を「選んだ」状態にして色で示す
local rel = require('tsuzuri.core.rel')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('tsuzuri.focus')

-- 画面だけにある止まる所。render が作る: virtual[buf] = { {row=0始まりの行, index=何番目, label, open=function} }
M.virtual = {}
-- 選んでいる画面だけの所: focus[buf] = virtual の何番目
M.focus = {}

--- このバッファの止まる所を、上から順に
local function stops(buf)
  local out = {}
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local rows = {}
  for i, line in ipairs(lines) do
    local r = rel.parse_line(line)
    if r then
      out[#out + 1] = { row = i - 1, col = line:find('[', 1, true), order = 0 }
    else
      for _, l in ipairs(rel.links_in(line)) do
        out[#out + 1] = { row = i - 1, col = l.text_s - 1, order = 0 }
      end
    end
    rows[i] = true
  end
  for vi, v in ipairs(M.virtual[buf] or {}) do
    out[#out + 1] = { row = v.row, col = math.huge, order = vi, virtual = vi }
  end
  table.sort(out, function(a, b)
    if a.row ~= b.row then return a.row < b.row end
    if (a.virtual ~= nil) ~= (b.virtual ~= nil) then return b.virtual ~= nil end
    if a.virtual then return a.order < b.order end
    return a.col < b.col
  end)
  return out
end

local moving = false
local function go_to(buf, st)
  moving = true
  if st.virtual then
    M.focus[buf] = st.virtual
    api.nvim_win_set_cursor(0, { st.row + 1, 0 })
  else
    M.focus[buf] = nil
    api.nvim_win_set_cursor(0, { st.row + 1, st.col })
  end
  require('tsuzuri.nvim.render').render(buf)
  M.highlight(buf)
  vim.schedule(function() moving = false end)
end

--- d = 1 で次、-1 で前
function M.jump(d)
  local buf = api.nvim_get_current_buf()
  local list = stops(buf)
  if #list == 0 then return end
  local cur = api.nvim_win_get_cursor(0)
  local row, col = cur[1] - 1, cur[2]
  local fv = M.focus[buf]
  -- 今いる所の位置（画面だけの所を選んでいれば、その所）
  local function before(st) -- st が今の位置より前か
    if fv then
      local mine = { row = row, virtual = fv, order = fv, col = math.huge }
      if st.row ~= mine.row then return st.row < mine.row end
      if not st.virtual then return true end
      return st.order < mine.order
    end
    if st.row ~= row then return st.row < row end
    return not st.virtual and st.col <= col
  end
  local function after(st)
    if fv then
      if st.row ~= row then return st.row > row end
      return st.virtual and st.order > fv
    end
    if st.row ~= row then return st.row > row end
    return st.virtual or st.col > col
  end
  if d > 0 then
    for _, st in ipairs(list) do if after(st) then return go_to(buf, st) end end
    return go_to(buf, list[1])
  else
    for i = #list, 1, -1 do
      local st = list[i]
      if before(st) and not (not fv and st.row == row and not st.virtual and st.col == col) then
        return go_to(buf, st)
      end
    end
    return go_to(buf, list[#list])
  end
end

--- Enter: 選んでいる画面だけの所を開く。無ければ false
function M.open_focus()
  local buf = api.nvim_get_current_buf()
  local fv = M.focus[buf]
  if not fv then return false end
  local v = (M.virtual[buf] or {})[fv]
  if not v then return false end
  M.focus[buf] = nil
  v.open()
  return true
end

--- カーソルの乗ったリンクの名前に色（背景）を付ける。ほかのリンクの名前は本文と同じ色のまま
function M.highlight(buf)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if M.focus[buf] then return end -- 画面だけの所は render が色を付ける
  local cur = api.nvim_win_get_cursor(0)
  local line = api.nvim_get_current_line()
  local col = cur[2] + 1
  local r = rel.parse_line(line)
  if r then
    local s = line:find('[', 1, true)
    api.nvim_buf_set_extmark(buf, ns, cur[1] - 1, s, { end_col = s + #r.text, hl_group = 'TsuzuriFocus', priority = 200 })
    return
  end
  for _, l in ipairs(rel.links_in(line)) do
    if col >= l.s and col <= l.e then
      api.nvim_buf_set_extmark(buf, ns, cur[1] - 1, l.text_s - 1, { end_col = l.text_e, hl_group = 'TsuzuriFocus', priority = 200 })
    end
  end
end

--- カーソルが自分で動いたら、画面だけの所の選択をやめる
function M.on_cursor_moved(buf)
  if not moving and M.focus[buf] then
    M.focus[buf] = nil
    require('tsuzuri.nvim.render').render(buf)
  end
  M.highlight(buf)
end

return M
