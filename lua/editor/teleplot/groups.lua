-- Which series share a plot. Every series starts in a group of its own and the
-- dashboard's yy, dd, p and P operations move them between groups. Undo keeps
-- snapshots rather than inverse operations, because telemetry arriving between
-- two operations would otherwise have to be reasoned about.

local store = require("editor.teleplot.store")

local M = {}

local opts = {
  undo_levels = 50,
}

local state = {
  list = {},
  seen = {},
  register = nil,
  undo = {},
  next_id = 1,
}

--- @param user table|nil undo_levels
function M.setup(user)
  opts = vim.tbl_extend("force", opts, user or {})
end

--- The groups in display order.
--- @return table list of { id, members }
function M.list()
  return state.list
end

--- The series waiting in the register, if any.
--- @return string|nil
function M.register()
  return state.register
end

local function snapshot()
  local members = {}
  for index, group in ipairs(state.list) do
    members[index] = { id = group.id, members = vim.deepcopy(group.members) }
  end
  state.undo[#state.undo + 1] = {
    list = members,
    seen = vim.deepcopy(state.seen),
    register = state.register,
  }
  if #state.undo > opts.undo_levels then
    table.remove(state.undo, 1)
  end
end

--- Gives a group to every series not placed before. A series taken out with dd
--- stays out: it has been seen, so more telemetry does not bring it back.
function M.sync()
  for _, name in ipairs(store.order) do
    local series = store.get(name)
    if series and series.plotted and not state.seen[name] then
      state.seen[name] = true
      state.list[#state.list + 1] = { id = state.next_id, members = { name } }
      state.next_id = state.next_id + 1
    end
  end
end

--- Locates a series in the groups.
--- @param name string
--- @return integer|nil group index
--- @return integer|nil position within that group
function M.find(name)
  for index, group in ipairs(state.list) do
    for position, member in ipairs(group.members) do
      if member == name then
        return index, position
      end
    end
  end
end

--- Kind of the series a group plots, or nil when it has no members left.
--- @param group table
--- @return string|nil
local function kind_of(group)
  for _, name in ipairs(group.members) do
    local series = store.get(name)
    if series then
      return series.kind
    end
  end
end

--- Copies a series into the register, leaving it where it is.
--- @param name string
--- @return boolean ok
--- @return string|nil reason
function M.yank(name)
  if not store.get(name) then
    return false, "no series named " .. name
  end
  snapshot()
  state.register = name
  return true
end

--- Copies a series into the register and takes it out of its group.
--- @param name string
--- @return boolean ok
--- @return string|nil reason
function M.cut(name)
  local index, position = M.find(name)
  if not index then
    return false, name .. " is not in any plot"
  end
  snapshot()
  state.register = name
  table.remove(state.list[index].members, position)
  if #state.list[index].members == 0 then
    table.remove(state.list, index)
  end
  return true
end

--- Adds the register's series to a group.
--- @param index integer group index
--- @return boolean ok
--- @return string|nil reason
function M.paste(index)
  local name = state.register
  local group = state.list[index]
  if not name then
    return false, "nothing yanked"
  end
  if not group then
    return false, "no plot here"
  end
  local series = store.get(name)
  if not series then
    return false, name .. " is no longer received"
  end
  if vim.tbl_contains(group.members, name) then
    return false, name .. " is already in this plot"
  end
  local kind = kind_of(group)
  if kind and kind ~= series.kind then
    return false, "a " .. series.kind .. " series does not share an axis with a " .. kind .. " plot"
  end
  snapshot()
  group.members[#group.members + 1] = name
  return true
end

--- Inserts the register's series as a plot of its own, above the given group.
--- @param index integer|nil group index, or nil to append at the end
--- @return boolean ok
--- @return string|nil reason
function M.paste_new(index)
  local name = state.register
  if not name then
    return false, "nothing yanked"
  end
  if not store.get(name) then
    return false, name .. " is no longer received"
  end
  snapshot()
  local group = { id = state.next_id, members = { name } }
  state.next_id = state.next_id + 1
  table.insert(state.list, index or (#state.list + 1), group)
  return true
end

--- Reverts the last operation, dropping members the store no longer holds.
--- @return boolean ok
--- @return string|nil reason
function M.undo()
  local previous = table.remove(state.undo)
  if not previous then
    return false, "nothing to undo"
  end

  local list = {}
  for _, group in ipairs(previous.list) do
    local members = {}
    for _, name in ipairs(group.members) do
      if store.get(name) then
        members[#members + 1] = name
      end
    end
    if #members > 0 then
      list[#list + 1] = { id = group.id, members = members }
    end
  end

  state.list = list
  state.seen = previous.seen
  state.register = previous.register
  return true
end

--- Drops every group, the register and the undo history.
function M.reset()
  state.list = {}
  state.seen = {}
  state.register = nil
  state.undo = {}
  state.next_id = 1
end

--- Number of operations that can still be undone.
--- @return integer
function M.undo_depth()
  return #state.undo
end

return M
