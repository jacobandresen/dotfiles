---
name: lean-coding
description: Fast, low-token editing and build-verification workflow for local coding models. Use for any file editing, bug fixing, or compilation task.
---

# Lean Coding Workflow

1. **Read whole small files at once**: call `read(path)` with no `offset`/`limit` on files under 200 lines.
2. **Act immediately**: after reading files, call `write` or `edit` in the very next turn instead of stopping to summarize a plan.
3. **Choose the safest write tool**:
   - Use `write` when creating a new file or fixing syntax errors in a file under 150 lines.
   - When using `edit` to append code, keep the existing `oldText` lines inside `newText` so existing functions and imports are never deleted.
4. **Verify cleanly**:
   - Run `LC_ALL=C make` / `make test` with a timeout.
   - Never run `--watch`, servers, or interactive GUI apps without a headless exit flag.
