-- データ管理（core）に渡すファイルの読み書き。Neovim 版。
local uv = vim.uv
local M = {}

function M.list(dir)
  local out = {}
  local h = uv.fs_scandir(dir)
  if not h then return out end
  while true do
    local name, kind = uv.fs_scandir_next(h)
    if not name then break end
    if kind == 'file' or kind == 'link' then out[#out + 1] = name end
  end
  return out
end

function M.head(path, n)
  local f = io.open(path, 'r')
  if not f then return nil end
  local out = {}
  for line in f:lines() do
    out[#out + 1] = line
    if #out >= n then break end
  end
  f:close()
  return out
end

function M.write(path, lines)
  local tmp = path .. '.ordoch-tmp' -- 書きかけ（同期・索引では無視する）
  local f = assert(io.open(tmp, 'w'))
  f:write(table.concat(lines, '\n'), '\n')
  f:close()
  assert(uv.fs_rename(tmp, path))
end

function M.read(path)
  local f = io.open(path, 'r')
  if not f then return nil end
  local out = {}
  for line in f:lines() do out[#out + 1] = line end
  f:close()
  return out
end

function M.remove(path) return uv.fs_unlink(path) end

function M.mtime(path)
  local st = uv.fs_stat(path)
  if not st then return nil end
  return st.mtime.sec * 1000000000 + st.mtime.nsec
end

function M.exists(path)
  return uv.fs_stat(path) ~= nil
end

return M
