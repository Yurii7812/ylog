-- 文字の大きさ（設定）。端末の文字の大きさは端末が決めるので、変えられるのは Konsole だけ。
-- やり方: 大きさごとの Konsole のプロファイル（ordoch-<大きさ>）を作り、D-Bus でこのセッションをそれに切り替える。
--   ・Konsole は起動した後に作られたプロファイルを読まないので、初めての大きさは Konsole を開き直すと効く
--   ・終わるときは元のプロファイルに戻す
--   ・色などは元のプロファイルを引き継ぐ（元のプロファイルのファイルを写して、文字の大きさだけ変える）
local M = {}

local orig -- 切り替える前のプロファイルの名前（切り替えていなければ nil）

local function qdbus_bin()
  for _, b in ipairs({ 'qdbus6', 'qdbus', 'qdbus-qt6' }) do
    if vim.fn.executable(b) == 1 then return b end
  end
end

function M.available()
  local s, ses = vim.env.KONSOLE_DBUS_SERVICE, vim.env.KONSOLE_DBUS_SESSION
  return s and s ~= '' and ses and ses ~= '' and qdbus_bin() ~= nil
end

local function call(obj, method, ...)
  local cmd = { qdbus_bin(), vim.env.KONSOLE_DBUS_SERVICE, obj, method, ... }
  local r = vim.system(cmd, { text = true }):wait(3000)
  if r.code ~= 0 then return nil end
  return vim.trim(r.stdout or '')
end

local function session(method, ...) return call(vim.env.KONSOLE_DBUS_SESSION, 'org.kde.konsole.Session.' .. method, ...) end

local function profiles()
  local w = vim.env.KONSOLE_DBUS_WINDOW
  if not w or w == '' then return {} end
  local out = call(w, 'org.kde.konsole.Window.profileList')
  local set = {}
  for name in (out or ''):gmatch('[^\n]+') do set[name] = true end
  return set
end

local function konsole_dir()
  local data = vim.env.XDG_DATA_HOME
  if not data or data == '' then data = vim.fn.expand('~/.local/share') end
  return data .. '/konsole'
end

-- 名前が name のプロファイルのファイル
local function profile_file(name)
  for _, f in ipairs(vim.fn.glob(konsole_dir() .. '/*.profile', true, true)) do
    for _, l in ipairs(vim.fn.readfile(f)) do
      if l == 'Name=' .. name then return f end
    end
  end
end

local function font_family(base_lines)
  for _, l in ipairs(base_lines or {}) do
    local fam = l:match('^Font=([^,]+)')
    if fam then return fam end
  end
  local kg = vim.fn.expand('~/.config/kdeglobals')
  if vim.fn.filereadable(kg) == 1 then
    for _, l in ipairs(vim.fn.readfile(kg)) do
      local fam = l:match('^fixed=([^,]+)')
      if fam then return fam end
    end
  end
  return 'Hack'
end

--- ordoch-<size> のプロファイルを書く（元のプロファイル base を写す）
local function write_profile(size, base)
  local name = require('ordoch.nvim.brand').appname .. '-' .. size
  local bf = base and base ~= '' and profile_file(base)
  local base_lines = bf and vim.fn.readfile(bf) or nil
  local fam = font_family(base_lines)
  local font = fam .. ',' .. size .. ',-1,5,400,0,0,0,0,0,0,0,0,0,0,1'
  local out = {}
  if base_lines then
    local section
    local done_font, done_name = false, false
    for _, l in ipairs(base_lines) do
      local sec = l:match('^%[(.-)%]$')
      if sec then
        if section == 'Appearance' and not done_font then out[#out + 1] = 'Font=' .. font; done_font = true end
        section = sec
      end
      if l:match('^Font=') then l = 'Font=' .. font; done_font = true
      elseif l:match('^Name=') then l = 'Name=' .. name; done_name = true end
      out[#out + 1] = l
    end
    if not done_font then out[#out + 1] = '[Appearance]'; out[#out + 1] = 'Font=' .. font end
    if not done_name then out[#out + 1] = '[General]'; out[#out + 1] = 'Name=' .. name end
  else
    out = { '[Appearance]', 'Font=' .. font, '', '[General]', 'Name=' .. name, 'Parent=FALLBACK/' }
  end
  vim.fn.mkdir(konsole_dir(), 'p')
  vim.fn.writefile(out, konsole_dir() .. '/' .. name .. '.profile')
  return name
end

--- 大きさを当てる。0 なら元に戻す。戻り値: 'ok' | 'restart'（Konsole を開き直すと効く）| 'unsupported'
function M.apply(size)
  if not M.available() then return 'unsupported' end
  if not size or size == 0 then M.restore(); return 'ok' end
  local cur = session('profile')
  if cur == nil then return 'unsupported' end
  if not orig then
    if cur:match('^ordoch%-%d+$') or cur:match('^tsuzuri%-%d+$') then cur = '' end
    orig = cur
  end
  local name = write_profile(size, orig)
  if not profiles()[name] then return 'restart' end
  session('setProfile', name)
  return 'ok'
end

function M.restore()
  if orig == nil or not M.available() then return end
  session('setProfile', orig)
  orig = nil
end

return M
