-- アプリの名前（ここだけで決める。名前を変える時はこのファイルと bin/ の起動コマンドを変える）
-- 正式名称 ORDOCH（Ordo ab Chao）。2026-12-15 tsuzuri から改名。
local M = {
  name = 'ORDOCH',            -- 画面に出す名前
  motto = 'Ordo ab Chao',     -- 名前の由来（初回の画面に出す）
  command = 'ordoch',         -- 起動コマンド
  appname = 'ordoch',         -- 設定・データの置き場の名前（~/.config/ordoch など）
  meta_dir = '.ordoch',       -- vault の中の管理フォルダ（Markdown とは別）
  default_vault = '~/ordoch-notes',
  -- 前の名前（移す時に読む）
  old = { appname = 'tsuzuri', meta_dir = '.tsuzuri', default_vault = '~/tsuzuri-notes' },
}
return M
