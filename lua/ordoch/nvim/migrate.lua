-- 名前を変えた時（tsuzuri → yurii-log）の引き継ぎ。ノート（Markdown）は1文字も書き換えない。
--   ・設定: ~/.config/tsuzuri/settings.json があり、新しい設定がまだ無ければ写す（元は残す）
--   ・ノートの置き場: 設定に置き場が無く、前の既定の置き場（~/tsuzuri-notes）があれば、そこをそのまま使う（動かさない）
--   ・vault の管理フォルダ: .tsuzuri があり .ordoch が無ければ、名前を .ordoch に変える（ゴミ箱・キャッシュもそのまま）。
--     前の tsuzuri がまだ動いていれば（ロックが生きていれば）触らない
local brand = require('ordoch.nvim.brand')
local M = {}
local uv = vim.uv

local function config_home() return vim.env.XDG_CONFIG_HOME or (vim.env.HOME .. '/.config') end

function M.old_settings_file() return config_home() .. '/' .. brand.old.appname .. '/settings.json' end

--- 新しい設定が無ければ、前の設定を写す。写したら true
function M.settings(new_file)
  if uv.fs_stat(new_file) then return false end
  local old = M.old_settings_file()
  if not uv.fs_stat(old) then return false end
  vim.fn.mkdir(vim.fn.fnamemodify(new_file, ':h'), 'p')
  return uv.fs_copyfile(old, new_file) == true
end

--- 設定に置き場が無い時の既定の置き場。前の既定の置き場があればそれ
function M.default_vault()
  local old = vim.fs.normalize(brand.old.default_vault)
  local new = vim.fs.normalize(brand.default_vault)
  if not uv.fs_stat(new) and uv.fs_stat(old) then return brand.old.default_vault end
  return brand.default_vault
end

--- vault の管理フォルダを引き継ぐ。戻り値: true か false, 理由
function M.vault(vault)
  local old = vault .. '/' .. brand.old.meta_dir
  local new = vault .. '/' .. brand.meta_dir
  if not uv.fs_stat(old) then return true end
  -- 前の tsuzuri が開いている間は触らない
  local f = io.open(old .. '/lock', 'r')
  if f then
    local pid = tonumber((f:read('*l') or ''):match('%d+'))
    f:close()
    if pid and pid ~= vim.fn.getpid() and require('ordoch.nvim.lock').alive(pid) then
      return false, require('ordoch.nvim.i18n').t('前の版（tsuzuri）がこのノートを開いています。閉じてから開いてください')
    end
    os.remove(old .. '/lock')
  end
  if not uv.fs_stat(new) then
    local ok = uv.fs_rename(old, new)
    return ok == true or ok == 0 or ok ~= nil
  end
  -- 両方ある: 前のゴミ箱の中身だけ移す（同じ名前があれば残す）。残りは前のフォルダのまま
  local trash = old .. '/trash'
  if uv.fs_stat(trash) then
    vim.fn.mkdir(new .. '/trash', 'p')
    for name in vim.fs.dir(trash) do
      if not uv.fs_stat(new .. '/trash/' .. name) then uv.fs_rename(trash .. '/' .. name, new .. '/trash/' .. name) end
    end
  end
  return true
end

return M
