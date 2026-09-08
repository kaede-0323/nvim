# Project: Neovim Configuration (nvim)

## Mission
A personal Neovim configuration tuned for firmware and C/C++ development, with
secondary support for the other languages the author works in (Rust, Go, Python,
Nim, Dart, Java, Nix, assembly, LaTeX). It favours a lightweight setup: built-in
Neovim features first, a small set of plugins second, and hand-written modules
when no existing plugin is good enough. The only user is the author.

## Tech Stack
- Language: Lua (Neovim 0.12.4, LuaJIT 2.1)
- Runtime: Neovim 0.12+, relying on 0.11/0.12 APIs (`vim.pack`, `vim.lsp.config`, `vim.lsp.enable`, `vim.uv`, `vim.fs`)
- Plugin manager: built-in `vim.pack` (no lazy.nvim / packer); `nvim-pack-lock.json` pins revisions and is gitignored
- Formatter: stylua, configured by `.stylua.toml` (spaces, indent width 2)
- LSP: native `vim.lsp` with `nvim-lspconfig` for server definitions; no mason — servers are installed by the NixOS system configuration
- Completion: blink.cmp (pinned to v1.10.2), whose capabilities are wired into every server via `vim.lsp.config("*", ...)`
- Treesitter: ts-enable.nvim (v2.x) with `auto_init` / `auto_install` / `highlights`; parsers pinned in `treesitter-parsers.json` (gitignored)
- Testing: none; changes are checked manually with `nvim --headless`
- Environment: NixOS with home-manager. External tooling (language servers, stylua, compilers) comes from the system configuration, not from this repo.

## Architecture
Modular Lua configuration organised as a tree. `init.lua` is a list of
`require` calls in load order and contains no logic of its own; every module is
a file under `lua/` that configures exactly one concern.

    init.lua
      lua/config/    editor settings: options, keymaps, autocmd, lsp
      lua/plugins/   one file per plugin, plus init.lua holding the plugin list
      lua/editor/    self-contained features written in-house, no plugin dependencies
      lua/util/      helpers shared between modules

- `lua/plugins/init.lua` declares the whole plugin set in a single `vim.pack.add`
  call, then requires the per-plugin setup files. A plugin that needs no
  configuration gets a URL in the list and no file.
- `lua/editor/` holds replacements for plugins the author found unsatisfactory:
  `terminal.lua` (split and floating terminals), `docgen.lua` (doc comment
  skeletons from a signature), `textobjects.lua` (`af` / `if` without
  nvim-treesitter-textobjects), `context.lua` (sticky context header without
  nvim-treesitter-context).
- `lua/editor/teleplot/` stores a series by what its axis means: a time series
  in a ring buffer whose x axis scrolls with the clock, a 2D series in an
  append-only path so its plot can be autoscaled to the whole trajectory.
  Dropping the oldest 2D point as a new one arrives would slide the view rather
  than widen it. `max_xy_points` caps that growth and 0 lifts the cap.
  Its sixel renderer rasters in pixels, so it needs the terminal cell size to
  land the image on the cells reserved for it. tmux answers neither `CSI 16 t`
  nor `CSI 14 t`, and with passthrough off it is tmux that parses the sixel, so
  `#{client_cell_width}` is asked of tmux instead; `sixel_cell_width` and
  `sixel_cell_height` are only the fallback.
- `lua/util/treesitter.lua` carries the node-type tables and lookups shared by
  `editor/context.lua` and `editor/textobjects.lua`.
- `lua/config/lsp.lua` is the largest module because of the clangd integration:
  firmware is built inside Docker, so the generated `compile_commands.json`
  refers to `/workspace` and to compilers absent from the host. The module
  merges every database the build left behind, rewrites paths and drivers to
  host-usable ones, reconstructs commands for sketches the build only compiled
  as copies, falls back to `.vscode/c_cpp_properties.json` include roots before
  a first build, and writes the result under `stdpath("cache")/clangd-cdb/`.

## Conventions
- Module naming: `lua/<area>/<name>.lua`, required as `<area>.<name>`. Keep the
  tree shallow and one concern per file.
- Plugins: add the repository URL to the `vim.pack.add` list in
  `lua/plugins/init.lua`; use the plugin-spec table form only when a branch,
  tag or version pin is needed. Configuration for that plugin goes in
  `lua/plugins/<plugin>.lua` and is required from the same file, never inlined.
- Prefer a lightweight setup: built-in Neovim functionality over a plugin, and a
  module under `lua/editor/` over a plugin that does not fit. Modules in
  `lua/editor/` must not depend on any plugin.
- Keymaps: plugin-specific mappings live beside that plugin's setup;
  general mappings live in `lua/config/keymaps.lua`; LSP mappings are set in the
  `LspAttach` autocmd in `lua/config/lsp.lua`. Every `<leader>` mapping takes a
  `desc`, and its prefix must match a group registered in
  `lua/plugins/whichkey.lua` (`f` fuzzy find, `b` buffer, `g` git, `a` AI /
  Claude Code, `h` harpoon, `t` toggle, `c` quickfix, `d` docs).
- Autocmds: use the `user_autocmd` augroup in `lua/config/autocmd.lua`, or a
  named augroup local to the feature; always set `desc`.
- Language servers: register with `vim.lsp.config` and turn on with the single
  `vim.lsp.enable` list in `lua/config/lsp.lua`, one comment per server naming
  the language. Adding a server assumes the binary is provided by the system
  configuration.
- Comments explain intent and non-obvious behaviour, not mechanics; no separator
  lines or banner comments. Cross-references point at `:help` topics where one
  exists.
- Formatting: run `stylua` on every changed Lua file before committing.
- Lock files (`nvim-pack-lock.json`, `treesitter-parsers.json`) are generated and
  gitignored; never edit them by hand.
- Commits follow Conventional Commits.

## In Progress
- Sixel plot erasure in `lua/editor/teleplot/sixel.lua` — closing the dashboard
  or removing a plot paints over the pane instead of erasing it. Spec written,
  not archived.
- Two 2D series pasted into one plot have their y normalised onto 0..1 by
  `build_plot`, which distorts both paths.

## Approved Dependencies
Installed through `vim.pack`:

- kintsugi-nvim — colourscheme
- which-key.nvim — keymap discovery
- nvim-lspconfig — server definitions for `vim.lsp`
- oil.nvim, oil-git.nvim — file management as a buffer
- neogit, plenary.nvim — Git interface
- mini.nvim (main) — icons, surround, notify, bufremove, pick, pairs, statusline, extra, snippets
- ts-enable.nvim (v2.x) — treesitter parser installation and activation
- blink.cmp (v1.10.2) — completion
- claudecode.nvim — Claude Code integration
- harpoon (harpoon2) — file marks
- undotree — undo history
- vim-tmux-navigator — window navigation across tmux
- Recover.vim — swap file handling
- juan-logs.nvim — log inspection
- image.nvim — terminal graphics, used by the Teleplot plot renderer

Also present in the lock file from earlier experiments and not currently in the
`vim.pack.add` list: breeze.nvim, breezy, disassembly.nvim, swapdiff.nvim.

Anything outside this list needs a flag before being added, and only after
checking that neither built-in Neovim functionality nor a small module under
`lua/editor/` can do the job.
