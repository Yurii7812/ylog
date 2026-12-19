-- 設定（~/.config/ordoch/settings.json。前の ~/.config/tsuzuri から引き継ぐ）。仕様書 19。
-- 値の種類は少なく保つ。分からない値・壊れたファイルは既定に戻す（起動できなくならないように）。
local M = {}

M.defaults = {
  vault = '~/ordoch-notes',   -- ノートの置き場（前の ~/tsuzuri-notes があればそれ。load で決める）
  lang = 'ja',                -- 画面の言葉: ja / en
  font_size = 0,              -- 文字の大きさ（0 は端末のまま）。Konsole だけ変えられる
  help = 'full',              -- 下の操作説明: full（全表示）/ short（簡易表示）/ off（非表示）
  organize_suffix = '',       -- 整理グループの名前の終わり（空なら言語ごとの既定: -整理 / -organize）
  roles = { 'キーワード' },   -- 登録した役割（構成・結論は初めからある）
  gs_start = 'ops',           -- gs を開いた時の状態: ops（操作モード）/ input（入力モード）
  line_times = false,         -- 各行に書いた時刻を右端に薄く出す（記録は常に取る）
  open_app = '',              -- ge で開くアプリ（コマンドやアプリ名。空なら、その OS の既定のアプリ）
  export_dir = '~/ylog-exports', -- gE で書き出した HTML を置くフォルダ
  image_width = 50,           -- 貼り付けた画像の初めの大きさ（本文の表示領域に対する %）
  url_title = true,           -- URL を貼ったとき、ページの題を取ってきて名前にする
  tidy_blank = true,          -- 10秒ごとに（ノーマルモードの時だけ）、続けて2つ以上並んだ余分な空行を1つにする（コードの中は除く）
  welcome_done = false,       -- 初回のチュートリアル（言語の選択から）を始めたか
  tutorial_done = false,      -- チュートリアルを最後まで終えたか（終えるまで true にしない）
  tutorial_step = 0,          -- チュートリアルの次の段階（0 はまだ始めていない）
  tutorial_paused = false,    -- gq でやめた（次の起動では自動で続けない）
  sync = {},                  -- 同期（この端末だけの設定）: mode = off/folder/rclone, folder, remote, interval
  mcp = {},                   -- MCP: mode = off/local/remote, perm = read/journal/organize, port, domain
  backup = {},                -- バックアップ: keep_days（ノート全体の控えを残す日数）, history（前の版を残すか）
}

M.values = vim.deepcopy(M.defaults)

function M.file()
  return vim.fn.stdpath('config') .. '/settings.json'
end

local ok_conf
function M.load()
  local migrate = require('ordoch.nvim.migrate')
  migrate.settings(M.file())
  M.values = vim.deepcopy(M.defaults)
  M.values.vault = migrate.default_vault()
  local f = io.open(M.file(), 'r')
  if not f then return M.values end
  local ok, conf = pcall(vim.json.decode, f:read('*a'))
  f:close()
  ok_conf = ok
  if ok and type(conf) == 'table' then
    for k, v in pairs(conf) do
      if M.defaults[k] ~= nil and type(v) == type(M.defaults[k]) then M.values[k] = v end
    end
  end
  if M.values.lang ~= 'ja' and M.values.lang ~= 'en' then M.values.lang = 'ja' end
  if M.values.help ~= 'full' and M.values.help ~= 'short' and M.values.help ~= 'off' then M.values.help = 'full' end
  -- 前の版（起動画面があった頃）で使っていた人は、初回の画面を出さない
  if ok_conf and type(conf) == 'table' and conf.welcome_done == nil and (conf.tutorial_done or conf.start_screen ~= nil) then
    M.values.welcome_done = true
  end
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
