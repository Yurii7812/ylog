-- Index・日記の一覧・グループの画面（仕様書 11・12章）。
-- 中身は索引から毎回作る（ファイルには書かない）。グループは文章の置き場所ではなく、参照の一覧。
local Index = require('ordoch.core.index')
local rel = require('ordoch.core.rel')
local store = require('ordoch.nvim.store')
local icons = require('ordoch.nvim.icons')

local M = {}
local api = vim.api
local T = require('ordoch.nvim.i18n').t
local ns = api.nvim_create_namespace('ordoch.views')
local I = require('ordoch.nvim.i18n')
local function I_f_count(n) return I.f('選んだもの %d', n) end

-- 行の配列 rows = { {icon=種類|nil, text=, action=function|nil, mark1=bool} } を表示する
local function show(name, rows, help, vopts)
  vopts = vopts or {}
  if not (vopts.preview or vopts.nomark) then vim.cmd("normal! m'") end
  local bufname = 'ordoch://' .. name
  local buf = vim.fn.bufnr(bufname)
  -- 同じ画面を描き直す時（選んだ・付けた・外した直後）は、カーソルの行をそのままにする
  local keep_cursor = buf ~= -1 and api.nvim_get_current_buf() == buf and api.nvim_win_get_cursor(0) or nil
  if buf == -1 then
    buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_name(buf, bufname)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  local lines, actions = {}, {}
  for i, r in ipairs(rows) do
    lines[i] = (r.icon and (icons.char(r.icon) .. ' ') or '') .. (r.text or '')
    actions[i] = r.action
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, r in ipairs(rows) do
    if r.icon then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #icons.char(r.icon), hl_group = icons.hl(r.icon) })
    end
    if r.title then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = 1, hl_group = 'OrdochMark1' })
    end
    if r.dim then
      api.nvim_buf_set_extmark(buf, ns, i - 1, #lines[i] - #r.dim, { end_col = #lines[i], hl_group = 'OrdochHelp' })
    end
  end
  M.actions[buf] = actions
  M.rows[buf] = rows
  M.kind[buf] = vopts.kind
  -- gC: チェック付きグループ ⇔ 普通のグループ。go に入っていなくても使える
  if vopts.kind and vopts.kind ~= 'index' then
    vim.keymap.set('n', 'gC', function()
      M.toggle_check_group(vopts.kind, function() M.open_group(vopts.kind, { organize = M.organizing[buf], nomark = true }) end)
    end, { buffer = buf, nowait = true })
  end
  M.organizing[buf] = vopts.organize
  api.nvim_set_current_buf(buf)
  vim.b[buf].ordoch_help = { n = help or { 'Enter 開く', 'Tab 次', 'BS 戻る', 'gi Index', 'gj 今日' } }
  if vopts.organize then vim.b[buf].ordoch_help = { n = M.ORGANIZE_HELP, v = M.ORGANIZE_HELP } end
  vim.keymap.set('n', '<CR>', function()
    local a = (M.actions[buf] or {})[api.nvim_win_get_cursor(0)[1]]
    if a then a() end
  end, { buffer = buf, nowait = true })
  -- Tab / Shift+Tab で開ける行から行へ
  local function jump(d)
    -- 端で止まる（回り込まない）
    local n = #rows
    local i = api.nvim_win_get_cursor(0)[1] + d
    while i >= 1 and i <= n do
      if (M.actions[buf] or {})[i] or rows[i].selfgroup then return api.nvim_win_set_cursor(0, { i, 0 }) end
      i = i + d
    end
  end
  for _, k in ipairs({ '<Tab>', 'j', '<Down>' }) do
    vim.keymap.set('n', k, function() jump(1) end, { buffer = buf, nowait = true })
  end
  for _, k in ipairs({ '<S-Tab>', 'k', '<Up>' }) do
    vim.keymap.set('n', k, function() jump(-1) end, { buffer = buf, nowait = true })
  end
  -- 選んでいる行は「文字を選んだ」見た目にして、カーソルは消す（利用者の要望 2026-12-15）
  local g = api.nvim_create_augroup('ordoch.view.' .. buf, { clear = true })
  api.nvim_create_autocmd({ 'CursorMoved', 'BufEnter' }, { group = g, buffer = buf, callback = function()
    if api.nvim_get_current_buf() ~= buf or api.nvim_get_mode().mode:sub(1, 1) == 'i' then return end
    M.paint_focus(buf)
  end })
  require('ordoch.nvim.help').update()
  -- 最初の開ける行へ（描き直しの時は、元のカーソルの行）
  if keep_cursor then
    pcall(api.nvim_win_set_cursor, 0, { math.min(keep_cursor[1], math.max(#rows, 1)), keep_cursor[2] })
  else
    local at
    -- タグから来た時は、自分（来たブロック）の行にカーソルを置く。中の一番小さい単位を選ぶ
    local f = vopts.focus
    if f then
      local best
      for i, r in ipairs(rows) do
        local m = r.member
        if m and m.note.file == f.file then
          local u = m.unit
          local first, stop = u.first or u.line or 0, u.stop or u.first or u.line or 0
          if f.line >= first and f.line <= stop and (not best or first >= best) then best = first; at = i end
        end
      end
    end
    if not at then
      for i = 1, #rows do
        if actions[i] then at = i; break end
      end
    end
    if at then api.nvim_win_set_cursor(0, { at, 0 }) end
  end
  M.icon_len[buf] = {}
  for i, r in ipairs(rows) do M.icon_len[buf][i] = r.icon and (#icons.char(r.icon) + 1) or 0 end
  M.paint_focus(buf)
  return buf
end
M.actions = {}
M.icon_len = {}
M.rows = {}
M.kind = {}
M.organizing = {}
M.tree = {} -- グループごとの「リプライの木」表示（C）
local fns = api.nvim_create_namespace('ordoch.views.focus')


--- 今の行の名前（アイコンの後ろ）を選んだ見た目に
function M.paint_focus(buf)
  api.nvim_buf_clear_namespace(buf, fns, 0, -1)
  local row = api.nvim_win_get_cursor(0)[1]
  if not ((M.actions[buf] or {})[row] or (M.rows[buf] or {})[row].selfgroup) then return end
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  local s = (M.icon_len[buf] or {})[row] or 0
  -- 右の日付（薄い字）は選ばない
  local e = #line
  local dim = line:match('(  %d%d/%d%d)$')
  if dim then e = e - #dim end
  pcall(api.nvim_buf_set_extmark, buf, fns, row - 1, s, { end_col = e, hl_group = 'OrdochFocus', priority = 200 })
end

--- gfile（グループ）から開いた時は、そのブロックの中の「そのグループへのリンク」の位置にカーソルを置く
local function open_note(file, line, gfile)
  return function()
    vim.cmd("normal! m'")
    local lines = store.read(file) or {}
    -- グループから来た時は、そのグループへのタグの行にカーソルを置く（見つからなければ見出しの行）
    local target = line
    if line and gfile then
      for r = line + 1, math.min(#lines, line + 12) do
        if (lines[r] or ''):match('^ ? ? ?#') then break end
        local rr = rel.parse_line(lines[r] or '')
        if rr and rr.kind == 'tag' and rr.file == gfile then target = r; break end
      end
    end
    local note = store.index and store.index.notes[file]
    if note and note.kind == 'diary' and target then
      -- 日記は、続いた画面（gj と同じ）でその場所を出す
      require('ordoch.nvim.go').show_diary(file, target, false)
    else
      vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file)))
      if target then pcall(api.nvim_win_set_cursor, 0, { target, 0 }) end
    end
    -- 前の画面で隠れたままになったカーソルを出す
    require('ordoch.nvim.nav').show_cursor()
  end
end

--- gi: Index。日記が一番上、空行、一番上のグループ（作った順）
function M.open_index(vopts)
  local idx = store.refresh()
  local rows = { { text = '# Index', title = true }, { text = '' },
    { icon = 'diary', text = T('日記'), action = M.open_diaries } }
  -- 資料（gn で作ったもの）は、1つでもあるときだけ
  if #idx:materials() > 0 then rows[#rows + 1] = { icon = 'note', text = T('資料'), action = M.open_materials } end
  rows[#rows + 1] = { text = '' }
  for _, g in ipairs(idx:top_groups()) do
    rows[#rows + 1] = { icon = 'group', text = g.title, group = g.file, action = function() M.open_group(g.file) end }
  end
  local buf = show('index', rows, nil, vim.tbl_extend('force', vopts or {}, { kind = 'index' }))
  -- グループの行で ga / gA / gN: そのグループの名前を変える
  local function rename_here()
    local row = rows[api.nvim_win_get_cursor(0)[1]]
    if row and row.group then M.edit_group_title(row.group) end
  end
  for _, k in ipairs({ 'ga' }) do vim.keymap.set('n', k, rename_here, { buffer = buf, nowait = true }) end
  return buf
end

--- 一覧の行（日記・資料）で ga: そのノートの名前を変える（日記は日付のあとの部分だけ）
local function rename_on_row(buf, rows, reopen_fn)
  vim.keymap.set('n', 'ga', function()
    local cur = api.nvim_win_get_cursor(0)
    local row = rows[cur[1]]
    if row and row.file then
      M.rename_note(row.file, function() reopen_fn(); pcall(api.nvim_win_set_cursor, 0, cur) end)
    end
  end, { buffer = buf, nowait = true })
end

--- 日記の一覧（古い順。下ほど新しい）
function M.open_diaries()
  local idx = store.refresh()
  local rows = { { text = T('# 日記'), title = true },
    { icon = 'parent', text = 'Index', action = M.open_index }, { text = '' } }
  for _, n in ipairs(idx:diaries()) do
    -- タイトルに名前を付けた日記（# 2026-12-15-数学と哲学）は、その名前ごと出す
    local label = n.date
    if n.title and n.title ~= '' and n.title ~= n.date then
      label = vim.startswith(n.title, n.date) and n.title or (n.date .. ' ' .. n.title)
    end
    rows[#rows + 1] = { icon = 'diary', text = label, file = n.file, action = open_note(n.file) }
  end
  local buf = show('diary', rows)
  rename_on_row(buf, rows, M.open_diaries)
  api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(buf), 0 })
end

--- 資料の一覧（gn で作ったノート。古い順。下ほど新しい）
function M.open_materials()
  local idx = store.refresh()
  local rows = { { text = '# ' .. T('資料'), title = true },
    { icon = 'parent', text = 'Index', action = M.open_index }, { text = '' } }
  for _, n in ipairs(idx:materials()) do
    local date = n.created:match('^%d%d%d%d(%d%d)(%d%d)')
    local dim = date and ('  ' .. n.created:sub(5, 6) .. '/' .. n.created:sub(7, 8)) or nil
    rows[#rows + 1] = { icon = 'note', text = n.title .. (dim or ''), dim = dim, file = n.file, action = open_note(n.file) }
  end
  local buf = show('materials', rows)
  rename_on_row(buf, rows, M.open_materials)
  api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(buf), 0 })
  M.paint_focus(buf)
end

--- グループの画面: 親、小グループ（作った順）、文章（元の記述の時間の順）
function M.open_group(gfile, vopts)
  local idx = store.refresh()
  local g = idx.notes[gfile]
  if not g then return vim.notify(T('グループがありません'), vim.log.levels.WARN) end
  local rows = { { text = '# ' .. g.title, title = true, selfgroup = gfile } }
  if #g.parents == 0 then
    rows[#rows + 1] = { icon = 'parent', text = 'Index', up = 'index', action = M.open_index }
  else
    for _, p in ipairs(g.parents) do
      rows[#rows + 1] = { icon = 'parent', text = idx:group_label(p), up = p, action = function() M.open_group(p) end }
    end
  end
  local subs = idx:subgroups(gfile)
  if #subs > 0 then
    rows[#rows + 1] = { text = '' }
    for _, s in ipairs(subs) do
      rows[#rows + 1] = { icon = 'group', text = s.title, group = s.file, action = function() M.open_group(s.file) end }
    end
  end
  local members = idx:members(gfile)
  if #members > 0 then
    rows[#rows + 1] = { text = '' }
    -- C: リプライの親から子の順にして、子は字下げする（グループの画面のまま）
    local ordered = {}
    if M.tree[gfile] then
      local thread = require('ordoch.core.thread')
      local by = {}
      for _, m in ipairs(members) do by[thread.key(m.note, m.unit)] = m end
      for _, chain in ipairs(require('ordoch.nvim.chains').build(members)) do
        for _, x in ipairs(chain) do ordered[#ordered + 1] = { m = by[thread.key(x.note, x.unit)], depth = x.depth or 0 } end
      end
    else
      for _, m in ipairs(members) do ordered[#ordered + 1] = { m = m, depth = 0 } end
    end
    for _, o in ipairs(ordered) do
      local m = o.m
      local n, u = m.note, m.unit
      local label = string.rep('  ', o.depth) .. Index.label(n, u)
      local icon = 'link'
      if g.check then icon = m.check and 'check' or 'uncheck' end
      local date = n.date and n.date:sub(6):gsub('%-', '/') or nil
      local text = label .. (date and ('  ' .. date) or '')
      rows[#rows + 1] = { icon = icon, text = text, dim = date and ('  ' .. date) or nil,
        action = open_note(n.file, u.line or u.first, gfile), member = m }
    end
  end
  local help = { 'Enter 開く', 'Tab 次', 'BS 戻る', 'go 整理', 'ga 名前', 'gC チェック付き⇔普通', 'gi Index', 'gj 今日' }
  if g.check then table.insert(help, 2, 'Space 済み⇔まだ') end
  local buf = show('group/' .. gfile, rows, help, vim.tbl_extend('force', vopts or {}, { kind = gfile }))
  local o = { buffer = buf, nowait = true }
  vim.keymap.set('n', 'r', function() M.rename_group(gfile) end, o)
  local function again() M.open_group(gfile) end
  local function member_here()
    local row = rows[api.nvim_win_get_cursor(0)[1]]
    return row and row.member
  end
  vim.keymap.set('n', 'ga', function()
    local m = member_here()
    if m then M.rename_heading(m, false, again) else M.edit_group_title(gfile) end
  end, o)
  vim.keymap.set('n', 'gC', function() M.toggle_check_group(gfile) end, o)
  if g.check then
    vim.keymap.set('n', '<Space>', function()
      local row = rows[api.nvim_win_get_cursor(0)[1]]
      if row and row.member then M.toggle_check(gfile, row.member) end
    end, o)
  else
    pcall(vim.keymap.del, 'n', '<Space>', { buffer = buf })
  end
  return buf
end

--- 名前を変える（ga / gA）: グループや Index の画面で、カーソルの文章の元のノートの見出しを変える。
--- top = true なら大きい方（##）。リンクは、見出しの名前が変わると自動で付いてくる
function M.rename_heading(member, top, after)
  local n, u = member.note, member.unit
  local line_no, level = u.line, u.level
  if top and level == 3 and u.parent_line then line_no, level = u.parent_line, 2 end
  if level == 1 or not line_no then return M.rename_note(n.file, after) end
  local lines = store.read(n.file)
  local cur = (lines[line_no] or ''):gsub('^#+%s*', '')
  vim.ui.input({ prompt = T('新しい名前: '), default = cur }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' or name == cur then return end
    lines[line_no] = string.rep('#', level) .. ' ' .. name
    store.write(n.file, lines)
    if after then after() end
  end)
end

--- ノート全体の名前（# の題）。日記は日付のあとの部分だけ
function M.rename_note(file, after)
  local note = store.index.notes[file]
  if not note then return end
  if note.kind == 'group' then return M.rename_group(file, after) end
  local lines = store.read(file)
  local doc = require('ordoch.core.parse').parse(lines)
  if not doc.title then return end
  local cur = (lines[doc.title.line] or ''):gsub('^#+%s*', '')
  vim.ui.input({ prompt = T('新しい名前: '), default = cur }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' or name == cur then return end
    if note.kind == 'diary' and note.date and not vim.startswith(name, note.date) then
      name = note.date .. '-' .. name -- 日記の日付は変えない
    end
    lines[doc.title.line] = '# ' .. name
    store.write(file, lines)
    if after then after() end
  end)
end

--- ga: グループのファイルを開いて、題の行を普通のブロックの名前と同じように直接書き換える
--- （保存すると、全部の tag の行の文字も付いてくる）
function M.edit_group_title(gfile)
  local doc = require('ordoch.core.parse').parse(store.read(gfile) or {})
  local tl = doc.title and doc.title.line
  if not tl then return end
  vim.cmd("normal! m'")
  vim.cmd('edit ' .. vim.fn.fnameescape(store.path(gfile)))
  local line = api.nvim_buf_get_lines(0, tl - 1, tl, false)[1] or ''
  pcall(api.nvim_win_set_cursor, 0, { tl, #line })
  vim.cmd('startinsert!')
end

--- グループの名前を変える（グループのファイルのタイトルと、全部の tag の行の文字）
function M.rename_group(gfile, after)
  local g = store.index.notes[gfile]
  vim.ui.input({ prompt = T('新しい名前: '), default = g.title }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' or name == g.title then return end
    if name:find('/', 1, true) then return vim.notify(T('グループの名前に / は使えません'), vim.log.levels.WARN) end
    if store.index:find_group(name, gfile) then return vim.notify(T('同じ名前のグループがあります'), vim.log.levels.WARN) end
    local lines = store.read(gfile)
    local doc = require('ordoch.core.parse').parse(lines)
    if doc.title then lines[doc.title.line] = '# ' .. name end
    store.write(gfile, lines)
    require('ordoch.nvim.ops').retext_groups()
    if after then after() else M.open_group(gfile) end
  end)
end

--- チェック付きのグループ ⇔ 普通のグループ（旧the-note と同じ。済みがあると yes と打たないと外さない）
function M.toggle_check_group(gfile, after)
  local idx = store.refresh()
  local g = idx.notes[gfile]
  local members = idx:members(gfile)
  local function set_marks(on)
    for _, m in ipairs(members) do
      local lines = store.read(m.note.file)
      for _, r in ipairs(rel.rels_at(lines, m.unit.line or 0)) do
        if r.kind == 'tag' and r.file == gfile then
          if on then r.check = r.check or false else r.check = nil end
          lines[r.line] = rel.format_line(r)
        end
      end
      store.write(m.note.file, lines)
    end
  end
  local function set_front(on)
    local lines = store.read(gfile)
    local out = {}
    for _, l in ipairs(lines) do if not l:match('^check:') then out[#out + 1] = l end end
    if on then table.insert(out, 2, 'check: true') end
    store.write(gfile, out)
  end
  if not g.check then
    set_front(true); set_marks(true)
    if after then return after() end
    return M.open_group(gfile)
  end
  local done = 0
  for _, m in ipairs(members) do if m.check then done = done + 1 end end
  local function off() set_front(false); set_marks(false); if after then after() else M.open_group(gfile) end end
  if done == 0 then return off() end
  vim.ui.input({ prompt = require('ordoch.nvim.i18n').f('済みが %d 件あります。外すなら yes: ', done) }, function(a)
    if a == 'yes' then off() end
  end)
end

--- チェック付きのグループで、文章のチェックを切り替える（tag の行の [ ] / [x]）
function M.toggle_check(gfile, member)
  local file = member.note.file
  local lines = store.read(file)
  local rels = rel.rels_at(lines, member.unit.line or 0)
  for _, r in ipairs(rels) do
    if r.kind == 'tag' and r.file == gfile then
      r.check = not r.check
      lines[r.line] = rel.format_line(r)
    end
  end
  store.write(file, lines)
  local cur = api.nvim_win_get_cursor(0)
  M.open_group(gfile)
  pcall(api.nvim_win_set_cursor, 0, cur)
end

---------------------------------------------------------------------------
-- 整理（Index・グループの画面で go）: t 入れる / T 外す / M 移す / X 解体 / r 改名 / C チェック
-- 文章自体は動かさず、所属（tag の行）だけを変える。
-- Space で選ぶ（いくつでも）。選んだものは、Enter で下のグループへ・BS で上へ動いても残る（2026-12-15 利用者の要望）。
-- 選んだものが無ければ、V の範囲かカーソルの行が対象。
---------------------------------------------------------------------------
M.ORGANIZE_HELP = { 'Space 選ぶ', 'v 行', 'V 範囲', 'Esc 解除', 't 入れる', 'T 外す', 'M 移す', 'X 解体', 'ga 名前', 'c 本文', 'C リプライの木', 'gC チェック', 'Enter 下へ', 'BS 上へ', 'q 終わる' }
-- 選んだもの（ジャーナルの go と同じ集合 go_sel.S。ファイルの行のキー）。階層を動いても残る。
-- 文章はその単位の行すべて、グループはその題の行を選ぶ。選んだ時にいたグループは M.from_of に覚える。
M.from_of = {}
M.vstart = nil
local pns = api.nvim_create_namespace('ordoch.views.picked')
local function GS() return require('ordoch.nvim.go_sel') end

local function title_line_of(file)
  local doc = require('ordoch.core.parse').parse(store.read(file) or {})
  return doc.title and doc.title.line
end

--- 行 r を選ぶ時のキー（文章: 単位の全部の行・グループ: 題の行）
local function row_keys(r)
  local gs = GS()
  local g = r.selfgroup or r.group
  if g then
    local tl = title_line_of(g)
    return tl and { gs.key_of(g, tl) } or {}
  end
  if r.member then
    local u = r.member.unit
    local from = u.first or u.line
    local out = {}
    for l = from, u.stop or from do out[#out + 1] = gs.key_of(r.member.note.file, l) end
    return out
  end
  return {}
end

--- 行 r の選んだ時の所属元（Index・題の行の自分自身は、親）
local function row_from(buf, r)
  if r.selfgroup then
    local n = store.index.notes[r.selfgroup]
    return n and n.parents[1] or nil
  end
  local k = M.kind[buf]
  return k ~= 'index' and k or nil
end

local function row_selected(r)
  local ks = row_keys(r)
  return ks[1] ~= nil and require('ordoch.core.selection').has(GS().S, ks[1])
end

--- 選んだ行を Neovim の Visual と同じ色で描く・下の説明に数を出す
function M.paint_picked(buf)
  api.nvim_buf_clear_namespace(buf, pns, 0, -1)
  for i, r in ipairs(M.rows[buf] or {}) do
    if (r.group or r.member or r.selfgroup) and (row_selected(r) or (M.vstart and M.vstart.buf == buf and M.vstart.row == i)) then
      api.nvim_buf_set_extmark(buf, pns, i - 1, 0, { line_hl_group = 'OrdochSelected', priority = 90 })
    end
  end
  if M.organizing[buf] then
    local help = vim.deepcopy(M.ORGANIZE_HELP)
    local n = #GS().resolved()
    if n > 0 then table.insert(help, 1, I_f_count(n)) end
    vim.b[buf].ordoch_help = { n = help, v = help }
    require('ordoch.nvim.help').update()
  end
end
function M.organize_available(buf)
  return M.kind[buf] ~= nil
end

local function reopen(buf, organize)
  local kind = M.kind[buf]
  local cur = api.nvim_win_get_cursor(0)
  if kind == 'index' then M.open_index({ organize = organize, nomark = true })
  else M.open_group(kind, { organize = organize, nomark = true }) end
  pcall(api.nvim_win_set_cursor, 0, cur)
  M.paint_focus(api.nvim_get_current_buf())
end

--- 選ぶ（Space / v / V が同じ規則）。rows は行の番号の配列
local function select_rows(buf, idxs)
  local keys = {}
  local list = M.rows[buf] or {}
  for _, i in ipairs(idxs) do
    local r = list[i]
    if r then
      local ks = row_keys(r)
      for _, k in ipairs(ks) do keys[#keys + 1] = k end
      if ks[1] then M.from_of[ks[1]] = { from = row_from(buf, r) } end
    end
  end
  require('ordoch.core.selection').apply(GS().S, keys)
end

--- 対象: 選んだもの（ほかの階層で選んだものも）、無ければカーソルの行。
--- { {group=file} | {member=m}, from=元のグループ }
local function selected_rows(buf)
  local gs = GS()
  local out = {}
  local idx = store.index
  local function add_target(t, from)
    local n = idx.notes[t.file]
    if not n then return end
    if t.kind == 'unit' and n.kind == 'group' and t.line == title_line_of(t.file) then
      out[#out + 1] = { group = t.file, from = from }
      return
    end
    for _, u in ipairs(n.units) do
      if u.line == t.line then out[#out + 1] = { member = { note = n, unit = u }, from = from }; return end
    end
  end
  local picked = gs.resolved()
  if #picked > 0 then
    for _, t in ipairs(picked) do
      local f = M.from_of[t.key]
      add_target(t, f and f.from or nil)
    end
    gs.clear_all()
    M.from_of = {}
    return out
  end
  local r = (M.rows[buf] or {})[api.nvim_win_get_cursor(0)[1]]
  if r and (r.group or r.member or r.selfgroup) then
    out[#out + 1] = { group = r.selfgroup or r.group, member = r.member, from = row_from(buf, r) }
  end
  return out
end

-- グループ g の子孫か（g 自身を含む）。循環を作らないため
local function is_descendant(idx, g, of)
  local seen = {}
  local function walk(x)
    if x == of then return true end
    if seen[x] then return false end
    seen[x] = true
    local n = idx.notes[x]
    for _, p in ipairs(n and n.parents or {}) do if walk(p) then return true end end
    return false
  end
  return walk(g)
end

local function title_line(file)
  local lines = store.read(file) or {}
  local doc = require('ordoch.core.parse').parse(lines)
  return doc.title and doc.title.line
end

-- 1行を「to へ入れる」
local function put_in(r, to)
  local ops = require('ordoch.nvim.ops')
  local idx = store.index
  if r.group then
    if is_descendant(idx, to, r.group) then return false end -- 自分・自分の下には入れない
    local tl = title_line(r.group)
    if tl then ops.add_rel(r.group, tl, ops.tag_rel(to)) end
  else
    ops.add_rel(r.member.note.file, r.member.unit.line, ops.tag_rel(to))
  end
  return true
end

-- 1行を「今のグループ from から外す」（to があれば付け替え）
local function take_out(r, from, to)
  local ops = require('ordoch.nvim.ops')
  if r.group then
    if to and is_descendant(store.index, to, r.group) then return false end
    local tl = title_line(r.group)
    if tl then ops.retag(r.group, tl, from, to) end
  else
    ops.retag(r.member.note.file, r.member.unit.line, from, to)
  end
  return true
end

local function current_group(buf)
  local k = M.kind[buf]
  return k ~= 'index' and k or nil
end

local ORG_KEYS = { 't', 'T', 'M', 'X', 'r', 'ga', 'gC', 'c', 'C', 'q', '<Space>', 'v', 'V', '<Esc>', '<CR>', '<BS>' }

function M.organize(buf)
  reopen(buf, true)
  buf = api.nvim_get_current_buf()
  local ops = require('ordoch.nvim.ops')
  local o = { buffer = buf, nowait = true }
  local map = vim.keymap.set
  local function done()
    ops.retext_groups()
    M.organize(buf)
  end
  local function warn_blocked(n)
    if n > 0 then vim.notify(I.f('%d 件は、自分自身・自分の下・グループの親を増やす操作のため、動かしませんでした', n), vim.log.levels.INFO) end
  end
  -- t: 所属グループを足す（グループにも使える。親は複数可。自分・自分の下には入れない）
  map('n', 't', function()
    local rows = selected_rows(buf)
    if #rows == 0 then return end
    local blocked = 0
    ops.pick_group(function(to)
      for _, r in ipairs(rows) do
        if not put_in(r, to) then blocked = blocked + 1 end
      end
      warn_blocked(blocked)
      done()
    end, { prompt = '入れる先: ' })
  end, o)
  map('n', 'T', function()
    for _, r in ipairs(selected_rows(buf)) do
      if r.from then take_out(r, r.from, nil) end
    end
    done()
  end, o)
  -- M: 文章は今の所属から外して新しいグループへ（ほかの所属は残る）。グループは親を変える（中身はそのまま）
  map('n', 'M', function()
    local rows = selected_rows(buf)
    if #rows == 0 then return end
    local g = current_group(buf)
    local ex = {}
    for _, r in ipairs(rows) do if r.group then ex[r.group] = true end end
    if g then ex[g] = true end
    ops.pick_group(function(to)
      local blocked = 0
      for _, r in ipairs(rows) do
        local ok
        if r.from then ok = take_out(r, r.from, to) else ok = put_in(r, to) end
        if not ok then blocked = blocked + 1 end
      end
      warn_blocked(blocked)
      done()
    end, { prompt = '移す先: ', base = g, exclude = next(ex) and ex or nil })
  end, o)
  map('n', 'X', function()
    local rows = selected_rows(buf)
    local targets = {}
    for _, r in ipairs(rows) do if r.group then targets[#targets + 1] = r.group end end
    if #targets == 0 and api.nvim_win_get_cursor(0)[1] == 1 and current_group(buf) then
      targets = { current_group(buf) }
    end
    if #targets == 0 then return end
    local names = {}
    for _, f in ipairs(targets) do names[#names + 1] = store.index.notes[f].title end
    vim.ui.input({ prompt = I.f('%s を解体する？ 中身は 1 つ上へ戻る。yes: ', table.concat(names, ', ')) }, function(a)
      if a ~= 'yes' then return end
      local leaving_self = false
      for _, f in ipairs(targets) do
        M.dissolve(f)
        if f == current_group(buf) then leaving_self = true end
      end
      ops.retext_groups()
      if leaving_self then M.open_index({ organize = true }); M.organize(api.nvim_get_current_buf())
      else M.organize(buf) end
    end)
  end, o)
  -- 名前を変える（r / ga）: カーソルか選んだ行が小グループならそのグループ、文章ならそのノート、
  -- どちらでもなければ（題の行など）今開いているグループ自体
  local function rename_in_organize()
    local r = selected_rows(buf)[1]
    local again = function() M.organize(buf) end
    if r and r.group then return M.edit_group_title(r.group) end
    if r and r.member then return M.rename_note(r.member.note.file, again) end
    local g = current_group(buf)
    if g then M.edit_group_title(g) end
  end
  map('n', 'r', rename_in_organize, o)
  map('n', 'ga', rename_in_organize, o)
  map('n', 'gC', function()
    local g = current_group(buf)
    if g then M.toggle_check_group(g, function() M.organize(buf) end) end
  end, o)
  map('n', 'c', function() require('ordoch.nvim.chains').group(buf) end, o)
  -- C: グループの画面のまま、中の文章をリプライの親子で字下げした木にする（もう一度で元の並び）
  map('n', 'C', function()
    local g = M.kind[buf]
    if not g or g == 'index' then return end
    M.tree[g] = not M.tree[g] or nil
    M.open_group(g, { organize = true, nomark = true })
  end, o)
  map('n', 'q', function()
    for _, k in ipairs(ORG_KEYS) do
      pcall(vim.keymap.del, 'n', k, { buffer = buf })
      pcall(vim.keymap.del, 'x', k, { buffer = buf })
    end
    GS().clear_all(); M.from_of = {}; M.vstart = nil
    reopen(buf, false)
  end, o)
  -- Space / v: 今の行を選ぶ・外す。V: 1回目で始め、2回目で間の行を選ぶ・外す。Esc: 範囲をやめる・選んだものを外す
  local function here() return api.nvim_win_get_cursor(0)[1] end
  local function selectable(row)
    local r = (M.rows[buf] or {})[row]
    return r and (r.group or r.member or r.selfgroup)
  end
  for _, k in ipairs({ '<Space>', 'v' }) do
    map('n', k, function()
      if selectable(here()) then select_rows(buf, { here() }) end
      M.paint_picked(buf)
    end, o)
  end
  map('n', 'V', function()
    if not M.vstart then
      M.vstart = { buf = buf, row = here() }
    else
      local a, b = M.vstart.row, here()
      M.vstart = nil
      if a > b then a, b = b, a end
      local idxs = {}
      for i = a, b do if selectable(i) then idxs[#idxs + 1] = i end end
      select_rows(buf, idxs)
    end
    M.paint_picked(buf)
  end, o)
  map('n', '<Esc>', function()
    if M.vstart then M.vstart = nil
    else GS().clear_all(); M.from_of = {} end
    M.paint_picked(buf)
  end, o)
  -- 階層を動いても整理のまま（選んだものも残る）
  local function go_to(target)
    if target == 'index' then M.open_index({ organize = true }) else M.open_group(target, { organize = true }) end
    M.organize(api.nvim_get_current_buf())
  end
  map('n', '<CR>', function()
    local r = (M.rows[buf] or {})[api.nvim_win_get_cursor(0)[1]]
    if not r then return end
    if r.group then return go_to(r.group) end
    if r.up then return go_to(r.up) end
    if r.action then r.action() end
  end, o)
  map('n', '<BS>', function()
    local k = M.kind[buf]
    if k == 'index' then return end
    local g = store.index.notes[k]
    go_to(g and g.parents[1] or 'index')
  end, o)
  M.paint_picked(buf)
end

--- グループをなくす。中身（文章・小グループ）は1つ上のグループへ（一番上なら所属なしへ）。
--- グループのファイルは消さず、vault の管理フォルダの trash へ移す
function M.dissolve(gfile)
  local ops = require('ordoch.nvim.ops')
  local idx = store.refresh()
  local g = idx.notes[gfile]
  if not g then return end
  local up = g.parents[1]
  for _, m in ipairs(idx:members(gfile)) do ops.retag(m.note.file, m.unit.line, gfile, up) end
  for _, s in ipairs(idx:subgroups(gfile)) do
    local tl = title_line(s.file)
    if tl then ops.retag(s.file, tl, gfile, up) end
  end
  -- ほかの所（日記以外のノートのタイトルなど）に残った tag も外す
  for f, n in pairs(store.refresh().notes) do
    for _, u in ipairs(n.units) do
      for _, r in ipairs(u.rels) do
        if r.kind == 'tag' and r.file == gfile and u.line then ops.retag(f, u.line, gfile, up) end
      end
    end
  end
  local b = vim.fn.bufnr(store.path(gfile))
  if b ~= -1 then pcall(api.nvim_buf_delete, b, { force = true }) end
  require('ordoch.nvim.backup').to_trash(gfile)
  store.refresh()
end

return M
