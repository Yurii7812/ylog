-- MCP の設定と、yurii-log が起動している間の HTTP の入口（中身は core/mcp.lua・mcp_server.lua）。
--   off     使わない（はじめ）
--   local   このパソコンの AI アプリ（Claude Desktop・Claude Code など）が、ordoch-mcp を自分で起動してつなぐ（stdio）
--   remote  Web の AI（claude.ai など）からもつなぐ: yurii-log が起動している間、鍵付きの HTTP を開き、ngrok で外に出す
--           （ngrok は利用者のアカウントとドメイン。鍵なし・認証なしでは外に出さない）
local settings = require('ordoch.nvim.settings')

local M = {}
local uv = vim.uv
local api = vim.api

local function en() return require('ordoch.nvim.i18n').lang() == 'en' end
local function L(ja, e) return en() and e or ja end
local proc

function M.conf()
  local c = settings.get('mcp')
  if type(c) ~= 'table' then c = {} end
  return { mode = c.mode or 'off', perm = c.perm or 'read', port = tonumber(c.port) or 47830, domain = c.domain or '', tunnel = c.tunnel or ((c.domain or '') ~= '' and 'ngrok' or 'funnel') }
end

local function set_conf(k, v)
  local c = settings.get('mcp')
  if type(c) ~= 'table' then c = {} end
  c = vim.deepcopy(c)
  c[k] = v
  settings.set('mcp', c)
end

local function root() return require('ordoch.nvim.app').root or vim.env.ORDOCH_ROOT end
function M.command() return root() .. '/bin/ordoch-mcp' end

local function secret_file(name) return vim.fn.stdpath('config') .. '/' .. name end

local function write_secret(name, value)
  vim.fn.mkdir(vim.fn.stdpath('config'), 'p')
  local p = secret_file(name)
  local fd = assert(uv.fs_open(p, 'w', 384)) -- 600
  uv.fs_write(fd, value)
  uv.fs_close(fd)
  uv.fs_chmod(p, 384)
end

--- 鍵（無ければ作る。32 バイトの乱数）
function M.token(renew)
  local p = secret_file('mcp-token')
  if not renew then
    local f = io.open(p, 'r')
    if f then
      local t = vim.trim(f:read('*a') or '')
      f:close()
      if #t >= 32 then return t end
    end
  end
  local bytes = uv.random(32)
  local t = (bytes:gsub('.', function(c) return string.format('%02x', c:byte()) end))
  write_secret('mcp-token', t)
  return t
end

function M.state()
  local f = io.open(vim.fn.stdpath('state') .. '/mcp.json', 'r')
  if not f then return {} end
  local ok, st = pcall(vim.json.decode, f:read('*a'))
  f:close()
  return ok and type(st) == 'table' and st or {}
end

---------------------------------------------------------------------------
-- 起動・停止（remote の時だけ、yurii-log が HTTP の入口を動かす）
---------------------------------------------------------------------------
function M.stop()
  if proc then pcall(function() proc:kill(15) end); proc = nil end
end

function M.start()
  M.stop()
  M.watch()
  local c = M.conf()
  if c.mode ~= 'remote' or M.paused then return end
  M.token()
  local env = { ORDOCH_PARENT = tostring(uv.os_getpid()), ORDOCH_VAULT = require('ordoch.nvim.store').vault }
  proc = vim.system({ M.command(), '--http' }, { env = env, stdout = false, stderr = false }, function() proc = nil end)
end

--- MCP（や外のエディタ）がファイルを書いたら、開いている画面に取り込む
local watcher
function M.watch()
  if watcher then watcher:stop(); watcher = nil end
  local vault = require('ordoch.nvim.store').vault
  if not vault then return end
  watcher = uv.new_fs_event()
  local pending = false
  watcher:start(vault, {}, function(_, name)
    if not name or not name:match('%.md$') or pending then return end
    pending = true
    vim.defer_fn(function()
      pending = false
      pcall(vim.cmd, 'silent! checktime')
      pcall(require('ordoch.nvim.go').refresh_external)
      local store = require('ordoch.nvim.store')
      if store.index then
        store.refresh()
        -- 同じ日付の日記が2つになっていたら（AI と同時に今日の日記を作った時など）1つにまとめる
        pcall(require('ordoch.nvim.sync').merge_diaries)
        require('ordoch.nvim.app').rerender_others(nil)
      end
    end, 500)
  end)
end

---------------------------------------------------------------------------
-- 画面
---------------------------------------------------------------------------
function M.summary()
  local c = M.conf()
  if c.mode == 'off' then return L('使わない', 'off') end
  local perm = ({ read = L('読むだけ', 'read only'), journal = L('日記に書き足すまで', 'journal'), organize = L('タグまで', 'tags') })[c.perm] or c.perm
  if c.mode == 'local' then return L('このパソコンの AI', 'local AI apps') .. ' — ' .. perm end
  local st = M.state()
  if st.public and st.public ~= vim.NIL then return L('Web の AI からも', 'web AI too') .. ' — ' .. perm end
  if st.error and st.error ~= vim.NIL then return L('外への入口が開いていません', 'tunnel not open') .. ': ' .. st.error end
  return L('Web の AI からも（準備中）', 'web AI (starting)') .. ' — ' .. perm
end

local function copy(text, what)
  vim.fn.setreg('+', text)
  vim.fn.setreg('"', text)
  vim.notify(what .. L(' をコピーしました', ' copied'))
end

function M.client_config()
  return vim.json.encode({ mcpServers = { ordoch = { command = M.command(), args = {} } } })
end

function M.check(cb)
  vim.system({ M.command(), '--check' }, { text = true, env = { ORDOCH_VAULT = require('ordoch.nvim.store').vault } }, function(r)
    vim.schedule(function() cb(r.code == 0, vim.trim(r.stdout or '')) end)
  end)
end

--- ngrok を yurii-log の置き場に入れる（公式の配布物。パソコン全体には入れない）
function M.ngrok_path()
  for _, p in ipairs({ vim.fn.stdpath('data') .. '/ngrok/ngrok', vim.fn.expand('~/.local/bin/ngrok'), '/usr/local/bin/ngrok', '/usr/bin/ngrok' }) do
    if vim.fn.executable(p) == 1 then return p end
  end
end

local function install_ngrok(done)
  local arch = (uv.os_uname().machine or ''):match('aarch64') and 'arm64' or 'amd64'
  local dir = vim.fn.stdpath('data') .. '/ngrok'
  vim.fn.mkdir(dir, 'p')
  local tgz = dir .. '/ngrok.tgz'
  local url = 'https://bin.equinox.io/c/bNyj1mQVY4c/ngrok-v3-stable-linux-' .. arch .. '.tgz'
  vim.notify(L('ngrok を取ってきています…', 'Downloading ngrok…'))
  vim.system({ 'curl', '-fsSL', '-o', tgz, url }, {}, function(r)
    if r.code ~= 0 then
      vim.schedule(function() vim.notify(L('取ってこられませんでした（ネットにつながっていますか）', 'Download failed (are you online?)'), vim.log.levels.WARN); done() end)
      return
    end
    vim.system({ 'tar', '-xzf', tgz, '-C', dir }, {}, function(u)
      vim.schedule(function()
        os.remove(tgz)
        if u.code ~= 0 then vim.notify(L('展開できませんでした', 'Could not unpack'), vim.log.levels.WARN)
        else uv.fs_chmod(dir .. '/ngrok', 493); vim.notify(L('ngrok を入れました', 'ngrok installed')); M.start() end
        done()
      end)
    end)
  end)
end

function M.screen_items(reopen)
  local c = M.conf()
  local function mark(m) return c.mode == m and '● ' or '○ ' end
  local function pmark(p) return c.perm == p and '● ' or '○ ' end
  local items = {}
  local function add(it) items[#items + 1] = it; return #items end
  add({ text = L('MCP とは', 'What is MCP'),
    desc = L('MCP（Model Context Protocol）は、AI のアプリが外の道具を使うための決まりです。yurii-log の MCP を使うと、Claude などの AI に\n・「前に読書について書いたことを探して」\n・「この考えの流れ（リプライの連なり）を読んで、まとめて教えて」\n・「今話したことを日記に書いておいて」\nと頼めます。\n\nyurii-log の考え方は「Write yourself（書くのは自分）」です。AI は探す・読む・たどるのを手伝います。AI が勝手に書き換えたり、分類したり、タグを付けたりはしません。書くこと（日記への書き足し・タグ）は、下で許した時だけ、頼んだ時だけです。',
      'MCP (Model Context Protocol) lets AI apps use outside tools. With yurii-log\'s MCP you can ask an AI such as Claude to\n- "find what I wrote about reading"\n- "read this chain of replies and summarize it"\n- "put what we just discussed in my journal"\n\nyurii-log\'s idea is "Write yourself". The AI helps you search, read and follow links. It never rewrites, classifies or tags on its own. Writing happens only if you allow it below and ask for it.') })
  add({ text = mark('off') .. L('使わない', 'Off'),
    desc = L('AI はノートにつなげません。いつでもここで止められます。', 'No AI can connect. You can turn it off here any time.'),
    action = function() set_conf('mode', 'off'); M.stop(); reopen(2) end })
  add({ text = mark('local') .. L('このパソコンの AI アプリ（おすすめ）', 'AI apps on this computer (recommended)'),
    desc = L('Claude Desktop・Claude Code など、このパソコンで動く AI アプリからつなぎます。ネットには何も開きません。\nつなぎ方: 下の「設定をコピー」を選び、AI アプリの MCP の設定（Claude Desktop なら 設定 → 開発者 → 設定を編集 の claude_desktop_config.json）に貼って、AI アプリを開き直します。\nClaude Code なら「Claude Code 用のコマンドをコピー」を、端末に貼るだけです。',
      'Connect from AI apps running on this computer (Claude Desktop, Claude Code, ...). Nothing is opened to the internet.\nHow: choose "Copy config" below and paste it into the app\'s MCP settings (Claude Desktop: Settings → Developer → Edit config), then restart the app.\nFor Claude Code, copy the command and paste it in a terminal.'),
    action = function() set_conf('mode', 'local'); M.stop(); M.token(); reopen(3) end })
  add({ text = mark('remote') .. L('Web の AI からも（claude.ai など）', 'Web AI too (claude.ai, ...)'),
    desc = L('ブラウザの AI（claude.ai など）からもつなぎます。yurii-log が起動している間だけ、長い鍵の付いた入口を開きます。鍵を知らない人は入れません。\n外に出すには ngrok（無料のアカウントで使えるトンネル）が要ります。下でドメインと authtoken を入れてください（authtoken はこのパソコンの中に、本人だけが読めるファイルで置きます）。\nつなぎ方: 「Web 用の URL をコピー」を選び、claude.ai の 設定 → コネクタ → カスタムコネクタを追加 に貼ります。',
      'Also connect from browser AIs (claude.ai, ...). While yurii-log runs, an entry with a long secret key is opened. Nobody without the key can get in.\nTo reach the internet you need ngrok (free account). Enter your domain and authtoken below (stored on this computer in a file only you can read).\nHow: choose "Copy web URL" and add it in claude.ai under Settings → Connectors → Add custom connector.'),
    action = function() set_conf('mode', 'remote'); M.start(); vim.defer_fn(function() reopen(4) end, 1500) end })
  add({ text = L('AI に許すこと', 'What the AI may do'),
    desc = L('どこまで AI にさせるかです。いつでも変えられます。AI からは変えられません。', 'How far the AI may go. Change it any time. The AI cannot change it.') })
  add({ text = '  ' .. pmark('read') .. L('読むだけ（はじめ）', 'Read only (default)'),
    desc = L('探す・読む・グループを見る・つながりや連なりをたどる。ノートには何も書きません。', 'Search, read, list groups, follow links and reply chains. Nothing is written.'),
    action = function() set_conf('perm', 'read'); reopen(6) end })
  add({ text = '  ' .. pmark('journal') .. L('日記に書き足すまで', 'Journal'),
    desc = L('読むだけに加えて、頼んだ時に今日の日記の最後へ書き足す（journal）・ある文章へのリプライを日記に書く（reply）。前の文章は書き換えません。', 'Plus: when asked, append to today\'s journal (journal) or write a reply to some text in the journal (reply). Existing text is never rewritten.'),
    action = function() set_conf('perm', 'journal'); reopen(7) end })
  add({ text = '  ' .. pmark('organize') .. L('タグを付けるまで', 'Tags'),
    desc = L('日記に加えて、頼んだ時に文章を今あるグループに入れる（add_tag）。新しいグループは作りません。勝手には付けません。', 'Plus: when asked, put text into an existing group (add_tag). No new groups; never on its own.'),
    action = function() set_conf('perm', 'organize'); reopen(8) end })
  add({ text = L('設定をコピー（Claude Desktop など）', 'Copy config (Claude Desktop, ...)'),
    desc = M.client_config(),
    action = function() copy(M.client_config(), L('設定', 'Config')) end })
  add({ text = L('Claude Code 用のコマンドをコピー', 'Copy command for Claude Code'),
    desc = 'claude mcp add ordoch -- ' .. M.command(),
    action = function() copy('claude mcp add ordoch -- ' .. M.command(), L('コマンド', 'Command')) end })
  local st = M.state()
  add({ text = L('Web 用の URL をコピー', 'Copy web URL'), right = (st.public and st.public ~= vim.NIL) and L('開いています', 'open') or L('閉じています', 'closed'),
    desc = L('URL には鍵が入っています。人に見せないでください。漏れたら「鍵を作り直す」で古い URL を使えなくできます。', 'The URL contains the key. Keep it private. If it leaks, use "Renew key" to invalidate the old one.'),
    action = function()
      local s = M.state()
      if s.public and s.public ~= vim.NIL then copy(s.public, 'URL')
      else vim.notify(L('外への入口が開いていません。「Web の AI からも」を選び、入口の種類と手順は「設定マニュアル」を見てください。', 'The tunnel is not open. See the Setup manual for the tunnel type and steps.'), vim.log.levels.WARN) end
    end })
  local tun_i = add({ text = L('外への入口の種類', 'Tunnel type'), right = c.tunnel == 'ngrok' and 'ngrok' or 'Tailscale Funnel',
    desc = L('Web の AI を外から来させる入口です。Tailscale Funnel（おすすめ）は、公開の URL が変わらず、鍵（authtoken）を yurii-log に預けずに済みます。ngrok は無料アカウントのドメインと authtoken が要ります。←→ か Enter で切り替えます。手順は「設定マニュアル」に。',
      'How web AIs reach you. Tailscale Funnel (recommended) keeps a stable public URL and needs no token stored in yurii-log. ngrok needs a free account domain and authtoken. ←→ or Enter switches. Steps are in the Setup manual.'),
    action = function() set_conf('tunnel', c.tunnel == 'ngrok' and 'funnel' or 'ngrok'); M.start(); reopen(tun_i) end,
    rightkey = function() set_conf('tunnel', c.tunnel == 'ngrok' and 'funnel' or 'ngrok'); M.start(); reopen(tun_i) end,
    left = function() set_conf('tunnel', c.tunnel == 'ngrok' and 'funnel' or 'ngrok'); M.start(); reopen(tun_i) end })
  if c.tunnel ~= 'ngrok' then
    local ts = require('ordoch.tailscale')
    if not ts.available() then
      add({ text = L('Tailscale を入れる', 'Install Tailscale'), right = L('まだ入っていません', 'not installed'),
        desc = L('Tailscale の公式の配布物を、yurii-log の置き場に入れます。パソコン全体には入れず、sudo も要りません。yurii-log が起動している間だけ動かします。入れたあと「Tailscale にログイン」を選びます。',
          'Downloads the official Tailscale build into yurii-log\'s own folder. Not system-wide, no sudo. It only runs while yurii-log runs. Then choose "Sign in to Tailscale".'),
        action = function()
          vim.notify(L('Tailscale を取ってきています…', 'Downloading Tailscale…'))
          ts.install(function(ok, msg)
            vim.notify(ok and L('Tailscale を入れました。次は「Tailscale にログイン」', 'Tailscale installed. Next: sign in') or tostring(msg), ok and vim.log.levels.INFO or vim.log.levels.WARN)
            reopen()
          end)
        end })
    else
      local stt = ts.status()
      add({ text = L('Tailscale にログイン', 'Sign in to Tailscale'), right = stt.ok and L('ログイン済み', 'signed in') or L('まだ', 'not yet'),
        desc = L('ブラウザが開くので、Tailscale にログインして許可します（アカウントは無料。1回だけ）。終わると、ここに戻ります。', 'A browser opens; sign in to Tailscale and approve (free account, once). You come back here when done.'),
        action = function()
          vim.notify(L('ブラウザでログインしてください（開かなければ、出てくる URL を開く）', 'Sign in in the browser (open the URL if it does not open)'))
          ts.login(function(url) pcall(vim.ui.open, url); vim.notify(url) end, function(ok)
            vim.notify(ok and L('ログインしました。「Web の AI からも」を選んでください', 'Signed in. Now choose "Web AI too"') or L('ログインできませんでした', 'Sign-in did not finish'), ok and vim.log.levels.INFO or vim.log.levels.WARN)
            M.start(); reopen()
          end)
        end })
    end
  end
  if c.tunnel == 'ngrok' then
  if not M.ngrok_path() then
    add({ text = L('ngrok を入れる', 'Install ngrok'), right = L('まだ入っていません', 'not installed'),
      desc = L('ngrok の公式の配布物を、yurii-log の置き場に入れます。パソコン全体には入れません。入れたあと、ドメインと authtoken を入れると外への入口が開きます。', 'Downloads the official ngrok build into yurii-log\'s own folder (not system-wide). After that, enter your domain and authtoken to open the entry.'),
      action = function() install_ngrok(function() reopen() end) end })
  end
  add({ text = L('ngrok のドメイン', 'ngrok domain'), right = c.domain ~= '' and c.domain or L('未設定', 'not set'),
    desc = L('ngrok のダッシュボード（dashboard.ngrok.com）の Domains にある、自分のドメイン（例 xxxx.ngrok-free.app）。', 'Your domain from the ngrok dashboard (Domains), e.g. xxxx.ngrok-free.app.'),
    action = function()
      vim.ui.input({ prompt = 'ngrok domain: ', default = c.domain }, function(v)
        if v then set_conf('domain', vim.trim(v)); M.start() end
        reopen(tun_i + 1)
      end)
    end })
  add({ text = L('ngrok の authtoken', 'ngrok authtoken'), right = vim.fn.filereadable(secret_file('mcp-ngrok-token')) == 1 and L('入っています', 'set') or L('未設定', 'not set'),
    desc = L('ngrok のダッシュボードの Your Authtoken。このパソコンの中の、本人だけが読めるファイルに置きます。画面や記録には出しません。', 'From the ngrok dashboard (Your Authtoken). Stored in a file only you can read; never shown or logged.'),
    action = function()
      vim.ui.input({ prompt = 'ngrok authtoken: ' }, function(v)
        if v and vim.trim(v) ~= '' then write_secret('mcp-ngrok-token', vim.trim(v)); M.start() end
        vim.cmd('redraw')
        reopen(tun_i + 2)
      end)
    end })
  end
  add({ text = L('接続を確かめる', 'Test the connection'),
    desc = L('yurii-log の MCP を1回起動して、マニュアルを読み、グループの一覧を取れるかを確かめます。AI アプリの側でつながったかは、AI に「yurii-log の read_manual を読んで」と頼むと分かります。', 'Starts yurii-log\'s MCP once and checks it can read the manual and list groups. To check the AI side, ask the AI to "read yurii-log\'s read_manual".'),
    action = function()
      M.check(function(ok, out)
        vim.notify(ok and (L('つながりました（道具 ', 'Connected (') .. (out:match('OK (%d+)') or '?') .. L(' 個）', ' tools)')) or L('つながりませんでした: ', 'Failed: ') .. out, ok and vim.log.levels.INFO or vim.log.levels.WARN)
      end)
    end })
  add({ text = L('鍵を作り直す', 'Renew key'),
    desc = L('今までの URL・鍵を使えなくします。Web の AI には新しい URL を入れ直してください。', 'Invalidates the old URL and key. Re-add the new URL in your web AI.'),
    action = function() M.token(true); M.start(); vim.notify(L('鍵を作り直しました', 'Key renewed')) end })
  items[#items + 1] = require('ordoch.nvim.manual').item('mcp-web')
  items[#items + 1] = require('ordoch.nvim.manual').item('mcp-local')
  items[#items + 1] = require('ordoch.nvim.manual').item('mcp-always')
  return items
end

local _ = api
return M
