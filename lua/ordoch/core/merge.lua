-- 3方向の合わせ（純粋な Lua）。同期・MCP・外のエディタで同じノートが2か所で変わった時に使う。
--
-- base（共通の元）から x と y がそれぞれ変わった時、両方の変更を1つにする。
--   ・違う所の変更は両方とも入れる（違うブロックの編集など）
--   ・同じ所を同じに変えたものは1つにする
--   ・同じ所への「足しただけ」（同じブロックの終わりに両方が追記した等）は、両方の文を残す。
--     並びは中身で決める（どちらの端末で合わせても同じ結果になるように。x と y を入れ替えても同じ）
--   ・それ以外で同じ所を違うように変えたものは「合わせられない」（呼ぶ側が両方の版を残す）
-- 隣り合う変更も、安全のため「同じ所」と見なす（片方の行の書き換えと、そのすぐ後ろへの追記など）。
local M = {}

--- 行の差分。a → b の変わった所 { {s, e, lines} }（a の [s, e) を lines に置き換える。1始まり・e は含まない）
function M.diff(a, b)
  local n, m = #a, #b
  -- 前後の同じ所を除く
  local pre = 0
  while pre < n and pre < m and a[pre + 1] == b[pre + 1] do pre = pre + 1 end
  local suf = 0
  while suf < n - pre and suf < m - pre and a[n - suf] == b[m - suf] do suf = suf + 1 end
  local A, B = {}, {}
  for i = pre + 1, n - suf do A[#A + 1] = a[i] end
  for i = pre + 1, m - suf do B[#B + 1] = b[i] end
  local N, Mm = #A, #B
  local hunks = {}
  if N == 0 and Mm == 0 then return hunks end
  if N == 0 or Mm == 0 or N * Mm > 4000000 then
    -- 片方が空、または大きすぎる: 真ん中をまるごと置き換え
    hunks[1] = { s = pre + 1, e = n - suf + 1, lines = B }
    return hunks
  end
  -- 最長共通部分列（LCS）の表
  local L = {}
  for i = 0, N do L[i] = {}; L[i][Mm + 1] = 0 end
  for j = 0, Mm + 1 do L[N + 1] = L[N + 1] or {}; L[N + 1][j] = 0 end
  for i = N, 1, -1 do
    local Li, Li1 = L[i], L[i + 1]
    for j = Mm, 1, -1 do
      if A[i] == B[j] then Li[j] = Li1[j + 1] + 1
      else
        local x, y = Li1[j], Li[j + 1]
        Li[j] = x > y and x or y
      end
    end
  end
  local i, j = 1, 1
  local cur
  local function flush() if cur then hunks[#hunks + 1] = cur; cur = nil end end
  while i <= N or j <= Mm do
    if i <= N and j <= Mm and A[i] == B[j] then
      flush(); i = i + 1; j = j + 1
    elseif j <= Mm and (i > N or L[i][j + 1] >= L[i + 1][j]) then
      cur = cur or { s = pre + i, e = pre + i, lines = {} }
      cur.lines[#cur.lines + 1] = B[j]; j = j + 1
    else
      cur = cur or { s = pre + i, e = pre + i, lines = {} }
      cur.e = pre + i + 1; i = i + 1
    end
  end
  flush()
  return hunks
end

local function concat(t) return table.concat(t, '\n') end

--- base を x・y と合わせる。戻り値: 合わせた行の配列, 合わせられたか（false なら合わせた行は x のまま）
function M.merge3(base, x, y)
  if concat(x) == concat(y) then return x, true end
  if concat(base) == concat(x) then return y, true end
  if concat(base) == concat(y) then return x, true end
  local hx, hy = M.diff(base, x), M.diff(base, y)
  local all = {}
  for _, h in ipairs(hx) do all[#all + 1] = { s = h.s, e = h.e, lines = h.lines, side = 'x' } end
  for _, h in ipairs(hy) do all[#all + 1] = { s = h.s, e = h.e, lines = h.lines, side = 'y' } end
  table.sort(all, function(p, q)
    if p.s ~= q.s then return p.s < q.s end
    return p.e < q.e
  end)
  -- 重なる変更をまとめる（隣り合うもの・同じ位置への追加も重なると見なす）
  local clusters = {}
  for _, h in ipairs(all) do
    local c = clusters[#clusters]
    if c and h.s <= c.e then
      c.e = math.max(c.e, h.e)
      c.items[#c.items + 1] = h
    else
      clusters[#clusters + 1] = { s = h.s, e = h.e, items = { h } }
    end
  end
  local out = {}
  local pos = 1
  local function side_version(c, side)
    -- base の [c.s, c.e) に、その側の変更だけを当てたもの
    local res, p = {}, c.s
    for _, h in ipairs(c.items) do
      if h.side == side then
        for k = p, h.s - 1 do res[#res + 1] = base[k] end
        for _, l in ipairs(h.lines) do res[#res + 1] = l end
        p = h.e
      end
    end
    for k = p, c.e - 1 do res[#res + 1] = base[k] end
    return res
  end
  for _, c in ipairs(clusters) do
    for k = pos, c.s - 1 do out[#out + 1] = base[k] end
    local has_x, has_y = false, false
    for _, h in ipairs(c.items) do if h.side == 'x' then has_x = true else has_y = true end end
    local piece
    if not (has_x and has_y) then
      piece = side_version(c, has_x and 'x' or 'y')
    else
      local vx, vy = side_version(c, 'x'), side_version(c, 'y')
      if concat(vx) == concat(vy) then
        piece = vx
      else
        -- 両方とも、同じ位置に足しただけ（元の行を消していない）なら、両方を残す
        local pure = true
        for _, h in ipairs(c.items) do if h.e ~= h.s or h.s ~= c.s then pure = false end end
        if not pure then return x, false end
        local ax, ay = {}, {}
        for _, h in ipairs(c.items) do
          local dst = h.side == 'x' and ax or ay
          for _, l in ipairs(h.lines) do dst[#dst + 1] = l end
        end
        local first, second = ax, ay
        if concat(ay) < concat(ax) then first, second = ay, ax end
        piece = {}
        for _, l in ipairs(first) do piece[#piece + 1] = l end
        for _, l in ipairs(second) do piece[#piece + 1] = l end
      end
    end
    for _, l in ipairs(piece) do out[#out + 1] = l end
    pos = c.e
  end
  for k = pos, #base do out[#out + 1] = base[k] end
  return out, true
end

return M
