-- 通常のノート画面の表示（仕様書 3.1・6.1）
--   先頭の YAML        → 隠す
--   # タイトル          → # の記号だけ色
--   ## / ###            → そのまま見せる。記号だけ色（名前は本文と同じ色）
local parse = require('tsuzuri.core.parse')

local M = {}
local ns = vim.api.nvim_create_namespace('tsuzuri.render')
M.ns = ns

local function cursor_line(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then return -1 end
  return vim.api.nvim_win_get_cursor(win)[1]
end

local function set(buf, row, col, opts)
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

-- バッファ全体を描き直す
function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local doc = parse.parse(lines)
  M.docs[buf] = doc
  local cur = cursor_line(buf)

  if doc.frontmatter then
    local fm = doc.frontmatter
    set(buf, fm.first - 1, 0, { end_row = fm.last - 1, conceal_lines = '' })
  end

  if doc.title then
    local l = lines[doc.title.line]
    local s = l:find('#', 1, true)
    set(buf, doc.title.line - 1, s - 1, { end_col = s, hl_group = 'TsuzuriMark1' })
  end

  for lnum, h in pairs(doc.headings) do
    if h.level == 2 or h.level == 3 then
      local s, e = lines[lnum]:find('#+')
      set(buf, lnum - 1, s - 1, { end_col = e, hl_group = h.level == 2 and 'TsuzuriMark2' or 'TsuzuriMark3' })
    end
  end
end

M.docs = {}

function M.doc(buf)
  return M.docs[buf] or parse.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

return M
