# NORN Engineering Roadmap & Iteration Cadence

NORN follows a **slow-and-steady, gate-driven** build process: small milestones, a thin vertical end-to-end slice early (verified against real `node` and `tsc --strict`), and mandatory review/red-team gates before advancing.

---

## Mandatory 5-Step Cadence (Every Milestone)

No milestone advances until all 5 steps pass:

1. **Plan & Contract:** Define the exact scope, Odin package APIs, `#soa`/handle layouts, invariants, and exit criteria (in `specs/plans/` for non-trivial milestones) before writing implementation code.
2. **Implement (Strict Odin):** Write idiomatic Odin under `-collection:norn=src`, formatted via `odinfmt.json` and checked with all strict flags from `ols.json` + `-sandbox-root:.` (zero raw AST pointers, clean ownership/defers).
3. **Automated Verification Gate:**
   - `odin run build.odin -file -- ci` (formatting, strict `-vet`/style checks, `-sanitize:address`, `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true` over heap-backed tracking allocators).
   - Malformed/adversarial input & fuzz tests on frontend packages (no crashes, no OOB, no infinite loops, zero leaks).
   - From **M3** onward: conformance suite (`tests/`) validating emitted `.js` via `node` and emitted `.d.ts` via `tsc --noEmit --strict --exactOptionalPropertyTypes` under both `NodeNext` and `Bundler` module resolution.
4. **Independent Review & Red-Team Gate (Read-Only Subagents):**
   - **Memory, Safety & Perf Reviewer:** audits ownership, arena lifetimes, hot-path allocations, integer/bounds safety, and untrusted-input handling.
   - **Spec & Edge-Case Red-Teamer:** attacks the milestone with adversarial `.norn` programs, soundness corner cases, and JS/`.d.ts` traps.
5. **Harden & Commit:** Convert every real finding into a permanent regression test, commit atomically per `AGENTS.md`, and mark the milestone complete here.

---

## Direction Rationale

- **Kernel first (M1–M2):** Build immutable core packages (`source`, `diag`, `intern`, `lexer`, `ast`, `parser`) cleanly so `#soa` layouts, `u32` handles, trivia side-tables, and `--format=json` diagnostics are right from day one.
- **Early vertical slice (M3):** Compile a minimal language subset all the way to `.js` + `.d.ts` and verify against real `node` and `tsc --strict` *before* adding ADTs, multi-file modules, generics, `extern`, or threads.
- **Correctness before concurrency (M4–M6):** Lock down full single-threaded soundness and interop first, then layer lock-free multi-threading, source maps, semantic optimizations, and benchmarks (`tsgo` / `oxc` comparisons) verified under `-sanitize:thread`.

---

## Milestones

### M0 — Phase 0: Toolchain, Research, ADRs & Formal Grammar `[x]`
- **Delivered:** Odin toolchain (`build.odin`, `odinfmt.json`, `ols.json`), reproducible reference corpus (`tools/fetch_refs.odin`, `tools/refs.json`), 9 research tracks (`specs/research/`), red-teamed ADRs `0001`–`0008`, living specs (`specs/language/overview.md`, `specs/language/grammar.md`, `specs/compiler/architecture.md`).
- **Gate passed:** Dual read-only red-team review completed; all critical findings resolved across specs and ADRs; `build.odin -- ci` green.

---

### M1 — Compiler Kernel & Frontend Lexer `[ ]`
- **Scope:**
  - Wire `-collection:norn=src` and `src/cli` into `build.odin` and `ols.json`; add GitHub Actions CI running `odin run build.odin -file -- ci`.
  - `src/source`: 64-byte-padded UTF-8 source buffers (no BOM, max `2 GiB - 1`), 8-byte `Span`, lazy newline table, lazy ASCII-fast-path UTF-16 `Position_Map`.
  - `src/diag`: compact internal `Diagnostic` table, `Labeled_Span`, `Fix_Edit`, deterministic sorting, human terminal renderer, and versioned `--format=json` renderer.
  - `src/intern`: `Local_String_Id` and canonical `String_Id` interners + remap table.
  - `src/lexer`: context-free one-pass `#soa[]Token` lexer for all 102 `Token_Kind` entries (`grammar.md` §1–2) + sorted trivia/comment side-table + lazy token-end re-lexing.
- **Exit Gate:**
  - `ci` green (ASan + zero-leak `Tracking_Allocator`).
  - Exhaustive unit tests + malformed/fuzz corpus (`0..<n`, `\\` multiline CRLF/comments/EOF, escapes, invalid numbers/UTF-8, BOM, 64B boundary padding).
  - **Red-Team Gate:** Lexer spec-compliance & untrusted-input safety audit.

---

### M2 — Flat `#soa` AST & Zero-Backtracking Parser `[ ]`
- **Scope:**
  - `src/ast`: `#soa[]Node` (~13 B/node), `extra_data: []u32`, parser scratch stack, typed node decoding helpers, and deterministic AST snapshot printer.
  - `src/parser`: complete LL(1)/LL(2) recursive-descent + partial-order Pratt parser implementing `grammar.md` §3–4 with brace-balanced error recovery.
- **Exit Gate:**
  - `ci` green; snapshot tests covering every production in `grammar.md` (including `overview.md`'s `user_label.norn` reference snippet).
  - Negative/recovery/fuzz tests proving guaranteed forward progress (no infinite loops) and zero leaks on arbitrary malformed token streams.
  - **Red-Team Gate:** Grammar ambiguity, precedence-table, and parser error-recovery audit.

---

### M3 — Vertical Walking Skeleton (First End-to-End `.norn` → `.js` + `.d.ts`) `[ ]`
- **Scope (intentionally tiny single-file subset, full pipeline):**
  - Types & constructs: `f64`, `i32`, `u32`, `bigint`, `bool`, `string`, `void`; `let`, `let mut`, `const` (with intra-file TDZ check), `fn`, `pub`; `if`/`else` (stmt & expr), `while`, `loop`, labeled `break`/`continue`, `return`, `defer`; strict `bool`, explicit numeric conversions, non-shadowing (`_` exempt), definite assignment.
  - `src/sema` (v0): symbol/type side-tables (`node_types: []Type_Id`) over immutable AST.
  - `src/emit_js` (v0): direct `CodeBuffer` emitter with `$`-prefixed temps, JS reserved-word mangling, `void 0`, exact `i32`/`u32`/`bigint` lowering (`Math.imul`, `>>> 0`, `(-x) | 0`, `BigInt.asIntN`), and `defer` -> `try/finally`.
  - `src/emit_dts` (v0): O(file) `.d.ts` emitter with JSDoc (`*/` escaped) and `export {};` guard.
  - `src/cli`: `norn check` and `norn build` (human + `--format=json`).
  - `tests/`: automated conformance runner executing `.js` in `node` and checking `.d.ts` with `tsc --noEmit --strict --exactOptionalPropertyTypes` (`NodeNext` + `Bundler`).
- **Exit Gate:**
  - `ci` + full M3 `node` & `tsc --strict` conformance suite passing.
  - **Red-Team Gate:** JS codegen hygiene (`$`, reserved words, `i32`/`u32`/`bigint` edge cases, `defer` evaluation order) & Odin memory/safety audit.

---

### M4 — Core Data Types, ADTs, Safety & Multi-File Modules `[ ]`
- **Scope:**
  - Data types: `struct` (`mut`, optional `?:`, `{ ..base }` with source-order eval & omitted-key preservation), `distinct type` (`::from`/`.inner()` + `unique symbol` brands), `pub opaque type` (type-only brands with variance), `enum` (unit strings, uniform tagged objects + `/* @__PURE__ */` singletons, `@tag`/`@as`), `fn Type::method`.
  - Nullability & errors: `T?` (`some`/`none`, `?.`, `??`, `NonUndefined` invariant), `Result[T, E]` + `.try`, `guard let` / `guard`, exhaustive `match` with decision-tree compilation (`switch`/`if`).
  - Collections & loops: `for ... in ...` (`0..<n`, wrap-safe `0..=n`, `Array`/`ReadonlyArray` with invariant/covariant variance, bounds-checked `xs[i]` / `xs[i] = v` + `xs.get(i)`).
  - Multi-file `src/driver`: Phase 1–2–3 structure (single-threaded first), acyclic module graph check, `import` / `pub import` (auto re-export of `Type::*` methods), cross-module static-method aliasing, accessibility checks.
- **Exit Gate:**
  - Full M4 `node` + `tsc --strict` conformance suite passing (including multi-file projects and negative diagnostic snapshots).
  - **Red-Team Gate:** Type soundness (`NonUndefined`, variance, exhaustiveness, definite assignment) & `exactOptionalPropertyTypes` / `.d.ts` audit.

---

### M5 — Generics `[T]`, `async`/`.await`, Scoped `extern` & Core Stdlib `[ ]`
- **Scope:**
  - Unconstrained generics `[T]` across `fn`, `struct`, `enum`, `Box[T]::map[U]`, and `::[T]` calls (enforcing `NonUndefined` and `Promise[Promise[T]]` across generic instantiation).
  - `async fn` / `.await`, floating-Promise compile errors, `fn() -> Promise[T]` non-coercion to `fn() -> void`, callable `then`-field ban.
  - Scoped `extern "mod" { ... }` and `extern { ... }` blocks (`@new`, static/instance methods, `throws` -> `Result[T, JsError]` / `Promise[Result[T, JsError]]`, `JsNull[T]`, `JsNullable[T]`, rest args `...`).
  - Curated zero-cost core stdlib: ES built-ins, all `TypedArray`s / `ArrayBuffer` / `DataView`, `Option[T]` ADT, and WinterCG Web APIs (`fetch`, `URL`, `Headers`, `Request`, `Response`, `Streams`, `Crypto`, `Timers`, `Console`, `AbortSignal`).
- **Exit Gate:**
  - Real JS/TS interop tests: strict TypeScript project consuming a compiled NORN library + NORN calling Node/WinterCG APIs and npm modules.
  - **Red-Team Gate:** FFI soundness (`null`/`undefined`, `throws` wrappers, `Promise[Promise[T]]`, `TypedArray` bounds) audit.

---

### M6 — Parallelism, Source Maps, Optimizations, Examples & Benchmarks `[ ]`
- **Scope:**
  - Lock-free multi-threaded driver: Phase 1 parallel worklist, Phase 2 `Local_String_Id` -> `String_Id` merge + transitive Merkle interface hashes, Phase 3 per-file parallel check/lower/emit with worker arenas and file-local type overlays.
  - SWAR-accelerated VLQ source maps (`.js.map`).
  - `src/opt`: targeted semantic passes (constant folding, dead-branch elimination, loop bounds-check elision, unused local/import pruning).
  - `examples/`: real CLI tool and TypeScript-consumed library written in NORN.
  - `benchmarks/`: reproducible compile-speed and peak-RSS suite comparing NORN against `tsgo` and `oxc`.
- **Exit Gate:**
  - `-sanitize:thread` (TSan) + ASan + full conformance suite passing with zero data races and deterministic output/diagnostics across thread counts.
  - Published baseline speed & peak-RSS numbers in `benchmarks/`.
  - **Red-Team Gate:** Concurrency, incremental-hash soundness, and memory-profiling audit.

---

### M7 — Coherent Traits (`v1.1`) & Integrated Toolchain `[ ]`
- **Scope:**
  - Coherent nominal `trait` + `impl Trait for Type` (orphan rule; `Eq`, `Ord`, `Display`, etc.).
  - Unified tools sharing the single Odin frontend & trivia side-table:
    - `norn fmt` — canonical zero-config formatter
    - `norn lint` — static analysis with machine-applicable `Fix_Edit` hints
    - `norn test` — built-in test runner
    - `norn bindgen` — standalone `.d.ts` -> `.norn` `extern` block generator
    - `norn lsp` — incremental Language Server using Merkle interface hashes and lazy UTF-16 `Position_Map`
- **Exit Gate:** Each sub-tool ships with its own unit tests, conformance/snapshot suite, and independent safety/edge-case review.
