# Neovim 0.13 config modernization

Branch: `nvim-0.13-modernize`

## Evaluation of the previous config

- The config is **not LazyVim**. It is a hand-written lazy.nvim setup with 21
  plugins; `lua/lazyvim.lua` was only the lazy.nvim bootstrap module, and there
  is no `lazyvim` plugin or `lazyvim.json`.
- `lua/plugins.lua` was an empty module shadowing the `lua/plugins/` directory;
  the directory import worked, but the file was misleading and has been removed.
- `lsp/luals.lua` declared a server named `luals`; nvim-lspconfig calls this
  server `lua_ls`. The file was unused and has been removed.
- `lua_ls` and `matlab_ls` were configured but only `elvishls` was enabled with
  `vim.lsp.enable()`.
- `matlab_ls` hard-coded `/Applications/MATLAB_R2026a.app` on every OS.
- The Neo-tree setup was duplicated: once in `init.lua` and again in the plugin
  spec.
- `.elv` filetype detection is native in Neovim 0.13; the manual
  `vim.filetype.add()` is no longer needed.
- Several options were set twice (`number`, `breakindent`, `smartcase`) and
  the comments mixed `vim.opt` and `vim.o` styles.

## Changes in this branch

- Renamed the bootstrap module to `lua/lazy_bootstrap.lua` so it is not mistaken
  for LazyVim.
- Removed the empty `lua/plugins.lua`; lazy.nvim still imports all 21 plugins
  from `lua/plugins/`.
- Removed the unused `lsp/luals.lua` and enabled `lua_ls` and `matlab_ls` with
  `vim.lsp.enable()`.
- Made the MATLAB install path portable:
  `MATLAB_ROOT` first, then the macOS default; no hard-coded path on Linux.
- Added native Neovim 0.12+ LSP completion on `LspAttach`, so a separate
  completion plugin is no longer required for the basic case.
- Moved the Neo-tree configuration entirely into its plugin spec and removed
  the duplicate setup.
- Removed manual `.elv` filetype detection (0.13 native).
- Cleaned duplicated options and added:
  - `pumborder = "rounded"` (0.12 popup-menu border)
  - `autoread = true` (0.13 file-watcher-backed external changes)
  - `updatetime = 250` for diagnostics/virtual lines
  - a persistent undo directory under `stdpath("state")`
  - `completeopt = { "menuone", "noselect" }` for native LSP completion
- Added opt-in session keymaps:
  - `<leader>rr` → `:restart`
  - `<leader>rc` → `:connect`
- Documented the 0.13 `Q` change: it now creates multicursors instead of
  replaying the recorded register. The old behaviour is left commented so it
  can be enabled deliberately.

## Native multicursor

Neovim 0.13's multicursor is built in; this branch adds only a few convenience
mappings around it. The core keys remain native:

| Key | Action |
|---|---|
| `Q` | toggle a cursor at the cursor/click position |
| `zq{motion}` | place cursors at each target (`zq*`, `zqgn`, `zqw`, …) |
| `{Visual}Q` | one cursor per selected line |
| `gQ` | restore the previous multicursor set |
| `<C-l>` | clear cursors in the current buffer |
| `]C` / `[C` | jump to the next/previous cursor |
| `g<C-a>` | insert an ascending counter at each cursor |

Added helpers:

- `<leader>ma` — add cursors at every whole-word match of the word under the
  cursor (uses the `nvim.multicursor` extmark namespace)
- `<leader>mc` — clear the current buffer's cursors
- `<leader>ms` — show the current cursor count

The helpers are no-ops on Neovim 0.12; native multicursor itself requires 0.13.

## Verification


Tested headlessly with both installed binaries:

| Binary | Version | Result |
|---|---|---|
| `~/.local/share/mise/installs/neovim/0.13.0/nvim-linux-x86_64/bin/nvim` | 0.13.0 | config loads; 21 plugins; `lua_ls` + `matlab_ls` enabled; `.elv` is `elvish` with treesitter active |
| `~/.local/share/mise/installs/neovim/0.12.7/nvim-linux-x86_64/bin/nvim` | 0.12.7 | config loads; 21 plugins; same LSP/elvish results |

Approximate headless startup: 67 ms on 0.13 (previous config: 59 ms). The
difference is within normal run-to-run variance; no plugin-load errors were
reported.

## Not changed (evaluate separately)

- Lazy.nvim remains the plugin manager. Moving to built-in `vim.pack`, or to
  the actual LazyVim distribution, is a larger migration.
- Telescope remains pinned to `0.1.8`; Neo-tree, alpha, lualine and the two
  colorschemes remain installed.
- Native multicursor, `:bcd`, `dir.lua`, `vim.async`, and `vim.uri` are
  available in 0.13 but are not forced into the workflow.
