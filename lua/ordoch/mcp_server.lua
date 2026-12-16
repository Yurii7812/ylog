-- ylog の MCP サーバー（bin/ylog-mcp が nvim --headless -l で動かす）。中身は core/mcp.lua。
--
--   ylog-mcp            標準入出力（stdio）。Claude Desktop・Claude Code など、このパソコンの AI アプリが自分で起動する
--   ylog-mcp --http     http://127.0.0.1:<port>/mcp/<鍵>（このパソコンの中だけ）。ylog が起動している間だけ動かす
--                         ngrok の設定（ドメインと authtoken）があれば https://<ドメイン>/mcp/<鍵> でも（Web の AI 用）
--   ylog-mcp --check    自分で自分に1回つないで確かめる（設定画面の「接続を確かめる」）
-- 鍵なし・認証なしで外に出すことはしない。鍵が URL に入るので、記録（ログ）は書かない。
local root = vim.env.ORDOCH_ROOT or vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path

local Mcp = require('ordoch.core.mcp')
local fs = require('ordoch.nvim.fs')
local settings = require('ordoch.nvim.settings')
local uv = vim.uv

local args = {}
for _, a in ipairs(_G.arg or {}) do args[a] = true end

local function conf()
  settings.load()
  local c = settings.get('mcp')
  if type(c) ~= 'table' then c = {} end
  return c
end

local function vault()
  local v = vim.env.ORDOCH_VAULT
  if not v or v == '' then v = settings.load().vault end
  return vim.fs.normalize(vim.fn.expand(v))
end

local state_file = vim.fn.stdpath('state') .. '/mcp.json'
local function save_state(st)
  vim.fn.mkdir(vim.fn.stdpath('state'), 'p')
  local f = io.open(state_file, 'w')
  if f then f:write(vim.json.encode(st)); f:close() end
end

-- 操作の履歴（1行1件の JSON。本文は載せず、道具名・接続先・結果・対象だけ）
local hist_file = vim.fn.stdpath('state') .. '/mcp-history.jsonl'
function M_log(e)
  vim.fn.mkdir(vim.fn.stdpath('state'), 'p')
  local a = e.args or {}
  local f = io.open(hist_file, 'a')
  if f then
    f:write(vim.json.encode({ time = os.date('%Y-%m-%d %H:%M:%S'), tool = e.tool, origin = e.origin, result = e.result,
      target = a.file and (a.file .. (a.heading and ('#' .. a.heading) or '')) or a.group or a.query, note = e.note }), '\n')
    f:close()
  end
end

-- 都度確認: 質問のファイルを置いて、ylog（画面の側）の答えを待つ（60 秒で「許さない」）
function M_ask(name, a, origin)
  local dir = vim.fn.stdpath('state') .. '/mcp-ask'
  vim.fn.mkdir(dir, 'p')
  local id = tostring(os.time()) .. '-' .. tostring(uv.hrtime() % 100000)
  local q, ans = dir .. '/' .. id .. '.q', dir .. '/' .. id .. '.a'
  local f = io.open(q, 'w')
  if not f then return false end
  f:write(vim.json.encode({ tool = name, origin = origin, file = a.file, heading = a.heading, text = a.text and a.text:sub(1, 200) or nil, query = a.query, group = a.group }))
  f:close()
  local ok = false
  vim.wait(60000, function()
    local r = io.open(ans, 'r')
    if r then ok = vim.trim(r:read('*a') or '') == 'yes'; r:close(); return true end
  end, 200)
  os.remove(q); os.remove(ans)
  return ok
end

local mem_fs = setmetatable({
  write = function(path, lines) fs.write(path, lines) end,
}, { __index = fs })

local srv = Mcp.new({
  fs = mem_fs,
  vault = vault(),
  hash = function(s) return vim.fn.sha256(s) end,
  today = function() return os.date('%Y-%m-%d') end,
  -- 権限は呼び出しのたびに設定から読み直す（利用者が変えたらすぐ効く。AI から変える道はない）
  policy = function() return Mcp.policy_from(conf()) end,
  -- カスタム指示だけは、利用者に頼まれた AI が変えられる（権限などの設定は変えられない）
  set_custom = function(text)
    local c = vim.deepcopy(conf())
    c.detail = type(c.detail) == 'table' and c.detail or {}
    c.detail.custom = text
    settings.set('mcp', c)
  end,
  log = function(e) M_log(e) end,
  ask = function(name, a, origin) return M_ask(name, a, origin) end,
  version = '1',
  empty = vim.empty_dict,
})

local function handle(body, client, origin)
  srv.origin = origin or 'local'
  local ok, msg = pcall(vim.json.decode, body, { luanil = { object = true, array = true } })
  if not ok then return vim.json.encode({ jsonrpc = '2.0', id = vim.NIL, error = { code = -32700, message = 'parse error' } }) end
  local out
  if vim.islist(msg) and #msg > 0 then
    out = {}
    for _, m in ipairs(msg) do
      local r = srv:rpc(m, client)
      if r then out[#out + 1] = r end
    end
    if #out == 0 then out = nil end
  else
    out = srv:rpc(msg, client)
  end
  if not out then return nil end
  return vim.json.encode(out)
end

---------------------------------------------------------------------------
-- stdio
---------------------------------------------------------------------------
local function run_stdio()
  while true do
    local line = io.read('*l')
    if not line then break end
    if line:match('%S') then
      local ok, res = pcall(handle, line, 'stdio', 'local')
      if ok and res then
        io.write(res, '\n')
        io.flush()
      end
    end
  end
end

---------------------------------------------------------------------------
-- HTTP（このパソコンの中だけで待つ。鍵の無い呼び出しは 404）
---------------------------------------------------------------------------
local function token()
  local p = vim.fn.stdpath('config') .. '/mcp-token'
  local f = io.open(p, 'r')
  if f then
    local t = vim.trim(f:read('*a') or '')
    f:close()
    if #t >= 32 then return t end
  end
  return nil
end

local ALLOWED_ORIGINS = { ['https://claude.ai'] = true, ['https://chatgpt.com'] = true, ['https://chat.openai.com'] = true }

local function const_eq(a, b)
  if #a ~= #b then return false end
  local r = 0
  for i = 1, #a do r = bit.bor(r, bit.bxor(a:byte(i), b:byte(i))) end
  return r == 0
end

local function run_http()
  local tok = token()
  if not tok then io.stderr:write('ylog-mcp: 鍵がありません（ylog の gh → MCP で作ります）\n'); os.exit(1) end
  local c = conf()
  local port = tonumber(c.port) or 47830
  local server = uv.new_tcp()
  local okb, berr = server:bind('127.0.0.1', port)
  if not okb then io.stderr:write('ylog-mcp: ポート ' .. port .. ' が使えません: ' .. tostring(berr) .. '\n'); os.exit(1) end
  local st = { ['local'] = 'http://127.0.0.1:' .. port .. '/mcp/' .. tok, public = vim.NIL, error = vim.NIL, pid = uv.os_getpid() }
  save_state(st)
  server:listen(64, function()
    local client = uv.new_tcp()
    server:accept(client)
    local buf = ''
    client:read_start(function(err, chunk)
      if err or not chunk then client:close(); return end
      buf = buf .. chunk
      local head_end = buf:find('\r\n\r\n', 1, true)
      if not head_end then
        if #buf > 65536 then client:close() end
        return
      end
      local head = buf:sub(1, head_end - 1)
      local len = tonumber(head:lower():match('\ncontent%-length:%s*(%d+)')) or 0
      if len > 8 * 1024 * 1024 then client:close(); return end
      if #buf < head_end + 3 + len then return end
      client:read_stop()
      local body = buf:sub(head_end + 4, head_end + 3 + len)
      local method, path = head:match('^(%u+)%s+(%S+)')
      local lower = head:lower()
      local auth = head:match('\n[Aa]uthorization:%s*([^\r\n]+)') or ''
      local origin = head:match('\n[Oo]rigin:%s*([^\r\n]+)')
      local session = lower:match('\nmcp%-session%-id:%s*([^\r\n]+)')
      path = (path or ''):gsub('%?.*$', '')
      local good = const_eq(path, '/mcp/' .. tok) or (path == '/mcp' and const_eq(auth, 'Bearer ' .. tok))
      if origin and not ALLOWED_ORIGINS[origin] then good = false end
      local function send(code, text, ctype)
        local reason = ({ [200] = 'OK', [202] = 'Accepted', [400] = 'Bad Request', [404] = 'Not Found', [405] = 'Method Not Allowed' })[code] or 'OK'
        text = text or ''
        client:write(table.concat({ 'HTTP/1.1 ' .. code .. ' ' .. reason, 'Content-Type: ' .. (ctype or 'application/json'),
          'Content-Length: ' .. #text, 'Connection: close', '', text }, '\r\n'), function() client:close() end)
      end
      if not good then return send(404) end
      if method ~= 'POST' then return send(method == 'DELETE' and 200 or 405) end
      vim.schedule(function()
        local host = (head:match('\n[Hh]ost:%s*([^\r\n]+)') or ''):lower()
        local from = (host:match('^127%.0%.0%.1') or host:match('^localhost')) and 'local' or 'remote'
        local ok, res = pcall(handle, body, session or 'http', from)
        if not ok then return send(400) end
        if not res then return send(202) end
        send(200, res)
      end)
    end)
  end)
  -- ngrok（利用者の設定があるときだけ。authtoken は 600 のファイルから環境変数で渡す。コマンドラインには載せない）
  local ng
  local tunnel = c.tunnel or ((c.domain and c.domain ~= '') and 'ngrok' or 'funnel')
  if c.mode == 'remote' and tunnel == 'ngrok' and c.domain and c.domain ~= '' then
    local f = io.open(vim.fn.stdpath('config') .. '/mcp-ngrok-token', 'r')
    local at = f and vim.trim(f:read('*a') or '') or ''
    if f then f:close() end
    local exe
    for _, p in ipairs({ vim.fn.stdpath('data') .. '/ngrok/ngrok', vim.fn.expand('~/.local/bin/ngrok'), '/usr/local/bin/ngrok', '/usr/bin/ngrok' }) do
      if vim.fn.executable(p) == 1 then exe = p; break end
    end
    if not exe then st.error = 'ngrok がありません'
    elseif at == '' then st.error = 'ngrok の authtoken がありません'
    else
      local domain = c.domain:gsub('^https://', ''):gsub('/$', '')
      local env = vim.fn.environ()
      env.NGROK_AUTHTOKEN = at
      ng = vim.system({ exe, 'http', 'http://127.0.0.1:' .. port, '--url=https://' .. domain, '--log=stdout', '--log-format=json' },
        { env = env, clear_env = true, stdout = function(_, data)
          for line in (data or ''):gmatch('[^\n]+') do
            local okj, j = pcall(vim.json.decode, line)
            if okj and type(j) == 'table' then
              if j.msg == 'started tunnel' and j.url then
                st.public = j.url:gsub('/$', '') .. '/mcp/' .. tok
                st.error = vim.NIL
                vim.schedule(function() save_state(st) end)
              elseif j.err and j.err ~= '<nil>' then
                st.error = tostring(j.err):match('[^\n]*'):sub(1, 200)
                vim.schedule(function() save_state(st) end)
              end
            end
          end
        end }, function()
          st.public = vim.NIL
          st.error = st.error ~= vim.NIL and st.error or 'ngrok が止まりました'
          vim.schedule(function() save_state(st) end)
        end)
    end
    save_state(st)
  end
  -- Tailscale Funnel（ylog が起動している間だけ、foreground で動かす。止めれば入口も閉じる）
  local ts_daemon
  if c.mode == 'remote' and tunnel == 'funnel' then
    local ts = require('ordoch.tailscale')
    local base, own = ts.cmd()
    if not base then
      st.error = 'Tailscale がありません（gh → MCP →「Tailscale を入れる」）'
    else
      if own then ts_daemon = ts.start_daemon(); vim.wait(1500) end
      local stt = ts.status()
      if not stt.ok then
        st.error = 'Tailscale にログインしていません（gh → MCP →「Tailscale にログイン」）'
      else
        local out = ''
        local cmd = vim.list_extend(vim.deepcopy(base), { 'funnel', tostring(port) })
        ng = vim.system(cmd, { text = true,
          stdout = function(_, data)
            if not data then return end
            out = out .. data
            local url = out:match('(https://login%.tailscale%.com/%S+)')
            if url and st.public == vim.NIL then
              st.error = 'Funnel の許可が要ります。この URL を開いてください: ' .. url
              vim.schedule(function() save_state(st) end)
            end
          end,
          stderr = function(_, data)
            if data and data:match('%S') and st.public == vim.NIL then
              st.error = vim.trim(data):match('[^\n]*'):sub(1, 200)
              vim.schedule(function() save_state(st) end)
            end
          end }, function()
            st.public = vim.NIL
            st.error = st.error ~= vim.NIL and st.error or 'Funnel が止まりました'
            vim.schedule(function() save_state(st) end)
          end)
        if stt.dns then
          st.public = 'https://' .. stt.dns .. '/mcp/' .. tok
          st.error = vim.NIL
        end
      end
    end
    save_state(st)
  end
  -- 止められた（ylog が作り直す時の SIGTERM）時も、ngrok などの入口を一緒に閉じる。
  -- 閉じないと、取り残された ngrok がドメインを持ったままで、次の ngrok が「already online」で開けない
  local stopping = false
  for _, sig in ipairs({ 'sigterm', 'sigint', 'sighup' }) do
    local h = uv.new_signal()
    h:start(sig, function() stopping = true end)
  end
  -- 親（ylog）がいなくなったら止まる
  local parent = tonumber(vim.env.ORDOCH_PARENT or '')
  while not stopping do
    vim.wait(200)
    if parent and uv.kill(parent, 0) ~= 0 then break end
  end
  if ng then pcall(function() ng:kill(15); ng:wait(2000) end) end
  if ts_daemon then pcall(function() ts_daemon:kill(15) end) end
  os.remove(state_file)
  os.exit(0)
end

---------------------------------------------------------------------------
-- 確かめる（stdio の中身を、この場で1回呼ぶ）
---------------------------------------------------------------------------
local function run_check()
  local r1 = srv:rpc({ jsonrpc = '2.0', id = 1, method = 'initialize', params = {} }, 'check')
  local r2 = srv:rpc({ jsonrpc = '2.0', id = 2, method = 'tools/list' }, 'check')
  local r3 = srv:rpc({ jsonrpc = '2.0', id = 3, method = 'tools/call', params = { name = 'read_manual', arguments = {} } }, 'check')
  local r4 = srv:rpc({ jsonrpc = '2.0', id = 4, method = 'tools/call', params = { name = 'groups', arguments = {} } }, 'check')
  local ok = r1 and r1.result and r2 and #r2.result.tools > 0 and r3 and not r3.result.isError and r4 and not r4.result.isError
  io.write(ok and ('OK ' .. #r2.result.tools .. ' ' .. vault() .. '\n') or 'NG\n')
  os.exit(ok and 0 or 1)
end

if args['--check'] then run_check()
elseif args['--http'] then run_http()
else run_stdio() end
