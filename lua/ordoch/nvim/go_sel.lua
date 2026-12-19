-- go の選択・関係付け。ジャーナル・gs の右のノート・グループが、同じ「選んだもの」を使う。
--
--   Space   今のブロック全体を選ぶ・外す（チェック付きの tag 行の上ではチェックの切り替え）
--   v       今いる行を選ぶ・外す（離れた行をいくつでも）。本文の行は、関係付けの時に小ブロック（###）にする
--   V       1回目で範囲の始め、2回目で間のブロックを全部選ぶ・外す。Esc でその範囲だけやめる
--   Esc     選んだものを全部外す。q で go を終える
--   l/r/R   カーソルの位置の文章 A に、選んだ文章をリンク（A の位置に並べる）・連続リプライ・個別リプライ
--
-- 選んだものは、ファイルの行のキー（core/selection.lua の集合）。画面の行ではない。
-- 新しく選んだ範囲が、選んだ所にすっかり収まっていればその範囲だけ外し、未選択が1つでもあれば全体を選ぶ。
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local Sel = require('ordoch.core.selection')
local store = require('ordoch.nvim.store')
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api
local NS = api.nvim_create_namespace('ordoch.go.sel')
local PEND = api.nvim_create_namespace('ordoch.go.pend')

--- 今の選択（ジャーナル・gs・グループで共通）
M.S = Sel.new()
--- V の始め { file, keys }（まだ終わっていない範囲）
M.pending = nil

local function go_mod() return require('ordoch.nvim.go') end
local function st_of(buf) return go_mod().state[buf] end
local function blank(s) return s == nil or s:match('^%s*$') ~= nil end

local function key_of(file, line) return file .. '\t' .. line end
local function split_key(k)
  local f, l = k:match('^(.*)\t(%d+)$')
  return f, tonumber(l)
end
M.key_of, M.split_key = key_of, split_key

---------------------------------------------------------------------------
-- 対象（ファイルの行から、関係付けの単位を求める）
---------------------------------------------------------------------------
--- ファイルの行 fline の対象。{ kind = 'unit'|'line', file, line, key }。空行などは nil
local function classify(file, fline, lines, doc)
  if not lines or blank(lines[fline]) then return nil end
  local function unit(l) return { kind = 'unit', file = file, line = l, key = key_of(file, l) } end
  if doc.headings[fline] then return unit(fline) end
  local block, sub = parse.at(doc, fline)
  if rel.parse_line(lines[fline]) then
    local h = sub and sub.line or (block and block.line) or (doc.title and doc.title.line)
    if h then return unit(h) end
  end
  if sub then return unit(sub.line) end
  return { kind = 'line', file = file, line = fline, key = key_of(file, fline) .. 'L' }
end

--- 画面の行 row の対象
local function target_at(buf, row)
  local file, fline = go_mod().file_pos(buf, row)
  if not file then return nil end
  local lines = store.read(file)
  if not lines then return nil end
  return classify(file, fline, lines, parse.parse(lines))
end
M.target_at = target_at

--- 行 target を含む一番小さい見出しの単位の行（分割しないで使う時）
local function unit_line(t)
  if t.kind == 'unit' then return t.line end
  local doc = parse.parse(store.read(t.file))
  local block, sub = parse.at(doc, t.line)
  if sub then return sub.line end
  if block and block.kind == 'block' then return block.line end
  return doc.title and doc.title.line
end

M.unit_line = unit_line

--- 選んだものを、索引の単位（{ note, unit, only }）にして選んだ順に返す。範囲（行）の選択は only = { 先頭行, 終わりの行 }（ファイルの行）
function M.selected_units()
  local idx = store.refresh()
  local out = {}
  for _, t in ipairs(M.resolved()) do
    local n = idx.notes[t.file]
    local ul = n and unit_line(t)
    if ul then
      for _, u in ipairs(n.units) do
        if u.line == ul then
          local x = { note = n, unit = u }
          if t.kind == 'line' then x.only = { t.line, t.to or t.line } end
          out[#out + 1] = x
          break
        end
      end
    end
  end
  return out
end

--- 選んだ行から、関係付けの単位を選んだ順に求める。
--- ブロック全体を選んでいれば、中の小ブロックや本文の行は別に数えない
function M.resolved()
  local cache, cand, seen = {}, {}, {}
  local function doc_of(file)
    if not cache[file] then
      local lines = store.read(file) or {}
      cache[file] = { lines = lines, doc = parse.parse(lines) }
    end
    return cache[file]
  end
  for _, k in ipairs(M.S.order) do
    local file, line = split_key(k)
    local c = doc_of(file)
    local t = classify(file, line, c.lines, c.doc)
    if t and not seen[t.key] then seen[t.key] = true; cand[#cand + 1] = t end
  end
  local heads = {}
  for _, t in ipairs(cand) do if t.kind == 'unit' then heads[t.key] = true end end
  -- 続いた本文の行（間の空行をはさんでもよい）は、1つのまとまり（line から to まで）にする
  local merged = {}
  do
    local lastl = {}
    for _, t in ipairs(cand) do
      if t.kind == 'line' then
        local prev = lastl[t.file]
        local c = doc_of(t.file)
        local gap_ok = false
        if prev and prev.to < t.line then
          gap_ok = true
          for l = prev.to + 1, t.line - 1 do
            if not (blank(c.lines[l]) and M.S.set[key_of(t.file, l)]) then gap_ok = false end
          end
          local ba = parse.at(c.doc, prev.line)
          local bb = parse.at(c.doc, t.line)
          local _, sa = parse.at(c.doc, prev.line)
          local _, sb = parse.at(c.doc, t.line)
          if ba ~= bb or sa ~= sb then gap_ok = false end
        end
        if gap_ok then prev.to = t.line else
          t.to = t.line
          lastl[t.file] = t
          merged[#merged + 1] = t
        end
      else
        merged[#merged + 1] = t
      end
    end
  end
  cand = merged
  local out = {}
  for _, t in ipairs(cand) do
    local c = doc_of(t.file)
    local block = parse.at(c.doc, t.line)
    local encl = block and ((block.kind == 'block' and block.line) or (c.doc.title and c.doc.title.line)) or nil
    local ek = encl and key_of(t.file, encl)
    if not (ek and ek ~= t.key and heads[ek]) then out[#out + 1] = t end
  end
  return out
end

---------------------------------------------------------------------------
-- 選ぶ（Space / v / V は同じ規則を通る）
---------------------------------------------------------------------------
--- 画面の行 row を含むブロックの行のキー（見出し・本文・間の空行まで）
local function block_keys(buf, row)
  local file, fline = go_mod().file_pos(buf, row)
  if not file then return {} end
  local doc = parse.parse(store.read(file) or {})
  local block = parse.at(doc, fline)
  if not block then return {} end
  local from, to = block.first, block.last
  if block.kind == 'intro' and doc.title then from = doc.title.line end
  local out = {}
  for l = from, to do out[#out + 1] = key_of(file, l) end
  return out
end

local function redraw_all()
  local go = go_mod()
  for buf, st in pairs(go.state) do
    if api.nvim_buf_is_valid(buf) and st.active then M.redraw(buf) end
  end
end

--- 選んだ範囲を、Neovim の Visual と同じ色で描く
function M.redraw(buf)
  local st = st_of(buf)
  if not st then return end
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  api.nvim_buf_clear_namespace(buf, PEND, 0, -1)
  local go = go_mod()
  local have = {}
  for _, sg in ipairs(go.segments(buf)) do have[sg.file] = true end
  local function paint(ns, k)
    local file, line = split_key(k)
    if have[file] then
      local row = go.buf_line(buf, file, line)
      if row then pcall(api.nvim_buf_set_extmark, buf, ns, row - 1, 0, { line_hl_group = 'OrdochSelected', priority = 90 }) end
    end
  end
  for _, k in ipairs(M.S.order) do paint(NS, k) end
  if M.pending then for _, k in ipairs(M.pending.keys) do paint(PEND, k) end end
  M.set_help(buf)
end

function M.set_help(buf)
  local st = st_of(buf)
  if not st or not st.active then return end
  local help
  if M.pending then
    help = { '範囲選択中', 'V 確定', 'Esc 中止' }
  else
    local mode = st.mode == 'ungrouped' and 'gm 未所属だけ' or (st.mode == 'excluded' and 'gM 外したものだけ' or (({ unchecked = 'gl 未チェックだけ', checkall = 'gL チェック全部', checked = 'gL 済みだけ' })[st.mode] or '全部'))
    help = { 'go', mode, 'Space ブロック', 'v 行', 'V 範囲', 'l リンク', 'r 連続', 'R 個別', 'gx 外す', 'y コピー', 'gt タグ', 'gT 外す', 'q 戻る' }
    if #M.resolved() > 0 then table.insert(help, 2, ('選択 %d'):format(#M.resolved())) end
  end
  vim.b[buf].ordoch_help = { n = help, v = help }
  require('ordoch.nvim.help').update()
end

--- Space: 今のブロック全体
function M.count() return Sel.count(M.S) end

--- Space: チェック付きの tag の行ならチェックの切り替え、そうでなければブロックを選ぶ
function M.space_or_check(buf)
  local row = api.nvim_win_get_cursor(0)[1]
  local lines = links.reveal(buf)
  local r = lines[row] and rel.parse_line(lines[row])
  if r and r.kind == 'tag' and r.check ~= nil then
    r.check = not r.check
    lines[row] = rel.format_line(r)
    links.set(buf, lines)
  else
    M.space(buf)
  end
end

function M.space(buf)
  Sel.apply(M.S, block_keys(buf, api.nvim_win_get_cursor(0)[1]))
  redraw_all()
end

--- v: 今の行
function M.toggle_line(buf)
  local file, fline = go_mod().file_pos(buf, api.nvim_win_get_cursor(0)[1])
  if not file then return end
  local lines = store.read(file)
  if not lines or blank(lines[fline]) then return end
  Sel.apply(M.S, { key_of(file, fline) })
  redraw_all()
end

--- V: 1回目で始め、2回目で終わり。始めた行から終えた行まで（動いた所）を選ぶ・外す（上から順）
function M.toggle_range(buf)
  local row = api.nvim_win_get_cursor(0)[1]
  if not M.pending or M.pending.buf ~= buf then
    local file, fline = go_mod().file_pos(buf, row)
    M.pending = { buf = buf, row = row, keys = file and { key_of(file, fline) } or {} }
    return redraw_all()
  end
  local a = M.pending
  M.pending = nil
  local r1, r2 = a.row, row
  if r1 > r2 then r1, r2 = r2, r1 end
  local hidden = go_mod().hidden_rows(buf)
  local keys = {}
  for r = r1, r2 do
    if not hidden[r] then
      local file, fline = go_mod().file_pos(buf, r)
      if file then keys[#keys + 1] = key_of(file, fline) end
    end
  end
  Sel.apply(M.S, keys)
  redraw_all()
end

--- Esc: 範囲指定の途中ならその範囲だけやめる（選んだものは外さない）。何かしたら true
function M.cancel_range(buf)
  if M.pending then M.pending = nil; redraw_all(); return true end
  return false
end

--- q: 一段戻る。範囲指定の途中ならそれをやめ、そうでなければ選んだものを全部外す。何かしたら true
function M.back(buf)
  if M.cancel_range(buf) then return true end
  if Sel.count(M.S) > 0 then Sel.clear(M.S); redraw_all(); return true end
  return false
end

--- 選んだものを全部外す
function M.clear_all()
  Sel.clear(M.S); M.pending = nil
  redraw_all()
end

--- この画面の飾りだけ消す（選んだものは残す）
function M.unpaint(buf)
  if not api.nvim_buf_is_valid(buf) then return end
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  api.nvim_buf_clear_namespace(buf, PEND, 0, -1)
end

local function hit_of(file, line)
  local idx = store.refresh()
  local n = idx.notes[file]
  if not n then return nil end
  for _, u in ipairs(n.units) do
    if u.line == line then return { kind = 'unit', note = n, unit = u } end
  end
  return { kind = 'unit', note = n, unit = n.units[1] }
end

---------------------------------------------------------------------------
-- 本文の行を小ブロックにする（選んでいない後ろの文章は含めない）
---------------------------------------------------------------------------
--- targets の 'line' を ### に直す。全部の対象を { file, line（見出しの行）} にして返す
function M.materialize(targets)
  local by = {}
  for _, t in ipairs(targets) do
    by[t.file] = by[t.file] or {}
    table.insert(by[t.file], { kind = t.kind, line = t.line, orig = t })
  end
  for file, ts in pairs(by) do
    table.sort(ts, function(x, y) return x.line < y.line end)
    local lines = vim.deepcopy(store.read(file))
    local shift, changed = 0, false
    for _, x in ipairs(ts) do
      local i = x.line + shift
      if x.kind == 'line' then
        local ins_before = {}
        if not blank(lines[i - 1]) then ins_before[#ins_before + 1] = '' end
        ins_before[#ins_before + 1] = '###'
        ins_before[#ins_before + 1] = ''
        -- 選んだ行の後ろに、次の見出しまでの本文が残るなら、そこから新しい小ブロックにする
        local iend = i + ((x.orig.to or x.line) - x.line)
        local j, rest = iend + 1, false
        while lines[j] and not lines[j]:match('^ ? ? ?#') do
          if not blank(lines[j]) then rest = true end
          j = j + 1
        end
        local out = {}
        for k = 1, i - 1 do out[#out + 1] = lines[k] end
        for _, l in ipairs(ins_before) do out[#out + 1] = l end
        for k = i, iend do out[#out + 1] = lines[k] end
        local heading_row = i - 1 + #ins_before - 1 -- ### の行
        local added = #ins_before
        if rest then
          out[#out + 1] = ''
          out[#out + 1] = '###'
          out[#out + 1] = ''
          added = added + 3
          local k = iend + 1
          while blank(lines[k]) and k < j do k = k + 1 end
          for q = k, #lines do out[#out + 1] = lines[q] end
          added = added - (k - (iend + 1))
        else
          for q = iend + 1, #lines do out[#out + 1] = lines[q] end
        end
        lines = out
        x.line = heading_row
        x.kind = 'unit'
        shift = shift + added
        changed = true
      else
        x.line = i
      end
    end
    if changed then store.write(file, lines) end
  end
  local out = {}
  for file, ts in pairs(by) do for _, x in ipairs(ts) do out[#out + 1] = { file = file, line = x.line, orig = x.orig } end end
  return out
end


---------------------------------------------------------------------------
-- 関係を付ける（カーソルの位置の文章 A に、選んだ文章を）
---------------------------------------------------------------------------
local function heading_line_of(file, anchor)
  local doc = parse.parse(store.read(file) or {})
  for l, h in pairs(doc.headings) do
    if h.name == anchor then return l end
  end
end

--- file の見出し line から、リプライの先をたどって（file2, line2）に着くか
local function replies_up_to(file, line, file2, line2)
  local seen = {}
  while file and line do
    if file == file2 and line == line2 then return true end
    local k = file .. ':' .. line
    if seen[k] then return false end
    seen[k] = true
    local lines = store.read(file) or {}
    local nf, nl
    for _, r in ipairs(rel.rels_at(lines, line)) do
      if r.kind == 'reply' then nf, nl = r.file, r.anchor and heading_line_of(r.file, r.anchor) end
    end
    file, line = nf, nl
  end
  return false
end

local function has_reply(file, line)
  for _, r in ipairs(rel.rels_at(store.read(file) or {}, line)) do
    if r.kind == 'reply' then return true end
  end
  return false
end

--- kind = 'link' | 'chain'（r・連続リプライ）| 'each'（R・個別リプライ）
function M.relate(buf, kind)
  local st = st_of(buf)
  local go = go_mod()
  local sel = M.resolved()
  if not st or #sel == 0 then return vim.notify('先に、つなぐ文章を選んでください（Space・v・V）', vim.log.levels.INFO) end
  local ops = require('ordoch.nvim.ops')
  go.save(buf)
  local pos = api.nvim_win_get_cursor(0)
  local at_t = target_at(buf, pos[1])
  if not at_t then return vim.notify('つなぎ先（カーソルの位置の文章）がありません', vim.log.levels.INFO) end
  local mark = api.nvim_buf_set_extmark(buf, PEND, pos[1] - 1, pos[2], {})
  local ba = hit_of(at_t.file, unit_line(at_t))
  local a = ba and ops.resolve_target(ba)
  if not a then return end
  local a_line = unit_line(at_t)
  local tags = ops.inherited_tags(ba)
  local units = M.materialize_map(sel)
  local skipped = 0
  if kind == 'link' then
    local p = api.nvim_buf_get_extmark_by_id(buf, PEND, mark, {})
    local row0, col = p[1] or (pos[1] - 1), p[2] or pos[2]
    local line = api.nvim_buf_get_lines(buf, row0, row0 + 1, false)[1] or ''
    if #line > 0 and col < #line then col = col + #vim.fn.strcharpart(line:sub(col + 1), 0, 1) end
    local first = true
    for _, u in ipairs(units) do
      local h = hit_of(u.file, u.line)
      local t = h and ops.resolve_target(h)
      if t and not (t.file == a.file and t.anchor == a.anchor) then
        if not first then
          api.nvim_buf_set_text(buf, row0, col, row0, col, { ' ' })
          col = col + 1
        end
        first = false
        col = col + links.insert(buf, row0, col, t.text, t.file, t.anchor)
      end
    end
  else
    -- まず全部の組（子 → 親）を決める（書くと行がずれるので、先に決めてから、下の行から書く）
    local parent = a
    local pfile, pline = a.file, a_line
    local plan = {}
    for _, u in ipairs(units) do
      local h = hit_of(u.file, u.line)
      local t = h and ops.resolve_target(h)
      local same = t and t.file == a.file and t.anchor == a.anchor
      local bad = same or has_reply(u.file, u.line) or replies_up_to(pfile, pline, u.file, u.line)
      if bad then
        skipped = skipped + 1
      else
        plan[#plan + 1] = { file = u.file, line = u.line, parent = parent }
        if kind == 'chain' and t then parent, pfile, pline = t, u.file, u.line end
      end
    end
    table.sort(plan, function(x, y)
      if x.file ~= y.file then return x.file < y.file end
      return x.line > y.line
    end)
    for _, e in ipairs(plan) do
      ops.add_rel(e.file, e.line, { kind = 'reply', text = e.parent.text, file = e.parent.file, anchor = e.parent.anchor })
      for _, r in ipairs(tags) do ops.add_rel(e.file, e.line, r) end
    end
  end
  go.save(buf)
  local p = api.nvim_buf_get_extmark_by_id(buf, PEND, mark, {})
  api.nvim_buf_clear_namespace(buf, PEND, 0, -1)
  Sel.clear(M.S); M.pending = nil
  if p[1] then pcall(api.nvim_win_set_cursor, 0, { p[1] + 1, pos[2] }) end
  require('ordoch.nvim.render').render(buf)
  redraw_all()
  if skipped > 0 then
    vim.notify(('%d 件は、自分自身・すでにリプライ済み・循環になるため、つなぎませんでした'):format(skipped), vim.log.levels.INFO)
  end
end

--- materialize して、選んだ順の { file, line } を返す（本文の行は小ブロックになる）
function M.materialize_map(sel)
  local out = M.materialize(sel)
  local by = {}
  for _, x in ipairs(out) do by[x.orig] = x end
  local res = {}
  for _, t in ipairs(sel) do if by[t] then res[#res + 1] = by[t] end end
  return res
end

---------------------------------------------------------------------------
-- 選んだもの（またはカーソルの所）への操作
---------------------------------------------------------------------------
--- 選んだものがあればそれ、無ければカーソルの対象
function M.targets(buf, as_unit)
  local r = M.resolved()
  if #r > 0 then return r end
  local t = target_at(buf, api.nvim_win_get_cursor(0)[1])
  if as_unit and t and t.kind == 'line' then
    -- 何も選んでいない時は、カーソルの行ではなく、その行のある小ブロック（無ければブロック）そのもの
    local l = unit_line(t)
    if l then t = { kind = 'unit', file = t.file, line = l, key = key_of(t.file, l) } end
  end
  return t and { t } or {}
end

--- gt: 選んだもの全部を、選んだグループに入れる
function M.tag(buf)
  local ops = require('ordoch.nvim.ops')
  go_mod().save(buf)
  local ts = M.targets(buf, true)
  if #ts == 0 then return end
  -- タグを付けると画面が組み直される。見ている位置（スクロールとカーソル）は変えない
  local win, view = api.nvim_get_current_win(), vim.fn.winsaveview()
  local before = api.nvim_buf_line_count(buf)
  ops.pick_group(function(gfile)
    local units = M.materialize(ts)
    for _, u in ipairs(units) do ops.add_rel(u.file, u.line, ops.tag_rel(gfile)) end
    M.clear_all()
    local function restore()
      if not (api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf) then return end
      -- タグの行が増えた分（カーソルより上の分は、見ている行がずれる）は、行数の増減で合わせる
      local v = vim.deepcopy(view)
      local grown = api.nvim_buf_line_count(buf) - before
      if grown > 0 and #ts == 1 and ts[1].kind == 'unit' then
        -- 1つの単位に足した時、タグの行はその見出しの下。カーソルが見出しより下なら、その分ずらす
        local row = select(1, go_mod().buf_line(buf, ts[1].file, ts[1].line))
        if row and row < v.lnum then v.lnum = v.lnum + grown; v.topline = v.topline + (row < v.topline and grown or 0) end
      end
      v.lnum = math.min(v.lnum, api.nvim_buf_line_count(buf))
      v.topline = math.min(v.topline, api.nvim_buf_line_count(buf))
      api.nvim_win_call(win, function() vim.fn.winrestview(v) end)
    end
    vim.schedule(function() restore(); vim.defer_fn(restore, 80); vim.defer_fn(restore, 300) end)
  end)
end

--- gT: 選んだ文章が持つタグの和集合を、持つ文章の数つきで出す。x で、選んだ文章からだけ外す
function M.edit_tags(buf)
  local picker = require('ordoch.nvim.picker')
  local ops = require('ordoch.nvim.ops')
  go_mod().save(buf)
  local ts = M.targets(buf, true)
  local units, seen = {}, {}
  for _, t in ipairs(ts) do
    local l = unit_line(t)
    if l and not seen[t.file .. ':' .. l] then seen[t.file .. ':' .. l] = true; units[#units + 1] = { file = t.file, line = l } end
  end
  if #units == 0 then return end
  local function current()
    local count, order = {}, {}
    for _, u in ipairs(units) do
      for _, r in ipairs(rel.rels_at(store.read(u.file) or {}, u.line)) do
        local k = r.kind == 'tag' and r.file or (r.kind == 'notag' and '-' or nil)
        if k then
          if not count[k] then count[k] = { n = 0, r = r }; order[#order + 1] = k end
          count[k].n = count[k].n + 1
        end
      end
    end
    local out = {}
    for _, k in ipairs(order) do
      local c = count[k]
      local name = c.r.kind == 'tag' and c.r.text or require('ordoch.nvim.i18n').t('分類不要')
      out[#out + 1] = { icon = c.r.kind == 'tag' and 'tag' or 'notag', text = ('%s %d/%d'):format(name, c.n, #units), data = { key = k, kind = c.r.kind, file = c.r.file } }
    end
    return out
  end
  local function remove(ds)
    for _, u in ipairs(units) do
      local lines = store.read(u.file) or {}
      local rs = rel.rels_at(lines, u.line)
      table.sort(rs, function(x, y) return x.line > y.line end)
      for _, r in ipairs(rs) do
        for _, d in ipairs(ds) do
          if (d.kind == 'tag' and r.kind == 'tag' and r.file == d.file) or (d.kind == 'notag' and r.kind == 'notag') then
            lines = rel.remove_line(lines, r.line)
          end
        end
      end
      store.write(u.file, lines)
    end
  end
  picker.open({
    no_input = true, multi = true, empty = '（タグなし）',
    help = { 'x 外す', 'Space 選ぶ', 'Enter グループを開く', 'Esc 閉じる' },
    items = function() return current() end,
    keys = { x = function(item, p)
      local ds = {}
      for i in pairs(p.marked) do ds[#ds + 1] = p.items[i].data end
      if #ds == 0 and item then ds = { item.data } end
      if #ds == 0 then return end
      remove(ds)
      p.refresh()
    end },
    on_choose = function(item)
      if item and item.data.file then require('ordoch.nvim.views').open_group(item.data.file) end
    end,
  })
  local _ = ops
end

--- gx: 外す（tag: - を付ける。もう一度で戻す）。除外だけを表示している時は解除する
function M.exclude(buf)
  local ts = M.targets(buf, true)
  local st = st_of(buf)
  if #ts == 0 then return end
  local mode_ex = st and st.mode == 'excluded'
  for _, t in ipairs(ts) do
    local ul = unit_line(t)
    if ul then
      local lines = store.read(t.file)
      local rels = rel.rels_at(lines, ul)
      local has
      for _, r in ipairs(rels) do if r.kind == 'notag' then has = r end end
      if mode_ex or (has and not mode_ex and false) then
        if has then store.write(t.file, rel.remove_line(lines, has.line)) end
      elseif not has then
        local new, at = rel.add(lines, ul, { kind = 'notag' })
        if at then new[at] = 'tag: -'; store.write(t.file, new) end
      else
        store.write(t.file, rel.remove_line(lines, has.line))
      end
    end
  end
  M.clear_all()
  require('ordoch.nvim.go').apply_filter(buf)
end

--- y: 選んだものの本文を、選んだ順にクリップボードへ
function M.copy(buf)
  local ts = M.targets(buf)
  local out = {}
  for _, t in ipairs(ts) do
    local lines = store.read(t.file)
    if t.kind == 'line' then
      out[#out + 1] = lines[t.line]
    else
      local doc = parse.parse(lines)
      local block, sub = parse.at(doc, t.line)
      local from, to = t.line, t.line
      if doc.title and t.line == doc.title.line then from, to = (block and block.first or t.line), (block and block.last or t.line)
      elseif sub and sub.line == t.line then from, to = sub.line, sub.last
      elseif block and block.line == t.line then from, to = block.line, block.last end
      local part = {}
      for i = from, to do part[#part + 1] = lines[i] end
      while #part > 0 and blank(part[#part]) do part[#part] = nil end
      out[#out + 1] = table.concat(part, '\n')
    end
  end
  local text = table.concat(out, '\n\n')
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, '+', text)
  vim.notify(('%d 件をコピーしました'):format(#ts), vim.log.levels.INFO)
end

return M
