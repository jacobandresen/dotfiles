# Dependencies

External tools expected on `$PATH`. Everything else is installed by `lazy.nvim`
(plugins; explicit updates via `:Lazy update`) or Mason. Keymaps and workflows
are documented in [README.md](README.md).

## Core & AI

- **Neovim** >= 0.12 (`vim.lsp.config`, `:lsp restart`, `vim.base64`, `vim.uri_encode`)
- **git** — plugin management, `gitsigns.nvim`, `taskbay.nvim` worktrees
- **ripgrep** (`rg`) & **fd** — Snacks picker, grep, and explorer
- **jq** — JSON formatting (`conform.nvim`) and JSON text transforms (`<leader>ct`;
  URL, HTML, and Base64 transforms run in-process in Lua)
- **JetBrainsMono Nerd Font Mono** & a **truecolor terminal** (`COLORTERM=truecolor`)
- **lazydocker** — `<leader>gd` (`make deps`)
- **git-pi** & **pi-agent** — coding agent and worktree helper (`make install`);
  **Node.js/npm** installs `taskbay.nvim`'s pinned `pi-subagents` driver via `build.lua`
- **Ollama** with the host's local coding model (`mellum` on ≥16 GB, `ministral` on 8 GB) for pi and inline completion (`make use-model`)
- **gh** *(optional)* — only used when `taskbay.nvim`'s GitHub integration is enabled

## Language Toolchains & Clients (not managed by Mason)

- **Rust**: `cargo`, `rustc`, `rustfmt` (`rustup`) — `rustaceanvim`, formatting, and Neotest
- **Go**: `go` toolchain (`gofmt`, `gopls` runtime)
- **.NET SDK**: `dotnet` — Roslyn, `netcoredbg`, and `dotnet test` (TRX runner / Microsoft.Testing.Platform)
- **Python**: `python3` (+ `pytest` or `unittest` in project virtualenvs for Neotest)
- **Node.js**: runs Mason's `js-debug-adapter` and project-local `vitest` / `jest` binaries (never falls back to `npx` downloads)
- **Databases**: `sqlite3`, `psql`, or `mysql` client binaries as needed by Dadbod
- **Helm** *(optional)*: `yaml-language-server` if YAML validation inside `helm_ls` is needed

## Mason-Managed Tools (`lua/plugins/lsp.lua`)

- **LSP servers** (auto-installed via LazyVim): `clangd`, `gopls`, `eslint`, `biome`,
  `helm-ls`, `docker-language-server` (attaches via `yaml.docker-compose` in `options.lua`),
  `pyright`, `ruff`, `jdtls`, `lua-language-server`, `typescript-language-server`, and
  `roslyn-language-server` (reuses an existing `roslyn` shim when already on `$PATH`).
  `rust_analyzer`, `omnisharp`, and `csharp_ls` are disabled in `lspconfig` so they do
  not duplicate `rustaceanvim` and Roslyn.
- **DAP & formatters** (`mason.nvim` `ensure_installed`): `rust-analyzer` (for `rustaceanvim`),
  `netcoredbg`, `codelldb`, `js-debug-adapter`, `prettier`, `clang-format`, `goimports`,
  `csharpier`, plus LazyVim's `stylua` and `shfmt` (Python formatting uses `ruff`).

## Verification Suites

Run from the repository root:

```sh
# Syntax + focus/autoread log reload
NVIM_LOG_FILE=/tmp/nvim-tests.log nvim --headless -u NONE -i NONE -l nvim/tests/performance.lua

# Text transforms (UTF-8, line/char selections, jq JSON, URL/HTML/Base64, buffer guards)
NVIM_LOG_FILE=/tmp/nvim-transforms.log nvim --headless -u NONE -i NONE -l nvim/tests/transforms.lua

# Dadbod integration (isolated temp SQLite; add --postgres when initdb/pg_ctl/psql exist)
python3 nvim/tests/dadbod.py

# Attached-UI Neotest & sidebar integration (Python, Rust, Vitest/Jest roots, C# roots, cancellation)
timeout 160 nvim --headless -u NONE -i NONE -l nvim/tests/testing.lua
```
