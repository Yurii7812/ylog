-- ノートの解析（純粋な Lua。vim.* を使わない。画面からも MCP からも将来の GUI からも同じものを使う）
--
-- 記号の決まり（docs/SPEC.md 3.1）
--   #    ノートのタイトル（最初の ## より前にある最初の # だけ）
--   ##   ブロックの区切り。後ろに名前を書いてもよい（## だけなら名前なし）
--   ###  小ブロックの区切り。同上
-- 見出しは ATX 形式（記号のあとに空白か行末）。#### 以降は本文の見出しとして扱い、区切りではない。
-- コードブロック（``` / ~~~）と先頭の YAML（--- で囲む）の中は区切りと見なさない。
--
-- 行番号はすべて 1 始まり。
local M = {}

-- 1 行が見出しなら レベル, 名前（空なら nil）を返す
function M.heading(line)
  local hashes, rest = line:match('^ ? ? ?(#+)(.*)$')
  if not hashes or #hashes > 6 then return nil end
  if rest ~= '' and not rest:match('^%s') then return nil end
  -- 閉じの #（"## 名前 ##"）と前後の空白を取る
  local name = rest:gsub('^%s+', ''):gsub('%s+#+%s*$', ''):gsub('^#+%s*$', ''):gsub('%s+$', '')
  if name == '' then name = nil end
  return #hashes, name
end

local function fence_open(line)
  local ind, mark = line:match('^( ? ? ?)(```+)')
  if not mark then ind, mark = line:match('^( ? ? ?)(~~~+)') end
  if not mark then return nil end
  if mark:sub(1, 1) == '`' and line:sub(#ind + #mark + 1):find('`', 1, true) then return nil end
  return mark
end

local function fence_close(line, open)
  local mark = line:match('^ ? ? ?(' .. (open:sub(1, 1) == '`' and '`' or '~') .. '+)%s*$')
  return mark and #mark >= #open
end

-- 先頭の YAML。{first, last, fields} か nil
local function frontmatter(lines)
  if lines[1] ~= '---' then return nil end
  for i = 2, #lines do
    if lines[i] == '---' or lines[i] == '...' then
      local fields = {}
      for j = 2, i - 1 do
        local k, v = lines[j]:match('^([%w_%-]+):%s*(.-)%s*$')
        if k then fields[k] = v end
      end
      return { first = 1, last = i, fields = fields }
    end
  end
  return nil
end

--- lines（文字列の配列）を解析する。
--- 戻り値:
---   { frontmatter = {first,last,fields} | nil,
---     title = {line, text} | nil,
---     blocks = { {kind='intro'|'block', line=見出しの行|nil, name, first, last,
---                 subs = { {line, name, first, last} } } },
---     headings = { [行番号] = {level, name} } }
--- intro は最初の ## より前の本文（タイトルの後）。本文が空でも、## が無くても1つ作る。
function M.parse(lines)
  local doc = { blocks = {}, headings = {} }
  local fm = frontmatter(lines)
  doc.frontmatter = fm
  local start = fm and fm.last + 1 or 1

  local intro = { kind = 'intro', first = start, subs = {} }
  doc.blocks[1] = intro
  local cur, sub = intro, nil
  local fence = nil

  local function close_sub(at)
    if sub then sub.last = at; sub = nil end
  end

  for i = start, #lines do
    local line = lines[i]
    if fence then
      if fence_close(line, fence) then fence = nil end
    else
      local open = fence_open(line)
      if open then
        fence = open
      else
        local level, name = M.heading(line)
        if level == 1 and not doc.title and cur == intro then
          doc.title = { line = i, text = name or '' }
          doc.headings[i] = { level = 1, name = name }
          intro.first = i + 1
        elseif level == 2 then
          close_sub(i - 1)
          cur.last = i - 1
          cur = { kind = 'block', line = i, name = name, first = i, subs = {} }
          doc.blocks[#doc.blocks + 1] = cur
          doc.headings[i] = { level = 2, name = name }
        elseif level == 3 then
          close_sub(i - 1)
          sub = { line = i, name = name, first = i }
          cur.subs[#cur.subs + 1] = sub
          doc.headings[i] = { level = 3, name = name }
        end
      end
    end
  end
  close_sub(#lines)
  cur.last = #lines
  if intro.last == nil then intro.last = #lines end
  return doc
end

--- 行 lnum を含むブロックと小ブロック（無ければ nil）
function M.at(doc, lnum)
  local block
  for _, b in ipairs(doc.blocks) do
    if lnum >= b.first and lnum <= math.max(b.last, b.first) then block = b end
  end
  if not block then return nil, nil end
  for _, s in ipairs(block.subs) do
    if lnum >= s.first and lnum <= s.last then return block, s end
  end
  return block, nil
end

--- ブロック（または小ブロック）の本文の行（見出しの行と、中の ### 以降を除く）
function M.body(lines, unit)
  local from = unit.line and unit.line + 1 or unit.first
  local to = unit.last
  if unit.subs and unit.subs[1] then to = unit.subs[1].line - 1 end
  local out = {}
  for i = from, to do out[#out + 1] = lines[i] end
  return out
end

return M
