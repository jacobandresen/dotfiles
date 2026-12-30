---
name: rust-cargo
description: Build and test offline zero-dependency Rust Cargo crates with a Makefile. Use when creating or editing Rust libraries, CLIs, or Cargo.toml projects.
---

# Rust + Cargo + Makefile Guide

## Minimal `Cargo.toml`

```toml
[package]
name = "app"
version = "0.1.0"
edition = "2021"
```

## Minimal `Makefile` (literal TAB on recipe lines)

```makefile
.PHONY: check test

check:
	cargo test --no-run --offline --quiet

test:
	cargo test --offline --quiet
```

## Tips for Offline Zero-Dependency Crates

- Put library code in `src/lib.rs` (and optional submodules `mod foo;` in `src/foo.rs`).
- Put integration tests in `tests/<name>_test.rs` importing `use app::*;` (matching `[package] name`).
- Never add external crates to `[dependencies]` when building offline.
- Verify with `LC_ALL=C make test`.
