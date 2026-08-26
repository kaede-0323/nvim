-- Unicode plot area. Every terminal cell carries a 2x4 dot grid, encoded as
-- U+2800 plus the bitmask of the dots that are set, which gives eight times the
-- resolution of a character plot without needing terminal graphics.
-- Only the plot rectangle is drawn here; labels stay buffer text, so the layout
-- matches what the image renderer produces. A plot may hold several series, in
-- which case a cell claimed by more than one takes the colour of the last drawn.

local bit = require("bit")

local M = {}

local BRAILLE_BASE = 0x2800

-- Bit of each dot, indexed by [column within the cell][row within the cell]
local DOT_BITS = {
  [0] = { 0x01, 0x02, 0x04, 0x40 },
  [1] = { 0x08, 0x10, 0x20, 0x80 },
}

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

local function set_dot(cells, owners, x, y, group, overwrite)
  local col, row = math.floor(x / 2), math.floor(y / 4)
  local mask = DOT_BITS[x % 2][y % 4 + 1]
  cells[row] = cells[row] or {}
  owners[row] = owners[row] or {}
  cells[row][col] = bit.bor(cells[row][col] or 0, mask)
  if overwrite or not owners[row][col] then
    owners[row][col] = group
  end
end

local function draw_line(cells, owners, x0, y0, x1, y1, group)
  local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
  local sx = x0 < x1 and 1 or -1
  local sy = y0 < y1 and 1 or -1
  local err = dx + dy
  while true do
    set_dot(cells, owners, x0, y0, group, true)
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

--- Draws one or more series into a plot rectangle.
--- @param plot table series, bounds, cols, rows and axis_group, where every
--- entry of series holds its own points and highlight group
--- @return table rendered lines and highlight runs relative to the rectangle
function M.render(plot)
  local cols, rows = plot.cols, plot.rows
  local lines, highlights = {}, {}
  if cols < 2 or rows < 1 then
    return { lines = lines, highlights = highlights }
  end

  local width, height = cols * 2, rows * 4
  local bounds = plot.bounds
  local to_x = scaler(bounds.xmin, bounds.xmax, width)
  local to_y = scaler(bounds.ymin, bounds.ymax, height)
  local cells, owners = {}, {}

  -- The zero line only appears where no series has claimed the cell
  if bounds.ymin < 0 and bounds.ymax > 0 then
    local zero = height - 1 - to_y(0)
    for x = 0, width - 1, 2 do
      set_dot(cells, owners, x, zero, plot.axis_group, false)
    end
  end

  for _, member in ipairs(plot.series) do
    local previous
    for _, point in ipairs(member.points) do
      local x = to_x(point.x)
      local y = height - 1 - to_y(point.y)
      if previous then
        draw_line(cells, owners, previous[1], previous[2], x, y, member.group)
      else
        set_dot(cells, owners, x, y, member.group, true)
      end
      previous = { x, y }
    end
  end

  for row = 0, rows - 1 do
    local cell_row, owner_row = cells[row] or {}, owners[row] or {}
    local pieces, offset = {}, 0
    local run_start, run_owner = nil, nil
    for col = 0, cols - 1 do
      local mask = cell_row[col]
      local text = mask and vim.fn.nr2char(BRAILLE_BASE + mask) or " "
      local owner = mask and owner_row[col] or nil
      if owner ~= run_owner then
        if run_owner then
          highlights[#highlights + 1] = {
            row = row,
            col_start = run_start,
            col_end = offset,
            group = run_owner,
          }
        end
        run_start, run_owner = offset, owner
      end
      pieces[#pieces + 1] = text
      offset = offset + #text
    end
    if run_owner then
      highlights[#highlights + 1] = {
        row = row,
        col_start = run_start,
        col_end = offset,
        group = run_owner,
      }
    end
    lines[row + 1] = table.concat(pieces)
  end

  return { lines = lines, highlights = highlights }
end

return M
