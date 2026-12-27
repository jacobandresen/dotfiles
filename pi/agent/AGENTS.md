Use the configured local coding model and keep context lean:
- Search first with bounded tools (`rg -n` with paths/max results, `fd`) instead of dumping whole directories or large files.
- Read targeted line ranges rather than full files when inspecting unfamiliar code.
- Keep edits small, surgical, and idiomatic; do not add unrequested abstractions or dependencies.
- Run the narrowest relevant build or test command with a timeout, inspect failures, and fix them before reporting success.
