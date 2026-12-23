# NORN

NORN is an explicit, modern, AI-first programming language for the JavaScript/TypeScript ecosystem, compiling to clean JavaScript and TypeScript type declarations (`.d.ts`).

> **Status:** Early planning and specification phase.

## Repository Layout

- `specs/` — Living language/compiler specs, ADRs, and implementation plans
- `src/` — Compiler and toolchain source code (Odin)
- `tests/` — End-to-end, conformance, and JS/TS interop tests
- `benchmarks/` — Compilation speed and memory benchmarks
- `examples/` — Real-world NORN projects
- `tools/` — Project scripts (including reproducible reference fetching into gitignored `refs/`)

## Toolchain Commands

Requires [Odin](https://odin-lang.org/) and `odinfmt` (from [OLS](https://github.com/DanielGavin/ols)):

```bash
odin run build.odin -file -- help
odin run build.odin -file -- ci
```
