# Local coding model

`make use-model` picks the model by host RAM (`scripts/host_tools.py`), builds it from
its Modelfile when missing or outdated, keeps it loaded and configures pi:

| Host | Model | Context |
| --- | --- | --- |
| ≥16 GB | JetBrains Mellum 2.1 (`mellum`) | 32K |
| 8 GB | Mistral Ministral 3 3B (`ministral`), fully on the GPU | 8K |

- **One request at a time** gets the full context; the rest queue, including Neovim's
  completions behind a running pi request. Neovim allows three task agents (one on 8 GB).
- **Memory**: Mellum only partly fits in 6 GB VRAM, and a swapped-out expert page costs
  seconds per token. On Linux, `ollama.service.d/override.conf` and `ollama.sysctl`
  keep it in RAM.
- **Thinking** is off by default for Mellum (`pi/agent/settings.json.template`); pick a
  level in pi when a task needs it.
- **Neovim ghost text** uses pi's active Ollama model, so only one stays resident. The
  Modelfiles handle the fill-in-the-middle prompt; tuning is in `nvim/lua/plugins/ai.lua`.
- **Server settings** live in `ollama.env`. `make install-ollama` adds the context length
  and writes `/etc/ollama/dotfiles.env` (Linux) or `~/.ollama/dotfiles.env` (macOS),
  which `~/.zshrc` sources so clients size prompts to the server's window.
