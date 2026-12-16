-- バックアップと復元（2026-12-15 yurii-log 修正 11）。同期とは別。同期を使っていなくても動く。
--   ・消したノート: 消す時はゴミ箱（vault/.ordoch/trash）へ移すだけ。ここから戻せる
--   ・前の版: 保存した時に、ノートごとに前の版を残す（10分に1つまで・1ノート 60 版まで）
--   ・ノート全体の控え: 1日1回、vault 全体を固めて残す（残す日数は設定）。戻す時は新しいフォルダに出す（今のノートを上書きしない）
--   ・合わせられなかった文章: 同期・外のエディタと同じ所を書き換えた時に残した、もう一方の版
-- 置き場はどれも vault/.ordoch の中（同期しない。この端末だけのもの）。
local settings = require('ordoch.nvim.settings')
local fs = require('ordoch.nvim.fs')

local M = {}
local uv = vim.uv
local api = vim.api

local function en() return require('ordoch.nvim.i18n').lang() == 'en' end
local function L(ja, e) return en() and e or ja end
local function store() return require('ordoch.nvim.store') end
local function meta() return store().meta_dir() end

local HISTORY_GAP = 600 -- 前の版は 10 分に1つまで
local HISTORY_MAX = 60

function M.conf()
  local c = settings.get('backup')
  if type(c) ~= 'table' then c = {} end
  return { keep_days = tonumber(c.keep_days) or 14, history = c.history ~= false }
end

local function set_conf(k, v)
  local c = M.conf()
  c[k] = v
  settings.set('backup', c)
end

local function enc(rel) return (rel:gsub('%%', '%%25'):gsub('/', '%%2F')) end
local function dec(s) return (s:gsub('%%2F', '/'):gsub('%%25', '%%')) end
local function stamp() return os.date('%Y%m%d%H%M%S') end
local function pretty(st)
  local y, mo, d, h, mi = st:match('^(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)')
  if not y then return st end
  return string.format('%s-%s-%s %s:%s', y, mo, d, h, mi)
end

local function read_bin(p)
  local f = io.open(p, 'rb')
  if not f then return nil end
  local d = f:read('*a')
  f:close()
  return d
end

local function list_dir(dir)
  local out = {}
  local h = uv.fs_scandir(dir)
  if not h then return out end
  while true do
    local name = uv.fs_scandir_next(h)
    if not name then break end
    if not name:match('%.ordoch%-tmp$') then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

local function title_of(lines)
  if not lines then return nil end
  for _, l in ipairs(lines) do
    local t = l:match('^#%s+(.+)$')
    if t then return t end
  end
  return require('ordoch.core.text').title(lines)
end

---------------------------------------------------------------------------
-- ゴミ箱
---------------------------------------------------------------------------
function M.trash_dir() return meta() .. '/trash' end

--- vault の中のファイル rel をゴミ箱へ移す（消さない）
function M.to_trash(rel)
  local src = store().path(rel)
  if not uv.fs_stat(src) then return end
  vim.fn.mkdir(M.trash_dir(), 'p')
  local dst = M.trash_dir() .. '/' .. stamp() .. '__' .. enc(rel)
  local n = 1
  while uv.fs_stat(dst) do n = n + 1; dst = M.trash_dir() .. '/' .. stamp() .. '-' .. n .. '__' .. enc(rel) end
  local ok = uv.fs_rename(src, dst)
  if not ok then
    -- 別のディスクなど: 写してから消す
    local d = read_bin(src)
    if d then require('ordoch.nvim.sync').write_bin(dst, d); os.remove(src) end
  end
  return dst
end

--- ゴミ箱の中身 { {name, rel, time, title} }（新しい順）
function M.trash_list()
  local out = {}
  for _, name in ipairs(list_dir(M.trash_dir())) do
    local st, rel = name:match('^(%d+)[%-%d]*__(.+)$')
    if not st then rel = name; st = '' end -- 前の形（名前だけ）
    rel = dec(rel)
    local lines = rel:match('%.md$') and fs.read(M.trash_dir() .. '/' .. name) or nil
    out[#out + 1] = { name = name, rel = rel, time = st, title = title_of(lines) or rel }
  end
  table.sort(out, function(a, b) return a.time > b.time end)
  return out
end

--- ゴミ箱から戻す。同じ名前のファイルがもうあれば、別の名前で戻す（上書きしない）
function M.restore_trash(item)
  local dst = store().path(item.rel)
  if uv.fs_stat(dst) then
    local base, ext = item.rel:match('^(.-)(%.[^./]+)$')
    if not base then base, ext = item.rel, '' end
    local n = 2
    repeat dst = store().path(base .. '-' .. n .. ext); n = n + 1 until not uv.fs_stat(dst)
  end
  vim.fn.mkdir(vim.fs.dirname(dst), 'p')
  assert(uv.fs_rename(M.trash_dir() .. '/' .. item.name, dst))
  store().refresh()
  return dst
end

---------------------------------------------------------------------------
-- 前の版
---------------------------------------------------------------------------
function M.history_dir(file) return meta() .. '/history/' .. enc(file) end

--- 保存した時に呼ぶ。前の版を残す
function M.keep_version(file, lines)
  if not file or not M.conf().history then return end
  local dir = M.history_dir(file)
  local text = table.concat(lines, '\n') .. '\n'
  local list = list_dir(dir)
  local last = list[#list]
  if last then
    local prev = read_bin(dir .. '/' .. last)
    if prev == text then return end
    local y, mo, d, h, mi, s = last:match('^(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)(%d%d)')
    local t = y and os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s }) or 0
    if os.time() - t < HISTORY_GAP then
      -- 10 分以内: 最後の版を今の形にする（版が増えすぎないように）
      require('ordoch.nvim.sync').write_bin(dir .. '/' .. last, text)
      return
    end
  end
  require('ordoch.nvim.sync').write_bin(dir .. '/' .. stamp() .. '.md', text)
  list = list_dir(dir)
  for i = 1, #list - HISTORY_MAX do os.remove(dir .. '/' .. list[i]) end
end

--- 版のあるノート { {file, title, count} }（新しく変わった順）
function M.history_files()
  local out = {}
  for _, name in ipairs(list_dir(meta() .. '/history')) do
    local file = dec(name)
    local vs = list_dir(meta() .. '/history/' .. name)
    if #vs > 0 then
      local note = store().index and store().index.notes[file]
      out[#out + 1] = { file = file, title = note and note.title or file, count = #vs, last = vs[#vs] }
    end
  end
  table.sort(out, function(a, b) return a.last > b.last end)
  return out
end

function M.versions(file)
  local out = {}
  for _, name in ipairs(list_dir(M.history_dir(file))) do out[#out + 1] = { name = name, time = name:match('^(%d+)') or name } end
  table.sort(out, function(a, b) return a.time > b.time end)
  return out
end

--- 前の版に戻す（今の形も版として残すので、戻したことも取り消せる）
function M.restore_version(file, name)
  local lines = fs.read(M.history_dir(file) .. '/' .. name)
  if not lines then return false end
  local cur = store().read(file)
  if cur then
    local dir = M.history_dir(file)
    require('ordoch.nvim.sync').write_bin(dir .. '/' .. stamp() .. '.md', table.concat(cur, '\n') .. '\n')
  end
  store().write(file, lines)
  return true
end

---------------------------------------------------------------------------
-- 合わせられなかった文章
---------------------------------------------------------------------------
function M.conflict_dir() return meta() .. '/conflicts' end

function M.save_conflict(file, lines, source)
  vim.fn.mkdir(M.conflict_dir(), 'p')
  local p = M.conflict_dir() .. '/' .. stamp() .. '__' .. (source or 'other') .. '__' .. enc(file or 'unknown')
  require('ordoch.nvim.sync').write_bin(p, table.concat(lines, '\n') .. '\n')
  return p
end

--- { {file, time, source, read()} }（新しい順）。同期の記録にある分も入れる
function M.conflict_list()
  local out = {}
  for _, name in ipairs(list_dir(M.conflict_dir())) do
    local st, src, f = name:match('^(%d+)__([^_]+)__(.+)$')
    if st then
      out[#out + 1] = { file = dec(f), time = st, source = src,
        read = function() return fs.read(M.conflict_dir() .. '/' .. name) end }
    end
  end
  local ok, eng = pcall(function() return require('ordoch.nvim.sync').engine() end)
  if ok and eng then
    for _, c in ipairs(eng:conflict_list()) do
      local cur = read_bin(store().path(c.path))
      local cur_h = cur and vim.fn.sha256(cur)
      -- 今の本文と違う方を、戻せる版として出す
      local other = cur_h == c.winner and c.loser or c.winner
      out[#out + 1] = { file = c.path, time = (c.time or ''):gsub('[^%d]', ''):sub(1, 14), source = 'sync',
        read = function()
          local d = eng:get_object(other)
          return d and require('ordoch.core.sync').split_lines(d) or nil
        end }
    end
  end
  table.sort(out, function(a, b) return a.time > b.time end)
  return out
end

---------------------------------------------------------------------------
-- ノート全体の控え
---------------------------------------------------------------------------
function M.snapshot_dir() return meta() .. '/backups' end

function M.snapshots()
  local out = {}
  for _, name in ipairs(list_dir(M.snapshot_dir())) do
    if name:match('%.tar%.gz$') then out[#out + 1] = name end
  end
  table.sort(out, function(a, b) return a > b end)
  return out
end

--- 今すぐ控えを作る（裏で）。cb(ok, 名前)
function M.snapshot_now(cb)
  cb = cb or function() end
  local vault = store().vault
  vim.fn.mkdir(M.snapshot_dir(), 'p')
  local name = os.date('%Y-%m-%d_%H%M%S') .. '.tar.gz'
  local tmp = M.snapshot_dir() .. '/' .. name .. '.ordoch-tmp'
  local brand = require('ordoch.nvim.brand')
  vim.system({ 'tar', '-czf', tmp, '--exclude=./' .. brand.meta_dir, '--exclude=*.ordoch-tmp', '-C', vault, '.' }, {}, function(r)
    vim.schedule(function()
      if r.code ~= 0 then os.remove(tmp); return cb(false) end
      uv.fs_rename(tmp, M.snapshot_dir() .. '/' .. name)
      M.prune()
      cb(true, name)
    end)
  end)
end

--- 残す日数より古い控えを消す（いつも最低1つは残す）
function M.prune()
  local keep = M.conf().keep_days
  local list = M.snapshots()
  local limit = os.date('%Y-%m-%d', os.time() - keep * 86400)
  for i, name in ipairs(list) do
    if i > 1 and name:sub(1, 10) < limit then os.remove(M.snapshot_dir() .. '/' .. name) end
  end
end

--- 控えを新しいフォルダに出す（今のノートは上書きしない）。cb(ok, フォルダ)
function M.restore_snapshot(name, cb)
  local vault = store().vault
  local dst = vault .. '-' .. L('復元', 'restored') .. '-' .. name:gsub('%.tar%.gz$', '')
  local n = 2
  local base = dst
  while uv.fs_stat(dst) do dst = base .. '-' .. n; n = n + 1 end
  vim.fn.mkdir(dst, 'p')
  vim.system({ 'tar', '-xzf', M.snapshot_dir() .. '/' .. name, '-C', dst }, {}, function(r)
    vim.schedule(function() cb(r.code == 0, dst) end)
  end)
end

--- 起動した時: 今日の控えが無ければ、少し後に裏で作る
function M.start()
  local list = M.snapshots()
  if list[1] and list[1]:sub(1, 10) == os.date('%Y-%m-%d') then return end
  vim.defer_fn(function()
    if store().vault then M.snapshot_now() end
  end, 20000)
end

---------------------------------------------------------------------------
-- 画面
---------------------------------------------------------------------------
local function sub(name, header, items, select)
  require('ordoch.nvim.start').sub(name, header, items, select)
end

local function preview_desc(lines, n)
  if not lines then return '' end
  local out = {}
  for _, l in ipairs(lines) do
    if #out >= (n or 8) then break end
    if l:match('%S') and l ~= '---' and not l:match('^diary:') then out[#out + 1] = l end
  end
  return table.concat(out, '\n')
end

function M.trash_screen()
  local items = {}
  for _, it in ipairs(M.trash_list()) do
    items[#items + 1] = { text = it.title, right = pretty(it.time),
      desc = preview_desc(it.rel:match('%.md$') and fs.read(M.trash_dir() .. '/' .. it.name)) .. '\n\n' .. L('Enter で戻す', 'Enter to restore'),
      action = function()
        local p = M.restore_trash(it)
        vim.notify(L('戻しました: ', 'Restored: ') .. vim.fn.fnamemodify(p, ':t'))
        M.trash_screen()
      end }
  end
  if #items == 0 then items[1] = { text = L('（ゴミ箱は空です）', '(Trash is empty)') } end
  sub('trash', { L('消したノート', 'Deleted notes') }, items)
end

function M.versions_screen(file, title)
  local items = {}
  for _, v in ipairs(M.versions(file)) do
    items[#items + 1] = { text = pretty(v.time),
      desc = preview_desc(fs.read(M.history_dir(file) .. '/' .. v.name), 12) .. '\n\n' .. L('Enter でこの版に戻す（今の形も版として残ります）', 'Enter to restore this version (the current one is kept as a version)'),
      action = function()
        M.restore_version(file, v.name)
        vim.notify(L('戻しました', 'Restored'))
        M.versions_screen(file, title)
      end }
  end
  if #items == 0 then items[1] = { text = L('（版はありません）', '(No versions)') } end
  sub('versions', { title or file, L('前の版', 'Older versions') }, items)
end

function M.history_screen()
  local items = {}
  for _, h in ipairs(M.history_files()) do
    items[#items + 1] = { text = h.title, right = h.count .. L(' 版', ' versions'),
      action = function() M.versions_screen(h.file, h.title) end }
  end
  if #items == 0 then items[1] = { text = L('（まだありません）', '(None yet)') } end
  sub('history', { L('前の版', 'Older versions') }, items)
end

function M.conflicts_screen()
  local items = {}
  for _, c in ipairs(M.conflict_list()) do
    local note = store().index and store().index.notes[c.file]
    items[#items + 1] = { text = (note and note.title or c.file), right = pretty(c.time) .. ' ' .. (c.source == 'sync' and L('同期', 'sync') or L('外', 'outside')),
      desc = preview_desc(c.read(), 12) .. '\n\n' .. L('Enter でこの版をノートの本文に戻す（今の本文は「前の版」に残ります）', 'Enter to put this version back into the note (the current text is kept in Older versions)'),
      action = function()
        local lines = c.read()
        if not lines then return vim.notify(L('この版はまだ届いていません', 'This version has not arrived yet'), vim.log.levels.WARN) end
        local cur = store().read(c.file)
        if cur then
          require('ordoch.nvim.sync').write_bin(M.history_dir(c.file) .. '/' .. stamp() .. '.md', table.concat(cur, '\n') .. '\n')
        end
        store().write(c.file, lines)
        vim.notify(L('戻しました', 'Restored'))
      end }
  end
  if #items == 0 then items[1] = { text = L('（ありません）', '(None)') } end
  sub('conflicts', { L('合わせられなかった文章', 'Conflicts') }, items)
end

function M.snapshots_screen()
  local items = {}
  for _, name in ipairs(M.snapshots()) do
    items[#items + 1] = { text = name:gsub('%.tar%.gz$', ''):gsub('_(%d%d)(%d%d)(%d%d)$', ' %1:%2'),
      desc = L('Enter で、この控えを新しいフォルダに出します。今のノートは上書きしません。出したフォルダは「ノートの置き場」で開けます。', 'Enter to unpack this copy into a new folder. Your current notes are not overwritten. Open it via "Notes folder".'),
      action = function()
        M.restore_snapshot(name, function(ok, dir)
          if ok then vim.notify(L('出しました: ', 'Unpacked: ') .. vim.fn.fnamemodify(dir, ':~'))
          else vim.notify(L('出せませんでした', 'Failed'), vim.log.levels.WARN) end
        end)
      end }
  end
  if #items == 0 then items[1] = { text = L('（まだありません）', '(None yet)') } end
  sub('snapshots', { L('ノート全体の控え', 'Whole-vault copies') }, items)
end

function M.screen_items(reopen)
  local c = M.conf()
  local snaps = M.snapshots()
  return {
    { text = L('消したノート', 'Deleted notes'), right = #M.trash_list() .. L(' 件', ''),
      desc = L('消したノートやグループは、ここ（ゴミ箱）に残っています。Enter で一覧を開き、戻せます。', 'Deleted notes and groups stay here (the trash). Enter to list and restore.'),
      action = M.trash_screen },
    { text = L('前の版', 'Older versions'),
      desc = L('ノートを保存するたびに、前の版を残しています（10分に1つまで）。間違えて消した文章もここから戻せます。', 'A previous version is kept whenever a note is saved (at most one per 10 minutes). Recover text you deleted by mistake.'),
      action = M.history_screen },
    { text = L('ノート全体の控え', 'Whole-vault copies'), right = snaps[1] and snaps[1]:sub(1, 10) or L('まだ', 'none'),
      desc = L('1日に1回、ノート全体の控えを作ります。パソコンが壊れた時のために、外のディスクやクラウドにも写しておくと安心です（置き場: ', 'Once a day, the whole notes folder is copied. For disk failures, also copy them elsewhere (location: ') .. vim.fn.fnamemodify(M.snapshot_dir(), ':~') .. L('）。Enter で一覧と復元。', '). Enter to list and restore.'),
      action = M.snapshots_screen },
    { text = L('今すぐ控えを作る', 'Make a copy now'),
      action = function() M.snapshot_now(function(ok, name) vim.notify(ok and (L('作りました: ', 'Made: ') .. name) or L('作れませんでした', 'Failed')); reopen(4) end) end },
    { text = L('控えを残す日数', 'Keep copies for'), right = c.keep_days .. L(' 日', ' days'),
      desc = L('これより古い「ノート全体の控え」は消します（いつも最新の1つは残します）。←→ で変えます。', 'Older whole-vault copies are removed (the newest is always kept). ←→ to change.'),
      rightkey = function() set_conf('keep_days', math.min(c.keep_days + 7, 365)); reopen(5) end,
      left = function() set_conf('keep_days', math.max(c.keep_days - 7, 1)); reopen(5) end },
    { text = L('合わせられなかった文章', 'Conflicts'), right = #M.conflict_list() .. L(' 件', ''),
      desc = L('同期や外のエディタと同じ所を書き換えた時に残した、もう一方の版です。Enter で一覧を開き、戻せます。', 'The other version kept when the same text changed in two places. Enter to list and restore.'),
      action = M.conflicts_screen },
  }
end

local _ = api
return M
