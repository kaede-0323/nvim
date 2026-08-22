-- See :help which-key.nvim-which-key-setup
require("which-key").setup({
  preset = "helix",
  icons = {
    mappings = false,
    keys = {
      Space = "Space",
      Esc = "Esc",
      BS = "Backspace",
      C = "Ctrl-",
    },
  },
})

require("which-key").add({
  { "<leader>f", group = "Fuzzy Find" },
  { "<leader>b", group = "Buffer" },
  { "<leader>g", group = "Git" },
  { "<leader>a", group = "AI / Claude Code" },
  { "<leader>h", group = "Harpoon" },
  { "<leader>t", group = "Toggle" },
  { "<leader>c", group = "Quickfix" },
  { "<leader>d", group = "Docs" },
})
