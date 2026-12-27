# Dotfiles

Tokyo Night terminal setup for VS Code, Midnight Commander, kitty and zsh, plus the
[pi](https://pi.dev) coding agent running a local European Ollama model sized to host RAM
and GPU VRAM (Mistral Ministral 3 3B on <10 GB VRAM / 8 GB hosts; JetBrains Mellum 2.1 on
≥16 GB unified-memory or ≥10 GB VRAM hosts).

## Install

On macOS, Arch, Debian or Ubuntu, from the repository root:

```sh
make install   # dependencies, config links, Ollama and pi for this host's RAM profile
make doctor    # check the installed tools, changing nothing
```

- `make deps` installs tools without linking configs.
- `make deps-docker-macos` adds the optional Docker Desktop on macOS.
- Debian and Ubuntu get a SHA-256-verified Neovim release when theirs is older than 0.12.

Neovim needs 0.12+ and JetBrainsMono Nerd Font Mono (`make install-fonts`). Plugins install
on first launch; other tools are listed in [nvim/README.md](nvim/README.md).

## Included

- **Neovim**: LazyVim with its own editor theme, LSP, native 0.12 inline completions,
  debugging, database tools, and a matching pi terminal.
- **[taskbay.nvim](https://github.com/jacobandresen/taskbay.nvim)**: several pi agents
  at once, each in its own worktree; `Space a w` is the hub
  ([nvim/README.md](nvim/README.md)).
- **VS Code, Midnight Commander, kitty and zsh**: Tokyo Night Storm throughout; F4 in
  Midnight Commander opens Neovim.
- **pi**: the local model by default ([ollama/MODEL.md](ollama/MODEL.md)); GitHub Copilot
  models remain available when signed in.
- **git-pi**: CLI companion to `taskbay.nvim`; `git-pi start <id-or-title>` creates or reuses
  `.tasks/NNN-<slug>.md` and starts `pi` on `task/<N>-<slug>` in `../<repo>-worktrees/<N>-<slug>`
  so terminal and Neovim tasks stay in sync (`git-pi list`, `git-pi diff`).

## Local model

```sh
make use-model      # pull and build the host's model, configure and warm pi
make update-pi      # update pi and its extensions (no sudo; make deps installs pi with npm)
make verify-model   # check that pi writes and runs a C program
make install-ollama # reapply the Ollama settings
```

The warmed model stays loaded until Ollama stops or loads another one.

## Host state

- On Linux, `make install-docker` puts newly created containers in a
  `docker-workloads.slice` budget (32 GB profile: 10 GB soft, 12 GB hard,
  1 GB swap). Existing daemon JSON settings are preserved. With running
  containers, installation defers the Docker restart: when workloads finish,
  restart Docker and recreate containers so they enter the slice. The
  `docker.service` limit alone does not cover containers.
- Neovim plugins have no tracked lockfile; update them with `:Lazy update`.
- `make install-pi` writes only `~/.pi/agent/settings.json` and `models.json` and
  links the shared instructions; sessions and logins stay. `PI_CODING_AGENT_DIR`
  selects another pi config directory.

Installer tests: `python3 -m unittest discover -s tests -v`
