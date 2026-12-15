-- 区切りを入れる位置の計算（純粋な Lua）。実際の書き換えは画面側が行う。
-- 戻り値はすべて { after = この行の後ろに入れる（0 なら先頭）, insert = 入れる行, cursor = 入れた後のカーソル行 }
local M = {}

local function blank(s) return s == nil or s:match('^%s*$') ~= nil end

local function mark(level) return string.rep('#', level) end

--- 行 lnum の下に区切り（level 2 = ##, 3 = ###）を入れる。前後の空行は自動で入れ、重ねない。
--- 区切りの下には必ず空行を1つ置き、カーソルはその下の書き始める行。
function M.sep_after(lines, lnum, level)
  local ins = {}
  if not blank(lines[lnum]) then ins[#ins + 1] = '' end
  ins[#ins + 1] = mark(level)
  ins[#ins + 1] = ''
  local nxt = lines[lnum + 1]
  if nxt == nil then
    ins[#ins + 1] = ''                  -- 書き始める行を作る
    return { after = lnum, insert = ins, cursor = lnum + #ins }
  end
  -- 下の行（空行ならその空行、本文ならその本文の先頭）で書き始める
  return { after = lnum, insert = ins, cursor = lnum + #ins + 1 }
end

--- 行 lnum の前に名前を書くための見出し（"## " / "### "）を入れる。カーソルは見出しの行。
--- lnum が空行なら、その空行を見出しに置き換える代わりに、空行の後ろへ入れる。
function M.heading_before(lines, lnum, level)
  local ins = {}
  local at = lnum - 1
  if blank(lines[lnum]) then
    -- 空行の上で押した → その空行の後ろに入れる
    at = lnum
    ins[#ins + 1] = mark(level) .. ' '
    if not blank(lines[lnum + 1]) and lines[lnum + 1] ~= nil then ins[#ins + 1] = '' end
    return { after = at, insert = ins, cursor = at + 1 }
  end
  if at >= 1 and not blank(lines[at]) then ins[#ins + 1] = '' end
  ins[#ins + 1] = mark(level) .. ' '
  ins[#ins + 1] = ''
  local cursor = at + (#ins - 1)
  return { after = at, insert = ins, cursor = cursor }
end

return M
