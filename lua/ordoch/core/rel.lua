-- 関係（リプライ・タグ・リンク）の読み書き（純粋な Lua）
--
-- ファイルの形（docs/SPEC.md 7章・2026-12-15 利用者決定）
--   見出し（# / ## / ###）のすぐ下に、1行1つずつ
--     reply: [名前](ファイル.md#名前)      リプライ元
--     tag: [PKM/紙のPKM](グループ.md)       所属するグループ（文字は正式なパス）
--   の順に書く。画面ではアイコンに置き換えて見せる。
--   本文中のリンクは [名前](ファイル.md#名前)。# の後ろは見出しの名前（空白は %20）。ID は使わない。
--   グループの中だけの表示名（gA）は tag の文字のあとに | で続ける: tag: [グループ名|表示名](グループ.md)
--   チェック付きのグループに入っているものは tag の行の最後に " [x]"（済み）か " [ ]"（まだ）。
local M = {}

M.KINDS = { reply = 1, link = 2, tag = 3, notag = 4 } -- 並び順（notag は「tag: -」= 分類不要）

function M.encode(name)
  return (name:gsub('%%', '%%25'):gsub(' ', '%%20'):gsub('%(', '%%28'):gsub('%)', '%%29'))
end

function M.decode(s)
  return (s:gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end))
end

--- "ファイル.md#名前" → ファイル, 名前（無ければ nil）
function M.split_target(target)
  local file, anchor = target:match('^([^#]+%.md)#(.*)$')
  if file then
    if anchor == '' then anchor = nil end
    return file, anchor and M.decode(anchor) or nil
  end
  file = target:match('^([^#]+%.md)$')
  return file, nil
end

function M.target(file, name)
  if name then return file .. '#' .. M.encode(name) end
  return file
end

--- 関係の行なら {kind, text, file, anchor, check} を返す
function M.parse_line(line)
  -- 分類不要の印（go の x）。「tag: -」
  if line:match('^tag:%s*%-%s*$') then return { kind = 'notag' } end
  local kind, text, target, rest = line:match('^(%a+):%s*%[(.-)%]%(([^%)]+)%)(.*)$')
  if not kind or not M.KINDS[kind] then return nil end
  local file, anchor = M.split_target(target)
  if not file then return nil end
  -- 行の終わり: [ ] / [x]（チェック）と {役割}（整理グループでの役割）。どちらも省ける
  local check, role, ai
  local rest2 = rest
  -- AI が作った印（~ai）。確認が済むと消える
  if rest2:match('%s*~ai%s*$') then ai = true; rest2 = rest2:gsub('%s*~ai%s*$', '') end
  local rr = rest2:match('%s*{([^{}]+)}%s*$')
  if rr then role = rr; rest2 = rest2:gsub('%s*{[^{}]+}%s*$', '') end
  local mark = rest2:match('^%s*%[([ xX])%]%s*$')
  if mark then check = mark ~= ' ' elseif rest2:match('%S') then return nil end
  local alias
  if kind == 'tag' then
    local t, a = text:match('^(.-)|(.*)$')
    if t then text = t; alias = a ~= '' and a or nil end
  end
  return { kind = kind, text = text, alias = alias, file = file, anchor = anchor, check = check, role = role, ai = ai }
end

function M.format_line(r)
  if r.kind == 'notag' then return 'tag: -' end
  local s = r.kind .. ': [' .. r.text .. (r.alias and ('|' .. r.alias) or '') .. '](' .. M.target(r.file, r.anchor) .. ')'
  if r.check ~= nil then s = s .. (r.check and ' [x]' or ' [ ]') end
  if r.role and r.role ~= '' then s = s .. ' {' .. r.role .. '}' end
  if r.ai then s = s .. ' ~ai' end
  return s
end

--- 見出しの行 hl のすぐ下に続く関係の行。{ {line, rel...}, ... } と、最後の関係の行の番号
function M.rels_at(lines, hl)
  local out = {}
  local i = hl + 1
  while lines[i] do
    local r = M.parse_line(lines[i])
    if not r then break end
    r.line = i
    out[#out + 1] = r
    i = i + 1
  end
  return out, i - 1
end

--- 行の中のリンク（画像は除く）。{ {s, e, text, file, anchor} }（s, e は 1 始まりのバイト位置）
function M.links_in(line)
  local out = {}
  local pos = 1
  while true do
    local s, e, text, target = line:find('%[([^%]]*)%]%(([^%)%s]+%.md[^%)%s]*)%)', pos)
    if not s then break end
    if line:sub(s - 1, s - 1) ~= '!' then
      local file, anchor = M.split_target(target)
      if file and not file:match('^%a+://') then
        out[#out + 1] = { s = s, e = e, text = text, file = file, anchor = anchor,
          text_s = s + 1, text_e = s + #text }
      end
    end
    pos = e + 1
  end
  return out
end

--- 見出し hl の下に関係を足す（同じ種類・同じ行き先があれば足さない）。
--- 戻り値: 新しい行の配列, 足した行の番号（足さなかったら nil）
function M.add(lines, hl, r)
  local rels, last = M.rels_at(lines, hl)
  for _, x in ipairs(rels) do
    if x.kind == r.kind and x.file == r.file and x.anchor == r.anchor then return lines, nil end
  end
  -- 種類の順（reply → tag）を守る。同じ種類の中では最後に足す（付けた順）
  local at = hl
  for _, x in ipairs(rels) do
    if M.KINDS[x.kind] <= M.KINDS[r.kind] then at = x.line end
  end
  local out = {}
  for i = 1, at do out[#out + 1] = lines[i] end
  out[#out + 1] = M.format_line(r)
  for i = at + 1, #lines do out[#out + 1] = lines[i] end
  local _ = last
  return out, at + 1
end

--- 行 lnum の関係の行を消す
function M.remove_line(lines, lnum)
  local out = {}
  for i = 1, #lines do if i ~= lnum then out[#out + 1] = lines[i] end end
  return out
end

--- 名前の変更に合わせて、行の中の (file#old) を (file#new) に書き換える。
--- リンクの文字が古い名前と同じなら、文字も新しい名前にする（自分で付けた文字は変えない）。
--- 戻り値: 新しい行, 変えたか
function M.rename_in_line(line, file, old, new)
  local changed = false
  local out = line:gsub('%[([^%]]*)%]%(([^%)%s]+)%)', function(text, target)
    local f, a = M.split_target(target)
    if f == file and a == old then
      changed = true
      if text == old then text = new end
      return '[' .. text .. '](' .. M.target(f, new) .. ')'
    end
  end)
  return out, changed
end

--- ノートのタイトル（#）が old から new に変わった。ノートそのものへのリンク（# の無いもの）の文字が
--- 古いタイトルと同じなら新しいタイトルにする（自分で付けた文字は変えない。行き先のファイル名は変わらない）
function M.retitle_in_line(line, file, old, new)
  local changed = false
  local out = line:gsub('%[([^%]]*)%]%(([^%)%s]+)%)', function(text, target)
    local f, a = M.split_target(target)
    if f == file and a == nil and text == old then
      changed = true
      return '[' .. new .. '](' .. target .. ')'
    end
  end)
  return out, changed
end

--- グループのパスが変わった時、tag の行の文字を書き換える
function M.retext_tag_line(line, file, path)
  local r = M.parse_line(line)
  if not r or r.kind ~= 'tag' or r.file ~= file or r.text == path then return line, false end
  r.text = path
  return M.format_line(r), true
end

return M
