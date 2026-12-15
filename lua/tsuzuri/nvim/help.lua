-- 画面の一番下の操作説明（仕様書 6.3）。どんなときも常に出す。
-- 1行・普通の背景に控えめな灰色・反転しない・スクロールしない。
-- ステータスラインの行を空にして、その上に動かない小さな窓を重ねて出す
-- （旧the-note で「ステータスラインやメッセージ欄に出すのは不可」と言われたため、それらは使わない）。
local M = {}

local buf, win
-- 項目の配列。画面の幅に入る所までを出す（はみ出した項目は丸ごと省く。途中で切らない）
M.items = {
  n = { 'gj 今日', 'gk 区切り', 'gK 小区切り', 'ga 名前', 'gA 小ブロックの名前', 'i 書く' },
  i = { '書いている', 'Ctrl+K 区切り', 'Ctrl+L 小区切り', 'Ctrl+J 今日の最後に区切り', 'Esc 戻る' },
  v = { 'y コピー', 'd 削除', 'Esc 戻る' },
  c = { 'Enter 実行', 'Esc 戻る' },
}
local SEP = '  '

local function mode_key()
  local m = vim.api.nvim_get_mode().mode
  local c = m:sub(1, 1)
  if c == 'i' or c == 'R' then return 'i' end
  if c == 'v' or c == 'V' or c == '\22' or c == 's' or c == 'S' then return 'v' end
  if c == 'c' then return 'c' end
  return 'n'
end

function M.current_text(width)
  width = width or vim.o.columns
  local out = ''
  for _, item in ipairs(M.items[mode_key()]) do
    local next_text = out == '' and item or (out .. SEP .. item)
    if vim.fn.strdisplaywidth(next_text) > width - 1 then break end
    out = next_text
  end
  return out
end

local function ensure()
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = 'hide'
  end
  local cfg = {
    relative = 'editor',
    row = vim.o.lines - vim.o.cmdheight - 1,
    col = 0,
    width = math.max(vim.o.columns, 1),
    height = 1,
    focusable = false,
    style = 'minimal',
    zindex = 40,
    noautocmd = true,
  }
  if win and vim.api.nvim_win_is_valid(win) then
    cfg.noautocmd = nil
    vim.api.nvim_win_set_config(win, cfg)
  else
    win = vim.api.nvim_open_win(buf, false, cfg)
    vim.wo[win].winhighlight = 'Normal:TsuzuriHelp,NormalFloat:TsuzuriHelp'
  end
end

function M.update()
  ensure()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { M.current_text() })
end

function M.setup()
  vim.o.laststatus = 3
  vim.o.statusline = ' '
  local g = vim.api.nvim_create_augroup('tsuzuri.help', { clear = true })
  vim.api.nvim_create_autocmd({ 'ModeChanged', 'VimResized', 'WinEnter', 'BufEnter' }, {
    group = g,
    callback = function() vim.schedule(M.update) end,
  })
  M.update()
end

return M
