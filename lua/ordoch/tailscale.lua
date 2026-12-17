-- Tailscale を ylog の置き場に入れて、sudo なし・常駐なしで使う（2026-12-15）。
--   ・公式の配布物（pkgs.tailscale.com の tgz）を ~/.local/share/ordoch/tailscale/ に入れる。パソコン全体には入れない
--   ・tailscaled は「ユーザー空間モード」（--tun=userspace-networking）で、ylog の MCP が動いている間だけ動かす
--   ・ログインはブラウザで1回（URL を開く）。Funnel の許可が足りなければ、その案内の URL が出る
--   ・パソコンにすでに tailscale があれば、それをそのまま使う（こちらは何も入れない）
local uv = vim.uv
local M = {}

local function dir() return vim.fn.stdpath('data') .. '/tailscale' end
function M.dir() return dir() end
function M.socket() return dir() .. '/tailscaled.sock' end

--- ylog が入れた tailscale（無ければ nil）
function M.own()
  local t, d = dir() .. '/tailscale', dir() .. '/tailscaled'
  if vim.fn.executable(t) == 1 and vim.fn.executable(d) == 1 then return t, d end
end

--- パソコンに元からある tailscale
function M.system()
  local e = vim.fn.exepath('tailscale')
  return e ~= '' and e or nil
end

--- 使う tailscale のコマンド（先頭の部分）。{ exe, '--socket=…' } か、元からのものなら { exe }
function M.cmd()
  local own = M.own()
  if own then return { own, '--socket=' .. M.socket() }, true end
  local sys = M.system()
  if sys then return { sys }, false end
end

function M.available() return M.cmd() ~= nil end

local function run(args, opts, on_exit)
  local base = M.cmd()
  if not base then return nil end
  local cmd = vim.list_extend(vim.deepcopy(base), args)
  return vim.system(cmd, vim.tbl_extend('force', { text = true }, opts or {}), on_exit)
end

--- tailscaled（ylog が入れた方）を動かす。動かしたプロセスを返す（止める時は :kill(15)）
function M.start_daemon()
  local _, d = M.own()
  if not d then return nil end
  vim.fn.mkdir(dir() .. '/state', 'p')
  return vim.system({ d, '--tun=userspace-networking', '--state=' .. dir() .. '/state/tailscaled.state',
    '--socket=' .. M.socket() }, { stdout = false, stderr = false })
end

--- ログイン済みか。{ ok = bool, dns = 'マシン名.tailnet.ts.net' }
function M.status()
  local p = run({ 'status', '--json' })
  if not p then return { ok = false } end
  local r = p:wait(8000)
  local okj, j = pcall(vim.json.decode, r.stdout or '')
  if not okj or type(j) ~= 'table' then return { ok = false } end
  local dns = j.Self and j.Self.DNSName and (j.Self.DNSName:gsub('%.$', '')) or nil
  return { ok = j.BackendState == 'Running', dns = dns, state = j.BackendState }
end

--- 入れる（公式の配布物）。done(ok, message)
function M.install(done)
  if require('ordoch.nvim.platform').name ~= 'linux' then
    return done(false, 'macOS・Windows では、Tailscale のアプリを入れてください（https://tailscale.com/download）。または ngrok を使えます')
  end
  local machine = uv.os_uname().machine or ''
  local arch = machine:match('aarch64') and 'arm64' or 'amd64'
  vim.fn.mkdir(dir(), 'p')
  vim.system({ 'curl', '-fsSL', 'https://pkgs.tailscale.com/stable/?mode=json' }, { text = true }, function(r)
    local okj, j = pcall(vim.json.decode, r.stdout or '')
    local name = okj and type(j) == 'table' and j.Tarballs and j.Tarballs[arch]
    if r.code ~= 0 or not name then
      return vim.schedule(function() done(false, 'ダウンロード先が分かりませんでした（ネットにつながっていますか）') end)
    end
    local tgz = dir() .. '/tailscale.tgz'
    vim.system({ 'curl', '-fsSL', '-o', tgz, 'https://pkgs.tailscale.com/stable/' .. name }, {}, function(d)
      if d.code ~= 0 then return vim.schedule(function() done(false, '取ってこられませんでした') end) end
      vim.system({ 'tar', '-xzf', tgz, '-C', dir(), '--strip-components=1', '--wildcards', '*/tailscale', '*/tailscaled' }, {}, function(u)
        vim.schedule(function()
          os.remove(tgz)
          if u.code ~= 0 then return done(false, '展開できませんでした') end
          uv.fs_chmod(dir() .. '/tailscale', 493)
          uv.fs_chmod(dir() .. '/tailscaled', 493)
          done(true)
        end)
      end)
    end)
  end)
end

--- ログイン（ブラウザで1回）。URL が出たら onurl(url)。終わったら done(ok)。画面は止めない
function M.login(onurl, done)
  local daemon = M.own() and M.start_daemon() or nil
  local out = ''
  local function finish()
    local st = M.status()
    if daemon then pcall(function() daemon:kill(15) end) end
    done(st.ok)
  end
  vim.defer_fn(function()
    local p = run({ 'up', '--timeout=300s' }, {
      stdout = function(_, data) if data then out = out .. data end end,
      stderr = function(_, data)
        if not data then return end
        out = out .. data
        local url = out:match('(https://login%.tailscale%.com/a/%S+)')
        if url then vim.schedule(function() onurl(url) end) end
      end,
    }, function() vim.schedule(finish) end)
    if not p then done(false) end
  end, 1500) -- tailscaled の起動を少し待つ
end

return M
