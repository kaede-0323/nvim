-- NOTE: To install a plugin you just need to add the URL to the repository.
-- But as soon as you need to add more information, like the git branch or
-- commit, use the "plugin spec" form. See :help vim.pack

vim.pack.add({
  "https://github.com/metalelf0/kintsugi-nvim",
  "https://github.com/folke/which-key.nvim",
  "https://github.com/neovim/nvim-lspconfig",
  "https://github.com/stevearc/oil.nvim",
  "https://github.com/malewicz1337/oil-git.nvim",
  "https://github.com/NeogitOrg/neogit",
  { src = "https://github.com/nvim-mini/mini.nvim", version = "main" },
  { src = "https://github.com/VonHeikemen/ts-enable.nvim", version = "v2.x" },
  { src = "https://github.com/Saghen/blink.cmp", version = "v1.10.2" },
  "https://github.com/coder/claudecode.nvim",
  "https://github.com/nvim-lua/plenary.nvim",
  { src = "https://github.com/ThePrimeagen/harpoon", version = "harpoon2" },
  "https://github.com/mbbill/undotree",
  "https://github.com/christoomey/vim-tmux-navigator",
  "https://github.com/hiasr/vim-zellij-navigator.nvim",
  "https://github.com/chrisbra/Recover.vim",
  "https://github.com/minigian/juan-logs.nvim",
  "https://github.com/3rd/image.nvim",
})

require("plugins.colorscheme")
require("plugins.treesitter")
require("plugins.mini")
require("plugins.oil")
require("plugins.blink")
require("plugins.neogit")
require("plugins.claudecode")
require("plugins.harpoon")
require("plugins.undotree")
require("plugins.whichkey")
require("plugins.image")
require("plugins.teleplot")
require("plugins.zellij-navigator")
