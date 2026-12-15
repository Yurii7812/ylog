-- 日記（日付ノート）を探す・作る（純粋な Lua）
--
-- 日記の印は先頭の YAML の `diary: YYYY-MM-DD`（タイトルを変えても見つかる。旧the-note と同じ）。
-- ファイル名は作った時刻の14桁（旧the-note と同じ形。旧 vault のリンク [..](ID.md) と揃える）。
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
  now = now or os.time()
  local name
  repeat
    name = os.date('%Y%m%d%H%M%S', now) .. '.md'
    now = now + 1
  until not fs.exists(vault .. '/' .. name)
  fs.write(vault .. '/' .. name, M.template(date))
  return name, true
end

return M
