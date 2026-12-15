-- ファイルの読み書きの窓口（Neovim 版）。
-- 開いているノートはバッファを、開いていないノートはファイルを直接読み書きする。
-- 書き換えは変わった行だけに絞る（カーソルや Undo を乱さないため）。
local fs = require('tsuzuri.nvim.fs')
local Index = require('tsuzuri.core.index')
local links = require('tsuzuri.nvim.links')

local M = {}
local api = vim.api

function M.setup(vault)
  M.vault = vault
  M.index = Index.new(fs, vault)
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
  local b = M.buf_of(file)
  if b then return links.reveal(b) end
  return fs.read(M.path(file))
end

--- 開いているノートのバッファの中身（ファイルの形）
function M.lines(buf) return links.reveal(buf) end

--- バッファをファイルに書く（リンクの行き先を戻した形で）
function M.write_buf(buf)
  local name = api.nvim_buf_get_name(buf)
  fs.write(name, links.reveal(buf))
  vim.bo[buf].modified = false
end

--- ノート file の中身を lines にする。開いていればバッファを書き換えて保存、無ければファイルへ
function M.write(file, lines)
  local b = M.buf_of(file)
  if b then
    if links.set(b, lines) then M.write_buf(b) end
  else
    fs.write(M.path(file), lines)
  end
  M.index:update(file, lines)
  M.changed(file)
end

--- 新しいノートを作る
function M.create(file, lines)
  fs.write(M.path(file), lines)
  M.index:update(file, lines)
end

-- 書き換えの通知（画面の描き直し用）。app が差し替える
function M.changed(_) end

function M.refresh()
  M.index:refresh()
  -- 開いているバッファは、保存前の中身で索引を上書きする
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and vim.b[b].tsuzuri then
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
