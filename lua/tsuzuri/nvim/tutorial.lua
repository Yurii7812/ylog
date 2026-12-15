-- チュートリアル（仕様書 5）。実際に操作しながら、構造化ジャーナリングの流れを覚える。
--   ・練習用のノート置き場（本物とは別）を毎回作り直すので、何度でもやり直せる
--   ・右上の小さな札に「今やること」を出す。できたら自動で次へ進む
--   ・初めての起動で自動で始まる。起動画面の「チュートリアル」からいつでも
local i18n = require('tsuzuri.nvim.i18n')
local store = require('tsuzuri.nvim.store')
local parse = require('tsuzuri.core.parse')
local rel = require('tsuzuri.core.rel')

local M = {}
local api = vim.api

local function today() return os.date('%Y-%m-%d') end
local function days_ago(n) return os.date('%Y-%m-%d', os.time() - n * 86400) end
local function stamp(date) return date:gsub('%-', '') .. '080000' end

-- 練習用の過去の日記とグループ
local function seed(vault)
  local d3, d2 = days_ago(3), days_ago(2)
  local ja = i18n.lang() ~= 'en'
  local files = {
    [stamp(d3) .. '.md'] = { '---', 'diary: ' .. d3, '---', '# ' .. d3, '',
      ja and '## 読書の方法' or '## How I read', 'tag: [' .. (ja and '読書' or 'Reading') .. '](20000101000000.md)', '',
      ja and '本は声に出して読むと、よく覚えられる。' or 'Reading aloud helps me remember.', '',
      '##', '', ja and '散歩をした。冬の空気が気持ちよかった。' or 'Took a walk. The winter air felt good.' },
    [stamp(d2) .. '.md'] = { '---', 'diary: ' .. d2, '---', '# ' .. d2, '',
      '##', '', ja and '人に説明すると、自分が分かっていない所が見える。' or 'Explaining to others shows what I do not understand.' },
    ['20000101000000.md'] = { '---', 'type: group', '---', '# ' .. (ja and '読書' or 'Reading') },
  }
  for name, lines in pairs(files) do vim.fn.writefile(lines, vault .. '/' .. name) end
end

---------------------------------------------------------------------------
-- 確かめる道具
---------------------------------------------------------------------------
local function today_lines()
  local idx = store.refresh()
  for f, n in pairs(idx.notes) do
    if n.kind == 'diary' and n.date == today() then
      local b = store.buf_of(f)
      if b then return api.nvim_buf_get_lines(b, 0, -1, false), f end
      return store.read(f), f
    end
  end
  return {}, nil
end

local function body_text(lines)
  local doc = parse.parse(lines)
  local out = {}
  local skip = {}
  if doc.frontmatter then for i = doc.frontmatter.first, doc.frontmatter.last do skip[i] = true end end
  if doc.title then skip[doc.title.line] = true end
  for i, l in ipairs(lines) do
    if not skip[i] and l:match('%S') and not rel.parse_line(l) and not l:match('^ ? ? ?#') then out[#out + 1] = l end
  end
  return out
end

local function has_after(lines, pat_line, need_text)
  for i, l in ipairs(lines) do
    if l:match(pat_line) then
      for j = i + 1, #lines do
        local x = lines[j]
        if x:match('^ ? ? ?#') then break end
        if not need_text then return true end
        if x:match('%S') and not rel.parse_line(x) then return true end
      end
    end
  end
  return false
end

local function normal_mode() return api.nvim_get_mode().mode == 'n' end
local function bufname() return api.nvim_buf_get_name(0) end

---------------------------------------------------------------------------
-- 段階
---------------------------------------------------------------------------
local steps = {
  { ja = '思ったことを、そのまま1行書いてください。書けたら Esc。',
    en = 'Write whatever is on your mind. Press Esc when done.',
    done = function() return normal_mode() and #body_text((today_lines())) >= 1 end },
  { ja = '話が変わったら区切ります。書いている途中なら Ctrl+K（Esc の後なら gk）。区切ったら次の話を書いて Esc。',
    en = 'When the topic changes, split. Ctrl+K while writing (gk after Esc). Then write the next topic and Esc.',
    done = function() return normal_mode() and has_after((today_lines()), '^##%s*', true) end },
  { ja = '話の中の小さなまとまりは、Ctrl+L（Esc の後なら gK）で小さく区切ります。区切って書いて Esc。',
    en = 'For a smaller part inside a topic, Ctrl+L (gK after Esc). Split, write, Esc.',
    done = function() return normal_mode() and has_after((today_lines()), '^###%s*', true) end },
  { ja = 'ブロックに名前を付けます。名前を付けたい所で ga を押し、## の後ろに名前を書いて Esc。',
    en = 'Name a block: press ga, type a name after ##, then Esc.',
    done = function()
      if not normal_mode() then return false end
      for _, l in ipairs((today_lines())) do if l:match('^##%s+%S') then return true end end
    end },
  { ja = 'タグを付けます。ブロックの中で gt を押し、「読書」と打って Enter（無い名前なら新しく作られます）。',
    en = 'Tag it: inside a block press gt, type "Reading" and Enter (new names are created).',
    done = function()
      for _, l in ipairs((today_lines())) do
        local r = rel.parse_line(l)
        if r and r.kind == 'tag' then return true end
      end
    end },
  { ja = 'gi で Index を開き、j/k で「読書」を選んで Enter。グループの中に、タグを付けた文章が並びます。',
    en = 'Press gi for the Index, pick "Reading" with j/k and Enter. Tagged writing is listed there.',
    done = function() return bufname():find('tsuzuri://group/', 1, true) ~= nil end },
  { ja = 'gs で過去の文章を探します。「説明」と打って、Enter で開いてください。',
    en = 'Press gs to search. Type "Explaining" and open it with Enter.',
    done = function() return bufname():find(stamp(days_ago(2)), 1, true) ~= nil end },
  { ja = '読んでいる文章の所で gR を押すと、今日の日記にリプライを書き始めます。何か書いて Esc。',
    en = 'On the text you are reading, press gR to reply in today\'s journal. Write something and Esc.',
    done = function()
      local lines = today_lines()
      return normal_mode() and has_after(lines, '^reply:', true)
    end },
  { ja = 'go で日記の流れを開きます。m で未分類だけにして、「散歩」の文章の所で t を押してタグを付けてください。',
    en = 'Press go for the journal stream. Press m for unsorted only, then t on the "walk" text to tag it.',
    done = function()
      local lines = store.read(stamp(days_ago(3)) .. '.md') or {}
      local n = 0
      for _, l in ipairs(lines) do
        local r = rel.parse_line(l)
        if r and (r.kind == 'tag' or r.kind == 'notag') then n = n + 1 end
      end
      return n >= 2
    end },
  { ja = 'q で go を閉じ、gi →「読書」を開いて go。文章の所で M を押し、新しい名前を打つと、その下に小さなグループができて移ります。',
    en = 'Close go with q, open "Reading" via gi and press go. Press M on an item and type a new name to split the group.',
    done = function()
      local idx = store.refresh()
      for _, g in ipairs(idx:groups()) do
        if #g.parents > 0 and #idx:members(g.file) > 0 then return true end
      end
    end },
}

---------------------------------------------------------------------------
-- 右上の札
---------------------------------------------------------------------------
local S -- { step, win, buf, timer, real_vault }

local function card_text()
  local st = steps[S.step]
  local head = (i18n.lang() == 'en' and 'Tutorial ' or 'チュートリアル ') .. S.step .. '/' .. #steps
  local body = i18n.lang() == 'en' and st.en or st.ja
  return head, body
end

local function draw_card()
  if not S then return end
  local width = math.min(46, math.max(vim.o.columns - 4, 20))
  local head, body
  if S.finished then
    head = i18n.lang() == 'en' and 'Tutorial complete' or 'チュートリアル おしまい'
    body = i18n.lang() == 'en' and 'Well done. Press gq to go back to the start screen.' or 'おつかれさまでした。gq で起動画面に戻ります。'
  else
    head, body = card_text()
  end
  local lines = { head }
  -- 折り返し（表示の幅で）
  local cur = ''
  for _, ch in ipairs(vim.fn.split(body, '\\zs')) do
    if vim.fn.strdisplaywidth(cur .. ch) > width - 2 then lines[#lines + 1] = cur; cur = '' end
    cur = cur .. ch
  end
  if cur ~= '' then lines[#lines + 1] = cur end
  lines[#lines + 1] = i18n.lang() == 'en' and 'gq: quit tutorial' or 'gq: やめる'
  if not (S.buf and api.nvim_buf_is_valid(S.buf)) then
    S.buf = api.nvim_create_buf(false, true)
  end
  api.nvim_buf_set_lines(S.buf, 0, -1, false, lines)
  local ns = api.nvim_create_namespace('tsuzuri.tutorial')
  api.nvim_buf_clear_namespace(S.buf, ns, 0, -1)
  api.nvim_buf_set_extmark(S.buf, ns, 0, 0, { end_col = #lines[1], hl_group = 'TsuzuriMark1' })
  api.nvim_buf_set_extmark(S.buf, ns, #lines - 1, 0, { end_col = #lines[#lines], hl_group = 'TsuzuriHelp' })
  local cfg = { relative = 'editor', row = 0, col = vim.o.columns - width - 2, width = width, height = #lines,
    style = 'minimal', border = 'rounded', focusable = false, zindex = 45, noautocmd = true }
  local tab = api.nvim_get_current_tabpage()
  if S.win and api.nvim_win_is_valid(S.win) and api.nvim_win_get_tabpage(S.win) == tab then
    cfg.noautocmd = nil
    api.nvim_win_set_config(S.win, cfg)
  else
    if S.win and api.nvim_win_is_valid(S.win) then pcall(api.nvim_win_close, S.win, true) end
    S.win = api.nvim_open_win(S.buf, false, cfg)
    vim.wo[S.win].winhighlight = 'Normal:Normal,FloatBorder:TsuzuriHelp'
    vim.wo[S.win].wrap = true
  end
end

local function check()
  if not S or S.finished then return end
  local ok, done = pcall(steps[S.step].done)
  if ok and done then
    if S.step == #steps then
      S.finished = true
    else
      S.step = S.step + 1
    end
    draw_card()
  end
end

--- 今の段階（試験用）
function M.step() return S and (S.finished and 'done' or S.step) end

function M.stop(to_start)
  if not S then return end
  local s = S
  S = nil
  if s.timer then s.timer:stop(); s.timer:close() end
  pcall(api.nvim_del_augroup_by_name, 'tsuzuri.tutorial')
  if s.win and api.nvim_win_is_valid(s.win) then pcall(api.nvim_win_close, s.win, true) end
  pcall(vim.keymap.del, 'n', 'gq')
  vim.cmd('stopinsert')
  local app = require('tsuzuri.nvim.app')
  -- 本物の置き場に戻る
  local ok, err = app.use_vault(s.real_vault)
  if not ok then vim.notify(err, vim.log.levels.WARN) end
  if to_start ~= false then require('tsuzuri.nvim.start').open() end
end

function M.start()
  local app = require('tsuzuri.nvim.app')
  if S then M.stop(false) end
  local real = app.vault
  local vault = vim.fn.stdpath('data') .. '/tutorial-vault'
  vim.fn.delete(vault, 'rf')
  vim.fn.mkdir(vault, 'p')
  seed(vault)
  -- 練習用に切り替える（本物のロックは持ったまま）
  for _, b in ipairs(api.nvim_list_bufs()) do
    local name = api.nvim_buf_get_name(b)
    if real and vim.startswith(name, real .. '/') then app.save(b); pcall(api.nvim_buf_delete, b, { force = true }) end
  end
  app.vault = vault
  store.setup(vault)
  store.index:refresh()
  S = { step = 1, real_vault = real }
  vim.keymap.set('n', 'gq', function() M.stop(true) end, { desc = 'チュートリアルをやめる' })
  local g = api.nvim_create_augroup('tsuzuri.tutorial', { clear = true })
  api.nvim_create_autocmd({ 'ModeChanged', 'BufEnter', 'TextChanged', 'CursorMoved', 'InsertLeave' }, {
    group = g, callback = function() vim.schedule(check) end,
  })
  api.nvim_create_autocmd({ 'VimResized', 'TabEnter' }, { group = g, callback = function() vim.schedule(draw_card) end })
  S.timer = vim.uv.new_timer()
  S.timer:start(500, 500, vim.schedule_wrap(check))
  app.journal()
  draw_card()
end

return M
