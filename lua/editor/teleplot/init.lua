-- Teleplot receiver, a dependency free stand-in for the Teleplot desktop and
-- web viewers. Telemetry arrives over UDP from the firmware under development
-- and is plotted in a dashboard buffer, as images when the terminal supports
-- them and as Unicode braille otherwise.
-- Protocol reference: https://github.com/nesnes/teleplot

local dashboard = require("editor.teleplot.dashboard")
local groups = require("editor.teleplot.groups")
local image = require("editor.teleplot.image")
local palette = require("editor.teleplot.palette")
local protocol = require("editor.teleplot.protocol")
local sixel = require("editor.teleplot.sixel")
local store = require("editor.teleplot.store")
local udp = require("editor.teleplot.udp")

local M = {}

local defaults = {
  host = "127.0.0.1",
  port = 47269,
  max_points = 2000,
  max_log_lines = 200,
  redraw_interval_ms = 50,
  renderer = "auto",
  plot_height = 8,
  autostart = false,
  undo_levels = 50,
  -- Only used until the terminal answers the cell size query
  sixel_cell_width = 10,
  sixel_cell_height = 20,
}

local opts = vim.deepcopy(defaults)

-- Teleplot senders stamp their points with epoch milliseconds, so a point that
-- arrives without a timestamp has to be placed on the same scale
local function now()
  local seconds, microseconds = vim.uv.gettimeofday()
  return seconds * 1000 + math.floor(microseconds / 1000)
end

local function address()
  return string.format("%s:%d", opts.host, opts.port)
end

local function on_packet(packet)
  if store.apply(protocol.parse(packet, now())) then
    dashboard.mark_dirty()
  end
end

--- Binds the receiving socket.
--- @return boolean bound
function M.open()
  return udp.open(opts.host, opts.port, on_packet)
end

--- Releases the receiving socket and any rendered plots.
function M.close()
  udp.close()
  image.clear()
  sixel.clear()
end

--- Opens the dashboard, binding the socket on first use.
function M.show()
  M.open()
  dashboard.open()
end

--- Shows or hides the dashboard.
function M.toggle()
  if dashboard.is_visible() then
    dashboard.close()
  else
    M.show()
  end
end

--- Drops every stored series and log line.
function M.clear()
  store.clear_all()
  groups.reset()
  image.clear()
  sixel.clear()
  dashboard.mark_dirty()
  dashboard.redraw()
end

local RENDERERS = { auto = true, image = true, sixel = true, unicode = true }

--- Chooses the plot renderer for this session.
--- @param mode string "auto", "image", "sixel" or "unicode"
function M.renderer(mode)
  if not RENDERERS[mode] then
    vim.notify("teleplot: renderer must be auto, image, sixel or unicode", vim.log.levels.ERROR)
    return
  end
  local accepted, reason = dashboard.set_renderer(mode)
  if not accepted then
    vim.notify(
      "teleplot: " .. mode .. " rendering is unavailable, " .. (reason or "unknown reason") .. "; drawing Unicode plots",
      vim.log.levels.WARN
    )
  end
  dashboard.redraw()
end

--- Applies the configuration. Every option has a default, so calling this is
--- optional.
--- @param user table|nil see the defaults table at the top of this file
function M.setup(user)
  opts = vim.tbl_extend("force", vim.deepcopy(defaults), user or {})
  store.setup({ max_points = opts.max_points, max_log_lines = opts.max_log_lines })
  groups.setup({ undo_levels = opts.undo_levels })
  dashboard.setup({
    plot_height = opts.plot_height,
    redraw_interval_ms = opts.redraw_interval_ms,
    address = address(),
  })
  sixel.setup({ sixel_cell_width = opts.sixel_cell_width, sixel_cell_height = opts.sixel_cell_height })
  dashboard.set_renderer(opts.renderer)
  if opts.autostart then
    M.open()
  end
end

vim.api.nvim_create_user_command("Teleplot", function()
  M.toggle()
end, { desc = "Toggle the Teleplot dashboard" })

vim.api.nvim_create_user_command("TeleplotClear", function()
  M.clear()
end, { desc = "Drop stored Teleplot telemetry" })

vim.api.nvim_create_user_command("TeleplotRenderer", function(event)
  M.renderer(event.args)
end, {
  nargs = 1,
  desc = "Force the Teleplot plot renderer",
  complete = function()
    return { "auto", "image", "sixel", "unicode" }
  end,
})

local group = vim.api.nvim_create_augroup("user_teleplot", { clear = true })

vim.api.nvim_create_autocmd("ColorScheme", {
  group = group,
  desc = "Follow the colourscheme in the Teleplot dashboard",
  callback = function()
    palette.refresh()
    dashboard.redraw()
  end,
})

vim.api.nvim_create_autocmd({ "WinScrolled", "WinResized" }, {
  group = group,
  desc = "Keep Teleplot plots aligned with the window",
  callback = function()
    dashboard.mark_dirty()
  end,
})

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  desc = "Release the Teleplot socket",
  callback = function()
    M.close()
  end,
})

M.setup()

return M
