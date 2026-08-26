-- Every colour the dashboard draws comes from the active colourscheme. Each
-- role names the highlight groups that may supply it, in order of preference,
-- so a scheme that leaves one of them undefined still renders.

local M = {}

local PREFIX = "Teleplot"

local roles = {
  bg = { { "Normal", "bg" }, { "NormalFloat", "bg" } },
  fg = { { "Normal", "fg" }, { "NormalFloat", "fg" } },
  axis = { { "LineNr", "fg" }, { "Comment", "fg" }, { "Normal", "fg" } },
  grid = { { "Comment", "fg" }, { "LineNr", "fg" }, { "Normal", "fg" } },
  label = { { "Comment", "fg" }, { "LineNr", "fg" }, { "Normal", "fg" } },
  title = { { "Title", "fg" }, { "Function", "fg" }, { "Normal", "fg" } },
  header = { { "Directory", "fg" }, { "Title", "fg" }, { "Normal", "fg" } },
  warn = { { "DiagnosticWarn", "fg" }, { "WarningMsg", "fg" }, { "Comment", "fg" } },
  error = { { "DiagnosticError", "fg" }, { "ErrorMsg", "fg" }, { "Comment", "fg" } },
}

local series_groups = {
  "Function",
  "String",
  "Constant",
  "Type",
  "Identifier",
  "Special",
  "DiagnosticWarn",
  "DiagnosticError",
}

local cache

local function attribute(group, key)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = group, link = false })
  if not ok then
    return nil
  end
  return hl[key]
end

-- Last resort when the colourscheme defines nothing usable for a role
local function terminal_color(key)
  local dark = vim.o.background == "dark"
  local name
  if key == "bg" then
    name = dark and "black" or "white"
  else
    name = dark and "white" or "black"
  end
  local value = vim.api.nvim_get_color_by_name(name)
  return value ~= -1 and value or 0
end

local function resolve(role)
  for _, candidate in ipairs(roles[role]) do
    local value = attribute(candidate[1], candidate[2])
    if value then
      return value
    end
  end
  return terminal_color(role == "bg" and "bg" or "fg")
end

local function resolve_series()
  local colors = {}
  for _, group in ipairs(series_groups) do
    local value = attribute(group, "fg")
    if value then
      colors[#colors + 1] = value
    end
  end
  if #colors == 0 then
    colors[1] = resolve("fg")
  end
  return colors
end

local function register(name, color)
  vim.api.nvim_set_hl(0, PREFIX .. name, { fg = color, default = false })
end

--- Splits a packed 0xRRGGBB colour for the raster renderer.
--- @param color integer
--- @return integer, integer, integer
function M.to_rgb(color)
  return math.floor(color / 65536) % 256, math.floor(color / 256) % 256, color % 256
end

--- Recomputes the palette and re-registers the dashboard highlight groups.
--- @return table palette
function M.refresh()
  local palette = {
    bg = resolve("bg"),
    fg = resolve("fg"),
    axis = resolve("axis"),
    grid = resolve("grid"),
    label = resolve("label"),
    title = resolve("title"),
    header = resolve("header"),
    warn = resolve("warn"),
    error = resolve("error"),
    series = resolve_series(),
  }

  register("Axis", palette.axis)
  register("Label", palette.label)
  register("Title", palette.title)
  register("Header", palette.header)
  register("Log", palette.label)
  register("LogWarn", palette.warn)
  register("LogError", palette.error)
  for index, color in ipairs(palette.series) do
    register("Series" .. index, color)
  end

  cache = palette
  return palette
end

--- The current palette, computed on first use.
--- @return table palette
function M.get()
  return cache or M.refresh()
end

--- Colour index of a series, cycled over the resolved series colours.
--- @param position integer 1 based position of the series in the dashboard
--- @return integer index into palette.series
function M.series_index(position)
  local palette = M.get()
  return (position - 1) % #palette.series + 1
end

--- Highlight group name for a series position.
--- @param position integer
--- @return string
function M.series_group(position)
  return PREFIX .. "Series" .. M.series_index(position)
end

--- Colour of a series position.
--- @param position integer
--- @return integer packed 0xRRGGBB
function M.series_color(position)
  return M.get().series[M.series_index(position)]
end

M.prefix = PREFIX

return M
