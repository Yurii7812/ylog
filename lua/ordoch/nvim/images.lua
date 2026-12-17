-- 画像を本文の中に出す（2026-12-15 利用者の要望「画像がそのまま見えるように」）。
--
--   ・ファイルの形は旧 the-note と同じ <img src="attachments/…" width="50%">（![](…) も読める）。
--   ・画面では、その行は「アイコン ファイル名」。すぐ下に画像の高さぶんの空いた行を取り、そこに画像を描く。
--   ・描き方は kitty の画像の決まり（Konsole・kitty・WezTerm・Ghostty が対応）。端末に直接送る（nvim_ui_send）。
--     画面が動くたびに、全部消して描き直す。窓からはみ出す画像は描かない（空いた行だけ）。
--   ・対応しない端末では、アイコンとファイル名だけ。Enter で外のアプリで開く。
--   ・送る前に、ImageMagick で横 1000 px 以下の PNG にして vault の管理フォルダの cache に置く（大きな写真でも軽く）。
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api
local uv = vim.uv
local NS = api.nvim_create_namespace('ordoch.images')
M.ns = NS

-- 文字1つの横 ÷ 縦（ふつうの等幅の字はおよそ 1:2）
M.cell_ratio = 0.5
M.default_width = 0.5

-- 端末の1字の大きさ（ピクセル）から、横 ÷ 縦 を知る。画面を描く側（親のプロセス）の端末に聞く
local function measure_cell()
  local ok, ffi = pcall(require, 'ffi')
  if not ok then return end
  pcall(ffi.cdef, [[
    struct ordoch_winsize { unsigned short row, col, xpixel, ypixel; };
    int open(const char *path, int flags); int close(int fd); int ioctl(int fd, unsigned long req, ...);
  ]])
  for _, path in ipairs({ uv.fs_readlink('/proc/' .. uv.os_getppid() .. '/fd/1'), '/dev/tty' }) do
    if path and path:match('^/dev/') then
      local fd = ffi.C.open(path, 0)
      if fd >= 0 then
        local ws = ffi.new('struct ordoch_winsize')
        local r = ffi.C.ioctl(fd, 0x5413, ws) -- TIOCGWINSZ
        ffi.C.close(fd)
        if r == 0 and ws.xpixel > 0 and ws.ypixel > 0 and ws.col > 0 and ws.row > 0 then
          M.cell_ratio = (ws.xpixel / ws.col) / (ws.ypixel / ws.row)
          return
        end
      end
    end
  end
end

function M.supported()
  if vim.env.ORDOCH_IMAGES then return vim.env.ORDOCH_IMAGES ~= '0' end
  if #api.nvim_list_uis() == 0 then return false end
  local e = vim.env
  return (e.KONSOLE_VERSION or e.KITTY_WINDOW_ID or e.WEZTERM_PANE or e.GHOSTTY_RESOURCES_DIR
    or (e.TERM or ''):find('kitty') or e.TERM_PROGRAM == 'WezTerm' or e.TERM_PROGRAM == 'ghostty') and true or false
end

local function store() return require('ordoch.nvim.store') end

--- 画像のファイルの場所（vault からの相対・絶対・~）
function M.path_of(src)
  if src:match('^https?:') then return nil end
  src = src:gsub('%%20', ' ')
  if src:sub(1, 1) == '/' then return src end
  if src:sub(1, 1) == '~' then return vim.fs.normalize(src) end
  return store().path(src)
end

-- PNG の大きさ（ファイルの頭から読む）
local function png_size(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local h = f:read(24)
  f:close()
  if not h or #h < 24 or h:sub(2, 4) ~= 'PNG' then return nil end
  local function be(i) local a, b, c, d = h:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
  return be(17), be(21)
end

-- 送る PNG を用意する。{ png, w, h } か nil。結果は覚えておく
local cache = {}
function M.prepare(path)
  local st = uv.fs_stat(path)
  if not st then return nil end
  local key = path .. ':' .. st.mtime.sec .. ':' .. st.size
  if cache[key] ~= nil then return cache[key] or nil end
  local out
  if vim.fn.executable('magick') == 1 or vim.fn.executable('convert') == 1 then
    local dir = store().meta_dir() .. '/cache'
    vim.fn.mkdir(dir, 'p')
    local png = dir .. '/img-' .. vim.fn.sha256(key):sub(1, 16) .. '.png'
    if not uv.fs_stat(png) then
      local cmd = vim.fn.executable('magick') == 1 and { 'magick' } or { 'convert' }
      vim.list_extend(cmd, { path .. '[0]', '-auto-orient', '-resize', '1000x1000>', png })
      vim.system(cmd):wait(15000)
    end
    local w, h = png_size(png)
    if w then out = { png = png, w = w, h = h } end
  else
    local w, h = png_size(path)
    if w then out = { png = path, w = w, h = h } end
  end
  cache[key] = out or false
  return out
end

-- 窓の文字の幅
local function text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff, info
end

--- 画像の行に、高さぶんの空いた行を取る（render が呼ぶ）。行 → { rows, cols, img }
M.layout = {}
function M.reserve(buf, marks)
  M.layout[buf] = {}
  api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  if not M.supported() then return end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then return end
  local tw = text_width(win)
  for _, m in ipairs(marks) do
    if m.d.kind == 'img' then
      local path = M.path_of(m.d.src)
      local img = path and M.prepare(path)
      if img then
        local cols = math.max(4, math.floor(tw * (m.d.width or M.default_width)))
        cols = math.min(cols, tw, math.floor(img.w / 6) + 1) -- 小さな画像は引き伸ばさない（1字を 6px より細かくしない）
        local rows = math.max(1, math.floor(cols * M.cell_ratio * img.h / img.w + 0.5))
        local wh = api.nvim_win_get_height(win)
        if rows > wh - 2 then
          rows = math.max(1, wh - 2)
          cols = math.max(1, math.floor(rows * img.w / img.h / M.cell_ratio + 0.5))
        end
        M.layout[buf][m.row] = { rows = rows, cols = cols, img = img }
        local vl = {}
        for i = 1, rows do vl[i] = { { '', 'Normal' } } end
        api.nvim_buf_set_extmark(buf, NS, m.row, 0, { virt_lines = vl })
      end
    end
  end
end

---------------------------------------------------------------------------
-- 端末に送る（kitty の画像の決まり）
---------------------------------------------------------------------------
local ids = {}      -- png → 番号（送ったもの）
local next_id = 7100
local shown = false
local last = nil   -- 前に送った置き方（同じなら送り直さない。打つたびにちらつかないように）
local force = false

local function send(s) pcall(api.nvim_ui_send, s) end

local function transmit(png)
  if ids[png] then return ids[png] end
  local f = io.open(png, 'rb')
  if not f then return nil end
  local data = vim.base64.encode(f:read('*a'))
  f:close()
  next_id = next_id + 1
  local id = next_id
  local parts = {}
  local n = math.ceil(#data / 4096)
  for i = 1, n do
    local chunk = data:sub((i - 1) * 4096 + 1, i * 4096)
    local more = i < n and 1 or 0
    if i == 1 then
      parts[#parts + 1] = ('\27_Ga=t,f=100,t=d,i=%d,q=2,m=%d;%s\27\\'):format(id, more, chunk)
    else
      parts[#parts + 1] = ('\27_Gm=%d;%s\27\\'):format(more, chunk)
    end
  end
  send(table.concat(parts))
  ids[png] = id
  return id
end

function M.clear()
  if shown then send('\27_Ga=d,d=a,q=2\27\\') end
  shown = false
  last = nil
end

--- 見えている窓の画像を描き直す
function M.draw()
  if not M.supported() then return end
  local out = {}
  local any = false
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local buf = api.nvim_win_get_buf(win)
    local lay = M.layout[buf]
    if lay and next(lay) and api.nvim_win_get_config(win).relative == '' then
      local tw, info = text_width(win)
      local top, bottom = info.topline, info.botline
      local wrow = info.winrow -- 1始まり
      local wlast = wrow + info.height - 1
      for row, L in pairs(lay) do
        local lnum = row + 1
        -- 画像の場所: 画像の行のすぐ下から rows 行。行が上に隠れても、空いた行は見えていることがある
        local first
        if lnum >= top and lnum <= bottom then
          local pos = vim.fn.screenpos(win, lnum, 1)
          if pos.row > 0 then first = pos.row + 1 end
        elseif lnum == top - 1 then
          local nxt = vim.fn.screenpos(win, lnum + 1, 1)
          if nxt.row > 0 then first = nxt.row - L.rows end
        end
        if first and L.cols <= tw then
          -- 窓の上下からはみ出す所は切る（画像の元の大きさの中の、見える部分だけを描く）
          local skip_top = math.max(0, wrow - first)
          local skip_bottom = math.max(0, first + L.rows - 1 - wlast)
          local vis = L.rows - skip_top - skip_bottom
          if vis >= 1 then
            local id = transmit(L.img.png)
            if id then
              local crop = ''
              if skip_top > 0 or skip_bottom > 0 then
                local y = math.floor(L.img.h * skip_top / L.rows)
                local h = math.max(1, math.floor(L.img.h * vis / L.rows))
                crop = (',x=0,y=%d,w=%d,h=%d'):format(y, L.img.w, h)
              end
              out[#out + 1] = ('\0277\27[%d;%dH\27_Ga=p,i=%d,c=%d,r=%d%s,C=1,q=2\27\\\0278'):format(
                first + skip_top, info.wincol + info.textoff, id, L.cols, vis, crop)
              any = true
            end
          end
        end
      end
    end
  end
  local now = table.concat(out)
  if now == last and not force then return end
  force = false
  M.clear()
  if any then
    send(now)
    shown = true
    last = now
  end
end

local pending = false
--- 画面が落ち着いてから描く（続けて呼ばれても1回）
function M.schedule(moved)
  if moved then force = true end
  if pending or not M.supported() then return end
  pending = true
  vim.defer_fn(function()
    pending = false
    vim.cmd('redraw')
    M.draw()
  end, 30)
end

--- Enter: 画像の行なら外のアプリで開く
function M.open_at(buf, row)
  for _, m in ipairs(links.list(buf, row, row)) do
    if m.d.kind == 'img' then
      local path = M.path_of(m.d.src)
      if path then vim.ui.open(path) end
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- 貼り付け（gp）: クリップボードが画像なら attachments に保存して <img> の行、文字ならそのまま貼る
---------------------------------------------------------------------------
--- クリップボードの種類の一覧と、取り方（'wayland' | 'x11'）。取れなければ nil
local function clipboard_types()
  if vim.env.ORDOCH_NO_CLIPBOARD_TOOLS then return nil end -- 試験: 本物のクリップボードを読まない
  local r, how
  if vim.env.WAYLAND_DISPLAY and vim.fn.executable('wl-paste') == 1 then
    r, how = vim.system({ 'wl-paste', '--list-types' }, { text = true }):wait(3000), 'wayland'
  elseif vim.env.DISPLAY and vim.fn.executable('xclip') == 1 then
    r, how = vim.system({ 'xclip', '-selection', 'clipboard', '-t', 'TARGETS', '-o' }, { text = true }):wait(3000), 'x11'
  else
    return nil
  end
  local out = {}
  for t in (r.stdout or ''):gmatch('[^\n]+') do out[#out + 1] = t end
  return out, how
end

local function clipboard_image_type()
  local types, how = clipboard_types()
  -- PNG があれば PNG を取る（そのまま端末に出せる。JPEG・WebP は変換の道具が要る）
  local first
  for _, t in ipairs(types or {}) do
    if t == 'image/png' then return t, how end
    if t:match('^image/') and not first then first = t end
  end
  if first then return first, how end
end

--- 普通の文字（text/plain）がクリップボードにあるか
local function clipboard_has_plain_text()
  for _, t in ipairs((clipboard_types()) or {}) do
    if t:match('^text/plain') or t == 'UTF8_STRING' or t == 'STRING' then return true end
  end
  return false
end

--- gp / gP: クリップボードの文字を、そのまま貼る
function M.paste_raw(above)
  vim.cmd('normal! "+' .. (above and 'P' or 'p'))
end

local function insert_text_here(text)
  if api.nvim_get_mode().mode:sub(1, 1) == 'i' then
    api.nvim_paste(text, false, -1)
  else
    api.nvim_put(vim.split(text, '\n', { plain = true }), 'c', true, true)
  end
end

--- attachments/ の中の、まだ無い名前（時刻 + 拡張子）の保存先。{ フォルダ, 名前 }
local function new_attachment(ext)
  local dir = store().path('attachments')
  vim.fn.mkdir(dir, 'p')
  local name = os.date('%Y%m%d%H%M%S') .. '.' .. ext
  local n = 1
  while uv.fs_stat(dir .. '/' .. name) do
    n = n + 1
    name = os.date('%Y%m%d%H%M%S') .. '-' .. n .. '.' .. ext
  end
  return dir, name
end

--- 保存した画像への参照の行を、カーソルの下に入れる
local function put_image_line(name)
  local width = require('ordoch.nvim.settings').get('image_width') or 50
  local row = api.nvim_win_get_cursor(0)[1]
  api.nvim_buf_set_lines(0, row, row, false, { '<img src="attachments/' .. name .. '" width="' .. width .. '%">' })
  api.nvim_win_set_cursor(0, { row + 1, 0 })
end

--- 画像をクリップボードから取って attachments/ に保存し、本文に参照の行を入れる。入れたら true
local function paste_image()
  local t, how = clipboard_image_type()
  if not t then return false end
  local ext = ({ ['image/png'] = 'png', ['image/jpeg'] = 'jpg', ['image/gif'] = 'gif', ['image/webp'] = 'webp' })[t] or 'png'
  local dir, name = new_attachment(ext)
  local cmd = how == 'wayland' and { 'wl-paste', '--type', t } or { 'xclip', '-selection', 'clipboard', '-t', t, '-o' }
  local r = vim.system(cmd):wait(10000)
  if r.code ~= 0 or not r.stdout or #r.stdout == 0 then
    vim.notify(require('ordoch.nvim.i18n').t('画像を取り出せませんでした'), vim.log.levels.WARN)
    return true
  end
  -- 保存できてから参照を足す
  local f = assert(io.open(dir .. '/' .. name, 'wb'))
  f:write(r.stdout)
  f:close()
  put_image_line(name)
  return true
end

--- 画像のデータが無くても、HTML に <img src="https://…"> が入っている時（ブラウザによる）は、その画像を取ってくる。入れたら true
local function paste_image_from_html()
  local types, how = clipboard_types()
  local has_html = false
  for _, t in ipairs(types or {}) do if t == 'text/html' then has_html = true end end
  if not has_html or vim.fn.executable('curl') ~= 1 then return false end
  local cmd = how == 'wayland' and { 'wl-paste', '--type', 'text/html' } or { 'xclip', '-selection', 'clipboard', '-t', 'text/html', '-o' }
  local r = vim.system(cmd, { text = true }):wait(3000)
  local url = (r.stdout or ''):match('<img[^>]-src="(https?://[^"]+)"')
  if not url then return false end
  local ext = (url:gsub('[?#].*$', '')):match('%.(%a+)$') or 'png'
  ext = ext:lower()
  if ext == 'jpeg' then ext = 'jpg' end
  if not ({ png = 1, jpg = 1, gif = 1, webp = 1 })[ext] then ext = 'png' end
  local dir, name = new_attachment(ext)
  local path = dir .. '/' .. name
  vim.system({ 'curl', '-fsSL', '--max-time', '20', '--max-filesize', '20000000', '-A', 'Mozilla/5.0', '-o', path, url }):wait(25000)
  local st = uv.fs_stat(path)
  if not st or st.size == 0 then
    os.remove(path)
    vim.notify(require('ordoch.nvim.i18n').t('画像を取ってこられませんでした'), vim.log.levels.WARN)
    return true
  end
  put_image_line(name)
  return true
end

local function links_ns() return require('ordoch.nvim.links').ns end

--- 題を取る。止まらないように別のプロセスで。失敗したら nil
local function fetch_title(url, cb)
  if vim.fn.executable('curl') ~= 1 then return cb(nil) end
  vim.system({ 'curl', '-sL', '--max-time', '8', '--max-filesize', '2000000', '-A', 'Mozilla/5.0', url }, { text = true }, function(r)
    local title
    if r.code == 0 and r.stdout then
      title = r.stdout:match('<[Tt][Ii][Tt][Ll][Ee][^>]*>%s*(.-)%s*</[Tt][Ii][Tt][Ll][Ee]>')
      if title then
        title = title:gsub('&amp;', '&'):gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&quot;', '"'):gsub('&#39;', "'")
        title = vim.trim(title:gsub('%s+', ' '):gsub('[%[%]]', ''))
        if title == '' then title = nil end
      end
    end
    vim.schedule(function() cb(title) end)
  end)
end

M._fetch_title = fetch_title

--- 外のウェブページのリンクを入れて、題が取れたら名前を差し替える（入力は止めない）
local function paste_url(url)
  local buf = api.nvim_get_current_buf()
  local win = api.nvim_get_current_win()
  local pos = api.nvim_win_get_cursor(win)
  local row, col = pos[1] - 1, pos[2]
  local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ''
  if #line > 0 and api.nvim_get_mode().mode:sub(1, 1) ~= 'i' then col = math.min(col + 1, #line) end
  local ins = require('ordoch.nvim.links')
  local id, n = ins.insert_url(buf, row, col, url, url)
  if not require('ordoch.nvim.settings').get('url_title') then return end
  M._fetch_title(url, function(title)
    if not title or not api.nvim_buf_is_valid(buf) then return end
    local m = api.nvim_buf_get_extmark_by_id(buf, links_ns(), id, { details = true })
    if not m[1] or (m[3] and m[3].invalid) then return end
    local cur = api.nvim_buf_get_text(buf, m[1], m[2], m[3].end_row or m[1], m[3].end_col, {})[1]
    if cur ~= url then return end -- もう書き換えられている
    api.nvim_buf_set_text(buf, m[1], m[2], m[1], m[3].end_col, { title })
    local d = ins.data[buf][id]
    ins.data[buf][id] = nil
    local nid = api.nvim_buf_set_extmark(buf, links_ns(), m[1], m[2], { invalidate = true, undo_restore = true, end_row = m[1], end_col = m[2] + #title })
    ins.data[buf][nid] = d
    pcall(function() require('ordoch.nvim.render').render(buf) end)
  end)
  pcall(function() require('ordoch.nvim.render').render(buf) end)
  return n
end

--- Ctrl+V: クリップボードを見て、画像は保存・URL は題つきのリンク・文章はそのまま
function M.paste_smart()
  if paste_image() or paste_image_from_html() then return end
  -- 普通の文字が無いのに文字として取ると、別の形の文字（URL の UTF-16 など）が文字化けして入る
  local types = clipboard_types()
  if types and #types > 0 and not clipboard_has_plain_text() then
    return vim.notify(require('ordoch.nvim.i18n').t('貼れるもの（画像・文字）がクリップボードにありません'), vim.log.levels.WARN)
  end
  local ok, clip = pcall(vim.fn.getreg, '+')
  clip = ok and clip or ''
  local one = vim.trim(clip)
  if one:match('^https?://[^%s]+$') then return paste_url(one) end
  if clip == '' then return end
  insert_text_here((clip:gsub('\r', '')))
end

function M.setup()
  local g = api.nvim_create_augroup('ordoch.images', { clear = true })
  pcall(measure_cell)
  api.nvim_create_autocmd('VimResized', { group = g, callback = function() pcall(measure_cell) end })
  -- 画面が動いた（端末の中で画像も一緒に動くことがある）→ 必ず描き直す
  api.nvim_create_autocmd({ 'WinScrolled', 'WinResized', 'VimResized', 'BufWinEnter', 'TabEnter', 'WinEnter', 'FocusGained' }, {
    group = g, callback = function() M.schedule(true) end,
  })
  -- 書いている・カーソルが動いた → 置き方が変わったときだけ
  api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'TextChanged', 'TextChangedI', 'ModeChanged' }, {
    group = g, callback = function() M.schedule() end,
  })
  api.nvim_create_autocmd('VimLeavePre', { group = g, callback = function()
    if shown or next(ids) then send('\27_Ga=d,d=A,q=2\27\\') end
  end })
end

return M
