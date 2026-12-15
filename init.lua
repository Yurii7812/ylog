-- tsuzuri の入口。bin/tsuzuri が -u で読み込む。
-- Neovim に付いてくるプラグイン（netrw・matchparen など）は読み込まない。
vim.go.loadplugins = false
-- ファイルの種類の自動判定は使わない（見出し全体が色付きになる markdown の色分けを避ける）
vim.g.do_filetype_lua = 0
vim.g.did_load_filetypes = 1
local root = vim.env.TSUZURI_ROOT or vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
vim.opt.runtimepath:prepend(root)
require('tsuzuri.nvim.app').start({ root = root, args = vim.fn.argv() })
