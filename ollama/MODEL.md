# Local coding model

Pi uses JetBrains Mellum 2.1 (`mellum`) through Ollama by default. Qwen 3.5 9B
remains available as an alternative. `make use-model` pulls Mellum if needed,
keeps it loaded, and configures pi-agent to use it.

One request at a time gets the full 32K context; extra requests queue behind
it. Neovim also allows three active task agents by default; they take turns.
The model only partly fits in 6 GB VRAM, so `ollama/ollama.service.d/override.conf`
keeps it resident in RAM (`MemorySwapMax=3G`) and `ollama/ollama.sysctl` lowers
`vm.swappiness` to 5 — a swapped-out expert page costs seconds per token.
Thinking is off by default for Mellum (`modelThinkingLevels` in
`pi/agent/settings.json.template`): pi sends `reasoning_effort: "none"` and
`ollama/Mellum.Modelfile` answers that with an empty think block, so replies
start immediately and no reasoning leaks into the answer. The upstream template
always opened `<think>` and ignored the request. Select a thinking level in pi
(for example `low` or `high`) when a task needs it; that level is sent as
`reasoning_effort` and re-enables thinking. `make use-model` rebuilds
`mellum` from the Modelfile when the installed template is outdated.

Warmup uses an empty chat request to preload the model without generating tokens
or occupying a task slot.

## Neovim inline autocomplete

Neovim (minuet-ai.nvim, ghost text via `<A-a>` to accept) uses `mellum` too, so
one model stays resident (`OLLAMA_MAX_LOADED_MODELS=1`) and pi and completion
never evict each other. minuet sends the code before the cursor as the prompt
and the code after it as the suffix to `/v1/completions`; the Modelfile
template answers a request with a suffix as fill-in-the-middle with Mellum's
own tokens (`<fim_suffix>`, `<fim_prefix>`, `<fim_middle>`) and skips the
chat wrapping, so completions stay code-only. Completions queue behind a
running pi request (one slot). Tuning lives in `nvim/lua/plugins/ai.lua`:
100 ms debounce, 250 ms throttle, 48-token cap, 5 s timeout, streaming, and a
2048-character context window around the cursor.

## Context length

The server window is `OLLAMA_CONTEXT_LENGTH` (32768, `ollama/ollama.env`,
also loaded by the systemd service). `~/.zshrc` exports the same value to shell clients, so
pi's compaction and other Ollama clients size their prompts to the real window
instead of a default 8192.
