-- 設定（~/.config/tsuzuri/settings.json）。仕様書 19。
-- 値の種類は少なく保つ。分からない値・壊れたファイルは既定に戻す（起動できなくならないように）。
local M = {}

M.defaults = {
  vault = '~/tsuzuri-notes',  -- ノートの置き場
  lang = 'ja',                -- 画面の言葉: ja / en
  font_size = 0,              -- 文字の大きさ（0 は端末のまま）。Konsole だけ変えられる
  start_screen = true,        -- 起動画面を出す（false なら すぐ今日の日記）
  tutorial_done = false,      -- 初回のチュートリアルを終えたか
}

M.values = vim.deepcopy(M.defaults)

function M.file()
  return vim.fn.stdpath('config') .. '/settings.json'
end

function M.load()
  M.values = vim.deepcopy(M.defaults)
  local f = io.open(M.file(), 'r')
  if not f then return M.values end
  local ok, conf = pcall(vim.json.decode, f:read('*a'))
  f:close()
  if ok and type(conf) == 'table' then
    for k, v in pairs(conf) do
      if M.defaults[k] ~= nil and type(v) == type(M.defaults[k]) then M.values[k] = v end
    end
  end
  if M.values.lang ~= 'ja' and M.values.lang ~= 'en' then M.values.lang = 'ja' end
  return M.values
end

function M.get(k) return M.values[k] end

function M.set(k, v)
  M.values[k] = v
  M.save()
end

function M.save()
  vim.fn.mkdir(vim.fn.fnamemodify(M.file(), ':h'), 'p')
  local tmp = M.file() .. '.tmp'
  local f = assert(io.open(tmp, 'w'))
  f:write(vim.json.encode(M.values))
  f:close()
  os.rename(tmp, M.file())
end

return M
