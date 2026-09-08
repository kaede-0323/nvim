-- See :help image.nvim
-- Only the Teleplot dashboard draws images, and it reaches this plugin through
-- pcall, so the configuration stays valid on a terminal without graphics.
-- image.nvim defaults to the Kitty backend. That backend accepts render calls
-- on a Sixel terminal but the terminal ignores its output, leaving the image
-- renderer blank. Select the protocol the current terminal actually exposes.
local term = (vim.env.TERM or ""):lower()
local program = (vim.env.TERM_PROGRAM or ""):lower()
local kitty = vim.env.KITTY_WINDOW_ID or term:find("kitty") or program:find("ghostty") or program:find("wezterm")
local sixel = vim.env.KONSOLE_VERSION
  or term:find("foot")
  or term:find("contour")
  or term:find("mlterm")
  or term:find("mintty")
  or term:find("yaft")
  or term:find("konsole")

require("image").setup({
  backend = kitty and "kitty" or sixel and "sixel" or "kitty",
  -- The magick LuaRock is not installed, the ImageMagick binaries are
  processor = "magick_cli",
  integrations = {
    markdown = { enabled = false },
    neorg = { enabled = false },
    html = { enabled = false },
    css = { enabled = false },
  },
})

