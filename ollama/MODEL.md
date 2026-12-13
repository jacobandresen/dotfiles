# Local coding model

`make use-model` picks a European local coding model by host RAM (`ram_profile()`
in `scripts/host_tools.py`), builds it from its Modelfile if needed, keeps it
loaded, and configures pi-agent:

- **16 GB / 32 GB hosts (e.g., Linux workstation):** JetBrains Mellum 2.1
  (`mellum`, 32K context, `ollama/Mellum.Modelfile`).
- **8 GB hosts (e.g., M2 MacBook Air):** Mistral Ministral 3 3B (`ministral`,
  8K context, `ollama/Ministral.Modelfile`, Apache 2.0) — fits 100% on GPU
  without swapping.

Qwen 3.5 9B remains listed in `pi/agent/models.json` as an alternative.

One request at a time gets the full context window; extra requests queue behind
it. Neovim allows three active task agents on ≥16 GB hosts (one on 8 GB); they
take turns. On Linux, Mellum only partly fits in 6 GB VRAM, so
`ollama/ollama.service.d/override.conf` keeps it resident in RAM
(`MemorySwapMax=3G`) and `ollama/ollama.sysctl` lowers `vm.swappiness` to 5 — a
swapped-out expert page costs seconds per token.

Thinking is off by default for Mellum (`modelThinkingLevels` in
`pi/agent/settings.json.template`): pi sends `reasoning_effort: "none"` and
`ollama/Mellum.Modelfile` answers that with an empty think block, so replies
start immediately and no reasoning leaks into the answer. Select a thinking
level in pi (for example `low` or `high`) when a task needs it. `make use-model`
rebuilds the active model from its Modelfile when the installed template is
outdated.

Warmup uses an empty chat request to preload the model without generating tokens
or occupying a task slot.

## Neovim inline autocomplete

Neovim (`minuet-ai.nvim`, ghost text via `<A-a>` to accept) reads the active
Ollama model from `~/.pi/agent/settings.json`, so one model stays resident
(`OLLAMA_MAX_LOADED_MODELS=1`) and pi and completion never evict each other.
`minuet` sends the code before the cursor as the prompt and the code after it as
the suffix to `/v1/completions`; each Modelfile handles the suffix branch
(`Mellum.Modelfile` uses Mellum's FIM tokens; `Ministral.Modelfile` uses a
`<CURSOR>` completion prompt) so completions stay code-only. Completions queue
behind a running pi request (one slot). Tuning lives in `nvim/lua/plugins/ai.lua`:
100 ms debounce, 250 ms throttle, 48-token cap, 5 s timeout, streaming, and a
2048-character context window around the cursor.

## Context length

Shared server flags live in `ollama/ollama.env`; `make install-ollama` adds
`OLLAMA_CONTEXT_LENGTH` for the host's RAM profile (8192 on 8 GB, 32768 on
16/32 GB) and writes the resolved file to `/etc/ollama/dotfiles.env` (Linux) or
`~/.ollama/dotfiles.env` (macOS, plus `launchctl setenv` and `Ollama.app`).
`~/.zshrc` sources that file on both platforms so Ollama clients size prompts to
the server's real window.
