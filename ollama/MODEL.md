# Local coding model

`make use-model` selects the local European coding model by host RAM and discrete GPU
VRAM (`scripts/host_tools.py`), builds it from its Modelfile when missing or outdated,
keeps it resident, and configures `pi`:

| Host | Default Model | Context | Systemd RAM / Swap | Neovim Agents |
| --- | --- | --- | --- | --- |
| ≥24 GB (`32gb`, ≥10 GB VRAM or unified) | JetBrains Mellum 2.1 (`mellum`) | 32K | 13 GB / 3 GB | 3 |
| 12–23 GB (`16gb`, ≥10 GB VRAM or unified) | JetBrains Mellum 2.1 (`mellum`) | 16K | 9 GB / 1 GB | 2 |
| 12+ GB with <10 GB discrete VRAM | Mistral Ministral 3 3B (`ministral`), 100% GPU | 16K / 32K | 9 GB / 13 GB | 2 / 3 |
| <12 GB (`8gb`) | Mistral Ministral 3 3B (`ministral`), 100% GPU | 8K | 5 GB / 1 GB | 1 |

- **Dedicated Ollama slot**: Neovim uses native 0.12 `vim.lsp.inline_completion` (GitHub
  Copilot LSP) for editor ghost text, leaving Ollama's single `OLLAMA_NUM_PARALLEL=1` slot
  100% dedicated to `pi`'s KV cache without keystroke evictions.
- **VRAM & memory**: On discrete GPUs under 10 GB (e.g. 6 GB / 8 GB), `ministral` runs
  100% in GDDR VRAM with zero PCIe CPU graph splits; `mellum` remains available via
  `/model` in `pi` and uses `PARAMETER use_mmap false` so CPU-offloaded MoE experts are
  not evicted by Linux page-cache pressure.
- **Thinking** is off by default for Mellum (`pi/agent/settings.json.template`); pick a
  level in `pi` when a task needs it.
- **Server settings** live in `ollama.env`. `make install-ollama` adds the profile's context
  length and writes `/etc/ollama/dotfiles.env` (Linux) or `~/.ollama/dotfiles.env` (macOS),
  which `~/.zshrc` sources so clients size prompts to the server's window.
