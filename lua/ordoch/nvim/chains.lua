-- 連なりの表示（仕様 16.2.1）。リプライでつながった文章を、連なりごとにまとめて見せる。見るだけの画面。
--   ジャーナルの go の c    表示対象の文章を、リプライの連なりごとにブロックで（m なら未整理だけ・M なら除外済みだけ）
--   グループの go の c      グループ直下に所属するブロックの本文（下位グループの中は含めない）
--   グループの go の C      グループ内のリンクを、リプライ関係で並べ替えた連なりで（元の並びは変えない）
-- 連なり全体は「中で最後に追加された文章」が新しい順。連なりの中は、リプライの親から子の順。
-- Enter 元の所へ / gt 連なりごとまとめて分類 / c・C もう一度で戻る / m・M 絞る（ジャーナル）/ q go を終わる
local Index = require('ordoch.core.index')
local rel = require('ordoch.core.rel')
local thread = require('ordoch.core.thread')
local store = require('ordoch.nvim.store')
local icons = require('ordoch.nvim.icons')

local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.chains')
local NAME = 'ordoch://chains'

local function before(a, b) -- a が b より前（古い）
  local ka, kb = Index.time_key(a.note), Index.time_key(b.note)
  if ka ~= kb then return ka < kb end
  return (a.unit.first or 0) < (b.unit.first or 0)
end

--- units（{note, unit}）を連なりに分ける。連なりの中は親から子の順、連なりは最後に足された文章が新しい順
function M.build(units)
  local by_key, order = {}, {}
  for _, h in ipairs(units) do
    local k = thread.key(h.note, h.unit)
    if not by_key[k] then by_key[k] = h; order[#order + 1] = h end
  end
  local idx = store.index
  local parent, children = {}, {}
  for _, h in ipairs(order) do
    for _, r in ipairs(h.unit.rels) do
      if r.kind == 'reply' then
        local n, u = idx:find_unit(r.file, r.anchor)
        local p = n and u and by_key[thread.key(n, u)]
        if p and p ~= h then
          parent[h] = p
          children[p] = children[p] or {}
          table.insert(children[p], h)
          break
        end
      end
    end
  end
  for _, list in pairs(children) do table.sort(list, before) end
  -- 根から。循環していて根の無い所は、一番古いものを根にする
  local roots = {}
  for _, h in ipairs(order) do if not parent[h] then roots[#roots + 1] = h end end
  table.sort(roots, before)
  local seen, chains = {}, {}
  local function walk(h, depth, chain)
    if seen[h] then return end
    seen[h] = true
    chain[#chain + 1] = { note = h.note, unit = h.unit, depth = depth, only = h.only }
    for _, c in ipairs(children[h] or {}) do walk(c, depth + 1, chain) end
  end
  for _, r in ipairs(roots) do
    local chain = {}
    walk(r, 0, chain)
    chains[#chains + 1] = chain
  end
  local rest = vim.tbl_filter(function(h) return not seen[h] end, order)
  table.sort(rest, before)
  for _, h in ipairs(rest) do
    if not seen[h] then
      local chain = {}
      walk(h, 0, chain)
      chains[#chains + 1] = chain
    end
  end
  local function newest(chain)
    local best
    for _, x in ipairs(chain) do if not best or before(best, x) then best = x end end
    return best
  end
  table.sort(chains, function(a, b) return before(newest(b), newest(a)) end)
  return chains
end

local function body_of(x)
  local lines = store.read(x.note.file) or {}
  local body = {}
  local from, to = x.unit.body_first or 0, x.unit.body_last or -1
  if x.only then from, to = math.max(from, x.only[1]), math.min(to, x.only[2]) end -- 範囲を選んだ時は、その行だけ
  for l = from, to do
    local t = lines[l]
    if t and not rel.parse_line(t) then body[#body + 1] = t end
  end
  while body[1] and not body[1]:match('%S') do table.remove(body, 1) end
  while body[#body] and not body[#body]:match('%S') do table.remove(body) end
  return body
end

--- 画面に出す。kind = 'chains'（本文つき・連なりごと）| 'bodies'（本文つき・並びのまま）| 'links'（リンクの行・連なりごと）
local function render(buf, chains, kind)
  local lines, owner, heads = {}, {}, {}
  local function push(text, x, head, chain_i)
    lines[#lines + 1] = text
    owner[#lines] = { x = x, chain = chain_i }
    if head then heads[#lines] = head end
  end
  local function push_sec(text, x, ci, section)
    lines[#lines + 1] = text
    owner[#lines] = { x = x, chain = ci, section = section, header = true }
    heads[#lines] = { mark = 2, date = 0 }
  end
  if kind == 'links' then
    -- 連なり（2件以上）は見出し付き、リプライを持たないものは「単独」にまとめる
    local multi, single = {}, {}
    for ci, chain in ipairs(chains) do
      if #chain >= 2 then multi[#multi + 1] = ci else single[#single + 1] = ci end
    end
    local function item(x, ci, section)
      local label = Index.label(x.note, x.unit)
      local date = x.note.date and ('  ' .. x.note.date:sub(6):gsub('%-', '/')) or ''
      lines[#lines + 1] = '   ' .. label .. date
      owner[#lines] = { x = x, chain = ci, section = section }
      heads[#lines] = { mark = 0, date = #date, indent = 3 }
    end
    for _, ci in ipairs(multi) do
      local chain = chains[ci]
      local newest = chain[1]
      for _, x in ipairs(chain) do if before(newest, x) then newest = x end end
      local nd = newest.note.date and newest.note.date:sub(6):gsub('%-', '/') or ''
      push_sec(('## 連なり %d 件（最新 %s）'):format(#chain, nd), chain[1], ci, ci)
      for _, x in ipairs(chain) do item(x, ci, ci) end
    end
    if #single > 0 then
      push_sec('## 単独', chains[single[1]][1], single[1], #chains + 1)
      for _, ci in ipairs(single) do item(chains[ci][1], ci, #chains + 1) end
    end
  else
    for ci, chain in ipairs(chains) do
      for i, x in ipairs(chain) do
        local n, u = x.note, x.unit
        local label = Index.label(n, u)
        local date = n.date and ('  ' .. n.date:sub(6):gsub('%-', '/')) or ''
        local mark = string.rep('#', math.max(u.level, 2))
        push(mark .. ' ' .. label .. date, x, { mark = #mark, date = #date }, ci)
        push('', x, nil, ci)
        for _, t in ipairs(body_of(x)) do push(t, x, nil, ci) end
        if i < #chain or ci < #chains then push('', x, nil, ci) end
      end
    end
  end
  if #lines == 0 then lines = { '（表示するものがありません）' } end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for row, hd in pairs(heads) do
    local text = lines[row]
    if hd.mark > 0 then
      api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { end_col = hd.mark, hl_group = 'OrdochMark' .. math.min(hd.mark, 3) })
    end
    if hd.date > 0 then
      api.nvim_buf_set_extmark(buf, ns, row - 1, #text - hd.date, { end_col = #text, hl_group = 'OrdochHelp' })
    end
    local o = owner[row]
    for _, r in ipairs((not o.header) and o.x.unit.rels or {}) do
      if r.kind == 'reply' then
        api.nvim_buf_set_extmark(buf, ns, row - 1, hd.indent or 0, { virt_text = { { icons.char('reply') .. ' ', icons.hl('reply') } }, virt_text_pos = 'inline' })
        break
      end
    end
  end
  return owner
end

--- 画面を開く（または開き直す）。spec = { chains, kind, status, back(), quit(), keys = { キー = function() end }, origin }
function M.open(spec)
  local ops = require('ordoch.nvim.ops')
  local buf = vim.fn.bufnr(NAME)
  if buf == -1 then
    buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_name(buf, NAME)
  end
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  local from = api.nvim_get_current_buf()
  if from ~= buf then M.origin = { buf = from, pos = api.nvim_win_get_cursor(0) } end
  local owner = render(buf, spec.chains, spec.kind)
  M.owner = owner
  vim.b[buf].ordoch_chain_kind = spec.kind
  api.nvim_set_current_buf(buf)
  -- Tab でリンクに乗って隠れたままのカーソルを、この画面では必ず出す。前の画面の行が残らないよう、位置も範囲に収める
  require('ordoch.nvim.nav').show_cursor()
  pcall(api.nvim_win_set_cursor, 0, { math.max(math.min(api.nvim_win_get_cursor(0)[1], api.nvim_buf_line_count(buf)), 1), 0 })
  vim.wo.wrap = true
  vim.b[buf].ordoch_help = { n = spec.help or { spec.status or '連なり', 'Enter 開く', 'gt タグ', 'q 終わる' } }
  require('ordoch.nvim.help').update()
  -- 前の設定のキーを消してから付け直す
  for _, k in ipairs(M.keys or {}) do pcall(vim.keymap.del, 'n', k, { buffer = buf }) end
  M.keys = {}
  local o = { buffer = buf, nowait = true }
  local function map(k, fn) vim.keymap.set('n', k, fn, o); M.keys[#M.keys + 1] = k end
  local function here() local x = owner[api.nvim_win_get_cursor(0)[1]]; return x end
  map('<CR>', function()
    local h = here()
    if h and h.x then ops.open_line(h.x.note.file, h.x.unit.line or h.x.unit.first) end
  end)
  map('gt', function()
    local h = here()
    if not (h and h.chain) then return end
    local picked = spec.chains[h.chain]
    ops.pick_group(function(gfile)
      for _, x in ipairs(picked) do
        if x.unit.line then ops.add_rel(x.note.file, x.unit.line, ops.tag_rel(gfile)) end
      end
      vim.notify(('連なり %d 件にタグを付けました'):format(#picked))
    end)
  end)
  for k, fn in pairs(spec.keys or {}) do map(k, fn) end
  return buf
end

--- 連なりの画面から、元の画面へ戻る
function M.back()
  local o = M.origin
  if o and api.nvim_buf_is_valid(o.buf) then
    api.nvim_set_current_buf(o.buf)
    pcall(api.nvim_win_set_cursor, 0, o.pos)
  end
  M.shown = nil
end

---------------------------------------------------------------------------
-- ジャーナルの go の c
---------------------------------------------------------------------------
local function unit_state(n, u)
  local function look(unit)
    local st
    for _, r in ipairs(unit and unit.rels or {}) do
      if r.kind == 'notag' then return 'excluded' end
      if r.kind == 'tag' then st = 'classified' end
    end
    return st
  end
  local s = look(u)
  if s then return s end
  -- 親（同じノートの題・直前の ##）の分類を引き継ぐ
  local prev_block
  for _, v in ipairs(n.units) do
    if v == u then break end
    if v.level == 2 then prev_block = v end
  end
  if u.level >= 3 then s = look(prev_block); if s then return s end end
  for _, v in ipairs(n.units) do if v.level == 1 then s = look(v); if s then return s end end end
  return 'unsorted'
end

local function journal_units(buf)
  local go = require('ordoch.nvim.go')
  local st = go.state[buf]
  go.save(buf)
  local idx = store.refresh()
  local out = {}
  for _, sg in ipairs(go.segments(buf)) do
    local n = idx.notes[sg.file]
    if n then
      for _, u in ipairs(n.units) do
        if u.level >= 2 and u.line then
          local state = unit_state(n, u)
          local keep = true
          if st.mode == 'unsorted' then keep = state == 'unsorted'
          elseif st.mode == 'excluded' then keep = state == 'excluded'
          elseif st.mode == 'unchecked' or st.mode == 'checked' or st.mode == 'checkall' then
            keep = false
            for _, r in ipairs(u.rels or {}) do
              if r.kind == 'tag' and r.check ~= nil and (st.mode == 'checkall' or r.check == (st.mode == 'checked')) then keep = true end
            end
          end
          local x = { note = n, unit = u }
          if keep and #body_of(x) > 0 then out[#out + 1] = x end
        end
      end
    end
  end
  return out
end

--- go の c。もう一度（または元の画面で）押すと戻る
function M.journal(buf)
  local go = require('ordoch.nvim.go')
  local st = go.state[buf]
  if not st then return end
  if M.shown == 'journal' and vim.fn.bufnr(NAME) == api.nvim_get_current_buf() then
    M.back()
    if st.chain_set_mode then st.mode = nil; st.chain_set_mode = false end
    go.apply_filter(M.go_buf or buf)
    st.display = nil
    return require('ordoch.nvim.go_sel').set_help(buf)
  end
  local gsel = require('ordoch.nvim.go_sel')
  -- 何か選んでいる時は、選んだものだけを連なりで見せる（範囲を選んだ時はその行だけ）
  if gsel.count() > 0 then
    local picked = gsel.selected_units()
    if #picked > 0 then
      M.go_buf = buf
      M.shown = 'journal'
      st.display = 'chains'
      local function quit() M.back(); st.display = nil; go.close() end
      M.open({
        chains = M.build(picked), kind = 'chains',
        help = { 'go', '選んだものだけ', ('選択 %d'):format(#picked), '連なり表示', 'Enter 開く', 'gt タグ', 'c 戻る', 'q 終わる' },
        keys = { c = function() M.journal(buf) end, q = quit, ['<C-x>'] = quit },
      })
      return
    end
  end
  -- 全部の日記の連なりは長すぎて読めない。未整理だけ（m）か除外だけ（M）でだけ。何も絞っていなければ c は m にして開く
  st.chain_set_mode = false
  if not st.mode then st.mode = 'unsorted'; st.chain_set_mode = true end
  M.go_buf = buf
  M.shown = 'journal'
  st.display = 'chains'
  local function show()
    local mode = st.mode == 'unsorted' and '未整理だけ' or (st.mode == 'excluded' and '除外だけ' or (({ unchecked = '未チェックだけ', checkall = 'チェック全部', checked = '済みだけ' })[st.mode] or '全部'))
    M.open({
      chains = M.build(journal_units(buf)), kind = 'chains',
      help = { 'go', mode, '連なり表示', 'm 未整理', 'M 除外', 'gl 未チェック', 'gL 済み', 'Enter 開く', 'gt タグ', 'c 戻る', 'q 終わる' },
      keys = {
        c = function() M.journal(buf) end,
        m = function() st.mode = st.mode ~= 'unsorted' and 'unsorted' or nil; show() end,
        M = function() st.mode = st.mode ~= 'excluded' and 'excluded' or nil; show() end,
        gl = function() st.mode = st.mode ~= 'unchecked' and 'unchecked' or nil; show() end,
        gL = function() st.mode = st.mode == 'checkall' and 'checked' or (st.mode ~= 'checked' and 'checkall' or nil); show() end,
        q = function() M.back(); st.display = nil; go.close() end,
        ['<C-x>'] = function() M.back(); st.display = nil; go.close() end,
      },
    })
  end
  show()
end

---------------------------------------------------------------------------
-- グループの go の c / C
---------------------------------------------------------------------------
--- kind = 'bodies'（c）| 'links'（C）。同じキーをもう一度で戻る
function M.group(buf, kind)
  local views = require('ordoch.nvim.views')
  local gfile = views.kind[buf]
  if not gfile or gfile == 'index' then return end
  if M.shown == 'group:' .. kind and vim.fn.bufnr(NAME) == api.nvim_get_current_buf() then
    return M.back()
  end
  M.shown = 'group:' .. kind
  local idx = store.refresh()
  local units = {}
  local gsel = require('ordoch.nvim.go_sel')
  local picked = gsel.count() > 0 and gsel.selected_units() or {}
  if #picked > 0 then
    units = picked -- 選んでいる時は、選んだものだけ
  else
    for _, m in ipairs(idx:members(gfile)) do units[#units + 1] = { note = m.note, unit = m.unit } end
  end
  local chains
  if kind == 'bodies' then
    chains = {}
    for _, x in ipairs(units) do chains[#chains + 1] = { x } end
  else
    chains = M.build(units)
  end
  local function other(k) return function() M.group(buf, k) end end
  M.open({
    chains = chains, kind = kind,
    help = { 'go', #picked > 0 and '選んだものだけ' or (kind == 'bodies' and '直下の本文' or 'リンクの連なり'), 'Enter 開く', 'gt タグ', 'c 本文', 'C 連なり', 'q 戻る' },
    keys = {
      c = kind == 'bodies' and function() M.back() end or other('bodies'),
      C = kind == 'links' and function() M.back() end or other('links'),
      q = function() M.back() end,
    },
  })
  vim.fn.bufnr(NAME)
end

return M
