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

-- Drivers substituted for a project root, as a --query-driver argument
local clangd_drivers = {}

local function clangd_cache_dir(root)
  return vim.fs.joinpath(vim.fn.stdpath("cache"), "clangd-cdb", (root:gsub("%W", "_")))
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

-- The Docker build copies a sketch into <target>/src before compiling, so the
-- database only ever mentions the copy. Clone those entries back onto the sketch
-- directory that is actually edited, otherwise clangd interpolates the flags of
-- some unrelated C translation unit for the files in there.
local function clangd_sketch_entry(entry, copy_dir, sketch_dir)
  if entry.file:sub(1, #copy_dir + 1) ~= copy_dir .. "/" then
    return nil
  end

  local clone = vim.deepcopy(entry)
  clone.file = sketch_dir .. clone.file:sub(#copy_dir + 1)

  local function retarget(text)
    return (text:gsub(vim.pesc(entry.file), function()
      return clone.file
    end))
  end

  if clone.arguments then
    for i, argument in ipairs(clone.arguments) do
      clone.arguments[i] = retarget(argument)
    end
    table.insert(clone.arguments, 2, "-I" .. sketch_dir)
  elseif clone.command then
    local driver, rest = retarget(clone.command):match("^(%S+)(.*)$")
    clone.command = driver .. " -I" .. sketch_dir .. rest
  end
  return clone
end

-- Returns the directory holding the host-local database and its --query-driver
-- list, or nil when the project has no Docker-built database
local function clangd_sync_cdb(root)
  if not root then
    return nil
  end

  local sources = {}
  for _, glob in ipairs(clangd_cdb_globs) do
    vim.list_extend(sources, vim.fn.glob(vim.fs.joinpath(root, glob), false, true))
  end
  if vim.tbl_isempty(sources) then
    return nil
  end

  local out_dir = clangd_cache_dir(root)
  local out_file = vim.fs.joinpath(out_dir, "compile_commands.json")
  local out_stat = vim.uv.fs_stat(out_file)

  local newest = 0
  for _, source in ipairs(sources) do
    local stat = vim.uv.fs_stat(source)
    newest = math.max(newest, stat and stat.mtime.sec or 0)
  end
  if out_stat and out_stat.mtime.sec >= newest and clangd_drivers[root] then
    return out_dir, clangd_drivers[root]
  end

  local merged, seen, drivers = {}, {}, {}
  for _, source in ipairs(sources) do
    local handle = io.open(source, "r")
    if handle then
      local ok, database = pcall(vim.json.decode, handle:read("*a"))
      handle:close()
      if ok and type(database) == "table" then
        local cache = clangd_cmake_cache(vim.fs.dirname(source), root)
        local copy_dir = cache.CMAKE_HOME_DIRECTORY and vim.fs.joinpath(cache.CMAKE_HOME_DIRECTORY, "src")
        local sketch_dir = cache.APP_SOURCE_DIR ~= copy_dir and cache.APP_SOURCE_DIR or nil

        for _, entry in ipairs(database) do
          clangd_localize(entry, root, drivers)
          local clone = sketch_dir and clangd_sketch_entry(entry, copy_dir, sketch_dir)
          for _, candidate in ipairs({ entry, clone }) do
            if not seen[candidate.file] then
              seen[candidate.file] = true
              table.insert(merged, candidate)
            end
          end
        end
      end
    end
  end
  if vim.tbl_isempty(merged) then
    return nil
  end

  vim.fn.mkdir(out_dir, "p")
  local out = assert(io.open(out_file, "w"))
  out:write(vim.json.encode(merged))
  out:close()

  clangd_drivers[root] = table.concat(vim.tbl_keys(drivers), ",")
  return out_dir, clangd_drivers[root]
end

vim.lsp.config("clangd", {
  -- vim.fs.root() tries the markers in order, so the project-defining ones must
  -- come first: a global ~/.clang-format would otherwise make $HOME the root
  root_markers = {
    ".clangd",
    "compile_commands.json",
    "compile_flags.txt",
    ".git",
    ".clang-tidy",
    ".clang-format",
    "configure.ac",
  },
  cmd = function(dispatchers, config)
    local cmd = { "clangd", "--background-index", "--clang-tidy" }
    local cdb_dir, drivers = clangd_sync_cdb(config.root_dir)
    if cdb_dir then
      table.insert(cmd, "--compile-commands-dir=" .. cdb_dir)
      if drivers ~= "" then
        table.insert(cmd, "--query-driver=" .. drivers)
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
