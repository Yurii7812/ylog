-- 日記のファイル名を YYYY-MM-DD.md にそろえる（仕様 2.1・2.3）。純粋な Lua。
--
-- 前の日記は作った時刻の14桁のファイル名（20261215141039.md）で、日付は先頭の `diary: 日付` にある。
-- これを日付のファイル名に直す。直すもの:
--   ・ファイル名（同じ日付の日記が複数あれば、中身を失わずに1つへまとめる）
--   ・ほかのノート・グループの中のリンク先（[..](旧.md) と [..](旧.md#名前)）。タグ・所属・リプライはリンクの形なので同じ処理で直る
-- 先にバックアップを取るのは呼び出し側（nvim/diary_migrate）の役目。
--
-- fs: list(dir) head(path,n) read(path) write(path, lines) exists(path) remove(path)
local journal = require('ordoch.core.journal')
local M = {}

local function is_md(name) return name:match('%.md$') and not name:match('%.ordoch%-tmp$') end

--- 直す必要のある日記を探す。{ { date, target, files = {旧名...}, base } }。無ければ空
function M.plan(fs, vault)
  local by_date = {}
  local names = fs.list(vault)
  table.sort(names)
  for _, name in ipairs(names) do
    if is_md(name) then
      local d = journal.date_of_head(fs.head(vault .. '/' .. name, 12))
      if d then
        by_date[d] = by_date[d] or {}
        table.insert(by_date[d], name)
      end
    end
  end
  local out = {}
  for d, files in pairs(by_date) do
    local target = d .. '.md'
    if not (#files == 1 and files[1] == target) then
      -- 土台: すでに日付の名前のものがあればそれ、無ければ一番小さい（古い）名前
      local base = files[1]
      for _, f in ipairs(files) do if f == target then base = f end end
      out[#out + 1] = { date = d, target = target, files = files, base = base }
    end
  end
  table.sort(out, function(a, b) return a.date < b.date end)
  return out
end

--- 実行する。parse は ordoch.core.parse。戻り値: { moved = { 旧名 -> 新名 }, merged = n, links = n }
function M.run(fs, vault, parse, plan)
  plan = plan or M.plan(fs, vault)
  local moved, merged = {}, 0
  for _, item in ipairs(plan) do
    local lines = fs.read(vault .. '/' .. item.base)
    local others = {}
    for _, f in ipairs(item.files) do if f ~= item.base then others[#others + 1] = f end end
    for _, f in ipairs(others) do
      lines = journal.merge_same_date(lines, fs.read(vault .. '/' .. f), parse)
      merged = merged + 1
    end
    -- 先に新しい名前で書く。書けたことを確かめてから古い名前を消す（途中で止まっても中身は残る）
    fs.write(vault .. '/' .. item.target, lines)
    for _, f in ipairs(item.files) do
      if f ~= item.target then
        moved[f] = item.target
        fs.remove(vault .. '/' .. f)
      end
    end
  end
  -- リンク先を直す（全部の .md。変わった行があるファイルだけ書く）
  local nlinks = 0
  if next(moved) then
    for _, name in ipairs(fs.list(vault)) do
      if is_md(name) then
        local lines = fs.read(vault .. '/' .. name)
        local changed = false
        if lines then
          for i, l in ipairs(lines) do
            if l:find('](', 1, true) then
              local n = l
              for old, new in pairs(moved) do n = journal.retarget(n, old, new) end
              if n ~= l then lines[i] = n; changed = true; nlinks = nlinks + 1 end
            end
          end
          if changed then fs.write(vault .. '/' .. name, lines) end
        end
      end
    end
  end
  return { moved = moved, merged = merged, links = nlinks }
end

return M
