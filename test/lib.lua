-- 試験の小道具
local M = { failed = 0, passed = 0 }

local function show(v)
  if type(v) ~= 'table' then return string.format('%q', tostring(v)) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. show(v[k]) end
  return '{' .. table.concat(parts, ', ') .. '}'
end
M.show = show

local function deq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= 'table' then return a == b end
  for k, v in pairs(a) do if not deq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function M.eq(got, want, what)
  if deq(got, want) then
    M.passed = M.passed + 1
  else
    M.failed = M.failed + 1
    io.stderr:write('失敗: ' .. (what or '') .. '\n  得た値: ' .. show(got) .. '\n  期待値: ' .. show(want) .. '\n')
  end
end

function M.ok(cond, what) M.eq(not not cond, true, what) end

function M.finish(name)
  io.stdout:write(string.format('%s: %d 件成功, %d 件失敗\n', name, M.passed, M.failed))
  if M.failed > 0 then os.exit(1) end
end

return M
