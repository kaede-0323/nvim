-- Servers are provided by the packages installed in the system configuration.

vim.lsp.config("*", {
  capabilities = require("blink.cmp").get_lsp_capabilities(),
})

-- clangd: the build runs inside Docker, so compile_commands.json / compile_flags.txt
-- are rooted at /workspace. --path-mappings rewrites the URIs of the LSP messages so
-- that clangd looks the local files up under the Docker root and answers with local
-- paths again.
local clangd_docker_root = "/workspace"

local function clangd_needs_path_mapping(root)
  for _, name in ipairs({ "compile_commands.json", "compile_flags.txt" }) do
    local file = io.open(root .. "/" .. name, "r")
    if file then
      local head = file:read(64 * 1024) or ""
      file:close()
      if head:find(clangd_docker_root .. "/", 1, true) then
        return true
      end
    end
  end
  return false
end

vim.lsp.config("clangd", {
  cmd = function(dispatchers, config)
    local cmd = { "clangd", "--background-index", "--clang-tidy" }
    local root = config.root_dir
    if root and root ~= clangd_docker_root and clangd_needs_path_mapping(root) then
      table.insert(cmd, ("--path-mappings=%s=%s"):format(root, clangd_docker_root))
    end
    return vim.lsp.rpc.start(cmd, dispatchers, {
      cwd = config.cmd_cwd,
      env = config.cmd_env,
      detached = config.detached,
    })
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
