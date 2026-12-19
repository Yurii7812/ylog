-- ylog（Neovim 版）の本体: 設定・キー・自動保存・日記
local parse = require('ordoch.core.parse')
local journal = require('ordoch.core.journal')
local edit = require('ordoch.core.edit')
local fs = require('ordoch.nvim.fs')
local render = require('ordoch.nvim.render')
local help = require('ordoch.nvim.help')
local colors = require('ordoch.nvim.colors')
local icons = require('ordoch.nvim.icons')
local store = require('ordoch.nvim.store')
local ops = require('ordoch.nvim.ops')
local views = require('ordoch.nvim.views')
local nav = require('ordoch.nvim.nav')
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api
local snapshot_soon -- 下で決める

-- vault の場所: 環境変数 ORDOCH_VAULT（前の TSUZURI_VAULT も）＞ 設定（~/.config/ordoch/settings.json の "vault"）＞ ~/ordoch-notes
function M.vault_path()
  local env = vim.env.ORDOCH_VAULT or vim.env.TSUZURI_VAULT
  if env and env ~= '' then
    return vim.fs.normalize(env)
  end
  return vim.fs.normalize(require('ordoch.nvim.settings').get('vault'))
end

local function in_vault(buf)
  if not M.vault then return false end
  local name = api.nvim_buf_get_name(buf)
  return name ~= '' and vim.startswith(name, M.vault .. '/') and name:match('%.md$') ~= nil
end

function M.today() return os.date('%Y-%m-%d') end
local function today()
  return os.date('%Y-%m-%d')
end

---------------------------------------------------------------------------
-- 保存（自動）
---------------------------------------------------------------------------
local save_timer = vim.uv.new_timer()

local saving = false
function M.save(buf)
  buf = buf or api.nvim_get_current_buf()
  if saving or not api.nvim_buf_is_valid(buf) or not in_vault(buf) or not vim.bo[buf].modified then return end
  saving = true
  local ok, err = pcall(function()
    -- 開いた後で、外（AI・同期・外のエディタ）でもファイルが変わっていたら、上書きせずに先に合わせる
    local disk = fs.read(api.nvim_buf_get_name(buf))
    if disk and M.base[buf] and table.concat(disk, '\n') ~= M.base[buf]
      and table.concat(disk, '\n') ~= table.concat(links.reveal(buf), '\n') then
      local merge = require('ordoch.core.merge')
      local merged, mok = merge.merge3(vim.split(M.base[buf], '\n', { plain = true }), links.reveal(buf), disk)
      if mok then links.set(buf, merged)
      else
        require('ordoch.nvim.backup').save_conflict(store.file_of_buf(buf), disk, 'outside')
        vim.notify(require('ordoch.nvim.i18n').t('外でも同じ所が書き換えられていました。書いている方を残し、外の版は gh → バックアップ・復元 → 合わせられなかった文章 にあります'), vim.log.levels.WARN)
      end
    end
    local file, renames, title = ops.detect_renames(buf)
    store.write_buf(buf)
    local now = links.reveal(buf)
    M.base[buf] = table.concat(now, '\n')
    store.index:update(file, now)
    require('ordoch.nvim.backup').keep_version(file, now)
    for _, r in ipairs(renames or {}) do ops.rename_everywhere(file, r[1], r[2]) end
    if title then ops.retitle_everywhere(file, title[1], title[2]) end
    local note = store.index.notes[file]
    if note and note.kind == 'group' then ops.retext_groups() end
    if note and note.kind == 'diary' then M.check_diary_date(buf, file, note) end
    ops.track(buf)
    snapshot_soon()
  end)
  saving = false
  if not ok then vim.notify('保存の処理で問題: ' .. tostring(err), vim.log.levels.ERROR) end
  M.rerender_others(buf)
end

-- 改名を見つけるための前の形を、少し後でまとめて書く
local snap_timer = vim.uv.new_timer()
snapshot_soon = function()
  snap_timer:stop()
  snap_timer:start(3000, 0, vim.schedule_wrap(function() store.save_snapshots() end))
end

--- 日記のタイトルの日付を書き換えた時（# 2026-12-15 → # 2026-12-16、名前付きの # 2026-12-16-数学 も）、
--- 日記の日付（先頭の YAML の diary:）も合わせる。その日付の日記がもうあれば変えずに知らせる（上書きしない）
function M.check_diary_date(buf, file, note)
  local t = note.title or ''
  local d = t:match('^(%d%d%d%d%-%d%d%-%d%d)$') or t:match('^(%d%d%d%d%-%d%d%-%d%d)%-')
  if not d or d == note.date then return end
  local y, mo, da = d:match('^(%d+)%-(%d+)%-(%d+)$')
  local tm = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(da), hour = 12 })
  if not tm or os.date('%Y-%m-%d', tm) ~= d then return end -- ありえない日付（2026-02-30 など）は日付と見なさない
  for f, n in pairs(store.index.notes) do
    if f ~= file and n.kind == 'diary' and n.date == d then
      vim.notify(require('ordoch.nvim.i18n').f('%s の日記はもうあります。日記の日付は %s のままです', d, note.date), vim.log.levels.WARN)
      return
    end
  end
  local lines = links.reveal(buf)
  local doc = parse.parse(lines)
  if not doc.frontmatter then return end
  for i = doc.frontmatter.first + 1, doc.frontmatter.last - 1 do
    if lines[i]:match('^diary:') then
      lines[i] = 'diary: ' .. d
      store.write(file, lines)
      return
    end
  end
end

--- 開いて書いている途中のノートが、外でも変わった時。最後に保存した形を元に、3方向で合わせる。
--- 合わせられない所があれば、書いている方を残し、外の版は「合わせられなかった文章」に残す
M.base = {}
function M.merge_outside(buf, disk)
  if not api.nvim_buf_is_valid(buf) then return end
  local merge = require('ordoch.core.merge')
  local base = vim.split(M.base[buf] or '', '\n', { plain = true })
  local mine = links.reveal(buf)
  local merged, ok = merge.merge3(base, mine, disk)
  local file = store.file_of_buf(buf)
  if ok then
    links.set(buf, merged)
  else
    require('ordoch.nvim.backup').save_conflict(file, disk, 'outside')
    vim.notify(require('ordoch.nvim.i18n').t('外でも同じ所が書き換えられていました。書いている方を残し、外の版は gh → バックアップ・復元 → 合わせられなかった文章 にあります'), vim.log.levels.WARN)
  end
  M.base[buf] = table.concat(disk, '\n')
  vim.bo[buf].modified = true
  vim.defer_fn(function() M.save(buf) end, 1000)
end

-- ほかに見えているノートを描き直す（バックリンクなどが変わるため）
function M.rerender_others(except)
  for _, w in ipairs(api.nvim_list_wins()) do
    local b = api.nvim_win_get_buf(w)
    if b ~= except and vim.b[b].ordoch then render.render(b) end
  end
end

local function save_soon(buf)
  save_timer:stop()
  save_timer:start(1000, 0, vim.schedule_wrap(function() M.save(buf) end))
end

---------------------------------------------------------------------------
-- 日記
---------------------------------------------------------------------------
--- 今日の日記を開いてカーソルを最後の行の末尾へ。開いたバッファを返す
function M.open_today()
  local go = require('ordoch.nvim.go')
  local cur = api.nvim_get_current_buf()
  if go.state[cur] then go.save(cur) else M.save(cur) end
  local buf = go.open_journal()
  go.goto_end(buf, journal.find(fs, M.vault, today()))
  return buf
end

-- gj: 今日の日記の最後で書き始める
--- 今日の日記の一番下の書き始める所（空き行）にいて、もう一度 Ctrl+J を押した時、新しい ## を作って書き始める
function M.journal_new_block()
  local buf = api.nvim_get_current_buf()
  local go = require('ordoch.nvim.go')
  if not go.state[buf] then return false end
  local file = journal.find(fs, M.vault, today())
  local row = api.nvim_win_get_cursor(0)[1]
  for _, sg in ipairs(go.segments(buf)) do
    if sg.file == file and row == sg.last then
      local lines = api.nvim_buf_get_lines(buf, sg.first - 1, sg.last, false)
      local nb = #lines
      while nb > 1 and not lines[nb]:match('%S') do nb = nb - 1 end
      -- 題の行しか無い日、または最後がもう空の区切り・見出しの日には作らない（空の区切りを重ねない）
      if nb <= 1 or lines[nb]:match('^#+%s*$') or lines[nb]:match('^#+%s') then return false end
      local top = sg.first - 1 + nb
      api.nvim_buf_set_lines(buf, top, sg.last, false, { '', '##', '', '' })
      pcall(api.nvim_win_set_cursor, 0, { top + 4, 0 })
      vim.cmd('startinsert!')
      return true
    end
  end
  return false
end

local armed_buf = nil

--- Ctrl+J: 今日の日記へ。すでに今日の日記の一番下で書いていたなら、新しい ## で書き始める
function M.journal_twice()
  -- 新しい ## を作るのは、直前の Ctrl+J で一番下の書き始める所に来ていて、今もそこ（今日の日記の最後の行）にいる時だけ
  if armed_buf and armed_buf == api.nvim_get_current_buf() and M.journal_new_block() then return end
  armed_buf = nil
  M.journal()
  armed_buf = api.nvim_get_current_buf()
end

function M.journal()
  local buf = M.open_today()
  M.blank_gap(buf)
  vim.cmd('startinsert!')
end

--- 今日の日記の一番下に、最低でも1行は空けて書き始められるようにする（カーソルは、その空いた行の下）
function M.blank_gap(buf)
  local go = require('ordoch.nvim.go')
  local file = journal.find(fs, M.vault, today())
  for _, sg in ipairs(go.segments(buf)) do
    if sg.file == file then
      local lines = api.nvim_buf_get_lines(buf, sg.first - 1, sg.last, false)
      local trailing = 0
      for i = #lines, 1, -1 do
        if lines[i]:match('%S') then break end
        trailing = trailing + 1
      end
      local last = sg.last
      if trailing < 2 then
        local add = {}
        for _ = 1, 2 - trailing do add[#add + 1] = '' end
        local text = api.nvim_buf_get_lines(buf, last - 1, last, false)[1] or ''
        api.nvim_buf_set_text(buf, last - 1, #text, last - 1, #text, vim.list_extend({ '' }, add))
        last = last + #add
      end
      pcall(api.nvim_win_set_cursor, 0, { last, 0 })
      return
    end
  end
end

--- ge: いまのノート（日記ならカーソルのある日）を、決めたアプリで新しく開く。アプリを選ぶ画面は出さない
function M.open_external()
  -- go で選んでいる時（連なり c で選んだものだけを見ている時も）は、選んだものを一時ファイルにして開く
  if require('ordoch.nvim.go_sel').count() > 0 and require('ordoch.nvim.export').open_temp() then return end
  local origin = require('ordoch.nvim.ops').cursor_origin()
  if not origin then return vim.notify(require('ordoch.nvim.i18n').t('開けるノートの画面ではありません'), vim.log.levels.WARN) end
  M.save(api.nvim_get_current_buf())
  local app = require('ordoch.nvim.settings').get('open_app') or ''
  local pf = require('ordoch.nvim.platform')
  local argv = require('ordoch.core.openapp').argv(app, store.path(origin.file), pf.name)
  local ok, err = pcall(vim.system, argv, { detach = true })
  if not ok then return vim.notify(tostring(err), vim.log.levels.ERROR) end
  vim.notify(app ~= '' and (app .. require('ordoch.nvim.i18n').t(' で開きました')) or require('ordoch.nvim.i18n').t('既定のアプリで開きました'))
end

--- 今日の日記を開くだけ（ノーマルのまま。設定を閉じた時など）
function M.journal_normal()
  vim.cmd('stopinsert')
  M.open_today()
end

---------------------------------------------------------------------------
-- 区切り
---------------------------------------------------------------------------
local function lines_of(buf) return links.reveal(buf) end

local function apply(buf, plan)
  api.nvim_buf_set_lines(buf, plan.after, plan.after, false, plan.insert)
  local line = api.nvim_buf_get_lines(buf, plan.cursor - 1, plan.cursor, false)[1] or ''
  return plan.cursor, line
end

--- カーソルの下に区切り（level 2 = ##、3 = ###）。insert_after = true ならその後インサートへ
function M.separator(level, enter_insert)
  local buf = api.nvim_get_current_buf()
  local lnum = api.nvim_win_get_cursor(0)[1]
  local lines, base = lines_of(buf), 0
  -- go の中では、その日の分だけを1つのノートとして扱う（日の終わりがノートの終わり）
  local go = require('ordoch.nvim.go')
  if go.state[buf] then
    for _, sg in ipairs(go.segments(buf)) do
      if lnum >= sg.first and lnum <= sg.last then
        lines = { unpack(lines, sg.first, sg.last) }
        base = sg.first - 1
      end
    end
  end
  local plan = edit.sep_after(lines, lnum - base, level)
  plan.after = plan.after + base
  plan.cursor = plan.cursor + base
  local row = apply(buf, plan)
  api.nvim_win_set_cursor(0, { row, 0 })
  if enter_insert then vim.cmd('startinsert') end
end

---------------------------------------------------------------------------
-- 名前（ga / gA）: 見出しの行の後ろに直接書く
---------------------------------------------------------------------------
--- カーソルのある日（連続表示）の行と、その前の行数。ふつうのノートなら全部と 0
local function part_of(buf)
  local lines = lines_of(buf)
  local go = require('ordoch.nvim.go')
  if go.state[buf] then
    local lnum = api.nvim_win_get_cursor(0)[1]
    for _, sg in ipairs(go.segments(buf)) do
      if lnum >= sg.first and lnum <= sg.last then
        return { unpack(lines, sg.first, sg.last) }, sg.first - 1, sg.file
      end
    end
  end
  return lines, 0, store.file_of_buf(buf)
end

local function edit_heading_line(buf, lnum, level)
  local line = api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
  if not line:match('[^%s#]') then
    line = string.rep('#', level) .. ' '
    api.nvim_buf_set_lines(buf, lnum - 1, lnum, false, { line })
  end
  api.nvim_win_set_cursor(0, { lnum, #line })
  vim.cmd('startinsert!')
end

--- ga: いるところのブロックの名前（大小は問わない）。小ブロックの中なら ###、そうでなければ ##
function M.name_block()
  local buf = api.nvim_get_current_buf()
  local part, base = part_of(buf)
  local doc = parse.parse(part)
  local _, sub = parse.at(doc, api.nvim_win_get_cursor(0)[1] - base)
  if sub then return edit_heading_line(buf, sub.line + base, 3) end
  return M.name_top()
end

--- ga の続き: 大きいほうの（親の）ブロックの名前。小ブロックの中にいても ## の方
function M.name_top()
  local buf = api.nvim_get_current_buf()
  local lines, base = part_of(buf)
  local doc = parse.parse(lines)
  local lnum = api.nvim_win_get_cursor(0)[1] - base
  local block = parse.at(doc, lnum)
  if block and block.kind == 'block' then
    return edit_heading_line(buf, block.line + base, 2)
  end
  -- 先頭のブロック（タイトルの下）: 本文の最初の行の前に ## を入れる
  local first = doc.blocks[1]
  local target
  for i = first.first, first.last do
    if lines[i] and lines[i]:match('%S') then target = i break end
  end
  local plan
  if target then
    plan = edit.heading_before(lines, target, 2)
  else
    plan = edit.sep_after(lines, math.max(first.first - 1, 1), 2)
    plan.insert[#plan.insert] = nil
    if plan.insert[#plan.insert] == '##' then plan.insert[#plan.insert] = '## ' end
    plan.cursor = plan.after + #plan.insert
  end
  plan.after = plan.after + base
  plan.cursor = plan.cursor + base
  local row = apply(buf, plan)
  edit_heading_line(buf, row, 2)
end

--- 続けて2つ以上並んだ空行を1つにする（```の中は触らない）。変えた行数を返す。
--- 画面の印（日の境目・リンク・色）を壊さないよう、バッファ全体は置き換えず、余分な行だけを下から消す
function M.tidy_blank(buf)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local fence, blank = false, 0
  local extra = {}
  for i, l in ipairs(lines) do
    if l:match('^%s*```') then fence = not fence end
    if not fence and not l:match('%S') then
      blank = blank + 1
      if blank > 1 then extra[#extra + 1] = i end
    else
      blank = 0
    end
  end
  local seg = api.nvim_create_namespace('ordoch.go.seg')
  local n = 0
  for k = #extra, 1, -1 do
    local row = extra[k]
    -- 日の境目の印がある行は消さない
    if #api.nvim_buf_get_extmarks(buf, seg, { row - 1, 0 }, { row - 1, -1 }, {}) == 0 then
      api.nvim_buf_set_lines(buf, row - 1, row, false, {})
      n = n + 1
    end
  end
  -- 日記: 「# 日付」の下に、## の前に直接書かれた文章があれば、## を足してブロックにする（上下の空行は次の処理が足す）
  do
    local store = require('ordoch.nvim.store')
    local go = require('ordoch.nvim.go')
    local parts = {}
    if go.state[buf] then
      for _, sg in ipairs(go.segments(buf)) do parts[#parts + 1] = { first = sg.first, last = sg.last, file = sg.file } end
    else
      local f = store.file_of_buf(buf)
      if f then parts[1] = { first = 1, last = api.nvim_buf_line_count(buf), file = f } end
    end
    local adds = {}
    for _, pt in ipairs(parts) do
      local note = store.index and store.index.notes[pt.file]
      if note and note.kind == 'diary' then
        local part = api.nvim_buf_get_lines(buf, pt.first - 1, pt.last, false)
        local doc = parse.parse(part)
        if doc.title then
          local stop = #part + 1
          for l, h in pairs(doc.headings) do if h.level >= 2 and l < stop then stop = l end end
          for i = doc.title.line + 1, stop - 1 do
            local l = part[i]
            if l:match('%S') and not l:match('^tag:') and not l:match('^reply:') and not l:match('^%-%-%-') then
              adds[#adds + 1] = pt.first - 1 + i
              break
            end
          end
        end
      end
    end
    table.sort(adds, function(x, y) return x > y end)
    for _, row in ipairs(adds) do
      api.nvim_buf_set_lines(buf, row - 1, row - 1, false, { '##' })
      n = n + 1
    end
  end
  -- ## と ### の上下には、空行を必ず1行ずつ置く。見出しの直下の tag: / reply: は見出しと一体なので、その下に置く
  lines = require('ordoch.nvim.links').reveal(buf) -- tag: / reply: の行は、画面では名前だけなので元の形で見る
  local function is_head(l) return l:match('^ ? ? ?###?$') or l:match('^ ? ? ?###? ') end
  local function at_seg(r) return #api.nvim_buf_get_extmarks(buf, seg, { r - 1, 0 }, { r - 1, -1 }, {}) > 0 end
  local ins, fence2 = {}, false
  for i, l in ipairs(lines) do
    if l:match('^%s*```') then fence2 = not fence2 end
    if not fence2 and is_head(l) then
      if i > 1 and lines[i - 1]:match('%S') and not at_seg(i) then ins[i] = true end
      local j = i + 1
      while lines[j] and (lines[j]:match('^tag:') or lines[j]:match('^reply:')) do j = j + 1 end
      if lines[j] and lines[j]:match('%S') and not at_seg(j) then ins[j] = true end
    end
  end
  local rows = {}
  for r in pairs(ins) do rows[#rows + 1] = r end
  table.sort(rows, function(a, b) return a > b end)
  for _, r in ipairs(rows) do
    api.nvim_buf_set_lines(buf, r - 1, r - 1, false, { '' })
    n = n + 1
  end
  return n
end

local tidy_timer
function M.start_tidy()
  if tidy_timer then return end
  tidy_timer = vim.uv.new_timer()
  tidy_timer:start(10000, 10000, vim.schedule_wrap(function()
    if not require('ordoch.nvim.settings').get('tidy_blank') then return end
    local buf = api.nvim_get_current_buf()
    if not vim.b[buf].ordoch or api.nvim_get_mode().mode ~= 'n' or not vim.bo[buf].modifiable then return end
    if vim.bo[buf].buftype ~= '' and not require('ordoch.nvim.go').state[buf] then return end
    M.tidy_blank(buf)
  end))
end

function M.rename_here()
  local buf = api.nvim_get_current_buf()
  local part, base = part_of(buf)
  local doc = parse.parse(part)
  local lnum = api.nvim_win_get_cursor(0)[1] - base
  -- 日付（ノートの題）の行: 日の始まりの行でなくても（続いた画面の2日目以降も）題の名前を書き換える
  local cur = api.nvim_buf_get_lines(buf, api.nvim_win_get_cursor(0)[1] - 1, api.nvim_win_get_cursor(0)[1], false)[1] or ''
  if (doc.title and doc.title.line == lnum) or cur:match('^# ') then return M.name_note(api.nvim_win_get_cursor(0)[1]) end
  return M.name_block()
end

--- ノート全体の名前（ga が題の行で呼ぶ）（# の題）。日記は日付のあとに名前を付ける（日付そのものは変えない）
function M.name_note(at_row)
  local buf = api.nvim_get_current_buf()
  local part, base, file = part_of(buf)
  local doc = parse.parse(part)
  local t = doc.title
  if not t and not at_row then return end
  local row = at_row or (t.line + base)
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  local note = file and store.index.notes[file]
  if note and note.kind == 'diary' and line:match('^#%s+%d%d%d%d%-%d%d%-%d%d$') then
    api.nvim_buf_set_text(buf, row - 1, #line, row - 1, #line, { '-' }) -- 行を置き換えない（日の境目の印が消えるため）
    line = line .. '-'
  end
  api.nvim_win_set_cursor(0, { row, #line })
  vim.cmd('startinsert!')
end

---------------------------------------------------------------------------
-- バッファごとの準備
---------------------------------------------------------------------------
-- 折りたたみの段: ## の行から ##、### の行から ###（コードの中の # は数えない・簡易）
function M.foldexpr(lnum)
  local l = vim.fn.getline(lnum)
  if l:match('^##%s') or l == '##' then return '>1' end
  if l:match('^###%s') or l == '###' then return '>2' end
  return '='
end

function M.foldtext()
  local l = vim.fn.getline(vim.v.foldstart)
  local n = vim.v.foldend - vim.v.foldstart
  return l .. '  … ' .. n
end

local function setup_buffer(buf)
  if vim.b[buf].ordoch then return end
  vim.b[buf].ordoch = true
  vim.bo[buf].filetype = 'ordoch'
  vim.bo[buf].swapfile = false
  vim.bo[buf].textwidth = 0
  local g = api.nvim_create_augroup('ordoch.buf.' .. buf, { clear = true })
  api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = g, buffer = buf,
    callback = function(ev)
      render.render(buf)
      -- u / Ctrl+R で保存した形に戻ると Neovim は「変更なし」と見なす。そのままだとファイルが古いまま残り、読み直しで取り消しが無かったことになる
      if ev.event == 'TextChanged' then vim.bo[buf].modified = true; M.save(buf) else save_soon(buf) end
    end,
  })
  local last_line = -1
  api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    group = g, buffer = buf,
    callback = function()
      local lnum = api.nvim_win_get_cursor(0)[1]
      if lnum == last_line then return end
      local doc = render.doc(buf)
      -- 隠した YAML の中には入らない（タイトルの行へ）
      if doc.frontmatter and lnum <= doc.frontmatter.last then
        local to = math.min(doc.frontmatter.last + 1, api.nvim_buf_line_count(buf))
        api.nvim_win_set_cursor(0, { to, 0 })
        lnum = to
      end
      if api.nvim_get_mode().mode:sub(1, 1) == 'i' then render.render(buf) end
      last_line = lnum
    end,
  })
  api.nvim_create_autocmd('CursorMoved', {
    group = g, buffer = buf,
    callback = function() nav.on_cursor_moved(buf) end,
  })
  api.nvim_create_autocmd('InsertEnter', {
    group = g, buffer = buf,
    callback = function()
      nav.clear(buf)
    end,
  })
  api.nvim_create_autocmd({ 'InsertEnter', 'InsertLeave', 'BufEnter' }, {
    group = g, buffer = buf,
    callback = function() vim.schedule(function() render.render(buf) end) end,
  })
  -- コピーにはリンクの元の形を入れる・保存は元の形で（links.lua）
  api.nvim_create_autocmd('TextYankPost', { group = g, buffer = buf, callback = function() links.on_yank(buf) end })
  api.nvim_create_autocmd('BufWriteCmd', { group = g, buffer = buf, callback = function()
    vim.bo[buf].modified = true
    M.save(buf)
  end })
  vim.keymap.set('n', '<CR>', function()
    if nav.open_focus() then return end
    if render.chain_toggle(buf) then return end
    ops.follow() -- リンク以外の Enter では何もしない
  end, { buffer = buf, desc = '開く' })
  -- Tab / Shift+Tab はリンクからリンクへ、] / [ はアウトライン（見出しから見出しへ）。別々の機能（2026-12-15 利用者）
  vim.keymap.set('n', '<Tab>', function() nav.jump(1) end, { buffer = buf, desc = '次のリンク' })
  vim.keymap.set('n', '<S-Tab>', function() nav.jump(-1) end, { buffer = buf, desc = '前のリンク' })
  vim.keymap.set({ 'n', 'x' }, ']', function() nav.heading(1) end, { buffer = buf, nowait = true, desc = '次の見出し' })
  vim.keymap.set({ 'n', 'x' }, '[', function() nav.heading(-1) end, { buffer = buf, nowait = true, desc = '前の見出し' })
  api.nvim_create_autocmd({ 'InsertLeave', 'BufLeave', 'FocusLost' }, {
    group = g, buffer = buf,
    callback = function() M.save(buf) end,
  })
  ops.track(buf)
  render.render(buf)
  local win = api.nvim_get_current_win()
  if api.nvim_win_get_buf(win) == buf then
    vim.wo[win][0].foldmethod = 'expr'
    vim.wo[win][0].foldexpr = "v:lua.require'ordoch.nvim.app'.foldexpr(v:lnum)"
    vim.wo[win][0].foldtext = "v:lua.require'ordoch.nvim.app'.foldtext()"
  end
end

---------------------------------------------------------------------------
-- チェックボックス（gC）: 行の先頭に - [ ] を付ける・外す
---------------------------------------------------------------------------
function M.toggle_checkbox(first, last)
  local buf = api.nvim_get_current_buf()
  local lines = links.reveal(buf, first, last)
  local all_have = true
  for _, l in ipairs(lines) do
    if l:match('%S') and not l:match('^%s*[-*] %[[ xX]%] ') then all_have = false end
  end
  for i, l in ipairs(lines) do
    if l:match('%S') then
      if all_have then
        lines[i] = l:gsub('^(%s*)[-*] %[[ xX]%] ', '%1')
      else
        lines[i] = l:gsub('^(%s*)[-*] ', '%1'):gsub('^(%s*)', '%1- [ ] ', 1)
      end
    end
  end
  api.nvim_buf_set_lines(buf, first - 1, last, false, lines)
end

---------------------------------------------------------------------------
-- 設定とキー
---------------------------------------------------------------------------
local function options()
  local o = vim.o
  vim.cmd('syntax off')
  o.termguicolors = true
  o.number = false
  o.relativenumber = false
  o.signcolumn = 'no'
  o.foldcolumn = '0'
  o.wrap = true
  o.linebreak = true
  o.breakindent = true
  o.showmode = false
  o.ruler = false
  o.showcmd = false
  o.cmdheight = 1
  o.conceallevel = 2
  o.concealcursor = 'nc'
  o.showtabline = 0 -- gs は裏でタブを使う。見出しは出さない
  o.fillchars = 'eob: ,fold: '
  -- 折りたたみ（仕様書 6.4）: 最初は全部開く。za で開け閉め。印（アイコン）は出さない
  o.foldlevelstart = 99
  o.shortmess = o.shortmess .. 'IFW'
  o.swapfile = false
  -- ファイルは必ず UTF-8 として読む。壊れた文字が1つあるだけで、Neovim が全体を Latin-1 と見て文字化けさせ、保存で二重に壊れるのを防ぐ
  vim.o.fileencodings = "ucs-bom,utf-8"
  o.undofile = true
  o.scrolloff = 3
  o.cursorline = false
  o.list = false
  o.hidden = true
  -- autoread を切る: 有効だと「変更なし」のバッファは FileChangedShell を通さず勝手に読み直され、
  -- 自分で保存するたびに読み直し（undo の履歴に積まれる）が起きて u が効かなかった。読み直すかは FileChangedShell で決める
  o.autoread = false
  o.clipboard = 'unnamedplus'
end

local function keys()
  local map = vim.keymap.set
  -- Neovim の標準のキー（プログラミング用の grn・gra・gri・grr・grt・gO など）を外す。
  -- 残すと gr・gt などを押したとき、次の文字を待ってしまう。
  for _, mode in ipairs({ 'n', 'x', 'o', 'i', 's' }) do
    for _, m in ipairs(api.nvim_get_keymap(mode)) do
      if not (m.desc or ''):match('^ordoch') and (m.lhs:match('^g') or m.lhs:match('^%[') or m.lhs:match('^%]')
        or m.lhs == '<C-S>' or m.lhs:match('^<C%-W>')) then
        pcall(vim.keymap.del, mode, m.lhs)
      end
    end
  end
  -- j/k は画面の行で動く（折り返した日本語の行の中を動けるように）
  map({ 'n', 'x' }, 'j', 'gj', { desc = '下（画面の行）' })
  map({ 'n', 'x' }, 'k', 'gk', { desc = '上（画面の行）' })
  map({ 'n', 'x' }, '<Down>', 'gj')
  map({ 'n', 'x' }, '<Up>', 'gk')
  map('n', 'gj', M.journal, { desc = '今日の日記' })
  map({ 'n', 'i' }, '<C-j>', M.journal_twice, { desc = '今日の日記（gj と同じ）。下で もう一度 = 新しい ##' })
  map('n', 'ga', M.rename_here, { desc = 'カーソル位置の名前を変える' })
  map('n', 'gA', function() ops.edit_alias() end, { desc = 'このグループの中だけの表示名' })
  -- Ctrl+K / Ctrl+L はノーマルでもインサートでも。押した時のモードのまま（2026-12-15 利用者）
  map({ 'n', 'i' }, '<C-k>', function() M.separator(2, false) end, { desc = '区切り' })
  map({ 'n', 'i' }, '<C-l>', function() M.separator(3, false) end, { desc = '小区切り' })
  -- Ctrl+I（移動の履歴を進む）は Tab と別に残す。端末が両者を区別できる場合に効く
  map('n', '<C-i>', '<C-i>', { desc = '次の位置へ' })
  -- Backspace で前にいた所へ戻る（Ctrl+O と同じ。旧the-note と同じ）
  map('n', '<BS>', '<C-o>', { desc = '戻る' })
  map('n', 'gt', ops.tag, { desc = 'タグ' })
  map('x', 'gt', ops.tag_range, { desc = '選んだ範囲のブロックにタグ' })
  -- チェック付きのグループの tag 行で Space: [ ] ⇔ [x]（go の中でも同じ）。それ以外の行では元の Space
  map('n', '<Space>', function()
    local buf = api.nvim_get_current_buf()
    local row = api.nvim_win_get_cursor(0)[1]
    local lines = require('ordoch.nvim.links').reveal(buf)
    local r = lines[row] and require('ordoch.core.rel').parse_line(lines[row])
    if r and r.kind == 'tag' and r.check ~= nil then
      r.check = not r.check
      lines[row] = require('ordoch.core.rel').format_line(r)
      require('ordoch.nvim.links').set(buf, lines)
    else
      api.nvim_feedkeys(' ', 'n', false)
    end
  end, { desc = 'チェックの切り替え' })
  map('n', 'gT', ops.edit_tags, { desc = 'タグの編集' })
  map('n', 'gi', views.open_index, { desc = 'Index' })
  map('n', 'gh', function() require('ordoch.nvim.start').settings() end, { desc = '設定' })
  map('n', '?', function() require('ordoch.nvim.help').next_page() end, { desc = '操作説明を右へ送る' })
  map('n', 'g?', function() require('ordoch.nvim.help').show_all() end, { desc = '操作を全部見る' })
  map({ 'n', 'i' }, '<C-g>', function()
    local sr = require('ordoch.nvim.search')
    if not sr.active() then return vim.cmd('normal! \7') end
    vim.cmd('stopinsert'); sr.switch_pane()
  end, { desc = 'gs の左右' })
  map('n', '<C-x>', function() require('ordoch.nvim.search').exit_right() end, { desc = 'gs を閉じる' })
  map('n', 'gs', function() require('ordoch.nvim.search').open() end, { desc = '検索' })
  map('n', 'go', function()
    local b = api.nvim_get_current_buf()
    if require('ordoch.nvim.search').right_go() then return end
    if views.organize_available(b) then return views.organize(b) end
    require('ordoch.nvim.go').open()
  end, { desc = '整理' })
  map('n', 'gn', function() ops.new_note() end, { desc = '新しいノート' })
  map('n', 'gN', function() ops.new_material(nil) end, { desc = 'クリップボードの中身で新しいノート' })
  map('x', 'gn', ops.new_material_visual, { desc = '資料' })
  map('n', 'gp', function() require('ordoch.nvim.images').paste_raw(false) end, { desc = '貼り付け' })
  map({ 'n', 'i' }, '<C-v>', function() require('ordoch.nvim.images').paste_smart() end, { desc = '処理して貼り付け' })
  map('n', 'gP', function() require('ordoch.nvim.images').paste_raw(true) end, { desc = '上に貼り付け' })
  map('n', '<Esc>', function()
    if not require('ordoch.nvim.search').escape() then vim.cmd('nohlsearch') end
  end, { desc = '戻る' })
  local function go_mod() return require('ordoch.nvim.go') end
  map('n', 'gm', function() go_mod().toggle_mode('ungrouped') end, { desc = '未所属だけ表示' })
  map('n', 'gM', function() go_mod().toggle_mode('excluded') end, { desc = '外したものだけ表示' })
  map('n', 'gb', function() go_mod().toggle_mode('unchecked') end, { desc = 'チェックしていないものだけ' })
  map('n', 'gB', function() go_mod().cycle_check() end, { desc = 'チェックしたもの・済みだけ' })
  map('n', 'gx', function()
    local buf = api.nvim_get_current_buf()
    if not go_mod().state[buf] then return vim.notify(require('ordoch.nvim.i18n').t('ジャーナルの画面で使います'), vim.log.levels.WARN) end
    require('ordoch.nvim.go_sel').exclude(buf)
  end, { desc = '分類しない（外す）' })
  map('n', 'ge', function() M.open_external() end, { desc = '外のアプリで開く' })
  map('n', 'gE', function() require('ordoch.nvim.export').export_html() end, { desc = '選んだ所を1つの HTML に書き出す' })
  map('n', 'gz', function() render.chain_close_all(api.nvim_get_current_buf(), true) end, { desc = '連なりを全部閉じて元のブロックへ' })
  map('n', 'gZ', function() render.chain_close_all(api.nvim_get_current_buf(), true) end, { desc = '連なりを全部閉じる' })
  map('n', 'gu', function() ops.go_up() end, { desc = '上（親）へ' })
  map('n', 'gl', function() ops.link() end, { desc = 'リンクを選んで入れる（検索。何も打たなければ新しい順）' })
  map('n', 'gr', function() ops.continue_pick() end, { desc = 'リプライ: 続き元を選んで、日記の一番下から書く' })
  map('n', 'gR', function() ops.reply_today() end, { desc = 'リプライ: このブロックの続きを日記の一番下から書く' })
  map('n', ']c', function() ops.chain_jump(1) end, { desc = '連なりの一番先へ' })
  map('n', '[c', function() ops.chain_jump(-1) end, { desc = '連なりの最初へ' })
  map('n', 'gr', function() ops.continue_pick() end, { desc = '続きを書く（続き元を選ぶ）' })
  map('n', 'gR', function() ops.reply_today() end, { desc = 'このブロックの続きを書く' })
  map('n', 'gH', function() require('ordoch.nvim.start').display_screen() end, { desc = '表示設定' })
  map('n', 'gC', function()
    -- チェック付きの tag の行（gb・gB の [ ] で乗った所）なら済み⇔まだ。それ以外は行頭の - [ ]
    if require('ordoch.nvim.go_sel').toggle_tag_check(api.nvim_get_current_buf()) then return end
    local l = api.nvim_win_get_cursor(0)[1]; M.toggle_checkbox(l, l)
  end, { desc = 'チェックボックス' })
  map('x', 'gC', function()
    local a, b = vim.fn.line('v'), vim.fn.line('.')
    if a > b then a, b = b, a end
    vim.cmd('normal! \27')
    M.toggle_checkbox(a, b)
  end, { desc = 'チェックボックス' })
end

--- 使う vault を変える（設定・チュートリアル）。ロックも移す。戻り値: true か false, 理由
function M.use_vault(path, opts)
  opts = opts or {}
  path = vim.fs.normalize(path)
  vim.fn.mkdir(path, 'p')
  local lock = require('ordoch.nvim.lock')
  -- 前の名前（tsuzuri）の管理フォルダを引き継ぐ
  local mok, merr = require('ordoch.nvim.migrate').vault(path)
  if not mok then return false, merr end
  if not opts.nolock and not opts.keep_lock then
    local ok = lock.acquire(path)
    if not ok then return false, require('ordoch.nvim.i18n').f('ほかの %s がこのノートを開いています', require('ordoch.nvim.brand').name) end
  end
  -- 前の vault のバッファを保存して閉じる
  if M.vault and M.vault ~= path then
    local jb = vim.fn.bufnr('ordoch://journal')
    if jb ~= -1 then
      local go = require('ordoch.nvim.go')
      if go.state[jb] then go.save(jb) end
      go.state[jb] = nil
      pcall(api.nvim_buf_delete, jb, { force = true })
    end
    for _, b in ipairs(api.nvim_list_bufs()) do
      if in_vault(b) then
        M.save(b)
        pcall(api.nvim_buf_delete, b, { force = true })
      end
    end
  end
  if opts.nolock then lock.release() end
  M.vault = path
  M.base = {}
  local res = require('ordoch.nvim.diary_migrate').run(M.vault)
  store.setup(M.vault)
  store.index:refresh()
  if res then
    vim.schedule(function()
      vim.notify(('日記の名前を日付にそろえました（%d 件・リンク %d 行を更新）。バックアップ: %s'):format(vim.tbl_count(res.moved), res.links, res.backup), vim.log.levels.INFO)
    end)
  end
  return true
end

--- 設定からノートの置き場を変える
function M.switch_vault(path)
  local old = M.vault
  local lock = require('ordoch.nvim.lock')
  lock.release()
  local ok, err = M.use_vault(path)
  if not ok then
    lock.acquire(old)
    return false, err
  end
  require('ordoch.nvim.settings').set('vault', vim.fn.fnamemodify(path, ':~'))
  return true
end

function M.start(opts)
  M.root = opts.root
  local settings = require('ordoch.nvim.settings')
  settings.load()
  store.changed = function() vim.schedule(function() M.rerender_others(nil) end) end
  options()
  colors.apply()
  icons.apply()
  keys()
  local g = api.nvim_create_augroup('ordoch', { clear = true })
  api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufEnter' }, {
    group = g,
    callback = function(ev)
      if not in_vault(ev.buf) then return end
      if ev.event == 'BufReadPost' then
        links.load(ev.buf)
        M.base[ev.buf] = table.concat(links.reveal(ev.buf), '\n')
      end
      setup_buffer(ev.buf)
    end,
  })
  -- 自分で書いたファイル（行き先を戻した形で書くので、Neovim からは外で変わったように見える）は読み直さない
  -- ノートのファイルが外（自分の保存・同期・MCP・外のエディタ）で変わった時。ノートのバッファでは、確かめの問い（W11 など）を出さない。
  -- 理由（v:fcs_reason）は deleted / conflict（書いている途中）/ changed / mode / time
  api.nvim_create_autocmd('FileChangedShell', {
    group = g,
    callback = function(ev)
      if not in_vault(ev.buf) then
        vim.v.fcs_choice = 'ask'
        return
      end
      local reason = vim.v.fcs_reason
      if reason == 'deleted' or reason == 'mode' then
        vim.v.fcs_choice = '' -- 消えても、バッファの中身は残す（保存すれば戻る）
        return
      end
      local now = fs.read(api.nvim_buf_get_name(ev.buf))
      if now and table.concat(now, '\n') == table.concat(links.reveal(ev.buf), '\n') then
        vim.v.fcs_choice = ''
      elseif vim.bo[ev.buf].modified then
        -- 書いている途中で、外でも変わった: 聞かずに3方向で合わせる。書いている文章は消さない
        vim.v.fcs_choice = ''
        local buf = ev.buf
        vim.schedule(function() M.merge_outside(buf, now or {}) end)
      else
        vim.v.fcs_choice = 'reload'
      end
    end,
  })
  -- 読み取り専用と見なされたバッファに最初の変更をする時の警告（W10）を出さない。保存できなければ、保存の側で知らせる
  api.nvim_create_autocmd('FileChangedRO', {
    group = g,
    callback = function(ev) pcall(function() vim.bo[ev.buf].readonly = false end) end,
  })
  api.nvim_create_autocmd('VimLeavePre', {
    group = g,
    callback = function()
      for _, b in ipairs(api.nvim_list_bufs()) do M.save(b) end
    end,
  })
  -- 外のエディタ・同期で変わったファイルを取り込む（改名もここで見つかる）
  api.nvim_create_autocmd('FocusGained', { group = g, callback = function()
    pcall(vim.cmd, 'checktime')
    pcall(require('ordoch.nvim.go').refresh_external)
    if store.index then store.refresh(); M.rerender_others(nil) end
  end })
  api.nvim_create_autocmd('ColorScheme', { group = g, callback = function() colors.apply(); icons.apply() end })
  api.nvim_create_autocmd('VimLeavePre', {
    group = g,
    callback = function()
      store.save_snapshots()
      require('ordoch.nvim.lock').release()
      require('ordoch.nvim.font').restore()
    end,
  })
  help.setup()
  M.start_tidy()
  require('ordoch.nvim.ime').setup()
  require('ordoch.nvim.linestamps').setup()
  require('ordoch.nvim.nav').setup_keys()
  require('ordoch.nvim.images').setup()
  local ok, err = M.use_vault(M.vault_path())
  if not ok then
    -- 二重起動: 何も開かず、知らせて終わる
    M.vault = nil
    return require('ordoch.nvim.start').blocked(err)
  end
  -- 同期・バックアップ・MCP（どれも使わない設定なら何もしない）
  require('ordoch.nvim.sync').start()
  require('ordoch.nvim.backup').start()
  require('ordoch.nvim.mcp').start()
  if settings.get('font_size') > 0 then
    vim.schedule(function() require('ordoch.nvim.start').apply_font(settings.get('font_size')) end)
  end
  if #opts.args > 0 then return end
  local tutorial = require('ordoch.nvim.tutorial')
  if not settings.get('welcome_done') then
    -- 初めての起動: 大きな画面は出さず、すぐチュートリアル（最初は言語の選択）から。
    -- 言語・ノートの置き場・同期・MCP などの設定は、チュートリアルの中で決める
    vim.schedule(function()
      settings.set('welcome_done', true)
      tutorial.start({ fresh = true })
    end)
  else
    -- ふだんはすぐ今日の日記。チュートリアルの途中で閉じていたら続きから（初回の画面は出さない）
    vim.schedule(function()
      if not tutorial.resume_if_needed() then M.journal() end
    end)
  end
end

return M
