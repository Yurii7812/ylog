-- 通常のノート画面の表示（仕様書 3.1・6.1・6.2・7）
--   先頭の YAML              → 隠す
--   # / ## / ###              → そのまま。記号だけ色（名前は本文と同じ色）
--   reply: / tag: の行         → 「アイコン 名前」に見せる（ファイルの形は隠す）
--   本文のリンク [名前](..)    → 「アイコン 名前」に見せる。名前は本文と同じ色
--   バックリンク               → 見出しの関係の行の下に「アイコン 名前」（ファイルには書かない）
-- インサートモードのカーソルの行だけは、元の形を見せる（書き直せるように）。
local parse = require('tsuzuri.core.parse')
local rel = require('tsuzuri.core.rel')
local Index = require('tsuzuri.core.index')
local icons = require('tsuzuri.nvim.icons')

local M = {}
local ns = vim.api.nvim_create_namespace('tsuzuri.render')
M.ns = ns
M.docs = {}

local function set(buf, row, col, opts)
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

local function store() return require('tsuzuri.nvim.store') end

-- 行き先があるか
local function exists(file, anchor)
  local st = store()
  if not st.index then return true end
  local n = st.index.notes[file]
  if not n then return vim.uv.fs_stat(st.path(file)) ~= nil end
  if not anchor then return true end
  local _, u = st.index:find_unit(file, anchor)
  if u then return true end
  -- 開いているバッファの見出し（保存前）
  local b = st.buf_of(file)
  if b and M.docs[b] then
    for _, h in pairs(M.docs[b].headings) do if h.name == anchor then return true end end
  end
  return false
end

-- 関係の行を「アイコン 名前」に見せる
local function render_rel(buf, row, line, r)
  local icon = r.kind == 'reply' and 'reply' or 'tag'
  if not exists(r.file, r.anchor) then icon = 'broken' end
  local s = line:find('[', 1, true)
  local text_e = s + #r.text
  set(buf, row, 0, { end_col = s, conceal = '' })                  -- "reply: ["
  set(buf, row, text_e, { end_col = #line, conceal = '' })          -- "](...)" と後ろ
  set(buf, row, 0, { virt_text = { { icons.char(icon) .. ' ', icons.hl(icon) } }, virt_text_pos = 'inline' })
  if r.check ~= nil then
    local c = r.check and 'check' or 'uncheck'
    set(buf, row, #line, { virt_text = { { ' ' .. icons.char(c), icons.hl(c) } }, virt_text_pos = 'inline' })
  end
end

-- 本文のリンク
local function render_links(buf, row, line)
  for _, l in ipairs(rel.links_in(line)) do
    local icon = exists(l.file, l.anchor) and 'link' or 'broken'
    local st = store()
    if icon == 'link' and st.index and st.index.notes[l.file] and st.index.notes[l.file].kind == 'group' and not l.anchor then
      icon = 'group'
    end
    set(buf, row, l.s - 1, { end_col = l.s, conceal = '' })         -- "["
    set(buf, row, l.text_e, { end_col = l.e, conceal = '' })        -- "](...)"
    set(buf, row, l.s - 1, { virt_text = { { icons.char(icon) .. ' ', icons.hl(icon) } }, virt_text_pos = 'inline' })
  end
end

-- バックリンクを見出しの関係の行の下に
local function render_backlinks(buf, doc, lines)
  local st = store()
  if not st.index then return end
  local file = st.file_of_buf(buf)
  if not file then return end
  local function show_under(row_line, anchor)
    local list = st.index:backlinks(file, anchor)
    if #list == 0 then return end
    local _, last = rel.rels_at(lines, row_line)
    local virt = {}
    for _, b in ipairs(list) do
      local label = Index.label(b.note, b.unit)
      if b.note.kind == 'diary' and b.unit.level > 1 then label = label .. '  ' .. b.note.date:sub(6):gsub('%-', '/') end
      virt[#virt + 1] = { { icons.char('backlink') .. ' ', icons.hl('backlink') }, { label, 'Normal' } }
    end
    set(buf, last - 1, 0, { virt_lines = virt })
  end
  if doc.title then show_under(doc.title.line, nil) end
  for l, h in pairs(doc.headings) do
    if h.level >= 2 and h.name then show_under(l, h.name) end
  end
end

function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local doc = parse.parse(lines)
  M.docs[buf] = doc
  local insert_line = -1
  if vim.api.nvim_get_current_buf() == buf and vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    insert_line = vim.api.nvim_win_get_cursor(0)[1]
  end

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

  -- コードと YAML の中は飾らない
  local skip = {}
  if doc.frontmatter then for i = doc.frontmatter.first, doc.frontmatter.last do skip[i] = true end end
  local fence
  for i, line in ipairs(lines) do
    if not skip[i] then
      local open = line:match('^ ? ? ?(```+)') or line:match('^ ? ? ?(~~~+)')
      if fence then
        if open and open:sub(1, 1) == fence:sub(1, 1) and #open >= #fence then fence = nil end
        skip[i] = true
      elseif open then
        fence = open
        skip[i] = true
      end
    end
  end
  -- 見出しの下の関係の行
  local relrows = {}
  for l, h in pairs(doc.headings) do
    if h.level <= 3 then
      for _, r in ipairs((rel.rels_at(lines, l))) do relrows[r.line] = r end
    end
  end
  for i, line in ipairs(lines) do
    if not skip[i] and i ~= insert_line then
      if relrows[i] then
        render_rel(buf, i - 1, line, relrows[i])
      elseif line:find('](', 1, true) then
        render_links(buf, i - 1, line)
      end
    end
  end
  render_backlinks(buf, doc, lines)
end

function M.doc(buf)
  return M.docs[buf] or parse.parse(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

return M
