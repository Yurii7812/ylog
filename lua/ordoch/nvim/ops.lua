-- タグ・リンク・リプライ・名前の変更（Neovim 版）。中身の計算は core、ここは画面とのつなぎ。
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local edit = require('ordoch.core.edit')
local text = require('ordoch.core.text')
local Index = require('ordoch.core.index')
local store = require('ordoch.nvim.store')
local picker = require('ordoch.nvim.picker')
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api

---------------------------------------------------------------------------
-- 単位（ノート自体・ブロック・小ブロック）
---------------------------------------------------------------------------
--- カーソルの所の単位。{ file, level, line（見出しの行・ノート自体はタイトルの行）, name }
--- 決まり: カーソルを含む一番小さい単位（### の中なら小ブロック、## の中ならブロック、それ以外はノート自体）
function M.unit_at_cursor()
  local buf = api.nvim_get_current_buf()
  local file = store.file_of_buf(buf)
  local lnum = api.nvim_win_get_cursor(0)[1]
  if not file and require('ordoch.nvim.go').state[buf] then
    file, lnum = require('ordoch.nvim.go').file_pos(buf, lnum)
  end
  if not file then return nil end
  local lines = store.read(file)
  local doc = parse.parse(lines)
  local block, sub = parse.at(doc, lnum)
  if sub then return { file = file, level = 3, line = sub.line, name = sub.name, buf = buf } end
  if block and block.kind == 'block' then
    return { file = file, level = 2, line = block.line, name = block.name, buf = buf }
  end
  if doc.title then return { file = file, level = 1, line = doc.title.line, name = nil, buf = buf } end
  return nil
end

-- 見出しの名前を書き換えた行
local function heading_with_name(line, name)
  local hashes = line:match('^ ? ? ?(#+)')
  return hashes .. ' ' .. name
end

--- 名前の無い単位に、本文の冒頭から名前を付ける（リンク・リプライされる時）。同じノートの中で重ならないようにする
function M.ensure_name(file, unit_line)
  local lines = store.read(file)
  local doc = parse.parse(lines)
  local h = doc.headings[unit_line]
  if not h or h.level == 1 or h.name then return h and h.name end
  local note = Index.summarize(file, lines)
  local u
  for _, x in ipairs(note.units) do if x.line == unit_line then u = x end end
  -- 表示用のタイトルと同じ決まり（text.title）。リンクの書式を壊す記号は除く
  -- 本文が無い（名前にできる文字が無い）なら、見出しには何も足さない（「名前なし」のような仮の名前は書かない）
  local base = ((u and u.excerpt or ''):gsub('^→ ', ''):gsub('[%[%]%(%)#]', ''):gsub('%s+$', ''))
  if base == '' then return nil end
  local taken = {}
  for _, x in ipairs(note.units) do if x.name then taken[x.name] = true end end
  local name, n = base, 2
  while taken[name] do name = base .. '(' .. n .. ')'; n = n + 1 end
  lines[unit_line] = heading_with_name(lines[unit_line], name)
  store.write(file, lines)
  return name
end

---------------------------------------------------------------------------
-- 関係を足す・外す
---------------------------------------------------------------------------
--- 版（I-3 ◐）: 同じ名前の結論・構成を、同じ整理グループに新しく登録したら、新しい方の名前に -2、-3 を付ける
--- （最初は番号なし。本体は書き続けられる。名前は元の名前から数える）
local function version_name(file, unit_line, gfile, role)
  local roles = require('ordoch.nvim.roles')
  if role ~= roles.CONCLUSION and role ~= roles.STRUCTURE then return end
  local idx = store.refresh()
  local n = idx.notes[file]
  local unit
  for _, u in ipairs(n and n.units or {}) do if u.line == unit_line then unit = u end end
  if not unit or unit.level < 2 or not unit.name then return end
  local base = unit.name:gsub('%-%d+$', '')
  local same = 0
  for _, m in ipairs(idx:members(gfile)) do
    if m.role == role and m.unit.name and not (m.note.file == file and m.unit.line == unit_line)
      and m.unit.name:gsub('%-%d+$', '') == base then same = same + 1 end
  end
  if same == 0 then return end
  local new = base .. '-' .. (same + 1)
  if new == unit.name then return end
  local lines = store.read(file)
  lines[unit_line] = string.rep('#', unit.level) .. ' ' .. new
  store.write(file, lines)
  M.rename_everywhere(file, unit.name, new)
end

local function add_rel(file, unit_line, r)
  local lines = store.read(file)
  local new, at = rel.add(lines, unit_line, r)
  if at then
    store.write(file, new)
    if r.kind == 'tag' and r.role then version_name(file, unit_line, r.file, r.role) end
  end
  return at
end

M.add_rel = function(file, unit_line, r) return add_rel(file, unit_line, r) end

--- file の見出し unit_line の下の、グループ gfile への tag を、to へ付け替える（to が nil なら外す）
function M.retag(file, unit_line, gfile, to)
  local lines = store.read(file)
  if not lines then return end
  local rels = rel.rels_at(lines, unit_line)
  local changed = false
  local has_to = false
  for _, r in ipairs(rels) do if to and r.kind == 'tag' and r.file == to then has_to = true end end
  for i = #rels, 1, -1 do
    local r = rels[i]
    if r.kind == 'tag' and r.file == gfile then
      if to and not has_to then
        lines[r.line] = rel.format_line(M.tag_rel(to))
        has_to = true
      else
        lines = rel.remove_line(lines, r.line)
      end
      changed = true
    end
  end
  if changed then store.write(file, lines) end
end

--- グループを作る（なければ）。名前は全体で一意（空白・全角半角・大文字小文字は同じとみなす）。
--- parent があれば、その小グループとして作る。ファイル名を返す。使えない名前なら nil
function M.ensure_group(name, parent)
  local idx = store.refresh()
  name = vim.trim(name or '')
  if name == '' then return nil end
  if name:find('[/|%[%]]') then
    vim.notify(require('ordoch.nvim.i18n').t('グループの名前に / | [ ] は使えません'), vim.log.levels.WARN)
    return nil
  end
  local function has_task_root()
    for _, g in ipairs(idx:groups()) do if g.task then return true end end
    return false
  end
  if parent and idx:is_organize(parent) then
    vim.notify(require('ordoch.nvim.i18n').t('整理グループの中には、グループを作れません'), vim.log.levels.WARN)
    return nil
  end
  local is_task = Index.norm(name) == Index.norm('タスク')
  local found = idx:find_group(name)
  if found then
    -- 「タスク」という名前の既存グループに、まだ印が無ければ付ける（印のあるグループが無い時だけ）
    if is_task and not has_task_root() then
      local lines = store.read(found)
      table.insert(lines, 3, 'task: true')
      store.write(found, lines)
    end
    return found
  end
  found = store.new_name()
  local lines = { '---', 'type: group', '---', '# ' .. name }
  if is_task and not has_task_root() then table.insert(lines, 3, 'task: true') end
  if parent and idx.notes[parent] then
    lines[#lines + 1] = rel.format_line({ kind = 'tag', text = idx.notes[parent].title, file = parent })
  end
  store.create(found, lines)
  return found
end

local function tag_rel(gfile, role)
  local idx = store.index
  local r = { kind = 'tag', text = idx.notes[gfile].title, file = gfile }
  if idx:is_check(gfile) then r.check = false end
  if role and role ~= '' then r.role = role end
  return r
end

--- 親 gfile の整理グループ（名前は <親><接尾辞>）。無ければ作る。整理グループの中には作れない
function M.organize_group(parent)
  local idx = store.refresh()
  if not idx.notes[parent] or idx:is_organize(parent) then return nil end
  local found = idx:organize_of(parent)
  if found then return found end
  local name = idx.notes[parent].title .. require('ordoch.nvim.roles').suffix()
  local same = idx:find_group(name)
  if same then return same end
  local file = store.new_name()
  store.create(file, { '---', 'type: group', 'organize: ' .. parent, '---', '# ' .. name,
    rel.format_line({ kind = 'tag', text = idx.notes[parent].title, file = parent }) })
  store.refresh()
  return file
end

--- 役割の縦の一覧。数字キー（1〜9）で決める・10 以上は数字で動いて Enter。
--- 登録した役割だけ r（名前変更）・d（削除）。決めたら on_pick(役割 または nil)
function M.pick_role(on_pick)
  local roles = require('ordoch.nvim.roles')
  local T = require('ordoch.nvim.i18n').t
  local function build()
    local items = { { text = T('役割なし'), role = false } }
    items[#items + 1] = { text = roles.label(roles.STRUCTURE), role = roles.STRUCTURE }
    items[#items + 1] = { text = roles.label(roles.CONCLUSION), role = roles.CONCLUSION }
    for _, r in ipairs(roles.registered()) do items[#items + 1] = { text = r, role = r, registered = true } end
    items[#items + 1] = { text = T('＋追加'), add = true }
    for i, it in ipairs(items) do it.text = (i < 10 and tostring(i) or ' ') .. ' ' .. it.text end
    return items
  end
  local items = build()
  local function again() vim.schedule(function() M.pick_role(on_pick) end) end
  local function decide(it)
    if not it then return end
    if it.add then
      vim.ui.input({ prompt = T('登録する役割の名前') .. ': ' }, function(x)
        again(x and roles.register(x))
      end)
      return
    end
    on_pick(it.role or nil)
  end
  local keys = {}
  for n = 1, 9 do
    keys[tostring(n)] = function(_, p) local it = items[n]; if it then p.close(); vim.schedule(function() decide(it) end) end end
  end
  keys.r = function(it, p)
    if not it or not it.registered then return end
    p.close()
    vim.ui.input({ prompt = T('新しい名前') .. ': ', default = it.role }, function(x)
      if x then roles.rename(it.role, x) end
      again()
    end)
  end
  keys.d = function(it, p)
    if not it or not it.registered then return end
    p.close()
    vim.ui.input({ prompt = T('「') .. it.role .. T('」を削除しますか（yes）') .. ': ' }, function(x)
      if x and vim.trim(x):lower() == 'yes' then roles.remove(it.role) end
      again()
    end)
  end
  picker.open({
    no_input = true,
    help = { T('1-9 決める'), 'Enter ' .. T('決める'), 'r ' .. T('名前変更'), 'd ' .. T('削除'), 'Esc ' .. T('やめる') },
    items = function() return items end,
    keys = keys,
    on_choose = function(it) decide(it) end,
  })
end

--- グループを選ぶ（無い名前なら作る）。on_choose(gfile, role)
--- 打って絞る。Enter = 決める。→ = そのグループの中へ入る（← で1つ上へ）。中で名前を打って Enter = 今いるグループの小グループとして新しく作る。
--- 中の画面は「整理」と小グループだけ。整理を選ぶと <グループ>-整理 に入る（Enter で役割なし・→ か Ctrl+S で役割を選ぶ）。
--- Ctrl+S は、選んでいるグループ（無ければ今いるグループ・打った名前）の整理グループに入れる役割の一覧
function M.pick_group(on_choose, opts)
  opts = opts or {}
  local idx = store.refresh()
  local T = require('ordoch.nvim.i18n').t
  local cwd
  local function help_top() return { 'Enter 決める（無ければ作る）', '→ 中へ', 'Ctrl+S 整理へ', '↑↓ 選ぶ', 'Tab 候補を入れる', 'Esc やめる' } end
  local function help_in() return { '▸ ' .. idx.notes[cwd].title, 'Enter 決める（打てば新しい小グループ）', '→ 中へ', '← 1つ上へ', 'Ctrl+S 役割', 'Esc やめる' } end
  local function with_role(parent)
    -- 整理グループを用意してから、役割を選ぶ
    if not parent then return end
    M.pick_role(function(role)
      local og = M.organize_group(parent)
      if not og then return end
      store.refresh()
      on_choose(og, role)
    end)
  end
  picker.open({
    prompt = opts.prompt or 'タグ: ',
    help = help_top(),
    items = function(q)
      local out = {}
      local q2 = vim.trim(q)
      if cwd then
        local want = Index.norm(q2)
        if not idx:is_organize(cwd) and (want == '' or Index.norm(T('整理')):find(want, 1, true)) then
          out[#out + 1] = { icon = 'organize', text = T('整理'), organize = cwd }
        end
        for _, g in ipairs(idx:subgroups(cwd)) do
          if not g.organize and (want == '' or Index.norm(g.title):find(want, 1, true)) then
            out[#out + 1] = { icon = 'group', text = g.title, title = g.title, data = g.file }
          end
        end
      else
        for _, h in ipairs(idx:candidates(q, { groups = true })) do
          local it = { icon = idx:is_organize(h.note.file) and 'organize' or 'group', text = idx:group_label(h.note.file), title = h.note.title, fill = h.note.title, data = h.note.file }
          -- 名前がぴったり同じものを先頭に（Enter・Ctrl+S が、打った名前のグループに効くように）
          if Index.norm(h.note.title) == Index.norm(q2) then table.insert(out, 1, it) else out[#out + 1] = it end
        end
      end
      if q2 ~= '' then
        local exact = false
        for _, it in ipairs(out) do if it.title and Index.norm(it.title) == Index.norm(q2) then exact = true end end
        if not exact and not (cwd and idx:is_organize(cwd)) then out[#out + 1] = { icon = 'group', text = q2, detail = T('新しく作る'), new = q2 } end
      end
      return out
    end,
    enter = function(item, p)
      if item.organize then
        p.close()
        return vim.schedule(function() with_role(item.organize) end)
      end
      if not item.data or idx:is_organize(item.data) then return end -- 整理グループは末端（中へは入れない）
      cwd = item.data
      p.set_help(help_in())
      p.reset()
    end,
    ikeys = {
      ['<C-s>'] = function(item, p, q)
        local parent
        if item and item.organize then parent = item.organize
        elseif item and item.data then parent = item.data
        elseif item and item.new then parent = M.ensure_group(item.new, cwd)
        else parent = cwd end
        if parent and idx:is_organize(parent) then parent = idx.notes[parent].organize end
        p.close()
        vim.schedule(function() with_role(parent) end)
      end,
    },
    leave = function(p)
      if not cwd then return end
      local from = cwd
      cwd = idx.notes[cwd] and idx.notes[cwd].parents[1] or nil
      p.set_help(cwd and help_in() or help_top())
      p.reset()
      -- 出てきたグループの上に印を戻す（そのまま Enter で、そのグループ自身に決められる）
      for i, it in ipairs(p.items) do if it.data == from then p.sel = i end end
      p.refresh()
    end,
    on_choose = function(item)
      if not item then return end
      if item.organize then
        local og = M.organize_group(item.organize)
        if not og then return end
        store.refresh()
        return on_choose(og, nil)
      end
      -- 中で新しい名前を打ったら、今いるグループの小グループとして作る
      local gfile = item.new and M.ensure_group(item.new, cwd) or item.data
      if not gfile then return end
      store.refresh()
      on_choose(gfile)
    end,
  })
end
M.tag_rel = function(gfile, role) return tag_rel(gfile, role) end

--- gt: カーソルの単位にタグを付ける
function M.tag()
  local unit = M.unit_at_cursor()
  if not unit then return end
  M.save_current()
  M.pick_group(function(gfile, role) add_rel(unit.file, unit.line, tag_rel(gfile, role)) end)
end

--- 選んだ範囲（v / V）にかかっているブロック・小ブロックの全部にタグを付ける（gt を選択範囲で押した時）
function M.tag_range()
  local buf = api.nvim_get_current_buf()
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  if a > b then a, b = b, a end
  vim.cmd('normal! \27')
  local file = store.file_of_buf(buf)
  local go = require('ordoch.nvim.go')
  local items, seen = {}, {}
  for row = a, b do
    local f, l = file, row
    if not f and go.state[buf] then f, l = go.file_pos(buf, row) end
    if f then
      local doc = parse.parse(store.read(f))
      local block, sub = parse.at(doc, l)
      local u = (sub and { file = f, line = sub.line }) or (block and block.kind == 'block' and { file = f, line = block.line })
      if u and not seen[f .. ':' .. u.line] then seen[f .. ':' .. u.line] = true; items[#items + 1] = u end
    end
  end
  if #items == 0 then return end
  M.save_current()
  M.pick_group(function(gfile, role)
    table.sort(items, function(x, y) if x.file ~= y.file then return x.file < y.file end return x.line > y.line end)
    for _, u in ipairs(items) do add_rel(u.file, u.line, tag_rel(gfile, role)) end
  end)
end

--- gT: 所属の編集。対象は、ジャーナル = 選んだブロック（無ければカーソルのブロック）、グループ画面 = 選んだグループ（無ければ今のグループ）。
--- 一覧に出るのは、対象の全部に付いているタグだけ（小ブロックは大ブロックのタグを引き継がない）。
--- x 外す / a 足す（gt と同じ選択画面。全部に同じタグを足す）/ r 替える。自分・自分の下を親にする操作は弾く
function M.edit_tags()
  local buf = api.nvim_get_current_buf()
  local go = require('ordoch.nvim.go')
  local views = require('ordoch.nvim.views')
  local targets = {}
  if go.state[buf] then
    local sel = require('ordoch.nvim.go_sel')
    go.save(buf)
    for _, u in ipairs(sel.materialize(sel.targets(buf, true))) do targets[#targets + 1] = { file = u.file, line = u.line } end
    sel.clear_all()
  elseif views.kind[buf] then
    targets = views.parent_targets(buf)
  else
    local unit = M.unit_at_cursor()
    if unit then M.save_current(); targets = { { file = unit.file, line = unit.line } } end
  end
  if #targets == 0 then return end
  -- 下の行から書く（行番号がずれないように）
  table.sort(targets, function(a, b) if a.file ~= b.file then return a.file < b.file end return a.line > b.line end)
  local function common()
    local count, order, first = {}, {}, {}
    for _, t in ipairs(targets) do
      local seen = {}
      for _, r in ipairs(rel.rels_at(store.read(t.file) or {}, t.line)) do
        local k = r.kind == 'tag' and r.file or (r.kind == 'notag' and '-' or nil)
        if k and not seen[k] then
          seen[k] = true
          if not count[k] then count[k] = 0; order[#order + 1] = k; first[k] = r end
          count[k] = count[k] + 1
        end
      end
    end
    local out = {}
    local idx = store.index
    for _, k in ipairs(order) do
      if count[k] == #targets then
        local r = first[k]
        local name = r.kind == 'tag' and ((idx.notes[r.file] and idx.notes[r.file].title) or r.text) or require('ordoch.nvim.i18n').t('分類不要')
        out[#out + 1] = { icon = r.kind == 'tag' and 'tag' or 'notag', text = name, data = { key = k, kind = r.kind, file = r.file } }
      end
    end
    return out
  end
  local function remove(ds)
    for _, t in ipairs(targets) do
      local lines = store.read(t.file) or {}
      local rs = rel.rels_at(lines, t.line)
      table.sort(rs, function(x, y) return x.line > y.line end)
      for _, r in ipairs(rs) do
        for _, d in ipairs(ds) do
          if (d.kind == 'tag' and r.kind == 'tag' and r.file == d.file) or (d.kind == 'notag' and r.kind == 'notag') then
            lines = rel.remove_line(lines, r.line)
          end
        end
      end
      store.write(t.file, lines)
    end
  end
  local function add(gfile)
    local blocked = 0
    for _, t in ipairs(targets) do
      if t.group and require('ordoch.nvim.views').is_descendant(store.index, gfile, t.file) then
        blocked = blocked + 1
      else
        local has = false
        for _, r in ipairs(rel.rels_at(store.read(t.file) or {}, t.line)) do if r.kind == 'tag' and r.file == gfile then has = true end end
        if not has then M.add_rel(t.file, t.line, tag_rel(gfile)) end
      end
    end
    if blocked > 0 then vim.notify(require('ordoch.nvim.i18n').f('%d 件は、自分自身・自分の下を親にする操作のため、動かしませんでした', blocked), vim.log.levels.INFO) end
  end
  local function after()
    store.refresh()
    views.refresh_view(buf)
  end
  local p
  p = picker.open({
    no_input = true,
    multi = true,
    empty = '（タグなし）',
    help = { 'x 外す', 'a 足す', 'r 替える', 'Space 選ぶ', 'Enter グループを開く', 'Esc 閉じる' },
    items = function() return common() end,
    keys = {
      x = function(item, pk)
        local ds = {}
        for i in pairs(pk.marked) do ds[#ds + 1] = pk.items[i].data end
        if #ds == 0 and item then ds = { item.data } end
        if #ds == 0 then return end
        remove(ds)
        pk.refresh()
        after()
      end,
      a = function(_, pk)
        pk.close()
        vim.schedule(function() M.pick_group(function(gfile) add(gfile); after() end, { prompt = '足す: ' }) end)
      end,
      r = function(item, pk)
        if not item or not item.data.file then return end
        local from = item.data
        pk.close()
        vim.schedule(function()
          M.pick_group(function(gfile)
            if gfile ~= from.file then add(gfile); remove({ from }) end
            after()
          end, { prompt = '替える先: ' })
        end)
      end,
    },
    on_choose = function(item)
      if item and item.data.file then require('ordoch.nvim.views').open_group(item.data.file) end
    end,
  })
  return p
end

--- gA: 目の前の所属（tag の行）に、そのグループの中だけの表示名を付ける。元のタイトルは変えない。空にすると消える
function M.edit_alias()
  local buf = api.nvim_get_current_buf()
  local views = require('ordoch.nvim.views')
  local file, line, gfile
  local row = (views.rows[buf] or {})[api.nvim_win_get_cursor(0)[1]]
  if views.kind[buf] and row then
    gfile = views.kind[buf]
    if gfile == 'index' then return end
    if row.member then file, line = row.member.note.file, row.member.unit.line
    elseif row.group and not row.up then
      file, line = row.group, views.title_line_of(row.group)
    end
  else
    local unit = M.unit_at_cursor()
    if not unit then return end
    M.save_current()
    file, line = unit.file, unit.line
    -- カーソルが tag の行の上ならそのグループ。そうでなければ、1つしか無い時だけそれ
    local cur_line = api.nvim_win_get_cursor(0)[1]
    local lines = require('ordoch.nvim.links').reveal(buf)
    local on = lines[cur_line] and rel.parse_line(lines[cur_line])
    if on and on.kind == 'tag' then gfile = on.file
    else
      local tags = {}
      for _, r in ipairs(rel.rels_at(store.read(file) or {}, line)) do if r.kind == 'tag' then tags[#tags + 1] = r end end
      if #tags == 1 then gfile = tags[1].file end
    end
  end
  if not (file and line and gfile) then
    return vim.notify(require('ordoch.nvim.i18n').t('表示名を付ける所属（tag の行）の上で押します'), vim.log.levels.WARN)
  end
  local lines = store.read(file) or {}
  local target
  for _, r in ipairs(rel.rels_at(lines, line)) do if r.kind == 'tag' and r.file == gfile then target = r end end
  if not target then return end
  vim.ui.input({ prompt = require('ordoch.nvim.i18n').t('このグループの中での表示名: '), default = target.alias or '' }, function(name)
    if name == nil then return end
    name = vim.trim(name):gsub('[|%[%]]', '')
    local fresh = store.read(file) or {}
    local r = rel.parse_line(fresh[target.line] or '')
    if not (r and r.kind == 'tag' and r.file == gfile) then return end
    r.alias = name ~= '' and name or nil
    fresh[target.line] = rel.format_line(r)
    store.write(file, fresh)
    store.refresh()
    views.refresh_view(buf)
  end)
end

---------------------------------------------------------------------------
-- リンク・リプライ
---------------------------------------------------------------------------
local function unit_items(idx, q, with_groups)
  local out = {}
  for _, h in ipairs(idx:candidates(q, { units = true, groups = with_groups })) do
    if h.kind == 'group' then
      out[#out + 1] = { icon = 'group', text = idx:group_label(h.note.file), data = h }
    else
      local n, u = h.note, h.unit
      local icon = u.level == 1 and (n.kind == 'diary' and 'diary' or 'note') or nil
      local label = Index.label(n, u)
      local detail = (u.level == 1 or not u.name) and '' or u.excerpt
      if n.kind == 'diary' and u.level > 1 then detail = (detail ~= '' and detail .. '  ' or '') .. n.date:sub(6):gsub('%-', '/') end
      local mark = u.level == 2 and '## ' or (u.level == 3 and '### ' or '')
      out[#out + 1] = { icon = icon, text = mark .. label, detail = detail, data = h }
    end
    if #out >= 200 then break end
  end
  return out
end

--- 行き先 h（候補）へのリンクの {text, file, anchor}。名前の無いブロックには名前を付ける
local function resolve_target(h)
  if h.kind == 'group' then
    return { text = store.index.notes[h.note.file].title, file = h.note.file }
  end
  local n, u = h.note, h.unit
  if u.level == 1 then return { text = n.title, file = n.file } end
  local name = u.name or M.ensure_name(n.file, u.line)
  if not name then return { text = n.title, file = n.file } end -- 名前にできる本文がまだ無い: ノートへのリンク
  return { text = name, file = n.file, anchor = name }
end
M.resolve_target = resolve_target

--- buf の pos（カーソル）の文字の後ろに、h（索引の当たり）へのリンクを入れる
function M.insert_link(buf, win, pos, h)
  local t = resolve_target(h)
  local line = api.nvim_buf_get_lines(buf, pos[1] - 1, pos[1], false)[1]
  -- カーソルの文字の後ろに入れる（空の行なら先頭）。行き先は文字から外して持つ（links.lua）
  local col = #line == 0 and 0 or (pos[2] + #vim.fn.strcharpart(line:sub(pos[2] + 1), 0, 1))
  local n = links.insert(buf, pos[1] - 1, col, t.text, t.file, t.anchor)
  if api.nvim_win_is_valid(win) then api.nvim_win_set_cursor(win, { pos[1], col + n - 1 }) end
  require('ordoch.nvim.render').render(buf)
end

--- gl: カーソルの所にリンクを入れる
function M.link()
  M.save_current()
  local idx = store.refresh()
  local win = api.nvim_get_current_win()
  local buf = api.nvim_get_current_buf()
  local pos = api.nvim_win_get_cursor(win)
  picker.open({
    prompt = 'リンク: ',
    help = { 'Enter リンク', '↑↓ 選ぶ', 'Esc やめる' },
    items = function(q) return unit_items(idx, q, true) end,
    on_choose = function(item)
      if not item then return end
      M.insert_link(buf, win, pos, item.data)
    end,
  })
end

--- リプライのブロックを作る（行き先 t へ・タグを引き継ぐ）。buf の after 行の後ろに作り、書き始める
local function make_reply(buf, after, t, tags)
  local lines = links.reveal(buf)
  local plan = edit.sep_after(lines, after, 2)
  -- 区切りのすぐ下に reply とタグの行を入れる
  local ins = {}
  for _, l in ipairs(plan.insert) do ins[#ins + 1] = l end
  local hpos
  for i, l in ipairs(ins) do if l == '##' then hpos = i end end
  local relines = { rel.format_line({ kind = 'reply', text = t.text, file = t.file, anchor = t.anchor }) }
  for _, r in ipairs(tags) do relines[#relines + 1] = rel.format_line(r) end
  for i = #relines, 1, -1 do table.insert(ins, hpos + 1, relines[i]) end
  api.nvim_buf_set_lines(buf, plan.after, plan.after, false, ins)
  api.nvim_win_set_cursor(0, { plan.cursor + #relines, 0 })
  vim.cmd('startinsert')
end

-- 行き先の単位のタグ（引き継ぐもの）。チェックは「まだ」に戻す
local function inherited_tags(h)
  local out = {}
  if h.kind ~= 'unit' then return out end
  for _, r in ipairs(h.unit.rels) do
    if r.kind == 'tag' then
      local c
      if r.check ~= nil then c = false end -- （x and false or nil は、いつも nil になる）
      out[#out + 1] = { kind = 'tag', text = r.text, file = r.file, check = c }
    end
  end
  return out
end

-- カーソルのブロックの最後の行（ここの後ろにリプライを作る）
local function end_of_current_block(buf)
  local lines = links.reveal(buf)
  local doc = parse.parse(lines)
  local block = parse.at(doc, api.nvim_win_get_cursor(0)[1])
  local last = block and block.last or #lines
  while last > 1 and lines[last]:match('^%s*$') do last = last - 1 end
  return last
end

M.inherited_tags = inherited_tags

--- ファイル file の見出しの行 line の名前
function M.name_at(file, line)
  local doc = parse.parse(store.read(file) or {})
  local h = doc.headings[line]
  return h and h.name
end

--- 今のブロックの後ろに、h へのリプライを書き始める
function M.reply_here(buf, h)
  make_reply(buf, end_of_current_block(buf), resolve_target(h), inherited_tags(h))
end

--- h へのリプライを、今日の日記の最後に書き始める
function M.reply_today_to(h)
  local tags = inherited_tags(h)
  local t = resolve_target(h)
  local tbuf = require('ordoch.nvim.app').open_today()
  make_reply(tbuf, api.nvim_buf_line_count(tbuf), t, tags)
end

--- カーソルの単位を、索引の当たりの形 { kind='unit', note, unit } で
function M.hit_at_cursor()
  local go = require('ordoch.nvim.go')
  local b = api.nvim_get_current_buf()
  if go.state[b] then return go.hit_at_cursor(b) end
  local unit = M.unit_at_cursor()
  if not unit then return nil end
  M.save_current()
  local idx = store.refresh()
  local n = idx.notes[unit.file]
  if not n then idx:update(unit.file); n = idx.notes[unit.file] end
  if not n then return nil end
  local u
  for _, x in ipairs(n.units) do if x.line == unit.line then u = x end end
  if not u then u = n.units[1] end
  return { kind = 'unit', note = n, unit = u }
end

--- gr: リプライ先を選んで、今のブロックの後ろにリプライを書き始める
function M.reply()
  M.save_current()
  local idx = store.refresh()
  local buf = api.nvim_get_current_buf()
  picker.open({
    prompt = 'リプライ: ',
    help = { 'Enter リプライ', '↑↓ 選ぶ', 'Esc やめる' },
    items = function(q) return unit_items(idx, q, false) end,
    on_choose = function(item)
      if not item then return end
      M.reply_here(buf, item.data)
    end,
  })
end

--- gr: 「続き」を書く。続き元のブロックを選んで（先頭はカーソルのブロック）、今日の日記の最後に、そのリプライとして書き始める
function M.continue_pick()
  M.save_current()
  local idx = store.refresh()
  local here = M.hit_at_cursor()
  picker.open({
    prompt = '続き: ',
    help = { 'Enter 続きを書く', '↑↓ 選ぶ', 'Esc やめる' },
    items = function(q)
      local list = unit_items(idx, q, false)
      if here and vim.trim(q) == '' and here.kind == 'unit' then
        for i, it in ipairs(list) do
          local d = it.data
          if d.kind == 'unit' and d.note.file == here.note.file and d.unit.line == here.unit.line then
            table.remove(list, i); table.insert(list, 1, it); break
          end
        end
      end
      return list
    end,
    on_choose = function(item)
      if not item then return end
      M.reply_today_to(item.data)
    end,
  })
end

--- ]c / [c: 連なりの一番先 / 最初のブロックへ飛ぶ
function M.chain_jump(dir)
  local unit = M.unit_at_cursor()
  if not unit then return end
  local n, u = require('ordoch.nvim.render').chain_edge(unit.file, unit.line, dir)
  if not n then
    vim.notify(require('ordoch.nvim.i18n').t('連なりがありません'), vim.log.levels.INFO)
    return
  end
  M.open_line(n.file, u.line or u.first)
end

--- gR: カーソルの単位へのリプライを、今日の日記の最後に書き始める
function M.reply_today()
  local h = M.hit_at_cursor()
  if h then M.reply_today_to(h) end
end

---------------------------------------------------------------------------
-- 開く（Enter）
---------------------------------------------------------------------------
--- file の見出し anchor（nil ならノートの先頭）を開く
--- ノートを開いて、その行へ
--- gu: 上（親）へ行く。親が複数なら、ポップアップで選ぶ。
---   グループの画面 → 親のグループ（無ければ Index）/ ブロック → リプライ元 / 資料（日記でもグループでもないノート）→ ジャーナル
function M.go_up()
  local buf = api.nvim_get_current_buf()
  local views = require('ordoch.nvim.views')
  local idx = store.refresh()
  local choices = {}
  local function choose(list)
    if #list == 0 then return vim.notify(require('ordoch.nvim.i18n').t('上がありません'), vim.log.levels.INFO) end
    if #list == 1 then return list[1].go() end
    picker.open({
      no_input = true,
      help = { 'Enter ' .. require('ordoch.nvim.i18n').t('上へ'), 'Esc ' .. require('ordoch.nvim.i18n').t('やめる') },
      items = function() return list end,
      on_choose = function(it) if it then it.go() end end,
    })
  end
  local kind = views.kind[buf]
  if kind == 'index' then return end
  if kind then
    local g = idx.notes[kind]
    for _, p in ipairs(g and g.parents or {}) do
      choices[#choices + 1] = { icon = 'group', text = idx:group_label(p), go = function() views.open_group(p) end }
    end
    if #choices == 0 then return views.open_index() end
    return choose(choices)
  end
  local unit = M.unit_at_cursor()
  local file = unit and unit.file or store.file_of_buf(buf)
  local n = file and idx.notes[file]
  if not n then return end
  -- リプライ元（reply: の相手）
  if unit then
    for _, u in ipairs(n.units) do
      if u.line == unit.line then
        for _, r in ipairs(u.rels or {}) do
          if r.kind == 'reply' then
            local pn, pu = idx:find_unit(r.file, r.anchor)
            if pn and pu then
              choices[#choices + 1] = { icon = 'reply', text = Index.label(pn, pu), go = function() M.open_line(pn.file, pu.line or pu.first) end }
            end
          end
        end
      end
    end
  end
  if #choices == 0 and n.kind == 'note' then
    -- 資料はジャーナルへ: その資料を指している日記のブロック。無ければ今日のジャーナル
    for _, b in ipairs(idx:backlinks(n.file, nil)) do
      if b.note.kind == 'diary' then
        local f, l = b.note.file, b.unit.line or b.unit.first
        choices[#choices + 1] = { icon = 'diary', text = Index.label(b.note, b.unit) .. (b.note.date and ('  ' .. b.note.date:sub(6):gsub('%-', '/')) or ''), go = function() M.open_line(f, l) end }
      end
    end
    if #choices == 0 then choices[1] = { icon = 'diary', text = require('ordoch.nvim.i18n').t('今日のジャーナル'), go = function() require('ordoch.nvim.app').open_today() end } end
  end
  choose(choices)
end

function M.open_line(file, line)
  vim.cmd("normal! m'")
  -- 日記は、その日だけの画面ではなく、日記の全部が続いた画面（gj と同じ）で開く。選んだ印を持ったまま r / l ができる
  local note = store.index and store.index.notes[file]
  if note and note.kind == 'diary' and require('ordoch.nvim.go').show_diary(file, line or 1, false) then
    require('ordoch.nvim.nav').show_cursor()
    return
  end
  vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file)))
  if line then pcall(api.nvim_win_set_cursor, 0, { line, 0 }) end
end

--- いまカーソルのある所（ファイルと、ファイルの行）。タグからグループを開く時に、自分の場所を探すのに使う
function M.cursor_origin()
  local buf = api.nvim_get_current_buf()
  local row = api.nvim_win_get_cursor(0)[1]
  local go = require('ordoch.nvim.go')
  if go.state[buf] then
    local f, l = go.file_pos(buf, row)
    if f then return { file = f, line = l } end
    return nil
  end
  local f = store.file_of_buf(buf)
  return f and { file = f, line = row } or nil
end

function M.open_target(file, anchor)
  if not store.index.notes[file] and not vim.uv.fs_stat(store.path(file)) then
    vim.notify(require('ordoch.nvim.i18n').t('リンク先がありません: ') .. file .. (anchor and ('#' .. anchor) or ''), vim.log.levels.WARN)
    return
  end
  local note = store.index.notes[file]
  if note and note.kind == 'group' then
    return require('ordoch.nvim.views').open_group(file, { focus = M.cursor_origin() })
  end
  vim.cmd("normal! m'")
  local diary = note and note.kind == 'diary'
  if not diary then vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file))) end
  local lines = diary and store.read(file) or links.reveal(api.nvim_get_current_buf())
  local doc = parse.parse(lines)
  local target
  if anchor then
    for l, h in pairs(doc.headings) do
      if h.name == anchor and (not target or l < target) then target = l end
    end
  end
  target = target or (doc.title and doc.title.line) or 1
  if diary then
    require('ordoch.nvim.go').show_diary(file, target, true)
  else
    api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd('normal! zt')
  end
end

--- Enter: カーソルの所のリンク・リプライ・タグを開く。無ければ false
function M.follow()
  local buf = api.nvim_get_current_buf()
  local c = api.nvim_win_get_cursor(0)
  if require('ordoch.nvim.images').open_at(buf, c[1] - 1) then return true end
  local m = links.at(buf, c[1] - 1, c[2])
  if m and m.d.kind == 'url' then vim.ui.open(m.d.url); return true end
  if m then M.open_target(m.d.file, m.d.anchor); return true end
  local ms = links.list(buf, c[1] - 1, c[1] - 1)
  if #ms == 1 and ms[1].d.kind == 'url' then vim.ui.open(ms[1].d.url); return true end
  if #ms == 1 then M.open_target(ms[1].d.file, ms[1].d.anchor); return true end
  -- まだ隠していない元の形（入力の直後など）
  local line = api.nvim_get_current_line()
  local col = c[2] + 1
  local r = rel.parse_line(line)
  if r and r.file then M.open_target(r.file, r.anchor); return true end
  if r then return true end
  local ls = rel.links_in(line)
  for _, l in ipairs(ls) do
    if col >= l.s and col <= l.e then M.open_target(l.file, l.anchor); return true end
  end
  if #ls == 1 then M.open_target(ls[1].file, ls[1].anchor); return true end
  return false
end

---------------------------------------------------------------------------
-- 名前の変更に合わせてリンクを書き換える（タイトル連動）
---------------------------------------------------------------------------
--- file の見出し old が new に変わった。vault 中のリンクの # を書き換え、文字が同じなら文字も変える
function M.rename_everywhere(file, old, new)
  local idx = store.refresh()
  for f, n in pairs(idx.notes) do
    local touches = false
    for _, u in ipairs(n.units) do
      for _, r in ipairs(u.rels) do if r.file == file and r.anchor == old then touches = true end end
      for _, l in ipairs(u.links) do if l.file == file and l.anchor == old then touches = true end end
    end
    if touches then
      local lines = store.read(f)
      local any = false
      for i, l in ipairs(lines) do
        local nl, ch = rel.rename_in_line(l, file, old, new)
        if ch then lines[i] = nl; any = true end
      end
      if any then store.write(f, lines) end
    end
  end
end

--- file のタイトルが old から new に変わった。ノートへのリンクの文字を直す（グループなら tag の文字も）
function M.retitle_everywhere(file, old, new)
  local idx = store.refresh()
  for f, n in pairs(idx.notes) do
    local touches = false
    for _, u in ipairs(n.units) do
      for _, r in ipairs(u.rels) do if r.file == file and r.anchor == nil and r.kind == 'reply' then touches = true end end
      for _, l in ipairs(u.links) do if l.file == file and l.anchor == nil then touches = true end end
    end
    if touches then
      local lines = store.read(f)
      local any = false
      for i, l in ipairs(lines) do
        local nl, ch = rel.retitle_in_line(l, file, old, new)
        if ch then lines[i] = nl; any = true end
      end
      if any then store.write(f, lines) end
    end
  end
  local n = idx.notes[file]
  if n and n.kind == 'group' then M.retext_groups() end
end

--- 見つかった改名（{ {file, kind, diffs} }。core/rename.lua）を vault 中に反映する
function M.apply_renames(list)
  for _, r in ipairs(list) do
    for _, d in ipairs(r.diffs) do
      if d.kind == 'heading' then
        M.rename_everywhere(r.file, d.old, d.new)
      elseif d.kind == 'title' then
        M.retitle_everywhere(r.file, d.old, d.new)
      end
    end
  end
end

--- グループの名前やパスが変わった時、tag の行の文字（パス）を全部直す
function M.retext_groups()
  local idx = store.refresh()
  for f, n in pairs(idx.notes) do
    local need = false
    for _, u in ipairs(n.units) do
      for _, r in ipairs(u.rels) do
        if r.kind == 'tag' and idx.notes[r.file] and idx.notes[r.file].title ~= r.text then need = true end
      end
    end
    if need then
      local lines = store.read(f)
      for i, l in ipairs(lines) do
        local r = rel.parse_line(l)
        if r and r.kind == 'tag' and idx.notes[r.file] then
          lines[i] = rel.retext_tag_line(l, r.file, idx.notes[r.file].title)
        end
      end
      store.write(f, lines)
    end
  end
end

-- 保存前の名前を覚えておき、保存の時に比べる（見出しの行に印を付けて行の移動を追う）
local track_ns = api.nvim_create_namespace('ordoch.track')
local tracked = {} -- バッファ → { [印の番号] = 名前 }
local tracked_title = {} -- バッファ → 保存した時のタイトル

function M.track(buf)
  api.nvim_buf_clear_namespace(buf, track_ns, 0, -1)
  local names = {}
  local lines = links.reveal(buf)
  local doc = parse.parse(lines)
  for l, h in pairs(doc.headings) do
    if h.level >= 2 and h.name then
      local id = api.nvim_buf_set_extmark(buf, track_ns, l - 1, 0, { invalidate = true, undo_restore = true })
      names[id] = h.name
    end
  end
  tracked[buf] = names
  tracked_title[buf] = doc.title and doc.title.text or nil
end

--- 保存の前に呼ぶ。名前が変わった見出しを見つけて、リンクを書き換える
function M.detect_renames(buf)
  local file = store.file_of_buf(buf)
  if not file then return end
  local names = tracked[buf] or {}
  local lines = links.reveal(buf)
  local doc = parse.parse(lines)
  local now = {}
  for _, h in pairs(doc.headings) do if h.name then now[h.name] = true end end
  local renames = {}
  for id, old in pairs(names) do
    local m = api.nvim_buf_get_extmark_by_id(buf, track_ns, id, { details = true })
    if m[1] and not (m[3] and m[3].invalid) then
      local h = doc.headings[m[1] + 1]
      if h and h.level >= 2 and h.name and h.name ~= old and not now[old] then
        renames[#renames + 1] = { old, h.name }
      end
    end
  end
  local title
  local t_old, t_new = tracked_title[buf], doc.title and doc.title.text or nil
  if t_old and t_new and t_old ~= '' and t_new ~= '' and t_old ~= t_new then title = { t_old, t_new } end
  return file, renames, title
end

---------------------------------------------------------------------------
-- gn: 資料（AI の答え・コピーした文章など）を、クリップボードの中身で新しいノートにして、ここにリンクを入れる
--   ・名前は聞く。最初の文字はクリップボードの最初の文（旧 the-note の自動の名前と同じ決まり）
--   ・リンクはカーソルの行の下（旧 the-note の gn と同じ）。範囲を選んで gn なら、選んだ文字が名前とリンク
--   ・クリップボードが空なら、空の資料を開いて書き始める
---------------------------------------------------------------------------
--- 貼った文章の最初の数行から、元の発言の日時を探す（2026-12-16 12:34 / 2026/12/16 12:34:56 など）。無ければ nil
function M.original_time(body)
  for i = 1, math.min(#body, 5) do
    local y, mo, d, h, mi, sec = body[i]:match('(%d%d%d%d)[%-/](%d%d?)[%-/](%d%d?)[ T]+(%d%d?):(%d%d):?(%d*)')
    if y then
      return ('%s-%02d-%02d %02d:%02d:%02d'):format(y, mo, d, h, mi, tonumber(sec) or 0)
    end
  end
end

--- gn: 新しいノートを作って開くだけ（名前を決める）
function M.new_note()
  M.save_current()
  vim.ui.input({ prompt = require('ordoch.nvim.i18n').t('ノートの名前: ') }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' then return end
    local file = store.new_name()
    store.create(file, { '# ' .. name, '' })
    vim.cmd("normal! m'")
    vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file)))
    api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(0), 0 })
    vim.cmd('startinsert')
  end)
end

--- gN: クリップボードの中身を貼った新しいノートを作る（名前を決める。いまの所にリンクを入れる）
function M.new_material(sel)
  local buf = api.nvim_get_current_buf()
  local win = api.nvim_get_current_win()
  local row = api.nvim_win_get_cursor(win)[1]
  local ok, clip = pcall(vim.fn.getreg, '+')
  clip = ok and clip or ''
  local body = vim.split(clip:gsub('\r', ''), '\n', { plain = true })
  while #body > 0 and vim.trim(body[#body]) == '' do table.remove(body) end
  while #body > 0 and vim.trim(body[1]) == '' do table.remove(body, 1) end
  local default = sel and sel.text or text.auto_name(body)
  vim.ui.input({ prompt = require('ordoch.nvim.i18n').t('資料の名前: '), default = default }, function(name)
    name = name and vim.trim(name) or ''
    if name == '' then return end
    local file = store.new_name()
    -- 外の資料の印: 取り込んだ時刻と、元の発言の時刻（分かれば）を別々に持つ。自分の文章と混ざらない
    local lines = { '---', 'source: external', 'imported: ' .. os.date('%Y-%m-%d %H:%M:%S') }
    local original = M.original_time(body)
    if original then lines[#lines + 1] = 'original: ' .. original end
    lines[#lines + 1] = '---'
    lines[#lines + 1] = '# ' .. name
    lines[#lines + 1] = ''
    for _, l in ipairs(body) do lines[#lines + 1] = l end
    store.create(file, lines)
    if not api.nvim_buf_is_valid(buf) then return end
    if sel then
      api.nvim_buf_set_text(buf, sel.row, sel.s, sel.row, sel.e, {})
      links.insert(buf, sel.row, sel.s, name, file, nil)
    else
      api.nvim_buf_set_lines(buf, row, row, false, { '' })
      links.insert(buf, row, 0, name, file, nil)
      if api.nvim_win_is_valid(win) then api.nvim_win_set_cursor(win, { row + 1, 0 }) end
    end
    require('ordoch.nvim.render').render(buf)
    M.save_current()
    if #body == 0 then
      vim.cmd("normal! m'")
      vim.cmd('edit ' .. vim.fn.fnameescape(store.path(file)))
      api.nvim_buf_set_lines(0, -1, -1, false, { '' })
      api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(0), 0 })
      vim.cmd('startinsert')
    else
      vim.notify(require('ordoch.nvim.i18n').f('資料「%s」を作りました（%d 行）', name, #body))
    end
  end)
end

--- 範囲を選んで gn（1行の中だけ）
function M.new_material_visual()
  local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
  vim.cmd('normal! \27')
  if a[2] ~= b[2] then return M.new_material(nil) end
  if a[3] > b[3] then a, b = b, a end
  local line = api.nvim_get_current_line()
  local e = b[3] - 1 + #vim.fn.strcharpart(line:sub(b[3]), 0, 1)
  local sel = { row = a[2] - 1, s = a[3] - 1, e = e, text = line:sub(a[3], e) }
  if vim.trim(sel.text) == '' then return end
  M.new_material(sel)
end

function M.save_current()
  require('ordoch.nvim.app').save(api.nvim_get_current_buf())
end

M._text = text
return M
