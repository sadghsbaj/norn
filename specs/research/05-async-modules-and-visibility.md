# 05 — Async/Concurrency, Modules, and Visibility

> Neutral reference research for NORN. No language or architecture decisions are made here.

---

## 1. Findings from References

### 1.1 Async / Concurrency & Promise Modeling

| Language | Async Model | Call-Site Syntax | Error & Result Interaction | Structured Concurrency / Cancellation | Reference |
| --- | --- | --- | --- | --- | --- |
| **Swift** | Explicit `async` coloring; cooperative suspension only at `await`; no sync-blocking bridge | Prefix `await expr` / `try await expr`; `for await` (`AsyncSequence`) | `async throws` (strict order); `throws` can bridge to `Result` in sync code, `async` cannot | First-class: `async let`, `withTaskGroup` / `withThrowingTaskGroup`, cooperative `Task.isCancelled` / `Task.checkCancellation()` / `withTaskCancellationHandler`; unstructured escape hatch `Task` / `Task.detached` | `refs/languages/swift/TSPL.docc/LanguageGuide/Concurrency.md` |
| **ReScript** | Explicit `async` / `await` compiling 1:1 to JS `async function` / `await` | Prefix `await expr` (expression-level, usable in `switch`) | `try`/`catch` or `switch await f() { \| exception JsExn(e) => ... }`; can return `Result` inside `promise<'a>` | JS `Promise.all` via `Promise` module; no language-level cancellation primitive | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/async-await.mdx`, `promise.mdx` |
| **Rust** | Lazy `async fn` desugaring to `impl Future` (no work until polled) | Postfix `expr.await` (`IntoFuture`, `Pin`, `Poll`) | Orthogonally composes with `Result<T, E>` via `expr.await?` | Runtime/library-level (not in core spec); dropping a `Future` cancels it | `refs/languages/rust/src/items/functions.md`, `refs/languages/rust/src/expressions/await-expr.md` |
| **C#** | Compiler-generated `IAsyncStateMachine` + pluggable `AsyncMethodBuilder` (`Task`, `Task<T>`, `ValueTask<T>`, custom task types); `async` iterators (`IAsyncEnumerable<T>`); `async void` | Prefix `await expr` (pattern-based `GetAwaiter()` with `IsCompleted`, `OnCompleted`, `GetResult`) | Task states: *incomplete*, *succeeded*, *canceled* (`OperationCanceledException`), *faulted*; `async void` has no task and reports completion/uncaught exceptions to the synchronization context | Library-level (`CancellationToken`, `Task.WhenAll`; `[EnumeratorCancellation]` for async iterators) | `refs/languages/csharp/standard/classes.md` (§15.14–15.15), `expressions.md` (§12.9.9) |

Key details grounded in references:
- **Promise non-flattening in ReScript**: Unlike JS where `Promise<Promise<T>>` auto-collapses, ReScript keeps `promise<promise<'a>>` distinct; returning a promise inside `async` without `await` is a type error (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/async-await.mdx`).
- **Signature vs. implementation split in ReScript**: Interface files (`.resi`) and type annotations write `string => promise<string>`, while `async` function implementations annotate the unwrapped return type `: string` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/async-await.mdx`).
- **Unused promise values in ReScript**: Expression-oriented typing requires explicit `->ignore` when discarding a `promise` return value (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/promise.mdx`).
- **Swift structured concurrency invariants**: Child tasks (`async let`, `TaskGroup`) cannot outlive their parent scope, parent cannot forget to await children, and cancellation propagates down the task tree (`refs/languages/swift/TSPL.docc/LanguageGuide/Concurrency.md`).

### 1.2 Module & Package Boundaries

| Language | Unit of Compilation / Module | Import / Re-export Model | Cyclic Imports | Reference |
| --- | --- | --- | --- | --- |
| **Gleam** | 1 file = 1 module (`a/b.gleam` -> `a/b.mjs` + `a/b.d.mts`) | Explicit `import a/b`, `import a/b.{x, y}`, `as` aliases; no `pub use` re-exports in JS emitter | Disallowed at module graph level (enables topological compilation) | `refs/languages/gleam/compiler-core/src/javascript.rs`, `javascript/import.rs`, `type_/tests/imports.rs` |
| **ReScript** | 1 file = 1 module (flat global namespace per project; unique filenames) | Zero `import` statements (reference `Student.message` directly); `open` / `open!` / destructuring; `include` discouraged | Disallowed between `.res` files | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/module.mdx`, `import-export.mdx` |
| **Odin** | 1 directory = 1 package (all `.odin` files share one scope, must declare `package <name>`) | `import "core:fmt"`, `import alias "path"`; library collections (`core:`, `vendor:`); no separate namespace construct | Disallowed between packages (`@(init)` runs in topological sort of import graph) | `refs/languages/odin/content/docs/overview.md`, `attributes.md`, `faq.md` |
| **Rust** | Explicit `mod` tree rooted at crate (`lib.rs`/`main.rs`); `mod foo;` -> `foo.rs` or `foo/mod.rs` | `use` trees (`{self, a, b as c}`), `use ... as _`, glob `*`, `pub use` re-exports | Allowed between modules in a crate; cyclic `pub use` redirections are a compile error | `refs/languages/rust/src/items/modules.md`, `items/use-declarations.md` |
| **TS-Go (ESM)** | 1 file = 1 JS module (external module if it has `import`/`export`) | Full ESM + legacy CJS (`import = require`, `export =`); `rewriteModuleSpecifier` for extension rewriting; emits `export {};` if all imports/exports are type-only | Allowed by JS/TS (subject to ESM live bindings and TDZ at runtime) | `refs/compilers/typescript-go/internal/transformers/moduletransforms/esmodule.go`, `impliedmodule.go`, `utilities.go` |
| **C#** | Compilation units contribute to open logical `namespace`s compiled together into an assembly (not 1:1 with files) | `using` namespace, alias, and `static` directives; `extern alias` for assembly disambiguation | Allowed across compilation units within a program | `refs/languages/csharp/standard/namespaces.md` (§14.2–14.5) |

### 1.3 Visibility & Encapsulation

| Language | Default Visibility | Scopes / Modifiers | Opaque / Abstract Types | Reference |
| --- | --- | --- | --- | --- |
| **Rust** | Private (except `pub enum` variants and `pub trait` items) | `pub`, `pub(crate)`, `pub(super)`, `pub(self)`, `pub(in path)`; private items visible to child modules (`mod test`) | Struct with private fields; `pub use` can expose items whose canonical path is private | `refs/languages/rust/src/visibility-and-privacy.md` |
| **Gleam** | Private | `Public`, `Private`, `Internal` (`@internal` / internal modules emit warnings on cross-package use) | `pub opaque type T`: exports type in `.d.mts` but suppresses JS & TS constructor/field-accessor exports | `refs/languages/gleam/compiler-core/src/ast.rs`, `type_.rs`, `javascript.rs`, `javascript/typescript.rs` |
| **Swift** | `internal` (module-wide) | 6 levels: `open`, `public`, `package`, `internal`, `fileprivate`, `private`; `@testable import` for tests | `public` types default to `internal` members; entities cannot expose less-accessible constituent types | `refs/languages/swift/TSPL.docc/LanguageGuide/AccessControl.md` |
| **Odin** | Public (package-exported) | `@(private)` / `@(private="package")`, `@(private="file")`, file-wide `#+private` / `#+private file` | No dedicated opaque-field modifier in visibility docs | `refs/languages/odin/content/docs/overview.md`, `attributes.md` |
| **ReScript** | Public (everything exported) | Controlled by optional `.resi` interface file (items omitted from `.resi` are hidden) | Abstract `type t` in `.resi`; `type t = private string` allows coercion out `(v :> string)` without external construction | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/module.mdx`, `import-export.mdx` |
| **C#** | Context-dependent (`internal` for namespace-level types; `private` for class/struct members) | 6 levels: `public`, `protected`, `internal`, `protected internal`, `private protected`, `private`; accessibility constraints forbid exposing less-accessible types in signatures (§7.5.5) | Private constructors / `internal` types (no standalone opaque-type modifier) | `refs/languages/csharp/standard/basic-concepts.md` (§7.5.2–7.5.5) |

### 1.4 Mapping to Standard JavaScript ESM & `.d.ts`

- **Direct 1:1 ESM emission (Gleam & ReScript)**: Each source file emits one `.mjs`/`.js` file with static `import` and named `export` statements (`refs/languages/gleam/compiler-core/src/javascript.rs`, `javascript/import.rs`; `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/import-from-export-to-js.mdx`).
- **Deterministic imports & dead-code elision (Gleam)**: Gleam sorts imports and exports deterministically, skips emitting unused private functions/constants (`unused_definition_positions`), and emits matching `import type` / `export type` in `.d.mts` alongside `/// <reference types="./mod.d.mts" />` (`refs/languages/gleam/compiler-core/src/javascript.rs`, `javascript/import.rs`, `javascript/typescript.rs`).
- **Dynamic imports & import attributes (ReScript)**: Typed `import(Mod.fn)` -> `import("./Mod.js").then(m => m.fn)` and `module M = await Mod` -> `await import("./Mod.js")`; `@module({from, with})` emits ES import attributes (`with { type: "json" }`) (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/import-from-export-to-js.mdx`).
- **Extension rewriting & empty-module markers (TS-Go)**: Emitting ESM from a compiled language requires consistent relative specifiers with explicit extensions (`.js`/`.mjs`, see `rewriteModuleSpecifier` in `refs/compilers/typescript-go/internal/transformers/moduletransforms/utilities.go`) and avoiding accidental script-mode files when all imports are type-only (`createEmptyImports` -> `export {};` in `esmodule.go`).

---

## 2. AI-First, Explicitness & Performance Signals

- **Explicit suspension points (`await`)**: Both Swift (`Concurrency.md`) and ReScript (`async-await.mdx`) mark every suspension point with `await`. For AI agents and reviewers, this guarantees no hidden yielding or interleaved state mutations between `await` expressions.
- **Explicit imports over ambient globals**: ReScript's zero-import global filename namespace (`import-export.mdx`) and `open` (`module.mdx`) obscure symbol provenance; explicit imports (Gleam, Rust, Odin) make every file self-contained for local reasoning and static analysis.
- **Private-by-default vs. opt-in export**: Rust (`visibility-and-privacy.md`) and Gleam (`ast.rs`) make public API boundaries explicit at the declaration site, preventing accidental exports that bloat JS modules, `.d.ts` surfaces, and bundler graphs. Swift's rule that `public` types default to `internal` members (`AccessControl.md`) reinforces this.
- **Acyclic module graph = fast parallel compilation**: Disallowing cyclic module imports (Gleam, ReScript, Odin) allows strict topological compilation, trivial incremental invalidation, deterministic init order (Odin `attributes.md`), and zero runtime Temporal Dead Zone (TDZ) bugs in emitted ESM.
- **Zero-cost ESM mapping**: 1:1 file-to-ESM with named exports (no wrapper objects like ReScript's nested `let School = { ... }; export { School };` in `module.mdx`, and no CJS interop shims like TS-Go's `commonjsmodule.go`) maximizes JS bundler tree-shaking and minimizes emitted bytes.
- **Opaque types with zero runtime overhead**: Gleam's `pub opaque type` (`javascript.rs`, `javascript/typescript.rs`) enforces encapsulation at compile time and in `.d.mts` without runtime proxies or getters, while still letting the compiler emit direct field access inside the defining module.

---

## 3. Traps & Anti-Patterns to Avoid

1. **Unawaited / floating Promises & `async void`**:
   - JS Promises start executing eagerly on call (unlike Rust's lazy `Future` in `refs/languages/rust/src/items/functions.md`). Forgetting `await` silently drops rejections and causes race conditions.
   - C#'s `async void` (`refs/languages/csharp/standard/classes.md` §15.14.4) returns no task, cannot be awaited or caught by callers, and routes uncaught exceptions to the synchronization context.
   - Ignoring a `Promise` return value without an explicit discard (e.g., ReScript's `->ignore`) is a major bug source.
2. **JS Promise auto-flattening vs. typed `Promise<Promise<T>>`**:
   - JS `Promise.resolve(promise)` flattens nested promises at runtime, which breaks parametricity if the type system pretends `Promise<Promise<T>>` exists without either banning it or enforcing unwrap (ReScript `async-await.mdx`).
3. **Cyclic ESM imports & TDZ crashes**:
   - ES modules allow cyclic imports, but accessing an uninitialized `const`/`let`/`class` binding across a cycle throws `ReferenceError` (TDZ) at runtime. Allowing arbitrary cycles also forces whole-SCC type-checking, hurting compiler speed and memory locality.
4. **Barrel files (`index.js` / `export * from ...`)**:
   - Re-exporting entire subtrees (`pub use` / `export *`) encourages barrel files that defeat bundler tree-shaking, inflate module load graphs, and create accidental import cycles (especially when `export *` interacts with side-effectful modules).
5. **Dual module/namespace mechanisms & wildcard imports**:
   - Odin's FAQ warns against having two overlapping organizational mechanisms (`refs/languages/odin/content/docs/faq.md`), and ReScript's docs warn against `open` and `include` (`module.mdx`). Rust's glob `use foo::*;` introduces subtle shadowing rules (`items/use-declarations.md`).
6. **Leaky visibility / unnameable public signatures**:
   - Exposing a private type in a public function's parameter or return type breaks `.d.ts` consumers. Swift (`AccessControl.md`) and C# (`refs/languages/csharp/standard/basic-concepts.md` §7.5.5) explicitly reject this via accessibility constraints.
7. **Dual CJS/ESM emit complexity**:
   - Supporting CJS alongside ESM requires synthetic `require` helpers, `__esModule` markers, default-export interop shims, and namespace-export lowering (seen in TS-Go `esmodule.go` / `commonjsmodule.go` and ReScript `import-from-export-to-js.mdx`, where omitting the string in `@module` generates broken ESM).
8. **Over-engineered visibility ladders or separate `.resi` duplication**:
   - Swift's 6 access levels (`open`, `public`, `package`, `internal`, `fileprivate`, `private`) add cognitive load for a non-OOP-subclassing language. ReScript's separate `.resi` files duplicate signatures and require keeping two files in sync.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 Async, Promises & Error Interaction

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Direct JS `async`/`await` + `Promise<T>` (ReScript-style)** | `async fn` compiles 1:1 to JS `async function` returning `Promise<T>`; `await` requires `Promise<T>`; unused `Promise` is a compile error (`#[must_use]`-like) | Zero runtime overhead; trivial JS/TS interop; familiar to JS/TS devs and AI models | Unhandled JS rejections still possible from FFI unless wrapped; no built-in structured concurrency |
| **B. `async` + explicit `Result<T, E>` (no untyped rejections in NORN)** | NORN `async fn` returns `Promise<Result<T, E>>` (or `async` + typed error effect); JS FFI boundaries explicitly convert rejected Promises into `Result` | Uniform error handling (`try`/match/`?`) for sync & async; eliminates silent unhandled rejections in NORN code | Slight friction at JS FFI boundaries (wrapping `try { await jsFn() } catch`); `.d.ts` shows `Promise<Result<...>>` |
| **C. Structured concurrency layer on top of `Promise` + `AbortSignal`** | Option A or B plus stdlib/language `TaskScope` / `async let` that threads `AbortSignal` and guarantees child promises settle before scope exit | Prevents leaked background tasks and forgotten awaits; maps cleanly to Web/Node `AbortController`/`AbortSignal` | Extra runtime helper overhead; JS cannot forcefully preempt CPU-bound tasks (cooperative only) |

### 4.2 Module & Package Boundaries

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. 1 File = 1 Module, Acyclic Graph (Gleam-style)** | Every `.norn` file is one ESM `.js` + `.d.ts`; explicit imports by path/package; cyclic imports are a compile error | 1:1 ESM & `.d.ts` mapping; zero TDZ bugs; fast parallel/incremental compilation; optimal tree-shaking | Refactoring mutually dependent types requires moving them to one file or extracting a shared module |
| **B. Directory = Package (Odin/Go-style)** | All `.norn` files in a directory share one scope; packages are acyclic | No intra-package imports; easy to split large modules across files without cycles | Does not map 1:1 to JS ESM files (requires either bundling a directory into 1 `.js` file or generating hidden cross-file ESM imports that reintroduce JS cycles/TDZ) |
| **C. Explicit `mod` Tree (Rust-style)** | `mod foo;` declares submodules; allows intra-package cycles | Full control over logical vs. filesystem layout; supports private `mod test` children | Boilerplate `mod` declarations; intra-crate cycles complicate ESM emit (TDZ risk) and incremental builds |

### 4.3 Visibility Model

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. 2-Level (`private` default + `pub`) + `opaque` types** | Private by default; `pub` exports from module; `pub opaque type` exports type in `.d.ts` without constructors/fields | Minimal grammar; crystal-clear `.d.ts` & ESM `export` mapping; zero ambiguity for AI | No built-in distinction between package-internal helpers and external package API (must rely on `package.json` `exports`) |
| **B. 3-Level (`private` default, `pub(pkg)` / `internal`, `pub`) + `opaque`** | Adds package-internal visibility (like Gleam `Internal` / Swift `package` / Rust `pub(crate)`) | Cleanly separates internal cross-module helpers from public library API; compiler enforces boundary and can drive `package.json` `exports` | In raw ESM output, `pub(pkg)` items still emit `export` in `.js` (so sibling files can import them), relying on `package.json` `exports` and `.d.ts` omission to hide them from external JS consumers |
| **C. Interface files (`.resi`-style)** | Separate signature file controls exports and abstract types | Decouples API review from implementation | Duplicates declarations; hurts AI edit locality (two files per change) |

### 4.4 ESM Output & Re-exports

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Pure ESM, Explicit Named Re-exports Only (No `export *`)** | Emit ES2022+ `.js` (or `.mjs`) with explicit file extensions; allow explicit `pub use foo.{Bar}` but ban wildcard `export *` | 100% tree-shakeable; statically resolvable exports; no CJS shim bloat; clean `package.json` `exports` integration | Slight verbosity when building curated package entrypoints; CJS consumers must use Node's `require(esm)` or a bundler |
| **B. Pure ESM + `package.json` `exports` Generation** | Compiler generates or validates `package.json` `exports` map from package manifest / public modules | Enforces package encapsulation for JS/TS consumers too; prevents deep-importing internal `.js` files | Couples compiler/build tool to `package.json` management |

---

## 5. Open Questions for Decision

1. **Async & Error unification**: Should `async` functions compose directly with NORN's `Result<T, E>` (e.g., `Promise<Result<T, E>>` with mandatory rejection-catching at JS FFI), or allow JS-native Promise rejections alongside `Result`?
2. **Unawaited Promise policy**: Should discarding a `Promise` value be a hard compile error (requiring `await` or explicit discard like `_ = ...`), and should `await` be prefix (`await expr`) or postfix (`expr.await`)?
3. **Structured concurrency & cancellation**: Should NORN v1 ship with plain `async`/`await` + `Promise` combinators (with `AbortSignal` as a standard library type), or include first-class `async let` / scoped task groups?
4. **Module cycles**: Should cyclic imports between files be strictly forbidden (guaranteeing zero ESM TDZ bugs and fast topological builds), or allowed for type-only imports (`import type`)?
5. **Visibility granularity**: Is 2-level (`private` default + `pub`, plus `pub opaque type`) sufficient when paired with `package.json` `exports`, or does NORN need a 3rd package-internal level (`pub(pkg)` / `internal`)?
6. **Re-exports & barrel files**: Should NORN allow explicit named re-exports (`pub use`/`export { x } from ...`), ban wildcard `export *`, or disallow re-exports altogether (Gleam-style) in favor of `package.json` `exports`?
7. **ESM-only target**: Should NORN target standard ESM exclusively (no CommonJS output mode), and how should relative output extensions (`.js` vs `.mjs`) be standardized?
