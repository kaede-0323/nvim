-- Learn more about Neovim lua api
-- https://neovim.io/doc/user/lua-guide.html
-- https://vonheikemen.github.io/devlog/tools/build-your-first-lua-config-for-neovim/

vim.o.number = true
vim.o.relativenumber = true
vim.o.cursorline = true
-- vim.o.colorcolumn = "80"
vim.o.scrolloff = 8
vim.o.ignorecase = true
vim.o.smartcase = true
vim.o.hlsearch = false
vim.o.expandtab = true
vim.o.tabstop = 2
vim.o.shiftwidth = 2
vim.o.showmode = false
vim.o.termguicolors = true
vim.o.background = "dark"
vim.o.updatetime = 250
vim.o.timeoutlen = 300
vim.o.signcolumn = "yes"
vim.o.winborder = "single"
vim.o.splitbelow = true
vim.o.splitright = true
vim.o.undofile = true

vim.opt.iskeyword:append("-")
