-- tsuzuri の入口。bin/tsuzuri が -u で読み込む。
-- Neovim に付いてくるプラグイン（netrw・matchparen など）は読み込まない。
vim.go.loadplugins = false
local root = vim.env.TSUZURI_ROOT or vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
vim.opt.runtimepath:prepend(root)
require('tsuzuri.nvim.app').start({ root = root, args = vim.fn.argv() })
