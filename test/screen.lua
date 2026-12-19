-- 画面の試験の小道具。
-- 裏の Neovim（--headless）の中に端末を開き、その中で本物の bin/ordoch を動かす。
-- 端末に映った文字（仮想の線・隠した行・カーソルの位置を含む）を読んで確かめる。
-- vault や設定はすべて一時フォルダ（TMPDIR）に作る。本物の ~/notes には触らない。
local M = {}

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
M.root = root

--- 試験で使う Neovim（入れ直す前の ~/.local/share/tsuzuri にあるものも探す）
function M.nvim()
  if vim.env.ORDOCH_NVIM then return vim.env.ORDOCH_NVIM end
  for _, d in ipairs({ 'ordoch', 'tsuzuri' }) do
    local p = vim.fn.expand('~/.local/share/' .. d .. '/nvim/v0.12.7/bin/nvim')
    if vim.fn.executable(p) == 1 then return p end
  end
  return 'nvim'
end

function M.tmpdir()
  local base = vim.env.TMPDIR or '/tmp'
  local d = vim.fn.tempname()
  -- 前の試験の残り（途中で止まった時など）と混ざらないよう、プロセスの番号も付けて、あれば空にする
  d = base .. '/ordoch-test-' .. vim.uv.os_getpid() .. '-' .. vim.fn.fnamemodify(d, ':t'):gsub('[^%w]', '')
  vim.fn.delete(d, 'rf')
  vim.fn.mkdir(d, 'p')
  return d
end

--- 起動する。opts.cols, opts.rows, opts.vault, opts.files = { [名前] = 行の配列 }, opts.args
function M.start(opts)
  opts = opts or {}
  local home = opts.home or M.tmpdir()
  local vault = opts.vault or (home .. '/vault')
  vim.fn.mkdir(vault, 'p')
  for name, lines in pairs(opts.files or {}) do
    vim.fn.writefile(lines, vault .. '/' .. name)
  end
  -- 設定: 試験では起動画面・チュートリアルを飛ばして今日の日記から（opts.settings で変えられる）
  local conf = vim.tbl_extend('force', { welcome_done = true, tutorial_done = true, gs_start = 'input' }, opts.settings or {})
  if not opts.no_settings and not opts.keep_settings then
    vim.fn.mkdir(home .. '/config/ordoch', 'p')
    vim.fn.writefile({ vim.json.encode(conf) }, home .. '/config/ordoch/settings.json')
  end
  -- 裏の Neovim は 80x24 固定なので、決まった大きさの浮かぶ窓の中に端末を作る
  local cols, rows = opts.cols or 60, opts.rows or 16
  local tbuf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_open_win(tbuf, true, { relative = 'editor', row = 0, col = 0, width = cols, height = rows })
  local cmd = { root .. '/bin/ordoch' }
  for _, a in ipairs(opts.args or {}) do cmd[#cmd + 1] = a end
  local env = {
      ORDOCH_VAULT = vault,
      HOME = home, -- 本物の ~/tsuzuri-notes などを見ないように
      XDG_CONFIG_HOME = home .. '/config',
      XDG_DATA_HOME = home .. '/data',
      XDG_STATE_HOME = home .. '/state',
      XDG_CACHE_HOME = home .. '/cache',
      ORDOCH_NVIM = M.nvim(),
      TERM = 'xterm-256color',
      ORDOCH_IMAGES = opts.images or '0', -- 画像を描くかは試験ごとに決める（走らせている端末に左右されない）
      -- 本物の Konsole（試験を動かしている端末）に触らないように
      KONSOLE_DBUS_SERVICE = '', KONSOLE_DBUS_SESSION = '', KONSOLE_DBUS_WINDOW = '',
  }
  if opts.no_vault_env then env.ORDOCH_VAULT = nil end
  env.ORDOCH_NO_CLIPBOARD_TOOLS = '1' -- 本物のクリップボード（wl-paste など）を読まない
  env.ORDOCH_NO_IME = '1' -- 本物の入力方式（fcitx5 など）を切り替えない
  for k, v in pairs(opts.env or {}) do env[k] = v end
  local job = vim.fn.jobstart(cmd, { term = true, env = env })
  local s = { job = job, buf = tbuf, vault = vault, home = home, rows = rows, cols = cols }
  setmetatable(s, { __index = M })
  s:wait_for(function(scr) return scr:match('%S') end, 'ylog が起動しない')
  vim.wait(300)
  return s
end

--- 端末の今の画面（文字列の配列。行末の空白は消える）
function M:screen()
  local n = vim.api.nvim_buf_line_count(self.buf)
  local first = math.max(n - self.rows, 0)
  return vim.api.nvim_buf_get_lines(self.buf, first, n, false)
end

function M:text()
  return table.concat(self:screen(), '\n')
end

function M:wait_for(pred, what, ms)
  local ok = vim.wait(ms or 5000, function() return pred(self:text()) and true or false end, 30)
  if not ok then
    error((what or '待ち時間切れ') .. '\n--- 画面 ---\n' .. self:text())
  end
end

--- キーを送る（Neovim の書き方 <Esc> <C-k> などが使える）
-- 矢印キーなどは、端末が本当に送る信号にする（Neovim の内部の文字を送ると別のキーとして働いてしまう）
local TERM_KEYS = { ['<Down>'] = '\27[B', ['<Up>'] = '\27[A', ['<Right>'] = '\27[C', ['<Left>'] = '\27[D',
  ['<Space>'] = ' ', ['<BS>'] = '\127', ['<Tab>'] = '\t', ['<S-Tab>'] = '\27[Z',
  ['<PageUp>'] = '\27[5~', ['<PageDown>'] = '\27[6~' }

function M:keys(k, wait)
  -- <...> の部分だけを変換する（日本語などの文字は そのまま送る。内部の形に変えると壊れる）
  local out = k:gsub('<[^<>]+>', function(tok)
    if TERM_KEYS[tok] then return TERM_KEYS[tok] end
    return vim.api.nvim_replace_termcodes(tok, true, false, true)
  end)
  vim.fn.chansend(self.job, out)
  vim.wait(wait or 250)
end

--- 文字をそのまま送る（日本語の入力と同じく、確定した文字が届く）
function M:type(s, wait)
  vim.fn.chansend(self.job, s)
  vim.wait(wait or 250)
end

function M:file(name)
  return vim.fn.readfile(self.vault .. '/' .. name)
end

function M:files()
  local out = {}
  for name in vim.fs.dir(self.vault) do
    if name:match('%.md$') then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

--- 中の Neovim で Lua の式を評価して、結果（文字列）を返す
function M:eval(expr)
  local out = self.home .. '/eval.txt'
  vim.fn.delete(out)
  local cmd = string.format(
    [[<Esc>:lua vim.fn.writefile({ vim.inspect(%s) }, %q)<CR>]], expr, out)
  self:keys(cmd, 50)
  vim.wait(3000, function() return vim.fn.filereadable(out) == 1 end, 20)
  local r = vim.fn.filereadable(out) == 1 and table.concat(vim.fn.readfile(out), '\n') or nil
  return r
end

--- eval と同じだが、先に Esc を押さない（go の選択を壊さずに調べたい時）
function M:peek(expr)
  local out = self.home .. '/eval.txt'
  vim.fn.delete(out)
  self:keys(string.format([[:lua vim.fn.writefile({ vim.inspect(%s) }, %q)<CR>]], expr, out), 50)
  vim.wait(3000, function() return vim.fn.filereadable(out) == 1 end, 20)
  return vim.fn.filereadable(out) == 1 and table.concat(vim.fn.readfile(out), '\n') or nil
end

--- 終わる。keep なら置き場を残す（起動し直す試験のため）
function M:stop(keep)
  pcall(vim.fn.chansend, self.job, vim.api.nvim_replace_termcodes('<Esc>:qa<CR>', true, false, true))
  vim.wait(2000, function() return vim.fn.jobwait({ self.job }, 0)[1] ~= -1 end)
  pcall(vim.fn.jobstop, self.job)
  if not keep then vim.fn.delete(self.home, 'rf') end
end

return M
