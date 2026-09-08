-- See :help MiniIcons.config
-- Change style to 'glyph' if you have a font with fancy icons
require("mini.icons").setup({ style = "ascii" })

-- See :help MiniSurround.config
require("mini.surround").setup({})

-- See :help MiniNotify.config
require("mini.notify").setup({
  lsp_progress = { enable = false },
})

-- See :help MiniBufremove.config
require("mini.bufremove").setup({})

-- Close buffer and preserve window layout
vim.keymap.set("n", "<leader>bc", "<cmd>lua pcall(MiniBufremove.delete)<cr>", { desc = "Close buffer" })

-- See :help MiniPick.config
require("mini.pick").setup({})

-- See :help MiniPairs.config
require("mini.pairs").setup({})

-- See available pickers
-- :help MiniPick.builtin
-- :help MiniExtra.pickers
vim.keymap.set("n", "<leader>?", "<cmd>Pick oldfiles<cr>", { desc = "Search file history" })
vim.keymap.set("n", "<leader><space>", "<cmd>Pick buffers<cr>", { desc = "Search open files" })
vim.keymap.set("n", "<leader>ff", "<cmd>Pick files<cr>", { desc = "Search all files" })
vim.keymap.set("n", "<leader>fg", "<cmd>Pick grep_live<cr>", { desc = "Search in project" })
vim.keymap.set("n", "<leader>fd", "<cmd>Pick diagnostic<cr>", { desc = "Search diagnostics" })
vim.keymap.set("n", "<leader>fs", "<cmd>Pick buf_lines<cr>", { desc = "Buffer local search" })

-- See :help MiniStatusline.config
require("mini.statusline").setup({})

-- See :help MiniExtra
require("mini.extra").setup({})

-- See :help MiniSnippets.config
-- Reads snippets/<lang>.json and snippets/<lang>/**/*.json from 'runtimepath'
local gen_loader = require("mini.snippets").gen_loader
require("mini.snippets").setup({
  snippets = { gen_loader.from_lang() },
})
