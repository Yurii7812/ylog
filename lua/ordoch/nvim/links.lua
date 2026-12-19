-- リンクの行き先を、行の文字から外して覚えておく（旧 the-note 6c675f7 と同じ考え）。
-- Neovim の隠す機能（conceal）は、隠した文字も折り返しの幅に数える。長いリンクがあると、変な所で
-- 折り返して空いた行ができる。そこで、バッファには見せる文字（リンクの名前）だけを置き、行き先は印（extmark）に持つ。
--   ファイル → バッファ: hide()    [名前](行き先) → 名前（印に行き先）
--                                  reply: [名前](行き先) / tag: [パス](行き先) [x] → 名前（行の印に種類と行き先）
--   バッファ → ファイル: reveal()  印から元の形に戻す。保存・索引など、中身を読む所はいつもこちらを使う
--   コピー（yy・dd・yiw など）は、レジスタに元の形を入れる。貼り付けた元の形は、また隠す
-- 元の形のままの行も正しい中身なので、隠すのは見た目のためだけ（隠す前に読んでも壊れない）。
local rel = require('ordoch.core.rel')

local M = {}
local api = vim.api
local NS = api.nvim_create_namespace('ordoch.links')
M.ns = NS

-- data[buf][印の番号] = { kind = 'link'|'reply'|'tag', file, anchor, check, whole }
M.data = {}

local function D(buf)
  M.data[buf] = M.data[buf] or {}
  return M.data[buf]
end

-- 飾らない行（先頭の YAML とコードの中）
local function skipped(lines)
  local skip = {}
  local first = 1
  if lines[1] == '---' then
    for i = 2, #lines do
      if lines[i] == '---' or lines[i] == '...' then
        for k = 1, i do skip[k] = true end
        first = i + 1
        break
      end
    end
  end
  local fence
  for i = first, #lines do
    local open = lines[i]:match('^ ? ? ?(```+)') or lines[i]:match('^ ? ? ?(~~~+)')
    if fence then
      skip[i] = true
      if open and open:sub(1, 1) == fence:sub(1, 1) and #open >= #fence then fence = nil end
    elseif open then
      fence = open
      skip[i] = true
    end
  end
  return skip
end

local function mark(buf, row, col, end_col, d)
  local opts = { invalidate = true, undo_restore = true }
  if end_col then opts.end_row = row; opts.end_col = end_col end
  local id = api.nvim_buf_set_extmark(buf, NS, row, col, opts)
  D(buf)[id] = d
  return id
end

--- 画像だけの行（<img src="…"> か ![…](…)）。{ src, width（0〜1） } か nil
function M.image_of(line)
  local t = vim.trim(line)
  local src = t:match('^<img%s[^>]-src="([^"]+)"[^>]*>$') or t:match("^<img%s[^>]-src='([^']+)'[^>]*>$")
  if src then
    local pct = tonumber(t:match('width="(%d+)%%"') or '')
    return { src = src, width = pct and math.min(pct, 100) / 100 or nil }
  end
  src = t:match('^!%[[^%]]*%]%(([^%)%s]+)[^%)]*%)$')
  if src then return { src = src } end
end

-- 行 row（0始まり）の元の形を隠す。変えたら true
local function hide_line(buf, row, line)
  -- 画像の行: 画面にはファイルの名前だけ（画像は images.lua がその下に出す）
  local img = M.image_of(line)
  if img then
    local name = img.src:match('[^/]+$') or img.src
    api.nvim_buf_set_text(buf, row, 0, row, #line, { name })
    mark(buf, row, 0, #name, { kind = 'img', src = img.src, width = img.width, raw = line, shown = name })
    return true
  end
  local r = rel.parse_line(line)
  if r and r.kind ~= 'notag' then
    api.nvim_buf_set_text(buf, row, 0, row, #line, { r.text })
    mark(buf, row, 0, nil, { kind = r.kind, file = r.file, anchor = r.anchor, check = r.check, alias = r.alias, role = r.role, ai = r.ai, whole = true })
    return true
  end
  -- ノートへのリンクと、外のウェブページ（[名前](https://…)）を、右から順に
  local items = {}
  for _, l in ipairs(rel.links_in(line)) do items[#items + 1] = { s = l.s, e = l.e, text = l.text, d = { kind = 'link', file = l.file, anchor = l.anchor } } end
  local pos = 1
  while true do
    local s, e, text, url = line:find('%[([^%]]*)%]%((https?://[^%)%s]+)%)', pos)
    if not s then break end
    if line:sub(s - 1, s - 1) ~= '!' then items[#items + 1] = { s = s, e = e, text = text, d = { kind = 'url', url = url } } end
    pos = e + 1
  end
  table.sort(items, function(a, b) return a.s > b.s end)
  local any = false
  for _, l in ipairs(items) do
    if l.text ~= '' then
      api.nvim_buf_set_text(buf, row, l.s - 1, row, l.e, { l.text })
      mark(buf, row, l.s - 1, l.s - 1 + #l.text, l.d)
      any = true
    end
  end
  return any
end

--- まだ元の形の所を隠す。join = true なら直前の変更と1回の Undo にまとめる
function M.hide(buf, join)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local skip
  local any = false
  for i = #lines, 1, -1 do
    if lines[i]:find('](', 1, true) or lines[i]:find('<img', 1, true) then
      skip = skip or skipped(lines)
      if not skip[i] then
        if join and not any then pcall(vim.cmd, 'undojoin') end
        if hide_line(buf, i - 1, lines[i]) then any = true end
      end
    end
  end
  return any
end

--- 読み込んだ直後: Undo に残さず、変更の印も付けずに隠す
function M.load(buf)
  M.data[buf] = {}
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  local ul = vim.bo[buf].undolevels
  local mod = vim.bo[buf].modified
  vim.bo[buf].undolevels = -1
  M.hide(buf)
  vim.bo[buf].undolevels = ul
  vim.bo[buf].modified = mod
end

--- 使える印。{ {id, row, col, end_col, d} }（0始まり）。first_row..last_row（含む）
function M.list(buf, first_row, last_row)
  local out = {}
  if not M.data[buf] then return out end
  local marks = api.nvim_buf_get_extmarks(buf, NS, { first_row or 0, 0 }, { last_row or -1, -1 }, { details = true })
  for _, m in ipairs(marks) do
    local d = M.data[buf][m[1]]
    local det = m[4]
    if d and not det.invalid then
      if d.whole then
        out[#out + 1] = { id = m[1], row = m[2], col = 0, d = d }
      elseif (det.end_row or m[2]) == m[2] and (det.end_col or m[3]) > m[3] then
        out[#out + 1] = { id = m[1], row = m[2], col = m[3], end_col = det.end_col, d = d }
      end
    end
  end
  return out
end

-- 1行を元の形に戻す
local function reveal_line(line, ms)
  for _, m in ipairs(ms) do
    if m.d.kind == 'img' then
      -- 名前を書き換えたら、それはもう画像の行ではない（書いた文字のまま）
      if line == m.d.shown then return m.d.raw end
      return line
    end
  end
  for _, m in ipairs(ms) do
    if m.d.whole then
      local d = m.d
      return rel.format_line({ kind = d.kind, text = line, alias = d.alias, role = d.role, ai = d.ai, file = d.file, anchor = d.anchor, check = d.check })
    end
  end
  table.sort(ms, function(a, b) return a.col > b.col end)
  for _, m in ipairs(ms) do
    if m.end_col <= #line then
      local text = line:sub(m.col + 1, m.end_col)
      local target = m.d.kind == 'url' and m.d.url or rel.target(m.d.file, m.d.anchor)
      line = line:sub(1, m.col) .. '[' .. text .. '](' .. target .. ')' .. line:sub(m.end_col + 1)
    end
  end
  return line
end

--- バッファの行 first..last（1始まり・含む。省略で全部）を、ファイルの形で
function M.reveal(buf, first, last)
  first = first or 1
  if not last or last < 0 then last = api.nvim_buf_line_count(buf) end
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  if not M.data[buf] or #lines == 0 then return lines end
  local by_row = {}
  for _, m in ipairs(M.list(buf, first - 1, last - 1)) do
    by_row[m.row] = by_row[m.row] or {}
    table.insert(by_row[m.row], m)
  end
  for row, ms in pairs(by_row) do
    local i = row - first + 2
    if lines[i] then lines[i] = reveal_line(lines[i], ms) end
  end
  return lines
end

--- 0始まりの row・col にあるリンク（関係の行なら行のどこでも）
function M.at(buf, row, col)
  for _, m in ipairs(M.list(buf, row, row)) do
    if m.d.whole or (col >= m.col and col < m.end_col) then return m end
  end
end

--- 本文の row・col（0始まり）にリンクを入れる。入れた文字の長さを返す
--- 外のウェブページのリンクを入れる
function M.insert_url(buf, row, col, text, url)
  api.nvim_buf_set_text(buf, row, col, row, col, { text })
  return mark(buf, row, col, col + #text, { kind = 'url', url = url }), #text
end

function M.insert(buf, row, col, text, file, anchor)
  api.nvim_buf_set_text(buf, row, col, row, col, { text })
  mark(buf, row, col, col + #text, { kind = 'link', file = file, anchor = anchor })
  return #text
end

--- バッファの中身を、ファイルの形の lines にする（変わった所だけ入れ替えて、隠し直す）。変えたら true
function M.set(buf, new)
  local old = M.reveal(buf)
  local s = 1
  while s <= #old and s <= #new and old[s] == new[s] do s = s + 1 end
  if s > #old and s > #new then return false end
  local eo, en = #old, #new
  while eo >= s and en >= s and old[eo] == new[en] do eo = eo - 1; en = en - 1 end
  local repl = {}
  for i = s, en do repl[#repl + 1] = new[i] end
  api.nvim_buf_set_lines(buf, s - 1, eo, false, repl)
  M.hide(buf, true)
  return true
end

---------------------------------------------------------------------------
-- コピー: レジスタに元の形を入れる（TextYankPost。消すときも、この時はまだ文字が残っている）
---------------------------------------------------------------------------
function M.on_yank(buf)
  local ev = vim.v.event
  if not M.data[buf] or ev.visual and ev.regtype:sub(1, 1) == '\22' then return end
  local s = api.nvim_buf_get_mark(buf, '[')
  local e = api.nvim_buf_get_mark(buf, ']')
  if s[1] == 0 or #M.list(buf, s[1] - 1, e[1] - 1) == 0 then return end
  local lines
  if ev.regtype == 'V' then
    lines = M.reveal(buf, s[1], e[1])
  else
    -- 文字単位: 範囲に丸ごと入っているリンクだけ元の形にする
    local raw = api.nvim_buf_get_lines(buf, s[1] - 1, e[1], false)
    local last = raw[#raw] or ''
    local ecol = math.min(e[2] + #vim.fn.strcharpart(last:sub(e[2] + 1), 0, 1), #last)
    lines = {}
    for i, line in ipairs(raw) do
      local row = s[1] - 2 + i
      local from = (i == 1) and s[2] or 0
      local to = (i == #raw) and ecol or #line
      local inside = {}
      for _, m in ipairs(M.list(buf, row, row)) do
        if not m.d.whole and m.col >= from and m.end_col <= to then
          inside[#inside + 1] = { col = m.col - from, end_col = m.end_col - from, d = m.d }
        end
      end
      lines[i] = reveal_line(line:sub(from + 1, to), inside)
    end
    if table.concat(lines, '\n') == table.concat(ev.regcontents, '\n') then return end
  end
  local reg = ev.regname ~= '' and ev.regname or '"'
  vim.fn.setreg(reg, lines, ev.regtype)
  if ev.regname == '' then
    if ev.operator == 'y' then pcall(vim.fn.setreg, '0', lines, ev.regtype) end
    if vim.o.clipboard:find('unnamedplus', 1, true) then pcall(vim.fn.setreg, '+', lines, ev.regtype) end
  end
end

return M
