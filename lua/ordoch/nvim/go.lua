-- go: 全部の日記を1本につないだ流れで、整理・分類する（仕様書 16）。
--
--   ・日記（日付ノート）だけを古い順につなぐ。今いる所から始まり、上・下へ動くと前後の日記を読み足す。
--   ・本文はそのまま書き直せる。保存は日ごとに、元の日記のファイルへ戻す（表示のつながりでファイルを書き換えない）。
--     どの行がどの日記かは、各日の1行目に付けた印（extmark）で覚える。
--   ・キー（go の中）: Space・v・V で選ぶ / gt 入れる / l r R つなぐ / y コピー / q 一段戻る（選択を解除→go を終える）
--     絞り込み gm（未所属だけ）・gM（外したものだけ）・gb・gB と、gx（外す）は go の外でも使える。
local links = require('ordoch.nvim.links')
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local store = require('ordoch.nvim.store')
local help = require('ordoch.nvim.help')

local M = {}
local api = vim.api
local function ops_follow() return require('ordoch.nvim.ops').follow() end
local SEG = api.nvim_create_namespace('ordoch.go.seg')
local FILTER = api.nvim_create_namespace('ordoch.go.filter')
local LOAD = 5        -- 一度に読み足す日数
local EDGE = 40       -- 端からこの行数に近づいたら読み足す

-- バッファごとの状態: { files = {mark id -> file}, orig = {file -> {fm, body}}, first_i, last_i, list, ungrouped, origin }
M.state = {}

local function read_parts(file)
  -- ディスクの中身（store.read は画面の中身を返すので使わない）
  local lines = require('ordoch.nvim.fs').read(store.path(file)) or {}
  local doc = parse.parse(lines)
  local n = doc.frontmatter and doc.frontmatter.last or 0
  local fm, body = {}, {}
  for i = 1, n do fm[#fm + 1] = lines[i] end
  for i = n + 1, #lines do body[#body + 1] = lines[i] end
  return fm, body
end

--- 日ごとの範囲 { {first, last, file, id} }（1始まり・上から）
function M.segments(buf)
  local st = M.state[buf]
  if not st then return {} end
  local marks = api.nvim_buf_get_extmarks(buf, SEG, 0, -1, {})
  table.sort(marks, function(a, b) return a[2] < b[2] end)
  local out = {}
  local n = api.nvim_buf_line_count(buf)
  for i, m in ipairs(marks) do
    local first = m[2] + 1
    local last = marks[i + 1] and marks[i + 1][2] or n
    out[#out + 1] = { first = first, last = last, file = st.files[m[1]], id = m[1] }
  end
  return out
end

local function seg_at(buf, lnum)
  for _, s in ipairs(M.segments(buf)) do
    if lnum >= s.first and lnum <= s.last then return s end
  end
end

local function put_mark(buf, row0, file)
  -- 印の右に行を入れたら、印は下へずれる（境目に足した行は前の日に入る）
  local id = api.nvim_buf_set_extmark(buf, SEG, row0, 0, {})
  M.state[buf].files[id] = file
end

--- files（古い順）の本文を at（0始まりの行）に入れる
local function insert_days(buf, at, files)
  local st = M.state[buf]
  local all, starts = {}, {}
  for _, f in ipairs(files) do
    local fm, body = read_parts(f)
    if #body == 0 then body = { '' } end
    st.orig[f] = { fm = fm, body = body }
    starts[#starts + 1] = { row = #all, file = f }
    for _, l in ipairs(body) do all[#all + 1] = l end
  end
  if #all == 0 then return 0 end
  st.loading = true
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1 -- 読み足しは取り消しの対象にしない
  api.nvim_buf_set_lines(buf, at, at, false, all)
  links.hide(buf)
  vim.bo[buf].undolevels = undolevels
  st.loading = false
  for _, s in ipairs(starts) do put_mark(buf, at + s.row, s.file) end
  return #all
end

---------------------------------------------------------------------------
-- 保存: 日ごとに、変わった所だけ元のファイルへ
---------------------------------------------------------------------------
function M.save(buf)
  local st = M.state[buf]
  if not st or st.loading then return end
  -- 1日分を書くと、改名がほかの日のリンクに及び、画面の中身が変わることがある。毎回、今の画面から取り直す
  local done = {}
  local function next_seg()
    for _, sg in ipairs(M.segments(buf)) do if not done[sg.file] then return sg end end
  end
  while true do
    local s = next_seg()
    if not s then break end
    done[s.file] = true
    local lines = links.reveal(buf)
    local body = {}
    for i = s.first, s.last do body[#body + 1] = lines[i] end
    local o = st.orig[s.file]
    if o and not vim.deep_equal(o.body, body) then
      local text = table.concat(body, '')
      if not text:match('%S') then
        -- 1日分がまるごと消えた: ファイルは消さない（取り消しで戻せるように、何もしない）
        if not st.warned then
          vim.notify(s.file .. ': 中身が空になったので保存しません', vim.log.levels.WARN)
          st.warned = true
        end
      else
        local out = {}
        for _, l in ipairs(o.fm) do out[#out + 1] = l end
        for _, l in ipairs(body) do out[#out + 1] = l end
        store.write(s.file, out)
        pcall(function() require('ordoch.nvim.backup').keep_version(s.file, out) end)
        o.body = body
      end
    end
  end
  vim.bo[buf].modified = false
end

--- ファイルがほかの所（AI・同期・外のエディタ・別の画面）で変わっていたら、その日の分に取り込む。
--- 書いている途中の文は消さない（読み込んだ時の版・今の画面・ディスクの3つを合わせる）
local function reload_changed(buf)
  local st = M.state[buf]
  if not st then return end
  local merge = require('ordoch.core.merge')
  -- 下の日から順に。上の日の行数が変わっても、これから直す下の日の行の位置はずれない
  -- （上から順だと、2日以上が同時に変わった時、ずれた行の位置で別の日の行を書き換えて、日付の行などが壊れた）
  local segs = M.segments(buf)
  for k = #segs, 1, -1 do
    local s = segs[k]
    local fm, disk = read_parts(s.file)
    local o = st.orig[s.file]
    if o and not vim.deep_equal(o.body, disk) then
      local lines = links.reveal(buf)
      local mine = {}
      for i = s.first, s.last do mine[#mine + 1] = lines[i] end
      local new
      if vim.deep_equal(mine, o.body) then
        new = disk
      else
        local merged, ok = merge.merge3(o.body, mine, disk)
        if ok then new = merged else new = mine end
      end
      if #new == 0 then new = { '' } end
      st.loading = true
      api.nvim_buf_set_lines(buf, s.first - 1, s.last, false, new)
      links.hide(buf, true)
      st.loading = false
      -- 1行目に付けた印が消えないよう付け直す
      pcall(api.nvim_buf_del_extmark, buf, SEG, s.id)
      st.files[s.id] = nil
      put_mark(buf, s.first - 1, s.file)
      st.orig[s.file] = { fm = fm, body = disk }
      -- 合わせた結果が、ディスクと違えば（書いている分がある）保存の対象になる
      vim.bo[buf].modified = true
    end
  end
  M.save(buf)
end
M.refresh_external = function()
  for buf in pairs(M.state) do
    if api.nvim_buf_is_valid(buf) then
      reload_changed(buf)
      require('ordoch.nvim.render').render(buf)
    end
  end
end

---------------------------------------------------------------------------
-- 読み足し
---------------------------------------------------------------------------
local function load_more(buf)
  local st = M.state[buf]
  if not st or st.loading then return end
  local cur = api.nvim_win_get_cursor(0)
  if cur[1] <= EDGE and st.first_i > 1 then
    local from = math.max(1, st.first_i - LOAD)
    local files = {}
    for i = from, st.first_i - 1 do files[#files + 1] = st.list[i].file end
    local view = vim.fn.winsaveview()
    local n = insert_days(buf, 0, files)
    st.first_i = from
    view.lnum = view.lnum + n
    view.topline = view.topline + n
    vim.fn.winrestview(view)
  end
  local count = api.nvim_buf_line_count(buf)
  if cur[1] >= count - EDGE and st.last_i < #st.list then
    local to = math.min(#st.list, st.last_i + LOAD)
    local files = {}
    for i = st.last_i + 1, to do files[#files + 1] = st.list[i].file end
    insert_days(buf, count, files)
    st.last_i = to
  end
end

---------------------------------------------------------------------------
-- 単位（go の中）
---------------------------------------------------------------------------
--- 範囲 a..b の行に触れた単位。{ {seg, line（バッファの見出しの行）} }（同じものは1回）
--- 範囲で選んだときは、中身の無い所（日付の下の空行など）は数えない
local function units_in(buf, a, b)
  local lines = links.reveal(buf)
  local out, seen = {}, {}
  for _, s in ipairs(M.segments(buf)) do
    if s.last >= a and s.first <= b then
      local part = {}
      for i = s.first, s.last do part[#part + 1] = lines[i] end
      local doc = parse.parse(part)
      for l = math.max(a, s.first), math.min(b, s.last) do
        local block, sub = parse.at(doc, l - s.first + 1)
        local hl
        if sub then hl = sub.line
        elseif block and block.kind == 'block' then hl = block.line
        elseif doc.title then hl = doc.title.line end
        local text = part[l - s.first + 1] or ''
        local counts = a == b or (text:match('%S') and not rel.parse_line(text) and not text:match('^ ? ? ?#'))
        if hl and counts and not seen[s.first + hl - 1] then
          seen[s.first + hl - 1] = true
          out[#out + 1] = { seg = s, line = s.first + hl - 1 }
        end
      end
    end
  end
  return out
end

--- 画面に読み込まれている日のファイル file の、いまの中身（前付け＋本文）。無ければ nil
function M.file_lines(file)
  for buf, st in pairs(M.state) do
    if st.journal and st.vault == store.vault and api.nvim_buf_is_valid(buf) and st.orig[file] then
      local lines = links.reveal(buf)
      for _, s in ipairs(M.segments(buf)) do
        if s.file == file then
          local out = {}
          for _, l in ipairs(st.orig[file].fm) do out[#out + 1] = l end
          for i = s.first, s.last do out[#out + 1] = lines[i] end
          return out
        end
      end
    end
  end
end

--- ファイル file の新しい中身 lines を、画面に読み込まれている日へ反映する（変わった所だけ入れ替える）。
--- 反映したら true（呼び出し側がファイルへ書く）
function M.apply_file(file, lines)
  for buf, st in pairs(M.state) do
    if st.journal and st.vault == store.vault and api.nvim_buf_is_valid(buf) and st.orig[file] then
      for _, s in ipairs(M.segments(buf)) do
        if s.file == file then
          local doc = parse.parse(lines)
          local n = doc.frontmatter and doc.frontmatter.last or 0
          local fm, body = {}, {}
          for i = 1, n do fm[#fm + 1] = lines[i] end
          for i = n + 1, #lines do body[#body + 1] = lines[i] end
          if #body == 0 then body = { '' } end
          local cur = {}
          local all = links.reveal(buf)
          for i = s.first, s.last do cur[#cur + 1] = all[i] end
          -- 前と後ろの同じ所は触らない（カーソルや印を動かさないため）
          local a = 1
          while a <= #cur and a <= #body and cur[a] == body[a] do a = a + 1 end
          local ce, be = #cur, #body
          while ce >= a and be >= a and cur[ce] == body[be] do ce = ce - 1; be = be - 1 end
          if a <= ce or a <= be then
            local repl = {}
            for i = a, be do repl[#repl + 1] = body[i] end
            st.loading = true
            api.nvim_buf_set_lines(buf, s.first - 1 + a - 1, s.first - 1 + ce, false, repl)
            links.hide(buf, true)
            st.loading = false
            if a == 1 then -- 日の1行目を置き換えると、境目の印が消える。付け直す
              pcall(api.nvim_buf_del_extmark, buf, SEG, s.id)
              st.files[s.id] = nil
              put_mark(buf, s.first - 1, file)
            end
          end
          st.orig[file] = { fm = fm, body = body }
          if a <= ce or a <= be then require('ordoch.nvim.render').render(buf) end
          return true
        end
      end
    end
  end
  return false
end

--- go の画面の行 row → { その日のファイル, ファイルの中の行 }
function M.file_pos(buf, row)
  local s = seg_at(buf, row)
  if not s then return nil, nil end
  local fm = M.state[buf].orig[s.file] and M.state[buf].orig[s.file].fm or {}
  return s.file, #fm + (row - s.first + 1)
end

--- ファイル file の行 fline → go の画面の行（その日が読み込まれていなければ nil）
function M.buf_line(buf, file, fline)
  for _, s in ipairs(M.segments(buf)) do
    if s.file == file then
      local fm = M.state[buf].orig[file] and M.state[buf].orig[file].fm or {}
      return math.max(s.first, math.min(s.last, s.first + fline - #fm - 1))
    end
  end
end

--- カーソルの単位を、索引の当たりの形で（gc・gR を go の中で使うため）
function M.hit_at_cursor(buf)
  local l = api.nvim_win_get_cursor(0)[1]
  local units = units_in(buf, l, l)
  if #units == 0 then return nil end
  M.save(buf)
  local u = units[1]
  local fm = M.state[buf].orig[u.seg.file].fm
  local file_line = #fm + (u.line - u.seg.first + 1)
  local idx = store.refresh()
  local n = idx.notes[u.seg.file]
  if not n then return nil end
  for _, x in ipairs(n.units) do
    if x.line == file_line then return { kind = 'unit', note = n, unit = x } end
  end
  return { kind = 'unit', note = n, unit = n.units[1] }
end

--- 単位の見出しの下に関係を足す（go のバッファを直接書き換えて、保存で元の日記へ）
---------------------------------------------------------------------------
-- 未所属だけ表示（m）: 分類済みの単位の行を隠す
---------------------------------------------------------------------------
local function classified(rels)
  for _, r in ipairs(rels) do
    if r.kind == 'tag' or r.kind == 'notag' then return true end
  end
  return false
end

--- gC で付けたチェックのうち、まだ付いていない（[ ]）ものがあるか
local function has_check(rels, want) -- want: false = まだ（[ ]）・true = 済み（[x]）・nil = どちらでも（チェックの付いたもの全部）
  for _, r in ipairs(rels) do
    if r.kind == 'tag' and r.check ~= nil and (want == nil or r.check == want) then return true end
  end
  return false
end

--- チェックの絞り込み（gb / gB）の名前 → 見るチェックの状態
local CHECK_MODES = { unchecked = false, checked = true, checkall = 'any' }
M.CHECK_MODES = CHECK_MODES

local function has_notag(rels)
  for _, r in ipairs(rels) do if r.kind == 'notag' then return true end end
  return false
end

local function has_notag(rels)
  for _, r in ipairs(rels) do if r.kind == 'notag' then return true end end
  return false
end

--- m / M で隠している行（バッファの行番号 → true）
function M.hidden_rows(buf)
  local hidden = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, FILTER, 0, -1, { details = true })) do
    local d = m[4]
    if d and d.conceal_lines then
      for r = m[2] + 1, (d.end_row or m[2]) + 1 do hidden[r] = true end
    end
  end
  return hidden
end

--- 隠している行を飛ばして d（+1 下・-1 上）へ n 行動く。画面の見た目とカーソルの動きを合わせる
function M.step(buf, d, n)
  local hidden = M.hidden_rows(buf)
  local pos = api.nvim_win_get_cursor(0)
  local row, last = pos[1], api.nvim_buf_line_count(buf)
  for _ = 1, n do
    local r = row + d
    while r >= 1 and r <= last and hidden[r] do r = r + d end
    if r < 1 or r > last then break end
    row = r
  end
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  api.nvim_win_set_cursor(0, { row, math.min(pos[2], math.max(#line - 1, 0)) })
end

--- カーソルが隠れた行にあれば、近い見える行へ
function M.snap_cursor(buf)
  if api.nvim_get_current_buf() ~= buf then return end
  local hidden = M.hidden_rows(buf)
  local row = api.nvim_win_get_cursor(0)[1]
  if not hidden[row] then return end
  local last = api.nvim_buf_line_count(buf)
  local r = row
  while r <= last and hidden[r] do r = r + 1 end
  if r > last then
    r = row
    while r >= 1 and hidden[r] do r = r - 1 end
  end
  if r >= 1 and r <= last then api.nvim_win_set_cursor(0, { r, 0 }) end
end

local function apply_filter_raw(buf)
  api.nvim_buf_clear_namespace(buf, FILTER, 0, -1)
  local st = M.state[buf]
  if not st then return end
  -- 日の境目: 日付の上に1行あける（画面だけ）
  local function gap(sg) pcall(api.nvim_buf_set_extmark, buf, FILTER, sg.first - 1, 0, { virt_lines = { { { '', '' } } }, virt_lines_above = true }) end
  if not st.mode then
    for i, sg in ipairs(M.segments(buf)) do if i > 1 then gap(sg) end end
    return
  end
  local excluded = st.mode == 'excluded' or CHECK_MODES[st.mode] ~= nil -- 「当てはまるものだけ」を出す絞り込み
  local lines = links.reveal(buf)
  local function hide_rows(a, b) -- バッファの行 a..b（1始まり）
    if b >= a then pcall(api.nvim_buf_set_extmark, buf, FILTER, a - 1, 0, { end_row = b - 1, conceal_lines = '' }) end
  end
  local shown_days = 0
  for _, s in ipairs(M.segments(buf)) do
    local part = {}
    for i = s.first, s.last do part[#part + 1] = lines[i] end
    local doc = parse.parse(part)
    local base = s.first - 1
    local gone = {} -- この日の、隠した行（日の中の行番号）
    local function hide(a, b)
      hide_rows(a, b)
      for r = a, b do gone[r - base] = true end
    end
    -- 未所属だけ: 分類済み・除外済みを隠す。除外だけ: 除外されていないものを隠す
    local function own(rels)
      if CHECK_MODES[st.mode] ~= nil then
        local w = CHECK_MODES[st.mode]
        if w == 'any' then w = nil end -- （x and false or nil は nil になる）
        return has_check(rels, w)
      end
      if excluded then return has_notag(rels) end
      return classified(rels)
    end
    local function hid(o, inh) if excluded then return not (o or inh) end return o or inh end
    local note_o = doc.title and own(rel.rels_at(part, doc.title.line)) or false
    for bi, b in ipairs(doc.blocks) do
      local o
      if b.kind == 'intro' then
        o = note_o
        -- タイトルの行（日付）は区切りとして残す。中身だけ隠す
        local from = (doc.title and doc.title.line or 0) + 1
        local to = b.subs[1] and b.subs[1].line - 1 or b.last
        local empty = true
        for i = from, to do if part[i] and part[i]:match('%S') and not rel.parse_line(part[i]) then empty = false end end
        if hid(o, false) or empty then hide(base + from, base + to) end
      else
        o = note_o or own(rel.rels_at(part, b.line))
        local to = b.subs[1] and b.subs[1].line - 1 or b.last
        if hid(o, false) then hide(base + b.line, base + to) end
      end
      for _, sb in ipairs(b.subs) do
        if hid(own(rel.rels_at(part, sb.line)), o) then hide(base + sb.line, base + sb.last) end
      end
      local _ = bi
    end
    -- 見える中身が1行もない日は、日付の行ごと隠す（日付だけが残らないように）
    local any, had = false, false
    for i = (doc.title and doc.title.line or 0) + 1, #part do
      if part[i]:match('%S') then
        had = true
        if not gone[i] then any = true; break end
      end
    end
    if had and not any then
      hide_rows(s.first, s.last)
    else
      shown_days = shown_days + 1
      if shown_days > 1 then gap(s) end
    end
  end
end

--- 絞り込み（m / M）を引き直す。前後で同じブロックを保ち、画面の同じ高さにカーソルが居るようにする。
--- 隠れてしまう時は、近い見えるブロックへ
function M.apply_filter(buf)
  local st = M.state[buf]
  local was = M.filtered and M.filtered[buf]
  M.filtered = M.filtered or {}
  M.filtered[buf] = st and st.mode ~= nil or nil
  -- 絞り込みを使っている時（入る・切り替える・やめる）だけ、位置を保つ。普通の書き込みの邪魔をしない
  local keep = (was or M.filtered[buf]) and api.nvim_get_current_buf() == buf and api.nvim_get_mode().mode == 'n'
  local wl = keep and vim.fn.winline() or nil
  local row_before = keep and api.nvim_win_get_cursor(0)[1] or nil
  apply_filter_raw(buf)
  M.snap_cursor(buf)
  if wl and api.nvim_get_current_buf() == buf and api.nvim_win_get_cursor(0)[1] == row_before then
    pcall(function()
      vim.cmd('normal! zt')
      if wl > 1 then vim.cmd(('normal! %d\25'):format(wl - 1)) end
    end)
  end
end

---------------------------------------------------------------------------
-- 開く・閉じる
---------------------------------------------------------------------------
local function set_help(buf) require('ordoch.nvim.go_sel').set_help(buf) end

--- 普通のノートの上で go（gs の右）。1ファイルだけの「ジャーナル」として扱う
function M.attach_note(buf, file, peer)
  if M.state[buf] then return M.state[buf] end
  local lines = links.reveal(buf)
  local st = { journal = true, note = true, files = {}, orig = { [file] = { fm = {}, body = lines } },
    vault = store.vault, active = false, peer = peer }
  M.state[buf] = st
  put_mark(buf, 0, file)
  M.enter(buf)
  return st
end

function M.detach_note(buf)
  local st = M.state[buf]
  if not st or not st.note then return end
  M.save(buf)
  M.leave(buf)
  if api.nvim_buf_is_valid(buf) then api.nvim_buf_clear_namespace(buf, SEG, 0, -1) end
  M.state[buf] = nil
end

--- Enter: 元の日記の同じ所へ
function M.open_original()
  local buf = api.nvim_get_current_buf()
  local l = api.nvim_win_get_cursor(0)[1]
  local s = seg_at(buf, l)
  if not s then return end
  M.save(buf)
  local fm = M.state[buf].orig[s.file].fm
  require('ordoch.nvim.ops').open_line(s.file, #fm + (l - s.first) + 1)
end

function M.close()
  local buf = api.nvim_get_current_buf()
  local st = M.state[buf]
  if not st then return end
  M.save(buf)
  M.leave(buf)
end

--- 日記 file を画面に出して（読み込まれていなければ、そこまでの日を読み足して）fline（ファイルの行）へ動く
function M.show_diary(file, fline, top)
  local buf = M.open_journal()
  local st = M.state[buf]
  local idx
  for i, n in ipairs(st.list) do if n.file == file then idx = i end end
  if not idx then return false end
  st.loading = false
  while idx < st.first_i do
    local from = math.max(1, st.first_i - LOAD)
    local files = {}
    for i = from, st.first_i - 1 do files[#files + 1] = st.list[i].file end
    insert_days(buf, 0, files)
    st.first_i = from
  end
  while idx > st.last_i do
    local to = math.min(#st.list, st.last_i + LOAD)
    local files = {}
    for i = st.last_i + 1, to do files[#files + 1] = st.list[i].file end
    insert_days(buf, api.nvim_buf_line_count(buf), files)
    st.last_i = to
  end
  local row = M.buf_line(buf, file, fline or 1) or 1
  api.nvim_win_set_cursor(0, { row, 0 })
  if top then vim.cmd('normal! zt') end
  return true
end

--- file の日の一番下へカーソルを動かす（その日が読み込まれていなければ何もしない）
function M.goto_end(buf, file)
  for _, sg in ipairs(M.segments(buf)) do
    if sg.file == file then
      local l = api.nvim_buf_get_lines(buf, sg.last - 1, sg.last, false)[1] or ''
      api.nvim_win_set_cursor(0, { sg.last, #l })
    end
  end
end

--- go を始める（ジャーナルの画面の中で。表示・カーソル・位置は何も変えない）
function M.enter(buf)
  local st = M.state[buf]
  if not st or st.active then return end
  st.active = true
  local sel = require('ordoch.nvim.go_sel')
  local o = { buffer = buf, nowait = true }
  local map = vim.keymap.set
  st.keys = {}
  local function m(modes, lhs, fn)
    map(modes, lhs, function()
      local ok, err = pcall(fn)
      if not ok then vim.notify('go: ' .. tostring(err), vim.log.levels.ERROR) end
    end, o)
    st.keys[#st.keys + 1] = { modes, lhs }
  end
  m('n', 'v', function() sel.toggle_line(buf) end)
  m('n', 'V', function() sel.toggle_range(buf) end)
  m('n', '<Space>', function() sel.space_or_check(buf) end)
  -- l / r / R: カーソルの位置の文章に、選んだ文章をつなぐ（何も選んでいなければ Vim の元の動き）
  for k, kind in pairs({ l = 'link', r = 'chain', R = 'each' }) do
    m('n', k, function()
      if sel.count() == 0 then return api.nvim_feedkeys(k, 'n', false) end
      sel.relate(buf, kind)
    end)
  end
  -- Esc は選んだものを外さない（誤操作を防ぐ）。範囲選択の途中だけやめる。q が一段戻る
  m('n', '<Esc>', function()
    if not sel.cancel_range(buf) then vim.cmd('nohlsearch') end
  end)
  m('n', 'y', function() sel.copy(buf) end)
  m('n', 'gt', function() sel.tag(buf) end)
  -- 隠している行（m / M）を飛ばして動く。見えている通りにカーソルが動くように
  for key, d in pairs({ j = 1, k = -1, ['<Down>'] = 1, ['<Up>'] = -1 }) do
    m('n', key, function()
      if st.mode then M.step(buf, d, vim.v.count1) else vim.cmd(('normal! %d%s'):format(vim.v.count1, key == '<Down>' and 'j' or key == '<Up>' and 'k' or key)) end
    end)
  end
  m('n', 'G', function()
    if not st.mode then return vim.cmd('normal! ' .. (vim.v.count > 0 and (vim.v.count .. 'G') or 'G')) end
    api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(buf), 0 }); M.snap_cursor(buf)
  end)
  for key, d in pairs({ ['<C-d>'] = 1, ['<C-u>'] = -1 }) do
    m('n', key, function()
      if st.mode then M.step(buf, d, math.max(math.floor(api.nvim_win_get_height(0) / 2), 1))
      else vim.cmd('normal! ' .. api.nvim_replace_termcodes(key, true, false, true)) end
    end)
  end
  -- q: 一段戻る（選んでいれば選択を解除、選んでいなければ go を終える）
  m('n', 'q', function()
    if not sel.back(buf) then M.close() end
  end)
  m('n', '<C-x>', M.close)
  sel.set_help(buf)
  pcall(function() require('ordoch.nvim.search').refresh_help() end)
end

--- gm / gM / gb: 絞り込みの切り替え（もう一度で解除）。go の外でも使える（使うと go に入る）
function M.toggle_mode(mode)
  local buf = api.nvim_get_current_buf()
  local st = M.state[buf]
  if not st then return vim.notify(require('ordoch.nvim.i18n').t('ジャーナルの画面で使います'), vim.log.levels.WARN) end
  if not st.active then M.enter(buf) end
  st.mode = st.mode ~= mode and mode or nil
  M.apply_filter(buf)
  require('ordoch.nvim.go_sel').set_help(buf)
end

--- gB: チェックの付いたもの全部 → 済みだけ → 全部
function M.cycle_check()
  local buf = api.nvim_get_current_buf()
  local st = M.state[buf]
  if not st then return vim.notify(require('ordoch.nvim.i18n').t('ジャーナルの画面で使います'), vim.log.levels.WARN) end
  if not st.active then M.enter(buf) end
  if st.mode == 'checkall' then st.mode = 'checked'
  elseif st.mode == 'checked' then st.mode = nil
  else st.mode = 'checkall' end
  M.apply_filter(buf)
  require('ordoch.nvim.go_sel').set_help(buf)
end

--- go を終える（表示はそのまま・絞り込みだけ外す）
function M.leave(buf)
  local st = M.state[buf]
  if not st or not st.active then return end
  st.active = false
  for _, k in ipairs(st.keys or {}) do pcall(vim.keymap.del, k[1], k[2], { buffer = buf }) end
  local gs = require('ordoch.nvim.go_sel')
  if st.note then gs.unpaint(buf) else gs.clear_all(); gs.unpaint(buf) end
  st.mode = nil
  M.apply_filter(buf)
  vim.b[buf].ordoch_help = nil
  help.update()
  pcall(function() require('ordoch.nvim.search').refresh_help() end)
end

--- ジャーナルの画面（日付別のファイルを1本につないだ画面）を開く。通常の書く画面。
--- すでにあればそれを使う。カーソルは今日の日記の最後。戻り値: バッファ
function M.open_journal()
  local app = require('ordoch.nvim.app')
  local name = require('ordoch.core.journal').ensure(require('ordoch.nvim.fs'), app.vault, app.today())
  store.refresh()
  local old = vim.fn.bufnr('ordoch://journal')
  if old ~= -1 and M.state[old] then
    if api.nvim_get_current_buf() ~= old then
      app.save(api.nvim_get_current_buf())
      api.nvim_set_current_buf(old)
    end
    return old
  end
  return M.open({ journal = true, today = name })
end

--- go（ジャーナルの画面の中で、その場で入るだけ。表示・カーソル・位置は変えない）。
--- ジャーナルの画面でなければ、先にジャーナルの画面を開く
function M.open(opts)
  opts = opts or {}
  local cur = api.nvim_get_current_buf()
  if not opts.journal then
    if M.state[cur] then return M.enter(cur) end
    return M.enter(M.open_journal())
  end
  local ops = require('ordoch.nvim.ops')
  ops.save_current()
  local idx = store.refresh()
  local list = idx:diaries()
  if #list == 0 then
    return vim.notify(require('ordoch.nvim.i18n').t('日記がまだありません'), vim.log.levels.INFO)
  end
  local origin_buf = api.nvim_get_current_buf()
  local origin = { buf = origin_buf, pos = api.nvim_win_get_cursor(0) }
  local origin_file = store.file_of_buf(origin_buf)
  -- 始める日: 日記を読んでいたらその日、それ以外は最後（今日）
  local ti = #list
  for i, n in ipairs(list) do if n.file == origin_file or n.file == opts.today then ti = i end end
  local first_i, last_i = math.max(1, ti - LOAD), math.min(#list, ti + LOAD)

  local name = 'ordoch://journal'
  local old = vim.fn.bufnr(name)
  if old ~= -1 then
    if M.state[old] then M.save(old) end
    api.nvim_buf_delete(old, { force = true })
  end
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_name(buf, name)
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].swapfile = false
  vim.bo[buf].bufhidden = 'hide'
  M.state[buf] = { files = {}, orig = {}, list = list, first_i = first_i, last_i = last_i, origin = origin, journal = true, vault = store.vault }
  vim.cmd("normal! m'")
  api.nvim_set_current_buf(buf)
  local files = {}
  for i = first_i, last_i do files[#files + 1] = list[i].file end
  insert_days(buf, 0, files)
  -- 新しいバッファに最初からある空の1行（一番下）を消す
  do
    local n = api.nvim_buf_line_count(buf)
    vim.bo[buf].undolevels = -1
    api.nvim_buf_set_lines(buf, n - 1, n, false, {})
  end
  vim.bo[buf].modified = false
  vim.bo[buf].undolevels = vim.go.undolevels
  -- 見た目は普通のノートと同じ（日ごとに飾る）
  local render = require('ordoch.nvim.render')
  render.segments[buf] = function() return M.segments(buf) end
  vim.bo[buf].filetype = 'ordoch'
  vim.b[buf].ordoch = true
  -- カーソル: 読んでいた日記なら同じ所、そうでなければ最後
  local segs = M.segments(buf)
  local target = api.nvim_buf_line_count(buf)
  for _, s in ipairs(segs) do
    if s.file == origin_file then
      local fm = M.state[buf].orig[s.file].fm
      target = math.min(s.last, math.max(s.first, s.first + origin.pos[1] - #fm - 1))
    end
  end
  if opts.today then
    for _, sg in ipairs(segs) do if sg.file == opts.today then target = sg.last end end
    local lastline = api.nvim_buf_get_lines(buf, target - 1, target, false)[1] or ''
    api.nvim_win_set_cursor(0, { target, #lastline })
  else
    api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd('normal! zz')
  end

  local o = { buffer = buf, nowait = true }
  local map = vim.keymap.set
  map('n', '<CR>', function()
    if require('ordoch.nvim.nav').open_focus() then return end
    if render.chain_toggle(buf) then return end
    ops_follow()
  end, o)
  local g = api.nvim_create_augroup('ordoch.go.' .. buf, { clear = true })
  local timer
  api.nvim_create_autocmd('BufWriteCmd', { group = g, buffer = buf, callback = function() M.save(buf) end })
  api.nvim_create_autocmd('TextYankPost', { group = g, buffer = buf, callback = function() links.on_yank(buf) end })
  api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { group = g, buffer = buf, callback = function()
    local st = M.state[buf]
    if not st or st.loading then return end
    render.render(buf)
    M.apply_filter(buf)
    if api.nvim_get_mode().mode:sub(1, 1) == 'i' then
      if timer then timer:stop() end
      timer = vim.defer_fn(function() if api.nvim_buf_is_valid(buf) then M.save(buf) end end, 1000)
    else
      M.save(buf)
    end
  end })
  api.nvim_create_autocmd({ 'InsertLeave', 'BufLeave', 'FocusLost' }, { group = g, buffer = buf, callback = function() M.save(buf) end })
  api.nvim_create_autocmd('BufEnter', { group = g, buffer = buf, callback = function()
    reload_changed(buf)
    render.render(buf)
    M.apply_filter(buf)
    if M.state[buf] and M.state[buf].active then set_help(buf) end
  end })
  api.nvim_create_autocmd('CursorMoved', { group = g, buffer = buf, callback = function()
    load_more(buf)
    require('ordoch.nvim.nav').on_cursor_moved(buf)
  end })
  api.nvim_create_autocmd('BufWipeout', { group = g, buffer = buf, callback = function()
    M.state[buf] = nil
    render.segments[buf] = nil
  end })
  map('n', '<Tab>', function() require('ordoch.nvim.nav').jump(1) end, o)
  map('n', '<S-Tab>', function() require('ordoch.nvim.nav').jump(-1) end, o)
  map({ 'n', 'x' }, ']', function() require('ordoch.nvim.nav').heading(1) end, o)
  map({ 'n', 'x' }, '[', function() require('ordoch.nvim.nav').heading(-1) end, o)

  render.render(buf)
  load_more(buf)
  return buf
end

return M
