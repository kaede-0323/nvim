-- Editor settings
require("config.options")
require("config.keymaps")
require("config.autocmd")

-- Plugin list and per-plugin setup, see lua/plugins/init.lua
require("plugins")

-- Self-contained features, ported from https://github.com/tonybanters/nvim
require("editor.terminal")
require("editor.docgen")
require("editor.textobjects")
require("editor.context")

-- Language servers, needs blink.cmp for the completion capabilities
require("config.lsp")
