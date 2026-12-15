-- gc: リプライの連なり（仕様書 16.4）。
-- カーソルの単位から、リプライでつながった文章だけを、日をまたいで時間の順につなげて見せる。
-- 分岐も全部たどる。循環しても同じものは1回だけ。
--   Enter 元の所へ / gR この文章に今日リプライ / gt（V で範囲も）まとめてタグ / BS 戻る
local Index = require('tsuzuri.core.index')
local rel = require('tsuzuri.core.rel')
local store = require('tsuzuri.nvim.store')
local icons = require('tsuzuri.nvim.icons')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('tsuzuri.thread')

local function key(n, u) return n.file .. '#' .. tostring(u.line or 0) end

--- start（{note, unit}）とリプライでつながった単位を全部。時間の順
function M.collect(idx, start)
  local seen, list = {}, {}
  local queue = { start }
  while #queue > 0 do
    local h = table.remove(queue, 1)
    local k = key(h.note, h.unit)
    if not seen[k] then
      seen[k] = true
      list[#list + 1] = h
      -- 上: この単位がリプライしている先
      for _, r in ipairs(h.unit.rels) do
        if r.kind == 'reply' then
          local n, u = idx:find_unit(r.file, r.anchor)
          if n and u then queue[#queue + 1] = { note = n, unit = u } end
        end
      end
      -- 下: この単位へのリプライ
      local anchor = h.unit.level > 1 and h.unit.name or nil
      if h.unit.level == 1 or anchor then
        for _, b in ipairs(idx:backlinks(h.note.file, anchor)) do
          if b.kind == 'reply' then queue[#queue + 1] = { note = b.note, unit = b.unit } end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local ka, kb = Index.time_key(a.note), Index.time_key(b.note)
    if ka ~= kb then return ka < kb end
    return (a.unit.first or 0) < (b.unit.first or 0)
  end)
  return list
end

--- gc
function M.open()
  local ops = require('tsuzuri.nvim.ops')
  local h = ops.hit_at_cursor()
  if not h then return end
  local idx = store.refresh()
  local list = M.collect(idx, h)
  local lines, owner, heads = {}, {}, {}
  for i, x in ipairs(list) do
    local n, u = x.note, x.unit
    local mark = string.rep('#', math.max(u.level, 2))
    local label = Index.label(n, u)
    local date = n.date and ('  ' .. n.date:sub(6):gsub('%-', '/')) or ''
    lines[#lines + 1] = mark .. ' ' .. label .. date
    owner[#lines] = x
    heads[#lines] = { mark = #mark, date = #date }
    local file_lines = store.read(n.file) or {}
    local body = {}
    for l = u.body_first, u.body_last do
      local t = file_lines[l]
      if t and not rel.parse_line(t) then body[#body + 1] = t end
    end
    while body[1] and not body[1]:match('%S') do table.remove(body, 1) end
    while body[#body] and not body[#body]:match('%S') do table.remove(body) end
    lines[#lines + 1] = ''
    owner[#lines] = x
    for _, t in ipairs(body) do lines[#lines + 1] = t; owner[#lines] = x end
    if i < #list then lines[#lines + 1] = ''; owner[#lines] = x end
  end
  local name = 'tsuzuri://thread'
  -- 終わった時に戻る所（連なりの中で開き直したときは、最初の所のまま）
  local cur_buf = api.nvim_get_current_buf()
  if api.nvim_buf_get_name(cur_buf) ~= vim.fn.fnamemodify(name, ':p') and not vim.b[cur_buf].tsuzuri_thread then
    M.origin = { buf = cur_buf, pos = api.nvim_win_get_cursor(0) }
  end
  vim.cmd("normal! m'")
  local buf = vim.fn.bufnr(name)
  if buf == -1 then
    buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_name(buf, name)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for row, hd in pairs(heads) do
    local lvl = hd.mark
    api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { end_col = lvl, hl_group = 'TsuzuriMark' .. math.min(lvl, 3) })
    if hd.date > 0 then
      local l = lines[row]
      api.nvim_buf_set_extmark(buf, ns, row - 1, #l - hd.date, { end_col = #l, hl_group = 'TsuzuriHelp' })
    end
    -- リプライしているものには印
    local x = owner[row]
    for _, r in ipairs(x.unit.rels) do
      if r.kind == 'reply' then
        api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { virt_text = { { icons.char('reply') .. ' ', icons.hl('reply') } }, virt_text_pos = 'inline' })
        break
      end
    end
  end
  vim.b[buf].tsuzuri_thread = true
  M.owner = M.owner or {}
  M.owner[buf] = owner
  api.nvim_set_current_buf(buf)
  vim.wo.wrap = true
  -- 始めた文章の所へ
  for row = 1, #lines do
    if owner[row] and key(owner[row].note, owner[row].unit) == key(h.note, h.unit) then
      api.nvim_win_set_cursor(0, { row, 0 })
      break
    end
  end
  vim.b[buf].tsuzuri_help = { n = { 'Enter 開く', 'gR 今日にリプライ', 'gt タグ', 'V 選ぶ', 'q 終わる', 'BS 戻る' }, v = { 'gt タグ', 'Esc 戻る' } }
  require('tsuzuri.nvim.help').update()

  local o = { buffer = buf, nowait = true }
  local function here() return owner[api.nvim_win_get_cursor(0)[1]] end
  vim.keymap.set('n', '<CR>', function()
    local x = here()
    if x then ops.open_line(x.note.file, x.unit.line or x.unit.first) end
  end, o)
  -- q / BS: 連なりを開いた元の画面・カーソルの位置へ戻る
  local function back()
    local o = M.origin
    if o and api.nvim_buf_is_valid(o.buf) then
      api.nvim_set_current_buf(o.buf)
      pcall(api.nvim_win_set_cursor, 0, o.pos)
    else
      vim.cmd('normal! \15')
    end
  end
  vim.keymap.set('n', 'q', back, o)
  vim.keymap.set('n', '<BS>', back, o)
  vim.keymap.set('n', 'gR', function()
    local x = here()
    if x then ops.reply_today_to(x) end
  end, o)
  vim.keymap.set({ 'n', 'x' }, 'gt', function()
    local a, b = vim.fn.line('v'), vim.fn.line('.')
    if not api.nvim_get_mode().mode:match('^[vV\22]') then a = b end
    if a > b then a, b = b, a end
    api.nvim_feedkeys(api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    local picked, seen = {}, {}
    for row = a, b do
      local x = owner[row]
      if x and not seen[key(x.note, x.unit)] then
        seen[key(x.note, x.unit)] = true
        picked[#picked + 1] = x
      end
    end
    ops.pick_group(function(gfile)
      for _, x in ipairs(picked) do
        local line = x.unit.line
        if line then ops.add_rel(x.note.file, line, ops.tag_rel(gfile)) end
      end
      M.open_at(picked[1])
    end)
  end, o)
  return buf
end

--- 連なりを開き直して x の所へ
function M.open_at(x)
  local ops = require('tsuzuri.nvim.ops')
  ops.open_line(x.note.file, x.unit.line or x.unit.first)
  M.open()
end

return M
