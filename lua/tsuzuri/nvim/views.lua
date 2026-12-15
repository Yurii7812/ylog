-- Index・日記の一覧・グループの画面（仕様書 11・12章）。
-- 中身は索引から毎回作る（ファイルには書かない）。グループは文章の置き場所ではなく、参照の一覧。
local Index = require('tsuzuri.core.index')
local rel = require('tsuzuri.core.rel')
local store = require('tsuzuri.nvim.store')
local icons = require('tsuzuri.nvim.icons')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('tsuzuri.views')

-- 行の配列 rows = { {icon=種類|nil, text=, action=function|nil, mark1=bool} } を表示する
local function show(name, rows, help)
  vim.cmd("normal! m'")
  local bufname = 'tsuzuri://' .. name
  local buf = vim.fn.bufnr(bufname)
  if buf == -1 then
    buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_name(buf, bufname)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  local lines, actions = {}, {}
  for i, r in ipairs(rows) do
    lines[i] = (r.icon and (icons.char(r.icon) .. ' ') or '') .. (r.text or '')
    actions[i] = r.action
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, r in ipairs(rows) do
    if r.icon then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #icons.char(r.icon), hl_group = icons.hl(r.icon) })
    end
    if r.title then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = 1, hl_group = 'TsuzuriMark1' })
    end
    if r.dim then
      api.nvim_buf_set_extmark(buf, ns, i - 1, #lines[i] - #r.dim, { end_col = #lines[i], hl_group = 'TsuzuriHelp' })
    end
  end
  M.actions[buf] = actions
  api.nvim_set_current_buf(buf)
  vim.b[buf].tsuzuri_help = { n = help or { 'Enter 開く', 'Tab 次', 'Ctrl+O 戻る', 'gi Index', 'gj 今日' } }
  vim.keymap.set('n', '<CR>', function()
    local a = (M.actions[buf] or {})[api.nvim_win_get_cursor(0)[1]]
    if a then a() end
  end, { buffer = buf, nowait = true })
  -- Tab / Shift+Tab で開ける行から行へ
  local function jump(d)
    local n = #rows
    local cur = api.nvim_win_get_cursor(0)[1]
    for k = 1, n do
      local i = (cur - 1 + d * k) % n + 1
      if (M.actions[buf] or {})[i] then return api.nvim_win_set_cursor(0, { i, 0 }) end
    end
  end
  vim.keymap.set('n', '<Tab>', function() jump(1) end, { buffer = buf, nowait = true })
  vim.keymap.set('n', '<S-Tab>', function() jump(-1) end, { buffer = buf, nowait = true })
  require('tsuzuri.nvim.help').update()
  -- 最初の開ける行へ
  for i = 1, #rows do
    if actions[i] then api.nvim_win_set_cursor(0, { i, 0 }); break end
  end
  return buf
end
M.actions = {}

local function open_note(file, line)
  return function()
    vim.cmd("normal! m'")
    vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file)))
    if line then pcall(api.nvim_win_set_cursor, 0, { line, 0 }); vim.cmd('normal! zt') end
  end
end

--- gi: Index。日記が一番上、空行、一番上のグループ（作った順）
function M.open_index()
  local idx = store.refresh()
  local rows = { { text = '# Index', title = true }, { text = '' },
    { icon = 'diary', text = '日記', action = M.open_diaries }, { text = '' } }
  for _, g in ipairs(idx:top_groups()) do
    rows[#rows + 1] = { icon = 'group', text = g.title, action = function() M.open_group(g.file) end }
  end
  show('index', rows)
end

--- 日記の一覧（古い順。下ほど新しい）
function M.open_diaries()
  local idx = store.refresh()
  local rows = { { text = '# 日記', title = true },
    { icon = 'parent', text = 'Index', action = M.open_index }, { text = '' } }
  for _, n in ipairs(idx:diaries()) do
    rows[#rows + 1] = { icon = 'diary', text = n.date, action = open_note(n.file) }
  end
  local buf = show('diary', rows)
  api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(buf), 0 })
end

--- グループの画面: 親、小グループ（作った順）、文章（元の記述の時間の順）
function M.open_group(gfile)
  local idx = store.refresh()
  local g = idx.notes[gfile]
  if not g then return vim.notify('グループがありません', vim.log.levels.WARN) end
  local rows = { { text = '# ' .. g.title, title = true } }
  if #g.parents == 0 then
    rows[#rows + 1] = { icon = 'parent', text = 'Index', action = M.open_index }
  else
    for _, p in ipairs(g.parents) do
      rows[#rows + 1] = { icon = 'parent', text = idx:path(p), action = function() M.open_group(p) end }
    end
  end
  local subs = idx:subgroups(gfile)
  if #subs > 0 then
    rows[#rows + 1] = { text = '' }
    for _, s in ipairs(subs) do
      rows[#rows + 1] = { icon = 'group', text = s.title, action = function() M.open_group(s.file) end }
    end
  end
  local members = idx:members(gfile)
  if #members > 0 then
    rows[#rows + 1] = { text = '' }
    for _, m in ipairs(members) do
      local n, u = m.note, m.unit
      local label = Index.label(n, u)
      local icon = 'link'
      if g.check then icon = m.check and 'check' or 'uncheck' end
      local date = n.date and n.date:sub(6):gsub('%-', '/') or nil
      local text = label .. (date and ('  ' .. date) or '')
      rows[#rows + 1] = { icon = icon, text = text, dim = date and ('  ' .. date) or nil,
        action = open_note(n.file, u.line or u.first), member = m }
    end
  end
  local help = { 'Enter 開く', 'Tab 次', 'r 改名', 'gC チェック付き⇔普通', 'Ctrl+O 戻る', 'gi Index', 'gj 今日' }
  if g.check then table.insert(help, 2, 'Space 済み⇔まだ') end
  local buf = show('group/' .. gfile, rows, help)
  local o = { buffer = buf, nowait = true }
  vim.keymap.set('n', 'r', function() M.rename_group(gfile) end, o)
  vim.keymap.set('n', 'gC', function() M.toggle_check_group(gfile) end, o)
  if g.check then
    vim.keymap.set('n', '<Space>', function()
      local row = rows[api.nvim_win_get_cursor(0)[1]]
      if row and row.member then M.toggle_check(gfile, row.member) end
    end, o)
  else
    pcall(vim.keymap.del, 'n', '<Space>', { buffer = buf })
  end
  return buf
end

--- グループの名前を変える（グループのファイルのタイトルと、全部の tag の行の文字）
function M.rename_group(gfile)
  local g = store.index.notes[gfile]
  vim.ui.input({ prompt = '新しい名前: ', default = g.title }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' or name == g.title then return end
    local lines = store.read(gfile)
    local doc = require('tsuzuri.core.parse').parse(lines)
    if doc.title then lines[doc.title.line] = '# ' .. name end
    store.write(gfile, lines)
    require('tsuzuri.nvim.ops').retext_groups()
    M.open_group(gfile)
  end)
end

--- チェック付きのグループ ⇔ 普通のグループ（旧the-note と同じ。済みがあると yes と打たないと外さない）
function M.toggle_check_group(gfile)
  local idx = store.refresh()
  local g = idx.notes[gfile]
  local members = idx:members(gfile)
  local function set_marks(on)
    for _, m in ipairs(members) do
      local lines = store.read(m.note.file)
      for _, r in ipairs(rel.rels_at(lines, m.unit.line or 0)) do
        if r.kind == 'tag' and r.file == gfile then
          if on then r.check = r.check or false else r.check = nil end
          lines[r.line] = rel.format_line(r)
        end
      end
      store.write(m.note.file, lines)
    end
  end
  local function set_front(on)
    local lines = store.read(gfile)
    local out = {}
    for _, l in ipairs(lines) do if not l:match('^check:') then out[#out + 1] = l end end
    if on then table.insert(out, 2, 'check: true') end
    store.write(gfile, out)
  end
  if not g.check then
    set_front(true); set_marks(true)
    return M.open_group(gfile)
  end
  local done = 0
  for _, m in ipairs(members) do if m.check then done = done + 1 end end
  local function off() set_front(false); set_marks(false); M.open_group(gfile) end
  if done == 0 then return off() end
  vim.ui.input({ prompt = '済みが ' .. done .. ' 件あります。外すなら yes: ' }, function(a)
    if a == 'yes' then off() end
  end)
end

--- チェック付きのグループで、文章のチェックを切り替える（tag の行の [ ] / [x]）
function M.toggle_check(gfile, member)
  local file = member.note.file
  local lines = store.read(file)
  local rels = rel.rels_at(lines, member.unit.line or 0)
  for _, r in ipairs(rels) do
    if r.kind == 'tag' and r.file == gfile then
      r.check = not r.check
      lines[r.line] = rel.format_line(r)
    end
  end
  store.write(file, lines)
  local cur = api.nvim_win_get_cursor(0)
  M.open_group(gfile)
  pcall(api.nvim_win_set_cursor, 0, cur)
end

return M
