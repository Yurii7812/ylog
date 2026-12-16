-- 同期の本体（純粋な Lua。vim.* を使わない。画面・MCP・将来の GUI / APK で同じものを使う）。
--
-- 考え方（2026-12-15 yurii-log 修正 10）:
--   ・Markdown には何も書き足さない。同期のための情報は、共有フォルダと、端末ごとの状態ファイルにだけ置く
--   ・共有フォルダ（クラウドのフォルダ・Syncthing のフォルダ・rclone で写した所）には「足すだけ」のファイルしか置かない:
--       yurii-log-SYNC                     形式の印
--       objects/ab/abcdef…              ファイルの中身（中身の指紋が名前。同じ中身は同じ名前なので、二重に書いても壊れない）
--       changes/<端末>/<番号>.tsv       その端末の変更の記録（その端末だけが書く。ほかの端末と同じファイルを書き合わない）
--       conflicts/<端末>/<番号>.tsv     合わせられなかった時の記録（両方の版は objects に残る）
--   ・端末ごとの状態（最後に合わせた版・どこまで読んだか）は vault の管理フォルダ（同期しない）
--   ・最後に書いた方が勝つ、のような上書きはしない。変わった所が違えば両方を入れ、同じ所なら両方の版を残す
--   ・どの端末で合わせても同じ結果になるようにする（合わせ方・残す版の選び方を中身だけで決める）
--
-- 渡すもの（機種ごとに違う所）:
--   vault: list() -> 相対パスの配列（管理フォルダ・書きかけを除く）, read(p) -> 中身|nil, write(p, data), remove(p)（ゴミ箱へ）,
--          stat(p) -> {mtime, size}|nil
--   shared: list(dir) -> 名前の配列, read(p) -> 中身|nil, write(p, data)（書きかけを見せない書き方）, exists(p)
--   state: read() -> 中身|nil, write(data)          端末ごとの状態ファイル
--   hash(data) -> 文字列, device = 端末の名前, now() -> 時刻の文字列
local merge = require('ordoch.core.merge')
local journal = require('ordoch.core.journal')

local M = {}
M.__index = M

local NONE = '-'

local function split_lines(s)
  local out = {}
  if s == nil or s == '' then return out end
  for l in (s .. '\n'):gmatch('(.-)\n') do out[#out + 1] = l end
  if s:sub(-1) == '\n' then out[#out] = nil end
  return out
end

local function esc(s) return (s:gsub('\\', '\\\\'):gsub('\t', '\\t'):gsub('\n', '\\n')) end
local function unesc(s)
  return (s:gsub('\\(.)', function(c) return c == 't' and '\t' or (c == 'n' and '\n' or c) end))
end

local function fields(line)
  local out = {}
  for f in (line .. '\t'):gmatch('([^\t]*)\t') do out[#out + 1] = unesc(f) end
  return out
end

function M.new(o)
  local self = setmetatable({ retarget = journal.retarget }, M)
  for k, v in pairs(o) do self[k] = v end
  return self
end

function M.object_path(h) return 'objects/' .. h:sub(1, 2) .. '/' .. h end

---------------------------------------------------------------------------
-- 端末ごとの状態
--   B 相対パス 版     最後に合わせた版（ここから変わったら、自分の変更）
--   C 相対パス 時刻 大きさ 版   指紋の控え（変わっていないファイルは読み直さない）
--   A 端末 番号       その端末の記録をどこまで読んだか
--   P 端末 番号 行    書けなかった（開いて編集中だった）ので、次に回した変更
--   S 番号            自分の記録の番号
---------------------------------------------------------------------------
function M:load_state()
  local st = { B = {}, C = {}, A = {}, P = {}, seq = 0 }
  local data = self.state.read()
  for _, line in ipairs(split_lines(data)) do
    local f = fields(line)
    if f[1] == 'B' then st.B[f[2]] = f[3]
    elseif f[1] == 'C' then st.C[f[2]] = { mtime = tonumber(f[3]), size = tonumber(f[4]), hash = f[5] }
    elseif f[1] == 'A' then st.A[f[2]] = tonumber(f[3]) or 0
    elseif f[1] == 'P' then st.P[#st.P + 1] = { device = f[2], path = f[3], base = f[4], new = f[5], time = f[6] }
    elseif f[1] == 'S' then st.seq = tonumber(f[2]) or 0 end
  end
  self.st = st
  return st
end

function M:save_state()
  local st = self.st
  local lines = { 'ordoch-sync-state 1', 'S\t' .. st.seq }
  local keys = {}
  for k in pairs(st.B) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do lines[#lines + 1] = 'B\t' .. esc(k) .. '\t' .. st.B[k] end
  keys = {}
  for k in pairs(st.C) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local c = st.C[k]
    lines[#lines + 1] = table.concat({ 'C', esc(k), tostring(c.mtime), tostring(c.size), c.hash }, '\t')
  end
  for d, n in pairs(st.A) do lines[#lines + 1] = 'A\t' .. esc(d) .. '\t' .. n end
  for _, p in ipairs(st.P) do
    lines[#lines + 1] = table.concat({ 'P', esc(p.device), esc(p.path), p.base, p.new, esc(p.time or '') }, '\t')
  end
  self.state.write(table.concat(lines, '\n') .. '\n')
end

---------------------------------------------------------------------------
-- 共有フォルダ
---------------------------------------------------------------------------
function M:put_object(h, data)
  local p = M.object_path(h)
  if not self.shared.exists(p) then self.shared.write(p, data) end
end

function M:get_object(h)
  if h == NONE or h == nil then return nil end
  return self.shared.read(M.object_path(h))
end

--- ほかの端末の記録 { device = { {seq, recs} } }（まだ読んでいない番号だけ）
function M:remote_changes()
  local out = {}
  for _, dev in ipairs(self.shared.list('changes')) do
    if dev ~= self.device then
      local from = self.st.A[dev] or 0
      local files = {}
      for _, name in ipairs(self.shared.list('changes/' .. dev)) do
        local n = tonumber(name:match('^(%d+)%.tsv$'))
        if n and n > from then files[#files + 1] = n end
      end
      table.sort(files)
      for _, n in ipairs(files) do
        local data = self.shared.read(string.format('changes/%s/%08d.tsv', dev, n))
        -- 途中までしか届いていない記録（書きかけ）は、次の回に読む
        if not data or not data:find('\nEND\n', 1, true) then break end
        local recs = {}
        for _, line in ipairs(split_lines(data)) do
          local f = fields(line)
          if f[1] == 'R' then recs[#recs + 1] = { path = f[2], base = f[3], new = f[4], time = f[5], device = dev } end
        end
        out[#out + 1] = { device = dev, seq = n, recs = recs }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.device ~= b.device then return a.device < b.device end
    return a.seq < b.seq
  end)
  return out
end

---------------------------------------------------------------------------
-- 1回分
---------------------------------------------------------------------------
local function is_text(path) return path:match('%.md$') ~= nil end

--- 手元のファイルの版 { 相対パス = 版 }
function M:scan()
  local L = {}
  local content = {}
  for _, p in ipairs(self.vault.list()) do
    local st = self.vault.stat(p)
    local c = self.st.C[p]
    if st and c and c.mtime == st.mtime and c.size == st.size then
      L[p] = c.hash
    else
      local data = self.vault.read(p)
      if data then
        local h = self.hash(data)
        L[p] = h
        content[p] = data
        if st then self.st.C[p] = { mtime = st.mtime, size = st.size, hash = h } end
      end
    end
  end
  for p in pairs(self.st.C) do if not L[p] then self.st.C[p] = nil end end
  self.L, self.content = L, content
  return L
end

function M:local_data(p)
  if self.content[p] then return self.content[p] end
  local d = self.vault.read(p)
  self.content[p] = d
  return d
end

function M:write_local(p, data, h)
  self.vault.write(p, data)
  self.L[p] = h
  self.content[p] = data
  self.st.C[p] = nil -- 次の回に指紋を取り直す
  self.report.applied[#self.report.applied + 1] = p
end

function M:remove_local(p)
  self.vault.remove(p)
  self.L[p] = nil
  self.content[p] = nil
  self.st.C[p] = nil
  self.report.applied[#self.report.applied + 1] = p
end

function M:record_conflict(path, winner, loser)
  self.conflicts[#self.conflicts + 1] = { path = path, winner = winner, loser = loser, time = self.now() }
  self.report.conflicts[#self.report.conflicts + 1] = { path = path, winner = winner, loser = loser }
end

--- ほかの端末の変更 rec を手元に当てる。書けない時（開いて編集中）は false
function M:apply(rec)
  local p = rec.path
  local cur = self.L[p] or NONE
  if rec.device then
    self.touched[rec.device] = self.touched[rec.device] or {}
    self.touched[rec.device][p] = true
  end
  if cur == rec.new then self.st.B[p] = rec.new; return true end
  if self.skip and self.skip(p) then return false end
  if cur == rec.base then
    -- 自分は変えていない: そのまま進める
    if rec.new == NONE then self:remove_local(p)
    else
      local data = self:get_object(rec.new)
      if not data then return false end -- 中身がまだ届いていない
      self:write_local(p, data, rec.new)
    end
    self.st.B[p] = rec.new
    return true
  end
  -- 両方が変えた
  if rec.new == NONE then
    -- 向こうは消した・こちらは書き換えた: 書いた方を残す（消さない）
    self.st.B[p] = NONE
    return true
  end
  local remote = self:get_object(rec.new)
  if not remote then return false end
  if cur == NONE then
    -- こちらは消した・向こうは書き換えた: 書いた方を戻す
    self:write_local(p, remote, rec.new)
    self.st.B[p] = rec.new
    return true
  end
  local mine = self:local_data(p) or ''
  -- 同じ日の日記（日付の名前）を2台で別々に作った: 中身を失わず1つにまとめる（どの端末でも同じ結果になる）
  if p:match('^%d%d%d%d%-%d%d%-%d%d%.md$') and is_text(p) then
    local keep, other = split_lines(mine), split_lines(remote)
    if mine > remote then keep, other = other, keep end
    local merged = require('ordoch.core.journal').merge_same_date(keep, other, require('ordoch.core.parse'))
    local data = table.concat(merged, '\n')
    if #merged > 0 then data = data .. '\n' end
    self:write_local(p, data, self.hash(data))
    self.st.B[p] = rec.new
    return true
  end
  if is_text(p) and rec.base == NONE then
    -- 2台が、たまたま同じ名前で別のノートを作った（作った時刻の名前が同じ秒）。
    -- どちらも消さない: 中身の指紋が大きい方を「名前-指紋.md」に移す（どの端末でも同じ名前になる）
    local mine_h = cur
    local big, small = rec.new, mine_h
    if mine_h > rec.new then big, small = mine_h, rec.new end
    local q = p:gsub('%.md$', '') .. '-' .. big:sub(1, 8) .. '.md'
    if big == mine_h then
      -- 自分のノートが移る: 自分が書いたリンクも付け替える
      self:write_local(q, mine, mine_h)
      self:write_local(p, remote, rec.new)
      self.report.moved[#self.report.moved + 1] = { from = p, to = q, owner = self.device }
    else
      self:write_local(q, remote, rec.new)
      self.report.moved[#self.report.moved + 1] = { from = p, to = q, owner = rec.device }
    end
    self.st.B[p] = rec.new
    return true
  end
  if is_text(p) and rec.base ~= NONE then
    local base = self:get_object(rec.base)
    if base then
      local merged, ok = merge.merge3(split_lines(base), split_lines(mine), split_lines(remote))
      if ok then
        local data = table.concat(merged, '\n')
        if #merged > 0 then data = data .. '\n' end
        if data ~= mine then self:write_local(p, data, self.hash(data)) end
        self.st.B[p] = rec.new
        return true
      end
    end
  end
  -- 合わせられない: 中身で決めた方を残し、もう一方の版も消さずに残す（どの端末でも同じ方を選ぶ）
  local mine_h = cur
  self:put_object(mine_h, mine)
  if rec.new > mine_h then
    self:write_local(p, remote, rec.new)
    self:record_conflict(p, rec.new, mine_h)
  else
    self:record_conflict(p, mine_h, rec.new)
  end
  self.st.B[p] = rec.new
  return true
end

--- 名前が同じで移したノートへの、リンクの付け替え。
--- 移したノートを書いた端末が、同じ時に書いたファイル（自分なら手元で変えたファイル、ほかの端末ならその端末から来たファイル）の
--- 中のリンクだけを付け替える（ほかの人のノートの、元の名前へのリンクはそのまま）
function M:relink()
  for _, mv in ipairs(self.report.moved) do
    local files = self.touched[mv.owner] or {}
    local list = { mv.to }
    for f in pairs(files) do if f ~= mv.from and f ~= mv.to then list[#list + 1] = f end end
    table.sort(list)
    for _, f in ipairs(list) do
      if is_text(f) and self.L[f] then
        local data = self:local_data(f)
        if data and data:find('](' .. mv.from, 1, true) then
          local out = {}
          for _, l in ipairs(split_lines(data)) do out[#out + 1] = self.retarget(l, mv.from, mv.to) end
          local nd = table.concat(out, '\n') .. (data:sub(-1) == '\n' and '\n' or '')
          if nd ~= data and not (self.skip and self.skip(f)) then self:write_local(f, nd, self.hash(nd)) end
        end
      end
    end
  end
end

--- 自分の変更を記録する
function M:push()
  local recs = {}
  local paths = {}
  for p in pairs(self.L) do paths[p] = true end
  for p in pairs(self.st.B) do paths[p] = true end
  local sorted = {}
  for p in pairs(paths) do sorted[#sorted + 1] = p end
  table.sort(sorted)
  for _, p in ipairs(sorted) do
    local now = self.L[p] or NONE
    local base = self.st.B[p] or NONE
    if now ~= base then
      if now ~= NONE then self:put_object(now, self:local_data(p) or '') end
      recs[#recs + 1] = { path = p, base = base, new = now }
    end
  end
  if #recs > 0 or #self.conflicts > 0 then
    self.st.seq = self.st.seq + 1
    local seq = self.st.seq
    if #recs > 0 then
      local lines = { 'ordoch-changes 1\t' .. self.device .. '\t' .. seq }
      for _, r in ipairs(recs) do
        lines[#lines + 1] = table.concat({ 'R', esc(r.path), r.base, r.new, esc(self.now()) }, '\t')
      end
      lines[#lines + 1] = 'END'
      self.shared.write(string.format('changes/%s/%08d.tsv', self.device, seq), table.concat(lines, '\n') .. '\n')
    end
    if #self.conflicts > 0 then
      local lines = { 'ordoch-conflicts 1\t' .. self.device .. '\t' .. seq }
      for _, c in ipairs(self.conflicts) do
        lines[#lines + 1] = table.concat({ 'X', esc(c.path), c.winner, c.loser, esc(c.time) }, '\t')
      end
      lines[#lines + 1] = 'END'
      self.shared.write(string.format('conflicts/%s/%08d.tsv', self.device, seq), table.concat(lines, '\n') .. '\n')
    end
    for _, r in ipairs(recs) do self.st.B[r.path] = r.new end
  end
  self.report.pushed = #recs
end

--- 1回分の同期。skip(p) が true のファイルは書かない（次の回に回す）。戻り値: 報告
function M:cycle(skip)
  self.skip = skip
  self.report = { applied = {}, conflicts = {}, moved = {}, pushed = 0, deferred = 0 }
  self.conflicts = {}
  if not self.shared.exists('yurii-log-SYNC') then self.shared.write('yurii-log-SYNC', 'ordoch-sync 1\n') end
  self:load_state()
  self:scan()
  self.touched = {}
  self.touched[self.device] = {}
  for p, h in pairs(self.L) do if self.st.B[p] ~= h then self.touched[self.device][p] = true end end
  -- 前に書けなかったものから
  local pending = self.st.P
  self.st.P = {}
  for _, rec in ipairs(pending) do
    if not self:apply(rec) then self.st.P[#self.st.P + 1] = rec end
  end
  for _, batch in ipairs(self:remote_changes()) do
    for _, rec in ipairs(batch.recs) do
      -- 同じファイルの前の変更が待っているなら、順番を守って後ろに並べる
      local waiting = false
      for _, p in ipairs(self.st.P) do if p.path == rec.path then waiting = true end end
      if waiting or not self:apply(rec) then self.st.P[#self.st.P + 1] = rec end
    end
    self.st.A[batch.device] = batch.seq
    -- 1つの記録を読み終えるごとに状態を残す（途中で止まっても、やり直しで同じ結果になる）
    self:save_state()
  end
  self.report.deferred = #self.st.P
  self:relink()
  self:push()
  self:save_state()
  return self.report
end

--- 合わせられなかった記録（全部の端末の分）。{ {path, winner, loser, time, device} }（同じ組は1つ）
function M:conflict_list()
  local out, seen = {}, {}
  for _, dev in ipairs(self.shared.list('conflicts')) do
    for _, name in ipairs(self.shared.list('conflicts/' .. dev)) do
      local data = self.shared.read('conflicts/' .. dev .. '/' .. name) or ''
      for _, line in ipairs(split_lines(data)) do
        local f = fields(line)
        if f[1] == 'X' then
          local key = f[2] .. '\t' .. f[3] .. '\t' .. f[4]
          if not seen[key] then
            seen[key] = true
            out[#out + 1] = { path = f[2], winner = f[3], loser = f[4], time = f[5], device = dev }
          end
        end
      end
    end
  end
  table.sort(out, function(a, b) return (a.time or '') > (b.time or '') end)
  return out
end

M.split_lines = split_lines
return M
