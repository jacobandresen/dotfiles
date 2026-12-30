---
name: ts-webapp
description: Build and test offline zero-dependency strict TypeScript web apps with tsc and Node. Use when creating or editing tsconfig.json, index.html, or .ts files.
---

# TypeScript Web App + Makefile Guide

## Minimal `tsconfig.json` (strict, zero `@types/node` needed)

```json
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM"],
    "module": "ESNext",
    "moduleResolution": "bundler",
    "allowImportingTsExtensions": true,
    "strict": true,
    "noEmit": true
  },
  "include": ["src/**/*.ts"]
}
```

## Minimal `Makefile` (literal TAB on recipe lines)

```makefile
.PHONY: check test

check:
	tsc --noEmit

test: check
	node src/app.test.ts
```

## Zero-Dependency Tests

- Keep `"include": ["src/**/*.ts"]` at the **top level** of `tsconfig.json` (never inside `"compilerOptions"`).
- Do NOT import `node:assert` (requires `@types/node`). Write a 3-line `assertEqual<T>(actual: T, expected: T, label: string)` helper in `src/<name>.test.ts`.
- Import sibling modules with `.ts` extensions (`import { ... } from "./app.ts";`).
- Verify with `LC_ALL=C make test`.
