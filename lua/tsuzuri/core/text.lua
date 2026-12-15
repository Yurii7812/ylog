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
  -- 旧 the-note と同じ: リンクだけの行は飛ばす。文の中のリンクは名前だけ。リンクしか無ければ「→ リンクの名前」
  local parts, only_link = {}, nil
  for _, l in ipairs(lines) do
    local t = M.trim(l)
    local plain = t:gsub('!?%[([^%]]*)%]%([^%)]*%)', '%1')
    local rest = t:gsub('!?%[[^%]]*%]%([^%)]*%)', ''):gsub('%s', '')
    if t ~= '' and rest == '' then
      only_link = only_link or M.trim(plain)
    elseif t ~= '' then
      parts[#parts + 1] = plain
    end
    if #parts >= 3 then break end
  end
  if #parts == 0 and only_link and only_link ~= '' then parts[1] = '→ ' .. only_link end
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

--- 自動の名前（旧 the-note と同じ決まり）: 本文の先頭から 40 字（改行・URL・リンクの行き先・画像は数えない）。
--- その中の最後の「。」まで（無ければ「、」まで・どちらも無ければ 40 字）
function M.auto_name(lines, max)
  max = max or 40
  local parts = {}
  for _, l in ipairs(lines) do
    local t = M.trim(l)
    t = t:gsub('<img[^>]*>', ''):gsub('!%[[^%]]*%]%([^%)]*%)', ''):gsub('%[([^%]]*)%]%([^%)]*%)', '%1')
    t = t:gsub('https?://%S+', ''):gsub('[*_`~]', '')
    t = M.trim(t)
    if t ~= '' then parts[#parts + 1] = t end
  end
  local cs = M.chars(table.concat(parts, ''))
  local n = math.min(#cs, max)
  local cut
  for i = n, 1, -1 do if cs[i] == '。' then cut = i; break end end
  if not cut then for i = n, 1, -1 do if cs[i] == '、' then cut = i; break end end end
  return M.trim(table.concat(cs, '', 1, cut or n))
end

return M
