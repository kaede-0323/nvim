-- af / if function textobjects without nvim-treesitter-textobjects.
-- Prefers the language's textobjects query when one is installed and falls
-- back to walking the syntax tree, which keeps the mapping useful for the
-- parsers that ship no such query.

local ts = require("util.treesitter")

local function cursor()
  local pos = vim.api.nvim_win_get_cursor(0)
  return pos[1] - 1, pos[2]
end

local function contains(range, row, col)
  local sr, sc, er, ec = range[1], range[2], range[3], range[4]
  local after_start = sr < row or (sr == row and sc <= col)
  local before_end = er > row or (er == row and ec >= col)
  return after_start and before_end
end

local function query_range(capture)
  local buf = vim.api.nvim_get_current_buf()
  local ok, parser = pcall(vim.treesitter.get_parser, buf)
  if not ok or not parser then
    return nil
  end

  local query = vim.treesitter.query.get(parser:lang(), "textobjects")
  if not query then
    return nil
  end

  local tree = parser:parse()[1]
  if not tree then
    return nil
  end

  local row, col = cursor()
  local best, best_size

  for _, match in query:iter_matches(tree:root(), buf, 0, -1) do
    local range
    for id, nodes in pairs(match) do
      if query.captures[id] == capture then
        for _, node in ipairs(nodes) do
          local sr, sc, er, ec = node:range()
          if not range then
            range = { sr, sc, er, ec }
          else
            if sr < range[1] or (sr == range[1] and sc < range[2]) then
              range[1], range[2] = sr, sc
            end
            if er > range[3] or (er == range[3] and ec > range[4]) then
              range[3], range[4] = er, ec
            end
          end
        end
      end
    end

    if range and contains(range, row, col) then
      local size = (range[3] - range[1]) * 1e6 + (range[4] - range[2])
      if not best_size or size < best_size then
        best, best_size = range, size
      end
    end
  end

  return best
end

local function node_range(inner)
  local node = ts.enclosing(ts.function_types, ts.node_at_cursor())
  if not node then
    return nil
  end

  if not inner then
    return { node:range() }
  end

  -- Most grammars name the block holding the statements "body"; spanning its
  -- named children drops the surrounding braces from the selection.
  local body = node:field("body")[1]
  if not body then
    return { node:range() }
  end

  local count = body:named_child_count()
  if count == 0 then
    return { body:range() }
  end

  local sr, sc = body:named_child(0):range()
  local _, _, er, ec = body:named_child(count - 1):range()
  return { sr, sc, er, ec }
end

local function select_function(capture, inner)
  local range = query_range(capture) or node_range(inner)
  if not range then
    return
  end

  local sr, sc, er, ec = range[1], range[2], range[3], range[4]

  -- Treesitter end columns are exclusive; a range ending at column 0 really
  -- ends at the last character of the previous line.
  if ec == 0 and er > sr then
    er = er - 1
    ec = #(vim.api.nvim_buf_get_lines(0, er, er + 1, false)[1] or "")
  end

  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  end

  vim.api.nvim_win_set_cursor(0, { sr + 1, sc })
  vim.cmd("normal! v")
  vim.api.nvim_win_set_cursor(0, { er + 1, math.max(0, ec - 1) })
end

vim.keymap.set({ "x", "o" }, "af", function()
  select_function("function.outer", false)
end, { desc = "around function" })

vim.keymap.set({ "x", "o" }, "if", function()
  select_function("function.inner", true)
end, { desc = "inside function" })
