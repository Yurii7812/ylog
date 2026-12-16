-- ノーマルモードに入ったら日本語入力を切って英語入力にする（仕様 3.4）。
-- OS・入力方式ごとに道具が違う。無い・失敗したときは何もしない（入力を妨げない）。
local M = {}

local function cmd_for()
  if vim.fn.has('win32') == 1 then
    if vim.fn.executable('im-select.exe') == 1 then return { 'im-select.exe', '1033' } end
  elseif vim.fn.has('mac') == 1 then
    if vim.fn.executable('im-select') == 1 then return { 'im-select', 'com.apple.keylayout.ABC' } end
  else
    if vim.fn.executable('fcitx5-remote') == 1 then return { 'fcitx5-remote', '-c' } end
    if vim.fn.executable('fcitx-remote') == 1 then return { 'fcitx-remote', '-c' } end
    if vim.fn.executable('ibus') == 1 then return { 'ibus', 'engine', 'xkb:us::eng' } end
  end
end

function M.to_english()
  -- 試験・自動の実行では、本物の入力方式（fcitx5 など）に触らない。利用者が日本語を打っている最中に英語へ切り替わってしまうため
  if vim.env.ORDOCH_NO_IME and vim.env.ORDOCH_NO_IME ~= '' then return end
  local c = M.cmd
  if c == nil then c = cmd_for() or false; M.cmd = c end
  if not c then return end
  pcall(vim.system, c, { detach = false }, function() end)
end

function M.setup()
  local g = vim.api.nvim_create_augroup('ordoch.ime', { clear = true })
  vim.api.nvim_create_autocmd('InsertLeave', { group = g, callback = M.to_english })
  vim.api.nvim_create_autocmd('FocusGained', { group = g, callback = function()
    if vim.api.nvim_get_mode().mode:sub(1, 1) == 'n' then M.to_english() end
  end })
end

return M
