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

--- 表示用のタイトル（名前の無いブロック・小ブロック）。仕様（2026-12-15 yurii-log 修正 6）:
---   本文の冒頭から最大 max 文字（既定 40）。句読点では切らない。文字数は UTF-8 の文字で数える（バイトではない）。
---   リンクの行き先・URL・画像は数えない（文の中のリンクは見える名前だけ）。リンクだけの行は飛ばす（旧 the-note と同じ）。
---   本文がリンクしか無ければ「→ リンクの名前」。本文が無ければ ''。
--- ファイルには書かない（表示のため）。リンク・バックリンク・リプライ・検索・アウトライン・gn の名前の初期値で同じものを使う。
local function clean(l)
  local t = M.trim(l)
  t = t:gsub('<img[^>]*>', ''):gsub('!%[[^%]]*%]%([^%)]*%)', '')
  t = t:gsub('https?://%S+', '')
  t = t:gsub('^[-*+] %[[ xX]%] ', ''):gsub('^[-*+] ', ''):gsub('^%d+[.)] ', ''):gsub('^> ?', '')
  t = t:gsub('%*%*', ''):gsub('__', ''):gsub('`', '')
  return t
end

function M.title(lines, max)
  max = max or 40
  local parts, only_link = {}, nil
  for _, l in ipairs(lines) do
    local t = clean(l)
    local names = t:gsub('%[([^%]]*)%]%([^%)]*%)', '%1')
    local rest = t:gsub('%[[^%]]*%]%([^%)]*%)', ''):gsub('%s', '')
    if t ~= '' and rest == '' then
      only_link = only_link or M.trim(names)
    elseif t ~= '' then
      parts[#parts + 1] = M.trim(names)
    end
    if #M.chars(table.concat(parts, ' ')) >= max then break end
  end
  if #parts == 0 and only_link and only_link ~= '' then parts[1] = '→ ' .. only_link end
  local cs = M.chars(table.concat(parts, ' '))
  return M.trim(table.concat(cs, '', 1, math.min(#cs, max)))
end

-- 旧い名前（呼んでいる所のため）。どれも同じ決まり
M.excerpt = M.title
function M.auto_name(lines, max)
  local t = M.title(lines, max)
  return (t:gsub('^→ ', ''))
end

return M
