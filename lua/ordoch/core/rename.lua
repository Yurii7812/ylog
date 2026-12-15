-- 改名の見つけ方（純粋な Lua。vim.* を使わない。画面・同期・MCP・将来の GUI で同じものを使う）
--
-- 見出しを直接書き換えた・外のエディタで書き換えた・ほかの端末で改名されて同期で届いた、
-- のどれでも、ノートの「前の形」と「今の形」を比べて改名を見つける。
--
-- 改名と見なすのは、同じ単位の名前だけが変わったと安全に言える時だけ（仕様 7「名前の変更と、別のノートやブロックへの変更を区別する」）:
--   ・消えた名前と新しく現れた名前が、同じ深さ（## / ###）で、
--   ・本文がまったく同じ（本文の指紋が一致）もの が1つだけ、
--   ・または本文の指紋が違っても、見出しの並びの中の同じ位置にあり、そこの名前だけが入れ替わったもの が1つだけ。
-- どちらとも言えなければ改名と見なさない（リンクを書き換えない。リンク切れのアイコンで分かる）。
--
-- 前の形は端末ごとのキャッシュ（vault/.ordoch/cache/names.tsv）に残す。Markdown には何も書かない。
local M = {}

--- 文字列の指紋（djb2 を 2^32 で割った余り。LuaJIT でも素の Lua でも同じ値）。
--- 大きな本文でも速いように、長さと、頭と終わりの 512 バイトだけで作る（同じ本文かを見るためだけに使う）
function M.hash(s)
  local h = 5381
  local function add(from, to)
    for i = from, to do h = (h * 33 + s:byte(i)) % 4294967296 end
  end
  if #s <= 1024 then add(1, #s) else add(1, 512); add(#s - 511, #s) end
  return string.format('%08x-%x', h, #s)
end

--- 索引のノート（core/index.lua の summarize の結果）から、比べるための形を作る
--- { title, kind, heads = { {level, name, hash, pos} } }  pos は ## と ### を合わせた並びの番号
function M.snapshot(note)
  local heads, pos = {}, 0
  for _, u in ipairs(note.units) do
    if u.level >= 2 then
      pos = pos + 1
      heads[#heads + 1] = { level = u.level, name = u.name, hash = M.hash(u.search or ''), pos = pos }
    end
  end
  return { title = note.title, kind = note.kind, heads = heads }
end

--- 前の形 old と今の形 new を比べる。{ {kind='title'|'heading', old, new} }
function M.diff(old, new)
  local out = {}
  if not old or not new then return out end
  if old.title and new.title and old.title ~= '' and new.title ~= '' and old.title ~= new.title then
    out[#out + 1] = { kind = 'title', old = old.title, new = new.title }
  end
  local old_names, new_names = {}, {}
  for _, h in ipairs(old.heads) do if h.name then old_names[h.name] = (old_names[h.name] or 0) + 1 end end
  for _, h in ipairs(new.heads) do if h.name then new_names[h.name] = (new_names[h.name] or 0) + 1 end end
  local gone, added = {}, {}
  for _, h in ipairs(old.heads) do if h.name and not new_names[h.name] then gone[#gone + 1] = h end end
  for _, h in ipairs(new.heads) do if h.name and not old_names[h.name] then added[#added + 1] = h end end
  local used = {}
  local function only(list)
    local found
    for _, c in ipairs(list) do
      if not used[c] then
        if found then return nil end
        found = c
      end
    end
    return found
  end
  for _, g in ipairs(gone) do
    -- 1) 本文がまったく同じもの（同じ本文の消えた名前が2つ以上あれば、決められないので見送る）
    local same_body, twins = {}, 0
    for _, a in ipairs(added) do
      if a.level == g.level and a.hash == g.hash then same_body[#same_body + 1] = a end
    end
    for _, o in ipairs(gone) do if o.level == g.level and o.hash == g.hash then twins = twins + 1 end end
    local hit = twins == 1 and only(same_body) or nil
    -- 2) 同じ位置で、名前だけが入れ替わったもの（見出しの数が変わっていない時だけ）
    if not hit and #old.heads == #new.heads then
      local at = {}
      for _, a in ipairs(added) do
        if a.level == g.level and a.pos == g.pos then at[#at + 1] = a end
      end
      hit = only(at)
    end
    if hit then
      used[hit] = true
      out[#out + 1] = { kind = 'heading', old = g.name, new = hit.name }
    end
  end
  return out
end

--- キャッシュの行にする（ファイル1つ分）。名前の中のタブ・改行は空白にする
local function clean(s) return (tostring(s or ''):gsub('[\t\n\r]', ' ')) end

function M.serialize(snaps, mtimes)
  local lines = { 'ordoch-names 1' }
  local files = {}
  for f in pairs(snaps) do files[#files + 1] = f end
  table.sort(files)
  for _, f in ipairs(files) do
    local s = snaps[f]
    lines[#lines + 1] = table.concat({ 'F', clean(f), tostring(mtimes[f] or ''), clean(s.kind), clean(s.title) }, '\t')
    for _, h in ipairs(s.heads) do
      lines[#lines + 1] = table.concat({ 'H', tostring(h.level), tostring(h.pos), h.hash, clean(h.name) }, '\t')
    end
  end
  return lines
end

--- serialize の逆。壊れた行は飛ばす（キャッシュなので、無くても困らない）
function M.parse(lines)
  local snaps, mtimes = {}, {}
  if not lines or lines[1] ~= 'ordoch-names 1' then return snaps, mtimes end
  local cur
  for i = 2, #lines do
    local p = {}
    for part in (lines[i] .. '\t'):gmatch('([^\t]*)\t') do p[#p + 1] = part end
    if p[1] == 'F' and p[2] and p[2] ~= '' then
      cur = { title = p[5] or '', kind = p[4], heads = {} }
      snaps[p[2]] = cur
      mtimes[p[2]] = tonumber(p[3])
    elseif p[1] == 'H' and cur then
      cur.heads[#cur.heads + 1] = { level = tonumber(p[2]) or 2, pos = tonumber(p[3]) or 0, hash = p[4] or '',
        name = (p[5] and p[5] ~= '') and p[5] or nil }
    end
  end
  return snaps, mtimes
end

return M
