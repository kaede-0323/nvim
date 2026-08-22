-- Shared treesitter node lookups for the sticky context header and the
-- function textobjects. Node type names differ per grammar, so the tables
-- list every spelling used by the languages configured in init.lua.

local M = {}

-- Types that can pin a context header: functions plus their containers.
M.scope_types = {
  class_declaration = true,
  class_definition = true,
  class_specifier = true,
  constructor_declaration = true,
  function_declaration = true,
  function_definition = true,
  function_expression = true,
  function_item = true,
  function_signature = true,
  impl_item = true,
  interface_declaration = true,
  method_declaration = true,
  method_definition = true,
  method_signature = true,
  mod_item = true,
  namespace_definition = true,
  proc_declaration = true,
  struct_specifier = true,
  trait_item = true,
  type_declaration = true,
}

-- Types that count as "a function" for af / if.
M.function_types = {
  arrow_function = true,
  closure_expression = true,
  constructor_declaration = true,
  func_literal = true,
  function_declaration = true,
  function_definition = true,
  function_expression = true,
  function_item = true,
  function_signature = true,
  lambda_expression = true,
  method_declaration = true,
  method_definition = true,
  method_signature = true,
  proc_declaration = true,
}

function M.node_at_cursor()
  local ok, node = pcall(vim.treesitter.get_node)
  if not ok then
    return nil
  end
  return node
end

function M.enclosing(types, node)
  while node and not types[node:type()] do
    node = node:parent()
  end
  return node
end

return M
