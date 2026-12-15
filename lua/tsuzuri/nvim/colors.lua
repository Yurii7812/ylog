-- 色。構造（記号・線・アイコン）にだけ色を付け、内容（タイトル・本文・リンク名）には付けない。
-- 具体的な色の値は後で設定から変えられるようにする（仕様書 6.1）。
local M = {}

M.palette = {
  mark1 = '#e0a458', -- # （ノートのタイトルの記号）
  mark2 = '#6f8fd8', -- ## の記号（ブロック）
  mark3 = '#5fa87a', -- ### の記号（小ブロック）
  help = '#7c7c7c', -- 下の操作説明
  focus = '#3b4252', -- カーソルの乗ったリンクの背景
}

function M.apply()
  local p = M.palette
  local hl = function(name, val) vim.api.nvim_set_hl(0, name, val) end
  hl('Normal', { bg = 'NONE' })
  hl('NonText', { fg = '#444444' })
  hl('TsuzuriMark1', { fg = p.mark1, bold = true })
  hl('TsuzuriMark2', { fg = p.mark2, bold = true })
  hl('TsuzuriMark3', { fg = p.mark3, bold = true })
  hl('TsuzuriHelp', { fg = p.help, bg = 'NONE' })
  hl('TsuzuriFocus', { bg = p.focus, bold = true })
  -- 下の行（ステータスライン）は空のまま普通の背景にする。操作説明はその上に重ねる窓で出す。
  hl('StatusLine', { bg = 'NONE', fg = p.help })
  hl('StatusLineNC', { bg = 'NONE', fg = p.help })
  hl('WinSeparator', { fg = '#444444', bg = 'NONE' })
end

return M
