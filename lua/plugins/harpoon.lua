-- See :help harpoon
local harpoon = require("harpoon")
harpoon:setup({})

vim.keymap.set("n", "<leader>ha", function()
  harpoon:list():add()
end, { desc = "Add file to list" })

vim.keymap.set("n", "<C-e>", function()
  harpoon.ui:toggle_quick_menu(harpoon:list())
end, { desc = "Harpoon quick menu" })

vim.keymap.set("n", "<C-p>", function()
  harpoon:list():prev()
end, { desc = "Previous harpoon file" })

vim.keymap.set("n", "<C-n>", function()
  harpoon:list():next()
end, { desc = "Next harpoon file" })

for i = 1, 4 do
  vim.keymap.set("n", "<leader>h" .. i, function()
    harpoon:list():select(i)
  end, { desc = "Go to harpoon file " .. i })
end

vim.keymap.set("n", "<leader>hf", function()
  local items = {}
  for _, item in ipairs(harpoon:list().items) do
    table.insert(items, item.value)
  end
  MiniPick.start({ source = { items = items, name = "Harpoon" } })
end, { desc = "Search harpoon list" })
