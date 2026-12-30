Use the configured local coding model and keep context lean:
- When a matching skill exists in Available Skills (e.g. `c-sdl2`, `taskbay-live`), read its `SKILL.md` first.
- Search first with bounded tools (`rg -n` with paths/max results, `fd`) instead of dumping whole directories or large files.
- Call `read(path)` with no offset/limit on files under 200 lines; only use line ranges on larger files.
- Act immediately with tools: after reading the relevant files, apply the code changes in the next turn instead of stopping to summarize or describe a plan.
- Keep edits small, surgical, and idiomatic. When using `edit` to add code, preserve existing `oldText` lines inside `newText`. If `edit` fails with `oldText must match exactly` on a file under 150 lines, immediately rewrite the file cleanly with `write` instead of retrying `edit`.
- In C files, NEVER use `#` for comments (always use `//` or `/* */`).
- In Makefiles, always include `.PHONY: check test clean`, start target/variable lines at column 1 with NO leading whitespace, and indent ONLY recipe lines with a single literal TAB character (never spaces).
- Run the narrowest relevant build or test command with a timeout (prefer `LC_ALL=C make` / `make test` when a Makefile exists; never run `--watch`, interactive GUI apps without a headless exit flag, or server commands), inspect failures, and fix them before reporting success.
