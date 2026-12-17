-- 初回の画面と設定（gh）。2026-12-15 ylog 修正 2・9。
--   ・独立したホーム画面は無い。ふだんの起動はすぐ今日の日記
--   ・初めての起動だけ、真ん中に ylog の大きな文字と「Ordo ab Chao」。Enter で初期設定とチュートリアルへ
--   ・gh で設定を直接開く。閉じると、開く前の画面とカーソルの位置に戻る
--   ・設定の項目ごとに「何のための設定か・どう使うか」を下に出す。同期・MCP・バックアップ・チュートリアルは詳しい画面へ
local settings = require('ordoch.nvim.settings')
local i18n = require('ordoch.nvim.i18n')
local help = require('ordoch.nvim.help')
local brand = require('ordoch.nvim.brand')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.start')
local T = i18n.t

local function en() return i18n.lang() == 'en' end
local function L(ja, en_text) return en() and en_text or ja end

---------------------------------------------------------------------------
-- 選べる行だけを j/k で動く画面。items = { {text, right=, desc=, action=, left=, rightkey=} }
-- opts: center_h, center_v, select, help, keys, title_lines（上に出す行）, on_close
---------------------------------------------------------------------------
-- 行頭に来てはいけない文字（句読点・閉じ括弧など）
local NO_HEAD = {}
for _, c in ipairs(vim.fn.split('、。，．・：；？！）」』】〕｝〉》ー…‥ぁぃぅぇぉっゃゅょァィゥェォッャュョ,.:;?!)]}', '\\zs')) do NO_HEAD[c] = true end

--- 表示の幅 width で折り返す。英数字の語は途中で切らない。句読点は行頭に置かない（前の行の終わりにぶら下げる）
local function wrap_text(s, width)
  local out = {}
  for _, para in ipairs(vim.split(s or '', '\n', { plain = true })) do
    if para == '' then out[#out + 1] = '' end
    -- 語に分ける: 英数字の続き（と後ろの空白）・それ以外は1文字
    local toks = {}
    for _, ch in ipairs(vim.fn.split(para, '\\zs')) do
      local last = toks[#toks]
      if last and ch:match('^[%w%p]$') and not NO_HEAD[ch] and last:match('[%w%p]$') and not last:match('%s$') then
        toks[#toks] = last .. ch
      elseif last and ch == ' ' and last:match('[%w%p]$') then
        toks[#toks] = last .. ch
      else
        toks[#toks + 1] = ch
      end
    end
    local cur = ''
    for _, tk in ipairs(toks) do
      local first = vim.fn.strcharpart(tk, 0, 1)
      if cur ~= '' and vim.fn.strdisplaywidth(cur .. tk) > width and not NO_HEAD[first] then
        out[#out + 1] = (cur:gsub('%s+$', ''))
        cur = tk:gsub('^%s+', '')
      else
        cur = cur .. tk
      end
    end
    if cur ~= '' then out[#out + 1] = cur end
  end
  return out
end
M.wrap_text = wrap_text

local last_idx = {} -- 画面ごとに、最後に選んでいた項目（開き直しても選んだ所に居続けるため）

local function menu(name, header, items, opts)
  opts = opts or {}
  local buf = vim.fn.bufnr('ordoch://' .. name)
  -- 同じ画面を開き直す時（設定を変えた・実行した直後）は、選んでいた項目のまま。別の所から来た時だけ opts.select
  local refresh_same = buf ~= -1 and api.nvim_get_current_buf() == buf and last_idx[name] ~= nil
  if buf == -1 then
    buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(buf, 'ordoch://' .. name)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  api.nvim_set_current_buf(buf)
  vim.wo.wrap = false
  local idx = math.max(1, math.min(refresh_same and last_idx[name] or opts.select or 1, #items))
  local rows -- 行番号 → 項目の番号
  local desc_page, desc_chunks = 0, 1
  local function build()
    local width = api.nvim_win_get_width(0)
    local lines, heads = { '' }, {}
    rows = {}
    for _, h in ipairs(header) do
      lines[#lines + 1] = '  ' .. h
      heads[#lines] = #heads == 0 and 'title' or 'sub'
      heads[#heads + 1] = true
    end
    lines[#lines + 1] = ''
    local label_w = 0
    for _, it in ipairs(items) do label_w = math.max(label_w, vim.fn.strdisplaywidth(it.text)) end
    local marks = {}
    for i, it in ipairs(items) do
      -- 項目の番号（数字キーでその項目へ動く）
      local num = string.format('%' .. #tostring(#items) .. 'd ', i)
      local text = '  ' .. num .. it.text
      local right
      if it.right then
        right = it.right
        text = text .. string.rep(' ', label_w - vim.fn.strdisplaywidth(it.text) + 4) .. right
      end
      lines[#lines + 1] = text
      rows[#lines] = i
      marks[#lines] = { s = 2 + #num, e = 2 + #num + #it.text, right = right }
    end
    -- 選んでいる項目の説明は1行だけ。全文は ? で右に出す
    local desc = items[idx] and items[idx].desc
    local desc_first
    desc_chunks = 1
    if desc and desc ~= '' then
      lines[#lines + 1] = ''
      lines[#lines + 1] = '  ' .. string.rep('─', math.min(width - 4, 60))
      desc_first = #lines + 1
      -- 1行に収まらない分は、? で右へ送る（もう一度押すと最初に戻る）
      local full = (items[idx].desc:gsub('\n', ' '))
      local room = math.max(width - 8, 10)
      local chunks, cur = {}, ''
      for _, ch in ipairs(vim.fn.split(full, '\\zs')) do
        if vim.fn.strdisplaywidth(cur .. ch) > room then chunks[#chunks + 1] = cur; cur = '' end
        cur = cur .. ch
      end
      chunks[#chunks + 1] = cur
      desc_chunks = #chunks
      local k = (desc_page % #chunks) + 1
      lines[#lines + 1] = '  ' .. (k > 1 and '… ' or '') .. chunks[k] .. (k < #chunks and ' …' or '') .. (#chunks > 1 and '  ?' or '')
    end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for r, kind in pairs(heads) do
      api.nvim_buf_set_extmark(buf, ns, r - 1, 0, { end_col = #lines[r], hl_group = kind == 'title' and 'OrdochMark1' or 'OrdochHelp' })
    end
    for r, m in pairs(marks) do
      if m.right then
        api.nvim_buf_set_extmark(buf, ns, r - 1, #lines[r] - #m.right, { end_col = #lines[r], hl_group = 'OrdochHelp' })
      end
      if rows[r] == idx then
        api.nvim_buf_set_extmark(buf, ns, r - 1, m.s, { end_col = m.e, hl_group = 'OrdochFocus', priority = 200 })
      end
    end
    if desc_first then
      api.nvim_buf_set_extmark(buf, ns, desc_first - 2, 0, { end_col = #lines[desc_first - 1], hl_group = 'OrdochHelp' })
    end
    for r, i in pairs(rows) do
      if i == idx then pcall(api.nvim_win_set_cursor, 0, { r, 0 }) end
    end
  end
  local function go(d)
    idx = math.max(1, math.min(#items, idx + d))
    last_idx[name] = idx
    desc_page = 0
    build()
  end
  local function cur_item() return items[idx] end
  local o = { buffer = buf, nowait = true }
  for _, k in ipairs({ 'j', '<Down>', '<Tab>' }) do vim.keymap.set('n', k, function() go(1) end, o) end
  for _, k in ipairs({ 'k', '<Up>', '<S-Tab>' }) do vim.keymap.set('n', k, function() go(-1) end, o) end
  local function right()
    local it = cur_item()
    if it.rightkey then it.rightkey() elseif it.action then it.action() end
  end
  local function left()
    local it = cur_item()
    if it.left then it.left() end
  end
  vim.keymap.set('n', '?', function()
    if desc_chunks > 1 then desc_page = (desc_page + 1) % desc_chunks; build() end
  end, o)
  vim.keymap.set('n', 'G', function() idx = #items; last_idx[name] = idx; build() end, o)
  vim.keymap.set('n', 'gg', function() idx = 1; last_idx[name] = idx; build() end, o)
  vim.keymap.set('n', '<CR>', function() local it = cur_item(); if it.action then it.action() end end, o)
  -- m: 選んでいる項目のマニュアル（項目に manual があればその章、無ければ画面の既定、それも無ければ一覧）
  vim.keymap.set('n', 'm', function()
    local it = cur_item()
    local key = (it and it.manual) or opts.manual
    require('ordoch.nvim.manual').open_for(key, buf)
  end, o)
  -- 数字キー: その番号の項目へ（2桁の番号は続けて押す。少し待つと押し直し）
  local typed, typed_at = '', 0
  for d = 0, 9 do
    vim.keymap.set('n', tostring(d), function()
      local now = vim.uv.now()
      if now - typed_at > 700 then typed = '' end
      typed_at = now
      local cand = typed .. d
      local n = tonumber(cand)
      if not n or n < 1 or n > #items then
        n = tonumber(tostring(d))
        cand = tostring(d)
        if not n or n < 1 or n > #items then typed = ''; return end
      end
      typed = cand
      idx = n; last_idx[name] = idx; desc_page = 0; build()
    end, o)
  end
  vim.keymap.set('n', '<Right>', right, o)
  vim.keymap.set('n', 'l', right, o)
  vim.keymap.set('n', '<Left>', left, o)
  vim.keymap.set('n', 'h', left, o)
  for k, fn in pairs(opts.keys or {}) do vim.keymap.set('n', k, fn, o) end
  vim.b[buf].ordoch_help = { n = opts.help }
  local g = api.nvim_create_augroup('ordoch.menu.' .. buf, { clear = true })
  local nav = require('ordoch.nvim.nav')
  api.nvim_create_autocmd('BufEnter', { group = g, buffer = buf, callback = function() nav.hide_cursor() end })
  api.nvim_create_autocmd('BufLeave', { group = g, buffer = buf, callback = function() nav.show_cursor() end })
  api.nvim_create_autocmd('VimResized', { group = g, buffer = buf, callback = function() vim.schedule(build) end })
  api.nvim_create_autocmd('CursorMoved', { group = g, buffer = buf, callback = function()
    -- マウスなどで項目の行に動いたら、その項目を選ぶ
    local r = api.nvim_win_get_cursor(0)[1]
    if rows and rows[r] and rows[r] ~= idx then idx = rows[r]; last_idx[name] = idx; build() end
  end })
  nav.hide_cursor()
  last_idx[name] = idx
  build()
  help.update()
  return buf, function() return idx end
end
M.menu = menu

---------------------------------------------------------------------------
-- 初回の画面（初めての起動だけ）
---------------------------------------------------------------------------
local ART = {
  ' ██████╗ ██████╗ ██████╗  ██████╗  ██████╗██╗  ██╗',
  '██╔═══██╗██╔══██╗██╔══██╗██╔═══██╗██╔════╝██║  ██║',
  '██║   ██║██████╔╝██║  ██║██║   ██║██║     ███████║',
  '██║   ██║██╔══██╗██║  ██║██║   ██║██║     ██╔══██║',
  '╚██████╔╝██║  ██║██████╔╝╚██████╔╝╚██████╗██║  ██║',
  ' ╚═════╝ ╚═╝  ╚═╝╚═════╝  ╚═════╝  ╚═════╝╚═╝  ╚═╝',
}

--- 画面の大きさに合わせた文字（入らなければ小さな形にする）
function M.art(width, height)
  local w = vim.fn.strdisplaywidth(ART[1])
  if false and width >= w + 2 and height >= #ART + 6 then return ART end
  local spaced = 'y l o g'
  if width >= #spaced + 2 then return { spaced } end
  return { brand.name }
end

function M.welcome(on_enter)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  api.nvim_set_current_buf(buf)
  vim.wo.wrap = false
  local function draw()
    if not api.nvim_buf_is_valid(buf) then return end
    local width, height = api.nvim_win_get_width(0), api.nvim_win_get_height(0)
    local art = M.art(width, height)
    local block = { unpack(art) }
    block[#block + 1] = ''
    block[#block + 1] = brand.motto
    block[#block + 1] = ''
    block[#block + 1] = ''
    block[#block + 1] = L('Enter で始める', 'Press Enter to begin')
    local top = math.max(math.floor((height - #block) / 2), 0)
    local lines = {}
    for _ = 1, top do lines[#lines + 1] = '' end
    local first = #lines
    for _, l in ipairs(block) do
      local pad = math.max(math.floor((width - vim.fn.strdisplaywidth(l)) / 2), 0)
      lines[#lines + 1] = string.rep(' ', pad) .. l
    end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for i = 1, #art do
      api.nvim_buf_set_extmark(buf, ns, first + i - 1, 0, { end_col = #lines[first + i], hl_group = 'OrdochMark1' })
    end
    api.nvim_buf_set_extmark(buf, ns, #lines - 1, 0, { end_col = #lines[#lines], hl_group = 'OrdochHelp' })
  end
  vim.b[buf].ordoch_help = { n = { 'Enter 始める', ':q 終わる' } }
  local nav = require('ordoch.nvim.nav')
  nav.hide_cursor()
  local g = api.nvim_create_augroup('ordoch.welcome', { clear = true })
  api.nvim_create_autocmd('VimResized', { group = g, buffer = buf, callback = function() vim.schedule(draw) end })
  vim.keymap.set('n', '<CR>', function()
    pcall(api.nvim_del_augroup_by_id, g)
    nav.show_cursor()
    on_enter()
  end, { buffer = buf, nowait = true })
  draw()
  help.update()
  return buf
end

---------------------------------------------------------------------------
-- 文字の大きさ
---------------------------------------------------------------------------
local SIZES = { 0, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28 }
M.SIZES = SIZES

local function apply_font(size)
  local font = require('ordoch.nvim.font')
  local r = font.apply(size)
  if r == 'restart' then
    vim.notify(T('Konsole を開き直すと、この大きさになります'), vim.log.levels.INFO)
  elseif r == 'unsupported' and size ~= 0 then
    vim.notify(T('この端末では ylog から文字の大きさを変えられません。端末の設定で変えてください（Ctrl++ / Ctrl+- で変わる端末が多いです）'), vim.log.levels.INFO)
  end
  return r
end
M.apply_font = apply_font

function M.step_size(d)
  local v = settings.values
  local cur = 1
  for i, s in ipairs(SIZES) do if s == v.font_size then cur = i end end
  local n = math.max(1, math.min(#SIZES, cur + d))
  settings.set('font_size', SIZES[n])
  return apply_font(SIZES[n])
end

local function font_desc()
  local konsole = require('ordoch.nvim.font').available()
  local s = L('画面の文字の大きさです。←→ で変えると、すぐにこの画面で大きさが変わります。「端末のまま」は端末の設定の大きさを使います。',
    'The size of the text. Press ←→ to change it; this screen changes right away. "Terminal default" keeps your terminal\'s size.')
  if konsole then
    s = s .. '\n' .. L('今は Konsole で動いているので、ylog から変えられます（初めての大きさは Konsole を開き直すと効きます）。',
      'You are in Konsole, so ylog can change it (a new size takes effect after reopening Konsole).')
  else
    s = s .. '\n' .. L('この端末では ylog から文字の大きさを変えられません。端末の側で変えてください:\n・多くの端末: Ctrl++（大きく）／Ctrl+-（小さく）／Ctrl+0（元へ）\n・GNOME 端末: 設定 → プロファイル → 文字\n・kitty: ~/.config/kitty/kitty.conf の font_size\n・WezTerm: ~/.wezterm.lua の font_size',
      'This terminal cannot be resized from ylog. Change it in the terminal:\n- Most terminals: Ctrl++ (bigger) / Ctrl+- (smaller) / Ctrl+0 (reset)\n- GNOME Terminal: Preferences → Profile → Text\n- kitty: font_size in ~/.config/kitty/kitty.conf\n- WezTerm: font_size in ~/.wezterm.lua')
  end
  return s
end

---------------------------------------------------------------------------
-- 設定（gh）
---------------------------------------------------------------------------
local HELP_NAMES = { full = '全表示', short = '簡易表示', off = '非表示' }
local HELP_ORDER = { 'full', 'short', 'off' }

local function cycle_help(d)
  local cur = 1
  for i, k in ipairs(HELP_ORDER) do if k == help.setting() then cur = i end end
  local n = (cur - 1 + d) % #HELP_ORDER + 1
  settings.set('help', HELP_ORDER[n])
  help.update()
end

-- 設定を閉じた時に戻る所
local back_to

local function close_settings()
  local b = back_to
  back_to = nil
  require('ordoch.nvim.nav').show_cursor()
  if b and api.nvim_buf_is_valid(b.buf) then
    api.nvim_set_current_buf(b.buf)
    pcall(api.nvim_win_set_cursor, 0, b.pos)
  else
    require('ordoch.nvim.app').journal_normal()
  end
  help.update()
end
M.close_settings = close_settings

local function remember_place()
  local buf = api.nvim_get_current_buf()
  local name = api.nvim_buf_get_name(buf)
  if name:match('^ordoch://settings') or name:match('^ordoch://sub/') then return end
  back_to = { buf = buf, pos = api.nvim_win_get_cursor(0) }
end

local SETTINGS_HELP = { 'j/k 選ぶ', '←→ 変える', 'Enter 開く・決める', 'm マニュアル', '? 説明', 'q 閉じる' }
local SUB_HELP = { 'j/k 選ぶ', 'Enter 決める', 'm マニュアル', '? 説明', 'BS 設定へ', 'q 閉じる' }

function M.settings(select)
  remember_place()
  local v = settings.values
  local function reopen(i) vim.schedule(function() M.settings(i) end) end
  local size_text = v.font_size == 0 and T('端末のまま') or tostring(v.font_size)
  local sync_state = L('使わない', 'off')
  local ok_sync, sync = pcall(require, 'ordoch.nvim.sync')
  if ok_sync and sync.summary then sync_state = sync.summary() end
  local mcp_state = L('使わない', 'off')
  local ok_mcp, mcp = pcall(require, 'ordoch.nvim.mcp')
  if ok_mcp and mcp.summary then mcp_state = mcp.summary() end
  local tut = require('ordoch.nvim.tutorial')
  local items = {
    { text = T('言語'), right = v.lang == 'ja' and '日本語' or 'English',
      desc = L('画面の言葉です。←→ か Enter で 日本語 / English を切り替えます。ノートの中身は変わりません。',
        'The language of the screens. ←→ or Enter switches 日本語 / English. Your notes are not changed.'),
      action = function() settings.set('lang', v.lang == 'ja' and 'en' or 'ja'); help.update(); reopen(1) end,
      left = function() settings.set('lang', v.lang == 'ja' and 'en' or 'ja'); help.update(); reopen(1) end },
    { text = T('文字の大きさ'), right = size_text,
      desc = font_desc(),
      action = function() M.step_size(1); reopen(2) end,
      rightkey = function() M.step_size(1); reopen(2) end,
      left = function() M.step_size(-1); reopen(2) end },
    { text = T('操作説明'), right = T(HELP_NAMES[help.setting()]),
      desc = L('画面の一番下に出す、キーの説明です。操作を覚えるまでの手助けです。\n・全表示: その画面で使える操作を全部（入らなければ何行かに）\n・簡易表示: 1行だけ。忘れやすい特別な操作を先に出します\n・非表示: 出しません（本文を広く使えます）\nどれにしても ? で全部の操作を見られます。',
        'Key hints at the bottom of the screen, to help you learn.\n- Full: every action on this screen (several lines if needed)\n- Short: one line, rarely used actions first\n- Off: hidden (more room for writing)\nPress ? any time to see all actions.'),
      action = function() cycle_help(1); reopen(3) end,
      rightkey = function() cycle_help(1); reopen(3) end,
      left = function() cycle_help(-1); reopen(3) end },
    { text = T('行の時刻'), right = v.line_times and T('出す') or T('出さない'),
      desc = L('各行に書いた時刻（初回に書いた時刻）を、行の先頭に薄く出します（gz でも切り替えられます）。時刻の記録はこの設定に関係なく取っていて、ノートの本文には混ざりません。←→ か Enter で切り替えます。',
        'Shows when each line was first written, faintly at the start of each line (gz also toggles it). The times are recorded either way and never mixed into the note text. ←→ or Enter toggles.'),
      action = function() settings.set('line_times', not v.line_times); reopen(4) end,
      left = function() settings.set('line_times', not v.line_times); reopen(4) end,
      rightkey = function() settings.set('line_times', not v.line_times); reopen(4) end },
    { text = T('gm で開くアプリ'), right = (v.open_app or '') ~= '' and v.open_app or T('既定のアプリ'),
      desc = L('gm でノートを開くアプリです（例: typora / code / obsidian、macOS は Typora のようなアプリ名）。アプリを選ぶ画面が出ないよう、ここで決めておきます。空にすると、その OS の既定のアプリ。Enter で入力。',
        'The app gm opens the note in (e.g. typora / code / obsidian; on macOS an app name such as Typora). Set it here so no "choose an app" dialog appears. Empty = the OS default app. Enter to edit.'),
      action = function()
        vim.ui.input({ prompt = T('gm で開くアプリ') .. ': ', default = v.open_app or '' }, function(x)
          if x == nil then return end
          settings.set('open_app', vim.trim(x))
          reopen(5)
        end)
      end },
    { text = T('余分な空行の整理'), right = v.tidy_blank and T('する') or T('しない'),
      desc = L('10秒ごとに（書いている最中は除いて）、続けて2つ以上並んだ空行を1つにまとめます（コードの中は除く）。わざと空けた行も1つになるので、気になる時は「しない」にします。←→ か Enter で切り替えます。',
        'Every 10 seconds (not while typing), runs of 2+ blank lines collapse to one (code blocks excluded). Turn off if you leave blank lines on purpose. ←→ or Enter toggles.'),
      action = function() settings.set('tidy_blank', not v.tidy_blank); reopen(6) end,
      left = function() settings.set('tidy_blank', not v.tidy_blank); reopen(6) end,
      rightkey = function() settings.set('tidy_blank', not v.tidy_blank); reopen(6) end },
    { text = T('ノートの置き場'), right = vim.fn.fnamemodify(require('ordoch.nvim.app').vault or '', ':~'),
      desc = L('ノート（Markdown のファイル）を置くフォルダです。Enter で変えられます。ふつうは1つのままで大丈夫です。中のファイルはほかのエディタでもそのまま読み書きできます。',
        'The folder that holds your notes (Markdown files). Enter to change it. One folder is usually enough. Other editors can read and write the files as they are.'),
      action = function()
        vim.ui.input({ prompt = T('ノートの置き場') .. ': ', default = settings.get('vault'), completion = 'dir' }, function(p)
          if not p or vim.trim(p) == '' then return end
          local ok, err = require('ordoch.nvim.app').switch_vault(vim.trim(p))
          if not ok then vim.notify(err, vim.log.levels.WARN) end
          reopen(7)
        end)
      end },
    { text = T('同期'), right = sync_state,
      desc = L('ほかのパソコンやスマホと、同じノートを使うための設定です。Google Drive・Dropbox などのクラウドや、Syncthing などで共有しているフォルダを使います。自分でサーバーを作る必要はありません。使わなくても ylog はふつうに使えます。Enter で詳しい画面へ。',
        'Use the same notes on other computers. Uses a cloud (Google Drive, Dropbox, ...) or a folder shared by Syncthing etc. No server to run. ylog works fine without it. Enter for details.'),
      manual = 'sync',
      action = function() M.sync_screen() end },
    { text = 'MCP', right = mcp_state,
      desc = L('Claude などの AI が、あなたのノートを読んだり、頼んだ時だけ日記に書いたりできるようにする入口です。AI が勝手に書き換えたり分類したりはしません。使わなくても ylog はふつうに使えます。Enter で詳しい説明と設定へ。',
        'A doorway that lets AIs such as Claude read your notes, and write to your journal only when you ask. AIs never rewrite or classify on their own. ylog works fine without it. Enter for details.'),
      manual = 'mcp-local',
      action = function() M.mcp_screen() end },
    { text = T('バックアップ・復元'), right = L('毎日', 'daily'),
      desc = L('ノートを失わないための、同期とは別の控えです。消したノート・前の版・ノート全体の控えから戻せます。同期を使っていなくても動きます。Enter で詳しい画面へ。',
        'Copies kept apart from sync, so nothing is lost. Restore deleted notes, older versions, or the whole folder. Works without sync. Enter for details.'),
      action = function() M.backup_screen() end },
    { text = L('設定マニュアル', 'Setup manual'),
      desc = L('同期（共有クラウド）や MCP（AI とつなぐ）の設定の手順です。必要なサイトを開く項目もあります。パソコンを起動していなくても AI に読ませる方法も載せています。',
        'Steps for sync (shared cloud) and MCP (connecting AIs), with items that open the sites you need. Also covers letting an AI read your notes while the computer is off.'),
      action = function() require('ordoch.nvim.manual').screen() end },
    { text = T('チュートリアル'), right = tut.status_text(),
      short = L('練習しながら覚えます。途中でやめても続きから。', 'Learn by practice. Stop and continue any time.'),
      desc = L('練習用のノートで、ylog と構造化ジャーナリングを実際にやりながら覚えます。本物のノートには触りません。途中でやめても、続きからできます。Enter で始める・続ける・項目を選ぶ。',
        'Learn ylog and structured journaling by doing it in practice notes. Your real notes are not touched. You can stop and continue later. Enter to start, continue or pick a lesson.'),
      action = function() M.tutorial_screen() end },
  }
  -- 詳しい画面から BS で戻った時に、元の項目を選んだ所へ
  for i, it in ipairs(items) do
    if it.action then
      local a = it.action
      it.action = function() M.ret = i; a() end
    end
  end
  menu('settings', { T('設定') }, items, {
    select = select,
    help = SETTINGS_HELP,
    keys = { q = close_settings, ['<Esc>'] = close_settings, ['<BS>'] = close_settings, gh = close_settings },
  })
end

local function sub(name, header, items, select)
  remember_place()
  menu('sub/' .. name, header, items, {
    select = select,
    help = SUB_HELP,
    keys = {
      q = close_settings, ['<Esc>'] = close_settings, gh = close_settings,
      ['<BS>'] = function() M.settings(M.ret) end,
    },
  })
end
M.sub = sub

function M.sync_screen(select)
  local ok, sync = pcall(require, 'ordoch.nvim.sync')
  if not ok then return vim.notify(tostring(sync), vim.log.levels.ERROR) end
  sub('sync', { T('同期'), sync.summary() }, sync.screen_items(function(i) vim.schedule(function() M.sync_screen(i) end) end), select)
end

function M.mcp_screen(select)
  local ok, mcp = pcall(require, 'ordoch.nvim.mcp')
  if not ok then return vim.notify(tostring(mcp), vim.log.levels.ERROR) end
  sub('mcp', { 'MCP', mcp.summary() }, mcp.screen_items(function(i) vim.schedule(function() M.mcp_screen(i) end) end), select)
end

function M.mcp_detail_screen(select)
  local mcp = require('ordoch.nvim.mcp')
  sub('mcp-detail', { 'MCP', L('詳細設定', 'Detailed settings') }, mcp.detail_items(function(i) vim.schedule(function() M.mcp_detail_screen(i) end) end), select)
end

function M.backup_screen(select)
  local ok, backup = pcall(require, 'ordoch.nvim.backup')
  if not ok then return vim.notify(tostring(backup), vim.log.levels.ERROR) end
  sub('backup', { T('バックアップ・復元') }, backup.screen_items(function(i) vim.schedule(function() M.backup_screen(i) end) end), select)
end

function M.tutorial_screen(select)
  local tut = require('ordoch.nvim.tutorial')
  sub('tutorial', { T('チュートリアル'), tut.status_text() }, tut.screen_items(), select)
end

--- 二重起動のとき: 知らせるだけの画面。どのキーでも終わる
function M.blocked(msg)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(buf)
  local h = api.nvim_win_get_height(0)
  local lines = {}
  for _ = 1, math.floor(h / 2) - 1 do lines[#lines + 1] = '' end
  lines[#lines + 1] = '  ' .. msg
  lines[#lines + 1] = ''
  lines[#lines + 1] = '  ' .. T('何かキーを押すと終わります')
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.b[buf].ordoch_help = { n = { 'q 終わる' } }
  help.update()
  vim.on_key(function() vim.schedule(function() vim.cmd('qa!') end) end)
end

return M
