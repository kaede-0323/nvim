-- Generates a doc comment skeleton from the function signature on the cursor
-- line, in whatever shape the language conventionally uses.

local function trim(text)
  return (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function param_names(params, skip)
  local names = {}
  if not params or not params:match("%S") or params:match("^%s*void%s*$") then
    return names
  end
  for param in params:gmatch("([^,]+)") do
    local name = param:match("^%s*([%w_]+)%s*:") or param:match("^%s*([%w_]+)")
    if name and not (skip and skip[name]) then
      table.insert(names, name)
    end
  end
  return names
end

-- Words that can sit in front of a "(" without the line being a definition.
local blocked_keywords = {
  ["catch"] = true,
  ["do"] = true,
  ["else"] = true,
  ["for"] = true,
  ["if"] = true,
  ["return"] = true,
  ["sizeof"] = true,
  ["switch"] = true,
  ["while"] = true,
}

-- C and C++, Doxygen in its JavaDoc flavour.
local function c_doc(line)
  local stripped = line:gsub("^%s*static%s+", ""):gsub("^%s*inline%s+", ""):gsub("^%s*extern%s+", "")
  local ret, name, params = stripped:match("^(.-)([%w_]+)%s*%((.*)%)[%w_%s]*[;{]?%s*$")

  -- The last identifier of the return type. Without one the line is a call or
  -- a control statement rather than a definition.
  local ret_word = ret and trim(ret):match("([%w_]+)%s*%**%s*$")
  if not name or not ret_word or blocked_keywords[name] or blocked_keywords[ret_word] then
    return nil, "No C function signature on the current line"
  end

  local indent = line:match("^(%s*)") or ""
  local doc = { indent .. "/**", indent .. " * @brief " }

  local names = {}
  if params and params:match("%S") and not params:match("^%s*void%s*$") then
    for param in params:gmatch("([^,]+)") do
      local pname = param:match("([%w_]+)%s*$") or param:match("%*%s*([%w_]+)") or param:match("([%w_]+)%s*%[")
      if pname then
        table.insert(names, pname)
      end
    end
  end

  local returns = trim(ret:gsub("%s+", " ")) ~= "void"

  if #names > 0 or returns then
    table.insert(doc, indent .. " *")
  end

  for _, pname in ipairs(names) do
    table.insert(doc, indent .. " * @param " .. pname .. " ")
  end

  if returns then
    table.insert(doc, indent .. " * @return ")
  end

  if #names > 0 or returns then
    table.insert(doc, indent .. " *")
  end

  table.insert(doc, indent .. " * @details ")

  table.insert(doc, indent .. " */")
  return doc
end

local function go_doc(line)
  local name, params, ret = line:match("^%s*func%s+%([^)]+%)%s+([%w_]+)%s*%((.-)%)%s*(.-)%s*{?%s*$")
  if not name then
    name, params, ret = line:match("^%s*func%s+([%w_]+)%s*%((.-)%)%s*(.-)%s*{?%s*$")
  end
  if not name then
    return nil, "No Go function signature on the current line"
  end

  local doc = { "// " .. name .. " " }

  local names = param_names(params)
  if #names > 0 then
    table.insert(doc, "//")
    table.insert(doc, "// Parameters:")
    for _, pname in ipairs(names) do
      table.insert(doc, "//   - " .. pname .. ": ")
    end
  end

  ret = trim(ret)
  if ret ~= "" and ret ~= "error" then
    table.insert(doc, "//")
    table.insert(doc, "// Returns: ")
  end

  return doc
end

local function rust_doc(line)
  local name, params, ret = line:match("^%s*p?u?b?%s*fn%s+([%w_]+)%s*%((.-)%)%s*%->%s*(.-)%s*{?%s*$")
  if not name then
    name, params = line:match("^%s*p?u?b?%s*fn%s+([%w_]+)%s*%((.-)%)%s*{?%s*$")
  end
  if not name then
    return nil, "No Rust function signature on the current line"
  end

  local doc = { "/// " }

  local names = param_names(params, { self = true, mut = true })
  if #names > 0 then
    table.insert(doc, "///")
    table.insert(doc, "/// # Arguments")
    table.insert(doc, "///")
    for _, pname in ipairs(names) do
      table.insert(doc, "/// * `" .. pname .. "` - ")
    end
  end

  if trim(ret) ~= "" then
    table.insert(doc, "///")
    table.insert(doc, "/// # Returns")
    table.insert(doc, "///")
    table.insert(doc, "/// ")
  end

  return doc
end

local function python_doc(line)
  local name, params = line:match("^%s*a?s?y?n?c?%s*def%s+([%w_]+)%s*%((.-)%)")
  if not name then
    return nil, "No Python function signature on the current line"
  end

  local indent = (line:match("^(%s*)") or "") .. "    "
  local doc = { indent .. '"""' }

  local names = param_names(params, { self = true, cls = true })
  if #names > 0 then
    table.insert(doc, "")
    table.insert(doc, indent .. "Args:")
    for _, pname in ipairs(names) do
      table.insert(doc, indent .. "    " .. pname .. ": ")
    end
  end

  table.insert(doc, "")
  table.insert(doc, indent .. "Returns:")
  table.insert(doc, indent .. "    ")
  table.insert(doc, indent .. '"""')
  return doc
end

local function java_doc(line)
  local name, params = line:match("([%w_]+)%s*%((.-)%)%s*{?%s*$")
  if not name then
    return nil, "No Java method signature on the current line"
  end

  local indent = line:match("^(%s*)") or ""
  local doc = { indent .. "/**", indent .. " * " }

  -- Java parameters read "Type name", so the trailing word is the name.
  if params and params:match("%S") then
    table.insert(doc, indent .. " *")
    for param in params:gmatch("([^,]+)") do
      local pname = param:match("([%w_]+)%s*$")
      if pname then
        table.insert(doc, indent .. " * @param " .. pname .. " ")
      end
    end
  end

  local ret = line:match("([%w_<>%[%]%.]+)%s+" .. name .. "%s*%(")
  if ret and ret ~= "void" then
    table.insert(doc, indent .. " * @return ")
  end

  table.insert(doc, indent .. " */")
  return doc
end

-- LuaCATS annotations, the form lua-language-server understands.
local function lua_doc(line)
  local name, params = line:match("function%s+([%w_%.:]+)%s*%((.-)%)")
  if not name then
    name, params = line:match("([%w_]+)%s*=%s*function%s*%((.-)%)")
  end
  if not name then
    return nil, "No Lua function signature on the current line"
  end

  local indent = line:match("^(%s*)") or ""
  local doc = { indent .. "--- " }

  for _, pname in ipairs(param_names(params)) do
    table.insert(doc, indent .. "---@param " .. pname .. " any ")
  end
  table.insert(doc, indent .. "---@return any")
  return doc
end

local generators = {
  c = c_doc,
  cpp = c_doc,
  objc = c_doc,
  go = go_doc,
  rust = rust_doc,
  python = python_doc,
  java = java_doc,
  lua = lua_doc,
}

local function generate()
  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]

  local generator = generators[vim.bo[buf].filetype]
  if not generator then
    vim.notify("No doc generator for filetype: " .. vim.bo[buf].filetype, vim.log.levels.WARN)
    return
  end

  local doc, err = generator(line)
  if not doc then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end

  vim.api.nvim_buf_set_lines(buf, row - 1, row - 1, false, doc)

  -- Land on the first line left open for a description.
  local target_row, target_col = row, #doc[1]
  for i, docline in ipairs(doc) do
    if docline:match("%s$") or docline:match(":%s*$") or docline:match("%-%s*$") then
      target_row, target_col = row + i - 1, #docline
      break
    end
  end

  vim.api.nvim_win_set_cursor(0, { target_row, target_col })
  vim.cmd("startinsert!")
end

vim.keymap.set("n", "<leader>dg", generate, { desc = "Generate doc comment" })
