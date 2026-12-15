-- 通常のノート画面の表示（仕様書 3.1・6.1）
--   先頭の YAML        → 隠す
--   # タイトル          → # の記号だけ色
--   ## / ###            → 紙に引いた線として見せる。名前は線の上。色は線だけ
--   カーソルのある見出しの行だけは、書き直せるように元の形（## 名前）で見せる（記号だけ色）
local parse = require('tsuzuri.core.parse')

local M = {}
local ns = vim.api.nvim_create_namespace('tsuzuri.render')
M.ns = ns

local RULE2 = string.rep('─', 400)
local RULE3 = string.rep('─ ', 200)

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
    if h.level >= 2 then
      local line = lines[lnum]
      local hl = h.level == 2 and 'TsuzuriRule2' or 'TsuzuriRule3'
      local s, e = line:find('#+')
      if lnum == cur then
        -- カーソルの行: 元の形のまま、記号だけ色
        set(buf, lnum - 1, s - 1, { end_col = e, hl_group = hl })
      elseif h.name then
        local prefix_end = line:find('[^%s#]') - 1 -- "## " の長さ
        set(buf, lnum - 1, 0, { end_col = prefix_end, conceal = '' })
        local head = h.level == 2 and '──── ' or '  ─ ─ '
        set(buf, lnum - 1, 0, { virt_text = { { head, hl } }, virt_text_pos = 'inline' })
        local tail = h.level == 2 and RULE2 or RULE3
        -- 閉じの ## や後ろの空白も隠す
        local name_end = select(2, line:find(vim.pesc(h.name), prefix_end + 1, false))
        if name_end and name_end < #line then
          set(buf, lnum - 1, name_end, { end_col = #line, conceal = '' })
        end
        set(buf, lnum - 1, 0, { virt_text = { { tail, hl } }, virt_text_pos = 'eol' })
      else
        set(buf, lnum - 1, 0, { end_col = #line, conceal = '' })
        local rule = h.level == 2 and RULE2 or ('  ' .. RULE3)
        set(buf, lnum - 1, 0, { virt_text = { { rule, hl } }, virt_text_win_col = 0 })
      end
    end
  end
end

M.docs = {}

function M.doc(buf)
  return M.docs[buf] or parse.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

-- 見出しの行かどうか（カーソルの出入りで描き直すかの判定）
function M.is_heading(buf, lnum)
  local doc = M.docs[buf]
  if not doc then return true end
  local h = doc.headings[lnum]
  return h ~= nil and h.level >= 2
end

return M
