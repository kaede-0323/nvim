-- See :help blink-cmp-config
require("blink.cmp").setup({
  keymap = { preset = "default" },
  snippets = { preset = "mini_snippets" },
  sources = {
    default = { "lsp", "path", "snippets", "buffer" },
  },
  fuzzy = { implementation = "prefer_rust_with_warning" },
})
