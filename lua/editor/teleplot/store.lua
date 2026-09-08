-- History for every variable the receiver has seen. A time series lives in a
-- ring buffer, so that a firmware sending at kilohertz rates costs a constant
-- amount of memory and no reallocation per point. A 2D series keeps every
-- point instead: its plot is autoscaled to the points it holds, so dropping
-- the oldest as a new one arrives would slide the view rather than widen it.

local M = {}

M.series = {}
M.order = {}
M.log = nil

local opts = {
  max_points = 2000,
  max_log_lines = 200,
}

local function ring_new(cap)
  return { cap = cap, count = 0, head = 0, items = {} }
end

local function ring_push(ring, item)
  ring.head = ring.head % ring.cap + 1
  ring.items[ring.head] = item
  if ring.count < ring.cap then
    ring.count = ring.count + 1
  end
end

local function path_new()
  return { unbounded = true, count = 0, items = {} }
end

local function path_push(path, item)
  path.count = path.count + 1
  path.items[path.count] = item
end

local function ring_at(ring, index)
  if not ring.head then
    return ring.items[index]
  end
  local first = (ring.head - ring.count) % ring.cap
  return ring.items[(first + index - 1) % ring.cap + 1]
end

--- Iterates a history from oldest to newest, whichever buffer holds it.
local function ring_iter(ring)
  local index = 0
  return function()
    index = index + 1
    if index <= ring.count then
      return index, ring_at(ring, index)
    end
  end
end

M.ring_iter = ring_iter

--- The buffer a series of this kind keeps its points in.
local function points_new(kind)
  if kind == "xy" then
    return path_new()
  end
  return ring_new(opts.max_points)
end

local function new_series(name, kind)
  return {
    name = name,
    kind = kind,
    unit = nil,
    plotted = true,
    points = points_new(kind),
    latest = nil,
  }
end

--- Applies the configuration. Existing histories are resized on the next clear.
--- @param user table|nil max_points and max_log_lines
function M.setup(user)
  opts = vim.tbl_extend("force", opts, user or {})
  M.log = ring_new(opts.max_log_lines)
end

function M.get(name)
  return M.series[name]
end

function M.count()
  return #M.order
end

--- Folds parser events into the store.
--- @param events table output of protocol.parse
--- @return boolean changed whether anything was stored
function M.apply(events)
  local changed = false
  for _, event in ipairs(events) do
    if event.kind == "log" then
      ring_push(M.log, event)
      changed = true
    elseif event.kind == "series" then
      local series = M.series[event.name]
      if not series then
        series = new_series(event.name, event.series_kind)
        M.series[event.name] = series
        M.order[#M.order + 1] = event.name
      end
      -- An XY series is a path, not a sampled time history. Some senders put
      -- the `xy` flag only on their first packet, so a later packet without
      -- that flag must not turn an established path back into a ring buffer.
      -- The other direction is an explicit upgrade and starts a new path,
      -- because time samples cannot be interpreted as XY coordinates.
      if event.series_kind == "xy" and series.kind ~= "xy" then
        series.kind = "xy"
        series.points = points_new(series.kind)
        series.latest = nil
      elseif series.kind ~= "xy" then
        series.kind = "time"
      end
      series.unit = event.unit or series.unit
      series.plotted = event.plotted
      if event.clear then
        series.points = points_new(series.kind)
        series.latest = nil
      end
      for _, point in ipairs(event.points) do
        if series.points.unbounded then
          path_push(series.points, point)
        else
          ring_push(series.points, point)
        end
        series.latest = point
      end
      changed = true
    end
  end
  return changed
end

--- Extent of the retained points, or nil when the series holds fewer than two.
--- @param series table
--- @return table|nil bounds xmin, xmax, ymin, ymax
function M.bounds(series)
  local points = series.points
  if points.count < 2 then
    return nil
  end
  local first = ring_at(points, 1)
  local xmin, xmax, ymin, ymax = first.x, first.x, first.y, first.y
  for _, point in ring_iter(points) do
    xmin = math.min(xmin, point.x)
    xmax = math.max(xmax, point.x)
    ymin = math.min(ymin, point.y)
    ymax = math.max(ymax, point.y)
  end
  return { xmin = xmin, xmax = xmax, ymin = ymin, ymax = ymax }
end

--- Extent covering several series at once, for the plots that share an axis.
--- @param list table series to cover
--- @return table|nil bounds xmin, xmax, ymin, ymax, nil when no member has two points
function M.bounds_all(list)
  local bounds = nil
  for _, series in ipairs(list) do
    local extent = M.bounds(series)
    if extent then
      if not bounds then
        bounds = { xmin = extent.xmin, xmax = extent.xmax, ymin = extent.ymin, ymax = extent.ymax }
      else
        bounds.xmin = math.min(bounds.xmin, extent.xmin)
        bounds.xmax = math.max(bounds.xmax, extent.xmax)
        bounds.ymin = math.min(bounds.ymin, extent.ymin)
        bounds.ymax = math.max(bounds.ymax, extent.ymax)
      end
    end
  end
  return bounds
end

function M.clear(name)
  local series = M.series[name]
  if series then
    series.points = points_new(series.kind)
    series.latest = nil
  end
end

function M.clear_all()
  M.series = {}
  M.order = {}
  M.log = ring_new(opts.max_log_lines)
end

M.setup()

return M
