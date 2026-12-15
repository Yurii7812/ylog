-- リプライの連なり（純粋な Lua。gc と MCP の thread で同じものを使う）。
-- 上（リプライ元）にも下（リプライ）にも、分岐も全部たどる。循環しても同じものは1回だけ。時間の順。
local Index = require('ordoch.core.index')

local M = {}

local function key(n, u) return n.file .. '#' .. tostring(u.line or 0) end
M.key = key

--- start（{note, unit}）とリプライでつながった単位を全部。時間の順
function M.collect(idx, start)
  local seen, list = {}, {}
  local queue = { start }
  while #queue > 0 do
    local h = table.remove(queue, 1)
    local k = key(h.note, h.unit)
    if not seen[k] then
      seen[k] = true
      list[#list + 1] = h
      -- 上: この単位がリプライしている先
      for _, r in ipairs(h.unit.rels) do
        if r.kind == 'reply' then
          local n, u = idx:find_unit(r.file, r.anchor)
          if n and u then queue[#queue + 1] = { note = n, unit = u } end
        end
      end
      -- 下: この単位へのリプライ
      local anchor = h.unit.level > 1 and h.unit.name or nil
      if h.unit.level == 1 or anchor then
        for _, b in ipairs(idx:backlinks(h.note.file, anchor)) do
          if b.kind == 'reply' then queue[#queue + 1] = { note = b.note, unit = b.unit } end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    local ka, kb = Index.time_key(a.note), Index.time_key(b.note)
    if ka ~= kb then return ka < kb end
    return (a.unit.first or 0) < (b.unit.first or 0)
  end)
  return list
end

return M
