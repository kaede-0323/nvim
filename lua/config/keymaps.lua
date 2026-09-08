-- Basic clipboard interaction

vim.keymap.set({ "n", "x" }, "gy", '"+y', { desc = "Copy to clipboard" })
vim.keymap.set({ "n", "x" }, "gd", '"+d', { desc = "Cut to clipboard" })
vim.keymap.set({ "n", "x" }, "gp", '"+p', { desc = "Paste clipboard content" })

-- Basic window interaction
vim.keymap.set("n", "<M-h>", "<Cmd>wincmd <<CR>")
vim.keymap.set("n", "<M-j>", "<Cmd>wincmd -<CR>")
vim.keymap.set("n", "<M-k>", "<Cmd>wincmd +<CR>")
vim.keymap.set("n", "<M-l>", "<Cmd>wincmd ><CR>")

vim.keymap.set("n", "<C-h>", "<Cmd>wincmd h<CR>")
vim.keymap.set("n", "<C-j>", "<Cmd>wincmd j<CR>")
vim.keymap.set("n", "<C-k>", "<Cmd>wincmd k<CR>")
vim.keymap.set("n", "<C-l>", "<Cmd>wincmd l<CR>")

-- Terminal Keymap
vim.keymap.set("t", "<Esc>", [[<C-\><C-n>]])

-- Move the selection around and keep it selected
vim.keymap.set("x", "J", ":m '>+1<CR>gv=gv", { desc = "Move selection down" })
vim.keymap.set("x", "K", ":m '<-2<CR>gv=gv", { desc = "Move selection up" })

-- Keep the cursor parked while joining, scrolling and searching
vim.keymap.set("n", "J", "mzJ`z")
vim.keymap.set("n", "<C-d>", "<C-d>zz")
vim.keymap.set("n", "<C-u>", "<C-u>zz")
vim.keymap.set("n", "n", "nzzzv")
vim.keymap.set("n", "N", "Nzzzv")

-- Keep the unnamed register out of the way
vim.keymap.set("x", "<leader>p", [["_dP]], { desc = "Paste over selection" })
vim.keymap.set({ "n", "x" }, "<leader>D", [["_d]], { desc = "Delete without yanking" })

vim.keymap.set("i", "<C-c>", "<Esc>")
vim.keymap.set("n", "Q", "<nop>")

-- Quickfix and location lists; <C-j> and <C-k> stay on window navigation
vim.keymap.set("n", "]q", "<cmd>cnext<CR>zz", { desc = "Next quickfix item" })
vim.keymap.set("n", "[q", "<cmd>cprev<CR>zz", { desc = "Previous quickfix item" })
vim.keymap.set("n", "]l", "<cmd>lnext<CR>zz", { desc = "Next location item" })
vim.keymap.set("n", "[l", "<cmd>lprev<CR>zz", { desc = "Previous location item" })
vim.keymap.set("n", "<leader>co", "<cmd>copen<CR>", { desc = "Open quickfix list" })
vim.keymap.set("n", "<leader>cl", "<cmd>cclose<CR>", { desc = "Close quickfix list" })

vim.keymap.set("n", "<leader>s", [[:s/\<<C-r><C-w>\>//gI<Left><Left><Left>]], { desc = "Replace word on line" })
vim.keymap.set("n", "<leader>x", "<cmd>!chmod +x %<CR>", { silent = true, desc = "Make file executable" })
vim.keymap.set("n", "<leader>mm", "<cmd>make<CR>", { desc = "Run make" })
vim.keymap.set("n", "<leader>rl", "<cmd>source $MYVIMRC<CR>", { desc = "Reload config" })
vim.keymap.set("n", "<leader>li", "<cmd>checkhealth vim.lsp<CR>", { desc = "LSP info" })
