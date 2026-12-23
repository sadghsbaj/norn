# Plan 001: NORN Execution Roadmap

This plan outlines the phased, slow-and-steady build-out from finalized v1 specifications to a verified, high-speed Odin compiler and integrated toolchain.

---

## Phase 0 — Core Specification & ADRs *(Complete / Active Review)*

- **Scope:** Lock in core language and compiler architecture decisions (ADRs `0001`–`0008`), living language overview (`specs/language/overview.md`), and compiler architecture (`specs/compiler/architecture.md`).
- **Next optional detail specs before coding:** Compact concrete lexical token table and formal EBNF grammar (`specs/language/grammar.md`) so the first lexer and parser match an exact spec.
- **Done criteria:** Core ADRs accepted, living specs aligned, repository checks green.

---

## Phase 1 — Vertical Walking Skeleton (Odin Compiler MVP)

Build one thin, complete end-to-end slice before expanding language breadth:

- **Supported language subset:**
  - Primitives: `f64`, `i32`, `u32`, `bigint`, `string`, `bool`, `void`/`never`
  - Declarations & visibility: `pub`, `let`, `let mut`, `const`, `struct` (with `mut` and optional `?:` fields), `distinct type`, `enum` (unit + inline-record payloads), `fn`, `fn Type::method`, `import` (acyclic multi-file)
  - Control flow & errors: `if`/`else` (stmt & expr), `match` (exhaustive), `guard ... else`, `for ... in ...` (`0..<n`, `0..=n`, arrays), `while`, `loop`, `defer`, `Result[T, E]` + `.try`, `T?` + `some`/`none` + `?.` + `??`
- **Compiler implementation (`src/`):**
  - `source`, `diag` (human + `--format=json`), `intern`, `lexer` (`#soa` + trivia side-table), `ast` (`#soa` + `extra_data`), `parser` (LL(1)/LL(2) + partial-order Pratt + brace-balanced recovery)
  - `sema` (acyclic module graph, explicit signature check, local inference, definite assignment, non-shadowing, exhaustiveness)
  - `emit_js` (direct `CodeBuffer`, V8-monomorphic objects/tagged enums, `/* @__PURE__ */`)
  - `emit_dts` (O(file) isolated `.d.ts` with JSDoc, `readonly`, `unique symbol` brands, discriminated unions)
  - `cli` (`norn build`, `norn check`) + wire `src/` + `-collection:norn=src` into `build.odin` and `ols.json`
- **Done criteria:**
  - `odin run build.odin -file -- ci` passes (strict vets, ASan, zero memory leaks).
  - Conformance suite in `tests/` passes runtime checks in `node` and type checks under `tsc --noEmit --strict --exactOptionalPropertyTypes`.
  - GitHub Actions CI enabled running `odin run build.odin -file -- ci`.

---

## Phase 2 — Ecosystem Interop, Generics, Stdlib, Examples & Benchmarks

- **Language & compiler features:**
  - Unconstrained generics `[T]` across functions, structs, enums, and `.d.ts`
  - Scoped `extern` blocks (`extern "mod"`, `extern`, `type` with `@new`/static/instance methods, `throws` -> `Result[T, JsError]`, `JsNull[T]`, `JsNullable[T]`)
  - `async fn` / `.await` with floating-Promise compile errors
  - `pub opaque type`, `@tag` / `@as` ADT interop annotations
  - SWAR-accelerated VLQ source maps (`.js.map`)
  - Lock-free multi-threaded driver (Phase 1 & Phase 3 worker threads)
  - Curated core stdlib (ES built-ins, all `TypedArray`s / `ArrayBuffer` / `DataView`, WinterCG Web APIs)
- **Real-world validation & performance:**
  - Real CLI tool and TypeScript-consumed library projects under `examples/`
  - Reproducible speed & peak-RSS benchmark suite under `benchmarks/` comparing NORN against `tsgo` and `oxc`
  - v1.1 design & implementation of coherent nominal `trait` / `impl`
- **Done criteria:** Real libraries consumable from strict TypeScript projects with zero shims; measured compile-speed and RSS targets documented in `benchmarks/`.

---

## Phase 3 — Integrated All-in-One Toolchain

Reuse the single Odin frontend and trivia side-table across all developer tools:

- `norn fmt` — canonical zero-config formatter using the AST + sorted trivia side-table
- `norn lint` — fast static analysis rules (including AI-first `Fix_Edit` suggestions)
- `norn test` — native test discovery and execution
- `norn bindgen` — standalone `.d.ts` -> `.norn` `extern`-block generator for npm/DOM packages
- `norn lsp` — incremental Language Server using interface content hashes and lazy UTF-16 `Position_Map`
