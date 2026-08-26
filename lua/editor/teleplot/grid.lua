-- Grid spacing for the plots that draw one. The step is rounded to a value a
-- reader can name, and it is kept across redraws for as long as it still suits
-- the range: a step that changes underneath the reader makes the grid useless
-- for measuring, which is the whole reason it is drawn.

local M = {}

--- Rounds a spacing up to 1, 2, 5 or 10 times a power of ten.
local function nice(rough)
  local magnitude = 10 ^ math.floor(math.log10(rough))
  local normalised = rough / magnitude
  local step
  if normalised < 1.5 then
    step = 1
  elseif normalised < 3 then
    step = 2
  elseif normalised < 7 then
    step = 5
  else
    step = 10
  end
  return step * magnitude
end

--- Spacing for one axis.
--- @param span number extent the axis covers
--- @param divisions integer how many lines to aim for
--- @param previous number|nil the spacing already in use
--- @return number|nil step nil when the axis has no extent
function M.step(span, divisions, previous)
  if not (span > 0) then
    return nil
  end
  -- The step in use is kept while it still leaves between half and twice the
  -- lines aimed for, so zooming a little does not renumber the grid
  if previous and previous > 0 then
    local lines = span / previous
    if lines >= divisions / 2 and lines <= divisions * 2 then
      return previous
    end
  end
  return nice(span / divisions)
end

return M
