-- OS の違い（Linux・macOS・Windows）。外の道具（ngrok・rclone）を入れる時の名前や形に使う。
local M = {}

local sys = (vim.uv.os_uname().sysname or ''):lower()
M.name = sys:find('windows', 1, true) and 'windows' or sys:find('darwin', 1, true) and 'darwin' or 'linux'
M.is_windows = M.name == 'windows'

--- 実行ファイル名（Windows は .exe）
function M.exe(name) return M.is_windows and (name .. '.exe') or name end

--- CPU: 'arm64' | 'amd64'
function M.arch()
  local m = (vim.uv.os_uname().machine or ''):lower()
  return (m:find('aarch64', 1, true) or m:find('arm64', 1, true)) and 'arm64' or 'amd64'
end

--- 実行ビットを付ける（Windows では要らない）
function M.chmod_x(path)
  if not M.is_windows then vim.uv.fs_chmod(path, 493) end
end

return M
