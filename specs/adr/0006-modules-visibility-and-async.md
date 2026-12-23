# ADR 0006: Acyclic File-Modules, Two-Tier Visibility, Pure ESM, and Safe `async`/`await`

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/05-async-modules-and-visibility.md`

## Context

JavaScript ES modules suffer from runtime Temporal Dead Zone (TDZ) crashes on circular imports, floating/unawaited Promises, and bundler bloat from wildcard barrel files and CJS compatibility shims. NORN needs a module and async model that maps 1:1 onto modern ESM while maximizing compile speed and safety.

## Decision

1. **1 file = 1 module, strictly acyclic, pure ESM:**
   - Every `.norn` file compiles 1:1 to one `.js` ESM file and one `.d.ts` declaration file. CommonJS emission is not supported.
   - **Cyclic imports between modules are a compile error**, and top-level `const` initializers are statically checked against intra-file forward reads. This eliminates runtime ESM TDZ bugs and allows topological/parallel compilation and clean incremental invalidation.
   - Imports are explicit and named (`import { foo, Bar } from "./mod.norn"`) or namespaced (`import mod from "./mod.norn"`, accessed uniformly via `mod::item`). Wildcard imports (`import *`), namespace re-exports (`pub import mod`), and wildcard barrel re-exports (`export *`) are forbidden; explicit named re-exports (`pub import { ... } from "...";`) are allowed.
2. **Two-tier visibility + `opaque` types:**
   - All declarations are **private by default**. `pub` exports a declaration from the module (into both `.js` and `.d.ts`).
   - `pub opaque type T` exports the type nominally as a type-only `unique symbol` brand in `.d.ts` while hiding its constructors and fields outside the defining module (zero runtime wrapper cost).
   - **Accessibility invariant:** Referencing a private type in a `pub` signature is a compile error (unless wrapped behind a `pub opaque type`).
   - Package-level encapsulation for external npm consumers aligns with standard `package.json` `exports`. *(A third `pub(pkg)` tier may be added additively later if real-world multi-module packages require it.)*
3. **Explicit `async`/`.await` with floating-Promise & flattening protection:**
   - `async fn f(...) -> T` annotates the resolved type `T` (matching `return` statements inside the body), has call/value type `Promise[T]` (emitted as `Promise<T>` in `.d.ts`), and compiles 1:1 to JS `async function`. Postfix **`.await`** marks every suspension point explicitly and chains cleanly with `.try` and `.field`.
   - `async` composes directly with `Result[T, E]` (`Promise[Result[T, E]]`).
   - **Discarding a `Promise[T]` without awaiting or explicitly discarding (`let _ = ...;`) is a compile error**, and `fn(...) -> Promise[T]` cannot coerce to `fn(...) -> void` (preventing floating Promises and dropped rejections).
   - No `async void` functions, no `Promise[Promise[T]]` (statically enforced including through generics and `opaque` types), and callable struct fields named `then` are forbidden (preventing JS Promises/A+ thenable hijacking).
   - `AbortSignal` / `AbortController` are provided as standard Web/WinterCG types; higher-level structured concurrency (`TaskScope`) is deferred beyond v1 MVP.

## Alternatives Considered

- **Directory = package (Odin / Go):** Requires either bundling whole directories into one JS file or emitting hidden cross-file ESM imports that risk runtime TDZ cycles.
- **Allowing cyclic module imports (JS / TS):** Forces SCC-level checking and reintroduces runtime TDZ errors in emitted ESM.
- **3-level visibility (`private` / `pub(pkg)` / `pub`) or `.resi` interface files:** Adds grammar or file-duplication overhead not needed in v1.

## Consequences

- **Positive:** Zero ESM TDZ crashes, optimal tree-shaking, 1:1 `.norn` -> `.js` + `.d.ts` mental model, fast topological/parallel builds, and compile-time protection against unawaited Promises.
- **Trade-offs:** Mutually recursive types must live in the same file (or share a base module); package-internal cross-file helpers rely on `package.json` `exports` until/unless `pub(pkg)` is added.
