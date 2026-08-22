-- See :help neogit.config
require("neogit").setup({
  integrations = {
    mini_pick = true,
  },
})

vim.keymap.set("n", "<leader>gg", "<cmd>Neogit<cr>", { desc = "Open NeoGit" })
