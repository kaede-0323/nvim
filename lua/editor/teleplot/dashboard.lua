-- The dashboard buffer. It lays out one block per series, decides which
-- renderer draws the plot rectangles, and coalesces redraws so that a fast
-- telemetry stream cannot drive the editor at packet rate.

local braille = require("editor.teleplot.braille")
local grid = require("editor.teleplot.grid")
local groups = require("editor.teleplot.groups")
local image = require("editor.teleplot.image")
local palette = require("editor.teleplot.palette")
local sixel = require("editor.teleplot.sixel")
local store = require("editor.teleplot.store")

local M = {}

-- Width of the value gutter, wide enough for a formatted number and a space
local GUTTER = 9

local namespace = vim.api.nvim_create_namespace("teleplot_dashboard")

local opts = {
  plot_height = 8,
  redraw_interval_ms = 50,
  address = "",
}

local state = {
  buf = nil,
  win = nil,
  timer = nil,
  pending = false,
  drawing = false,
  mode = "auto",
  entries = {},
  blocks = {},
  signature = nil,
  grid = {},
  grid_previous = {},
}

-- Resolves the configured mode to the renderer that actually draws. "auto"
-- never reaches for sixel on its own: no terminal reliably advertises the
-- support, and a terminal without it would print the sequence as rubbish.
local function pick()
  if state.mode == "unicode" then
    return "unicode"
  end
  if state.mode == "sixel" then
    return sixel.available() and "sixel" or "unicode"
  end
  if state.mode == "image" then
    return image.available() and "image" or "unicode"
  end
  return image.available() and "image" or "unicode"
end

local function format_number(value)
  if value == 0 then
    return "0"
  end
  local size = math.abs(value)
  if size >= 1e6 or size < 1e-3 then
    return string.format("%.2e", value)
  end
  if size >= 100 then
    return string.format("%.1f", value)
  end
  return (string.format("%.3f", value):gsub("0+$", ""):gsub("%.$", ""))
end

local function format_time(milliseconds)
  if milliseconds > 1e12 then
    return os.date("%H:%M:%S", math.floor(milliseconds / 1000))
  end
  return string.format("%.3f", milliseconds / 1000)
end

local function severity_group(text)
  local lowered = text:lower()
  if lowered:find("error") or lowered:find("fail") or lowered:find("panic") or lowered:find("fatal") then
    return palette.prefix .. "LogError"
  end
  if lowered:find("warn") then
    return palette.prefix .. "LogWarn"
  end
  return palette.prefix .. "Log"
end

--- The series of a group that the store still holds.
local function members_of(group)
  local members = {}
  for _, name in ipairs(group.members) do
    local series = store.get(name)
    if series then
      members[#members + 1] = series
    end
  end
  return members
end

--- The newest point across a group, which is what its time axis counts back
--- from. Shifting each member against its own newest would slide them apart.
local function reference_of(members)
  local newest
  for _, series in ipairs(members) do
    if series.latest and (not newest or series.latest.x > newest) then
      newest = series.latest.x
    end
  end
  return newest or 0
end

--- Colour position of every series, keyed by name, so that a series keeps its
--- colour wherever it is moved.
local function positions()
  local map = {}
  for index, name in ipairs(store.order) do
    map[name] = index
  end
  return map
end

--- Points and extent of one group, ready for a renderer. Members of a shared
--- plot are scaled onto 0..1 against their own extent, so a reading in the
--- thousands cannot flatten one in the units.
--- @param group table
--- @return table|nil plot nil while no member holds two points
local function build_plot(group)
  local members = members_of(group)
  local extent = store.bounds_all(members)
  if not extent then
    return nil
  end

  local relative = members[1].kind == "time"
  local reference = relative and reference_of(members) or 0
  local normalise = #members > 1
  local drawn = {}

  for _, series in ipairs(members) do
    local own = store.bounds(series)
    local span = own and (own.ymax - own.ymin) or 0
    local points = {}
    for _, point in store.ring_iter(series.points) do
      local y = point.y
      if normalise then
        y = span > 0 and (point.y - own.ymin) / span or 0.5
      end
      points[#points + 1] = { x = relative and (point.x - reference) / 1000 or point.x, y = y }
    end
    drawn[#drawn + 1] = { name = series.name, points = points }
  end

  return {
    members = members,
    series = drawn,
    relative = relative,
    normalise = normalise,
    bounds = {
      xmin = relative and (extent.xmin - reference) / 1000 or extent.xmin,
      xmax = relative and (extent.xmax - reference) / 1000 or extent.xmax,
      ymin = normalise and 0 or extent.ymin,
      ymax = normalise and 1 or extent.ymax,
    },
  }
end

local Layout = {}
Layout.__index = Layout

local function new_layout()
  return setmetatable({ lines = {}, highlights = {}, images = {}, entries = {}, blocks = {} }, Layout)
end

function Layout:add(text, group, col_start, col_end)
  self.lines[#self.lines + 1] = text
  if group then
    self.highlights[#self.highlights + 1] = {
      row = #self.lines - 1,
      col_start = col_start or 0,
      col_end = col_end or #text,
      group = group,
    }
  end
  return #self.lines - 1
end

function Layout:highlight(row, col_start, col_end, group)
  self.highlights[#self.highlights + 1] = { row = row, col_start = col_start, col_end = col_end, group = group }
end

local function plot_width()
  local width = state.win and vim.api.nvim_win_is_valid(state.win) and vim.api.nvim_win_get_width(state.win)
    or vim.o.columns
  return math.max(width - GUTTER - 1, 4)
end

--- Lays out the legend of a group, wrapping onto further lines rather than
--- truncating, and records where every series entry landed so that the cursor
--- can be mapped back to a series.
local function add_legend(layout, plot, index, colors, width)
  -- Wrapping is decided on display width, while the spans handed to extmarks
  -- and to the cursor lookup are byte offsets. A name in a wide script needs
  -- both, and they are not the same number.
  local pieces, spans, bytes, columns = {}, {}, 0, 0

  local function flush()
    if #pieces > 0 then
      local row = layout:add(table.concat(pieces))
      for _, span in ipairs(spans) do
        layout:highlight(row, span.col_start, span.col_end, span.group)
        layout.entries[#layout.entries + 1] = {
          row = row,
          col_start = span.col_start,
          col_end = span.col_end,
          name = span.name,
          group = index,
        }
      end
    end
    pieces, spans, bytes, columns = {}, {}, 0, 0
  end

  for _, series in ipairs(plot.members) do
    local unit = series.unit and (" " .. series.unit) or ""
    local latest = series.latest and format_number(series.latest.y) or "-"
    local text = series.name .. "  " .. latest .. unit
    local cells = vim.fn.strdisplaywidth(text)
    local separator = columns > 0 and "  " or ""
    if columns > 0 and columns + #separator + cells > width then
      flush()
      separator = ""
    end
    pieces[#pieces + 1] = separator
    bytes, columns = bytes + #separator, columns + #separator
    spans[#spans + 1] = {
      col_start = bytes,
      col_end = bytes + #text,
      name = series.name,
      group = palette.series_group(colors[series.name] or 1),
    }
    pieces[#pieces + 1] = text
    bytes, columns = bytes + #text, columns + cells
  end
  flush()
end

local function build_group(layout, group, index, colors, use_image)
  local first_row = #layout.lines
  local plot = build_plot(group)
  local cols = plot_width()

  if not plot then
    local row = layout:add(table.concat(group.members, "  "), palette.prefix .. "Title")
    local offset = 0
    for _, name in ipairs(group.members) do
      layout.entries[#layout.entries + 1] = {
        row = row,
        col_start = offset,
        col_end = offset + #name,
        name = name,
        group = index,
      }
      offset = offset + #name + 2
    end
    layout:add("  waiting for data", palette.prefix .. "Label")
    layout.blocks[#layout.blocks + 1] = { first = first_row, last = #layout.lines - 1, group = index }
    return
  end

  add_legend(layout, plot, index, colors, cols)

  local rows = math.max(opts.plot_height - 1, 1)
  local bounds = plot.bounds
  local gutter_group = palette.prefix .. "Label"
  local top = plot.normalise and "1" or format_number(bounds.ymax)
  local bottom = plot.normalise and "0" or format_number(bounds.ymin)

  local drawn = {}
  for _, member in ipairs(plot.series) do
    local position = colors[member.name] or 1
    drawn[#drawn + 1] = {
      points = member.points,
      group = palette.series_group(position),
      rgb = { palette.to_rgb(palette.series_color(position)) },
    }
  end

  local canvas = {
    series = drawn,
    bounds = bounds,
    cols = cols,
    rows = rows,
    axis_group = palette.prefix .. "Axis",
    background = palette.get().bg,
    axis_rgb = { palette.to_rgb(palette.get().axis) },
    grid_rgb = { palette.to_rgb(palette.get().grid) },
  }

  -- Keyed on the members as well as the group, so a spacing is only carried
  -- over while the plot is still showing the same thing
  local key = group.id .. ":" .. table.concat(group.members, ",")
  local kept = state.grid_previous[key] or {}
  canvas.grid_x = grid.step(bounds.xmax - bounds.xmin, 6, kept.x)
  canvas.grid_y = grid.step(bounds.ymax - bounds.ymin, 4, kept.y)
  state.grid[key] = { x = canvas.grid_x, y = canvas.grid_y }

  local function gutter(position)
    local label = ""
    if position == 1 then
      label = top
    elseif position == rows then
      label = bottom
    end
    return string.format("%" .. GUTTER .. "s", label .. " ")
  end

  if use_image then
    local plot_first = #layout.lines
    for position = 1, rows do
      layout:add(gutter(position) .. string.rep(" ", cols), gutter_group, 0, GUTTER)
    end
    canvas.cell_width, canvas.cell_height = sixel.cell_size()
    layout.images[#layout.images + 1] = { key = "group_" .. group.id, plot = canvas, row = plot_first }
    -- The terminal decides how many cells the image really covers, and it can
    -- round up past the rows reserved for it. A spacer keeps that overshoot off
    -- the x label row, which would otherwise be repainted under the image and
    -- make the plot blink.
    layout:add("")
  else
    local rendered = braille.render(canvas)
    for position, line in ipairs(rendered.lines) do
      layout:add(gutter(position) .. line, gutter_group, 0, GUTTER)
    end
    local plot_first = #layout.lines - rows
    for _, item in ipairs(rendered.highlights) do
      layout:highlight(plot_first + item.row, GUTTER + item.col_start, GUTTER + item.col_end, item.group)
    end
  end

  local suffix = plot.relative and "s" or ""
  local left = format_number(bounds.xmin) .. suffix
  local right = format_number(bounds.xmax) .. suffix

  -- A grid is only worth measuring against when its spacing is named, since an
  -- automatic spacing changes as the range does
  local middle = ""
  if use_image then
    local parts = {}
    if canvas.grid_y and not plot.normalise then
      local unit = plot.members[1].unit and (" " .. plot.members[1].unit) or ""
      parts[#parts + 1] = format_number(canvas.grid_y) .. unit .. "/div"
    end
    if canvas.grid_x then
      parts[#parts + 1] = format_number(canvas.grid_x) .. suffix .. "/div"
    end
    middle = table.concat(parts, "  ")
  end

  local line
  local room = cols - #left - #right
  if #middle > 0 and room >= #middle + 4 then
    local before = math.floor((room - #middle) / 2)
    line = left .. string.rep(" ", before) .. middle .. string.rep(" ", room - #middle - before) .. right
  else
    line = left .. string.rep(" ", math.max(room, 1)) .. right
  end
  layout:add(string.rep(" ", GUTTER) .. line, gutter_group)
  layout.blocks[#layout.blocks + 1] = { first = first_row, last = #layout.lines - 1, group = index }
end

local function build()
  local layout = new_layout()
  local mode = pick()
  local use_image = mode ~= "unicode"
  -- Grid spacings are rebuilt every frame from the previous frame's, so a plot
  -- that is gone stops being remembered
  state.grid_previous, state.grid = state.grid, {}
  groups.sync()
  local colors = positions()

  layout:add(
    string.format("Teleplot  %s  renderer: %s  series: %d", opts.address, mode, store.count()),
    palette.prefix .. "Header"
  )

  for index, group in ipairs(groups.list()) do
    layout:add("")
    build_group(layout, group, index, colors, use_image)
  end

  if store.log.count > 0 then
    layout:add("")
    layout:add("log", palette.prefix .. "Title")
    for _, entry in store.ring_iter(store.log) do
      layout:add(format_time(entry.time) .. "  " .. entry.text, severity_group(entry.text))
    end
  end

  if #layout.lines == 1 then
    layout:add("")
    layout:add("  no telemetry received yet", palette.prefix .. "Label")
  end

  return layout
end

--- The series entries of the last layout, for tests and for callers that need
--- to know where a series is shown.
--- @return table entries
function M.entries()
  return state.entries
end

function M.is_visible()
  return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function apply(layout)
  local buf = state.buf
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, layout.lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  for _, item in ipairs(layout.highlights) do
    local line = layout.lines[item.row + 1] or ""
    local finish = math.min(item.col_end, #line)
    if item.col_start < finish then
      pcall(vim.api.nvim_buf_set_extmark, buf, namespace, item.row, item.col_start, {
        end_row = item.row,
        end_col = finish,
        hl_group = item.group,
      })
    end
  end
  state.entries = layout.entries
  state.blocks = layout.blocks
end

--- Redraws the dashboard, doing nothing while it is not on screen.
function M.redraw()
  if not M.is_visible() or state.drawing then
    return
  end
  state.drawing = true
  local ok, err = pcall(M.draw)
  state.drawing = false
  if not ok then
    error(err)
  end
end

function M.draw()
  local layout = build()
  apply(layout)

  image.clear()

  local mode = pick()
  if #layout.images == 0 then
    if mode == "sixel" and sixel.retain({}) then
      vim.cmd("redraw!")
    end
    return
  end

  local topline = vim.fn.line("w0", state.win)
  local height = vim.api.nvim_win_get_height(state.win)

  -- Sixel is written straight to the terminal, outside Neovim's screen model,
  -- so the buffer text has to reach the screen before the plots are painted
  -- over it. A full repaint also wipes the previous frame, but doing that every
  -- time makes the plots blink, so it is kept for the frames where the layout
  -- actually moved and a stale image could be left behind.
  if mode == "sixel" then
    local signature = table.concat({
      #layout.lines,
      #layout.images,
      topline,
      height,
      vim.api.nvim_win_get_width(state.win),
    }, ":")
    vim.cmd(signature == state.signature and "redraw" or "redraw!")
    state.signature = signature
  end

  local failed = false
  local painted = {}
  for _, item in ipairs(layout.images) do
    local y = item.row - topline + 1
    if y >= 0 and y + item.plot.rows <= height then
      local drawn
      if mode == "sixel" then
        drawn = sixel.render(item.key, image.rasterise(item.plot), {
          window = state.win,
          x = GUTTER,
          y = y,
        })
      else
        drawn = image.render(item.key, item.plot, {
          window = state.win,
          buffer = state.buf,
          x = GUTTER,
          y = y,
        })
      end
      if drawn then
        painted[item.key] = true
      end
      failed = failed or not drawn
    end
  end

  -- A plot that scrolled out of view or lost its group is still on the screen
  -- until its cells are erased, so the ones no longer painted have to go
  if mode == "sixel" and sixel.retain(painted) then
    vim.cmd("redraw!")
  end

  -- The plot rows were left blank for the images to sit on. A backend that only
  -- fails once it is asked to draw would leave them blank for good, so the
  -- Unicode renderer has to take the frame over straight away.
  if failed and pick() == "unicode" then
    apply(build())
    image.clear()
  end
end

--- Marks the view stale. Redraws are coalesced and skipped while hidden.
function M.mark_dirty()
  if not M.is_visible() or state.pending or state.drawing then
    return
  end
  state.timer = state.timer or vim.uv.new_timer()
  state.pending = true
  state.timer:start(
    opts.redraw_interval_ms,
    0,
    vim.schedule_wrap(function()
      state.pending = false
      M.redraw()
    end)
  )
end

--- The series entry under the cursor. A cursor past the last entry on a legend
--- line still selects that line's last entry, so the operations stay usable
--- without aiming at a name exactly.
local function entry_at(row, col)
  local fallback
  for _, entry in ipairs(state.entries) do
    if entry.row == row then
      if col >= entry.col_start and col < entry.col_end then
        return entry
      end
      fallback = entry
    end
  end
  return fallback
end

local function group_at(row)
  for _, block in ipairs(state.blocks) do
    if row >= block.first and row <= block.last then
      return block.group
    end
  end
end

local function cursor()
  local position = vim.api.nvim_win_get_cursor(state.win)
  return position[1] - 1, position[2]
end

local function jump(step)
  local row, col = cursor()
  local target
  for _, entry in ipairs(state.entries) do
    local after = entry.row > row or (entry.row == row and entry.col_start > col)
    local before = entry.row < row or (entry.row == row and entry.col_start < col)
    if step > 0 and after then
      target = entry
      break
    elseif step < 0 and before then
      target = entry
    end
  end
  if target then
    vim.api.nvim_win_set_cursor(state.win, { target.row + 1, target.col_start })
  end
end

--- Runs a grouping operation, reporting a refusal rather than raising.
local function operate(action)
  local ok, reason = action()
  if not ok then
    vim.notify("teleplot: " .. (reason or "not possible here"), vim.log.levels.WARN)
    return
  end
  M.redraw()
end

local function on_series(action)
  return function()
    local entry = entry_at(cursor())
    if not entry then
      vim.notify("teleplot: put the cursor on a series name", vim.log.levels.WARN)
      return
    end
    operate(function()
      return action(entry.name)
    end)
  end
end

local function ensure_buf()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    return state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "teleplot"
  pcall(vim.api.nvim_buf_set_name, buf, "teleplot://dashboard")

  vim.keymap.set("n", "q", function()
    M.close()
  end, { buffer = buf, desc = "Close Teleplot dashboard" })
  vim.keymap.set("n", "j", function()
    jump(1)
  end, { buffer = buf, desc = "Next series" })
  vim.keymap.set("n", "k", function()
    jump(-1)
  end, { buffer = buf, desc = "Previous series" })

  vim.keymap.set("n", "yy", on_series(groups.yank), { buffer = buf, desc = "Yank series" })
  vim.keymap.set("n", "dd", on_series(groups.cut), { buffer = buf, desc = "Cut series out of its plot" })
  vim.keymap.set("n", "p", function()
    local row = cursor()
    operate(function()
      return groups.paste(group_at(row))
    end)
  end, { buffer = buf, desc = "Add yanked series to this plot" })
  vim.keymap.set("n", "P", function()
    local row = cursor()
    operate(function()
      return groups.paste_new(group_at(row))
    end)
  end, { buffer = buf, desc = "Paste yanked series as its own plot" })
  vim.keymap.set("n", "u", function()
    operate(groups.undo)
  end, { buffer = buf, desc = "Undo the last plot change" })

  state.buf = buf
  return buf
end

--- Opens the dashboard, reusing its buffer and window.
function M.open()
  local buf = ensure_buf()
  if not M.is_visible() then
    vim.cmd("botright vsplit")
    state.win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(state.win, buf)
    vim.api.nvim_win_set_width(state.win, math.max(60, math.floor(vim.o.columns * 0.4)))
    vim.wo[state.win].number = false
    vim.wo[state.win].relativenumber = false
    vim.wo[state.win].signcolumn = "no"
    vim.wo[state.win].cursorline = false
    vim.wo[state.win].wrap = false
  end
  if not image.available() then
    image.notify_fallback()
  end
  M.redraw()
end

--- Chooses the plot renderer.
--- @param mode string "auto", "image", "sixel" or "unicode"
--- @return boolean accepted
--- @return string|nil reason
function M.set_renderer(mode)
  local accepted, reason = true, nil
  if mode == "image" then
    accepted, reason = image.set_mode("image")
  elseif mode == "sixel" then
    accepted, reason = sixel.available(true)
  elseif mode == "unicode" then
    image.set_mode("unicode")
  elseif mode == "auto" then
    image.set_mode("auto")
  end
  state.mode = accepted and mode or "unicode"
  image.clear()
  sixel.clear()
  return accepted, reason
end

function M.renderer()
  return pick()
end

function M.close()
  image.clear()
  if M.is_visible() then
    vim.api.nvim_win_close(state.win, true)
  end
  state.win = nil
  state.signature = nil
  -- After the window is gone, so that the repaint following the erase draws the
  -- layout that is actually left behind
  sixel.clear()
end

function M.toggle()
  if M.is_visible() then
    M.close()
  else
    M.open()
  end
end

--- @param user table|nil plot_height, redraw_interval_ms and address
function M.setup(user)
  opts = vim.tbl_extend("force", opts, user or {})
end

return M
