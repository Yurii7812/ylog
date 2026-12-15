-- 二重起動の防止（仕様書 22）。vault の管理フォルダ（.ordoch）の lock に、使っている Neovim のプロセス番号を書く。
-- 書いてあるプロセスがもう動いていなければ（異常終了の残り）、引き継ぐ。
local M = {}

local held -- 今持っているロックのファイル

local function path_of(vault) return vault .. '/' .. require('ordoch.nvim.brand').meta_dir .. '/lock' end

function M.alive(pid)
  if not pid then return false end
  local ok = vim.uv.kill(pid, 0)
  if ok ~= 0 and ok ~= true then return false end
  -- 番号が別のプロセスに使い回されていないか（Neovim か）
  local f = io.open('/proc/' .. pid .. '/cmdline', 'rb')
  if not f then return true end
  local cmd = f:read('*a') or ''
  f:close()
  return cmd:find('nvim', 1, true) ~= nil
end

--- 取る。取れなければ false と、持っているプロセスの番号
function M.acquire(vault)
  local p = path_of(vault)
  vim.fn.mkdir(vim.fn.fnamemodify(p, ':h'), 'p')
  local f = io.open(p, 'r')
  if f then
    local pid = tonumber((f:read('*l') or ''):match('%d+'))
    f:close()
    if pid and pid ~= vim.fn.getpid() and M.alive(pid) then return false, pid end
  end
  local w = assert(io.open(p, 'w'))
  w:write(tostring(vim.fn.getpid()) .. '\n')
  w:close()
  held = p
  return true
end

function M.release()
  if not held then return end
  local f = io.open(held, 'r')
  local pid = f and tonumber((f:read('*l') or ''):match('%d+'))
  if f then f:close() end
  if pid == vim.fn.getpid() then os.remove(held) end
  held = nil
end

return M
