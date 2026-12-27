# Neovim Configuration

A lean Neovim configuration built on LazyVim with native Neovim 0.12 inline ghost text,
the `pi` coding agent via [taskbay.nvim](https://github.com/jacobandresen/taskbay.nvim),
unified `<leader>d` debugging, Neotest, and Dadbod SQL tools.

## AI & Task Workspaces (`lua/plugins/ai.lua`)

- **Inline ghost text (`vim.lsp.inline_completion`)**: uses Neovim 0.12's built-in inline
  completion with GitHub Copilot when installed (`:MasonInstall copilot-language-server`) and
  signed in (`:LspCopilotSignIn` in a Git project file), keeping local Ollama's single slot
  100% dedicated to `pi`. Copilot never attaches outside Git repositories, to query results,
  or to secret files (`.env*`, `appsettings*.json`, keys).
  Keys: `<A-a>` accept all, `<A-l>` line, `<A-w>` word, `<A-[>` / `<A-]>` cycle, `<A-e>` dismiss, `Space u g` toggle.
- **Coding agent (`pi` + `taskbay.nvim`)**: started with `--no-mcp` and the Tokyo Night Storm
  theme (`themes/pi-tokyo-night-storm.json`); `F6` or `Space a p` shows/hides the current tab's
  `pi`. Tasks live offline in `.tasks/*.md` until GitHub integration is toggled on (`Space a G`).

| Key | Action |
| --- | --- |
| `Space a w` / `Space a n` | Task panel / write a new task in `.tasks/` |
| `Space a p` / `F6` | Start, show or hide the current tab's `pi` |
| `Space a v` / `Space a s` | Task text / send file or selection |
| `Space g D` | Changed files of the current task |
| `Space a G` / `Space a q` | Toggle GitHub integration / stop agents and quit |

## Testing (`lua/plugins/testing.lua`, `lua/util/testing.lua`)

Only one left sidebar is open per tab (File Explorer `Space e`, Test Summary `Space t s`,
or Dadbod `Space D u`). Discovers C# (`dotnet test` TRX), Python (`pytest`/`unittest`),
JS/TS (Vitest, Jest, `node:test`, Playwright), and Rust (`rustaceanvim`) across nested
subprojects, excluding `integration` / `*IntegrationTests` folders (`e2e` runs under Playwright only).

| Key | Action |
| --- | --- |
| `Space t s` | Toggle test summary tree |
| `Space t r` / `Space t t` / `Space t l` | Run nearest (or tree row) / current file / last |
| `Space t d` / `Space t S` | Debug nearest test / stop active run |
| `Space t o` / `Space t O` | Show test output float / toggle bottom output panel |
| `]t` / `[t` | Next / previous failed test |

## Debugging (`lua/plugins/dap.lua`)

Adapters cover C/C++/Rust (`codelldb`), C# (`netcoredbg`, auto-building the nearest `.csproj`
with `launchSettings.json` and sending MSBuild errors to quickfix), and JS/TS (`js-debug-adapter`
for Node and Chromium/Chrome/Edge). In Rust buffers, `Space d c` launches `:RustLsp debuggables`.

| Key | Action |
| --- | --- |
| `Space d b` / `Space d B` | Toggle breakpoint / conditional breakpoint |
| `Space d c` / `Space d C` | Start or continue / run to cursor |
| `Space d i` / `Space d o` / `Space d O` | Step into / over / out |
| `Space d e` | Evaluate word or visual selection |
| `Space d u` / `Space d R` | Toggle DAP UI / toggle REPL |
| `Space d r` / `Space d t` | Restart / terminate |

## Databases (`lua/plugins/editor.lua`, `lua/util/db.lua`)

Auto-discovers connection strings from `appsettings*.json`, `.NET` user secrets, and `.env`
`DATABASE_URL` (plus optional untracked `.local/db.lua`), connecting single-database projects
to SQL buffers automatically. Saving SQL never executes it.

| Key | Action |
| --- | --- |
| `Space D u` | Toggle Dadbod UI drawer (`A` add, `R` reload, `Esc` close) |
| `Space D e` | Execute whole SQL buffer, or visual selection in Visual mode |
| `Space E` / `Space W` | Edit bind `:parameters` / save scratch query (DBUI buffer-local) |

## Extra Shortcuts

- `Space u m` — Toggle Markdown rendering (skips buffers >1 MiB or >10,000 lines)
- `Space c L` — Restart LSP
- `Space g d` — Lazydocker
- `Space r c` — Cargo Clippy (`rust` buffers)

## Dependencies

External tools expected on `$PATH` (plugins update via `:Lazy update`; LSP/DAP/formatter
packages install via Mason):

- **Core & AI**: Neovim >= 0.12, `git`, `rg`, `fd`, `jq`, JetBrainsMono Nerd Font Mono,
  `lazydocker`, `pi` & `git-pi`, Ollama (`mellum` / `ministral`), optional `gh`
- **Toolchains**: Rust (`cargo`, `rustc`, `rustfmt`), Go (`go`), .NET SDK (`dotnet`),
  Python 3 (`pytest`/`unittest`), Node.js (22+ for `node:test`), Chromium/Chrome/Edge
  (browser DAP), database CLI clients (`psql`, `sqlite3`, `mysql`, `sqlcmd`)
- **Mason**: `clangd`, `gopls`, `eslint`, `biome`, `helm-ls`,
  `docker-language-server`, `pyright`, `ruff`, `jdtls`, `lua-language-server`, `vtsls`
  (TS 7+ uses native `tsc --lsp`), `roslyn-language-server`, `rust-analyzer`, `netcoredbg`,
  `codelldb`, `js-debug-adapter`, `prettier`, `clang-format`, `goimports`, `csharpier`,
  `stylua`, `shfmt` (`copilot-language-server` is opt-in via `:MasonInstall`)

## Verification

```sh
nvim/tests/run.sh                    # run all suites sequentially
nvim/tests/run.sh testing markdown   # run specific suites
python3 nvim/tests/dadbod.py --postgres
```
