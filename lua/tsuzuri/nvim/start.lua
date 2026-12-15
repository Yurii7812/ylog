-- 起動画面（仕様書 4）と設定画面（仕様書 19）。
-- 起動画面は「開く・チュートリアル・設定」の3つだけ。設定は今の値を右に見せ、←→ か Enter で変える。
local settings = require('tsuzuri.nvim.settings')
local i18n = require('tsuzuri.nvim.i18n')
local help = require('tsuzuri.nvim.help')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('tsuzuri.start')
local T = i18n.t

-- 選べる行だけを j/k で動く小さな画面。items = { {text, right=, action=, left=, rightkey=} }
local function menu(name, header, items, opts)
  opts = opts or {}
  local buf = vim.fn.bufnr('tsuzuri://' .. name)
  if buf == -1 then
    buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_name(buf, 'tsuzuri://' .. name)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  api.nvim_set_current_buf(buf)
  local width = api.nvim_win_get_width(0)
  local height = api.nvim_win_get_height(0)
  local lines, rows = {}, {}
  local function center(s)
    local pad = math.max(math.floor((width - vim.fn.strdisplaywidth(s)) / 2), 0)
    return string.rep(' ', pad) .. s, pad
  end
  local block = #header + 2 + #items * 2
  local top = opts.center_v and math.max(math.floor((height - block) / 2), 0) or 1
  for _ = 1, top do lines[#lines + 1] = '' end
  local heads = {}
  for _, h in ipairs(header) do
    local l = opts.center_h and center(h) or h
    lines[#lines + 1] = l
    heads[#lines] = true
  end
  lines[#lines + 1] = ''
  lines[#lines + 1] = ''
  local label_w = 0
  for _, it in ipairs(items) do label_w = math.max(label_w, vim.fn.strdisplaywidth(it.text)) end
  for _, it in ipairs(items) do
    local text = it.text
    if it.right then text = text .. string.rep(' ', label_w - vim.fn.strdisplaywidth(it.text) + 4) .. it.right end
    local l, pad = text, 0
    if opts.center_h then l, pad = center(text) end
    lines[#lines + 1] = l
    rows[#lines] = { it = it, s = pad, label_e = pad + #it.text }
    lines[#lines + 1] = ''
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local order = {}
  for r in pairs(rows) do order[#order + 1] = r end
  table.sort(order)
  local function paint()
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for r in pairs(heads) do
      api.nvim_buf_set_extmark(buf, ns, r - 1, 0, { end_col = #lines[r], hl_group = r == top + 1 and 'TsuzuriMark1' or 'TsuzuriHelp' })
    end
    local cur = api.nvim_win_get_cursor(0)[1]
    for r, x in pairs(rows) do
      if x.it.right then
        api.nvim_buf_set_extmark(buf, ns, r - 1, #lines[r] - #x.it.right, { end_col = #lines[r], hl_group = 'TsuzuriHelp' })
      end
      if r == cur then
        api.nvim_buf_set_extmark(buf, ns, r - 1, x.s, { end_col = x.label_e, hl_group = 'TsuzuriFocus', priority = 200 })
      end
    end
  end
  local idx = 1
  for i, r in ipairs(order) do if i == (opts.select or 1) then idx = i; api.nvim_win_set_cursor(0, { r, 0 }) end end
  local function go(d)
    idx = math.max(1, math.min(#order, idx + d))
    api.nvim_win_set_cursor(0, { order[idx], 0 })
    paint()
  end
  local function cur_item() return rows[order[idx]].it end
  local o = { buffer = buf, nowait = true }
  for _, k in ipairs({ 'j', '<Down>', '<Tab>' }) do vim.keymap.set('n', k, function() go(1) end, o) end
  for _, k in ipairs({ 'k', '<Up>', '<S-Tab>' }) do vim.keymap.set('n', k, function() go(-1) end, o) end
  vim.keymap.set('n', '<CR>', function() local it = cur_item(); if it.action then it.action() end end, o)
  vim.keymap.set('n', '<Right>', function() local it = cur_item(); if it.rightkey then it.rightkey() elseif it.action then it.action() end end, o)
  vim.keymap.set('n', 'l', function() local it = cur_item(); if it.rightkey then it.rightkey() elseif it.action then it.action() end end, o)
  vim.keymap.set('n', '<Left>', function() local it = cur_item(); if it.left then it.left() end end, o)
  vim.keymap.set('n', 'h', function() local it = cur_item(); if it.left then it.left() end end, o)
  for k, fn in pairs(opts.keys or {}) do vim.keymap.set('n', k, fn, o) end
  vim.b[buf].tsuzuri_help = { n = opts.help }
  local g = api.nvim_create_augroup('tsuzuri.menu.' .. buf, { clear = true })
  local nav = require('tsuzuri.nvim.nav')
  api.nvim_create_autocmd('BufEnter', { group = g, buffer = buf, callback = function() nav.hide_cursor() end })
  api.nvim_create_autocmd('BufLeave', { group = g, buffer = buf, callback = function() nav.show_cursor() end })
  api.nvim_create_autocmd('CursorMoved', { group = g, buffer = buf, callback = function()
    -- マウスなどで動いたら、一番近い項目へ
    local cur = api.nvim_win_get_cursor(0)[1]
    if not rows[cur] then
      local best, bd = idx, math.huge
      for i, r in ipairs(order) do if math.abs(r - cur) < bd then best, bd = i, math.abs(r - cur) end end
      idx = best
      api.nvim_win_set_cursor(0, { order[idx], 0 })
    else
      for i, r in ipairs(order) do if r == cur then idx = i end end
    end
    paint()
  end })
  nav.hide_cursor()
  paint()
  help.update()
  return buf, function() return idx end
end

---------------------------------------------------------------------------
-- 起動画面
---------------------------------------------------------------------------
function M.open(select)
  local app = require('tsuzuri.nvim.app')
  menu('start', { 'tsuzuri', T('Structured Journaling') }, {
    { text = T('開く'), action = function() app.journal() end },
    { text = T('チュートリアル'), action = function() require('tsuzuri.nvim.tutorial').start() end },
    { text = T('設定'), action = function() M.settings() end },
  }, {
    center_h = true, center_v = true, select = select,
    help = { 'j/k 選ぶ', 'Enter 決める', 'q 終わる' },
    keys = { q = function() vim.cmd('qa') end },
  })
end

---------------------------------------------------------------------------
-- 設定
---------------------------------------------------------------------------
local SIZES = { 0, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28 }

local function apply_font(size)
  local font = require('tsuzuri.nvim.font')
  local r = font.apply(size)
  if r == 'restart' then
    vim.notify(T('Konsole を開き直すと、この大きさになります'), vim.log.levels.INFO)
  elseif r == 'unsupported' and size ~= 0 then
    vim.notify(T('文字の大きさは Konsole でだけ変えられます。ほかの端末では端末の設定で変えてください'), vim.log.levels.INFO)
  end
end
M.apply_font = apply_font

function M.settings(select)
  local v = settings.values
  local function reopen(i) vim.schedule(function() M.settings(i) end) end
  local function step_size(d)
    local cur = 1
    for i, s in ipairs(SIZES) do if s == v.font_size then cur = i end end
    local n = math.max(1, math.min(#SIZES, cur + d))
    settings.set('font_size', SIZES[n])
    apply_font(SIZES[n])
  end
  local size_text = v.font_size == 0 and T('端末のまま') or tostring(v.font_size)
  local items = {
    { text = T('ノートの置き場'), right = vim.fn.fnamemodify(require('tsuzuri.nvim.app').vault, ':~'),
      action = function()
        vim.ui.input({ prompt = T('ノートの置き場') .. ': ', default = settings.get('vault'), completion = 'dir' }, function(p)
          if not p or vim.trim(p) == '' then return end
          local ok, err = require('tsuzuri.nvim.app').switch_vault(vim.trim(p))
          if not ok then vim.notify(err, vim.log.levels.WARN) end
          reopen(1)
        end)
      end },
    { text = T('言葉'), right = v.lang == 'ja' and '日本語' or 'English',
      action = function() settings.set('lang', v.lang == 'ja' and 'en' or 'ja'); reopen(2) end,
      left = function() settings.set('lang', v.lang == 'ja' and 'en' or 'ja'); reopen(2) end },
    { text = T('文字の大きさ'), right = size_text .. '  ' .. T('（Konsole だけ）'),
      action = function() step_size(1); reopen(3) end,
      rightkey = function() step_size(1); reopen(3) end,
      left = function() step_size(-1); reopen(3) end },
    { text = T('起動画面'), right = v.start_screen and T('出す') or T('出さない'),
      action = function() settings.set('start_screen', not v.start_screen); reopen(4) end,
      left = function() settings.set('start_screen', not v.start_screen); reopen(4) end },
  }
  menu('settings', { T('設定') }, items, {
    select = select,
    help = { 'j/k 選ぶ', 'Enter 変える', '←→ 変える', 'BS 戻る' },
    keys = {
      ['<BS>'] = function() M.open(3) end,
      q = function() M.open(3) end,
    },
  })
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
  vim.b[buf].tsuzuri_help = { n = { 'q 終わる' } }
  help.update()
  vim.on_key(function() vim.schedule(function() vim.cmd('qa!') end) end)
end

return M
