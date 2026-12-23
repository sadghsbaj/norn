# ADR 0007: Scoped `extern` JS Interop, V8-Friendly JS Emission, and Isolated `.d.ts`

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/06-js-interop-and-web-apis.md`, `specs/research/07-js-emission-and-optimization.md`, `specs/research/08-dts-emission-and-ts-compat.md`

## Context

NORN libraries and CLI tools must integrate cleanly into existing JS/TS projects (npm packages, Web APIs, React/TS apps) without dragging JS's unsoundness into NORN or shipping heavy runtime shims.

## Decision

1. **Scoped `extern` blocks for JS/TS FFI (Odin-structured, ReScript zero-cost lowering):**
   - External bindings are isolated inside explicit blocks: `extern "specifier" { ... }` (ES module imports) and `extern { ... }` (ambient JS globals). Inside an `extern` block, `type Name { ... }` declares JS types with `@new fn ...` constructors (supporting overloaded constructors), static JS methods (`fn` without `self`), instance methods (`fn` with `self`), static `const` properties, instance fields (`mut?`, `?:`), `as "jsName"`, rest parameters `...args`, and `throws`.
   - Non-throwing `extern` declarations inline directly at call sites with zero wrapper closures.
   - `extern` sync functions marked `throws` return `Result[T, JsError]`; `extern async fn ... -> T throws` returns `Promise[Result[T, JsError]]` (where `JsError` wraps `unknown`, not unsound `Error`). Direct calls inline `try/catch` or `.then(...)`; passing a `throws` extern as a first-class function value or re-exporting it synthesizes a thin wrapper function.
   - Untracked raw inline JS strings (`%raw`) are disallowed inside `.norn` files; complex custom JS glue belongs in explicit companion `.js` files imported via `extern "./glue.js" { ... }`.
2. **Hybrid Web API & npm ecosystem strategy:**
   - Core NORN ships a lean, hand-curated, zero-cost stdlib covering ES built-ins, all `TypedArray`s / `ArrayBuffer` / `DataView`, and WinterCG Web APIs (`fetch`, `URL`, `Headers`, `Request`, `Response`, `Streams`, `Crypto`, `Timers`, `Console`, `AbortSignal`).
   - A decoupled CLI tool (`norn bindgen`, Phase 2+) translates a practical subset of `.d.ts` (npm packages, React, DOM) into readable, editable `.norn` `extern` blocks (mapping unsupported TS type-level machinery to `unknown`), avoiding parsing 45k-line `lib.dom.d.ts` during normal builds.
3. **V8-friendly, zero-runtime JS emission, hygiene & targeted optimizations:**
   - Structs compile to plain JS object literals with fixed property order; non-trivial field expressions evaluate in source order before object construction; struct updates (`{ ..base, ... }`) emit explicit field copies (never `{ ...spread }`) and preserve omitted optional fields (`email?: string`) without writing explicit `undefined` keys (forbidding `mut` on optional `?:` fields or handling omission safely).
   - **Codegen hygiene:** Compiler temporaries (`$r0`) and mangled JS reserved words (`$class`, exported as `export { $class as class }`) use `$`, which is illegal in NORN identifiers and therefore collision-free by construction. `none` emits `void 0`; compiler-used JS globals (`Math.imul`, `Object.freeze`) are shielded from user shadowing; `__proto__` field/tag names are forbidden or emitted as computed keys; string `\0` before digits emits `\x00`.
   - Core language features require **zero mandatory runtime prelude imports**. Module-level pure initializers (e.g., enum unit singletons) emit `/* @__PURE__ */` for reliable bundler tree-shaking.
   - NORN performs **semantics-preserving, type-informed optimizations** (exhaustive decision-tree match lowering to `switch`/`if`, constant folding, dead-branch elimination, `distinct`/newtype erasure, unused local/import pruning) and leaves cross-module bundling, identifier mangling, and syntax golfing to downstream bundlers (Oxc/Rolldown/esbuild).
   - Direct byte-buffer emission (`CodeBuffer`) paired with a SWAR-accelerated VLQ `SourcemapBuilder` emits clean, debuggable JS and source maps without building an intermediate JS AST.
4. **First-class parallel `.d.ts` emission (Phase 3):**
   - Because all public exports carry explicit signatures (ADR 0003), `.d.ts` emission runs in **O(file) parallel in Phase 3** (immediately after Phase 2 validates acyclic module interfaces, re-exports, and `NonUndefined` rules) with zero cross-file body type inference and no `.gen.tsx` wrapper files.
   - Emitted `.d.ts` preserves `///` doc comments as JSDoc (escaping `*/` to `*\/`), emits `readonly` / `ReadonlyArray<T>`, discriminated object unions for ADTs, **type-only `unique symbol` brands** for both `distinct` and `opaque` types (with covariance/invariance encoding for generic types—never `declare abstract class`, which leaks a runtime value in TS), explicit `.js` relative import specifiers (`NodeNext` + `Bundler` compatible), and `export {};` for empty modules.
   - Every conformance test validates generated `.d.ts` against `tsc --noEmit --strict --exactOptionalPropertyTypes`.

## Alternatives Considered

- **ReScript-style ~20 per-declaration decorators:** Flexible, but high combinatorial complexity and repetitive boilerplate for AI agents.
- **Gleam-style companion `.mjs` only:** Requires manual JS glue for every simple DOM/npm method or `new` call.
- **Bundling/parsing `lib.dom.d.ts` natively in the compiler:** Severe compile-time and RAM penalty (45k+ lines, 1,520 multiple-inheritance interfaces).
- **`.gen.tsx` wrapper layer or intermediate JS AST printer:** Extra build artifacts, module graph bloat, and higher memory/CPU cost.

## Consequences

- **Positive:** Zero-overhead JS output, crystal-clear audit boundary for untrusted JS, fast O(file) `.d.ts` generation, and seamless consumption by TypeScript/Vite/Node/Bun projects.
- **Trade-offs:** Complex JS interop glue lives in `.js` helper files rather than inline strings; full DOM coverage relies on `norn bindgen` rather than built-in `lib.dom.d.ts` parsing.
