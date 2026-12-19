-- 初期設定とチュートリアル（2026-12-15 ylog 修正 13）。
--   ・Vim を知らない人でも、ylog だけで操作を覚えられる。読むだけでなく、実際に操作してできたら次へ進む
--   ・初期設定（言語・文字の大きさ・ノートの置き場・同期・MCP）もこの中で実際に済ませる（後からでも gh で変えられる）
--   ・構造化ジャーナリングという方法そのものも説明する（書くことと整理することを分ける）
--   ・途中でやめられる（gq）。アプリを閉じても、次に起動した時に続きから。終わっていないのに終わった扱いにしない
--   ・gh → チュートリアル からいつでも開ける。項目（章）を選んで復習できる
--   ・練習用のノート置き場（本物とは別）を使う。本物のノートは変えない
local i18n = require('ordoch.nvim.i18n')
local store = require('ordoch.nvim.store')
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local settings = require('ordoch.nvim.settings')

local M = {}
local api = vim.api

local function en() return i18n.lang() == 'en' end
local function L(ja, e) return en() and e or ja end
local function today() return os.date('%Y-%m-%d') end
local function days_ago(n) return os.date('%Y-%m-%d', os.time() - n * 86400) end
local function stamp(date) return date:gsub('%-', '') .. '080000' end

function M.vault_path() return vim.fn.stdpath('data') .. '/tutorial-vault' end

-- 練習用の過去の日記とグループ
local function seed(vault)
  local d3, d2 = days_ago(3), days_ago(2)
  local ja = not en()
  local files = {
    [stamp(d3) .. '.md'] = { '---', 'diary: ' .. d3, '---', '# ' .. d3, '',
      ja and '## 読書の方法' or '## How I read', 'tag: [' .. (ja and '読書' or 'Reading') .. '](20000101000000.md)', '',
      ja and '本は声に出して読むと、よく覚えられる。' or 'Reading aloud helps me remember.', '',
      '##', '', ja and '散歩をした。冬の空気が気持ちよかった。' or 'Took a walk. The winter air felt good.',
      '', '##', '', ja and '晩ごはんはカレーだった。' or 'Had curry for dinner.' },
    [stamp(d2) .. '.md'] = { '---', 'diary: ' .. d2, '---', '# ' .. d2, '',
      '## ' .. (ja and '説明すること' or 'Explaining'), '', ja and '人に説明すると、自分が分かっていない所が見える。' or 'Explaining to others shows what I do not understand.' },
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
      if b then return require('ordoch.nvim.links').reveal(b), f end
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
-- 今いるノートの名前（連続表示の画面では、カーソルのある日のファイル）と、ファイルの中の行
local function here()
  local buf = api.nvim_get_current_buf()
  local row = api.nvim_win_get_cursor(0)[1]
  local go = require('ordoch.nvim.go')
  if go.state[buf] then
    local f, fl = go.file_pos(buf, row)
    if f then return store.vault .. '/' .. f, fl end
  end
  return api.nvim_buf_get_name(0), row
end
local function bufname() return (here()) end
local function in_today() local _, f = today_lines(); return f and bufname():find(f, 1, true) ~= nil end

---------------------------------------------------------------------------
-- 段階。kind = 'setup'（選ぶ画面）| 'page'（読む。Enter で次へ）| 'do'（練習。できたら次へ）
---------------------------------------------------------------------------
local S -- 動いている間: { step, win, buf, timer, real_vault, review = 章の番号|nil, mem = {} }

local function setup_lang()
  return {
    { text = '日本語', action = function() settings.set('lang', 'ja'); M.next() end },
    { text = 'English', action = function() settings.set('lang', 'en'); M.next() end },
  }
end

local function setup_font()
  local start = require('ordoch.nvim.start')
  local v = settings.values
  local size = v.font_size == 0 and L('端末のまま', 'terminal default') or tostring(v.font_size)
  local function redo() vim.schedule(function() M.show() end) end
  return {
    { text = L('文字の大きさ', 'Text size'), right = '← ' .. size .. ' →',
      desc = L('見本: あいうえお 漢字 ABC 0123 — この文が読みやすい大きさにしてください。\n←→ で変えると、この画面がすぐその大きさになります（Konsole の時）。ほかの端末では、端末の Ctrl++ / Ctrl+- で変えてください。',
        'Sample: The quick brown fox 0123 — pick a size that is comfortable to read.\n←→ changes this screen right away (in Konsole). In other terminals use Ctrl++ / Ctrl+-.'),
      action = function() M.next() end,
      rightkey = function() start.step_size(1); redo() end,
      left = function() start.step_size(-1); redo() end },
    { text = L('この大きさで次へ', 'Use this size'), action = function() M.next() end },
  }
end

local function setup_vault()
  local app = require('ordoch.nvim.app')
  local cur = vim.fn.fnamemodify(S and S.real_vault or app.vault or settings.get('vault'), ':~')
  local function choose(p)
    local ok, err = app.switch_vault(p)
    if not ok then vim.notify(err, vim.log.levels.WARN); return M.show() end
    if S then S.real_vault = app.vault end
    M.next()
  end
  return {
    { text = L('このフォルダを使う', 'Use this folder'), right = cur,
      desc = L('ノート（Markdown のファイル）を置くフォルダです。ふつうはこのままで大丈夫です。無ければ作ります。中のファイルはほかのエディタでもそのまま開けます。',
        'Your notes (Markdown files) live in this folder. The default is fine for most people; it is created if missing. Other editors can open the files as they are.'),
      action = function() M.next() end },
    { text = L('名前を決めて、新しく作る', 'Name a new folder'),
      desc = L('Enter でフォルダの名前を打ちます（例: my-notes → ホームの下に作ります）。「/」や「~」で始まる場所も指定できます。すでにあるフォルダなら、それを使います。',
        'Enter to type a name (e.g. my-notes: created under your home folder). A path starting with / or ~ also works. An existing folder is used as it is.'),
      action = function()
        vim.ui.input({ prompt = L('フォルダの名前: ', 'Folder name: '), default = 'ylog-notes' }, function(p)
          p = p and vim.trim(p) or ''
          if p == '' then return M.show() end
          if not p:find('^[/~]') then p = '~/' .. p end
          choose(p)
        end)
      end },
    { text = L('ほかの場所を指定する', 'Choose another location'),
      desc = L('Enter でフォルダの場所を打ちます（無ければ作ります）。', 'Enter to type a folder path (created if missing).'),
      action = function()
        vim.ui.input({ prompt = L('ノートの置き場: ', 'Notes folder: '), default = cur, completion = 'dir' }, function(p)
          if not p or vim.trim(p) == '' then return M.show() end
          choose(vim.trim(p))
        end)
      end },
  }
end

local function setup_later(open_screen, what)
  return {
    { text = L('今、設定する', 'Set it up now'),
      desc = L('設定の画面を開きます。終わったら q で閉じると、ここに戻ります。', 'Opens the settings screen. Close it with q to come back here.'),
      action = function() require('ordoch.nvim.start')[open_screen]() end },
    { text = L('設定した（次へ）', 'Done (next)'), action = function() M.next() end },
    { text = L('あとで（今は使わない）', 'Later (not now)'),
      desc = L('使わなくても ylog はふつうに使えます。gh の設定からいつでも始められます。', 'ylog works fine without it. You can set it up any time from gh (settings).'),
      action = function() M.next() end },
    what,
  }
end

local CH = {} -- 章の名前（復習で選ぶ）

local steps = {
  -- 初期設定 ---------------------------------------------------------------
  { ch = 1, kind = 'setup', title = 'Language / 言語', items = setup_lang,
    ja = 'あなたの言語を選択してください。\nSelect your language.', en = 'あなたの言語を選択してください。\nSelect your language.' },
  { ch = 1, kind = 'setup', title = { '文字の大きさ', 'Text size' }, items = setup_font,
    ja = '読みやすい文字の大きさにします。', en = 'Make the text comfortable to read.' },
  { ch = 1, kind = 'setup', title = { 'ノートの置き場', 'Notes folder' }, items = setup_vault,
    ja = 'ノートを置く場所です。', en = 'Where your notes are kept.' },
  { ch = 1, kind = 'setup', title = { '同期', 'Sync' }, items = function() return setup_later('sync_screen') end,
    ja = '同期を使うと、ほかのパソコンやスマホと同じノートを使えます。Google Drive・Dropbox などのクラウドや、Syncthing で共有したフォルダを通して、数秒〜数十秒で変更が届きます。自分でサーバーを作る必要はありません。データの安全を一番に考えていて、同時に書いても両方の文章を残します。',
    en = 'Sync lets you use the same notes on other computers and phones, through a cloud (Google Drive, Dropbox, ...) or a folder shared with Syncthing. Changes arrive in seconds to tens of seconds. No server needed. Safety comes first: if two devices write at once, both texts are kept.' },
  { ch = 1, kind = 'setup', title = 'MCP', items = function() return setup_later('mcp_screen') end,
    ja = 'MCP は、Claude などの AI があなたのノートを使えるようにする入口です。AI に「前に読書について書いたことを探して」と頼んだり、話したことを「日記に書いておいて」と頼んだりできます。AI が勝手に書き換えたり分類したりはしません。何を許すかは自分で決めます。',
    en = 'MCP is a doorway that lets AIs such as Claude use your notes. Ask "find what I wrote about reading" or "put this in my journal". AIs never rewrite or classify on their own; you decide what is allowed.' },
  -- 構造化ジャーナリング -------------------------------------------------------
  { ch = 2, kind = 'page', title = { '構造化ジャーナリング', 'Structured journaling' },
    ja = 'ylog は「構造化ジャーナリング」のための道具です。\n\n・最初は分類を考えずに、思ったことを自由に書きます。\n・話題が変わったら区切ります（ブロック）。話の中の小さなまとまりは小ブロックにします。\n・名前は、必要になったら付ければ十分です。\n・ある程度書き終わってから、分類（タグ・グループ）をします。分類は細かくしすぎません。\n・Index から過去の文章を読み返し、リプライで考えを続けます。\n・読み返しながら、知識や理解を深めていきます。\n\n書くことと整理することを分ける — これが一番大事な考え方です。最初からすべてを整理する必要はありません。',
    en = 'ylog is a tool for structured journaling.\n\n- First, write freely without thinking about categories.\n- When the topic changes, split (a block). Smaller parts become sub-blocks.\n- Give names only when you need them.\n- Classify (tags, groups) after writing for a while. Do not over-classify.\n- Re-read old writing from the Index, and continue thoughts with replies.\n- Deepen your understanding as you re-read.\n\nSeparate writing from organizing — that is the core idea. You never have to organize everything up front.' },
  -- Vim の基本 --------------------------------------------------------------
  { ch = 3, kind = 'page', title = { 'モード', 'Modes' },
    ja = 'ylog の文字の打ち方は Vim という道具と同じで、「モード」が2つあります。\n\n・ノーマルモード: キーが「操作」になります（動く・消す・開く）。\n・インサートモード: キーがそのまま「文字」になります（書く）。\n\nなぜ分けるのか: 書いていない時に、1つのキーでいろいろな操作ができるからです。マウスを使わずに速く動けます。\n\n今どちらかは、画面の一番下の説明で分かります。「書いている」と出ていればインサートモードです。\n・i で書き始める（インサートへ）\n・Esc で書き終える（ノーマルへ）',
    en = 'Typing in ylog works like Vim: there are two modes.\n\n- Normal mode: keys are actions (move, delete, open).\n- Insert mode: keys type text (write).\n\nWhy: when you are not writing, single keys do many things, fast and without a mouse.\n\nThe bottom line tells you the mode: "WRITING" means insert mode.\n- i starts writing (insert)\n- Esc stops writing (normal)' },
  { ch = 3, kind = 'do', ja = 'i を押して、思ったことを1行書いてください。書けたら Esc でノーマルモードに戻ります。',
    en = 'Press i and write one line about anything. Then press Esc to return to normal mode.',
    done = function() return normal_mode() and #body_text((today_lines())) >= 1 end },
  { ch = 3, kind = 'do', ja = 'カーソルを動かします。h ← / j ↓ / k ↑ / l →（矢印キーでも）。gg で一番上、G で一番下。いまは gg で一番上（日付の行）へ行ってください。',
    en = 'Move the cursor: h ← / j ↓ / k ↑ / l → (arrow keys work too). gg goes to the top, G to the bottom. Go to the top (the date line) with gg.',
    done = function()
      if not normal_mode() then return false end
      -- 連続表示では gg は一番上（いちばん古い日の日付の行）へ行く
      local cur = api.nvim_get_current_buf()
      if require('ordoch.nvim.go').state[cur] then return api.nvim_win_get_cursor(0)[1] == 1 end
      if not in_today() then return false end
      local doc = parse.parse((today_lines()))
      local _, fl = here()
      return doc.title and fl <= doc.title.line
    end },
  { ch = 3, kind = 'do', ja = '文字を直します。G で一番下へ行き、A で行の終わりから書き足して Esc。（x は1文字消す、dd は1行消す、o は下に新しい行）',
    en = 'Edit text. Press G to go to the bottom, A to add at the end of the line, then Esc. (x deletes a letter, dd a line, o opens a new line below.)',
    setup = function() S.mem.edit_lines = #table.concat(body_text((today_lines())), '') end,
    done = function()
      return normal_mode() and #table.concat(body_text((today_lines())), '') > (S.mem.edit_lines or 0)
    end },
  { ch = 3, kind = 'do', ja = '選んでコピーして貼ります。V で行を選び、y でコピー、p で下に貼ります。1行をコピーして貼ってください。',
    en = 'Select, copy and paste: V selects the line, y copies, p pastes below. Copy one line and paste it.',
    done = function()
      if not normal_mode() then return false end
      local seen = {}
      for _, l in ipairs(body_text((today_lines()))) do
        if seen[l] then return true end
        seen[l] = true
      end
    end },
  { ch = 3, kind = 'do', ja = '取り消しとやり直し。u で今の貼り付けを取り消し、Ctrl+R でやり直します。両方やってみてください。',
    en = 'Undo and redo: u undoes the paste, Ctrl+R redoes it. Try both.',
    done = function()
      local t = vim.fn.undotree()
      if t.seq_cur < t.seq_last then S.mem.undone = true end
      return S.mem.undone and t.seq_cur == t.seq_last and normal_mode()
    end },
  -- 書く --------------------------------------------------------------------
  { ch = 4, kind = 'do', ja = '話が変わったら区切ります。o で新しい行を書き始め、書いている途中で Ctrl+K（Esc の後でも Ctrl+K）。区切ったら次の話を書いて Esc。',
    en = 'When the topic changes, split: start a new line with o, and press Ctrl+K while writing (Ctrl+K works in normal mode too). Write the next topic and Esc.',
    done = function() return normal_mode() and has_after((today_lines()), '^##%s*', true) end },
  { ch = 4, kind = 'do', ja = '話の中の小さなまとまりは Ctrl+L で小さく区切ります（小ブロック）。区切って書いて Esc。',
    en = 'For a smaller part inside a topic, use Ctrl+L: a sub-block. Split, write, Esc.',
    done = function() return normal_mode() and has_after((today_lines()), '^###%s*', true) end },
  { ch = 4, kind = 'do', ja = 'ブロックに名前を付けます。名前を付けたいブロック（小ブロックでも）の中で ga を押し、見出しの後ろに名前を書いて Esc。（見出しの行で ga なら、その見出しの名前。名前は後で ## の行を書き換えるだけで変えられます）',
    en = 'Name a block: press ga inside it, type a name after ##, then Esc. (On a heading line, ga renames that heading. Rename later by just editing the ## line.)',
    done = function()
      if not normal_mode() then return false end
      for _, l in ipairs((today_lines())) do if l:match('^##%s+%S') then return true end end
    end },
  { ch = 4, kind = 'do', ja = 'アウトライン: ] で次の見出しへ、[ で前の見出しへ移ります。] を押して見出しの行に乗ってください。',
    en = 'Outline: ] jumps to the next heading, [ to the previous one. Press ] to land on a heading.',
    done = function()
      if not in_today() then return false end
      local l = api.nvim_get_current_line()
      return l:match('^##') ~= nil and api.nvim_win_get_cursor(0)[1] > 1
    end },
  -- つなぐ -------------------------------------------------------------------
  { ch = 5, kind = 'do', ja = 'gs で過去の文章を探します。i を押して「説明」と打ち、Enter で右のノートへ移ってください。（j/k で結果を選び、右に中身が見えます。閉じるのは Ctrl+X）',
    en = 'Press gs to search. Press i, type "Explaining" and press Enter to move to the note on the right. (j/k pick a result; close with Ctrl+X.)',
    done = function() return bufname():find(stamp(days_ago(2)), 1, true) ~= nil end },
  { ch = 5, kind = 'do', ja = 'リンク: go に入り、リンク先にしたい過去の文章のブロックで Space（行だけなら v）を押して選びます。次に、今日の日記のリンクを入れたい位置へ動いて l。そのカーソルの位置にリンクが入ります。q で go を終わります。',
    en = 'Link: press go, select the past text to link to with Space (v for a single line), move to where the link goes in your journal for today and press l. The link is inserted at the cursor. q leaves go.',
    done = function()
      for _, l in ipairs((today_lines())) do if not rel.parse_line(l) and #rel.links_in(l) > 0 then return true end end
    end },
  { ch = 5, kind = 'do', ja = 'Tab でリンクに乗り（Shift+Tab で前へ）、Enter で開きます。開いた先の見出しの下に、あなたの日記からのバックリンク（戻り道）が出ています。',
    en = 'Tab moves onto links (Shift+Tab back), Enter opens. Under the heading you opened, a backlink to your journal appears.',
    done = function() return bufname():find(stamp(days_ago(3)), 1, true) ~= nil end },
  { ch = 5, kind = 'do', ja = 'リプライ（続きの考え）: go に入り、今日の日記に書いた文章のブロックを Space で選び、返事の元にする過去の文章の所にカーソルを置いて r を押します（R なら選んだ文章それぞれが、その文章へのリプライ）。q で go を終わります。',
    en = 'Reply (a continued thought): press go, select the text you wrote today with Space, put the cursor on the past text it answers and press r (R makes each selected text a reply to it). q leaves go.',
    done = function() return normal_mode() and has_after((today_lines()), '^reply:', true) end },
  -- 分類 --------------------------------------------------------------------
  { ch = 6, kind = 'do', ja = 'q で戻り、ブロックの中で gt を押して「読書」と打ち Enter。タグが付き、そのグループに入ります（無い名前なら新しく作られます）。gT でタグを外せます。',
    en = 'Press q, then gt inside a block, type "Reading" and Enter. It joins that group (new names are created). gT edits which groups it belongs to.',
    done = function()
      for _, l in ipairs((today_lines())) do
        local r = rel.parse_line(l)
        if r and r.kind == 'tag' then return true end
      end
    end },
  { ch = 6, kind = 'do', ja = 'gi で Index を開き、j/k で「読書」を選んで Enter。グループの中に、タグを付けた文章が書いた順に並びます。',
    en = 'Press gi for the Index, pick "Reading" with j/k and Enter. Tagged writing is listed in the order it was written.',
    done = function() return bufname():find('ordoch://group/', 1, true) ~= nil end },
  { ch = 6, kind = 'do', ja = 'gm で未所属だけにします。「散歩」の文章の所で gt を押してタグを付けてください（新しい名前でも大丈夫）。',
    en = 'Press gm to show ungrouped only, then gt on the "walk" text to tag it (a new name is fine).',
    done = function()
      for _, l in ipairs(store.read(stamp(days_ago(3)) .. '.md') or {}) do
        local r = rel.parse_line(l)
        if r and r.kind == 'tag' and not l:find('20000101000000', 1, true) then return true end
      end
    end },
  { ch = 6, kind = 'do', ja = 'すべてを分類する必要はありません。「晩ごはん」の文章の所で gx を押すと「分類不要」になり、未所属の一覧から消えます。',
    en = 'Not everything needs a category. Press gx on the "dinner" text to mark it as "no category"; it leaves the ungrouped list.',
    done = function()
      for _, l in ipairs(store.read(stamp(days_ago(3)) .. '.md') or {}) do
        local r = rel.parse_line(l)
        if r and r.kind == 'notag' then return true end
      end
    end },
  { ch = 6, kind = 'do', ja = 'q で go を閉じ、gi →「読書」を開いて go。文章の所で M を押し、新しい名前を打つと、その下に小さなグループができて移ります（細分化）。',
    en = 'Close go with q, open "Reading" via gi and press go. Press M on an item and type a new name to split the group.',
    done = function()
      local idx = store.refresh()
      for _, g in ipairs(idx:groups()) do
        if #g.parents > 0 and #idx:members(g.file) > 0 then return true end
      end
    end },
  -- 資料・画像・設定 -------------------------------------------------------------
  { ch = 7, kind = 'page', title = { '資料と画像', 'Materials and images' },
    ja = '・gN（資料）: AI の答えやコピーした文章を、クリップボードから新しいノートにして、カーソルの行の下にリンクを入れます。清書は資料ではなく、グループを作ってまとめます。\n・Ctrl+V（貼る）: ブラウザなどでコピーした画像を、attachments フォルダに保存して、その場に入れます。URL は題つきのリンクにします。gp は文字をそのまま貼ります（文字が無くて画像だけの時は、画像を貼ります）。対応する端末（Konsole・kitty・WezTerm・Ghostty）では本文の中に画像が見えます。Enter でほかのアプリで開きます。\n・gC: 行にチェックボックスを付けます（範囲を選んでも）。',
    en = '- gN (material): turns the clipboard (an AI answer, copied text) into a new note and links it below the cursor. Final write-ups go into groups instead.\n- Ctrl+V (paste): saves a copied image (e.g. from a browser) into attachments and inserts it; a URL becomes a titled link. gp pastes text as is (or the image when only an image is copied). Supported terminals (Konsole, kitty, WezTerm, Ghostty) show it inline. Enter opens it in another app.\n- gC: adds checkboxes to lines (or a selection).' },
  { ch = 7, kind = 'page', title = { '設定と操作説明', 'Settings and hints' },
    ja = '・gh で設定を開きます（言語・文字の大きさ・操作説明・ノートの置き場・同期・MCP・バックアップ・チュートリアル）。q で元の所に戻ります。\n・一番下の操作説明は、覚えたら「簡易表示」や「非表示」にできます。\n・? でその画面の操作を全部見られます。\n・BS で前の所へ戻ります。\n・Ctrl+J で今日の日記の一番下へ行きます。書いている途中でもう一度 Ctrl+J を押すと、新しいブロック（##）で書き始めます。\n\nこれでおしまいです。gq で練習を終えて、あなたの日記で書き始めましょう。',
    en = '- gh opens settings (language, text size, hints, notes folder, sync, MCP, backup, tutorial). q returns.\n- Once learned, switch the bottom hints to "Short" or "Off".\n- ? shows every action on the screen.\n- BS goes back.\n- Ctrl+J jumps to the bottom of the journal for today. Press Ctrl+J again while writing to start a new block (##).\n\nThat is all. Press gq to finish and start writing in your own journal.' },
}

CH = {
  { '初期設定', 'Setup' }, { '構造化ジャーナリング', 'Structured journaling' }, { 'Vim の基本', 'Vim basics' },
  { '書く', 'Writing' }, { 'つなぐ（検索・リンク・リプライ）', 'Connecting (search, links, replies)' },
  { '分類（タグ・グループ・go）', 'Classifying (tags, groups, go)' }, { '資料・画像・設定', 'Materials, images, settings' },
}
M.steps = steps
M.chapters = CH

local function first_of(ch) for i, s in ipairs(steps) do if s.ch == ch then return i end end end
local function last_of(ch) local l; for i, s in ipairs(steps) do if s.ch == ch then l = i end end; return l end
local function title_of(s)
  if type(s.title) == 'table' then return L(s.title[1], s.title[2]) end
  return s.title or ''
end

---------------------------------------------------------------------------
-- 状態（設定に残す: tutorial_step = 次にやる段階・tutorial_done = 全部終えた・tutorial_paused = gq でやめた）
---------------------------------------------------------------------------
function M.status_text()
  if settings.get('tutorial_done') then return L('済み', 'done') end
  local n = settings.get('tutorial_step') or 0
  if n > 0 then return L('途中', 'in progress') .. ' ' .. n .. '/' .. #steps end
  return L('まだ', 'not started')
end

--- 今の段階（試験用）
function M.step() return S and (S.finished and 'done' or S.step) end

---------------------------------------------------------------------------
-- 練習用の置き場
---------------------------------------------------------------------------
local function use_practice(fresh)
  local app = require('ordoch.nvim.app')
  local vault = M.vault_path()
  if fresh or vim.fn.isdirectory(vault) == 0 then
    vim.fn.delete(vault, 'rf')
    vim.fn.mkdir(vault, 'p')
    seed(vault)
  end
  if app.vault == vault then return end
  for _, b in ipairs(api.nvim_list_bufs()) do
    local name = api.nvim_buf_get_name(b)
    if app.vault and vim.startswith(name, app.vault .. '/') then app.save(b); pcall(api.nvim_buf_delete, b, { force = true }) end
  end
  -- 練習用に切り替える（本物のロックは持ったまま。同期・MCP は練習のノートに触らないよう止める）
  require('ordoch.nvim.sync').paused = true
  require('ordoch.nvim.mcp').paused = true
  app.vault = vault
  app.base = {}
  store.setup(vault)
  store.index:refresh()
end

local function use_real()
  local app = require('ordoch.nvim.app')
  if not S or app.vault == S.real_vault then return end
  local ok, err = app.use_vault(S.real_vault, { keep_lock = true })
  if not ok then vim.notify(err, vim.log.levels.WARN) end
  require('ordoch.nvim.sync').paused = false
  require('ordoch.nvim.mcp').paused = false
end

---------------------------------------------------------------------------
-- 右上の札（練習の段階）
---------------------------------------------------------------------------
local function close_card()
  if S and S.win and api.nvim_win_is_valid(S.win) then pcall(api.nvim_win_close, S.win, true) end
  if S then S.win = nil end
end

local function draw_card()
  if not S then return end
  local st = steps[S.step]
  if not st or st.kind ~= 'do' then return close_card() end
  local width = math.min(48, math.max(vim.o.columns - 4, 20))
  local head = L('チュートリアル ', 'Tutorial ') .. S.step .. '/' .. #steps .. '  ' .. L(CH[st.ch][1], CH[st.ch][2])
  local lines = { head }
  for _, l in ipairs(require('ordoch.nvim.start').wrap_text(L(st.ja, st.en), width - 2)) do lines[#lines + 1] = l end
  lines[#lines + 1] = L('gB 戻る  gq やめる（gh から続きから）', 'gB back  gq stop (gh to continue)')
  if not (S.buf and api.nvim_buf_is_valid(S.buf)) then S.buf = api.nvim_create_buf(false, true) end
  api.nvim_buf_set_lines(S.buf, 0, -1, false, lines)
  local ns = api.nvim_create_namespace('ordoch.tutorial')
  api.nvim_buf_clear_namespace(S.buf, ns, 0, -1)
  api.nvim_buf_set_extmark(S.buf, ns, 0, 0, { end_col = #lines[1], hl_group = 'OrdochMark1' })
  api.nvim_buf_set_extmark(S.buf, ns, #lines - 1, 0, { end_col = #lines[#lines], hl_group = 'OrdochHelp' })
  local cfg = { relative = 'editor', row = 0, col = vim.o.columns - width - 2, width = width, height = #lines,
    style = 'minimal', border = 'rounded', focusable = false, zindex = 45, noautocmd = true }
  local tab = api.nvim_get_current_tabpage()
  if S.win and api.nvim_win_is_valid(S.win) and api.nvim_win_get_tabpage(S.win) == tab then
    cfg.noautocmd = nil
    api.nvim_win_set_config(S.win, cfg)
  else
    close_card()
    S.win = api.nvim_open_win(S.buf, false, cfg)
    vim.wo[S.win].winhighlight = 'Normal:Normal,FloatBorder:OrdochHelp'
    vim.wo[S.win].wrap = true
  end
end

---------------------------------------------------------------------------
-- 段階を見せる
---------------------------------------------------------------------------
local function page(st)
  local start = require('ordoch.nvim.start')
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  api.nvim_set_current_buf(buf)
  vim.wo.wrap = false
  local width = api.nvim_win_get_width(0)
  local lines = { '', '  ' .. L('チュートリアル ', 'Tutorial ') .. S.step .. '/' .. #steps .. '  ' .. L(CH[st.ch][1], CH[st.ch][2]), '', '  ' .. title_of(st), '' }
  for _, l in ipairs(start.wrap_text(L(st.ja, st.en), math.max(width - 6, 20))) do lines[#lines + 1] = '  ' .. l end
  lines[#lines + 1] = ''
  lines[#lines + 1] = '  ' .. L('Enter 次へ  BS 戻る  gq やめる', 'Enter next  BS back  gq stop')
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local ns = api.nvim_create_namespace('ordoch.tutorial.page')
  api.nvim_buf_set_extmark(buf, ns, 1, 0, { end_col = #lines[2], hl_group = 'OrdochHelp' })
  api.nvim_buf_set_extmark(buf, ns, 3, 0, { end_col = #lines[4], hl_group = 'OrdochMark1' })
  api.nvim_buf_set_extmark(buf, ns, #lines - 1, 0, { end_col = #lines[#lines], hl_group = 'OrdochHelp' })
  vim.b[buf].ordoch_help = { n = { 'Enter 次へ', 'BS 戻る', 'gq やめる' } }
  vim.keymap.set('n', '<CR>', function() M.next() end, { buffer = buf, nowait = true })
  vim.keymap.set('n', '<BS>', function() M.prev() end, { buffer = buf, nowait = true })
  require('ordoch.nvim.help').update()
end

local function setup_screen(st)
  local start = require('ordoch.nvim.start')
  local items = st.items()
  local list = {}
  for _, it in ipairs(items) do
    if it then
      list[#list + 1] = it
    end
  end
  local header = { title_of(st), L('チュートリアル ', 'Tutorial ') .. S.step .. '/' .. #steps .. '  ' .. L(CH[st.ch][1], CH[st.ch][2]), '' }
  for _, l in ipairs(start.wrap_text(L(st.ja, st.en), math.max(api.nvim_win_get_width(0) - 6, 20))) do header[#header + 1] = l end
  start.menu('tutorial-setup-' .. S.step, header, list, {
    help = { 'j/k 選ぶ', 'Enter 決める', '←→ 変える', '? 説明', 'BS 戻る', 'gq やめる' },
    keys = { ['<BS>'] = function() M.prev() end },
  })
end

--- 今の段階を出す
function M.show()
  if not S then return end
  local st = steps[S.step]
  if not st then return end
  if st.kind == 'do' then
    use_practice(false)
    if st.setup then pcall(st.setup) end
    local cur = api.nvim_buf_get_name(0)
    if not vim.startswith(cur, M.vault_path() .. '/') then require('ordoch.nvim.app').journal_normal() end
    draw_card()
  else
    close_card()
    if st.kind == 'page' then page(st) else setup_screen(st) end
  end
end

local function finish()
  if S.review then
    vim.notify(L('復習おしまい。', 'Review complete.'))
    return M.stop()
  end
  settings.set('tutorial_done', true)
  settings.set('tutorial_step', 0)
  settings.set('tutorial_paused', false)
  vim.notify(L('チュートリアル おしまい。おつかれさまでした。', 'Tutorial complete. Well done.'))
  M.stop()
end

--- 次の段階へ
function M.next()
  if not S then return end
  local last = S.review and last_of(S.review) or #steps
  if S.step >= last then return finish() end
  S.step = S.step + 1
  S.mem = {}
  if not S.review then settings.set('tutorial_step', S.step) end
  -- 練習が終わって設定に戻る段階は無いので、練習の置き場はそのまま
  M.show()
end

--- 1つ前へ（戻る）
function M.prev()
  if not S then return end
  local first = S.review and first_of(S.review) or 1
  if S.step <= first then return vim.notify(L('ここが最初です。', 'This is the first step.')) end
  S.step = S.step - 1
  S.mem = {}
  if not S.review then settings.set('tutorial_step', S.step) end
  M.show()
end

local function check()
  if not S then return end
  local st = steps[S.step]
  if not st or st.kind ~= 'do' then return end
  local ok, done = pcall(st.done)
  if ok and done then M.next() end
end

--- やめる（gq）。続きは次に（自動では始めない。gh → チュートリアル から）
function M.stop()
  if not S then return end
  local s = S
  if s.timer then s.timer:stop(); s.timer:close() end
  pcall(api.nvim_del_augroup_by_name, 'ordoch.tutorial')
  close_card()
  pcall(vim.keymap.del, 'n', 'gq')
  pcall(vim.keymap.del, 'n', 'gB')
  vim.cmd('stopinsert')
  use_real()
  S = nil
  if not s.review and not settings.get('tutorial_done') then settings.set('tutorial_paused', true) end
  require('ordoch.nvim.app').journal_normal()
end

--- 始める。opts.from = 段階の番号（続きから）、opts.review = 章の番号（その章だけ復習）、opts.fresh = 最初から
function M.start(opts)
  opts = opts or {}
  local app = require('ordoch.nvim.app')
  if S then M.stop() end
  local step = opts.from or 1
  if opts.review then step = first_of(opts.review) end
  S = { step = step, real_vault = app.vault, review = opts.review, mem = {} }
  if opts.fresh or step == 1 then use_practice(true) end
  if not opts.review then
    settings.set('tutorial_step', step)
    settings.set('tutorial_paused', false)
  end
  vim.keymap.set('n', 'gq', function() M.stop() end, { desc = 'チュートリアルをやめる' })
  vim.keymap.set('n', 'gB', function() M.prev() end, { desc = 'チュートリアルを1つ戻る' })
  local g = api.nvim_create_augroup('ordoch.tutorial', { clear = true })
  api.nvim_create_autocmd({ 'ModeChanged', 'BufEnter', 'TextChanged', 'CursorMoved', 'InsertLeave' }, {
    group = g, callback = function() vim.schedule(check) end,
  })
  api.nvim_create_autocmd({ 'VimResized', 'TabEnter', 'BufEnter' }, { group = g, callback = function() vim.schedule(draw_card) end })
  S.timer = vim.uv.new_timer()
  S.timer:start(500, 500, vim.schedule_wrap(check))
  M.show()
end

--- 起動した時: 途中で閉じたなら続きから（gq でやめた時は続けない）
function M.resume_if_needed()
  if settings.get('tutorial_done') or settings.get('tutorial_paused') then return false end
  local n = settings.get('tutorial_step') or 0
  if n < 1 then return false end
  M.start({ from = math.min(n, #steps) })
  return true
end

--- gh → チュートリアル の画面の項目
function M.screen_items()
  local items = {}
  local n = settings.get('tutorial_step') or 0
  local total = #steps
  items[#items + 1] = { text = L('チュートリアルとは', 'About the tutorial'),
    short = L(total .. '段階。初期設定→方法→Vim→全操作を、練習しながら覚えます。', total .. ' steps: setup, method, Vim and every action, by practice.'),
    desc = L('チュートリアル: ' .. total .. '段階です。初期設定、構造化ジャーナリングの方法、Vim の基本、ylog の全操作を順に覚え、できたら次へ進みます。途中でやめても続きから再開でき、章ごとに復習できます。練習中は gB で1つ戻れます。',
      'Tutorial: ' .. total .. ' steps. Setup, the structured-journaling method, Vim basics and every ylog action, one by one; you move on when you can do it. Stop any time and continue later; review by lesson. gB goes back one step.') }
  if not settings.get('tutorial_done') and n > 0 then
    items[#items + 1] = { text = L('続きから', 'Continue'), right = n .. '/' .. total,
      desc = L('前にやめた所から続けます。', 'Continue where you stopped.'),
      action = function() M.start({ from = n }) end }
  end
  items[#items + 1] = { text = L('もういちどチュートリアル', 'Tutorial again'),
    short = L('最初からやり直します。本物のノートには触りません。', 'Start over. Your real notes are not touched.'),
    desc = L('初期設定から全部やり直します。練習用のノートも作り直します。本物のノートには触りません。', 'Start over from the setup. Practice notes are recreated. Your real notes are not touched.'),
    action = function() M.start({ fresh = true }) end }
  for ci, c in ipairs(CH) do
    items[#items + 1] = { text = L('復習: ', 'Review: ') .. L(c[1], c[2]),
      desc = L('この項目だけをやります。全体の進み具合は変わりません。', 'Do just this lesson. Your overall progress is not changed.'),
      action = function() M.start({ review = ci }) end }
  end
  return items
end

return M
