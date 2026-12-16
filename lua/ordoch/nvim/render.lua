-- 通常のノート画面の表示（仕様書 3.1・6.1・6.2・7）
--   先頭の YAML              → 隠す
--   # / ## / ###              → そのまま。記号だけ色（名前は本文と同じ色）
--   reply: / tag: の行         → 「アイコン 名前」に見せる（ファイルの形は隠す）
--   本文のリンク [名前](..)    → 「アイコン 名前」に見せる。名前は本文と同じ色
--   バックリンク               → 見出しの関係の行の下に「アイコン 名前」（ファイルには書かない）
-- リンクの行き先は行の文字から外してある（links.lua）。バッファにあるのは名前だけなので、飾りはアイコンを足すだけ。
-- 入力中に打った元の形（まだ隠していないもの）は、入力が終わると隠れる。
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local Index = require('ordoch.core.index')
local icons = require('ordoch.nvim.icons')
local links = require('ordoch.nvim.links')

local M = {}
local ns = vim.api.nvim_create_namespace('ordoch.render')
M.ns = ns
M.docs = {}

local function set(buf, row, col, opts)
  pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

local function store() return require('ordoch.nvim.store') end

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
  if r.kind == 'notag' then
    set(buf, row, 0, { end_col = #line, conceal = '' })
    set(buf, row, 0, { virt_text = { { icons.char('notag') .. ' ', icons.hl('notag') },
      { require('ordoch.nvim.i18n').t('分類不要'), 'OrdochHelp' } }, virt_text_pos = 'inline' })
    return
  end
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

-- 行き先を隠した関係の行（バッファには名前だけ）
local function render_rel_hidden(buf, row, line, d)
  local icon = d.kind == 'reply' and 'reply' or 'tag'
  if not exists(d.file, d.anchor) then icon = 'broken' end
  set(buf, row, 0, { virt_text = { { icons.char(icon) .. ' ', icons.hl(icon) } }, virt_text_pos = 'inline' })
  if d.check ~= nil then
    local c = d.check and 'check' or 'uncheck'
    set(buf, row, #line, { virt_text = { { ' ' .. icons.char(c), icons.hl(c) } }, virt_text_pos = 'inline' })
  end
end

local function link_icon(file, anchor)
  if not exists(file, anchor) then return 'broken' end
  local st = store()
  if st.index and st.index.notes[file] and st.index.notes[file].kind == 'group' and not anchor then return 'group' end
  return 'link'
end

-- 本文のリンク（元の形のままのもの）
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

-- 画面だけにある行（上へ・バックリンク）。Tab で選べるように nav に渡す
-- base: この部分の1行目のバッファの行（0始まり）。file: この部分のノート
local function render_virtual(buf, doc, lines, base, file, ctx)
  local st = store()
  local nav = require('ordoch.nvim.nav')
  local focus = nav.focused_virtual(buf)
  local function add(row, icon, label, open, dim)
    local items = ctx.items
    items[#items + 1] = { row = base + row, label = label, open = open }
    local hl = (focus == #items) and 'OrdochFocus' or 'Normal'
    local chunks = { { icons.char(icon) .. ' ', icons.hl(icon) }, { label, hl } }
    if dim then chunks[#chunks + 1] = { dim, 'OrdochHelp' } end
    local r = base + row
    ctx.by_row[r] = ctx.by_row[r] or {}
    table.insert(ctx.by_row[r], chunks)
  end
  -- 上へ: 日記は「日記」の一覧へ（go の中では出さない）
  if not ctx.stream and doc.title and doc.frontmatter and doc.frontmatter.fields.diary then
    add(doc.title.line - 1, 'parent', require('ordoch.nvim.i18n').t('日記'), function() require('ordoch.nvim.views').open_diaries() end)
  end
  if not (file and st.index) then return end
  -- バックリンク
  local function show_under(row_line, anchor)
    local list = st.index:backlinks(file, anchor)
    if #list == 0 then return end
    local _, last = rel.rels_at(lines, row_line)
    for _, b in ipairs(list) do
      local label = Index.label(b.note, b.unit)
      local dim
      if b.note.kind == 'diary' and b.unit.level > 1 then dim = '  ' .. b.note.date:sub(6):gsub('%-', '/') end
      local f, line = b.note.file, b.unit.line or b.unit.first
      add(last - 1, 'backlink', label, function()
        require('ordoch.nvim.ops').open_line(f, line)
      end, dim)
    end
  end
  if doc.title then show_under(doc.title.line, nil) end
  local hs = {}
  for l, h in pairs(doc.headings) do if h.level >= 2 and h.name then hs[#hs + 1] = l end end
  table.sort(hs)
  for _, l in ipairs(hs) do show_under(l, doc.headings[l].name) end
end

-- 1つのノート（またはgo の流れの中の1日分）を飾る
-- lines: 画面の行（名前だけ）。full: ファイルの形（行の数は同じ）
local function decorate(buf, lines, full, base, file, ctx)
  local doc = parse.parse(full)
  local insert_line = ctx.insert_line - base

  if doc.frontmatter then
    local fm = doc.frontmatter
    set(buf, base + fm.first - 1, 0, { end_row = base + fm.last - 1, conceal_lines = '' })
  end
  if doc.title then
    local l = lines[doc.title.line]
    local s = l:find('#', 1, true)
    set(buf, base + doc.title.line - 1, s - 1, { end_col = s, hl_group = 'OrdochMark1' })
  end
  for lnum, h in pairs(doc.headings) do
    if h.level == 2 or h.level == 3 then
      local s, e = lines[lnum]:find('#+')
      set(buf, base + lnum - 1, s - 1, { end_col = e, hl_group = h.level == 2 and 'OrdochMark2' or 'OrdochMark3' })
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
  local relrows = {}
  for l, h in pairs(doc.headings) do
    if h.level <= 3 then
      for _, r in ipairs((rel.rels_at(lines, l))) do relrows[r.line] = r end
    end
  end
  for _, m in ipairs(ctx.marks) do
    local i = m.row - base + 1
    if i >= 1 and i <= #lines and not skip[i] then
      if m.d.whole then
        render_rel_hidden(buf, m.row, lines[i], m.d)
      elseif m.d.kind == 'img' then
        set(buf, m.row, 0, { virt_text = { { icons.char('image') .. ' ', icons.hl('image') } }, virt_text_pos = 'inline' })
      elseif m.d.kind == 'url' then
        set(buf, m.row, m.col, { virt_text = { { icons.char('web') .. ' ', icons.hl('web') } }, virt_text_pos = 'inline' })
      else
        local icon = link_icon(m.d.file, m.d.anchor)
        set(buf, m.row, m.col, { virt_text = { { icons.char(icon) .. ' ', icons.hl(icon) } }, virt_text_pos = 'inline' })
      end
    end
  end
  for i, line in ipairs(lines) do
    if not skip[i] and i ~= insert_line then
      if relrows[i] and line == full[i] then
        render_rel(buf, base + i - 1, line, relrows[i])
      elseif not relrows[i] and line:find('](', 1, true) then
        render_links(buf, base + i - 1, line)
      end
    end
  end
  render_virtual(buf, doc, full, base, file, ctx)
  return doc
end

-- go の流れなど、1つのバッファに複数のノートを並べる画面は segments[buf] = function() return { {first, last, file} } end
M.segments = {}

function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local inserting = vim.api.nvim_get_current_buf() == buf and vim.api.nvim_get_mode().mode:sub(1, 1) == 'i'
  -- 元の形のリンク（貼り付けた・打った・プログラムが入れた）を隠す。入力中は終わってから
  if not inserting and vim.bo[buf].modifiable then links.hide(buf, true) end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local full = links.reveal(buf)
  local ctx = { items = {}, by_row = {}, insert_line = -1, marks = links.list(buf) }
  if inserting then ctx.insert_line = vim.api.nvim_win_get_cursor(0)[1] end
  local st = store()
  local seg = M.segments[buf]
  if seg then
    ctx.stream = true
    for _, sg in ipairs(seg()) do
      local part, fpart = {}, {}
      for i = sg.first, sg.last do part[#part + 1] = lines[i]; fpart[#fpart + 1] = full[i] end
      decorate(buf, part, fpart, sg.first - 1, sg.file, ctx)
    end
    M.docs[buf] = parse.parse(full)
  else
    local file = st.index and st.file_of_buf(buf)
    -- 書いている途中の内容で索引を新しくする（自分のノートの中のリプライ・リンクもすぐバックリンクに出す）
    if file then st.index:update(file, full) end
    M.docs[buf] = decorate(buf, lines, full, 0, file, ctx)
  end
  -- 同じ行の下に出すものはまとめて1つの印にする
  for row, virt in pairs(ctx.by_row) do set(buf, row, 0, { virt_lines = virt }) end
  -- 画像の高さぶんの空いた行（画像は images.draw が描く）
  local images = require('ordoch.nvim.images')
  images.reserve(buf, ctx.marks)
  images.schedule()
  require('ordoch.nvim.nav').virtual[buf] = ctx.items
end

function M.doc(buf)
  return M.docs[buf] or parse.parse(links.reveal(buf))
end

return M
