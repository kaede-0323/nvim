-- Sixel plot area. The canvas is encoded to a DEC sixel sequence and written
-- straight to the terminal, so this path needs neither image.nvim nor an
-- external converter, only a terminal that understands sixel.
-- Format reference: DEC STD 070 / the "All About SIXELs" document.

local bit = require("bit")
local png = require("editor.teleplot.png")

local M = {}

local ESC = "\27"
local DCS = ESC .. "P"
local ST = ESC .. "\\"

-- Sixel bands are six pixel rows tall and each byte carries six vertical dots
local BAND = 6
local SIXEL_BASE = 0x3F
local EMPTY = string.char(0x3F)
local MAX_COLORS = 256

local state = {
  checked = false,
  available = false,
  reason = nil,
  cell = { width = 10, height = 20 },
  measured = false,
  painted = {},
  passthrough = nil,
}

local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

-- tmux is built with sixel support here, in which case it renders the sequence
-- itself. With passthrough on it forwards the sequence untouched instead, which
-- also works and keeps the image out of tmux's own screen model.
local function tmux_passthrough()
  if state.passthrough ~= nil then
    return state.passthrough
  end
  if not vim.env.TMUX then
    state.passthrough = false
    return false
  end
  local result = vim.system({ "tmux", "show", "-gv", "allow-passthrough" }, { text = true }):wait()
  state.passthrough = (result.stdout or ""):match("on") ~= nil
  return state.passthrough
end

local function wrap_for_tmux(sequence)
  return DCS .. "tmux;" .. sequence:gsub(ESC, ESC .. ESC) .. ST
end

-- Passthrough hands the bytes to the outer terminal untouched, so the cursor
-- has to be placed in the terminal's coordinates rather than the pane's.
local function pane_offset()
  if not vim.env.TMUX or not tmux_passthrough() then
    return 0, 0
  end
  local result = vim.system({ "tmux", "display-message", "-p", "#{pane_left} #{pane_top}" }, { text = true }):wait()
  local left, top = (result.stdout or ""):match("(%d+)%s+(%d+)")
  return tonumber(left) or 0, tonumber(top) or 0
end

local function write(sequence)
  if vim.env.TMUX and tmux_passthrough() then
    sequence = wrap_for_tmux(sequence)
  end
  vim.fn.chansend(vim.v.stderr, sequence)
end

--- Asks the terminal for its cell size in pixels. Answers arrive later on the
--- TermResponse event, so the configured default is used until then. Two
--- questions are asked because terminals answer one or the other: CSI 16 t
--- reports the cell directly, CSI 14 t reports the whole text area, which the
--- current grid divides into a cell.
local function measure_cell()
  if state.measured or not has_ui() then
    return
  end
  state.measured = true
  vim.api.nvim_create_autocmd("TermResponse", {
    group = vim.api.nvim_create_augroup("user_teleplot_sixel", { clear = true }),
    desc = "Read the terminal cell size for Teleplot sixel plots",
    callback = function(event)
      local response = tostring((type(event.data) == "table" and event.data.sequence) or vim.v.termresponse or "")

      local height, width = response:match("\27%[6;(%d+);(%d+)t")
      if height and width then
        state.cell = { width = tonumber(width), height = tonumber(height) }
        return
      end

      height, width = response:match("\27%[4;(%d+);(%d+)t")
      if height and width and vim.o.lines > 0 and vim.o.columns > 0 then
        state.cell = {
          width = math.max(math.floor(tonumber(width) / vim.o.columns), 1),
          height = math.max(math.floor(tonumber(height) / vim.o.lines), 1),
        }
      end
    end,
  })
  vim.fn.chansend(vim.v.stderr, ESC .. "[16t" .. ESC .. "[14t")
end

--- Pixel size of one terminal cell, as measured or configured.
--- @return integer width
--- @return integer height
function M.cell_size()
  return state.cell.width, state.cell.height
end

--- @param user table|nil sixel_cell_width and sixel_cell_height
function M.setup(user)
  user = user or {}
  state.cell = {
    width = user.sixel_cell_width or state.cell.width,
    height = user.sixel_cell_height or state.cell.height,
  }
end

--- Whether sixel plots can be drawn. Only a missing UI rules it out outright,
--- since no terminal reliably advertises sixel support.
--- @param force boolean|nil ignore the cached decision
--- @return boolean available
--- @return string|nil reason
function M.available(force)
  if state.checked and not force then
    return state.available, state.reason
  end
  state.checked = true
  if not has_ui() then
    state.available, state.reason = false, "no terminal user interface is attached"
    return false, state.reason
  end
  state.available, state.reason = true, nil
  measure_cell()
  return true
end

local function percent(value)
  return math.floor(value * 100 / 255 + 0.5)
end

--- Encodes a canvas as a sixel sequence.
--- @param canvas table from png.canvas
--- @return string|nil sequence nil when the canvas needs more than 256 colours
function M.encode(canvas)
  local width, height, pixels = canvas.width, canvas.height, canvas.pixels
  local index_of, colors, ids = {}, {}, {}

  for position = 1, width * height do
    local base = (position - 1) * 3
    local key = pixels[base + 1] * 65536 + pixels[base + 2] * 256 + pixels[base + 3]
    local index = index_of[key]
    if not index then
      if #colors >= MAX_COLORS then
        return nil
      end
      index = #colors
      index_of[key] = index
      colors[index + 1] = key
    end
    ids[position] = index
  end

  -- P2 = 1 leaves unset dots untouched. With P2 = 0 they would be painted as
  -- background, so each colour pass in a band would erase the previous one.
  local out = { DCS .. "0;1;0q", string.format('"1;1;%d;%d', width, height) }
  for index, key in ipairs(colors) do
    local red, green, blue = math.floor(key / 65536) % 256, math.floor(key / 256) % 256, key % 256
    out[#out + 1] = string.format("#%d;2;%d;%d;%d", index - 1, percent(red), percent(green), percent(blue))
  end

  local band_colors = {}
  for top = 0, height - 1, BAND do
    local rows = math.min(BAND, height - top)

    for key in pairs(band_colors) do
      band_colors[key] = nil
    end
    for row = 0, rows - 1 do
      local line = (top + row) * width
      for x = 1, width do
        band_colors[ids[line + x]] = true
      end
    end

    local first = true
    for index = 0, #colors - 1 do
      if band_colors[index] then
        if not first then
          out[#out + 1] = "$"
        end
        first = false
        out[#out + 1] = "#" .. index

        local run_char, run_length = nil, 0
        local function flush()
          if not run_char then
            return
          end
          out[#out + 1] = run_length > 3 and ("!" .. run_length .. run_char) or run_char:rep(run_length)
        end
        for x = 1, width do
          local bits = 0
          for row = 0, rows - 1 do
            if ids[(top + row) * width + x] == index then
              bits = bits + bit.lshift(1, row)
            end
          end
          local char = string.char(SIXEL_BASE + bits)
          if char == run_char then
            run_length = run_length + 1
          else
            flush()
            run_char, run_length = char, 1
          end
        end
        -- a run of empty dots at the end of a row carries no information
        if run_char ~= EMPTY then
          flush()
        end
      end
    end
    -- `-` advances the terminal to the next sixel band. Sending it after the
    -- final band can advance into the next text row and scroll the screen when
    -- a plot reaches the bottom, making the image appear above its origin.
    if top + BAND < height then
      out[#out + 1] = "-"
    end
  end

  out[#out + 1] = ST
  return table.concat(out)
end

-- Sixel pixels belong to the cells they were painted on, and a terminal does
-- not always drop them just because Neovim repaints those cells. Erasing the
-- cells does. ECH clears exactly the rectangle, which matters under tmux
-- passthrough where the coordinates belong to the whole terminal and a wider
-- clear would blank the other panes.
local function erase_rect(rect)
  local out = { ESC .. "s" }
  for row = 0, rect.rows - 1 do
    out[#out + 1] = string.format(ESC .. "[%d;%dH" .. ESC .. "[%dX", rect.row + row, rect.column, rect.cols)
  end
  out[#out + 1] = ESC .. "u"
  write(table.concat(out))
end

--- Draws a canvas at a screen position, in cells counted from the window.
--- @param key string identity of the plot, so it can be repainted
--- @param canvas table
--- @param geometry table window, x and y in cells relative to the window
--- @return boolean drawn
function M.render(key, canvas, geometry)
  if not state.available then
    return false
  end
  local sequence = M.encode(canvas)
  if not sequence then
    return false
  end

  local origin = vim.fn.win_screenpos(geometry.window)
  if origin[1] == 0 then
    return false
  end
  local left, top = pane_offset()
  local row = origin[1] + geometry.y + top
  local column = origin[2] + geometry.x + left
  local rows = math.ceil(canvas.height / state.cell.height)
  local cols = math.ceil(canvas.width / state.cell.width)

  -- Repainting an identical plot at the same place costs nothing. A range
  -- change normally keeps its cell rectangle, but a terminal resize or a cell
  -- measurement arriving late can change that rectangle. Remove the prior
  -- rectangle in that case so bands outside the replacement cannot survive.
  local painted = state.painted[key]
  if painted then
    if painted.row == row and painted.column == column and painted.sequence == sequence then
      return true
    end
    if painted.row ~= row or painted.column ~= column or painted.rows ~= rows or painted.cols ~= cols then
      erase_rect(painted)
    end
  end

  write(ESC .. "7" .. string.format(ESC .. "[%d;%dH", row, column) .. sequence .. ESC .. "8")
  state.painted[key] = {
    row = row,
    column = column,
    sequence = sequence,
    rows = rows,
    cols = cols,
  }
  return true
end

--- Erases the plots that are no longer drawn, leaving the ones still in use.
--- @param keep table set of keys that were painted this frame
--- @return boolean erased whether anything had to be taken off the screen
function M.retain(keep)
  local erased = false
  for key, rect in pairs(state.painted) do
    if not keep[key] then
      erase_rect(rect)
      state.painted[key] = nil
      erased = true
    end
  end
  return erased
end

--- Takes the plots off the screen and has Neovim paint its own back.
--- @param key string|nil one plot, or every plot when nil
function M.clear(key)
  if not has_ui() then
    state.painted = key and state.painted or {}
    return
  end

  local rects = {}
  if key then
    if state.painted[key] then
      rects[1] = state.painted[key]
      state.painted[key] = nil
    end
  else
    for _, rect in pairs(state.painted) do
      rects[#rects + 1] = rect
    end
    state.painted = {}
  end
  if #rects == 0 then
    return
  end

  for _, rect in ipairs(rects) do
    erase_rect(rect)
  end
  -- Erasing the rectangles is enough on a terminal that drops the pixels with
  -- the cells. Outside tmux passthrough the display can also be erased whole,
  -- which no terminal ignores, and which only reaches this pane.
  if not (vim.env.TMUX and tmux_passthrough()) then
    write(ESC .. "[2J")
  end
  vim.cmd("redraw!")
end

return M
