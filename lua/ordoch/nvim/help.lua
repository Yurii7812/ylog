-- 画面の一番下の操作説明（仕様書 6.3・2026-12-15 ylog 修正 8）。
-- 操作を覚えるまでの補助。設定（gh）で3つから選ぶ:
--   full  全表示（既定）: その画面・そのモードで使える ylog の操作を全部。1行に入らなければ画面の幅で何行かにする
--   short 簡易表示: 1行だけ。よく使うものではなく、忘れやすい特殊な操作を先に出す
--   off   非表示: 出さない（本文を広く使う）
-- どの表示でも ? で全部を見られる（入らないものはページを送って見る）。
--
-- 出し方: 一番下に行を取っておき（cmdheight を増やす）、その下の方の行に動かない小さな窓（focusable=false）を重ねる。
-- コマンドの入力・お知らせは取っておいた行の一番上に出るので、隠れない。本文の窓は小さくなるだけで、本文には重ならない。
-- ステータスラインやメッセージ欄そのものには書かない（旧 the-note で「不可」と言われたため）。
-- 普通の背景に控えめな灰色・反転しない・スクロールしない。
local M = {}
local api = vim.api

local buf
local wins = {} -- タブごとの窓（浮かぶ窓はタブの中にしか出ないため）

-- 全表示の項目（その画面で使える ylog の操作）。モードごと
M.items = {
  n = { 'gj 今日（Ctrl+J も）', 'ga 名前', 'gt タグ', 'gT 所属の編集', 'gA 表示名',
    'gs 検索', 'gi Index', 'go 整理', 'gn 新しいノート',
    'gp 貼る', 'gC チェック', 'Tab 次のリンク', '] 次の見出し', '[ 前の見出し', 'Enter 開く', 'BS 戻る',
    'Ctrl+K 区切り', 'Ctrl+L 小区切り', 'za たたむ', 'gh 設定', 'g? 全部' },
  i = { '書いている', 'Ctrl+K 区切り', 'Ctrl+L 小区切り', 'Esc 戻る' },
  v = { 'y コピー', 'd 削除', 'gC チェック', 'gn 新しいノート', 'Esc 戻る' },
  c = { 'Enter 実行', 'Esc 戻る' },
}

-- 簡易表示の項目: 忘れやすい特殊な操作を先に（gj・gs・go・gi のようにすぐ覚えるものは後回し）
M.short = {
  n = { 'Ctrl+K 区切り', 'Ctrl+L 小区切り', 'ga 名前', 'gT 所属の編集', 'gA 表示名', 'gn 新しいノート',
    'gC チェック', 'gp 貼る', '] 次の見出し', 'za たたむ', 'gh 設定', 'g? 全部' },
  i = { '書いている', 'Ctrl+K 区切り', 'Ctrl+L 小区切り' },
  v = { 'gC チェック', 'gn 新しいノート' },
  c = { 'Enter 実行', 'Esc 戻る' },
}

local SEP = '  '

local function mode_key()
  local m = api.nvim_get_mode().mode
  local c = m:sub(1, 1)
  if c == 'i' or c == 'R' then return 'i' end
  if c == 'v' or c == 'V' or c == '\22' or c == 's' or c == 'S' then return 'v' end
  if c == 'c' then return 'c' end
  return 'n'
end

local function setting()
  local ok, s = pcall(require, 'ordoch.nvim.settings')
  local v = ok and s.get('help') or 'full'
  if v ~= 'short' and v ~= 'off' then v = 'full' end
  return v
end
M.setting = setting

-- 一時的な説明（候補表示などが開いている間）
local stack = {}
function M.push(items) stack[#stack + 1] = items; vim.schedule(M.update) end
function M.pop() stack[#stack] = nil; vim.schedule(M.update) end

--- 今の画面・モードの項目。which = 'full' | 'short'
--- 画面ごとの説明（Index・グループなど）は vim.b.ordoch_help に { n = {...}, ... }（簡易表示用に short = { n = ... } も置ける）
function M.items_now(which)
  which = which or setting()
  if #stack > 0 then return stack[#stack] end
  local k = mode_key()
  local ok, per_buf = pcall(function() return vim.b.ordoch_help end)
  if ok and per_buf then
    if which == 'short' and per_buf.short and per_buf.short[k] then return per_buf.short[k] end
    if per_buf[k] then return per_buf[k] end
  end
  local list = which == 'short' and M.short or M.items
  return list[k] or M.items[k] or {}
end

local function tr(item) return require('ordoch.nvim.i18n').t(item) end

--- 項目を幅 width の行に詰める（項目は途中で切らない）。{ 行, ... }
function M.wrap(items, width)
  local rows, cur = {}, ''
  for _, item in ipairs(items) do
    item = tr(item)
    local next_text = cur == '' and item or (cur .. SEP .. item)
    if cur ~= '' and vim.fn.strdisplaywidth(next_text) > width - 1 then
      rows[#rows + 1] = cur
      cur = item
    else
      cur = next_text
    end
  end
  if cur ~= '' then rows[#rows + 1] = cur end
  return rows
end

--- 1行に入る所まで（簡易表示・試験用）
function M.current_text(width)
  width = width or vim.o.columns
  local out = ''
  for _, item in ipairs(M.items_now('short')) do
    item = tr(item)
    local next_text = out == '' and item or (out .. SEP .. item)
    if vim.fn.strdisplaywidth(next_text) > width - 1 then break end
    out = next_text
  end
  return out
end

-- 1行に入りきらない分は、? で右へ送る（ページ）。最後まで行ってもう一度 ? を押すと最初に戻る
local page, page_sig = 0, ''
local MORE = '  ? →'
local BACK = '  ? ↺'

local function pages_now()
  local which = setting()
  local items = M.items_now(which == 'short' and 'short' or 'full')
  local width = math.max(vim.o.columns, 10)
  local list = {}
  for _, it in ipairs(items) do if it ~= '? 操作説明' then list[#list + 1] = it end end
  local rows = M.wrap(list, width - vim.fn.strdisplaywidth(MORE) - 8)
  if #rows == 0 then rows = { '' } end
  return rows, table.concat(list, '\n') .. width
end

--- 出す行（いつも1行）
local function lines_now()
  if setting() == 'off' then return {} end
  local rows, sig = pages_now()
  if sig ~= page_sig then page_sig = sig; page = 0 end
  local k = (page % #rows) + 1
  local line = rows[k]
  if #rows > 1 then line = line .. '  ' .. k .. '/' .. #rows .. (k < #rows and MORE or BACK) end
  return { line }
end

--- ? で右へ送る
function M.next_page()
  local rows, sig = pages_now()
  if sig ~= page_sig then page_sig = sig; page = 0 end
  page = (page + 1) % #rows
  M.update()
end

-- 取っておく行の数（いつも1行）
local function reserved_rows()
  return setting() == 'off' and 0 or 1
end

local function close_all()
  for tab, w in pairs(wins) do
    if api.nvim_win_is_valid(w) then pcall(api.nvim_win_close, w, true) end
    wins[tab] = nil
  end
end

function M.update()
  local rows = lines_now()
  local reserve = reserved_rows()
  -- 行を取っておく: 1行目はコマンドの入力・お知らせ、その下が操作説明
  local want_ch = 1 + reserve
  if vim.o.cmdheight ~= want_ch then vim.o.cmdheight = want_ch end
  if reserve == 0 then return close_all() end
  if not (buf and api.nvim_buf_is_valid(buf)) then
    buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = 'hide'
  end
  while #rows < reserve do rows[#rows + 1] = '' end
  rows = { unpack(rows, 1, reserve) }
  local cfg = {
    relative = 'editor',
    row = vim.o.lines - reserve,
    col = 0,
    width = math.max(vim.o.columns, 1),
    height = reserve,
    focusable = false,
    style = 'minimal',
    zindex = 201, -- 200 未満だとコマンド行の上に押し上げられ、200 だとお知らせの欄に隠される（0.12.7 で確かめた）
    noautocmd = true,
  }
  local tab = api.nvim_get_current_tabpage()
  local win = wins[tab]
  if win and api.nvim_win_is_valid(win) and api.nvim_win_get_tabpage(win) == tab then
    cfg.noautocmd = nil
    api.nvim_win_set_config(win, cfg)
  else
    win = api.nvim_open_win(buf, false, cfg)
    vim.wo[win].winhighlight = 'Normal:OrdochHelp,NormalFloat:OrdochHelp'
    wins[tab] = win
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, rows)
end

--- 今出している操作説明の行（試験用）
function M.shown()
  if not (buf and api.nvim_buf_is_valid(buf)) then return {} end
  for _, w in pairs(wins) do
    if api.nvim_win_is_valid(w) then return api.nvim_buf_get_lines(buf, 0, -1, false) end
  end
  return {}
end

---------------------------------------------------------------------------
-- ?: その画面の操作を全部見る（入りきらなければ j/k・Space でページを送る）
---------------------------------------------------------------------------
-- g? の分け方。項目の最初の語（キー）で、機能ごとに
local GROUPS = {
  { '動く', { 'gj', 'Tab', 'S-Tab', ']', '[', '{', '}', '{}', 'BS', 'gg', 'G', 'Enter', 'j/k', '→', '←→' } },
  { '書く', { 'Ctrl+K', 'Ctrl+L', 'Ctrl+J', 'ga', 'gl', 'gr', 'gR', ']c', 'gp', 'gP', 'Ctrl+V', 'za', 'y', 'd', 'gH', 'gz', 'ge', 'gE', '書いている' } },
  { '選ぶ・つなぐ（go）', { 'v', 'V', 'r', 'l', 't', 'T', 'M', 'X', 'R', 'Space', 'Esc', 'q', '選択' } },
  { '整理する', { 'go', 'gt', 'gT', 'gA', 'gi', 'gC', 'gm', 'gM', 'gx', 'gb', 'gB' } },
  { '探す・取り込む', { 'gs', 'gS', 'gn', 'gN', 'Ctrl+G', 'Ctrl+T' } },
  { '設定・ヘルプ', { 'gh', '?', 'g?', 'Esc', 'q', 'Ctrl+X' } },
}

local function group_of(item)
  local key = item:match('^(%S+)')
  for gi, g in ipairs(GROUPS) do
    for _, k in ipairs(g[2]) do if k == key then return gi end end
  end
  return #GROUPS + 1
end

function M.show_all()
  local items = M.items_now('full')
  local width = math.min(vim.o.columns - 4, 120)
  local lines = {}
  local buckets = {}
  local keyspans = {} -- 行 → { {開始, 終わり} } キーの部分
  for _, it in ipairs(items) do
    local gi = group_of(it)
    buckets[gi] = buckets[gi] or {}
    table.insert(buckets[gi], it)
  end
  -- 項目（機能ごと）を横に並べ、その下にキーを縦に並べる。入りきらない列は次の段へ
  local heads = {}
  local cols = {}
  for gi = 1, #GROUPS + 1 do
    local list = buckets[gi]
    if list then
      local w = vim.fn.strdisplaywidth(tr(gi <= #GROUPS and GROUPS[gi][1] or 'そのほか'))
      local items_t = {}
      for _, it in ipairs(list) do
        local t = tr(it)
        items_t[#items_t + 1] = t
        w = math.max(w, vim.fn.strdisplaywidth(t))
      end
      cols[#cols + 1] = { title = tr(gi <= #GROUPS and GROUPS[gi][1] or 'そのほか'), items = items_t, w = w, color = (gi - 1) % 3 + 1 }
    end
  end
  local GAP = 4
  local function pad(t, w) return t .. string.rep(' ', w - vim.fn.strdisplaywidth(t)) end
  local i = 1
  while i <= #cols do
    local band, used = {}, 1
    while i <= #cols and (#band == 0 or used + cols[i].w + GAP <= width) do
      band[#band + 1] = cols[i]
      used = used + cols[i].w + GAP
      i = i + 1
    end
    if #lines > 0 then lines[#lines + 1] = '' end
    -- 見出しの行
    local parts, off, hl = {}, 1, {}
    for _, c in ipairs(band) do
      parts[#parts + 1] = pad(c.title, c.w)
      hl[#hl + 1] = { off, off + #c.title, c.color }
      off = off + #pad(c.title, c.w) + GAP
    end
    lines[#lines + 1] = ' ' .. table.concat(parts, string.rep(' ', GAP))
    heads[#lines] = hl
    -- キーの行
    local rows = 0
    for _, c in ipairs(band) do rows = math.max(rows, #c.items) end
    for r = 1, rows do
      local cells, off2, spans = {}, 1, {}
      for _, c in ipairs(band) do
        local t = c.items[r] or ''
        cells[#cells + 1] = pad(t, c.w)
        local key = t:match('^%S+') or ''
        if key ~= '' then spans[#spans + 1] = { off2, off2 + #key, c.color } end
        off2 = off2 + #pad(t, c.w) + GAP
      end
      lines[#lines + 1] = ' ' .. table.concat(cells, string.rep(' ', GAP))
      keyspans[#lines] = spans
    end
  end
  local height = math.min(#lines, math.max(vim.o.lines - 4, 3))
  local b = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(b, 0, -1, false, lines)
  vim.bo[b].modifiable = false
  vim.bo[b].bufhidden = 'wipe'
  local w = api.nvim_open_win(b, true, {
    relative = 'editor', row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
    col = math.floor((vim.o.columns - width) / 2), width = width, height = height,
    style = 'minimal', border = 'rounded', zindex = 60,
    title = ' ' .. tr('操作説明') .. ' ', title_pos = 'center',
    footer = ' ' .. tr(#lines > height and 'j/k・Space 送る  Esc/q/? 閉じる' or 'Esc/q/? 閉じる') .. ' ', footer_pos = 'center',
  })
  -- 今のページ / 全ページ（1/2 など）。何ページあっても、いつも表示する
  local total = math.max(math.ceil(#lines / height), 1)
  local function show_page()
    if not api.nvim_win_is_valid(w) then return end
    local top = vim.fn.line('w0', w)
    local bottom = vim.fn.line('w$', w)
    local cur = bottom >= #lines and total or math.min(math.floor((top - 1) / height) + 1, total)
    local foot = tr(#lines > height and 'j/k・Space 送る  Esc/q/? 閉じる' or 'Esc/q/? 閉じる')
    api.nvim_win_set_config(w, { footer = ' ' .. cur .. '/' .. total .. '  ' .. foot .. ' ', footer_pos = 'center' })
  end
  show_page()
  api.nvim_create_autocmd({ 'WinScrolled', 'CursorMoved' }, { buffer = b, callback = function() vim.schedule(show_page) end })
  vim.wo[w].winhighlight = 'Normal:Normal,FloatBorder:OrdochHelp,FloatTitle:OrdochHelp,FloatFooter:OrdochHelp'
  vim.wo[w].wrap = false
  local hns = api.nvim_create_namespace('ordoch.help.all')
  for row, hl in pairs(heads) do
    for _, h in ipairs(hl) do api.nvim_buf_set_extmark(b, hns, row - 1, h[1], { end_col = h[2], hl_group = 'OrdochMark1' }) end
  end
  for row, sp in pairs(keyspans) do
    for _, r in ipairs(sp) do api.nvim_buf_set_extmark(b, hns, row - 1, r[1], { end_col = r[2], hl_group = 'OrdochKey' }) end
  end
  local o = { buffer = b, nowait = true }
  local function close() if api.nvim_win_is_valid(w) then api.nvim_win_close(w, true) end end
  for _, k in ipairs({ '<Esc>', 'q', '?', '<CR>' }) do vim.keymap.set('n', k, close, o) end
  vim.keymap.set('n', '<Space>', '<C-f>', o)
  vim.keymap.set('n', 'j', '<C-e>', o)
  vim.keymap.set('n', 'k', '<C-y>', o)
  api.nvim_create_autocmd('WinLeave', { buffer = b, once = true, callback = close })
  M.all_win = w
  return w
end

function M.setup()
  vim.o.laststatus = 0
  vim.o.statusline = ' '
  local g = api.nvim_create_augroup('ordoch.help', { clear = true })
  api.nvim_create_autocmd({ 'ModeChanged', 'VimResized', 'WinEnter', 'BufEnter', 'TabEnter' }, {
    group = g,
    callback = function() vim.schedule(M.update) end,
  })
  M.update()
end

return M
