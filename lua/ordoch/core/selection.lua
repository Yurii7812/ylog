-- go の「選んだもの」の集合（純粋な Lua。ジャーナル・グループ・gs が同じ規則を使う）
--
-- キー（文字列）の集合と、選んだ順。新しく指定した範囲 keys について:
--   ・全部がすでに選ばれている → その範囲だけを外す
--   ・未選択が1つでもある      → 重複部分も含めて全体を選ぶ（すでに選んだ分は選んだ順を保つ）
-- Space・v・V は、どれもこの1つの規則を通る。
local M = {}

function M.new() return { set = {}, order = {} } end

function M.count(sel) return #sel.order end

function M.has(sel, key) return sel.set[key] == true end

--- 戻り値: 'removed' | 'added' | nil（keys が空）
function M.apply(sel, keys)
  if #keys == 0 then return nil end
  local all = true
  for _, k in ipairs(keys) do if not sel.set[k] then all = false; break end end
  if all then
    local drop = {}
    for _, k in ipairs(keys) do drop[k] = true; sel.set[k] = nil end
    local out = {}
    for _, k in ipairs(sel.order) do if not drop[k] then out[#out + 1] = k end end
    sel.order = out
    return 'removed'
  end
  for _, k in ipairs(keys) do
    if not sel.set[k] then sel.set[k] = true; sel.order[#sel.order + 1] = k end
  end
  return 'added'
end

function M.clear(sel) sel.set, sel.order = {}, {} end

return M
