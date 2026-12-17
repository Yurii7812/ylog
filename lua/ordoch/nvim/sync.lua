-- 同期（Neovim 版の窓口）。中身の仕組みは core/sync.lua（GUI・APK でも同じもの）。
--
-- 方法（2026-12-15 ylog 修正 10。利用者のサーバーも ylog のクラウドも使わない）:
--   folder  共有フォルダ: Dropbox・Google Drive（パソコン版）・OneDrive・Syncthing・USB などで、ほかの端末と共有しているフォルダ
--   rclone  クラウドに直接: rclone（オープンソース）で Google Drive・Dropbox などへ。ログインはブラウザで1回だけ。
--           認証の情報は rclone の設定ファイル（rclone 自身が持つ。ylog は持たない・記録に出さない）
--   off     使わない
-- 同期の情報は vault/.ordoch/sync/（この端末だけのもの）と、共有先の ordoch-sync/ に置く。Markdown には何も書かない。
-- いつ: 保存して少し後・一定の間隔・ほかのアプリから戻った時・起動した時・終わる時。書いている手は止めない
-- （共有先の読み書きは裏で。合わせるのは数ミリ秒〜で終わる手元の作業だけ）。
local Sync = require('ordoch.core.sync')
local journal = require('ordoch.core.journal')
local parse = require('ordoch.core.parse')
local settings = require('ordoch.nvim.settings')
local fs = require('ordoch.nvim.fs')

local M = {}
local uv = vim.uv
local api = vim.api

local function en() return require('ordoch.nvim.i18n').lang() == 'en' end
local function L(ja, e) return en() and e or ja end

M.status = { state = 'off', last = nil, error = nil, conflicts = 0 }
local running = false
local timer, save_timer

local function store() return require('ordoch.nvim.store') end
local function meta() return store().meta_dir() .. '/sync' end

---------------------------------------------------------------------------
-- 設定（この端末だけのもの。settings.json）
---------------------------------------------------------------------------
function M.conf()
  local c = settings.get('sync')
  if type(c) ~= 'table' then c = {} end
  return {
    mode = c.mode or 'off',
    folder = c.folder or '',
    remote = c.remote or '',
    interval = tonumber(c.interval) or 15,
  }
end

local function set_conf(k, v)
  local c = M.conf()
  c[k] = v
  settings.set('sync', c)
end
M.set_conf = set_conf

--- この端末の名前（初めて同期する時に決める。共有先で端末ごとの記録を分けるため）
function M.device()
  local p = meta() .. '/device'
  local f = io.open(p, 'r')
  if f then
    local d = vim.trim(f:read('*a') or '')
    f:close()
    if d ~= '' then return d end
  end
  local host = (uv.os_gethostname() or 'pc'):gsub('[^%w%-]', '')
  math.randomseed(os.time() + uv.hrtime() % 100000)
  local d = host:sub(1, 20) .. '-' .. string.format('%06x', math.random(0, 0xffffff))
  vim.fn.mkdir(meta(), 'p')
  fs.write(p, { d })
  return d
end

---------------------------------------------------------------------------
-- 手元（vault）と共有先の読み書き
---------------------------------------------------------------------------
local function read_bin(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local d = f:read('*a')
  f:close()
  return d
end

local function write_bin(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local tmp = path .. '.ordoch-tmp'
  local f = assert(io.open(tmp, 'wb'))
  f:write(data)
  f:close()
  assert(uv.fs_rename(tmp, path))
end
M.write_bin = write_bin

local SKIP_DIR = { ['.git'] = true, ['.trash'] = true, ['.obsidian'] = true }

--- vault の中の同期するファイル（管理フォルダ・書きかけ・Vim の控えを除く）
local function list_vault(vault)
  local out = {}
  local brand = require('ordoch.nvim.brand')
  local function walk(dir, rel)
    local h = uv.fs_scandir(dir)
    if not h then return end
    while true do
      local name, kind = uv.fs_scandir_next(h)
      if not name then break end
      local r = rel == '' and name or (rel .. '/' .. name)
      if kind == 'directory' then
        if name ~= brand.meta_dir and name ~= brand.old.meta_dir and not SKIP_DIR[name] then walk(dir .. '/' .. name, r) end
      elseif kind == 'file' then
        if not name:match('%.ordoch%-tmp$') and not name:match('%.tsuzuri%-tmp$') and not name:match('%.sw[a-p]$')
          and not name:match('~$') and name ~= '.DS_Store' then
          out[#out + 1] = r
        end
      end
    end
  end
  walk(vault, '')
  table.sort(out)
  return out
end
M.list_vault = list_vault

local function vault_io(vault)
  return {
    list = function() return list_vault(vault) end,
    read = function(p) return read_bin(vault .. '/' .. p) end,
    write = function(p, data) write_bin(vault .. '/' .. p, data) end,
    remove = function(p) require('ordoch.nvim.backup').to_trash(p) end,
    stat = function(p)
      local st = uv.fs_stat(vault .. '/' .. p)
      if not st then return nil end
      return { mtime = st.mtime.sec * 1000000000 + st.mtime.nsec, size = st.size }
    end,
  }
end

local function shared_io(root)
  return {
    list = function(dir)
      local out = {}
      local h = uv.fs_scandir(root .. '/' .. dir)
      if not h then return out end
      while true do
        local name = uv.fs_scandir_next(h)
        if not name then break end
        if not name:match('%.ordoch%-tmp$') then out[#out + 1] = name end
      end
      table.sort(out)
      return out
    end,
    read = function(p) return read_bin(root .. '/' .. p) end,
    write = function(p, data) write_bin(root .. '/' .. p, data) end,
    exists = function(p) return uv.fs_stat(root .. '/' .. p) ~= nil end,
  }
end

local function hash(data) return vim.fn.sha256(data) end

--- 共有先の場所（手元のフォルダ。rclone の時は、写しを置く手元のフォルダ）
function M.shared_root()
  local c = M.conf()
  if c.mode == 'folder' then
    if c.folder == '' then return nil end
    return vim.fn.fnamemodify(vim.fn.expand(c.folder), ':p'):gsub('/$', '') .. '/ordoch-sync'
  elseif c.mode == 'rclone' then
    return meta() .. '/mirror'
  end
end

function M.engine()
  local root = M.shared_root()
  if not root then return nil end
  vim.fn.mkdir(root, 'p')
  vim.fn.mkdir(meta(), 'p')
  local vault = store().vault
  return Sync.new({
    vault = vault_io(vault),
    shared = shared_io(root),
    device = M.device(),
    hash = hash,
    now = function() return os.date('!%Y-%m-%dT%H:%M:%SZ') end,
    state = {
      read = function() return read_bin(meta() .. '/state.tsv') end,
      write = function(d) write_bin(meta() .. '/state.tsv', d) end,
    },
  })
end

---------------------------------------------------------------------------
-- rclone
---------------------------------------------------------------------------
function M.rclone_bin()
  local own = vim.fn.stdpath('data') .. '/rclone/' .. require('ordoch.nvim.platform').exe('rclone')
  if vim.fn.executable(own) == 1 then return own end
  if vim.fn.executable('rclone') == 1 then return 'rclone' end
  return nil
end

local function rclone(args, cb)
  local bin = M.rclone_bin()
  if not bin then return cb(false, L('rclone が見つかりません', 'rclone not found')) end
  local cmd = { bin }
  vim.list_extend(cmd, args)
  -- 認証の情報が記録に出ないよう、出力は短い知らせにだけ使う
  vim.system(cmd, { text = true }, function(r)
    vim.schedule(function()
      local msg = (r.stderr or ''):match('[^\n]*ERROR[^\n]*') or (r.stderr or ''):match('[^\n]+') or ''
      cb(r.code == 0, msg:gsub('token[^%s]*', '…'))
    end)
  end)
end

local function remote_path()
  local r = M.conf().remote
  if r == '' then return nil end
  if not r:find(':', 1, true) then r = r .. ':' end
  if r:sub(-1) == ':' then r = r .. 'yurii-log' end
  return r .. '/ordoch-sync'
end

local function pull(cb)
  if M.conf().mode ~= 'rclone' then return cb(true) end
  local rp = remote_path()
  if not rp then return cb(false, L('クラウドの名前が決まっていません', 'No cloud remote set')) end
  rclone({ 'copy', rp, M.shared_root(), '--exclude', '*.ordoch-tmp' }, cb)
end

local function push(cb)
  if M.conf().mode ~= 'rclone' then return cb(true) end
  local rp = remote_path()
  local root = M.shared_root()
  -- 自分が書いた所だけ送る（ほかの端末の記録を上書きしない）
  local dev = M.device()
  rclone({ 'copy', root, rp, '--include', 'objects/**', '--include', 'changes/' .. dev .. '/**',
    '--include', 'conflicts/' .. dev .. '/**', '--include', 'yurii-log-SYNC', '--exclude', '*.ordoch-tmp' }, cb)
end

---------------------------------------------------------------------------
-- 1回分
---------------------------------------------------------------------------
--- 開いていて、保存していない変更があるバッファのファイルは書き換えない（保存した後の回で合わせる）
local function editing(p)
  local b = store().buf_of(p)
  return b ~= nil and vim.bo[b].modified
end

--- 同じ日付の日記が2つになっていたら、名前の小さい方に1つにまとめる
function M.merge_diaries()
  local st = store()
  local idx = st.index
  local by_date = {}
  for f, n in pairs(idx.notes) do
    if n.kind == 'diary' and n.date then
      by_date[n.date] = by_date[n.date] or {}
      table.insert(by_date[n.date], f)
    end
  end
  local merged = {}
  for _, files in pairs(by_date) do
    if #files > 1 then
      table.sort(files)
      local keep = files[1]
      for i = 2, #files do
        local other = files[i]
        if not editing(keep) and not editing(other) and not M.in_insert(keep) and not M.in_insert(other) then
          local lines = journal.merge_same_date(fs.read(st.path(keep)) or {}, fs.read(st.path(other)) or {}, parse)
          st.write(keep, lines)
          -- まとめた日記へのリンクを付け替える
          for _, f in ipairs(fs.list(st.vault)) do
            if f:match('%.md$') and f ~= other then
              local cur = st.read(f)
              if cur then
                local changed = false
                for k, l in ipairs(cur) do
                  local nl = journal.retarget(l, other, keep)
                  if nl ~= l then cur[k] = nl; changed = true end
                end
                if changed then st.write(f, cur) end
              end
            end
          end
          -- other を見ている窓は、まとめた先（keep）に切り替える（窓もバッファも勝手に消さない。カーソルは近い所へ）
          local b = st.buf_of(other)
          if b then
            for _, w in ipairs(api.nvim_list_wins()) do
              if api.nvim_win_get_buf(w) == b then
                api.nvim_win_call(w, function() vim.cmd('silent edit ' .. vim.fn.fnameescape(st.path(keep))) end)
                pcall(api.nvim_win_set_cursor, w, { api.nvim_buf_line_count(api.nvim_win_get_buf(w)), 0 })
              end
            end
            if not vim.bo[b].modified then pcall(api.nvim_buf_delete, b, {}) end
          end
          require('ordoch.nvim.backup').to_trash(other)
          merged[#merged + 1] = { keep = keep, other = other }
        end
      end
    end
  end
  if #merged > 0 then st.refresh() end
  return merged
end

--- その窓で今まさに書いている（インサート）ノートか
function M.in_insert(file)
  local b = store().buf_of(file)
  return b ~= nil and api.nvim_get_current_buf() == b and api.nvim_get_mode().mode:sub(1, 1) == 'i'
end

local function after_apply(report)
  local st = store()
  if #report.applied == 0 and #report.moved == 0 then return end
  -- 同じ名前で別のノートを作っていて、自分のノートが新しい名前に移った: 開いている画面ごと新しい名前に付け替える
  for _, mv in ipairs(report.moved) do
    if mv.owner == M.device() then
      local b = st.buf_of(mv.from)
      if b then
        api.nvim_buf_call(b, function() vim.cmd('silent! keepalt file ' .. vim.fn.fnameescape(st.path(mv.to))) end)
        vim.bo[b].modified = false
        require('ordoch.nvim.app').base[b] = nil
      end
    end
  end
  -- 開いていて変更のないバッファは読み直す（変更のあるものは書いていない）
  vim.cmd('silent! checktime')
  pcall(require('ordoch.nvim.go').refresh_external)
  st.refresh() -- 同期で届いた改名も、ここで vault 中のリンクに反映される
  local m = M.merge_diaries()
  require('ordoch.nvim.app').rerender_others(nil)
  return m
end

--- 1回分の同期。cb(ok, msg)
function M.run(cb)
  cb = cb or function() end
  local c = M.conf()
  if c.mode == 'off' or M.paused then return cb(true) end
  if running then return cb(false, 'busy') end
  if not store().vault then return cb(false) end
  running = true
  M.status.state = 'running'
  pull(function(ok, err)
    if not ok then
      running = false
      M.status.state, M.status.error = 'error', err
      return cb(false, err)
    end
    -- 保存されていないバッファは先に保存しない（書いている手を止めない）。保存済みの物だけ送る
    local eng = M.engine()
    if not eng then
      running = false
      M.status.state, M.status.error = 'error', L('共有フォルダが決まっていません', 'No shared folder set')
      return cb(false, M.status.error)
    end
    local okc, report = pcall(eng.cycle, eng, editing)
    if not okc then
      running = false
      M.status.state, M.status.error = 'error', tostring(report)
      return cb(false, tostring(report))
    end
    if vim.env.ORDOCH_SYNC_LOG then
      local f = io.open(vim.env.ORDOCH_SYNC_LOG, 'a')
      if f then f:write(M.device(), ' ', os.date('%H:%M:%S'), ' ', vim.inspect(report):gsub('\n%s*', ' '), '\n'); f:close() end
    end
    local okp, perr = pcall(after_apply, report)
    if not okp then vim.notify('同期の後の反映で問題: ' .. tostring(perr), vim.log.levels.WARN) end
    -- 日記をまとめた・リンクを付け替えた分は、次の回に送る
    M.status.conflicts = M.status.conflicts + #report.conflicts
    if #report.conflicts > 0 then
      vim.notify(L('同期: 同じ所が2つの端末で書き換えられていました。両方の文章を残してあります（gh → 同期 → 合わせられなかった文章）',
        'Sync: the same text was changed on two devices. Both versions are kept (gh → Sync → Conflicts)'), vim.log.levels.WARN)
    end
    push(function(ok2, err2)
      running = false
      if not ok2 then
        M.status.state, M.status.error = 'error', err2
        return cb(false, err2)
      end
      M.status.state, M.status.error, M.status.last = 'ok', nil, os.time()
      M.status.deferred = report.deferred
      cb(true, report)
    end)
  end)
end

--- 今すぐ同期を始める（裏で。保存の直後は少し待ってまとめる）
function M.soon(ms)
  if M.conf().mode == 'off' then return end
  if not save_timer then save_timer = uv.new_timer() end
  save_timer:stop()
  save_timer:start(ms or 2000, 0, vim.schedule_wrap(function() M.run() end))
end

function M.start()
  M.stop()
  local c = M.conf()
  if c.mode == 'off' then M.status.state = 'off'; return end
  timer = uv.new_timer()
  local iv = math.max(c.interval, 5) * 1000
  timer:start(1000, iv, vim.schedule_wrap(function() M.run() end))
  local g = api.nvim_create_augroup('ordoch.sync', { clear = true })
  api.nvim_create_autocmd('BufWritePost', { group = g, callback = function() M.soon(2000) end })
  api.nvim_create_autocmd('FocusGained', { group = g, callback = function() M.soon(300) end })
  api.nvim_create_autocmd('VimLeavePre', { group = g, callback = function() M.final() end })
end

function M.stop()
  if timer then timer:stop(); timer:close(); timer = nil end
  pcall(api.nvim_del_augroup_by_name, 'ordoch.sync')
end

--- 終わる時: 最後の1回（rclone は送り終わるまで少し待つ）
function M.final()
  if M.conf().mode == 'off' then return end
  local done = false
  M.run(function() done = true end)
  vim.wait(15000, function() return done end, 50)
end

---------------------------------------------------------------------------
-- 設定の画面
---------------------------------------------------------------------------
function M.summary()
  local c = M.conf()
  if c.mode == 'off' then return L('使わない', 'off') end
  local how = c.mode == 'folder' and L('共有フォルダ', 'shared folder') or 'rclone'
  local s = M.status
  if s.state == 'error' then return how .. ' — ' .. L('うまくいっていません', 'failing') .. (s.error and (': ' .. s.error) or '') end
  if s.state == 'running' then return how .. ' — ' .. L('同期中', 'syncing') end
  if s.last then
    local ago = os.time() - s.last
    local t = ago < 60 and (ago .. L('秒前', 's ago')) or (math.floor(ago / 60) .. L('分前', 'm ago'))
    local extra = (s.deferred or 0) > 0 and L('（編集中のノートは保存の後に）', ' (open notes after saving)') or ''
    return how .. ' — ' .. L('最後の同期 ', 'last sync ') .. t .. extra
  end
  return how .. ' — ' .. L('まだ', 'not yet')
end

local function choose_folder(reopen)
  vim.ui.input({ prompt = L('共有フォルダ: ', 'Shared folder: '), default = M.conf().folder ~= '' and M.conf().folder or vim.fn.expand('~/Dropbox/yurii-log'), completion = 'dir' }, function(p)
    if not p or vim.trim(p) == '' then return reopen(2) end
    p = vim.fn.expand(vim.trim(p))
    vim.fn.mkdir(p, 'p')
    if vim.fn.isdirectory(p) == 0 then
      vim.notify(L('そのフォルダは使えません', 'Cannot use that folder'), vim.log.levels.WARN)
      return reopen(2)
    end
    local vault = store().vault
    if vim.startswith(vim.fn.fnamemodify(p, ':p'), vim.fn.fnamemodify(vault, ':p')) then
      vim.notify(L('ノートの置き場の中は選べません', 'Cannot be inside the notes folder'), vim.log.levels.WARN)
      return reopen(2)
    end
    set_conf('folder', p)
    set_conf('mode', 'folder')
    M.start()
    M.run(function() reopen(2) end)
  end)
end

--- rclone のログイン（ブラウザが開く）。名前は ordoch-<種類>
local function rclone_login(kind, reopen)
  if not M.rclone_bin() then
    vim.notify(L('rclone が入っていません。下の「rclone を入れる」から入れられます。', 'rclone is not installed. Use "Install rclone" below.'), vim.log.levels.WARN)
    return reopen()
  end
  local name = 'ordoch-' .. kind
  vim.notify(L('ブラウザが開きます。ログインして、許可してください。', 'A browser opens. Sign in and allow access.'))
  rclone({ 'config', 'create', name, kind }, function(ok, err)
    if not ok then
      vim.notify(L('ログインできませんでした: ', 'Sign-in failed: ') .. (err or ''), vim.log.levels.WARN)
      return reopen()
    end
    set_conf('remote', name .. ':yurii-log')
    set_conf('mode', 'rclone')
    M.start()
    M.run(function() reopen() end)
  end)
end

--- rclone を ylog の置き場に入れる（公式の配布物。コマンドを打たずに済むように）
local function install_rclone(reopen)
  local pf = require('ordoch.nvim.platform')
  local dir = vim.fn.stdpath('data') .. '/rclone'
  vim.fn.mkdir(dir, 'p')
  local zip = dir .. '/rclone.zip'
  local osname = pf.name == 'darwin' and 'osx' or pf.name
  local url = 'https://downloads.rclone.org/rclone-current-' .. osname .. '-' .. pf.arch() .. '.zip'
  vim.notify(L('rclone を取ってきています…', 'Downloading rclone…'))
  vim.system({ 'curl', '-fsSL', '-o', zip, url }, {}, function(r)
    if r.code ~= 0 then
      vim.schedule(function() vim.notify(L('取ってこられませんでした（ネットにつながっていますか）', 'Download failed (are you online?)'), vim.log.levels.WARN); reopen() end)
      return
    end
    local function unpacked(u)
      vim.schedule(function()
        os.remove(zip)
        local exe = dir .. '/' .. pf.exe('rclone')
        if pf.is_windows then
          -- tar.exe は中のフォルダごと開くので、rclone.exe だけを取り出す
          local found = vim.fn.glob(dir .. '/*/rclone.exe', true, true)[1]
          if found then vim.uv.fs_rename(found, exe) end
        end
        if u.code ~= 0 or vim.fn.filereadable(exe) == 0 then vim.notify(L('展開できませんでした', 'Could not unpack'), vim.log.levels.WARN)
        else pf.chmod_x(exe); vim.notify(L('rclone を入れました', 'rclone installed')) end
        reopen()
      end)
    end
    if pf.is_windows then vim.system({ 'tar', '-xf', zip, '-C', dir }, {}, unpacked)
    else vim.system({ 'unzip', '-o', '-j', zip, '*/rclone', '-d', dir }, {}, unpacked) end
  end)
end

function M.screen_items(reopen)
  local c = M.conf()
  local items = {}
  local function mark(m) return c.mode == m and '● ' or '○ ' end
  items[#items + 1] = { text = mark('off') .. L('使わない', 'Off'),
    desc = L('同期しません。ノートはこのパソコンの中だけにあります。それでも ylog はふつうに使えます。', 'No sync. Notes stay on this computer only. ylog works fine.'),
    action = function() set_conf('mode', 'off'); M.stop(); M.status.state = 'off'; reopen(1) end }
  items[#items + 1] = { text = mark('folder') .. L('共有フォルダ（おすすめ）', 'Shared folder (recommended)'), right = c.folder ~= '' and vim.fn.fnamemodify(c.folder, ':~') or nil,
    desc = L('Dropbox・Google Drive（パソコン版）・OneDrive・Syncthing などで、ほかの端末と共有しているフォルダを選びます。その中に ordoch-sync というフォルダを作って、変更を受け渡しします。\n・クラウドのアプリが入っていれば、それだけで使えます（ylog がクラウドにログインすることはありません）\n・Syncthing なら、クラウドを通さず端末どうしで直接\n・ノートの置き場そのものは共有しないでください（ylog が安全に合わせるため）。Enter でフォルダを選ぶ。',
      'Pick a folder that Dropbox, Google Drive (desktop), OneDrive or Syncthing shares with your other devices. ylog keeps an ordoch-sync folder inside it.\n- If the cloud app is installed, nothing else is needed (ylog never signs in to your cloud)\n- With Syncthing, devices talk directly, no cloud\n- Do not share the notes folder itself (ylog merges safely through ordoch-sync). Enter to choose.'),
    action = function() choose_folder(reopen) end }
  items[#items + 1] = { text = mark('rclone') .. L('クラウドに直接（rclone）', 'Cloud directly (rclone)'), right = c.remote ~= '' and c.remote or nil,
    desc = L('クラウドのアプリを入れずに、Google Drive や Dropbox へ直接。オープンソースの rclone を使います。下の「Google Drive にログイン」などを選ぶと、ブラウザでログインするだけで設定できます。ログインの情報は rclone の設定に入り、ylog は持ちません。',
      'Sync to Google Drive or Dropbox without their apps, using the open-source rclone. Choose "Sign in to Google Drive" below; you only sign in in the browser. Credentials stay in rclone\'s config; ylog never stores them.'),
    action = function()
      if c.remote == '' then vim.notify(L('下の「ログイン」を選んでください', 'Choose a sign-in item below')) return reopen(3) end
      set_conf('mode', 'rclone'); M.start(); M.run(function() reopen(3) end)
    end }
  items[#items + 1] = { text = '   ' .. L('Google Drive にログイン', 'Sign in to Google Drive'),
    desc = L('ブラウザが開きます。Google にログインして許可すると、マイドライブの yurii-log フォルダで同期します。', 'A browser opens. After signing in, yurii-log syncs through the yurii-log folder in your Drive.'),
    action = function() rclone_login('drive', function() reopen(4) end) end }
  items[#items + 1] = { text = '   ' .. L('Dropbox にログイン', 'Sign in to Dropbox'),
    desc = L('ブラウザが開きます。Dropbox にログインして許可すると、yurii-log フォルダで同期します。', 'A browser opens. After signing in, yurii-log syncs through an yurii-log folder.'),
    action = function() rclone_login('dropbox', function() reopen(5) end) end }
  if not M.rclone_bin() then
    items[#items + 1] = { text = '   ' .. L('rclone を入れる', 'Install rclone'),
      desc = L('rclone の公式の配布物（downloads.rclone.org）を、ylog の置き場に入れます。パソコン全体には入れません。', 'Downloads the official rclone build into ylog\'s own folder (not system-wide).'),
      action = function() install_rclone(function() reopen(#items) end) end }
  end
  items[#items + 1] = { text = L('今すぐ同期', 'Sync now'), right = M.summary(),
    desc = L('ふだんは自動です（保存して数秒後・' .. c.interval .. '秒ごと・起動と終了の時）。ネットが切れていても書けます。つながった時に合わせます。',
      'Normally automatic (a few seconds after saving, every ' .. c.interval .. 's, at start and exit). You can write offline; it catches up when online.'),
    action = function() M.run(function(ok, msg) if not ok and msg then vim.notify(tostring(msg), vim.log.levels.WARN) end reopen(#items) end) end }
  items[#items + 1] = { text = L('同期の間隔', 'Interval'), right = c.interval .. L(' 秒', ' s'),
    desc = L('ほかの端末の変更を見に行く間隔です。←→ で変えます。', 'How often to look for changes from other devices. ←→ to change.'),
    rightkey = function() set_conf('interval', math.min(c.interval + 5, 300)); M.start(); reopen(#items) end,
    left = function() set_conf('interval', math.max(c.interval - 5, 5)); M.start(); reopen(#items) end }
  items[#items + 1] = { text = L('合わせられなかった文章', 'Conflicts'),
    desc = L('2つの端末で同じ所を同時に書き換えた時、片方を本文に、もう片方をここに残します。Enter で一覧を開き、戻したい版を選べます。', 'When the same text changed on two devices, one version is in the note and the other is kept here. Enter to list them and restore.'),
    action = function() require('ordoch.nvim.backup').conflicts_screen() end }
  items[#items + 1] = { text = L('同期のしくみ', 'How sync works'),
    desc = L('・Markdown には何も書き足しません（同期の情報は .ordoch/sync と、共有先の ordoch-sync に置きます）\n・2つの端末で違う所を書いたら両方入ります。同じ所なら両方の文章を残します。「最後に書いた方が勝つ」上書きはしません\n・消したノートと書き換えたノートが重なったら、書いた方を残します。消したものはゴミ箱へ\n・同じ日の日記を2つの端末で作ったら、1つにまとめます（リンクも付け替えます）\n・画像や添付も同期します\n・書いている途中（保存前）のノートは書き換えず、保存した後で合わせます',
      '- Nothing is added to your Markdown (sync data lives in .ordoch/sync and ordoch-sync)\n- Edits in different places are both kept; edits to the same place keep both versions. No last-writer-wins\n- Edit beats delete; deleted notes go to the trash\n- Two diaries for the same day are merged (links updated)\n- Images and attachments sync too\n- An open note with unsaved changes is never overwritten; it merges after you save') }
  items[#items + 1] = require('ordoch.nvim.manual').item('sync')
  return items
end

return M
