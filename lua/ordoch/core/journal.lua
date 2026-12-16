-- 日記（日付ノート）を探す・作る（純粋な Lua）
--
-- 日記の印は先頭の YAML の `diary: YYYY-MM-DD`（タイトルを変えても見つかる。旧the-note と同じ）。
-- ファイル名は日付（YYYY-MM-DD.md。2026-12-16 から）。前の14桁の名前は core/diary_migrate が直す。
--
-- fs は外から渡す（機種ごとに違う所）:
--   fs.list(dir)          -> ファイル名の配列
--   fs.head(path, n)      -> 先頭 n 行の配列（無ければ nil）
--   fs.write(path, lines) -> 書き込む
--   fs.exists(path)       -> bool
local M = {}

local function date_of_head(head)
  if not head or head[1] ~= '---' then return nil end
  for i = 2, #head do
    if head[i] == '---' or head[i] == '...' then return nil end
    local d = head[i]:match('^diary:%s*(%d%d%d%d%-%d%d%-%d%d)%s*$')
    if d then return d end
  end
  return nil
end
M.date_of_head = date_of_head

--- vault の中で日付 date（'YYYY-MM-DD'）の日記のファイル名を返す（無ければ nil）
function M.find(fs, vault, date)
  -- 日付の名前（YYYY-MM-DD.md）が正式。前の名前（作った時刻の14桁）の日記も見つける
  if fs.exists(vault .. '/' .. date .. '.md') then return date .. '.md' end
  local names = fs.list(vault)
  table.sort(names)
  for _, name in ipairs(names) do
    if name:match('%.md$') then
      if date_of_head(fs.head(vault .. '/' .. name, 12)) == date then return name end
    end
  end
  return nil
end

--- 新しい日記の中身（タイトルの下に空行を1つ置き、その下の行で書き始める）
function M.template(date)
  return { '---', 'diary: ' .. date, '---', '# ' .. date, '', '' }
end

--- 日付 date の日記のファイル名を返す。無ければ作る。now は os.time() の値（試験用に渡せる）
function M.ensure(fs, vault, date, now)
  local found = M.find(fs, vault, date)
  if found then return found, false end
  local name = date .. '.md'
  fs.write(vault .. '/' .. name, M.template(date))
  return name, true
end

--- 同じ日付の日記が2つできた時（2台で別々に今日の日記を作って同期した時など）、1つにまとめた中身を返す。
--- keep（ファイル名の小さい方）の後ろに other の中身を足す。ブロック・順序・タグ・リンク・リプライはそのまま。
--- other の題の下にあった本文（最初の ## より前）は、区切り（##）を入れて1つのブロックにする。
--- どの端末でまとめても同じ結果になる（中身だけで決まる）。
function M.merge_same_date(keep, other, parse)
  local out = {}
  for _, l in ipairs(keep) do out[#out + 1] = l end
  while #out > 0 and not out[#out]:match('%S') do out[#out] = nil end
  local doc = parse.parse(other)
  local from = doc.title and doc.title.line + 1 or (doc.frontmatter and doc.frontmatter.last + 1 or 1)
  local rest = {}
  for i = from, #other do rest[#rest + 1] = other[i] end
  while #rest > 0 and not rest[1]:match('%S') do table.remove(rest, 1) end
  if #rest == 0 then return out end
  -- 題の名前: keep が日付だけで、other に名前が付いていれば、その名前にする
  local kdoc = parse.parse(keep)
  if kdoc.title and doc.title and kdoc.title.text:match('^%d%d%d%d%-%d%d%-%d%d$')
    and doc.title.text:match('^%d%d%d%d%-%d%d%-%d%d%-.') then
    out[kdoc.title.line] = '# ' .. doc.title.text
  end
  -- ブロック（## で始まる所）ごとに分けて、keep にもう同じ文があるブロックは足さない
  -- （ほかの端末が先にまとめた後で、もう一度まとめる時に、同じ文が二重にならないように）
  local blocks, cur = {}, nil
  for _, l in ipairs(rest) do
    if l:match('^##%f[^#]') or not cur then
      cur = {}
      blocks[#blocks + 1] = cur
      if not l:match('^##%f[^#]') then cur[#cur + 1] = '##'; cur[#cur + 1] = '' end
    end
    cur[#cur + 1] = l
  end
  local whole = table.concat(out, '\n')
  local function body_of(b)
    local t = {}
    for i = 2, #b do t[#t + 1] = b[i] end
    while #t > 0 and not t[#t]:match('%S') do t[#t] = nil end
    while #t > 0 and not t[1]:match('%S') do table.remove(t, 1) end
    return table.concat(t, '\n')
  end
  for _, b in ipairs(blocks) do
    local body = body_of(b)
    local dup = body ~= '' and whole:find(body, 1, true) ~= nil and (b[1] == '##' or whole:find(b[1] .. '\n', 1, true))
    if not dup and (body ~= '' or b[1] ~= '##') then
      while #out > 0 and not out[#out]:match('%S') do out[#out] = nil end
      out[#out + 1] = ''
      for _, l in ipairs(b) do out[#out + 1] = l end
    end
  end
  return out
end

--- 行の中のリンク先 old_file を new_file に変える（[..](old.md) と [..](old.md#名前)）
function M.retarget(line, old_file, new_file)
  local function lit(s) return (s:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')) end
  local rep = new_file:gsub('%%', '%%%%')
  line = line:gsub('%]%(' .. lit(old_file) .. '%)', '](' .. rep .. ')')
  line = line:gsub('%]%(' .. lit(old_file) .. '#', '](' .. rep .. '#')
  return line
end

return M
