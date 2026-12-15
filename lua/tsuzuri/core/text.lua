-- 文字列の小道具（純粋な Lua。vim.* を使わない）
local M = {}

-- UTF-8 の1文字ずつに分ける
function M.chars(s)
  local out = {}
  for ch in s:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    out[#out + 1] = ch
  end
  return out
end

function M.trim(s)
  return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

-- 本文の冒頭から短い名前（表示用）を作る。
-- 最大 max 文字（既定 40）。その範囲に「。！？」があればそこまで（短すぎる場合は除く）。
function M.excerpt(lines, max)
  max = max or 40
  local min = 12
  local parts = {}
  for _, l in ipairs(lines) do
    local t = M.trim(l)
    if t ~= '' then parts[#parts + 1] = t end
    if #parts >= 3 then break end
  end
  local cs = M.chars(table.concat(parts, ' '))
  if #cs == 0 then return '' end
  local cut = math.min(#cs, max)
  for i = 1, cut do
    local c = cs[i]
    if (c == '。' or c == '！' or c == '？') and i >= min then
      cut = i
      break
    end
  end
  local s = table.concat(cs, '', 1, cut)
  if cut < #cs and not (cs[cut] == '。' or cs[cut] == '！' or cs[cut] == '？') then
    s = s .. '…'
  end
  return s
end

return M
