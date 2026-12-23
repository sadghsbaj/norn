# 06 — JS/TS Interop, `extern` Blocks, and Web APIs

> Neutral research input for NORN language design. No design decisions are made in this document.

## 1. Findings from References

### 1.1 FFI Boundary Models Across Languages

| Reference | Syntax Model | Inline Host Code | Compilation Output | Key Sources |
| --- | --- | --- | --- | --- |
| **ReScript** | Per-declaration `external` + stackable decorators (`@val`, `@module`, `@scope`, `@send`, `@new`, `@get`/`@set`, `@as`, `@return`, `@variadic`, `@this`, `@unwrap`, `@taggedTemplate`) | Yes (`%raw`, `%%raw`), plus `%external(id)` for `typeof`-safe globals | Inlined directly at call sites; `external` declarations disappear from JS output | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/external.mdx`, `interop-cheatsheet.mdx`, `embed-raw-javascript.mdx`, `bind-to-global-js-values.mdx` |
| **Odin** | Two-step `foreign import <alias> "<path>"` + scoped `foreign <alias> { ... }` blocks; block-level attributes (`@(link_prefix=...)`, `@(link_suffix=...)`, `@(default_calling_convention=...)`, `@(private=...)`, `@(require_results)`) + per-decl `@(link_name=...)` | Separate `.asm`/`.s` files or inline asm | Direct symbol linkage; `---` marks bodyless foreign procedures | `refs/languages/odin/content/docs/overview.md` (lines 3953–4045), `attributes.md` |
| **Gleam** | Minimal per-declaration `@external(javascript, "<module>", "<ident>")`; optional fallback body for multi-target builds | Explicitly disallowed (compiler rejects non-identifier JS expressions like `"(x => x)"`) | Clean ESM `import { fn as alias } from "..."` + re-export if `pub`; JS adaptation lives in companion `.mjs` files | `refs/languages/gleam/compiler-core/src/javascript/tests/externals.rs`, `tests/snapshots/*externals*.snap` |
| **MoonBit** | `#external type T` opaque host refs; `fn f(...) -> T = "Mod" "fn"` import pairs; `extern "js" fn f(...) -> T = #\|(x) => ...` inline JS lambdas; no polymorphic externals | Yes (inline JS lambdas via `extern "js"`) | `const f = (x) => ...` or direct `Mod.fn`; explicit `#export_name` or `moon.pkg` `exports` list (`esm`/`cjs`/`iife`) | `refs/languages/moonbit/next/language/ffi.md` |

### 1.2 Handling JS-Specific Interop Hazards

- **`null` vs. `undefined`:**
  - ReScript compiles `option<'a>` with `None` as `undefined` only (`if (x !== undefined)`). A JS `null` passed into `option<'a>` breaks soundness. ReScript therefore exposes `Null.t<'a>`, `Nullable.t<'a>`, and `@return(nullable | null_to_opt | undefined_to_opt | identity)` to normalize return values at the FFI boundary (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/null-undefined-option.mdx`, `bind-to-js-function.mdx`).
  - `lib.dom.d.ts` contains 1,228 `| null` annotations (e.g., `Document.activeViewTransition: ViewTransition | null`, `getElementById(): HTMLElement | null`), confirming that `null` is pervasive in Web APIs (`refs/compilers/typescript-go/internal/bundled/libs/lib.dom.d.ts`).
- **Optional Object Fields:**
  - ReScript distinguishes optional record fields (`{ age: int, name?: string }`, where omitted keys are absent from the emitted JS object literal `{ age: 7 }`) from required `undefined`-valued fields (`{ name: undefined<string> }`). Coercion requires matching field optionality (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/record.mdx`, `refs/languages/rescript-compiler/tests/gentype_tests/typescript-react-example/src/Core.res`).
- **`this`-Binding, Methods & Callbacks:**
  - ReScript separates standalone functions (`@val`/`@module`) from object methods (`@send`, where the first parameter is the receiver and compiles to `obj.method(args)`), supports nested receivers via `@send @scope(("a", "b"))`, and models `this`-dependent callbacks via `@this ((self, arg) => unit)` compiling to `function(arg) { let self = this; ... }` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/bind-to-js-function.mdx`).
  - `lib.dom.d.ts` uses 881 explicit `this:` receiver type annotations (mostly on DOM event handler callbacks).
- **JS Classes, Constructors & Inheritance:**
  - ReScript binds constructors with `@new` (combinable with `@module`) and models existing JS inheritance without adding classes to the language via zero-cost private type abbreviations (`type t = private Animal.t`) and explicit upward coercion (`(dog :> Animal.t)`). Reverse casts are rejected at compile time (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/bind-to-js-object.mdx`).
- **Overloads & Variadic Arguments:**
  - ReScript handles JS overloads by binding multiple differently named `external`s to the same JS symbol, or via `@unwrap` / `@string` / `@int` polymorphic variants that erase wrappers at compile time. Homogeneous rest arguments use `@variadic` on `array<T>` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/bind-to-js-function.mdx`).
  - `lib.dom.d.ts` has 238 `addEventListener(` overload signatures alone, demonstrating how heavily Web APIs rely on literal-discriminated overloads.
- **Throwing JS Exceptions vs. `Result` Values:**
  - In JS, any value can be thrown. ReScript namespaces foreign JS exceptions under `JsExn(unknown)` via a runtime helper `Primitive_exceptions.internalToException(raw_exn)` in `catch` blocks, while encouraging `option`/`result` over exceptions (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/exception.mdx`).
  - Gleam has no `try/catch` in the language; JS exceptions must be caught inside companion `.mjs` FFI modules and converted into Gleam `Ok`/`Error` values.

### 1.3 Mixing Into Existing JS/TS Projects

- **Importing JS/npm:**
  - ReScript supports ESM and CJS output, named exports, default exports (`= "default"`), default-exported object methods (`@scope("default")`), ES import attributes (`@module({from: "./a.json", with: {type_: "json"}})`), and dynamic `import()` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/import-from-export-to-js.mdx`).
  - Gleam emits standard ESM `import` statements, deduplicating multiple `@external` bindings from the same module specifier (`refs/languages/gleam/compiler-core/src/javascript/import.rs`, `tests/externals.rs`).
- **Exporting to JS/TS Consumers:**
  - **ReScript `genType`:** Opt-in `@genType` annotations on values, types, or modules emit `.gen.tsx` wrapper files that re-export from `.res.js` with `as any` casts. ReScript 12 built-in stdlib mappings eliminate shims for primitives, `Date`, `RegExp`, `Promise`, `Map`/`Set`, `TypedArray`, `Intl`, `Temporal`, `Null`/`Nullable`/`option`, and `JSON.t -> unknown` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/typescript-integration.mdx`, `refs/languages/rescript-compiler/tests/gentype_tests/stdlib-no-shims/src/StdlibNoShims.gen.tsx`). Notably, ReScript deprecated runtime-generating `genType` features in v11 and is moving toward emitting `.d.ts` directly.
  - **Gleam `.d.mts`:** First-class compiler pass (`TypeScriptGenerator`) emits `.d.mts` directly alongside `.mjs` (linked via `/// <reference types="./mod.d.mts" />`) with no wrapper runtime files (`refs/languages/gleam/compiler-core/src/javascript.rs`, `typescript.rs`). Trade-off: opaque external types (`pub type Queue(a)`) degrade to `export type Queue$<I> = any;`, and single-use generic type variables become `any` (`tests/snapshots/gleam_core__javascript__tests__externals__external_type_typescript.snap`).
  - **MoonBit:** Explicit `#export_name("...")` (or `moon.pkg` `exports`) controls public JS/Wasm/C symbols; does not allow exporting generic functions or functions with optional arguments (`refs/languages/moonbit/next/language/ffi.md`).

### 1.4 Web APIs & Standard Library Surface

- **Scale of TS Bundled Libs:** `refs/compilers/typescript-go/internal/bundled/libs/` contains **108 `.d.ts` files**. `lib.dom.d.ts` alone is **45,125 lines** (~2.35 MB) with **1,520 `interface` declarations**, heavy multiple inheritance (e.g., `interface Document extends Node, DocumentOrShadowRoot, FontFaceSource, GlobalEventHandlers, NonElementParentNode, ParentNode, XPathEvaluatorBase`), **238 `addEventListener` overloads**, **1,228 `| null`** types, and **881 `this:`** annotations.
- **ReScript's Stdlib Split:** Core JS built-ins (`Array`, `Promise`, `Date`, `Map`, `Set`, `TypedArray`, `Intl`, `Temporal`, `JSON`, `Nullable`) are hand-bound in the compiler's stdlib with zero-cost inlined externals and direct TS type mappings, while DOM/browser APIs live in separate community/official binding packages.

---

## 2. AI-First, Explicitness & Performance Signals

- **Zero-Cost Boundary Inlining:** ReScript's `external` declarations compile away completely, producing hand-written-grade JS (`document.getElementById("x")`, `new Date()`) with zero wrapper closures or runtime shims.
- **Direct `.d.ts` Emission Over `.gen.tsx` Wrappers:** Gleam's direct `.d.mts` emission (and ReScript's own roadmap away from `.gen.tsx` runtime wrappers) avoids extra build steps, double module graphs, and `as any` shim files—critical for fast incremental builds and clean npm consumption.
- **Explicit Untrusted Boundary Marking:**
  - Odin's scoped `foreign <lib> { ... }` blocks visually and syntactically quarantine all foreign declarations in one place, sharing module/prefix/convention metadata instead of repeating attributes on every line.
  - ReScript's `unknown` return recommendation for untrusted JS properties prevents silent type-safety holes compared to polymorphic `'a` or TypeScript `any`.
- **AI-Readability & Token Efficiency:**
  - Scoped `extern "module" { ... }` blocks drastically reduce boilerplate compared to repeating `@module("...")` on every declaration, making FFI modules compact and easy for AI agents to generate, audit, and keep consistent.
  - Separating JS method dispatch, `new`, and nullable normalization into a small, orthogonal set of explicit forms avoids ReScript's 20+ interacting decorator combinations (`@send` + `@scope` + `@return` + `@unwrap` + `@as` + `@variadic`), which are error-prone for both humans and LLMs.
- **Compile-Time & Memory Budget:** Bundling or eagerly parsing a 45k-line `lib.dom.d.ts` equivalent on every compile would directly threaten NORN's speed and low-memory goals; lazy loading or pre-compiled/curated modules are essential.

---

## 3. Traps & Anti-Patterns to Avoid

1. **Decorator Combinatorial Explosion:** ReScript's interop cheatsheet lists ~20 FFI attributes with subtle interaction rules (e.g., `@module` without string argument generates broken ESM vs. CJS; `@external` in `.res` without matching `.resi` disables inlining; `@as` behaves differently on variants, records, and fixed args).
2. **Conflating `null` and `undefined` in `Option`:** Mapping `Option<T>` strictly to `T | undefined` (ReScript) causes silent runtime bugs when JS/DOM APIs return `null`. Conversely, collapsing both silently loses the ability to distinguish omitted object keys from explicit `null` in JSON/REST APIs.
3. **Opaque Types Degrading to `any` in `.d.ts`:** Gleam emits `export type Queue$<I> = any;` for external types, erasing type safety at the TypeScript consumer boundary. Branded/nominal TS types (`declare const __brand: unique symbol`) or mapped native TS types preserve safety.
4. **Unchecked Polymorphic Externals (`'a`):** ReScript's `@val external doc: 'a = "document"` and `@get_index external get: ({..}, string) => 'a` allow arbitrary unsound casts without any visible `unsafe` or `unknown` marker.
5. **Untracked Inline Raw JS:** Unrestricted `%raw`/`%%raw` strings bypass the type checker, break tree-shaking/dead-code analysis, complicate source maps, and encourage bypassing the FFI boundary. (Gleam forbids them entirely; if allowed at all, they must be tightly scoped and auditable.)
6. **Runtime-Generating TS Bridges:** ReScript deprecated runtime-generating `genType` features because duplicating modules with wrapper `.gen.tsx` files adds build friction, bundle overhead, and module-resolution mismatches (`node16` vs. `bundler`).
7. **Trying to Mirror All of `lib.dom.d.ts` Manually or Eagerly:** 45k lines and 1,520 multiple-inheritance interfaces cannot be hand-maintained without lagging behind web standards, nor parsed eagerly on every build without hurting compiler latency.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 FFI Boundary Syntax

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Scoped `extern` Blocks (Odin-inspired)** | `extern "mod" { ... }` / `extern global { ... }` with block-level source/prefix/convention and minimal per-item modifiers (`method`, `new`, `get`/`set`, `as "jsName"`, `throws`). | Visually isolates untrusted JS; eliminates repeated `@module` boilerplate; concise and auditable for humans and AI. | Slightly more verbose for a single one-off binding. |
| **B. Per-Declaration Attributes (ReScript-inspired)** | `@module("...") @send extern fn foo(...)` on individual top-level items. | Familiar to ReScript/Rust users; zero block nesting for one-off bindings. | High attribute repetition; easy to scatter unsafe FFI throughout normal modules; complex decorator interaction matrix. |
| **C. Companion `.mjs` Module Only (Gleam-inspired)** | Only `@external("./ffi.mjs", "fn")` allowed; no method, `new`, or property bindings in NORN syntax. | Tiny compiler surface; zero JS-syntax complexity in NORN. | Requires writing and maintaining boilerplate `.mjs` glue files for every npm/DOM method call; extra indirection/inlining loss. |

### 4.2 Handling `null`, `undefined`, and Optional Fields

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Explicit `Option<T>` (`undefined`) + `Nullable<T>` / `Null<T>` + Boundary Coercion** | Core `Option<T>` maps to `T \| undefined`; FFI provides `Null<T>` (`T \| null`) and `Nullable<T>` (`T \| null \| undefined`) plus optional boundary normalization (e.g., `nullable -> Option<T>`). | Zero-cost for idiomatic JS/TS optional params and fields; full fidelity for JSON/DOM APIs that distinguish `null` vs. `undefined`. | Users must know which nullable type a JS API returns at the FFI boundary. |
| **B. `Option<T>` Normalizes Both `null` and `undefined` (`== null`)** | `None` checks `x == null` in JS; `Some` unwraps non-nullish values. | Eliminates the `#1` ReScript interop footgun (`null` leaking into `Option`). | Cannot represent `Option<Option<T>>` without boxing; still needs a separate type when JS/JSON specifically requires emitting `null` vs. omitting a key. |
| **C. First-Class Optional Record Fields (`field?: T`)** | Distinct from `field: T \| undefined`; omitted keys are not emitted in JS object literals (matching TS `exactOptionalPropertyTypes` and ReScript v10+). | Clean JS/TS interop for config/options objects (`RequestInit`, React props). | Adds record-type and pattern-matching rules (e.g., coercion between `field?: T` and `field: Option<T>`). |

### 4.3 JS Methods, `this`, Classes, Overloads & Exceptions

- **Methods & Constructors:**
  - *Dedicated `extern` member/type blocks* (e.g., `extern type Foo { new(...); fn bar(self, ...); prop x: T }`) vs. *free functions with receiver modifiers* (ReScript `@send`/`@new`/`@get`/`@set`). Type-scoped `extern type` blocks map cleanly to TS `interface`/`class` shapes and IDE/AI completion; free functions fit functional pipe-first styles.
- **Overloads & Variadics:**
  - *Distinct NORN names mapped to one JS symbol (`as "addEventListener"`)* vs. *type-level union/unboxed-enum parameters* (ReScript `@unwrap`/`@string`) vs. *explicit `...args: []T` rest parameter syntax*.
- **JS Exceptions to `Result`:**
  - *Explicit `throws` annotation on `extern` functions* (compiler auto-wraps calls in `try { Ok(...) } catch (e) { Err(JsError(e)) }` when called as `Result<T, JsError>`, zero overhead when not marked `throws`) vs. *manual boundary wrapper function* (`js.try_catch(() => ...)`). Auto-wrapping via `throws` makes fallibility visible in the FFI signature; manual wrappers keep `extern` codegen 1:1 with JS.

### 4.4 Mixing NORN into JS/TS Projects

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Direct `.js` + `.d.ts` Emission (Gleam-style, ReScript roadmap)** | Every NORN module emits a clean ESM `.js` file and a matching `.d.ts` file; `pub` items are directly importable from TS/React. | Zero wrapper files; seamless Vite/esbuild/Node/TS integration; fast builds. | Compiler must faithfully map all public NORN types (ADTs, opaque types, `Result`, records) to idiomatic TS declarations. |
| **B. Opt-in Export Boundary (`export` / `@ts_export`)** | Only explicitly marked declarations emit `.d.ts` entries or JS exports; internal NORN representations remain private. | Smaller `.d.ts` surface; prevents leaking internal layouts; allows stricter ABI checks at the JS/TS boundary (MoonBit-style). | Requires explicit annotation on public APIs consumed by TS. |

### 4.5 Web APIs & Standard Library Surface

| Option | Description | Pros | Cons |
| --- | --- | --- | --- |
| **A. Hand-Curated Stdlib Only** | Ship hand-written `extern` bindings for ES core + WinterCG (Fetch, Streams, Crypto, URL, Timers, Console) and a curated DOM subset. | Idiomatic NORN types (`Result`, `Option`, no `any`); fast compilation; zero generator maintenance. | Incomplete coverage of the 1,520 DOM interfaces and vast npm ecosystem; ongoing manual maintenance burden. |
| **B. Automated `.d.ts` / WebIDL Importer** | CLI tool generates NORN `extern` files directly from `.d.ts` (npm packages, `lib.dom.d.ts`) or WebIDL specs. | Instant access to npm and full Web APIs; stays current with standards. | Full `.d.ts` semantics (conditional types, mapped types, template literals, 238 overloads, multiple inheritance) are hard to lower cleanly without producing ugly or `unknown`-heavy bindings. |
| **C. Hybrid (Curated Core + Opt-in `.d.ts` Bindgen)** | Hand-curated, idiomatic NORN stdlib for ES + WinterCG; separate opt-in CLI tool (e.g., `norn bindgen`) that translates a practical subset of `.d.ts` into readable, editable NORN `extern` blocks (falling back to `unknown` for unsupported TS type-level machinery). | Idiomatic ergonomics and speed for 90% of code; practical escape hatch for npm/React/DOM without bloating the core compiler. | Two binding paths to document and maintain (though bindgen is decoupled from core compilation). |

---

## 5. Open Questions for Decision

1. **FFI Syntax Granularity:** Should NORN use Odin-style scoped `extern "module" { ... }` / `extern type Foo { ... }` blocks, ReScript-style per-declaration attributes, or Gleam-style companion `.mjs` files?
2. **Inline Raw JS:** Should NORN forbid raw JS strings in `.norn` files (Gleam's approach, requiring `.js`/`.mjs` files), or allow a tightly scoped escape hatch (like MoonBit's `extern "js"` or ReScript's `%raw`)?
3. **`null` vs. `undefined` Semantics:** Should NORN's `Option<T>` compile `None` as `undefined` only (with explicit `Null<T>`/`Nullable<T>` at FFI boundaries), or treat both `null` and `undefined` as `None` (`== null`)? And should records support distinct optional fields (`field?: T`)?
4. **JS Exception Bridging:** Should fallible `extern` functions declare a `throws` marker so the compiler emits `try/catch -> Result<T, JsError>` at the boundary, or should catching JS exceptions always be explicit via a stdlib helper?
5. **TS Declaration Generation Strategy:** Should `.d.ts` emission be automatic for all `pub` exports in every module, or opt-in via an explicit export boundary? How should opaque NORN/extern types be represented in `.d.ts` (branded nominal types vs. `unknown`)?
6. **Web API & npm Ecosystem Strategy:** Should NORN ship a curated ES + WinterCG stdlib only, build a `.d.ts` / WebIDL bindgen tool, or adopt a hybrid model?
