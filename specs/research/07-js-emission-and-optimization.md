# 07 — JavaScript Emission and Optimization

> Neutral reference research for NORN. Documents patterns, trade-offs, and open questions across reference compilers without selecting a design.

## 1. Findings from References

### 1.1 Lowering High-Level Constructs to V8-Friendly JS

| Construct | Gleam (`refs/languages/gleam/compiler-core/src/javascript*`) | ReScript (`refs/languages/rescript-compiler/tests/gentype_tests/typescript-react-example/src/`) | Svelte & Solid (`refs/compilers/svelte/...`, `refs/compilers/solid/...`) |
| --- | --- | --- | --- |
| **Records / Structs** | ES6 `class Foo extends $CustomType` assigning fields in fixed order inside `constructor(...)` (`tests/snapshots/...custom_type_with_named_fields.snap`). | Plain object literals `{ x: x, y: y, z: undefined }` in fixed field order (`Records.res.js`). | Plain JS objects/arrays; static templates hoisted to module top level (`dom/template.js`, `transform-client.js`). |
| **Record Updates** | Explicit constructor call copying unchanged fields: `new Cat("Sid", cat.cuteness)` (`...custom_type_with_named_fields.snap`). | Explicit object literal copying all fields: `{ v: payload.v + 1 \| 0, w: payload.w }` (`Records.res.js`), avoiding `{ ...spread }`. | N/A (imperative mutation or fine-grained signals). |
| **Enums / Variants** | One subclass of `$CustomType` per variant; nullary variants pre-allocate a singleton `const Result$Error$const = new Error()` and match via `instanceof` (`...mixed_singleton_and_non_singleton.snap`). | Nullary variants emit string literals (`"A"`, `"sunday"`); payload variants emit `{ TAG: "B", _0: ... }`; polymorphic variants emit strings or `{ NAME: "c", VAL: payload }` (`Variants.res.js`, `VariantsWithPayload.res.js`). | N/A. |
| **Option / Unboxed** | `Ok` / `Error` classes imported from `gleam.mjs` (`javascript.rs`). | `option<T>` unboxes `Some(x)` -> `x` and `None` -> `undefined` (`Records.res.js`), falling back to `Primitive_option.some(...)` only for nested/polymorphic options (`Hooks.res.js`). `@unboxed` single-field records/variants erase completely; disjoint untagged unions dispatch via `Array.isArray` / `typeof` (`Unboxed.res.js`). | N/A. |
| **Pattern Matching** | Exhaustive decision-tree compiler lowers `case` to nested `if / else if / else` chains (`javascript/decision.rs`), merging identical fallbacks (`CaseBody::IfElse`) and scoping guard bindings in blocks to avoid outer leaks. | Mixed nullary/payload variants branch on `typeof x !== "object"` first, then `switch (x.TAG)` for multi-payload variants or `if / else if` for small sets (`VariantsWithPayload.res.js`, `Variants.res.js`). | N/A. |
| **Tail Recursion & Closures** | Direct self-tail-calls lower to `while (true)` with parameter reassignment (`...recursion__tco.snap`). When a parameter is captured by a closure, emits `loop$x` and rebinds `let x = loop$x;` each iteration (`...tco_captured_argument_uses_loop_variable.snap`). | Standard JS functions; 32-bit int arithmetic uses `\| 0` (`Records.res.js`). | Solid batches multiple dynamic DOM bindings into one effect with a shared `_p$` previous-value object, omitting the object when only one binding exists (`dom/template.js`). |

### 1.2 Runtime Footprint & Tree-Shaking

- **On-demand named ESM imports:** Gleam's `UsageTracker` (`refs/languages/gleam/compiler-core/src/javascript.rs`) tracks every prelude symbol actually used (`Ok`, `Error`, `CustomType`, `isEqual`, `divideInt`, `toList`, etc.) and imports only those from `gleam.mjs`. Solid's `registerImportMethod` (`refs/compilers/solid/packages/babel-plugin-jsx-dom-expressions/src/shared/utils.js`) injects named ESM imports only for referenced runtime helpers.
- **Static namespace ESM import:** Svelte emits `import * as $ from 'svelte/internal/client'` (`refs/compilers/svelte/packages/svelte/src/compiler/phases/3-transform/client/transform-client.js`), relying on static property access (`$.from_html`, `$.get`) so bundlers tree-shake unused helpers.
- **Zero-runtime plain-JS modules:** ReScript modules that only use records, variants, strings, and numbers emit zero runtime imports (`Variants.res.js`, `VariantsWithPayload.res.js`, `Unboxed.res.js`, `InlineConstants.res.js`) and append `/* No side effect */`.
- **Purity annotations:** Gleam prefixes module-level constant allocations (`new Cat(...)`, `toBitArray(...)`, `listPrepend(...)`) with `/* @__PURE__ */` (`refs/languages/gleam/compiler-core/src/javascript/expression.rs:2899,2965,2974`). Solid prefixes hoisted DOM template calls with `/*#__PURE__*/` (`refs/compilers/solid/packages/babel-plugin-jsx-dom-expressions/src/dom/template.js`). Oxc preserves `/* @__PURE__ */` and `/* #__NO_SIDE_EFFECTS__ */` in codegen (`refs/compilers/oxc/crates/oxc_codegen/src/comment.rs`, `options.rs`).

### 1.3 Compiler Optimizations vs. Engine/Bundler Responsibilities

- **Separated DCE vs. full minification:** Oxc splits `Compressor::dead_code_elimination` (`CompressionMode::TreeShakeOnly`) from `Compressor::build` (`CompressionMode::Full`) (`refs/compilers/oxc/crates/oxc_minifier/src/compressor.rs`, `options.rs`). Tree-shaking disables size-golfing transforms (`join_vars`, `sequences`, `convert_const_to_let`).
- **Incremental fixed-point peephole passes:** Oxc runs peephole passes (`fold_constants`, `remove_dead_code`, `remove_unused_declaration`, `minimize_conditions`, `minimize_if_statement`, `minimize_switch_statements`, `inline_function`, `inline_object`) in a fixed-point loop capped at 10 iterations (`peephole/mod.rs`, `compressor.rs`). Instead of rebuilding scoping each pass, `PassChanges` prunes removed references and declarations incrementally (`compression_pass.rs`).
- **Semantic assumptions:** `CompilerAssumptions` (`refs/compilers/oxc/crates/oxc_transformer/src/compiler_assumptions.rs`) highlights JS's defensive-emission tax (`pure_getters`, `set_public_class_fields`, `no_document_all`, `object_rest_no_symbols`). A statically typed source language knows these invariants up front without user-configured unsafe flags.

### 1.4 Source Maps & Emitter Performance

- **Pretty-printer cursor observers (Gleam):** `SourceMapCursorPositionObserver` (`refs/languages/gleam/compiler-core/src/javascript.rs`) hooks into the `pretty_arena` document printer to emit 1:1 mappings from `.gleam` to `.mjs` alongside `//# sourceMappingURL=...` (`...sourcemaps__sourcemap_with_tail_recursive_functions.snap`).
- **AST printer delegation (Svelte):** `transform_component` and `transform_module` (`refs/compilers/svelte/packages/svelte/src/compiler/phases/3-transform/index.js`) print ESTree via `esrap`, embedding `sourceMapContent` and merging preprocessor maps (`merge_with_preprocessor_map`).
- **Direct buffer + SWAR sourcemap builder (Oxc):** `oxc_codegen` writes directly into a `CodeBuffer` using cache-line-aligned lookup tables (`Align128<[bool; 256]>` in `oxc_codegen/src/lib.rs`). `SourcemapBuilder` (`oxc_codegen/src/sourcemap_builder.rs`) scans lines with 8-byte SWAR (`u64`), skips UTF-16 column tables on ASCII-only lines, caches sequential line lookups, and records `names` entries only when an identifier was renamed.

## 2. AI-First, Explicitness & Performance Signals

- **Predictable 1:1 structural lowering:** Both Gleam and ReScript produce human- and AI-readable JS where source declarations, field names, and control flow map directly to output JS without opaque helper wrappers or runtime reflection.
- **V8 hidden-class stability:** Initializing all struct/record fields in a single fixed order (ReScript object literals or Gleam constructors) and lowering record updates to explicit field copies avoids polymorphic/megamorphic shapes caused by `{ ...spread }` or conditional property addition.
- **Explicit purity boundaries:** Emitting `/* @__PURE__ */` on compiler-known pure top-level initializers (enum singletons, constant records, frozen tables) lets downstream bundlers (Rolldown, esbuild, Vite) tree-shake dead exports reliably without NORN needing a whole-program bundler.
- **Odin compiler performance fit:** Oxc's direct byte-buffer emission, ASCII fast-path SWAR line tables, and flat arena/index-vec layouts translate directly to Odin's low-overhead memory model—avoiding intermediate JS AST construction when lowering directly from NORN's typed IR/AST.

## 3. Traps & Anti-Patterns to Avoid

- **Closure capture bug in TCO loops:** Mutating loop parameters in `while (true)` breaks closures created inside the loop body unless captured parameters are copied to a fresh block-scoped `let` per iteration (handled explicitly in Gleam's `tco_captured_argument_uses_loop_variable.snap`).
- **Unboxed `Option` nesting hazard:** Erasing `Some(x)` -> `x` and `None` -> `undefined` fails for `Option<Option<T>>` or generic `T` instantiated with `Option<U>` (where `Some(None)` collides with `None`), requiring either boxing wrappers (`Primitive_option.some` in ReScript `Hooks.res.js`) or a uniform tagged representation.
- **Object spread for record updates:** Emitting `{ ...rec, field: val }` copies own enumerable properties dynamically, triggers getters/symbol checks unless assumed away (`object_rest_no_symbols` in Oxc), and can degrade hidden-class consistency compared to explicit field enumeration.
- **Heavy mandatory prelude:** Requiring a runtime base class (`$CustomType`), structural equality (`isEqual`), or custom linked-list classes for ordinary JS data structures increases cold-start payload and complicates JS/TS interop (JS callers must instantiate classes or import helpers instead of passing plain objects).
- **Redundant micro-minification in the language compiler:** Implementing JS-level syntax golfing (`sequences`, `join_vars`, identifier mangling, `void 0`) in NORN's emitter hurts readability and debugging while duplicating work already done by Oxc/esbuild/Rolldown.
- **Synthesized-span sourcemap corruption:** Dropping or reusing dummy spans during lowering breaks debugger stepping and stack traces; source spans must be threaded through desugaring passes (e.g., Gleam's TCO sourcemap snapshot preserves mapping onto `while (true)` and parameter reassignments).

## 4. Design Options & Trade-offs for NORN

### 4.1 Record / Struct Representation

| Option | Emitted JS Shape | Pros | Cons |
| --- | --- | --- | --- |
| **A. Plain Object Literals (ReScript-style)** | `{ x: a, y: b }` (fixed key order; explicit field copy on update) | Zero runtime; zero-friction JS/TS interop; V8 monomorphic hidden classes when key order is fixed; JSON-serializable. | No `instanceof` nominal check; structural equality requires generated/helper comparison. |
| **B. ES6 Classes (Gleam-style)** | `class Point { constructor(x, y) { this.x = x; this.y = y; } }` | Nominal `instanceof` checks; shared prototype methods; guaranteed V8 hidden class per class. | Allocation syntax (`new`) leaks into JS interop; class boilerplate per type; harder to pass plain object literals from TS/JS. |

### 4.2 Enum / Tagged Union & `Option` / `Result` Representation

| Option | Emitted JS Shape | Pros | Cons |
| --- | --- | --- | --- |
| **A. String-Tagged Plain Objects + Unboxed Nullary (ReScript-style)** | `"None"` or `{ tag: "Some", value: x }` (or `{ TAG: ..., _0: ... }`) | Zero runtime; idiomatic TS discriminated unions; fast `switch (x.tag)` in V8; readable in DevTools. | Nullary vs. payload requires `typeof x === "string"` (or uniform `{ tag }` object to keep one hidden-class family). |
| **B. Uniform Tagged Objects** | `{ tag: "None" }` / `{ tag: "Some", value: x }` (nullary singletons frozen/hoisted with `/* @__PURE__ */`) | Single dispatch `switch (x.tag)` without `typeof` guard; clean TS discriminated union; `/* @__PURE__ */` singletons avoid repeated allocation. | Slight memory overhead vs. bare strings/numbers for pure C-like enums. |
| **C. Class Hierarchy (Gleam-style)** | `class Ok extends $CustomType`, `x instanceof Ok` | Nominal runtime identity; uniform prototype hooks (`toString`, equality). | Requires runtime base class; non-idiomatic TS interop; `instanceof` fails across realms. |
| **D. Unboxed `Option<T>` (`T \| undefined`)** | `Some(x)` -> `x`, `None` -> `undefined` (boxed only if nested/generic) | Zero allocation for non-nested optionals; natural JS/TS optional interop. | Generic/nested `Option<Option<T>>` requires runtime boxing/unboxing (`Primitive_option.some`), adding semantic surprise. |

### 4.3 Pattern Matching Lowering

| Option | Emitted JS | Pros | Cons |
| --- | --- | --- | --- |
| **A. Decision Tree -> `if / else if` (Gleam-style)** | Nested `if (...) { ... } else { ... }` | Uniform handling of guards, nested destructuring, ranges, and multi-subject matches; minimal codegen complexity. | Deep chains for large flat enums miss V8's `switch` jump-table optimization. |
| **B. Hybrid `switch` + `if` (ReScript-style)** | `switch (x.tag)` for flat enum/literal switches; `if / else` for guards & nested tests | Cleanest, most idiomatic JS; fast V8 jump tables on dense/string tags. | Slightly more codegen branching logic (deciding when a decision node is switch-eligible). |

### 4.4 Compiler Optimization Scope

| Option | NORN Compiler Does | Delegated to Bundler / JS Engine | Trade-offs |
| --- | --- | --- | --- |
| **A. Minimal Semantic Lowering** | Exhaustive match compilation, explicit record updates, `/* @__PURE__ */` annotations, self-TCO `while (true)`. | All DCE, constant folding, inlining, minification. | Fastest compile time, simplest compiler, maximally predictable output; may emit dead branches from comptime/generic checks. |
| **B. Targeted Semantic Passes** | Option A + constant folding, unreachable/dead-branch elimination, unused local/import pruning, single-field newtype erasure. | Cross-module tree-shaking, mangling, syntax minification (`join_vars`, `sequences`), JIT inlining. | Cleaner, smaller unbundled JS; leverages type info bundlers lack; moderate complexity without duplicating Oxc/esbuild. |

### 4.5 JS Codegen & Source Map Architecture

| Option | Mechanism | Pros | Cons |
| --- | --- | --- | --- |
| **A. Direct Buffer Emission (Oxc/esbuild-style)** | Emit formatted JS directly into a byte buffer from NORN's typed IR/AST, recording source spans into a SWAR-backed VLQ `SourcemapBuilder`. | Maximum speed and lowest memory usage in Odin; zero intermediate JS AST allocations. | Formatting/precedence and hoisting (e.g., top-level pure singletons or imports) must be managed explicitly via small side buffers. |
| **B. Lightweight JS AST + Printer (Svelte-style)** | Lower NORN IR to a JS AST, run JS-level cleanup passes, then print with sourcemap tracking. | Easier to run JS-level peephole passes and hoist declarations cleanly. | Extra AST allocations and traversal overhead per compilation unit. |

## 5. Open Questions for Decision

1. **Struct & enum representation:** Should NORN emit plain JS objects + string-tagged discriminated unions for zero-runtime TS interop, or class-based types for nominal `instanceof` checks—and should C-like (all-nullary) enums lower to bare string/number literals while mixed enums use uniform `{ tag }` objects?
2. **`Option` / `Result` runtime model:** Should `Option<T>` stay explicitly tagged (uniform, zero nesting surprises) or unbox to `T | undefined` (zero allocation, ergonomic JS interop, but requires boxing rules for `Option<Option<T>>` and generic `T`)?
3. **Runtime footprint budget:** Should NORN target strictly zero runtime imports for core language features (like ReScript's plain modules), or allow a tiny tree-shakeable ESM helper module (e.g., for structural equality, checked integer ops, or panic formatting)?
4. **Tail-call optimization:** Should NORN guarantee direct self-tail-call elimination (`while (true)` with closure-capture safety) as part of language semantics, or treat loops as explicit syntax and leave recursion unoptimized?
5. **Optimization boundary:** Which semantic optimizations belong in NORN's compiler (e.g., constant folding, dead-branch elimination, newtype erasure) vs. relying on downstream bundlers/minifiers (Oxc, Rolldown, esbuild)?
6. **Codegen architecture & sourcemaps:** Should the Odin emitter write directly to a `CodeBuffer` + VLQ sourcemap builder (Oxc-style) for peak speed, and should sourcemaps be emitted on-demand or by default?
