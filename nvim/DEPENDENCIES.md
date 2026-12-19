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
- **git-pi** & **pi-agent** — coding agent and worktree helper (`make install`)
- **Ollama** with the host's local coding model (`mellum` on ≥16 GB, `ministral` on 8 GB) for pi and ghost text (`make use-model`); the fallback when not signed in to GitHub Copilot
- **gh** *(optional)* — only used when `taskbay.nvim`'s GitHub integration is enabled

## Language Toolchains & Clients (not managed by Mason)

- **Rust**: `cargo`, `rustc`, `rustfmt` (`rustup`) — `rustaceanvim`, formatting, and Neotest
- **Go**: `go` toolchain (`gofmt`, `gopls` runtime)
- **.NET SDK**: `dotnet` — Roslyn, `netcoredbg`, and `dotnet test` (TRX runner / Microsoft.Testing.Platform);
  web projects (ASP.NET Core) need `aspnet-runtime` and, on Arch, `aspnet-targeting-pack`; .NET Framework is not supported. `:Dotnet` shows what a project misses
- **Chromium**, Chrome or Edge — debugging web front ends
- **Docker** *(optional)* — `Space d w` starts the database services of a project's compose file
- **Python**: `python3` (+ `pytest` or `unittest` in project virtualenvs for Neotest)
- **Node.js**: runs Mason's `js-debug-adapter` and project-local `vitest` / `jest` binaries (never falls back to `npx` downloads)
- **Databases**: `sqlite3`, `psql`, `mysql` or `sqlcmd` client binaries as needed by Dadbod
- **Helm** *(optional)*: `yaml-language-server` if YAML validation inside `helm_ls` is needed

## Mason-Managed Tools (`lua/plugins/lsp.lua`)

- **LSP servers** (auto-installed via LazyVim): `copilot` (about 730 MB), `clangd`, `gopls`, `eslint`, `biome`,
  `helm-ls`, `docker-language-server` (attaches via `yaml.docker-compose` in `options.lua`),
  `pyright`, `ruff`, `jdtls`, `lua-language-server`, `vtsls` (TypeScript 7 projects use their own `tsc --lsp`), and
  `roslyn-language-server` (reuses an existing `roslyn` shim when already on `$PATH`).
  `rust_analyzer`, `omnisharp`, and `csharp_ls` are disabled in `lspconfig` so they do
  not duplicate `rustaceanvim` and Roslyn.
- **DAP & formatters** (`mason.nvim` `ensure_installed`): `rust-analyzer` (for `rustaceanvim`),
  `netcoredbg`, `codelldb`, `js-debug-adapter`, `prettier`, `clang-format`, `goimports`,
  `csharpier`, plus LazyVim's `stylua` and `shfmt` (Python formatting uses `ruff`).

## Test Adapters (`lua/plugins/testing.lua`)

| Language | Adapter | External tools |
| --- | --- | --- |
| C# | `lua/util/dotnet_test.lua` | .NET SDK; xUnit, NUnit or MSTest |
| Python | `nvim-neotest/neotest-python` | Python and pytest or unittest; virtual environments are detected |
| JavaScript / TypeScript | `marilari88/neotest-vitest`, `nvim-neotest/neotest-jest` | Node and the project's installed Vitest/Jest |
| Node's `node:test` | `lua/util/node_test.lua` | Node 22 or later |
| Playwright | `thenbe/neotest-playwright` | Node and the project's installed `@playwright/test` |
| Rust | `mrcjkb/rustaceanvim` | Cargo, rustc and rust-analyzer |

- Project dependencies must already be installed; nothing is downloaded through `npx`.
- JS/TS roots follow the closest runner configuration, including a parent monorepo's.
- C# tests run through `dotnet test` (VSTest, or Microsoft.Testing.Platform when
  `global.json` selects it) and report through TRX files.
- To add a language, add its Neotest adapter as a dependency and an `adapters` entry.

## Verification Suites

```sh
nvim/tests/run.sh                    # everything, one suite at a time
nvim/tests/run.sh testing markdown   # only the named suites
python3 nvim/tests/dadbod.py --postgres   # also needs initdb, pg_ctl and psql
```
