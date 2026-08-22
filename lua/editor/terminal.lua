-- Split and floating terminals that keep their shell across toggles.

local state = {
  split = { buf = nil },
  float = { buf = nil, win = nil },
}

local function is_terminal(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "terminal"
end

local function tune_window(win)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = false
  vim.wo[win].colorcolumn = ""
end

-- :terminal always builds its own buffer, so the new one has to be picked back
-- up before the placeholder created by the split can be discarded.
local function attach(slot)
  local placeholder = vim.api.nvim_get_current_buf()

  if is_terminal(slot.buf) then
    vim.api.nvim_win_set_buf(0, slot.buf)
  else
    vim.cmd.terminal()
    slot.buf = vim.api.nvim_get_current_buf()
  end

  if placeholder ~= vim.api.nvim_get_current_buf() and vim.api.nvim_buf_is_valid(placeholder) then
    pcall(vim.api.nvim_buf_delete, placeholder, { force = true })
  end

  tune_window(vim.api.nvim_get_current_win())
  vim.cmd.startinsert()
end

local function window_showing(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return nil
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == buf then
      return win
    end
  end
  return nil
end

local function toggle_split()
  local win = window_showing(state.split.buf)
  if win then
    -- Hiding fails when the terminal is the only window left; keep it open.
    pcall(vim.api.nvim_win_hide, win)
    return
  end

  vim.cmd("belowright 15new")
  attach(state.split)
end

local function toggle_float()
  if state.float.win and vim.api.nvim_win_is_valid(state.float.win) then
    vim.api.nvim_win_hide(state.float.win)
    state.float.win = nil
    return
  end

  local width = math.floor(vim.o.columns * 0.8)
  local height = math.floor(vim.o.lines * 0.8)

  state.float.win = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
  })

  attach(state.float)
end

vim.api.nvim_create_user_command("Flterm", toggle_float, {})

vim.keymap.set("n", "tt", toggle_split, { desc = "Toggle split terminal" })
vim.keymap.set("n", "<leader>tt", toggle_float, { desc = "Toggle floating terminal" })
