-- Parser for the Teleplot text protocol, see https://github.com/nesnes/teleplot
-- A packet holds one telemetry per line, in the form
--   name:timestamp:value§unit|flags
-- where the timestamp, the unit and the flags are all optional, and a single
-- telemetry may carry several ";" separated points.

local M = {}

local UNIT_SEPARATOR = "\194\167"

local function is_finite(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function number(text)
  local value = tonumber(text)
  return is_finite(value) and value or nil
end

local function split(text, separator)
  local parts = {}
  for part in (text .. separator):gmatch("(.-)" .. separator) do
    parts[#parts + 1] = part
  end
  return parts
end

local function parse_flags(text)
  local flags = {}
  for flag in (text or ""):gmatch("[%w]+") do
    flags[flag:lower()] = true
  end
  return flags
end

-- A leading run of digits is a timestamp only when a message follows it, which
-- is what tells ">1627551892437:boot" apart from ">42".
local function split_timestamp(text, now)
  local stamp, message = text:match("^(%d+):(.*)$")
  local value = stamp and number(stamp)
  if value then
    return value, message
  end
  return now, text
end

local function parse_time_points(payload, now)
  local points, stamped = {}, 0
  for _, chunk in ipairs(split(payload, ";")) do
    local fields = split(chunk, ":")
    local time, value, explicit
    if #fields == 1 then
      time, value, explicit = now, number(fields[1]), false
    elseif #fields == 2 then
      time, value, explicit = number(fields[1]), number(fields[2]), true
    end
    if time and value then
      points[#points + 1] = { x = time, y = value }
      stamped = stamped + (explicit and 1 or 0)
    end
  end
  -- A packet such as "rpm:1200;1350;1500" carries successive samples with no
  -- times of their own. Landing them all on the arrival instant would collapse
  -- them into one column, so they are spread a millisecond apart instead.
  if stamped == 0 and #points > 1 then
    for index, point in ipairs(points) do
      point.x = now - (#points - index)
    end
  end
  return points
end

local function parse_xy_points(payload, now)
  local points = {}
  for _, chunk in ipairs(split(payload, ";")) do
    local fields = split(chunk, ":")
    local x, y, time
    if #fields == 2 then
      x, y, time = number(fields[1]), number(fields[2]), now
    elseif #fields == 3 then
      x, y, time = number(fields[1]), number(fields[2]), number(fields[3])
    end
    if x and y and time then
      points[#points + 1] = { x = x, y = y, t = time }
    end
  end
  return points
end

local function parse_line(line, now)
  if line:sub(1, 1) == ">" then
    local time, message = split_timestamp(line:sub(2), now)
    return { kind = "log", time = time, text = message }
  end

  local body, flag_text = line:match("^(.*)|([^|]*)$")
  body = body or line
  local flags = parse_flags(flag_text)

  local stripped, unit = body:match("^(.*)" .. UNIT_SEPARATOR .. "(.*)$")
  body = stripped or body

  local name, payload = body:match("^([^:]+):(.*)$")
  if not name or payload == "" then
    return nil
  end

  if flags.t then
    local time, message = split_timestamp(payload, now)
    return { kind = "log", time = time, text = name .. ": " .. message }
  end

  local series_kind = flags.xy and "xy" or "time"
  local points = series_kind == "xy" and parse_xy_points(payload, now) or parse_time_points(payload, now)
  if #points == 0 and not flags.clr then
    return nil
  end

  return {
    kind = "series",
    name = name,
    unit = unit ~= "" and unit or nil,
    series_kind = series_kind,
    plotted = not flags.np,
    clear = flags.clr or false,
    points = points,
  }
end

--- Turns one UDP packet into a list of events.
--- @param packet string raw datagram payload
--- @param now number fallback timestamp in milliseconds
--- @return table events list of "series" and "log" events, empty when nothing parsed
function M.parse(packet, now)
  local events = {}
  for line in tostring(packet):gmatch("[^\r\n]+") do
    local ok, event = pcall(parse_line, line, now)
    if ok and event then
      events[#events + 1] = event
    end
  end
  return events
end

return M
