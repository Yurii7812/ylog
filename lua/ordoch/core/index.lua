-- vault 全体の索引（純粋な Lua）。ファイルが正式な保存場所で、索引はいつでも作り直せる写し。
-- 変わったファイル（更新時刻が違うもの）だけを読み直す。
--
-- fs: list(dir), read(path) -> 行の配列|nil, mtime(path) -> 数|nil
local parse = require('ordoch.core.parse')
local rel = require('ordoch.core.rel')
local text = require('ordoch.core.text')
local rename = require('ordoch.core.rename')

local M = {}
M.__index = M

function M.new(fs, vault)
  -- snaps: 改名を見つけるための前の形（core/rename.lua）。renames: ファイルの外からの変更で見つかった改名（使う側が取り出す）
  return setmetatable({ fs = fs, vault = vault, notes = {}, mtimes = {}, snaps = {}, renames = {} }, M)
end

--- 前の形のキャッシュを読む（rename.serialize の行）
function M:load_snapshots(lines)
  local snaps = rename.parse(lines)
  for f, s in pairs(snaps) do if not self.snaps[f] then self.snaps[f] = s end end
end

function M:snapshot_lines()
  return rename.serialize(self.snaps, self.mtimes)
end

--- 見つかった改名を取り出す（取り出したら空にする）。{ {file, kind, diffs} }
function M:take_renames()
  local r = self.renames
  self.renames = {}
  return r
end

local function created_of(file)
  return file:match('^(%d%d%d%d%d%d%d%d%d%d%d%d%d%d)') or file
end

-- 1つのノートを索引用にまとめる
function M.summarize(file, lines)
  local doc = parse.parse(lines)
  local fm = doc.frontmatter and doc.frontmatter.fields or {}
  -- 日記の印は先頭の `diary: 日付`。それが無くても、ファイル名が日付（YYYY-MM-DD.md）なら日記
  local fdate = file:match('^(%d%d%d%d%-%d%d%-%d%d)%.md$')
  local ddate = fm.diary or fdate
  local note = {
    file = file,
    title = doc.title and doc.title.text or file:gsub('%.md$', ''),
    kind = fm.type == 'group' and 'group' or (ddate and 'diary' or 'note'),
    date = ddate,
    by = fm.by, source = fm.source, chat = fm.chat, chat_at = fm.chat_at,
    organize = fm.organize, -- 整理グループの印（値は親のファイル名）
    task = fm.task == 'true', -- 「タスク」グループの印（この下にあるグループは、全部チェック付き）
    created = created_of(file),
    units = {},
  }
  local function body_lines(from, to)
    local out = {}
    for i = from, to do
      if lines[i] and not rel.parse_line(lines[i]) then out[#out + 1] = lines[i] end
    end
    return out
  end
  local function add_unit(u)
    -- 関係の行
    u.rels = {}
    if u.line then u.rels = (rel.rels_at(lines, u.line)) end
    -- 本文の中のリンク
    u.links = {}
    local stop = u.stop
    for i = u.first, stop do
      if lines[i] and not rel.parse_line(lines[i]) then
        for _, l in ipairs(rel.links_in(lines[i])) do
          l.line = i
          u.links[#u.links + 1] = l
        end
      end
    end
    local body = body_lines(u.body_first, u.body_last)
    u.excerpt = text.excerpt(body)
    -- 検索用（英字は小文字にそろえる）。リンクは画面に見える名前だけ（行き先の「….md#…」で当たらないように）
    u.search = (table.concat(body, '\n'):gsub('!?%[([^%]]*)%]%([^%)]*%)', '%1')):lower()
    note.units[#note.units + 1] = u
  end
  -- ノート自体（タイトルの関係の行と、先頭のブロック）
  local intro = doc.blocks[1]
  local tl = doc.title and doc.title.line or nil
  add_unit({ level = 1, line = tl, name = nil, first = tl or intro.first, stop = intro.last,
    body_first = intro.first, body_last = intro.subs[1] and intro.subs[1].line - 1 or intro.last })
  for _, s in ipairs(intro.subs) do
    add_unit({ level = 3, line = s.line, name = s.name, first = s.line, stop = s.last,
      body_first = s.line + 1, body_last = s.last })
  end
  for bi = 2, #doc.blocks do
    local b = doc.blocks[bi]
    add_unit({ level = 2, line = b.line, name = b.name, first = b.line,
      stop = b.subs[1] and b.subs[1].line - 1 or b.last,
      body_first = b.line + 1, body_last = b.subs[1] and b.subs[1].line - 1 or b.last })
    for _, s in ipairs(b.subs) do
      add_unit({ level = 3, line = s.line, name = s.name, first = s.line, stop = s.last,
        body_first = s.line + 1, body_last = s.last, parent_line = b.line })
    end
  end
  -- グループの親（タイトルの下の tag）
  note.parents = {}
  for _, r in ipairs(note.units[1].rels) do
    if r.kind == 'tag' then note.parents[#note.parents + 1] = r.file end
  end
  return note
end

--- 変わったファイルだけ読み直す
function M:refresh()
  local seen = {}
  for _, name in ipairs(self.fs.list(self.vault)) do
    if name:match('%.md$') then
      seen[name] = true
      local mt = self.fs.mtime(self.vault .. '/' .. name)
      if mt ~= self.mtimes[name] then self:update(name, nil, { detect = true }) end
    end
  end
  for name in pairs(self.notes) do
    if not seen[name] then self.notes[name] = nil; self.mtimes[name] = nil; self.snaps[name] = nil end
  end
end

--- 1つのファイルを読み直す（lines を渡せばそれを使う。開いているバッファの中身など）
--- opts.detect: ファイルの外（外のエディタ・同期）で変わったものとして、前の形と比べて改名を探す
function M:update(file, lines, opts)
  local path = self.vault .. '/' .. file
  lines = lines or self.fs.read(path)
  if not lines then self.notes[file] = nil; self.mtimes[file] = nil; self.snaps[file] = nil; return end
  local note = M.summarize(file, lines)
  local snap = rename.snapshot(note)
  if opts and opts.detect then
    local before = self.snaps[file]
    local diffs = rename.diff(before, snap)
    if #diffs > 0 then self.renames[#self.renames + 1] = { file = file, kind = note.kind, diffs = diffs } end
  end
  self.notes[file] = note
  self.snaps[file] = snap
  self.mtimes[file] = self.fs.mtime(path)
end

-- 時間の順の鍵: 日記なら日付、それ以外は作った時刻。同じなら行の順
local function time_key(note)
  if note.date then return note.date:gsub('%-', '') .. '000000' end
  return note.created
end
M.time_key = time_key

function M:groups()
  local out = {}
  for _, n in pairs(self.notes) do if n.kind == 'group' then out[#out + 1] = n end end
  table.sort(out, function(a, b) return a.created < b.created end)
  return out
end

--- グループ名の同一視用（前後の空白・全角半角・大文字小文字をそろえる）
function M.norm(s)
  s = (s or ''):gsub('\227\128\128', ' ')
  s = s:gsub('\239([\188\189])([\128-\191])', function(b2, b3)
    local cp = 0xFF00 + (b2 == '\188' and 0 or 64) + (b3:byte() - 128)
    if cp >= 0xFF01 and cp <= 0xFF5E then return string.char(cp - 0xFEE0) end
    return nil
  end)
  return (s:gsub('^%s+', ''):gsub('%s+$', ''):lower())
end

--- 名前（同一視したもの）が同じグループ。無ければ nil
function M:find_group(name, except)
  local want = M.norm(name)
  if want == '' then return nil end
  for _, g in ipairs(self:groups()) do
    if g.file ~= except and M.norm(g.title) == want then return g.file end
  end
  return nil
end

--- 画面に出すグループの名前: 「(親)名前」。親が複数なら「(親1, 親2)名前」。検索の判定には使わない
function M:group_label(file)
  local n = self.notes[file]
  if not n then return file end
  local ps = {}
  for _, p in ipairs(n.parents or {}) do
    if self.notes[p] then ps[#ps + 1] = self.notes[p].title end
  end
  if #ps == 0 or n.organize then return n.title end -- 整理グループは実名のまま（親のカッコは付けない）
  return '(' .. table.concat(ps, ', ') .. ')' .. n.title
end

--- 一番上のグループ（親の無いもの）。作った順
function M:top_groups()
  local out = {}
  for _, g in ipairs(self:groups()) do
    if #g.parents == 0 then out[#out + 1] = g end
  end
  return out
end

--- グループ file が、親 gfile の中で持っている表示名（gA で付けたもの）。無ければ nil
function M:alias_in(file, gfile)
  local n = self.notes[file]
  local u = n and n.units[1]
  for _, r in ipairs(u and u.rels or {}) do
    if r.kind == 'tag' and r.file == gfile then return r.alias end
  end
  return nil
end

--- チェック付き（やることリスト）のグループか: 「タスク」の印の付いたグループ自身と、その下（小グループも）。
--- 場所で決まる（名前では決めない）。親が複数なら、親の1つでも「タスク」の下にあればチェック付き
function M:is_check(file)
  local seen = {}
  local function walk(f)
    if seen[f] then return false end
    seen[f] = true
    local n = self.notes[f]
    if not n or n.kind ~= 'group' then return false end
    if n.task then return true end
    for _, p in ipairs(n.parents or {}) do if walk(p) then return true end end
    return false
  end
  return walk(file)
end

--- 小グループ（gfile を親に持つグループ）。作った順
function M:subgroups(gfile)
  local out = {}
  for _, g in ipairs(self:groups()) do
    for _, p in ipairs(g.parents) do
      if p == gfile then out[#out + 1] = g; break end
    end
  end
  return out
end

--- グループに入っている文章（グループ以外のノートの単位）。元の記述の時間の順
function M:members(gfile)
  local out = {}
  for _, n in pairs(self.notes) do
    if n.kind ~= 'group' then
      for _, u in ipairs(n.units) do
        for _, r in ipairs(u.rels) do
          if r.kind == 'tag' and r.file == gfile then
            out[#out + 1] = { note = n, unit = u, check = r.check, alias = r.alias, role = r.role }
            break
          end
        end
      end
    end
  end
  table.sort(out, function(a, b)
    local ka, kb = time_key(a.note), time_key(b.note)
    if ka ~= kb then return ka < kb end
    if a.note.file ~= b.note.file then return a.note.file < b.note.file end
    return (a.unit.first or 0) < (b.unit.first or 0)
  end)
  return out
end

--- 親 gfile の整理グループ（無ければ nil）
function M:organize_of(gfile)
  for _, g in ipairs(self:groups()) do
    if g.organize == gfile then return g.file end
  end
end

function M:is_organize(file)
  local n = self.notes[file]
  return n ~= nil and n.organize ~= nil
end

function M:diaries()
  local out = {}
  for _, n in pairs(self.notes) do if n.kind == 'diary' then out[#out + 1] = n end end
  table.sort(out, function(a, b) return time_key(a) < time_key(b) end)
  return out
end

--- 単位を探す（file と 見出しの名前。名前が nil ならノート自体）
function M:find_unit(file, anchor)
  local n = self.notes[file]
  if not n then return nil end
  if not anchor then return n, n.units[1] end
  -- 名前のないブロック: 「#3」= ノートの中の3番目の ## / ###（名前の有無にかかわらず、上から数える）
  local nth = anchor:match('^#(%d+)$')
  if nth then
    local k = 0
    for _, u in ipairs(n.units) do
      if u.level > 1 then
        k = k + 1
        if k == tonumber(nth) then return n, u end
      end
    end
    return n, nil
  end
  for _, u in ipairs(n.units) do
    if u.name == anchor then return n, u end
  end
  return n, nil
end

--- この単位へのバックリンク（本文のリンクとリプライ）。{ {note, unit, kind} } 時間の順
function M:backlinks(file, anchor)
  local out = {}
  for _, n in pairs(self.notes) do
    for _, u in ipairs(n.units) do
      local hit
      for _, r in ipairs(u.rels) do
        if r.kind == 'reply' and r.file == file and r.anchor == anchor then hit = 'reply' end
        if r.kind == 'link' and r.file == file and r.anchor == anchor then hit = 'link' end
      end
      if not hit then
        for _, l in ipairs(u.links) do
          if l.file == file and l.anchor == anchor then hit = 'link'; break end
        end
      end
      if hit and not (n.file == file and u.name == anchor and anchor ~= nil) then
        out[#out + 1] = { note = n, unit = u, kind = hit }
      end
    end
  end
  table.sort(out, function(a, b)
    local ka, kb = time_key(a.note), time_key(b.note)
    if ka ~= kb then return ka < kb end
    return (a.unit.first or 0) < (b.unit.first or 0)
  end)
  return out
end

--- 検索（仕様書 13.2）。query は空白で区切った語（全部を含むもの）。
--- 優先: 1 グループの名前 > 2 名前に当たったグループの中の文章 > 3 名前（タイトル）> 4 本文。同じ中では新しいものが先。
--- 同じ単位は1回だけ（一番高い優先で）。opts.file があればそのノートだけ（グループは出さない）。
--- フィルター（gs）: opts.groups = グループ自体を結果に出す（名前に当たったグループの中の文章を先に出す働きは、出さなくても残る）、
--- opts.titles == false ならノート全体のタイトルへの当たりは出さない（本文への当たりと、ノートの中のブロックは探せる）、opts.body == false なら本文への当たりは出さない。
--- どれも nil なら、全部出す（MCP など）。
--- 戻り値は良いものが先: { {kind='group'|'unit', note, unit, rank, title_hit} }
--- query が空なら、opts.file のアウトライン（ノートの中の順の逆。画面では下から積むので上から順に見える）
function M:search(query, opts)
  opts = opts or {}
  local words = {}
  for w in (query or ''):lower():gmatch('%S+') do words[#words + 1] = w end
  local out = {}
  if #words == 0 then
    -- ノートの指定が無ければ、全部のノートの全部のブロック（日記・資料・グループ）を新しい順に
    if not opts.file then
      for _, n in pairs(self.notes) do
        if n.kind == 'group' then
          if opts.groups ~= false then out[#out + 1] = { kind = 'group', note = n, unit = n.units[1], rank = 0, key = n.created or '' } end
        else
          -- 全部のブロック（## ・###）も出す。ノートの題（# ）の行も
          for _, u in ipairs(n.units) do
            if u.level == 1 or u.name or u.excerpt ~= '' then
              out[#out + 1] = { kind = 'unit', note = n, unit = u, rank = 0, key = time_key(n) .. string.format('%06d', u.first or 0) }
            end
          end
        end
      end
      table.sort(out, function(a, b) return a.key > b.key end)
      return out
    end
    local n = self.notes[opts.file]
    if not n then return out end
    for i = #n.units, 1, -1 do
      local u = n.units[i]
      if u.level == 1 or u.name or u.excerpt ~= '' then
        out[#out + 1] = { kind = 'unit', note = n, unit = u, rank = 0 }
      end
    end
    return out
  end
  local function all_in(s)
    if not s or s == '' then return false end
    s = s:lower()
    for _, w in ipairs(words) do if not s:find(w, 1, true) then return false end end
    return true
  end
  local hit_groups = {}
  if not opts.file then
    for _, g in ipairs(self:groups()) do
      if all_in(g.title) then
        hit_groups[g.file] = true
        if opts.groups ~= false then out[#out + 1] = { kind = 'group', note = g, unit = g.units[1], rank = 1, title_hit = true, key = g.created } end
      end
    end
  end
  for _, n in pairs(self.notes) do
    if n.kind ~= 'group' and (not opts.file or n.file == opts.file) then
      for _, u in ipairs(n.units) do
        local name = u.level == 1 and n.title or u.name
        local in_group = false
        for _, r in ipairs(u.rels) do
          if r.kind == 'tag' and hit_groups[r.file] then in_group = true end
        end
        local rank
        if in_group then rank = 2
        elseif all_in(name) then rank = 3
        elseif opts.body ~= false and all_in((name or '') .. '\n' .. u.search) then rank = 4 end
        if rank and rank < 4 and u.level == 1 and opts.titles == false then rank = nil end
        if rank then
          out[#out + 1] = { kind = 'unit', note = n, unit = u, rank = rank, title_hit = rank == 3,
            key = time_key(n) .. string.format('%06d', u.first or 0) }
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.key > b.key
  end)
  M.words = words
  return out, words
end

--- 単位の表示名: 名前があれば名前、無ければ本文の冒頭（ファイルには書かない）
function M.label(note, unit)
  if unit.level == 1 then return note.title end
  local l = unit.name or unit.excerpt
  if l == nil or l == '' then return note.title end -- 本文がまだ無い名前なしのブロック
  return l
end

--- 候補（gl・gr・gt で使う）。query を含むもの。名前に当たったものが先、同じ中では新しいものが先
function M:candidates(query, opts)
  opts = opts or {}
  local q = (query or ''):lower()
  local hits = {}
  local function score(s) return s and s:lower():find(q, 1, true) ~= nil end
  for _, n in pairs(self.notes) do
    if n.kind == 'group' then
      if opts.groups and (q == '' or score(n.title)) then
        hits[#hits + 1] = { kind = 'group', note = n, unit = n.units[1], rank = 0, key = n.created }
      end
    elseif opts.units then
      for _, u in ipairs(n.units) do
        local label = M.label(n, u)
        local has_body = u.excerpt ~= '' or u.name or u.level == 1
        if has_body and label ~= '' then
          local rank
          if q == '' then rank = 2
          elseif u.name and score(u.name) or (u.level == 1 and score(n.title)) then rank = 1
          elseif score(u.excerpt) then rank = 2 end
          if rank then
            hits[#hits + 1] = { kind = 'unit', note = n, unit = u, rank = rank,
              key = time_key(n) .. string.format('%06d', u.first or 0) }
          end
        end
      end
    end
  end
  table.sort(hits, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.key > b.key
  end)
  return hits
end

return M
