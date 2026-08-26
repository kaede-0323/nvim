-- Truecolour PNG writer, so a plot can be handed to image.nvim without
-- spawning a converter. The zlib stream uses stored deflate blocks: the files
-- are larger than a compressed PNG, but they are transient cache files and the
-- encoder stays small enough to live in this configuration.
-- Format reference: https://www.w3.org/TR/png/

local bit = require("bit")

local M = {}

local unpack = table.unpack or unpack

local SIGNATURE = "\137PNG\r\n\26\n"
local MAX_BLOCK = 65535
local ADLER_BASE = 65521
local ADLER_STRIDE = 5552

local crc_table = {}
for n = 0, 255 do
  local c = n
  for _ = 1, 8 do
    if bit.band(c, 1) == 1 then
      c = bit.bxor(0xEDB88320, bit.rshift(c, 1))
    else
      c = bit.rshift(c, 1)
    end
  end
  crc_table[n] = c
end

local function crc32(text)
  local crc = -1
  for i = 1, #text do
    crc = bit.bxor(crc_table[bit.band(bit.bxor(crc, text:byte(i)), 0xFF)], bit.rshift(crc, 8))
  end
  return bit.bxor(crc, -1)
end

local function adler32(text)
  local a, b, i, n = 1, 0, 1, #text
  while i <= n do
    local last = math.min(i + ADLER_STRIDE - 1, n)
    for j = i, last do
      a = a + text:byte(j)
      b = b + a
    end
    a = a % ADLER_BASE
    b = b % ADLER_BASE
    i = last + 1
  end
  return b * 65536 + a
end

local function u32(value)
  return string.char(
    bit.band(bit.rshift(value, 24), 0xFF),
    bit.band(bit.rshift(value, 16), 0xFF),
    bit.band(bit.rshift(value, 8), 0xFF),
    bit.band(value, 0xFF)
  )
end

local function u16le(value)
  return string.char(bit.band(value, 0xFF), bit.band(bit.rshift(value, 8), 0xFF))
end

local function chunk(kind, data)
  local body = kind .. data
  return u32(#data) .. body .. u32(crc32(body))
end

-- string.char takes the pixels straight out of the canvas, so a frame builds no
-- intermediate byte table. The chunking keeps the argument count well inside
-- what LuaJIT accepts for a single call.
local function scanlines(canvas)
  local width, height, pixels = canvas.width, canvas.height, canvas.pixels
  local stride = width * 3
  local parts, n = {}, 0
  for y = 0, height - 1 do
    local base = y * stride
    n = n + 1
    parts[n] = "\0"
    local offset = 1
    while offset <= stride do
      local last = math.min(offset + 4095, stride)
      n = n + 1
      parts[n] = string.char(unpack(pixels, base + offset, base + last))
      offset = last + 1
    end
  end
  return table.concat(parts)
end

local function deflate_stored(raw)
  local out = { "\120\001" }
  local total, pos = #raw, 1
  repeat
    local length = math.min(MAX_BLOCK, total - pos + 1)
    local final = (pos + length - 1 >= total) and 1 or 0
    out[#out + 1] = string.char(final)
    out[#out + 1] = u16le(length)
    out[#out + 1] = u16le(bit.band(bit.bnot(length), 0xFFFF))
    out[#out + 1] = raw:sub(pos, pos + length - 1)
    pos = pos + length
  until pos > total
  out[#out + 1] = u32(adler32(raw))
  return table.concat(out)
end

--- A canvas filled with one colour.
--- @param width integer
--- @param height integer
--- @param color integer packed 0xRRGGBB
--- @return table canvas
function M.canvas(width, height, color)
  local r, g, b = math.floor(color / 65536) % 256, math.floor(color / 256) % 256, color % 256
  local pixels = {}
  for i = 1, width * height * 3, 3 do
    pixels[i] = r
    pixels[i + 1] = g
    pixels[i + 2] = b
  end
  return { width = width, height = height, pixels = pixels }
end

--- Paints one pixel, ignoring coordinates outside the canvas.
--- @param canvas table
--- @param x integer zero based column
--- @param y integer zero based row
--- @param r integer
--- @param g integer
--- @param b integer
function M.set(canvas, x, y, r, g, b)
  if x < 0 or y < 0 or x >= canvas.width or y >= canvas.height then
    return
  end
  local index = (y * canvas.width + x) * 3 + 1
  canvas.pixels[index] = r
  canvas.pixels[index + 1] = g
  canvas.pixels[index + 2] = b
end

--- Encodes a canvas as a PNG byte string.
--- @param canvas table
--- @return string
function M.encode(canvas)
  local header = u32(canvas.width) .. u32(canvas.height) .. "\8\2\0\0\0"
  return SIGNATURE .. chunk("IHDR", header) .. chunk("IDAT", deflate_stored(scanlines(canvas))) .. chunk("IEND", "")
end

--- Writes a canvas to disk.
--- @param path string
--- @param canvas table
--- @return boolean ok
--- @return string|nil error
function M.write(path, canvas)
  local handle, err = io.open(path, "wb")
  if not handle then
    return false, err
  end
  handle:write(M.encode(canvas))
  handle:close()
  return true
end

--- Cache directory holding the rendered frames, created on first use.
--- @return string
function M.cache_dir()
  local dir = vim.fs.joinpath(vim.fn.stdpath("cache"), "teleplot")
  vim.fn.mkdir(dir, "p")
  return dir
end

return M
