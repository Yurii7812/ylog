-- 行ごとの時刻の保存と表示（仕様 10）。計算は linestamps_core.lua。
-- 記録は .ordoch/lines/<ノート>.json。本文には何も足さない。表示は設定 line_times（既定は出さない）・gz で切り替え。
-- 出し方は行の先頭（12:12 文章）。
local core = require('ordoch.nvim.linestamps_core')
local fs = require('ordoch.nvim.fs')
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace('ordoch.linestamps')

local function path(store, file) return store.vault .. '/.ordoch/lines/' .. file .. '.json' end

local function now() return os.date('%Y-%m-%d %H:%M:%S') end

function M.load(file)
  local store = require('ordoch.nvim.store')
  local lines = fs.read(path(store, file))
  if not lines then return nil end
  local ok2, data = pcall(vim.json.decode, table.concat(lines, '\n'))
  return ok2 and data or nil
end

--- ノート file の中身が lines になった。時刻の記録を更新する
function M.record(file, lines)
  if not file:match('%.md$') then return end
  local store = require('ordoch.nvim.store')
  if not store.vault then return end
  local entries = core.update(M.load(file), lines, now())
  local p = path(store, file)
  vim.fn.mkdir(vim.fn.fnamemodify(p, ':h'), 'p')
  pcall(fs.write, p, { vim.json.encode(entries) })
end

--- gz: 行の時刻を出す・隠す（設定 line_times と同じ）
function M.toggle()
  local st = require('ordoch.nvim.settings')
  local on = not st.get('line_times')
  st.set('line_times', on)
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) then M.refresh(b) end
  end
  vim.notify(on and require('ordoch.nvim.i18n').t('行の時刻を出します') or require('ordoch.nvim.i18n').t('行の時刻を隠します'))
end

--- 画面に出す（設定 line_times が true の時だけ）
function M.refresh(buf)
  if not api.nvim_buf_is_valid(buf) then return end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not require('ordoch.nvim.settings').get('line_times') then return end
  local function put(row, e)
    local text = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    -- 行の先頭に、見えるだけの文字として時刻を出す（本文には入らない）。空の行には出さない
    if e and e.c and text and text:match('%S') then
      pcall(api.nvim_buf_set_extmark, buf, ns, row - 1, 0,
        { virt_text = { { e.c:sub(12, 16) .. ' ', 'Comment' } }, virt_text_pos = 'inline' })
    end
  end
  local go = require('ordoch.nvim.go')
  if go.state[buf] then
    for _, sg in ipairs(go.segments(buf)) do
      local entries = M.load(sg.file)
      if entries then
        for row = sg.first, sg.last do
          local _, fl = go.file_pos(buf, row)
          put(row, entries[fl])
        end
      end
    end
    return
  end
  local file = require('ordoch.nvim.store').file_of_buf(buf)
  local entries = file and M.load(file)
  if not entries then return end
  for row = 1, api.nvim_buf_line_count(buf) do put(row, entries[row]) end
end

function M.setup()
  local g = api.nvim_create_augroup('ordoch.linestamps', { clear = true })
  api.nvim_create_autocmd({ 'BufWinEnter', 'BufWritePost', 'InsertLeave', 'TextChanged' }, { group = g, callback = function(a)
    if not require('ordoch.nvim.settings').get('line_times') then return end
    vim.defer_fn(function() M.refresh(a.buf) end, 1200)
  end })
end

return M
