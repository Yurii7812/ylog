-- 行ごとの時刻（仕様 10）。本文には書かず、別の記録（.ordoch/lines/<ノート>.json）に持つ。
--   entries: 行ごとに { t = 本文, c = 初回に書いた時刻, u = 最後に書き換えた時刻 }
--   行は番号ではなく「前の版との差分」でたどる。変わっていない行は c も u もそのまま。
--   書き換えた行（行数が同じ変更）は c を保ち u だけ更新。移動した行は、同じ本文を探して c を引き継ぐ。
local M = {}

--- prev: 前の entries（無ければ nil）, lines: 今の行, now: 時刻（文字列）
function M.update(prev, lines, now)
  prev = prev or {}
  local old = {}
  for i, e in ipairs(prev) do old[i] = e.t end
  local hunks = vim.diff(table.concat(old, '\n') .. (#old > 0 and '\n' or ''),
    table.concat(lines, '\n') .. (#lines > 0 and '\n' or ''), { result_type = 'indices', algorithm = 'histogram' })
  local out = {}
  local used = {}
  local ai, bi = 1, 1
  local function same_until(a_end, b_end)
    while ai <= a_end and bi <= b_end do
      out[bi] = { t = lines[bi], c = prev[ai].c, u = prev[ai].u }
      used[ai] = true
      ai, bi = ai + 1, bi + 1
    end
  end
  -- 取り除かれた行の中から同じ本文を探す（移動した行）
  local removed = {}
  for _, h in ipairs(hunks) do
    local sa, ca = h[1], h[2]
    if ca > 0 then for k = sa, sa + ca - 1 do removed[#removed + 1] = k end end
  end
  local function take_moved(text)
    for i, k in ipairs(removed) do
      if prev[k] and prev[k].t == text then table.remove(removed, i); return prev[k] end
    end
  end
  for _, h in ipairs(hunks) do
    local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
    -- diff の添字は、数が 0 の時は「その前」を指す
    local a_start = ca == 0 and sa + 1 or sa
    local b_start = cb == 0 and sb + 1 or sb
    same_until(a_start - 1, b_start - 1)
    if ca == cb and ca > 0 then
      for k = 0, cb - 1 do
        local p = prev[a_start + k]
        out[b_start + k] = { t = lines[b_start + k], c = p.c, u = now }
      end
    else
      for k = 0, cb - 1 do
        local text = lines[b_start + k]
        local m = text:match('%S') and take_moved(text)
        out[b_start + k] = m and { t = text, c = m.c, u = m.u } or { t = text, c = now, u = now }
      end
    end
    ai, bi = a_start + ca, b_start + cb
  end
  same_until(#old, #lines)
  for i = 1, #lines do if not out[i] then out[i] = { t = lines[i], c = now, u = now } end end
  return out
end

return M
