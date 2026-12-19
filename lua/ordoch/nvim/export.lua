-- 選んだ箇所を、ほかのアプリで開く（ge）・1つの HTML にして書き出す（gE）。
--   ・選んだもの（go の v / V / Space）が対象。何も選んでいなければ、カーソルの小ブロック（無ければブロック）。
--   ・ge: 選んだものを一時的なファイルにして、決めたアプリで開く。
--   ・gE: 画像まで中に含めた1つの HTML（ネットが無くても、メールで送っても見える）にして、ふだんのブラウザで開く。
local store = require('ordoch.nvim.store')
local settings = require('ordoch.nvim.settings')
local rel = require('ordoch.core.rel')
local M = {}
local uv = vim.uv

--- 1つの文章の本文の行（関係の行・前後の空行を除く）。x.only があれば、その行の範囲だけ
function M.body_of(x)
  local lines = store.read(x.note.file) or {}
  local body = {}
  local from, to = x.unit.body_first or 0, x.unit.body_last or -1
  if x.only then from, to = math.max(from, x.only[1]), math.min(to, x.only[2]) end
  for l = from, to do
    local t = lines[l]
    if t and not rel.parse_line(t) then body[#body + 1] = t end
  end
  while body[1] and not body[1]:match('%S') do table.remove(body, 1) end
  while body[#body] and not body[#body]:match('%S') do table.remove(body) end
  return body
end

local function units()
  local gsel = require('ordoch.nvim.go_sel')
  if gsel.count() > 0 then
    local picked = gsel.selected_units()
    if #picked > 0 then return picked, true end
  end
  local buf = vim.api.nvim_get_current_buf()
  local out = {}
  local ok, ts = pcall(gsel.targets, buf, true)
  if not ok then return out end
  local idx = store.refresh()
  for _, t in ipairs(ts) do
    local n = idx.notes[t.file]
    if n then
      for _, u in ipairs(n.units) do
        if u.line == t.line then out[#out + 1] = { note = n, unit = u }; break end
      end
    end
  end
  return out, false
end
M.units = units

--- 選んだものを Markdown の行にする。画像などの相手先は、そのまま（vault の中の相対）
function M.markdown(list)
  local Index = require('ordoch.core.index')
  local out = {}
  for k, x in ipairs(list) do
    local n, u = x.note, x.unit
    if k > 1 then out[#out + 1] = ''; out[#out + 1] = '' end
    out[#out + 1] = '## ' .. Index.label(n, u)
    out[#out + 1] = ''
    local from = n.kind == 'diary' and n.date or n.title
    out[#out + 1] = '<span class="src">' .. from .. '</span>'
    out[#out + 1] = ''
    for _, l in ipairs(M.body_of(x)) do out[#out + 1] = l end
  end
  return out
end

local function abs_img(lines)
  local root = store.vault:gsub('/+$', '')
  local out = {}
  for i, l in ipairs(lines) do
    l = l:gsub('src="(attachments/[^"]*)"', function(p) return 'src="' .. root .. '/' .. p .. '"' end)
    l = l:gsub('%]%((attachments/[^%)]*)%)', function(p) return '](' .. root .. '/' .. p .. ')' end)
    out[i] = l
  end
  return out
end

local function prune(dir, days)
  local h = uv.fs_scandir(dir)
  if not h then return end
  local now = os.time()
  while true do
    local name = uv.fs_scandir_next(h)
    if not name then break end
    local st = uv.fs_stat(dir .. '/' .. name)
    if st and now - st.mtime.sec > days * 86400 then os.remove(dir .. '/' .. name) end
  end
end

local function launch(app, file)
  local pf = require('ordoch.nvim.platform')
  local argv = require('ordoch.core.openapp').argv(app, file, pf.name)
  local ok, err = pcall(vim.system, argv, { detach = true })
  if not ok then vim.notify(tostring(err), vim.log.levels.ERROR) end
  return ok
end
M.launch = launch

--- gm: 選んだものを一時的なファイル（Markdown）にして、決めたアプリで開く。開けたら true
function M.open_temp()
  local list = units()
  if #list == 0 then return false end
  local dir = vim.fn.stdpath('cache') .. '/ylog-open'
  vim.fn.mkdir(dir, 'p')
  prune(dir, 3)
  local lines = abs_img(M.markdown(list))
  -- Markdown のアプリでは、見せるだけの <span> は文字として出るので、ふつうの行にする
  for i, l in ipairs(lines) do lines[i] = (l:gsub('^<span class="src">(.*)</span>$', '*%1*')) end
  local file = dir .. '/' .. os.date('%Y%m%d-%H%M%S') .. '.md'
  vim.fn.writefile(lines, file)
  local app = settings.get('open_app') or ''
  if launch(app, file) then
    local I = require('ordoch.nvim.i18n')
    vim.notify(I.t('選んだ ') .. #list .. I.t(' 件を一時ファイルで開きました'))
  end
  return true
end

local MIME = { png = 'image/png', jpg = 'image/jpeg', jpeg = 'image/jpeg', gif = 'image/gif', webp = 'image/webp', svg = 'image/svg+xml' }

--- gX: 画像まで含めた1つの HTML にして書き出し、ふだんのブラウザで開く
function M.export_html()
  local I = require('ordoch.nvim.i18n')
  local list = units()
  if #list == 0 then return vim.notify(I.t('書き出すものがありません（go で選ぶか、ブロックの上で押します）'), vim.log.levels.WARN) end
  local lines = M.markdown(list)
  local missing = 0
  local function img(src)
    if src:match('^https?://') or src:match('^data:') then return nil end
    local ext = (src:match('%.(%w+)$') or ''):lower()
    local f = io.open(store.path(src), 'rb')
    if not f or not MIME[ext] then missing = missing + 1; return nil end
    local data = f:read('*a')
    f:close()
    return 'data:' .. MIME[ext] .. ';base64,' .. vim.base64.encode(data)
  end
  local title = require('ordoch.core.index').label(list[1].note, list[1].unit)
  if #list > 1 then title = title .. ' ' .. I.t('ほか') .. ' ' .. (#list - 1) .. I.t(' 件') end
  local html = require('ordoch.core.md_html').document(lines, { img = img, title = title })
  local dir = vim.fn.expand(settings.get('export_dir') or '~/ylog-exports')
  vim.fn.mkdir(dir, 'p')
  local file = dir .. '/ylog-' .. os.date('%Y%m%d-%H%M%S') .. '.html'
  vim.fn.writefile(vim.split(html, '\n', { plain = true }), file)
  launch('', file)
  vim.notify(I.t('書き出しました: ') .. vim.fn.fnamemodify(file, ':~') .. (missing > 0 and ('  (' .. I.t('見つからない画像') .. ' ' .. missing .. ')') or ''))
end

return M
