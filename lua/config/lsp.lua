-- Servers are provided by the packages installed in the system configuration.

vim.lsp.config("*", {
  capabilities = require("blink.cmp").get_lsp_capabilities(),
})

-- clangd: the firmware is built inside Docker, so the generated
-- compile_commands.json refers to /workspace and to compilers that do not exist
-- on the host. Merge every database the build left behind into a host-usable
-- copy under the cache directory and point clangd at that instead.
local clangd_docker_root = "/workspace"

-- Where the Docker build leaves its databases, relative to the project root
local clangd_cdb_globs = {
  "build/compile_commands.json",
  "build/*/compile_commands.json",
  "*/build/compile_commands.json",
  "*/build/*/compile_commands.json",
}

-- Include roots the project maintains by hand for VS Code. They reach the
-- headers no database mentions, and are the only description of the build
-- before a first Docker build has run.
local clangd_vscode_config = ".vscode/c_cpp_properties.json"

-- Per project root: database directory, --query-driver value and output path
local clangd_projects = {}

-- vim.fs.root() tries the markers in order, so the project-defining ones must
-- come first: a global ~/.clang-format would otherwise make $HOME the root
local clangd_root_markers = {
  ".clangd",
  "compile_commands.json",
  "compile_flags.txt",
  ".git",
  ".clang-tidy",
  ".clang-format",
  "configure.ac",
}

local function clangd_cache_dir(root)
  return vim.fs.joinpath(vim.fn.stdpath("cache"), "clangd-cdb", (root:gsub("%W", "_")))
end

local function clangd_read_json(path)
  local handle = io.open(path, "r")
  if not handle then
    return nil
  end
  local text = handle:read("*a")
  handle:close()
  local ok, value = pcall(vim.json.decode, text)
  if not ok then
    -- VS Code tolerates comments in its configuration files, vim.json does not
    ok, value = pcall(vim.json.decode, (text:gsub("\n%s*//[^\n]*", "\n")))
  end
  return ok and value or nil
end

local function clangd_host_path(path, root)
  return (path:gsub(vim.pesc(clangd_docker_root), function()
    return root
  end))
end

-- Docker compiler path to the equivalent one installed on the host
local function clangd_host_driver(driver, drivers)
  local host = driver
  if not vim.uv.fs_stat(host) then
    host = vim.fn.exepath(vim.fs.basename(driver))
    if host == "" then
      return driver
    end
  end
  host = vim.uv.fs_realpath(host) or host
  drivers[host] = true
  return host
end

local function clangd_localize(entry, root, drivers)
  entry.directory = clangd_host_path(entry.directory, root)
  entry.file = clangd_host_path(entry.file, root)
  if entry.output then
    entry.output = clangd_host_path(entry.output, root)
  end
  if entry.arguments then
    for i, argument in ipairs(entry.arguments) do
      entry.arguments[i] = clangd_host_path(argument, root)
    end
    entry.arguments[1] = clangd_host_driver(entry.arguments[1], drivers)
  elseif entry.command then
    local driver, rest = clangd_host_path(entry.command, root):match("^(%S+)(.*)$")
    entry.command = clangd_host_driver(driver, drivers) .. rest
  end
end

local function clangd_cmake_cache(build_dir, root)
  local values = {}
  local handle = io.open(vim.fs.joinpath(build_dir, "CMakeCache.txt"), "r")
  if not handle then
    return values
  end
  for line in handle:lines() do
    local key, value = line:match("^([%w_]+):[%w_]+=(.*)$")
    if key then
      values[key] = clangd_host_path(value, root)
    end
  end
  handle:close()
  return values
end

-- Returns the project include roots and the board macros of the VS Code
-- configuration. Roots outside the project belong to the host toolchain, and a
-- cross compiler ships its own, so passing those on would shadow the right ones.
local function clangd_vscode_args(root)
  local config = clangd_read_json(vim.fs.joinpath(root, clangd_vscode_config))
  local entry = config and config.configurations and config.configurations[1]
  if not entry then
    return {}, {}
  end

  local function expand(path)
    return (
      path
        :gsub("%${workspaceFolder}", function()
          return root
        end)
        :gsub("/%*%*$", "")
        :gsub("/$", "")
    )
  end

  local includes, defines = {}, {}
  for _, path in ipairs(entry.includePath or {}) do
    path = expand(path)
    local inside = path == root or path:sub(1, #root + 1) == root .. "/"
    if inside and vim.uv.fs_stat(path) then
      table.insert(includes, "-I" .. path)
    end
  end
  for _, define in ipairs(entry.defines or {}) do
    table.insert(defines, "-D" .. define)
  end
  return includes, defines
end

-- A sketch selects its board by including <target>/target_handler.h, so prefer
-- the database of that target when several builds copied a sketch of this name
local function clangd_sketch_target(file)
  local handle = io.open(file, "r")
  if not handle then
    return nil
  end
  local text = handle:read(8192) or ""
  handle:close()
  return text:match("#%s*include%s*<([%w_]+)/target_handler%.h>")
end

local function clangd_sketch_template(candidates, target)
  for _, candidate in ipairs(candidates) do
    if candidate.target == target then
      return candidate.entry
    end
  end
  return candidates[1] and candidates[1].entry
end

-- The Docker build copies a sketch into <target>/src before compiling, so the
-- database only ever mentions the copy. Rebuild its command for the sketch
-- directory that is actually edited: left to interpolate, clangd reuses the
-- copied sketch's -I list, and a sketch local header such as config.h then
-- resolves to whichever sketch was built last instead of the neighbouring file.
local function clangd_sketch_entry(template, file, sketch_dir, drop, extra)
  local flags = template.arguments and vim.deepcopy(template.arguments)
    or vim.split(template.command, "%s+", { trimempty = true })

  local entry = { directory = template.directory, file = file, arguments = {} }
  for index, flag in ipairs(flags) do
    flag = (flag:gsub(vim.pesc(template.file), function()
      return file
    end))
    if index == 1 then
      -- ahead of every other -I, so the sketch sees its own headers first
      vim.list_extend(entry.arguments, { flag, "-I" .. sketch_dir })
    elseif not drop[flag] then
      table.insert(entry.arguments, flag)
    end
  end
  -- last, so they only ever add a root the build itself does not know about
  vim.list_extend(entry.arguments, extra)
  return entry
end

-- Returns the clangd settings of the project, or nil when neither a database
-- nor a VS Code configuration describes it
local function clangd_sync_cdb(root)
  if not root then
    return nil
  end

  local sources = {}
  for _, glob in ipairs(clangd_cdb_globs) do
    vim.list_extend(sources, vim.fn.glob(vim.fs.joinpath(root, glob), false, true))
  end

  local newest = 0
  for _, input in ipairs(vim.list_extend({ vim.fs.joinpath(root, clangd_vscode_config) }, sources)) do
    local stat = vim.uv.fs_stat(input)
    newest = math.max(newest, stat and stat.mtime.sec or 0)
  end
  if newest == 0 then
    return nil
  end

  local cached = clangd_projects[root]
  local cached_stat = cached and vim.uv.fs_stat(cached.output)
  if cached_stat and cached_stat.mtime.sec >= newest then
    return cached
  end

  local databases, copies, drivers = {}, {}, {}
  for _, source in ipairs(sources) do
    local database = clangd_read_json(source)
    if type(database) == "table" then
      local home = clangd_cmake_cache(vim.fs.dirname(source), root).CMAKE_HOME_DIRECTORY
      local copy_dir = home and vim.fs.joinpath(home, "src")
      if copy_dir then
        copies[copy_dir] = true
      end
      table.insert(databases, {
        entries = database,
        copy_dir = copy_dir,
        target = home and vim.fs.basename(home),
      })
    end
  end

  local includes, defines = clangd_vscode_args(root)
  local merged, seen, templates = {}, {}, {}
  for _, database in ipairs(databases) do
    local copy_dir = database.copy_dir
    for _, entry in ipairs(database.entries) do
      clangd_localize(entry, root, drivers)
      if not seen[entry.file] then
        seen[entry.file] = true
        table.insert(merged, entry)
      end
      if copy_dir and entry.file:sub(1, #copy_dir + 1) == copy_dir .. "/" then
        local name = entry.file:sub(#copy_dir + 2)
        templates[name] = templates[name] or {}
        table.insert(templates[name], { entry = entry, target = database.target })
      end
    end
  end

  local sketches, drop = {}, {}
  for copy_dir in pairs(copies) do
    drop["-I" .. copy_dir] = true
  end
  for name in pairs(templates) do
    for _, file in ipairs(vim.fn.glob(vim.fs.joinpath(root, "**", name), false, true)) do
      local sketch_dir = file:sub(1, #file - #name - 1)
      if not copies[sketch_dir] and not seen[file] then
        table.insert(sketches, { file = file, dir = sketch_dir, name = name })
        drop["-I" .. sketch_dir] = true
      end
    end
  end
  for _, sketch in ipairs(sketches) do
    local template = clangd_sketch_template(templates[sketch.name], clangd_sketch_target(sketch.file))
    if template then
      table.insert(merged, clangd_sketch_entry(template, sketch.file, sketch.dir, drop, includes))
    end
  end

  -- clangd reads compile_commands.json from the directory it is pointed at, and
  -- falls back to the compile_flags.txt there. The VS Code roots go into that
  -- fallback: before a first build they are all the project has to offer.
  local out_dir = clangd_cache_dir(root)
  local project = { dir = out_dir, drivers = table.concat(vim.tbl_keys(drivers), ",") }
  local contents
  if vim.tbl_isempty(merged) then
    project.output = vim.fs.joinpath(out_dir, "compile_flags.txt")
    contents = table.concat(vim.list_extend(vim.deepcopy(includes), defines), "\n")
  else
    project.output = vim.fs.joinpath(out_dir, "compile_commands.json")
    contents = vim.json.encode(merged)
  end

  vim.fn.mkdir(out_dir, "p")
  for _, name in ipairs({ "compile_commands.json", "compile_flags.txt" }) do
    local file = vim.fs.joinpath(out_dir, name)
    if file ~= project.output then
      os.remove(file)
    end
  end
  local out = assert(io.open(project.output, "w"))
  out:write(contents)
  out:close()

  clangd_projects[root] = project
  return project
end

-- Whether clangd_sync_cdb() has anything to say about a directory
local function clangd_describes(dir)
  if vim.uv.fs_stat(vim.fs.joinpath(dir, clangd_vscode_config)) then
    return true
  end
  for _, glob in ipairs(clangd_cdb_globs) do
    if next(vim.fn.glob(vim.fs.joinpath(dir, glob), false, true)) then
      return true
    end
  end
  return false
end

-- A submodule such as the app one carries a .git and a .clang-format of its
-- own, so vim.fs.root() stops there and the superproject database, the only one
-- that knows how its sources are compiled, never reaches them. Climb to the
-- nearest root that describes a build, and keep the innermost one otherwise.
local function clangd_root_dir(bufnr, on_dir)
  local root = vim.fs.root(bufnr, clangd_root_markers)
  local dir = root
  while dir and dir ~= "/" do
    if clangd_describes(dir) then
      root = dir
      break
    end
    dir = vim.fs.root(vim.fs.dirname(dir), clangd_root_markers)
  end
  on_dir(root)
end

vim.lsp.config("clangd", {
  root_dir = clangd_root_dir,
  cmd = function(dispatchers, config)
    local cmd = { "clangd", "--background-index", "--clang-tidy" }
    local project = clangd_sync_cdb(config.root_dir)
    if project then
      table.insert(cmd, "--compile-commands-dir=" .. project.dir)
      if project.drivers ~= "" then
        table.insert(cmd, "--query-driver=" .. project.drivers)
      end
    end
    return vim.lsp.rpc.start(cmd, dispatchers, {
      cwd = config.cmd_cwd,
      env = config.cmd_env,
      detached = config.detached,
    })
  end,
})

-- clangd re-reads the database once the file changes, so refreshing the copy is
-- enough to pick up a build that ran outside Neovim
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter" }, {
  desc = "Refresh the host-local clangd compilation database",
  callback = function(event)
    local client = vim.lsp.get_clients({ bufnr = event.buf, name = "clangd" })[1]
    if client then
      clangd_sync_cdb(client.config.root_dir)
    end
  end,
})

-- Servers provided by the packages installed in the system configuration
vim.lsp.enable({
  "clangd", -- C / C++ (clang-tools)
  "asm_lsp", -- nasm / fasm / gas
  "dartls", -- Dart
  "gopls", -- Go
  "jdtls", -- Java
  "ltex", -- LaTeX / Markdown grammar
  "nil_ls", -- Nix
  "nim_langserver", -- Nim
  "pyright", -- Python
  "rust_analyzer", -- Rust
  "texlab", -- LaTeX
  "ty", -- Python type checker
  "neocmakelsp", -- CMake LSP
})

vim.api.nvim_create_autocmd("LspAttach", {
  desc = "LSP actions",
  callback = function(event)
    local opts = { buffer = event.buf }
    vim.keymap.set("n", "K", "<cmd>lua vim.lsp.buf.hover()<cr>", opts)
    vim.keymap.set("n", "grD", "<cmd>lua vim.lsp.buf.definition()<cr>", opts)
    vim.keymap.set("n", "grd", "<cmd>lua vim.lsp.buf.declaration()<cr>", opts)
    vim.keymap.set({ "n", "x" }, "gq", "<cmd>lua vim.lsp.buf.format({async = true})<cr>", opts)
    vim.keymap.set("n", "ga", vim.lsp.buf.code_action, opts)
    vim.keymap.set("n", "gi", vim.lsp.buf.implementation, opts)
    vim.keymap.set("n", "go", vim.lsp.buf.type_definition, opts)
    vim.keymap.set("n", "gs", vim.lsp.buf.signature_help, opts)
    vim.keymap.set("n", "gl", vim.diagnostic.open_float, opts)
    vim.keymap.set("n", "<F2>", vim.lsp.buf.rename, opts)
    vim.keymap.set({ "n", "x" }, "<F3>", function()
      vim.lsp.buf.format({ async = true })
    end, opts)
    vim.keymap.set("n", "<F4>", vim.lsp.buf.code_action, opts)

    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client and client:supports_method("textDocument/documentHighlight") then
      local highlight = vim.api.nvim_create_augroup("user_lsp_highlight", { clear = false })
      vim.api.nvim_create_autocmd({ "CursorHold", "CursorHoldI" }, {
        group = highlight,
        buffer = event.buf,
        callback = vim.lsp.buf.document_highlight,
      })
      vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
        group = highlight,
        buffer = event.buf,
        callback = vim.lsp.buf.clear_references,
      })
    end
  end,
})

vim.diagnostic.config({
  virtual_text = true,
  underline = true,
  severity_sort = true,
  signs = {
    text = {
      [vim.diagnostic.severity.ERROR] = "E",
      [vim.diagnostic.severity.WARN] = "W",
      [vim.diagnostic.severity.INFO] = "I",
      [vim.diagnostic.severity.HINT] = "H",
    },
  },
  float = {
    source = "if_many",
    header = "",
    prefix = "",
  },
})
