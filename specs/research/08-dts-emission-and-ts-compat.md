# 08 — TypeScript Declaration (.d.ts) Emission and Compatibility

> **Note:** Neutral research input compiled from reference implementations; no language or compiler decisions for NORN are made here.

---

## 1. Findings from References

### 1.1 Architecture Comparison Across Reference Compilers

| Reference | Emit Strategy | Typechecker Required? | Output Format | Module Resolution & Imports |
|---|---|---|---|---|
| **OXC** (`refs/compilers/oxc/crates/oxc_isolated_declarations/`) | Single-file AST-to-AST transform (`IsolatedDeclarations::build`) using fixed-point on-demand pruning (`lib.rs`, `scope.rs`) | No (syntactic/local inference only; `inferrer.rs`, `return_type.rs`) | `.d.ts` AST | Prunes unused imports via `ScopeTree` (`module.rs`); inserts `export {}` marker when needed (`lib.rs`) |
| **TypeScript-Go** (`refs/compilers/typescript-go/internal/transformers/declarations/`) | Full checker-backed declaration emit (`transform.go`) + `SymbolTrackerImpl` (`tracker.go`) + optional `--isolatedDeclarations` error pass | Yes (full `EmitResolver` + `nodebuilder` type serialization) | `.d.ts` / `.d.mts` | Full cross-file symbol accessibility diagnostics (`diagnostics.go`) + triple-slash supplemental refs (`supplementalreferences.go`) |
| **ReScript genType** (`refs/languages/rescript-compiler/compiler/gentype/`) | Reads compiled typed artifacts (`.cmt`/`.cmti`) and emits TS wrapper modules (`emit_js.ml`, `emit_type.ml`) | Yes (post-typecheck `.cmt` consumption, recursive cross-file type maps) | `.gen.tsx` / `.gen.ts` (re-exporting `.res.js` with `as any`) | Configurable `moduleResolution`: `Node` (no ext), `Node16` (`.js`), `Bundler` (`.tsx`/`.ts`) (`gentype_config.ml`, `module_extension.ml`) |
| **Gleam** (`refs/languages/gleam/compiler-core/src/javascript/typescript.rs`) | Walks typed module AST (`TypedModule`) directly; ignores function bodies completely | Yes (uses inferred `Type` / `TypeVar` from prior typecheck pass) | `.d.mts` (paired with `.mjs`) | Imports prelude as `import type * as _ from "../gleam.d.mts"`; other modules as `$mod` namespaces (`typescript.rs`) |

### 1.2 Isolated Declarations Mechanics (OXC & TypeScript-Go)

- **Core O(file) invariant:** Public exports carry enough syntactic type information that `.d.ts` emission requires zero cross-file type inference (`oxc_isolated_declarations/README.md`).
- **Enforced boundary rules (`oxc_isolated_declarations/src/diagnostics.rs`):**
  - Explicit return types on exported functions/methods/accessors (`TS9007`–`TS9009`), explicit parameter types (`TS9011`), explicit variable/property types when not trivially inferrable (`TS9010`, `TS9012`).
  - Disallowed non-local inference patterns: non-const arrays (`TS9017`), object/array spreads (`TS9015`, `TS9018`), shorthand properties (`TS9016`), destructured exports (`TS9019`), expando function property assignments (`TS9023`), default-export expressions without inferrable types (`TS9037`), and inferred return types referencing local private names (`TS9039`, `return_type.rs`).
- **On-demand dependency closure (`oxc_isolated_declarations/src/lib.rs`, `scope.rs`):**
  - OXC transforms exported statements first, collects referenced value/type identifiers in `ScopeTree`, then iterates to a fixed point to include only unexported local declarations transitively referenced by exports, finally stripping unused import specifiers (`module.rs`).
  - `ScopeTree` pools recycled `HashMap` allocations in `free_scopes` to avoid per-scope heap churn (`scope.rs`).
- **Contrast with full checker emit (`typescript-go/internal/transformers/declarations/`):**
  - Without isolated declarations, `DeclarationTransformer` must serialize arbitrary inferred types via `nodebuilder`, triggering a large matrix of failure modes tracked in `tracker.go` and `diagnostics.go`: cyclic structures, inaccessible `this` or `unique symbol`, non-portable transitive imports, non-local module augmentations, and serialization truncation errors.

### 1.3 Type-to-TypeScript Mapping Patterns

| Construct | Gleam (`typescript.rs` + `.snap`) | ReScript genType (`emit_type.ml`, `translate_type_declarations.ml`, `tests/gentype_tests/`) |
|---|---|---|
| **Primitives** | `Int`/`Float` -> `number`, `Bool` -> `boolean`, `String` -> `string`, `Nil` -> `undefined`; `List`/`Result`/`BitArray` -> `_.List<T>`, `_.Result<T, E>`, `_.BitArray` | `int`/`float` -> `number`, `bool` -> `boolean`, `string` -> `string`; `option<T>` -> `(undefined \| T)`; `Nullable` -> `(null \| undefined \| T)`; `Array` -> `T[]` / `ReadonlyArray<T>` (`TestImmutableArray.gen.tsx`) |
| **Records / Structs** | Emitted as `class Variant extends _.CustomType` + helper functions (`Type$Variant`, `Type$Variant$field`, `Type$Variant$0`) (`custom_types__long_name_variant_mixed_labels_typescript.snap`) | Plain object types `{ readonly x: number; readonly y?: string }` with `readonly` on immutable fields and `?` on optional fields (`Records.gen.tsx`); optional `export interface IFoo` mode (`emit_type.ml`) |
| **ADTs / Tagged Unions** | Union of variant classes: `export type Wibble$<I, J, K> = Wobble<I, K> \| Woo<J>;` plus overloaded type-guard functions `Wibble$isWobble` (`typescript_is_variant_function_has_overload_for_values_with_known_type.snap`) | String literal unions for tag-only variants (`"A" \| "B"`), discriminated object unions with `TAG` + `_0`/`_1` or inline record fields (`VariantsWithPayload.gen.tsx`, `Variants.gen.tsx`) |
| **Unboxed / Single-Field** | Not unboxed (still wrapped in `CustomType` class) | Unboxed single-field records/variants erase to the underlying TS type (`Unboxed.gen.tsx`: `export type v1 = number;`) |
| **Opaque Types** | Non-exported `declare class` + exported type alias `export type Animal$ = Cat \| Dog;` (`custom_types__opaque_types_typescript.snap`) | `export abstract class Foo<T> { protected opaque!: T };` — uses `protected` field so TS treats it nominally and preserves generic variance (`emit_type.ml`, `Opaque.gen.tsx`) |
| **Generics** | Synthetic base-26 names (`A`..`Z`, `AA`..) from internal `TypeVar` IDs (`id_to_type_var`); single-use generics collapse to `any` (`GenericPrinting::FromUsage`) | Preserves source type parameter names on type declarations (`payload<a>`), synthetic `T1` on inferred function exports (`Records.gen.tsx`, `TypeParams1.gen.tsx`) |
| **Doc Comments -> JSDoc** | Not emitted (`typescript.rs` ignores docstrings) | Preserved on exports, types, and record fields via `Doc_string.render` (`emit_type.ml`, `Docstrings.gen.tsx`) |
| **Private Types in Public API** | Emits private types as non-exported `declare class` / `type` in the same `.d.mts` (`type_alias__private_type_in_opaque_type.snap`) | Emits private types referenced by exported functions (or re-exports shims), while omitting unreferenced `@letPrivate` items (`LetPrivate.gen.tsx`, `Docstrings.gen.tsx`) |

---

## 2. AI-First, Explicitness & Performance Signals

- **Explicit public signatures unlock O(file) parallel `.d.ts` emission:** Both OXC (`oxc_isolated_declarations`) and TypeScript 5.5+ prove that requiring explicit annotations on exported items eliminates cross-file type inference from declaration generation. For a compiler written in Odin, this means `.d.ts` emission can run in parallel per module directly from the parsed/locally-checked AST with linear memory usage.
- **Explicit public boundaries double as AI context compression:** When every public function, constant, and type has an explicit signature, both human/AI readers and the `.d.ts` emitter can understand a module's contract without inspecting function bodies (mirroring Gleam's observation in `typescript.rs` lines 7–10).
- **Zero-wrapper `.d.ts` vs. runtime wrapper `.gen.tsx`:** ReScript's `.gen.tsx` files re-export compiled JS with `as any` casts (`Docstrings.gen.tsx`), adding an extra file layer and bundler indirection. Emitting direct `.d.ts` (or `.d.mts`) alongside `.js`/`.mjs` (like OXC, TS-Go, and Gleam) avoids wrapper modules and keeps runtime and types aligned 1:1.
- **Idiomatic TS types maximize downstream AI & IDE utility:** ReScript's discriminated object unions (`{ TAG: "Ok"; _0: a } | { TAG: "Error"; _0: b }`) and `readonly` object records work seamlessly with TS control-flow narrowing (`switch (x.tag)`), autocomplete, and `tsc --strict` without requiring consumers to call generated accessor functions.
- **JSDoc preservation is high-leverage for AI consumers:** Carrying doc comments from source into `.d.ts` (as ReScript does in `Docstrings.gen.tsx` and OXC does via `transform_jsdoc` in `lib.rs`) surfaces API contracts directly in TS hover info and LLM context windows.

---

## 3. Traps & Anti-Patterns to Avoid

1. **Synthetic generic names leaking into public `.d.ts`:** Gleam's `id_to_type_var` (`typescript.rs`) emits `map<S, T, V>` instead of source parameter names (`generics__result_typescript.snap`). Unstable internal IDs create noisy diffs and unreadable hover signatures.
2. **Collapsing single-use generics to `any`:** Gleam's `GenericPrinting::FromUsage` turns `fn(a) -> String` into `(x: any) => string` (`typescript.rs`), which weakens `tsc --strict` / `@typescript-eslint/no-explicit-any` hygiene (`unknown` is safer in contravariant/unused positions).
3. **Name mangling leaking into public TS APIs:** Gleam appends `$` to every custom type (`Animal$`, `Wibble$`) and emits verbose `$`-delimited helper functions (`Type$Variant$field`) alongside `/** @deprecated */` class members (`custom_types__long_name_variant_mixed_labels_typescript.snap`). This feels foreign to TypeScript library consumers.
4. **Leaky "opaque" types:** Gleam's `declare class Cat extends _.CustomType { goes_outside: boolean }` exposes public fields on non-exported classes (`custom_types__opaque_types_typescript.snap`); in TypeScript's structural type system, any object with `{ goes_outside: boolean }` may still match unless a `private`/`protected` member or `unique symbol` brand is present.
5. **Runtime/type representation drift:** ReScript's `as any` casts in `.gen.tsx` (`emit_type.ml`) suppress TypeScript verification between the emitted JS and emitted types. Without compiler-enforced alignment or `tsc --strict` validation tests, `.d.ts` can silently drift from emitted JS.
6. **Hardcoding a single TS `moduleResolution` extension:** Gleam hardcodes `.d.mts` import specifiers (`typescript.rs` lines 351–360), which breaks under TS configs that forbid `.d.mts` extensions or use `moduleResolution: "node"`. ReScript's explicit `Node` / `Node16` / `Bundler` handling (`gentype_config.ml`, `module_extension.ml`) avoids this trap.
7. **Forgetting the `export {}` module marker:** In TypeScript, a `.d.ts` file with no top-level `import` or `export` is treated as a global ambient script, polluting the global scope. Both OXC (`need_empty_export_marker` in `lib.rs`) and Gleam (`typescript.rs` line 213) explicitly emit `export {};` for empty modules.
8. **Silent exposure or errors on module-private types:** In full TS declaration emit, referencing a non-exported type causes hard errors (`TS4023`/`TS4058` in `typescript-go/internal/transformers/declarations/diagnostics.go`). Conversely, blindly emitting private internals into `.d.ts` can leak implementation details.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 Declaration Emission Architecture

| Option | Description | Pros | Cons |
|---|---|---|---|
| **A. Isolated Declarations (Single-File O(file))** | Require explicit type annotations on all public exports (functions, consts, types); emit `.d.ts` per file directly from AST + local resolution. | Parallelizable per file; fastest build times; zero cross-file serialization failures; enforces explicit public APIs. | Users must annotate exported function return types and non-literal exported constants. |
| **B. Post-Typecheck Emission (Typed AST)** | Run full typechecker first, then emit `.d.ts` from resolved types (like Gleam / ReScript). | Allows omitting annotations on exported bindings if desired. | Couples `.d.ts` emission to full typechecking; risks unstable inferred types and cross-file dependency cascades. |
| **C. Hybrid (Isolated Surface + Checked Verification)** | Require explicit public signatures by language design (enabling O(file) `.d.ts` emit), while the typechecker validates bodies against those signatures. | Combines O(file) `.d.ts` speed and clean diffs with full soundness checks. | Slight strictness at module boundaries (no unannotated public exports). |

### 4.2 Mapping ADTs / Tagged Unions to TypeScript

| Option | Emitted TS Shape | Pros | Cons |
|---|---|---|---|
| **A. Discriminated Object Unions** | `type Shape = { readonly tag: "Circle"; readonly radius: number } \| { readonly tag: "Point" }` (or string literal for unit variants) | Idiomatic TS; native `switch (s.tag)` narrowing; JSON-friendly; zero runtime class overhead. | Requires tag property convention (`tag` / `kind` / `_tag`) to match JS runtime layout. |
| **B. Class-per-Variant Union (Gleam-style)** | `class Circle { readonly radius: number }` + `type Shape = Circle \| Point` | Supports `instanceof` checks; nominal-ish if private fields exist. | Verbose `.d.ts`; poor interop with plain JS object literals; constructor/type name collisions. |
| **C. Hybrid (Literal for Tag-Only, Tagged Object for Payloads)** | `"None" \| { readonly tag: "Some"; readonly value: T }` (like ReScript `VariantsWithPayload.gen.tsx`) | Compact for enum-like ADTs; ergonomic narrowing via `typeof x === "string"` or `x.tag`. | Slightly less uniform than always-object unions when mixing unit and payload variants. |

### 4.3 `Option<T>` and `Result<T, E>` Representation

| Option | `Option<T>` | `Result<T, E>` | Trade-offs |
|---|---|---|---|
| **A. Idiomatic TS Native** | `T \| undefined` (or `T \| null`) | `{ readonly ok: true; readonly value: T } \| { readonly ok: false; readonly error: E }` | Zero-friction TS consumption; note nested `Option<Option<T>>` collapses if unboxed to `T \| undefined`. |
| **B. Tagged Union ADT** | `{ readonly tag: "Some"; readonly value: T } \| { readonly tag: "None" }` | `{ readonly tag: "Ok"; readonly value: T } \| { readonly tag: "Err"; readonly error: E }` | Preserves `Option<Option<T>>` distinction and matches general ADT rules; slightly more verbose for TS callers. |
| **C. Runtime Helper / Prelude Type** | `import type { Option } from "norn/runtime"` | `import type { Result } from "norn/runtime"` | Keeps per-file `.d.ts` concise; introduces a runtime/types package dependency for consumers. |

### 4.4 Nominal, Distinct, Opaque, and Numeric Subtypes

| NORN Concept | Option 1: Structural Erasure | Option 2: `unique symbol` Brand | Option 3: `abstract class` + `protected` (ReScript-style) |
|---|---|---|---|
| **`distinct` / Branded Type** (e.g. `UserId = distinct string`) | `type UserId = string` (loses distinction in TS) | `declare const UserIdBrand: unique symbol; export type UserId = string & { readonly [UserIdBrand]: true };` | N/A (cannot intersect primitive cleanly with `abstract class` without `as` friction) |
| **Opaque Type** | `export type Handle = unknown` (loses nominal identity between two opaque types) | `declare const HandleBrand: unique symbol; export type Handle<T> = { readonly [HandleBrand]: T };` | `export abstract class Handle<T> { protected opaque!: T; }` (nominal, zero runtime cost in `.d.ts`, handles variance) |
| **Numeric Subtypes** (`i32`, `u32`, `f64`) | All map to `number` (`i64`/`u64` -> `bigint`) | Branded `number & { readonly [I32Brand]: true }` | N/A — branding `i32` breaks ergonomics for TS callers passing plain numeric literals (`42`) |

### 4.5 Module-Private Types Referenced in Public Signatures

| Option | Behavior | Pros | Cons |
|---|---|---|---|
| **A. Compile Error (Strict Visibility)** | Forbid private types in public signatures (unless wrapped in an opaque type). | Cleanest public API; prevents accidental leakage; aligns with Rust/isolated-declarations discipline. | Requires users to mark helper types `pub` or `opaque`. |
| **B. Local Non-Exported Emit (OXC / Gleam-style)** | Emit referenced private types as non-exported `type`/`interface` declarations in the `.d.ts`. | Ergonomic for internal helper types; valid TS `.d.ts`. | Leaks private structure into `.d.ts`; TS consumers cannot name the type explicitly without `ReturnType<...>`. |
| **C. Auto-Opaque Projection** | Emit unexported types referenced via opaque handles as branded/abstract opaque stubs. | Hides representation while keeping signatures valid. | Only sound when consumers never construct or inspect fields of the private type. |

### 4.6 Compatibility Verification & Bundler Interop

- **Import specifiers in `.d.ts`:** Supporting `Node16`/`NodeNext` (explicit `.js`/`.mjs` extensions) vs. `Bundler`/extensionless imports is a major real-world compatibility axis (as seen in ReScript's `module_extension.ml`). Note that in TypeScript `Node16`/`NodeNext`, relative imports in `.d.ts` use `.js` (not `.d.ts`), whereas `.d.mts` uses `.mjs` (or `.d.mts` only with `allowImportingTsExtensions`).
- **Automated `tsc --strict` verification:** Following OXC (`AGENTS.md`) and ReScript (`tests/gentype_tests/typescript-react-example/tsconfig.json`), NORN's test suite can validate emitted `.d.ts` against `tsc --noEmit --strict --exactOptionalPropertyTypes` across both `moduleResolution: "NodeNext"` and `"Bundler"` configs.

---

## 5. Open Questions for Decision

1. **Isolated Declarations as a Language Rule:** Should NORN require explicit type annotations on all exported functions, constants, and public fields so `.d.ts` generation is strictly O(file) without cross-file inference?
2. **ADT & `Option`/`Result` TS Shape:** Should ADTs emit as discriminated object unions (and if so, what tag field name: `tag`, `kind`, `_tag`?), and should `Option<T>` erase to `T | undefined` or stay a tagged union?
3. **Distinct & Opaque Type Encoding:** Should NORN use `unique symbol` intersections (`string & { readonly [brand]: true }`), ReScript-style `abstract class` with `protected` phantom fields, or distinct encodings for value-wrapping `distinct` types vs. fully `opaque` types?
4. **Numeric Subtypes in `.d.ts`:** Should `i32`/`u32`/`f64` erase cleanly to TS `number` (and `i64`/`u64` to `bigint`) for maximum TS caller ergonomics, or offer optional branded numeric types?
5. **Private Types in Public APIs:** Should referencing a module-private type in an exported signature be a compile error (strict visibility), or should the emitter include a non-exported declaration in the `.d.ts`?
6. **Immutability & Readonly Emission:** Should immutable struct fields and arrays emit `readonly` / `ReadonlyArray<T>` by default in `.d.ts` (matching ReScript's `Records.gen.tsx`), and how should `exactOptionalPropertyTypes` be handled for optional fields (`x?: T` vs `x?: T | undefined`)?
7. **Output Extension & Module Resolution Default:** Should NORN emit `.js` + `.d.ts` with `.js` relative import specifiers (compatible with both `NodeNext` and `Bundler`), or make import extension style configurable?
8. **JSDoc & Deprecation Mapping:** Which doc comment tags (e.g., `@param`, `@returns`, `@deprecated`, `@internal`) should NORN translate 1:1 into emitted `.d.ts` JSDoc?
