-- 整理グループの役割（仕様書 H-2〜H-4）。役割は、タグ行の最後の {役割} に持つ（チェックの [ ] と同じ流儀）。
-- 初めからある役割は 構成・結論。自分で登録した役割（既定は キーワード ◐）は、設定の roles に持つ。
local settings = require('ordoch.nvim.settings')

local M = {}

M.STRUCTURE, M.CONCLUSION = '構成', '結論'
local EN = { ['構成'] = 'structure', ['結論'] = 'conclusion' }

function M.registered()
  local r = settings.get('roles')
  return type(r) == 'table' and r or {}
end

--- 画面に出す名前（英語の画面では 構成・結論 を structure / conclusion に）
function M.label(role)
  if not role or role == '' then return require('ordoch.nvim.i18n').t('役割なし') end
  if EN[role] and settings.get('lang') == 'en' then return EN[role] end
  return role
end

--- 整理グループの並びの順位: 結論 → 登録した役割 → 構成 → 役割なし
function M.rank(role)
  if role == M.CONCLUSION then return 1 end
  if role == M.STRUCTURE then return 3 end
  if role and role ~= '' then return 2 end
  return 4
end

--- 登録した役割の中の順（登録した順）
function M.order(role)
  for i, r in ipairs(M.registered()) do if r == role then return i end end
  return 0
end

function M.suffix()
  local s = settings.get('organize_suffix')
  if s and s ~= '' then return s end
  return settings.get('lang') == 'en' and '-organize' or '-整理'
end

function M.is_builtin(role) return role == M.STRUCTURE or role == M.CONCLUSION end

--- 登録する（同じ名前・初めからある役割・使えない文字は断る）。成功したら true
function M.register(name)
  name = vim.trim(name or '')
  if name == '' then return false end
  if name:find('[{}%[%]|/]') then
    vim.notify(require('ordoch.nvim.i18n').t('役割の名前に { } [ ] | / は使えません'), vim.log.levels.WARN)
    return false
  end
  if M.is_builtin(name) then return false end
  local list = vim.deepcopy(M.registered())
  for _, r in ipairs(list) do if r == name then return false end end
  list[#list + 1] = name
  settings.set('roles', list)
  return true
end

--- 登録した役割を消す（使っているタグ行はそのまま残る＝役割なしとして扱われはしない。名前だけ残る）
function M.remove(name)
  local list = {}
  for _, r in ipairs(M.registered()) do if r ~= name then list[#list + 1] = r end end
  settings.set('roles', list)
end

--- 登録した役割の名前を変える。使っているタグ行も書き換える
function M.rename(old, new)
  new = vim.trim(new or '')
  if new == '' or new == old or M.is_builtin(new) or new:find('[{}%[%]|/]') then return false end
  for _, r in ipairs(M.registered()) do if r == new then return false end end
  local rel = require('ordoch.core.rel')
  local store = require('ordoch.nvim.store')
  local list = {}
  for _, r in ipairs(M.registered()) do list[#list + 1] = (r == old) and new or r end
  settings.set('roles', list)
  local idx = store.refresh()
  for file, n in pairs(idx.notes) do
    local lines
    for _, u in ipairs(n.units) do
      for _, r in ipairs(u.rels or {}) do
        if r.kind == 'tag' and r.role == old then
          lines = lines or store.read(file)
          for i, l in ipairs(lines) do
            local p = rel.parse_line(l)
            if p and p.kind == 'tag' and p.role == old then
              p.role = new
              lines[i] = rel.format_line(p)
            end
          end
        end
      end
    end
    if lines then store.write(file, lines) end
  end
  store.refresh()
  return true
end

return M
