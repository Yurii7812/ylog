-- go の選択・基準・関係付け（仕様 6・7）。ジャーナルの画面（go.lua）の上で、その場で行う。
--
--   v       今いる行を選ぶ・外す（離れた行をいくつでも）。本文の行は、関係付けが決まった時に小ブロック（###）にする
--   V       ブロックの範囲選択。1回目で始まり、動いて、2回目で間のブロックを全部選ぶ。Esc で途中でやめる
--   Enter   リンクの上ならリンクを開く。それ以外は「基準」にする。基準と選んだものが揃ったら r / l を待つ
--   r / l   基準 A に対して、選んだ B を リプライ（B → A）・リンク（A の位置に B へのリンク）にする
--   Esc     進んでいる所を1つ戻す（範囲選択 → 関係付け待ち → 選んだもの）。go は終わらない
--
-- 選んだものは go.state[buf].sel（選んだ順）、基準は .base（印で位置を覚える）。
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local store = require('ordoch.nvim.store')
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api
local NS = api.nvim_create_namespace('ordoch.go.sel')
local BASE = api.nvim_create_namespace('ordoch.go.base')

local function st_of(buf) return require('ordoch.nvim.go').state[buf] end
local function blank(s) return s == nil or s:match('^%s*$') ~= nil end

---------------------------------------------------------------------------
-- 対象
---------------------------------------------------------------------------
--- 画面の行 row の対象。{ kind = 'unit'|'line', file, line, key }。空行などは nil
local function target_at(buf, row)
  local go = require('ordoch.nvim.go')
  local file, fline = go.file_pos(buf, row)
  if not file then return nil end
  local lines = store.read(file)
  if not lines or blank(lines[fline]) then return nil end
  local doc = parse.parse(lines)
  if doc.headings[fline] then return { kind = 'unit', file = file, line = fline, key = file .. ':' .. fline } end
  local block, sub = parse.at(doc, fline)
  -- 関係の行（reply / tag）は、その見出しの単位
  if rel.parse_line(lines[fline]) then
    local h = sub and sub.line or (block and block.line) or (doc.title and doc.title.line)
    if h then return { kind = 'unit', file = file, line = h, key = file .. ':' .. h } end
  end
  if sub then return { kind = 'unit', file = file, line = sub.line, key = file .. ':' .. sub.line } end
  return { kind = 'line', file = file, line = fline, key = file .. ':' .. fline .. 'L' }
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

---------------------------------------------------------------------------
-- 見た目（選んだ行・基準）と、下の操作説明
---------------------------------------------------------------------------
local function redraw(buf)
  local st = st_of(buf)
  if not st then return end
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  local go = require('ordoch.nvim.go')
  for _, t in ipairs(st.sel or {}) do
    local row = go.buf_line(buf, t.file, t.line)
    if row and (t.kind == 'line' or true) then
      local ok = pcall(api.nvim_buf_set_extmark, buf, NS, row - 1, 0, { line_hl_group = 'OrdochSelected', priority = 90 })
      if not ok then break end
    end
  end
  if st.range then
    local row = go.buf_line(buf, st.range.file, st.range.line)
    if row then pcall(api.nvim_buf_set_extmark, buf, NS, row - 1, 0, { line_hl_group = 'OrdochSelected', priority = 90 }) end
  end
  M.set_help(buf)
end

function M.set_help(buf)
  local st = st_of(buf)
  if not st or not st.active then return end
  local help
  if st.range then
    help = { '範囲選択中', 'V 確定', 'Esc 中止' }
  elseif st.await then
    help = { '関係付け', 'r リプライ', 'l リンク', 'Esc 戻る' }
  else
    local mode = st.mode == 'unsorted' and 'm 未整理だけ' or (st.mode == 'excluded' and 'M 除外だけ' or '全部')
    help = { 'go', mode, 'v 行を選ぶ', 'V 範囲', 'Enter 基準', 'x 除外', 'y コピー', 'gt タグ', 'q 終わる' }
    if #(st.sel or {}) > 0 then table.insert(help, 2, ('選択 %d'):format(#st.sel)) end
    if st.mode then table.insert(help, #help, 'c 連なり') end
    if st.base then table.insert(help, 2, '基準あり') end
  end
  vim.b[buf].ordoch_help = { n = help, v = help }
  require('ordoch.nvim.help').update()
end

---------------------------------------------------------------------------
-- 選ぶ
---------------------------------------------------------------------------
local function index_of(st, key)
  for i, t in ipairs(st.sel) do if t.key == key then return i end end
end

local function add(st, t)
  if not index_of(st, t.key) then st.sel[#st.sel + 1] = t end
end

--- v: 今の行を選ぶ・外す
function M.toggle_line(buf)
  local st = st_of(buf)
  st.sel = st.sel or {}
  local t = target_at(buf, api.nvim_win_get_cursor(0)[1])
  if not t then return end
  local i = index_of(st, t.key)
  if i then table.remove(st.sel, i) else st.sel[#st.sel + 1] = t end
  redraw(buf)
end

--- 画面の行 row を含むブロック（## かノートの先頭）の { file, line, row }
local function block_of(buf, row)
  local go = require('ordoch.nvim.go')
  local file, fline = go.file_pos(buf, row)
  if not file then return nil end
  local doc = parse.parse(store.read(file))
  local block = parse.at(doc, fline)
  local hl = block and block.kind == 'block' and block.line or (doc.title and doc.title.line) or 1
  return { file = file, line = hl, key = file .. ':' .. hl, kind = 'unit' }
end

--- 画面の上から順の、全部のブロック { file, line, row }
local function all_blocks(buf)
  local go = require('ordoch.nvim.go')
  local out = {}
  for _, sg in ipairs(go.segments(buf)) do
    local lines = store.read(sg.file) or {}
    local doc = parse.parse(lines)
    local fm = go.state[buf].orig[sg.file].fm
    local function add_b(hl)
      out[#out + 1] = { file = sg.file, line = hl, key = sg.file .. ':' .. hl, kind = 'unit', row = sg.first + (hl - #fm) - 1 }
    end
    for _, b in ipairs(doc.blocks) do if b.kind == 'block' then add_b(b.line) end end
  end
  return out
end

--- V: 範囲選択の始め・終わり
function M.toggle_range(buf)
  local st = st_of(buf)
  st.sel = st.sel or {}
  local row = api.nvim_win_get_cursor(0)[1]
  if not st.range then
    st.range = block_of(buf, row)
    return redraw(buf)
  end
  local a, b = st.range, block_of(buf, row)
  st.range = nil
  if not b then return redraw(buf) end
  local all = all_blocks(buf)
  local ia, ib
  for i, x in ipairs(all) do
    if x.key == a.key then ia = i end
    if x.key == b.key then ib = i end
  end
  if ia and ib then
    if ia > ib then ia, ib = ib, ia end
    for i = ia, ib do add(st, all[i]) end
  end
  redraw(buf)
end

---------------------------------------------------------------------------
-- 基準
---------------------------------------------------------------------------
local function set_base(buf)
  local st = st_of(buf)
  local pos = api.nvim_win_get_cursor(0)
  local t = target_at(buf, pos[1])
  if not t then return end
  api.nvim_buf_clear_namespace(buf, BASE, 0, -1)
  local id = api.nvim_buf_set_extmark(buf, BASE, pos[1] - 1, pos[2], {})
  st.base = { target = t, mark = id, unit_line = unit_line(t) }
  st.base.virt = api.nvim_buf_set_extmark(buf, BASE, pos[1] - 1, 0,
    { virt_text = { { '  ◆ 基準', 'OrdochBase' } }, virt_text_pos = 'eol' })
end

--- Enter（リンクの上でない時）
function M.enter(buf)
  local st = st_of(buf)
  st.sel = st.sel or {}
  if not st.base or #st.sel == 0 then set_base(buf) end
  if st.base and #st.sel > 0 then st.await = true end
  redraw(buf)
end

--- Esc: 進んでいる所を1つ戻す。何かしたら true
function M.escape(buf)
  local st = st_of(buf)
  if not st then return false end
  if st.range then st.range = nil
  elseif st.await then st.await = false
  elseif st.base then
    api.nvim_buf_clear_namespace(buf, BASE, 0, -1); st.base = nil
  elseif st.sel and #st.sel > 0 then st.sel = {}
  else return false end
  redraw(buf)
  return true
end

function M.clear(buf)
  local st = st_of(buf)
  if not st then return end
  st.sel, st.range, st.base, st.await = {}, nil, nil, false
  api.nvim_buf_clear_namespace(buf, BASE, 0, -1)
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
end

---------------------------------------------------------------------------
-- 本文の行を小ブロックにする（選んでいない後ろの文章は含めない）
---------------------------------------------------------------------------
--- targets の 'line' を ### に直す。全部の対象を { file, line（見出しの行）} にして返す
local function materialize(targets)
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
        local j, rest = i + 1, false
        while lines[j] and not lines[j]:match('^ ? ? ?#') do
          if not blank(lines[j]) then rest = true end
          j = j + 1
        end
        local out = {}
        for k = 1, i - 1 do out[#out + 1] = lines[k] end
        for _, l in ipairs(ins_before) do out[#out + 1] = l end
        out[#out + 1] = lines[i]
        local heading_row = i - 1 + #ins_before - 1 -- ### の行
        local added = #ins_before
        if rest then
          out[#out + 1] = ''
          out[#out + 1] = '###'
          out[#out + 1] = ''
          added = added + 3
          local k = i + 1
          while blank(lines[k]) and k < j do k = k + 1 end
          for q = k, #lines do out[#out + 1] = lines[q] end
          added = added - (k - (i + 1))
        else
          for q = i + 1, #lines do out[#out + 1] = lines[q] end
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
  for file, ts in pairs(by) do for _, x in ipairs(ts) do out[#out + 1] = { file = file, line = x.line } end end
  return out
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
-- 関係を付ける
---------------------------------------------------------------------------
--- 基準のある画面（自分か、gs を開いた元の go）
function M.base_buf(buf)
  local st = st_of(buf)
  if not st then return nil end
  if st.base then return buf end
  local peer = st.peer
  local pst = peer and st_of(peer)
  if pst and pst.base and api.nvim_buf_is_valid(peer) then return peer end
end

--- r / l を待っている状態か
function M.ready(buf)
  local st = st_of(buf)
  if not st or #(st.sel or {}) == 0 then return false end
  local b = M.base_buf(buf)
  return b ~= nil and (st.await or b ~= buf)
end

--- kind = 'reply' | 'link'
function M.relate(buf, kind)
  local st = st_of(buf)
  local go = require('ordoch.nvim.go')
  local bbuf = M.base_buf(buf)
  if not (st and bbuf and #(st.sel or {}) > 0) then return false end
  local bst = st_of(bbuf)
  if not (st.await or bbuf ~= buf) then return false end
  local ops = require('ordoch.nvim.ops')
  go.save(buf)
  if bbuf ~= buf then go.save(bbuf) end
  local base_pos = api.nvim_buf_get_extmark_by_id(bbuf, BASE, bst.base.mark, {})
  local base_t = bst.base.target
  local sel = st.sel
  st.sel, st.await = {}, false
  -- 基準を先に調べる（選んだ行の分割で行がずれても、名前で追える形にする）
  local ba = hit_of(base_t.file, bst.base.unit_line)
  local at = ba and ops.resolve_target(ba)
  local tags = ba and ops.inherited_tags(ba) or {}
  -- 選んだものを見出しの単位にする（本文の行は ### にする）。基準の行がずれた時のために基準も同じ分割に通す
  local units = materialize(sel)
  table.sort(units, function(x, y)
    if x.file ~= y.file then return x.file < y.file end
    return x.line > y.line
  end)
  if kind == 'reply' then
    for _, u in ipairs(units) do
      local same = at and u.file == at.file and ops.name_at(u.file, u.line) == at.anchor
      if at and not same then
        ops.add_rel(u.file, u.line, { kind = 'reply', text = at.text, file = at.file, anchor = at.anchor })
        for _, r in ipairs(tags) do ops.add_rel(u.file, u.line, r) end
      end
    end
  else
    -- 基準の位置に、選んだ順（上から）にリンクを並べて入れる
    table.sort(units, function(x, y)
      if x.file ~= y.file then return x.file < y.file end
      return x.line < y.line
    end)
    local pos = api.nvim_buf_get_extmark_by_id(bbuf, BASE, bst.base.mark, {})
    local row0, col = (pos[1] or base_pos[1] or 0), (pos[2] or base_pos[2] or 0)
    local line = api.nvim_buf_get_lines(bbuf, row0, row0 + 1, false)[1] or ''
    if #line > 0 and col < #line then col = col + #vim.fn.strcharpart(line:sub(col + 1), 0, 1) end
    for i, u in ipairs(units) do
      local h = hit_of(u.file, u.line)
      if h then
        local t = ops.resolve_target(h)
        if i > 1 then
          api.nvim_buf_set_text(bbuf, row0, col, row0, col, { ' ' })
          col = col + 1
        end
        local n = links.insert(bbuf, row0, col, t.text, t.file, t.anchor)
        col = col + n
      end
    end
  end
  go.save(bbuf)
  if bbuf ~= buf then go.save(buf) end
  -- 基準の位置へ戻る
  local pos = api.nvim_buf_get_extmark_by_id(bbuf, BASE, bst.base.mark, {})
  api.nvim_buf_clear_namespace(bbuf, BASE, 0, -1)
  bst.base = nil
  if bbuf == buf then
    if pos[1] then pcall(api.nvim_win_set_cursor, 0, { pos[1] + 1, pos[2] }) end
  else
    -- gs の右から: 一覧を閉じて、基準の画面へ戻る
    vim.schedule(function() require('ordoch.nvim.search').close(function()
      for _, w in ipairs(api.nvim_list_wins()) do
        if api.nvim_win_get_buf(w) == bbuf then
          api.nvim_set_current_win(w)
          if pos[1] then pcall(api.nvim_win_set_cursor, w, { pos[1] + 1, pos[2] }) end
        end
      end
    end) end)
  end
  require('ordoch.nvim.render').render(bbuf)
  redraw(buf); redraw(bbuf)
  return true
end

---------------------------------------------------------------------------
-- 選んだもの（またはカーソルの所）への操作
---------------------------------------------------------------------------
--- 選んだものがあればそれ、無ければカーソルの対象
function M.targets(buf)
  local st = st_of(buf)
  if st and st.sel and #st.sel > 0 then return vim.deepcopy(st.sel) end
  local t = target_at(buf, api.nvim_win_get_cursor(0)[1])
  return t and { t } or {}
end

--- gt: 選んだもの全部を、選んだグループに入れる
function M.tag(buf)
  local ops = require('ordoch.nvim.ops')
  local go = require('ordoch.nvim.go')
  go.save(buf)
  local ts = M.targets(buf)
  if #ts == 0 then return end
  ops.pick_group(function(gfile)
    local units = materialize(ts)
    for _, u in ipairs(units) do ops.add_rel(u.file, u.line, ops.tag_rel(gfile)) end
    M.clear(buf)
    redraw(buf)
  end)
end

--- x: 除外する。除外だけを表示している時は解除する
function M.exclude(buf)
  local ts = M.targets(buf)
  local st = st_of(buf)
  if #ts == 0 then return end
  local mode_ex = st.mode == 'excluded'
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
  M.clear(buf)
  require('ordoch.nvim.go').apply_filter(buf)
  redraw(buf)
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
