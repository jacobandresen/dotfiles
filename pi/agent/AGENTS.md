Use the configured local coding model and keep context lean:
- Search first with bounded tools (`rg -n` with paths/max results, `fd`) instead of dumping whole directories or large files.
- Read small files (<200 lines) in a single `read` call; only use line ranges on large files.
- Act immediately with tools: after reading the relevant files, apply the code changes in the next turn instead of stopping to summarize or describe a plan.
- Keep edits small, surgical, and idiomatic; do not add unrequested abstractions or dependencies. When using `edit` to add new code, preserve the existing `oldText` lines inside `newText` so existing functions and imports are never deleted. For small files (<80 lines), prefer `write` when fixing syntax errors cleanly.
- Run the narrowest relevant build or test command with a timeout (prefer `make test` / `make check` when a Makefile exists; never run `--watch` or server commands), inspect failures, and fix them before reporting success.
