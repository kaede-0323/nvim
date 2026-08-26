-- Teleplot receiver, implemented in lua/editor/teleplot
-- Commands: :Teleplot, :TeleplotClear, :TeleplotRenderer
require("editor.teleplot").setup({
  host = "127.0.0.1",
  port = 47269,
  -- Points kept per series, and lines kept in the log
  max_points = 1000,
  max_log_lines = 200,
  -- Redraws are coalesced to this interval while telemetry arrives
  redraw_interval_ms = 20,
  -- "auto", "image", "sixel" or "unicode"; auto never picks sixel on its own
  renderer = "sixel",
  plot_height = 10,
  -- Bind the socket at startup rather than on the first :Teleplot
  autostart = false,
  undo_levels = 15,
  -- Used until the terminal answers the cell size query
  sixel_cell_width = 10,
  sixel_cell_height = 20,
})

vim.keymap.set("n", "<leader>tp", "<cmd>Teleplot<cr>", { desc = "Toggle Teleplot dashboard" })
