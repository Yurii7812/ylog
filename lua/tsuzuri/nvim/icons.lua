-- アイコン（仕様書 6.2）。種類・形・色を1か所で決める。どの画面でも同じものを使う。
-- 形は Nerd Font（Symbols Nerd Font Mono）の本物のアイコン。代わりの字は使わない。
local M = {}

M.list = {
  diary    = { char = '\u{f02d}', color = '#d6a35c' }, -- 日記（本）
  group    = { char = '\u{f07b}', color = '#c9a03f' }, -- グループ（フォルダ）
  note     = { char = '\u{f0f6}', color = '#9aa5b1' }, -- 個別ノート
  tag      = { char = '\u{f02b}', color = '#5fa87a' }, -- タグ
  link     = { char = '\u{f0c1}', color = '#6f8fd8' }, -- 通常のリンク
  reply    = { char = '\u{f112}', color = '#b48ead' }, -- リプライ
  backlink = { char = '\u{f090}', color = '#7f9fb8' }, -- バックリンク
  parent   = { char = '\u{f148}', color = '#9aa5b1' }, -- 親グループ
  check    = { char = '\u{f046}', color = '#5fa87a' }, -- チェック済み
  uncheck  = { char = '\u{f096}', color = '#9aa5b1' }, -- 未チェック
  broken   = { char = '\u{f127}', color = '#d06060' }, -- リンク切れ
}

function M.hl(kind) return 'TsuzuriIcon_' .. kind end
function M.char(kind) return M.list[kind].char end

function M.apply()
  for kind, v in pairs(M.list) do
    vim.api.nvim_set_hl(0, M.hl(kind), { fg = v.color })
  end
end

return M
