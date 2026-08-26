-- Plot area drawn as a PNG and placed by image.nvim.
-- image.nvim is optional: it is reached only through pcall, and every failure
-- here makes the dashboard fall back to the Unicode renderer. Only the plot
-- rectangle is rasterised, so labels stay buffer text and no font is needed.

local png = require("editor.teleplot.png")

local M = {}

-- Approximate cell size in pixels. The exact value only affects how many
-- samples the raster holds, since image.nvim scales to the given cell geometry.
local CELL_WIDTH = 8
local CELL_HEIGHT = 16

-- A sixel band is six pixel rows tall
local SIXEL_BAND = 6

local SIXEL_TERMINALS = { "foot", "contour", "mlterm", "mintty", "yaft", "wezterm", "konsole" }

local state = {
  checked = false,
  available = false,
  reason = nil,
  notified = false,
  handles = {},
  frame = {},
}

local function api()
  local ok, image = pcall(require, "image")
  return ok and image or nil
end

local function tmux_supports_graphics()
  if not vim.env.TMUX then
    return true
  end
  local version = vim.system({ "tmux", "-V" }, { text = true }):wait()
  local major, minor = (version.stdout or ""):match("(%d+)%.(%d+)")
  if not major or tonumber(major) * 100 + tonumber(minor) < 303 then
    return false, "tmux older than 3.3"
  end
  local passthrough = vim.system({ "tmux", "show", "-gv", "allow-passthrough" }, { text = true }):wait()
  if not (passthrough.stdout or ""):match("on") then
    return false, "tmux allow-passthrough is off"
  end
  return true
end

local function terminal_supports_graphics()
  local term = (vim.env.TERM or ""):lower()
  local program = (vim.env.TERM_PROGRAM or ""):lower()
  if vim.env.KITTY_WINDOW_ID or term:find("kitty") or program:find("ghostty") or program:find("wezterm") then
    return true
  end
  if vim.env.KONSOLE_VERSION then
    return true
  end
  for _, name in ipairs(SIXEL_TERMINALS) do
    if term:find(name) or program:find(name) then
      return true
    end
  end
  if vim.fn.executable("ueberzugpp") == 1 then
    return true
  end
  return false, "no kitty, sixel or ueberzugpp backend detected for TERM=" .. (vim.env.TERM or "")
end

-- image.nvim reads the file to learn its size, so building one image object is
-- enough to tell that the plugin and its ImageMagick processor both work.
local function processor_works()
  local image = api()
  if not image then
    return false, "image.nvim is not installed"
  end
  local probe = vim.fs.joinpath(png.cache_dir(), "probe.png")
  local written = png.write(probe, png.canvas(1, 1, 0))
  if not written then
    return false, "cannot write to " .. png.cache_dir()
  end
  local ok, handle = pcall(image.from_file, probe, { id = "teleplot_probe" })
  if not ok or not handle then
    return false, "image.nvim could not read a probe image"
  end
  pcall(function()
    handle:clear()
  end)
  return true
end

local function has_ui()
  if #vim.api.nvim_list_uis() == 0 then
    return false, "no terminal user interface is attached"
  end
  return true
end

-- image.nvim renders without complaint when its backend cannot reach the
-- terminal, so a plot would silently come out blank. Everything that can be
-- checked up front therefore has to be checked here. Only the TERM sniff is a
-- guess, so :TeleplotRenderer image skips that one and keeps the rest.
local function probe(forced)
  local checks = { has_ui, tmux_supports_graphics, processor_works }
  if not forced then
    table.insert(checks, 2, terminal_supports_graphics)
  end
  for _, check in ipairs(checks) do
    local ok, reason = check()
    if not ok then
      return false, reason
    end
  end
  return true
end

--- Whether plots can be drawn as images, decided once per session.
--- @return boolean available
--- @return string|nil reason why not
function M.available()
  if state.checked then
    return state.available, state.reason
  end
  state.checked = true
  state.available, state.reason = probe(false)
  return state.available, state.reason
end

--- Reports once per session why the Unicode renderer was chosen.
function M.notify_fallback()
  if state.notified then
    return
  end
  state.notified = true
  local _, reason = M.available()
  vim.notify("teleplot: drawing Unicode plots, " .. (reason or "image rendering unavailable"), vim.log.levels.INFO)
end

local function disable(reason)
  state.available, state.reason = false, reason
  M.notify_fallback()
end

local function line(canvas, x0, y0, x1, y1, r, g, b)
  local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
  local sx = x0 < x1 and 1 or -1
  local sy = y0 < y1 and 1 or -1
  local err = dx + dy
  while true do
    png.set(canvas, x0, y0, r, g, b)
    png.set(canvas, x0, y0 + 1, r, g, b)
    if x0 == x1 and y0 == y1 then
      return
    end
    local double = 2 * err
    if double >= dy then
      err = err + dy
      x0 = x0 + sx
    end
    if double <= dx then
      err = err + dx
      y0 = y0 + sy
    end
  end
end

local function scaler(lo, hi, size)
  if hi <= lo then
    local middle = math.floor((size - 1) / 2)
    return function()
      return middle
    end
  end
  return function(value)
    local scaled = math.floor((value - lo) / (hi - lo) * (size - 1) + 0.5)
    return math.max(0, math.min(size - 1, scaled))
  end
end

--- Draws a plot rectangle into a canvas. Public so that the raster path can be
--- checked without a working image.nvim backend.
--- @param plot table series, bounds, cols, rows, background, axis_rgb and
--- optionally grid_rgb with grid_x and grid_y, cell_width and cell_height. Every entry of
--- series holds its own points and rgb triple.
--- @return table canvas
function M.rasterise(plot)
  local width = math.max(plot.cols * (plot.cell_width or CELL_WIDTH), 1)
  local height = math.max(plot.rows * (plot.cell_height or CELL_HEIGHT), 1)
  -- Sixel allocates whole six pixel bands, so a height that is not a multiple
  -- of six costs a band the reserved rows do not have and spills onto the line
  -- below, which Neovim then keeps repainting.
  height = math.max(math.floor(height / SIXEL_BAND) * SIXEL_BAND, SIXEL_BAND)
  local canvas = png.canvas(width, height, plot.background)
  local bounds = plot.bounds
  local to_x = scaler(bounds.xmin, bounds.xmax, width)
  local to_y = scaler(bounds.ymin, bounds.ymax, height)

  -- The dashboard decides the spacing, so that it can also name it on the axis
  if plot.grid_rgb then
    local gr, gg, gb = plot.grid_rgb[1], plot.grid_rgb[2], plot.grid_rgb[3]
    if plot.grid_x then
      for value = math.ceil(bounds.xmin / plot.grid_x) * plot.grid_x, bounds.xmax, plot.grid_x do
        local x = to_x(value)
        for y = 0, height - 1, 3 do
          png.set(canvas, x, y, gr, gg, gb)
        end
      end
    end
    if plot.grid_y then
      for value = math.ceil(bounds.ymin / plot.grid_y) * plot.grid_y, bounds.ymax, plot.grid_y do
        local y = height - 1 - to_y(value)
        for x = 0, width - 1, 3 do
          png.set(canvas, x, y, gr, gg, gb)
        end
      end
    end
  end

  if bounds.ymin < 0 and bounds.ymax > 0 then
    local ar, ag, ab = plot.axis_rgb[1], plot.axis_rgb[2], plot.axis_rgb[3]
    local zero = height - 1 - to_y(0)
    for x = 0, width - 1, 4 do
      png.set(canvas, x, zero, ar, ag, ab)
      png.set(canvas, x + 1, zero, ar, ag, ab)
    end
  end

  for _, member in ipairs(plot.series) do
    local red, green, blue = member.rgb[1], member.rgb[2], member.rgb[3]
    local previous
    for _, point in ipairs(member.points) do
      local x = to_x(point.x)
      local y = height - 1 - to_y(point.y)
      if previous then
        line(canvas, previous[1], previous[2], x, y, red, green, blue)
      else
        png.set(canvas, x, y, red, green, blue)
      end
      previous = { x, y }
    end
  end
  return canvas
end

-- image.nvim keys its cache on the file path, so each frame alternates between
-- two names to make sure the new contents are picked up.
local function frame_path(key)
  local slot = (state.frame[key] or 0) % 2 + 1
  state.frame[key] = slot
  local safe = key:gsub("%W", "_")
  return vim.fs.joinpath(png.cache_dir(), safe .. "_" .. slot .. ".png")
end

--- Draws one plot rectangle as an image.
--- @param key string stable identity of the plot, usually the series name
--- @param plot table points, bounds, cols, rows, colours
--- @param geometry table window, buffer, x and y in cells
--- @return boolean drawn
function M.render(key, plot, geometry)
  local image = api()
  if not image or not state.available then
    return false
  end

  local path = frame_path(key)
  local written, err = png.write(path, M.rasterise(plot))
  if not written then
    disable("cannot write plot images: " .. tostring(err))
    return false
  end

  M.clear(key)
  local ok, handle = pcall(image.from_file, path, {
    id = "teleplot_" .. key:gsub("%W", "_"),
    window = geometry.window,
    buffer = geometry.buffer,
    x = geometry.x,
    y = geometry.y,
    width = plot.cols,
    height = plot.rows,
  })
  if not ok or not handle then
    disable("image.nvim failed to build the plot image")
    return false
  end

  local rendered = pcall(function()
    handle:render()
  end)
  if not rendered then
    disable("image.nvim failed to render the plot image")
    return false
  end

  state.handles[key] = handle
  return true
end

--- Removes one rendered plot, or all of them when key is nil.
--- @param key string|nil
function M.clear(key)
  if key then
    local handle = state.handles[key]
    if handle then
      pcall(function()
        handle:clear()
      end)
      state.handles[key] = nil
    end
    return
  end
  for name in pairs(state.handles) do
    M.clear(name)
  end
end

--- Chooses the renderer, used by :TeleplotRenderer and by the renderer option.
--- Forcing "image" skips the TERM guess but still refuses when the backend
--- provably cannot draw, rather than leaving an empty plot area behind.
--- @param mode string "auto", "image" or "unicode"
--- @return boolean accepted
--- @return string|nil reason why the mode was refused
function M.set_mode(mode)
  if mode == "unicode" then
    state.checked, state.notified = true, true
    state.available, state.reason = false, "renderer forced to unicode"
    return true
  end

  state.notified = false
  if mode == "auto" then
    state.checked = false
    return true
  end

  local ok, reason = probe(true)
  state.checked = true
  state.available, state.reason = ok, reason
  if not ok then
    state.notified = true
  end
  return ok, reason
end

return M
