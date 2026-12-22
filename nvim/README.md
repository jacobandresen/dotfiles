# Neovim Configuration

A lean Neovim configuration built on LazyVim, with ghost text (`minuet-ai.nvim`) and
the `pi` coding agent on a local Ollama model (Mellum),
and [taskbay.nvim](https://github.com/jacobandresen/taskbay.nvim) for task workspaces.

External binaries, language toolchains, and test suites: [DEPENDENCIES.md](DEPENDENCIES.md).

## AI & Task Workspaces (`lua/plugins/ai.lua`)

- **Provider (`lua/util/copilot.lua`)**: ghost text uses Copilot's completions when signed in
  (`:LspCopilotSignIn` in a project file), otherwise pi's active Ollama model. The agent always starts on
  pi's own default, `mellum` (`ministral` on 8 GB hosts); `/model` in pi switches it. Copilot only reads files in Git
  repositories, and never query results or files that usually hold secrets (`.env*`, `appsettings*.json`, keys).
- **Inline ghost text (`minuet-ai.nvim`)**: `<A-a>` accept all, `<A-l>` line,
  `<A-w>` word, `<A-z>` *n* lines, `<A-[>` / `<A-]>` cycle, `<A-e>` dismiss.
- **Coding agent (`pi` + `taskbay.nvim`)**: Only `pi` is available in terminal
  splits, with the Tokyo Night Storm theme
  (`themes/pi-tokyo-night-storm.json`); `F6` shows or hides it (hidden at startup). Tasks default to local `.tasks/*.md` files and
  stay offline until GitHub integration is toggled on (`Space a G`).

| Key | Action |
| --- | --- |
| `Space a w` | Task panel (`Enter` open/start, `d` diff, `m` finish, `?` keys) |
| `Space a n` | Write a new task (`:write` creates it in `.tasks/`) |
| `Space a p` / `F6` | Start, show or hide the current tab's `pi` |
| `Space a v` / `Space a s` / `Space a r` | Task text / send file or selection / reviewer request |
| `Space g D` | Changed files of the current task |
| `Space a G` | Toggle GitHub integration |
| `Space a q` | Stop agents and quit |

## Test Explorer (`lua/plugins/testing.lua`)

Only one left sidebar is open per tab (File Explorer `Space e`, Test Explorer
`Space t s`, or Dadbod `Space D u`). Opening the test view discovers C#, Python,
JS/TS (Vitest, Jest, `node:test`), and Rust unit tests recursively across nested subprojects,
plus Playwright tests under projects with a `playwright.config.*` file.
Unit adapters exclude `e2e`; Playwright includes it. All adapters exclude
`integration` and `*IntegrationTests` folders. Discovery does not run tests.
Playwright uses the selected test's nearest config and local (or workspace-hoisted)
executable, independently of Neovim's working directory.
`:TestView [dir]` opens a workspace; `:TestView! [dir]` rescans it.
Project headers and directory rows are runnable (`r` / `Space t r`) and
cancellable (`u` / `Space t S`).

Output panels and their selections are independent per tab. Live updates are
coalesced over 100 ms, unchanged content is not rewritten, and closed panels
stop reading output until reopened.

| Key | Action |
| --- | --- |
| `Space t s` / `:TestView` | Toggle the test tree and output panel |
| `Space t r` | Run the selected tree row (test, folder, or header), or nearest test in code |
| `Space t t` | Run the current file and show the view |
| `Space t T` | Run tests in the current file's directory |
| `Space t d` | Debug the nearest test (C#, Python, Vitest, Jest, `node:test`, Rust) |
| `]t` / `[t` | Next / previous failed test in the file |
| `Space t l` | Rerun the last selection (including full folder selections) |
| `Space t S` | Stop the selected running test or folder |
| `Space t a` | Attach to the running test's live output |
| `Space t o` | Open the selected test's output and failure details |
| `Space t O` | Toggle the bottom output panel |
| `Space t w` | Toggle watch mode for the current test file |

In the tree, `?` lists all controls; `m` marks tests and `R` runs the marked ones.
A folder's projects run one after another, and stopping the folder also cancels the rest.

## Web Applications: TypeScript, .NET and SQL

- **`Space d w` debugs the whole application** (`lua/util/debug_app.lua`): it starts the database services in
  the compose file, builds and starts the .NET Core web project with its first `launchSettings.json` profile,
  runs the front end's dev script and opens it in Chromium, Chrome or Edge. Breakpoints work in C# and
  TypeScript together. Press it again to rebuild and restart only the back end; `Shift-F5` or closing the
  browser stops everything except the database. Build errors go to the quickfix list.
- **`Shift-F9` in a C# file** offers *Launch project*, which builds and starts the nearest program.
- **.NET version check** (`lua/util/dotnet.lua`): opening a project that needs a newer SDK, a missing runtime or
  the web targeting pack shows what is missing and how to install it, and the statusline keeps saying so
  until it is fixed. It also marks target frameworks that are out of support. `:Dotnet` shows the details.
  Only .NET Core and its successors (.NET 5 and later) are supported, not .NET Framework or its ASP.NET.
- **Databases connect themselves** (`lua/util/project_db.lua`): `Space D u` lists the connection strings from
  `appsettings*.json`, user secrets and `DATABASE_URL` in `.env`; a `.sql` file in a project with one
  database runs against it: `Space D s` runs the statement at the cursor, `Space D e` the file or selection.

## Debugger (`lua/plugins/dap.lua`)

| Key | Action |
| --- | --- |
| `F5` / `Shift-F5` | Toggle breakpoint / stop |
| `Shift-F9` / `F4` | Start or continue / run to cursor |
| `F7` / `F8` / `Shift-F8` | Step into / over / out |
| `Shift-F4` / `Shift-F7` | Evaluate word or selection / add watch |
| `Space d` | Conditional breakpoints, logpoints, call stack, REPL, UI, restart |

## Databases (`lua/plugins/editor.lua`, `lua/util/db.lua`)

Connections and saved queries live under `stdpath("data")/db_ui`. Saving SQL
does **not** execute it. Standalone SQL buffers can also use `b:db`, `g:db`,
`w:db`, `t:db`, or `DATABASE_URL`.

| Key | Action |
| --- | --- |
| `Space D u` | Toggle the Dadbod UI drawer (`A` add connection, `R` reload, `Esc` close) |
| `:DBUIFindBuffer` | Assign an existing SQL buffer to a connection |
| `Space D s` | Execute the statement at the cursor |
| `Space D e` | Execute the whole query buffer, or selected lines in Visual mode |
| `Space E` / `Space W` | Edit bind `:parameters` / save scratch query (buffer-local) |

## Markdown Rendering (`lua/util/markdown.lua`)

`Space u m` toggles rendering for the current Markdown buffer. Updates are
debounced by 150 ms; rendering adds no gutter signs or external LaTeX conversion
processes. Normal files and `nofile` previews are supported. At attachment,
buffers over 1 MiB or 10,000 lines stay unrendered, including unsaved buffers.
Both Markdown parsers must load successfully; otherwise a warning explains
how to install them with `:TSInstall markdown markdown_inline`.

## Text Transforms & Extra Shortcuts (`lua/config/keymaps.lua`)

| Key | Action |
| --- | --- |
| `Space c t` | JSON (prettify/minify/escape/unescape), URL, HTML, or Base64 transform on selection or buffer |
| `Space c F` / `Space c L` | Apply `source.fixAll` / restart LSP |
| `Space f I` / `Space s B` | Find files including ignored / exact buffer-line search |
| `Space g d` | Lazydocker |
| `Space r c` / `Space d D` | Cargo Clippy / Rust debuggables (`rust` buffers) |

## Runtime Safeguards

- Debugger executable/DLL prompts abort on cancellation or unreadable files.
- Unreadable or invalid pi settings produce a one-time warning before inline
  completion falls back to `mellum`. A valid non-Ollama provider keeps that
  local fallback without a warning.
- Clipboard integration uses Neovim's provider detection and preserves explicit
  `g:clipboard` settings. Desktop providers enable `unnamedplus`; detected OSC 52
  support keeps copying explicit (`"+y`) and ordinary pastes local, avoiding
  automatic terminal clipboard-read requests. Use the terminal's paste shortcut
  for its clipboard. Without a provider, normal registers remain available.
