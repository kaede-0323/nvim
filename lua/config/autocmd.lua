local group = vim.api.nvim_create_augroup("user_autocmd", { clear = true })

vim.api.nvim_create_autocmd("TermOpen", {
  group = group,
  desc = "Strip editor chrome from terminal buffers",
  callback = function()
    vim.opt_local.number = false
    vim.opt_local.relativenumber = false
    vim.opt_local.signcolumn = "no"
    vim.opt_local.cursorline = false
--    vim.opt_local.colorcolumn = ""
    vim.cmd.startinsert()
  end,
})
