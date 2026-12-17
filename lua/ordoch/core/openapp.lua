-- gm: ノートを外のアプリで開く（純粋な Lua）。アプリを選ぶ画面が出ないよう、決めたアプリを直接起動する。
--   app が空なら、その OS の既定のアプリ（Linux xdg-open・macOS open・Windows start）。
--   決めたアプリは新しく起動する（macOS では「アプリ名」なら open -a で前に出す）。
local M = {}

--- 起動のしかた。{ argv = { ... }, shell = true|nil }。osname = 'linux' | 'darwin' | 'windows'
function M.argv(app, file, osname)
  app = (app or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if osname == 'windows' then
    if app == '' then return { 'cmd.exe', '/c', 'start', '', file } end
    return { 'cmd.exe', '/c', 'start', '', app, file }
  elseif osname == 'darwin' then
    if app == '' then return { 'open', file } end
    -- 「Typora」のような名前は open -a（前に出る）。パスやコマンド（/ を含む）はそのまま起動
    if not app:find('[/%s]') then return { 'open', '-a', app, file } end
    return { 'sh', '-c', app .. ' "$1" >/dev/null 2>&1 &', 'sh', file }
  end
  if app == '' then return { 'xdg-open', file } end
  -- 別のプロセスとして切り離して起動（ylog を閉じても、アプリは残る）
  return { 'sh', '-c', 'setsid -f ' .. app .. ' "$1" >/dev/null 2>&1 </dev/null', 'sh', file }
end

return M
