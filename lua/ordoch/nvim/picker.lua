-- 候補表示（gt・gl・gr・gT。仕様書 17.1）。カーソルの下に小さく出す。
-- 1行目が入力欄、その下に候補。打った文字で絞り込み、Enter で決める。
local icons = require('ordoch.nvim.icons')
local help = require('ordoch.nvim.help')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.picker')

--- opts:
---   items(query) -> { {icon=種類, text=名前, detail=冒頭など, data=...} }
---   on_choose(item, query, picker)   決めた時（item は nil のこともある＝新しく作る）
---   keys = { [キー] = function(item, picker) }   追加のキー（ノーマルで使う）
---   help = { '項目', ... }   下の操作説明
---   prompt = '入力欄の前の文字'
---   multi = true なら Space で複数選べる（picker.marked）
---   no_input = true なら入力欄なし（gT）
---   enter(item, picker) / leave(picker) = 入力欄の最後で → を押した時・入力が空で ← を押した時（グループの中へ入る・1つ上へ）。picker.reset() で入力を空にして引き直す
function M.open(opts)
  local t = require('ordoch.nvim.i18n').t
  opts.prompt = nil -- 入力欄の前の文字は出さない（消せてしまうため）
  opts.empty = opts.empty and t(opts.empty)
  local origin_win = api.nvim_get_current_win()
  local origin_mode = api.nvim_get_mode().mode
  local self = { sel = 1, items = {}, marked = {}, query = '' }
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  local width = math.min(math.max(40, math.floor(vim.o.columns * 0.6)), vim.o.columns - 4)
  local height = 10
  -- カーソルの下に置く。入らなければ上に
  local cur = api.nvim_win_get_cursor(0)
  local screen_row = vim.fn.screenpos(0, cur[1], 1).row
  local below = vim.o.lines - vim.o.cmdheight - 2 - screen_row
  local row = 1
  if below < height + 3 then row = -(height + 2) end
  local win = api.nvim_open_win(buf, true, {
    relative = 'cursor', row = row, col = 0, width = width, height = height,
    style = 'minimal', border = 'rounded', zindex = 60,
  })
  vim.wo[win].winhighlight = 'Normal:Normal,FloatBorder:OrdochHelp'
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = false
  self.buf, self.win = buf, win
  local input_offset = opts.no_input and 0 or 1

  local function draw()
    local lines = {}
    if not opts.no_input then lines[1] = (opts.prompt or '') .. self.query end
    for i, it in ipairs(self.items) do
      local mark = opts.multi and (self.marked[i] and '● ' or '  ') or ''
      local ic = it.icon and (icons.char(it.icon) .. ' ') or ''
      local detail = it.detail and it.detail ~= '' and ('  ' .. it.detail) or ''
      lines[#lines + 1] = mark .. ic .. it.text .. detail
    end
    if #self.items == 0 then lines[#lines + 1] = opts.empty or require('ordoch.nvim.i18n').t('（候補なし）') end
    -- 入力欄は書き換えない（日本語入力の途中を壊さない）
    api.nvim_buf_set_lines(buf, input_offset, -1, false, { unpack(lines, input_offset + 1) })
    if not opts.no_input and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == nil then
      api.nvim_buf_set_lines(buf, 0, 0, false, { lines[1] })
    end
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for i, it in ipairs(self.items) do
      local row0 = input_offset + i - 1
      local line = api.nvim_buf_get_lines(buf, row0, row0 + 1, false)[1] or ''
      local mark = opts.multi and 2 or 0
      if opts.multi and self.marked[i] then
        api.nvim_buf_set_extmark(buf, ns, row0, 0, { end_col = #'●', hl_group = 'OrdochMark2' })
        mark = #'● '
      end
      if it.icon then
        local c = icons.char(it.icon)
        api.nvim_buf_set_extmark(buf, ns, row0, mark, { end_col = mark + #c, hl_group = icons.hl(it.icon) })
      end
      if it.detail and it.detail ~= '' then
        local s = #line - #it.detail
        api.nvim_buf_set_extmark(buf, ns, row0, s, { end_col = #line, hl_group = 'OrdochHelp' })
      end
      if i == self.sel then
        api.nvim_buf_set_extmark(buf, ns, row0, 0, { line_hl_group = 'Visual', priority = 10 })
      end
    end
  end

  local function refresh()
    self.items = opts.items(self.query) or {}
    if self.sel > #self.items then self.sel = math.max(#self.items, 1) end
    self.marked = {}
    draw()
  end
  self.refresh = refresh

  local closed = false
  function self.close()
    if closed then return end
    closed = true
    help.pop()
    if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
    if api.nvim_win_is_valid(origin_win) then api.nvim_set_current_win(origin_win) end
    vim.cmd('stopinsert')
  end

  local function current() return self.items[self.sel] end
  local function move(d)
    if #self.items == 0 then return end
    self.sel = (self.sel - 1 + d) % #self.items + 1
    draw()
  end
  local function choose()
    local item = current()
    self.close()
    if origin_mode:sub(1, 1) == 'i' then
      -- 元がインサートなら、決めた後もインサートに戻る
      vim.schedule(function() opts.on_choose(item, self.query, self); vim.cmd('startinsert') end)
    else
      vim.schedule(function() opts.on_choose(item, self.query, self) end)
    end
  end

  function self.reset()
    self.query, self.sel = '', 1
    if not opts.no_input then
      api.nvim_buf_set_lines(buf, 0, 1, false, { '' })
      api.nvim_win_set_cursor(win, { 1, 0 })
    end
    refresh()
  end
  function self.set_help(list)
    help.pop()
    help.push(list)
  end

  local map = function(modes, lhs, fn) vim.keymap.set(modes, lhs, fn, { buffer = buf, nowait = true }) end
  if opts.enter then
    map({ 'i', 'n' }, '<Right>', function()
      local first = api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ''
      local at_end = api.nvim_win_get_cursor(win)[2] >= #first
      if at_end and current() then return opts.enter(current(), self) end
      api.nvim_feedkeys(api.nvim_replace_termcodes('<Right>', true, false, true), 'n', false)
    end)
  end
  if opts.leave then
    map({ 'i', 'n' }, '<Left>', function()
      if self.query == '' then return opts.leave(self) end
      api.nvim_feedkeys(api.nvim_replace_termcodes('<Left>', true, false, true), 'n', false)
    end)
  end
  map({ 'i', 'n' }, '<CR>', choose)
  map({ 'i', 'n' }, '<Esc>', self.close)
  map({ 'i', 'n' }, '<C-c>', self.close)
  map({ 'i', 'n' }, '<Down>', function() move(1) end)
  map({ 'i', 'n' }, '<Up>', function() move(-1) end)
  map({ 'i', 'n' }, '<C-n>', function() move(1) end)
  map({ 'i', 'n' }, '<C-p>', function() move(-1) end)
  -- Tab: 選んでいる候補をそのまま入力欄に入れる（そこから続けて絞れる・Enter で決める）
  if not opts.no_input then
    map({ 'i', 'n' }, '<Tab>', function()
      local item = current()
      if not item or not item.text or item.new then return end
      local fill = item.fill or item.text
      api.nvim_buf_set_lines(buf, 0, 1, false, { fill })
      api.nvim_win_set_cursor(win, { 1, #fill })
      vim.cmd('startinsert!')
    end)
  end
  map('n', 'j', function() move(1) end)
  map('n', 'k', function() move(-1) end)
  if opts.multi then
    local function toggle()
      self.marked[self.sel] = not self.marked[self.sel] or nil
      local keep = self.marked
      draw()
      self.marked = keep
      move(1)
    end
    map(opts.no_input and 'n' or { 'n' }, '<Space>', toggle)
  end
  for lhs, fn in pairs(opts.keys or {}) do
    map('n', lhs, function() fn(current(), self) end)
  end
  -- 入力中でも効くキー（Ctrl+S など）。fn(選んでいる候補, 画面, 入力した文字)
  for lhs, fn in pairs(opts.ikeys or {}) do
    map({ 'i', 'n' }, lhs, function() fn(current(), self, self.query) end)
  end

  -- 入力欄の変更で絞り込む
  if not opts.no_input then
    api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, {
      buffer = buf,
      callback = function()
        local first = api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ''
        local q = first:sub(#(opts.prompt or '') + 1)
        if q ~= self.query then
          self.query = q
          self.sel = 1
          refresh()
        end
      end,
    })
    -- カーソルは入力欄から出さない
    api.nvim_create_autocmd({ 'CursorMovedI', 'CursorMoved' }, {
      buffer = buf,
      callback = function()
        local c = api.nvim_win_get_cursor(win)
        if c[1] ~= 1 then api.nvim_win_set_cursor(win, { 1, #(api.nvim_buf_get_lines(buf, 0, 1, false)[1] or '') }) end
      end,
    })
  end
  api.nvim_create_autocmd('WinLeave', { buffer = buf, once = true, callback = function() vim.schedule(self.close) end })

  help.push(opts.help or { 'Enter 決める', '↑↓ 選ぶ', 'Tab 候補を入れる', 'Esc やめる' })
  if not opts.no_input then
    api.nvim_buf_set_lines(buf, 0, -1, false, { opts.prompt or '' })
  end
  refresh()
  if not opts.no_input then
    api.nvim_win_set_cursor(win, { 1, #(opts.prompt or '') })
    vim.cmd('startinsert!')
  else
    vim.cmd('stopinsert')
  end
  return self
end

return M
