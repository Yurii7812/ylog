-- アイコン（仕様書 6.2）。種類・形・色を1か所で決める。どの画面でも同じものを使う。
-- 形は Nerd Font（Symbols Nerd Font Mono）の Material Design の線のアイコンにそろえる（2026-12-15 作り直し）。
-- 代わりの字は使わない。色は控えめな灰色が基本。意味のある所（タグ・済み・リンク切れ）だけ色。
local M = {}

local GRAY = '#8b929c'
M.list = {
  diary    = { char = '\u{f0ebf}', color = GRAY },      -- 日記（ノート帳）
  group    = { char = '\u{f0256}', color = GRAY },      -- グループ（フォルダ）
  organize = { char = '\u{f08de}', color = GRAY },      -- 整理グループ（編集のフォルダ。幅は実機で確認）
  note     = { char = '\u{f09ee}', color = GRAY },      -- 個別ノート（文書）
  tag      = { char = '\u{f04fc}', color = '#5fa87a' }, -- タグ
  notag    = { char = '\u{f1221}', color = GRAY },      -- 分類不要
  link     = { char = '\u{f0339}', color = GRAY },      -- 通常のリンク（鎖）
  reply    = { char = '\u{f045a}', color = GRAY },      -- リプライ（返信の矢印）
  backlink = { char = '\u{f0042}', color = GRAY },      -- バックリンク（入ってくる矢印）
  parent   = { char = '\u{f005d}', color = GRAY },      -- 上へ（親）
  check    = { char = '\u{f0135}', color = '#5fa87a' }, -- 済み
  uncheck  = { char = '\u{f0131}', color = GRAY },      -- まだ
  broken   = { char = '\u{f033a}', color = '#d06060' }, -- リンク切れ
  search   = { char = '\u{f0349}', color = GRAY },      -- 検索
  settings = { char = '\u{f08bb}', color = GRAY },      -- 設定
  image    = { char = '\u{f0976}', color = GRAY },      -- 画像
  web      = { char = '\u{f059f}', color = GRAY },      -- 地球儀（外のウェブページ）
}

function M.hl(kind) return 'OrdochIcon_' .. kind end
function M.char(kind) return M.list[kind].char end

function M.apply()
  for kind, v in pairs(M.list) do
    vim.api.nvim_set_hl(0, M.hl(kind), { fg = v.color })
  end
end

return M
