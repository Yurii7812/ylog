-- ファイルの読み書きの窓口（Neovim 版）。
-- 開いているノートはバッファを、開いていないノートはファイルを直接読み書きする。
-- 書き換えは変わった行だけに絞る（カーソルや Undo を乱さないため）。
local fs = require('ordoch.nvim.fs')
local Index = require('ordoch.core.index')
local links = require('ordoch.nvim.links')

local M = {}
local api = vim.api

function M.setup(vault)
  M.vault = vault
  M.index = Index.new(fs, vault)
  -- 改名を見つけるための前の形（端末ごとのキャッシュ。無くても困らない）
  M.index:load_snapshots(fs.read(M.names_cache()))
end

--- アプリの管理フォルダ（vault の中。Markdown とは別）
function M.meta_dir() return M.vault .. '/' .. require('ordoch.nvim.brand').meta_dir end
function M.names_cache() return M.meta_dir() .. '/cache/names.tsv' end

--- 前の形のキャッシュを書く
function M.save_snapshots()
  if not M.index then return end
  vim.fn.mkdir(M.meta_dir() .. '/cache', 'p')
  pcall(fs.write, M.names_cache(), M.index:snapshot_lines())
end

function M.path(file) return M.vault .. '/' .. file end

function M.file_of_buf(buf)
  local name = api.nvim_buf_get_name(buf)
  if vim.startswith(name, M.vault .. '/') then return name:sub(#M.vault + 2) end
  return nil
end

function M.buf_of(file)
  local path = M.path(file)
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and api.nvim_buf_get_name(b) == path then return b end
  end
  return nil
end

function M.read(file)
  local jl = require('ordoch.nvim.go').file_lines(file)
  if jl then return jl end
  local b = M.buf_of(file)
  if b then return links.reveal(b) end
  return fs.read(M.path(file))
end

--- 開いているノートのバッファの中身（ファイルの形）
function M.lines(buf) return links.reveal(buf) end

--- バッファをファイルに書く（リンクの行き先を戻した形で）
function M.write_buf(buf)
  local name = api.nvim_buf_get_name(buf)
  local lines = links.reveal(buf)
  fs.write(name, lines)
  local f = M.file_of_buf(buf)
  if f then require('ordoch.nvim.linestamps').record(f, lines) end
  vim.bo[buf].modified = false
end

local applying = false

--- 改名を vault 中に反映する（反映の中の書き込みでは繰り返さない）
local function apply(list)
  if applying or #list == 0 then return end
  applying = true
  local ok, err = pcall(require('ordoch.nvim.ops').apply_renames, list)
  applying = false
  if not ok then vim.notify('改名の反映で問題: ' .. tostring(err), vim.log.levels.WARN) end
end

--- ノート file の中身を lines にする。開いていればバッファを書き換えて保存、無ければファイルへ。
--- 見出しの名前が変わっていれば（go の中で書き換えた時など）、リンクも付いてくる
function M.write(file, lines)
  -- 書く前のファイルの形。索引は、書いている途中の中身で先に新しくされていることがあるので、改名はディスクの形と比べる
  local disk_before = fs.read(M.path(file))
  local b = M.buf_of(file)
  if require('ordoch.nvim.go').apply_file(file, lines) then
    fs.write(M.path(file), lines)
  elseif b then
    if links.set(b, lines) then M.write_buf(b) end
  else
    fs.write(M.path(file), lines)
  end
  require('ordoch.nvim.linestamps').record(file, lines)
  local before = M.index.snaps[file]
  if disk_before then
    local ok, snap = pcall(function() return require('ordoch.core.rename').snapshot(require('ordoch.core.index').summarize(file, disk_before)) end)
    if ok and snap then before = snap end
  end
  M.index:update(file, lines)
  if before and not applying then
    local diffs = require('ordoch.core.rename').diff(before, M.index.snaps[file])
    if #diffs > 0 then apply({ { file = file, kind = M.index.notes[file] and M.index.notes[file].kind, diffs = diffs } }) end
  end
  M.changed(file)
end

--- 新しいノートを作る
function M.create(file, lines)
  fs.write(M.path(file), lines)
  require('ordoch.nvim.linestamps').record(file, lines)
  M.index:update(file, lines)
end

-- 書き換えの通知（画面の描き直し用）。app が差し替える
function M.changed(_) end

function M.refresh()
  M.index:refresh()
  -- 外（外のエディタ・同期）で改名されたものを、vault 中のリンクに反映する
  if not applying then
    local list = M.index:take_renames()
    if #list > 0 then
      apply(list)
      M.save_snapshots()
    end
  end
  -- 開いているバッファは、保存前の中身で索引を上書きする
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and vim.b[b].ordoch then
      local f = M.file_of_buf(b)
      if f and vim.bo[b].modified then M.index:update(f, links.reveal(b)) end
    end
  end
  return M.index
end

--- 新しいファイル名（作った時刻の14桁）
function M.new_name()
  local now = os.time()
  while true do
    local name = os.date('%Y%m%d%H%M%S', now) .. '.md'
    if not fs.exists(M.path(name)) and not M.index.notes[name] then return name end
    now = now + 1
  end
end

return M
