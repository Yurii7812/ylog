-- 画面の一番下の操作説明（仕様書 6.3）。どんなときも常に出す。
-- 1行・普通の背景に控えめな灰色・反転しない・スクロールしない。
-- ステータスラインの行を空にして、その上に動かない小さな窓を重ねて出す
-- （旧the-note で「ステータスラインやメッセージ欄に出すのは不可」と言われたため、それらは使わない）。
local M = {}

local buf
local wins = {} -- タブごとの窓（浮かぶ窓はタブの中にしか出ないため）
-- 項目の配列。画面の幅に入る所までを出す（はみ出した項目は丸ごと省く。途中で切らない）
M.items = {
  n = { 'gj 今日', 'gk 区切り', 'gK 小区切り', 'ga 名前', 'gt タグ', 'gl リンク', 'gr リプライ', 'gs 検索', 'go 整理', 'gi Index',
    'Tab 次のリンク', '] 次の見出し', 'Enter 開く', 'BS 戻る', 'gA 小ブロックの名前', 'gT タグの編集', 'gR 今日にリプライ', 'gc 連なり', 'gn 資料', 'gp 貼る', 'gC チェック', 'za たたむ' },
  i = { '書いている', 'Ctrl+K 区切り', 'Ctrl+L 小区切り', 'Ctrl+J 今日の最後に区切り', 'Esc 戻る' },
  v = { 'y コピー', 'd 削除', 'gC チェック', 'Esc 戻る' },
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

-- 一時的な説明（候補表示などが開いている間）
local stack = {}
function M.push(items) stack[#stack + 1] = items; vim.schedule(M.update) end
function M.pop() stack[#stack] = nil; vim.schedule(M.update) end

-- 画面ごとの説明（Index・グループなど）は vim.b.tsuzuri_help に { n = {...}, ... } で置く
local function items_now()
  if #stack > 0 then return stack[#stack] end
  local k = mode_key()
  local ok, per_buf = pcall(function() return vim.b.tsuzuri_help end)
  if ok and per_buf and per_buf[k] then return per_buf[k] end
  return M.items[k]
end

function M.current_text(width)
  width = width or vim.o.columns
  local out = ''
  for _, item in ipairs(items_now()) do
    item = require('tsuzuri.nvim.i18n').t(item)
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
  local tab = vim.api.nvim_get_current_tabpage()
  local win = wins[tab]
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == tab then
    cfg.noautocmd = nil
    vim.api.nvim_win_set_config(win, cfg)
  else
    win = vim.api.nvim_open_win(buf, false, cfg)
    vim.wo[win].winhighlight = 'Normal:TsuzuriHelp,NormalFloat:TsuzuriHelp'
    wins[tab] = win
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
  vim.api.nvim_create_autocmd({ 'ModeChanged', 'VimResized', 'WinEnter', 'BufEnter', 'TabEnter' }, {
    group = g,
    callback = function() vim.schedule(M.update) end,
  })
  M.update()
end

return M
