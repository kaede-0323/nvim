-- Sticky context header, a dependency free stand-in for nvim-treesitter-context.
-- Pins the first line of the innermost enclosing scope to the top of the window
-- once that line has scrolled offscreen. One level only.

local ts = require("util.treesitter")

local M = { enabled = true }

local ctx_buf, ctx_win
local updating = false

local function close()
  if ctx_win and vim.api.nvim_win_is_valid(ctx_win) then
    vim.api.nvim_win_close(ctx_win, true)
  end
  ctx_win = nil
end

local function scratch()
  if not ctx_buf or not vim.api.nvim_buf_is_valid(ctx_buf) then
    ctx_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[ctx_buf].buftype = "nofile"
  end
  return ctx_buf
end

local function update()
  if updating then
    return
  end
  if not M.enabled then
    return close()
  end

  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype ~= "" or vim.api.nvim_win_get_config(win).relative ~= "" then
    return close()
  end

  local node = ts.enclosing(ts.scope_types, ts.node_at_cursor())
  if not node then
    return close()
  end

  local row = node:start()
  if row >= vim.fn.line("w0") - 1 then
    return close()
  end

  local lines = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)
  if #lines == 0 then
    return close()
  end

  vim.api.nvim_buf_set_lines(scratch(), 0, -1, false, lines)
  vim.bo[ctx_buf].filetype = vim.bo[buf].filetype

  -- textoff is the width of the number and sign columns, so the header lines
  -- up with the code underneath instead of with the gutter.
  local textoff = vim.fn.getwininfo(win)[1].textoff
  local config = {
    relative = "win",
    win = win,
    row = 0,
    col = textoff,
    width = math.max(1, vim.api.nvim_win_get_width(win) - textoff),
    height = 1,
    focusable = false,
    style = "minimal",
    border = "none",
    zindex = 20,
  }

  updating = true
  if ctx_win and vim.api.nvim_win_is_valid(ctx_win) then
    vim.api.nvim_win_set_config(ctx_win, config)
  else
    ctx_win = vim.api.nvim_open_win(ctx_buf, false, config)
    vim.wo[ctx_win].winhighlight = "Normal:TreesitterContext,NormalFloat:TreesitterContext"
  end
  updating = false
end

vim.api.nvim_set_hl(0, "TreesitterContext", { link = "NormalFloat", default = true })

local group = vim.api.nvim_create_augroup("user_context", { clear = true })

vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinScrolled", "BufEnter" }, {
  group = group,
  callback = update,
})

vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
  group = group,
  callback = close,
})

vim.keymap.set("n", "<leader>tc", function()
  M.enabled = not M.enabled
  update()
  vim.notify("Context header " .. (M.enabled and "enabled" or "disabled"))
end, { desc = "Toggle context header" })

return M
