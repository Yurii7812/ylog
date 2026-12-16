-- 日記のファイル名を日付にそろえる（起動時に必要なときだけ。何もなければ何もしない）。
-- 先に vault 全体を .ordoch/premigrate/ にバックアップしてから直す。バックアップが取れなければ直さない。
local M = {}

function M.run(vault)
  local fs = require('ordoch.nvim.fs')
  local core = require('ordoch.core.diary_migrate')
  local plan = core.plan(fs, vault)
  if #plan == 0 then return nil end
  local brand = require('ordoch.nvim.brand')
  local dir = vault .. '/' .. brand.meta_dir .. '/premigrate'
  vim.fn.mkdir(dir, 'p')
  local file = dir .. '/' .. os.date('%Y-%m-%d_%H%M%S') .. '.tar.gz'
  local r = vim.system({ 'tar', '-czf', file, '--exclude=./' .. brand.meta_dir, '-C', vault, '.' }, {}):wait()
  if r.code ~= 0 or vim.fn.getfsize(file) <= 0 then
    vim.notify('日記の名前の移行をやめました（バックアップが取れませんでした）', vim.log.levels.WARN)
    return nil
  end
  local res = core.run(fs, vault, require('ordoch.core.parse'), plan)
  res.backup = file
  return res
end

return M
