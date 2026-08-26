-- See :help image.nvim
-- Only the Teleplot dashboard draws images, and it reaches this plugin through
-- pcall, so the configuration stays valid on a terminal without graphics.
require("image").setup({
  -- The magick LuaRock is not installed, the ImageMagick binaries are
  processor = "magick_cli",
  integrations = {
    markdown = { enabled = false },
    neorg = { enabled = false },
    html = { enabled = false },
    css = { enabled = false },
  },
})
