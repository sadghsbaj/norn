# 03 — ADTs, Nullability, Error Handling, and Pattern Matching

> **Note:** Neutral research input for NORN's design discussions. No design decisions have been made.

## 1. Findings from References

### 1.1 Algebraic Data Types (ADTs) & Tagged Unions

| Language | Construct | Payload Forms | Discriminator / Nullability | Reference |
| --- | --- | --- | --- | --- |
| **Rust** | `enum` | Unit, tuple `V(T, U)`, struct `V { a: T }` | Logical `isize` (or `#[repr(u8)]`), compiler-optimized layout; empty `enum {}` is uninhabited (`!`) | `refs/languages/rust/src/items/enumerations.md` |
| **Swift** | `enum` | Case with associated values `case upc(Int, Int, Int, Int)` or raw values | Distinct nominal type; shorthand `.caseName` when type is known | `refs/languages/swift/TSPL.docc/LanguageGuide/Enumerations.md` |
| **Zig** | `union(enum)` | Single typed field per variant; optional explicit enum tag | Coerces to tag enum; supports methods and anonymous literals | `refs/languages/zig/doc/langref.html.in` (Tagged union) |
| **Odin** | `union` | Set of distinct member types (type-switched, not named constructors) | Implicitly includes `nil` unless `#no_nil`; `#shared_nil` normalizes variant zero/nil values to `nil` | `refs/languages/odin/content/docs/overview.md` (Unions) |
| **ReScript** | `type t = A \| B(...)` | Unit, positional `B(t, u)`, inline record `B({a: t})`, spread `...other` | Configurable `@tag("kind")`, `@as(...)`, and `@unboxed` (for non-overlapping runtime types) | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/variant.mdx` |
| **MoonBit** | `enum` | Unit, positional, labelled constructor arguments | Supports `#non_exhaustive` for library evolution (matched with `Type::..`) | `refs/languages/moonbit/next/language/fundamentals.md` (Enum) |
| **Gleam** | Custom types | Unit or positional/labelled constructors | Compiles to JS classes (`instanceof`) with singleton constants for fieldless variants | `refs/languages/gleam/compiler-core/src/javascript.rs` |

- **Inline records vs. nested records:** ReScript explicitly distinguishes `Id({name, password})` (flat JS object `{ TAG: "Id", name, password }`) from `Id(u)` (nested `{ TAG: "Id", _0: { name, password } }`), noting the flat form is faster and cleaner (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/variant.mdx`).
- **TS discriminated union alignment:** ReScript's `@tag` + `@as` maps directly to TypeScript discriminated unions and string/numeric literal unions, whereas Gleam emits JS classes and `.d.ts` class/type declarations (`refs/languages/gleam/compiler-core/src/javascript/typescript.rs`).

### 1.2 Nullability Models & JS `null` / `undefined`

- **ADT `Option<T>`:** Rust (`Option<T>`), MoonBit (`Option[T]`, abbreviated `T?`), and ReScript (`type option<'a> = None | Some('a)`) treat absence as a standard sum type (`refs/languages/moonbit/next/language/fundamentals.md`, `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/null-undefined-option.mdx`).
- **First-class optional `?T` / `T?`:**
  - **Zig** uses `?T` with `null` and `orelse` (unwrapping or diverging, e.g. `orelse return null`), plus `if (opt) |val|` narrowing. Optional pointers use `0` as the sentinel with zero overhead (`refs/languages/zig/doc/langref.html.in`, Optionals).
  - **Swift** uses `T?` with optional chaining (`a?.b?.c`), nil-coalescing, `if let`, and `guard let` (`refs/languages/swift/TSPL.docc/LanguageGuide/OptionalChaining.md`, `ControlFlow.md`).
  - **C#** splits nullability between `Nullable<T>` (`T?` value types, `HasValue`/`Value`, `int??` forbidden, §8.3.12) and nullable reference types (`T?` vs. `T`, §8.9). For reference types, `R` and `R?` share the same runtime type (`identity conversion`, §8.9.1); safety relies on warning-only static null-state flow analysis (*not null* / *maybe null* / *maybe default*, §8.9.5) plus a compile-time null-forgiving operator `expr!` (§12.8.9) (`refs/languages/csharp/standard/types.md`, `expressions.md`).
- **Multiple return values instead of `Option`:** Odin defines `Maybe(T)` (a union of `T` and `nil`), but its `core` library rarely uses it, preferring `(T, bool)` with `or_else` (`refs/languages/odin/content/docs/overview.md`, `Maybe(T)`).
- **JavaScript dual-null reality (`null` vs. `undefined`):**
  - ReScript compiles `Some(5)` -> `5` and `None` -> `undefined`. Because `None` only checks `!== undefined`, JS values that may be `null` **cannot** be typed as `option<T>` directly.
  - ReScript solves this at the FFI boundary with a distinct `Nullable.t<T>` type (`Nullable.null`, `Nullable.undefined`, `Nullable.toOption`) and `@return(nullable)` / `@return(null_to_opt)` directives that emit `elem == null` checks (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/null-undefined-option.mdx`, `bind-to-js-function.mdx`).
  - When an `option` wraps a polymorphic or potentially `undefined` type (including nested `option<option<T>>`), ReScript falls back to runtime boxing helpers (`Primitive_option.valFromOption`) (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/bind-to-global-js-values.mdx`).

### 1.3 Error Handling Models (Pure Code Without Untyped Exceptions)

| Language | Error Representation | Propagation | Handling / Recovery | Reference |
| --- | --- | --- | --- | --- |
| **Rust** | `Result<T, E>` (first-class ADT) | Postfix `?` (via `Try` + `From::from` conversion); also works on `Option<T>` | `match`, `let ... else`, combinators | `refs/languages/rust/src/expressions/operator-expr.md` |
| **Zig** | Error sets (global `u16` IDs, subset->superset coercion) + error union `E!T` or inferred `!T` | Prefix `try expr` (returns error from enclosing fn) | `expr catch default`, `expr catch \|e\| { ... }`, `if (expr) \|v\| ... else \|e\| ...` | `refs/languages/zig/doc/langref.html.in` (Errors, Error Union Type) |
| **Odin** | Multiple return values `(T, Error)` or `(T, bool)` | Postfix `or_return` (pops last return value; requires named returns if fn returns 2+ values) | `or_else` for defaults, explicit `if err != nil` | `refs/languages/odin/content/docs/overview.md` (`or_return`, `or_else`) |
| **Swift** | `throws(E)` (typed) or `throws` (`throws(any Error)`); `throws(Never)` for non-throwing | Explicit `try` at every throwing call site | `do { ... } catch ...`, `try?` (to `T?`), `try!` (trap) | `refs/languages/swift/TSPL.docc/LanguageGuide/ErrorHandling.md` |
| **MoonBit** | Checked `raise E` / `raise` (open `Error`) / `noraise` / `raise?` (error polymorphism for HOFs) | Automatic propagation in `raise` functions | `try ... catch { ... } noraise { ... }`, conversion to `Result[T, E]`, or panic | `refs/languages/moonbit/next/language/error-handling.md` |
| **ReScript** | `result<'ok, 'err>` / `option<'a>` (exceptions discouraged for recoverable errors) | Manual `switch` / combinators | `switch` | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/exception.mdx` |

- **Error polymorphism:** MoonBit's `raise?` lets higher-order functions like `Array::map` be throwing if and only if the callback throws (`refs/languages/moonbit/next/language/error-handling.md`). Swift addresses this via generic typed throws `throws(E)` where `E = Never` collapses to non-throwing (`refs/languages/swift/TSPL.docc/LanguageGuide/ErrorHandling.md`).
- **Error composition:** Zig merges error sets automatically via inferred `!T` and allows subset-to-superset coercion without wrapping; Rust requires explicit `From` conversions or wrapper enums; MoonBit upcasts suberrors to open `Error` (requiring `_` in `catch`).

### 1.4 Exhaustive Pattern Matching, Guards & Early Exit

- **Unified decision-tree compilation:** Gleam compiles `case` expressions (including multi-subject matches, nested constructors, and guards) into a single decision tree (Jacobs / Maranget algorithm) used for **both** exhaustiveness/unreachability diagnostics (`refs/languages/gleam/compiler-core/src/exhaustiveness.rs`) and minimal JS `if`/`else if` codegen (`refs/languages/gleam/compiler-core/src/javascript/decision.rs`).
- **Exhaustiveness strictness:**
  - Rust (`match`), Zig (`switch`), Swift (`switch`), Gleam (`case`), and ReScript (`switch`) enforce compile-time exhaustiveness.
  - Odin enforces exhaustiveness on `enum` switches by default; opting out requires `#partial switch` (`refs/languages/odin/content/docs/overview.md`, `#partial switch`).
  - MoonBit warns on non-exhaustive `match` (terminating at runtime if hit), and uses `#non_exhaustive` + `Type::..` for open library enums (`refs/languages/moonbit/next/language/fundamentals.md`).
  - ReScript rejects refutable destructuring (`let [a, b] = arr`) at top level as fragile patterns (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/pattern-matching-destructuring.mdx`).
  - C# `switch` expressions (`refs/languages/csharp/standard/expressions.md` §12.11, `patterns.md` §11.1–11.2) support constant, declaration, `var`, positional, property, and discard patterns; subsumed (unreachable) arms are compile-time errors, while non-exhaustive `switch` expressions emit only a warning and throw `InvalidOperationException` at runtime if unmatched.
- **Match guards:** Rust supports `if cond` and `if let Pat = expr` guards, borrowing bound variables by shared reference during guard evaluation (`refs/languages/rust/src/expressions/match-expr.md`).
- **Early-exit guard statements:**
  - **Swift** `guard let x = opt else { return }` requires the `else` branch to transfer control (diverge), keeping the happy path unindented (`refs/languages/swift/TSPL.docc/LanguageGuide/ControlFlow.md`).
  - **Rust** `let Some(x) = opt else { return; };` provides the same flattening for any refutable pattern, requiring a diverging `else` (`refs/languages/rust/src/statements.md`).
  - **MoonBit** provides `guard cond else { ... }` (and `guard expr is Pat else { ... }`), rejecting missing `else` on fallible guards (E0087) unless explicitly marked `guard!` for termination (`refs/languages/moonbit/next/language/fundamentals.md`).

### 1.5 JS & `.d.ts` Representation Considerations

- **Tagged objects (ReScript style):** Fieldless variants -> string literal (`"None"`), payload variants -> `{ TAG: "Err", _0: msg }`, inline-record variants -> `{ TAG: "Student", gpa: 99.5 }`, customizable via `@tag`/`@as`. Produces idiomatic TS discriminated unions with zero runtime library classes (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/variant.mdx`).
- **Class instances + singletons (Gleam style):** Each constructor is a JS `class` checked via `instanceof`; fieldless variants are hoisted to module-level singleton constants (`Option$None$const`) to avoid per-use allocation, though `instanceof` checks still require importing the class (`refs/languages/gleam/compiler-core/src/javascript.rs`).
- **Unboxed `Option`:** Representing `Some(x)` as `x` and `None` as `undefined` (or `null`) is zero-allocation for non-nested, non-nullish `T`, and compiles `match` to `x !== undefined` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/null-undefined-option.mdx`).
- **Unboxed heterogeneous unions:** ReScript `@unboxed` erases tags completely when runtime types (`typeof` / `Array.isArray` / literal values) are provably disjoint (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/variant.mdx`).

---

## 2. AI-First, Explicitness & Performance Signals

- **Explicit failure surfaces:** Typed error returns (`Result<T, E>`, `E!T`, `throws(E)`) and visible propagation markers (`?`, `try`, `or_return`) make every early-exit point locally readable for both humans and LLMs, eliminating hidden exception-throwing control flow.
- **Exhaustiveness as a static contract:** Compiler-enforced exhaustive `match`/`switch` (and explicit opt-out like Odin's `#partial switch`) turns adding a variant into a compiler-guided checklist—high-leverage for AI-assisted refactoring.
- **Flat control flow via `guard ... else` / `let ... else`:** Eliminates nested `match`/`if` pyramids while statically proving the `else` branch diverges, reducing token depth and cognitive load.
- **Zero-cost / monomorphic JS shapes:**
  - Flat tagged objects (`{ tag: "Ok", value: x }`) avoid extra indirection compared to nested `{ tag: "Ok", payload: { ... } }` and map 1:1 to TypeScript discriminated unions in `.d.ts`.
  - Decision-tree compilation (Gleam's approach) avoids duplicate property/tag reads and produces compact `if`/`else if` chains that V8 optimizes cleanly.
  - Singleton constants for unit variants or primitive discriminants (strings/ints) eliminate repeated allocations on hot paths.

---

## 3. Traps & Anti-Patterns to Avoid

1. **Nested-option representation collapse (`Option<Option<T>>`):** Unboxed `Some(x) => x`, `None => undefined` breaks when `T` itself can be `undefined` or `Option<U>` (`Some(None)` becomes indistinguishable from `None`). ReScript works around this with runtime boxing (`Primitive_option`), which leaks runtime overhead and surprises into JS interop.
2. **JS `null` vs. `undefined` mismatch:** If `Option`'s `None` only checks `=== undefined` (ReScript) or `=== null`, interop with JS APIs returning the other nullish value silently treats it as `Some(null)` / `Some(undefined)` unless converted at the boundary.
3. **Global untyped error erosion:** Zig's `anyerror`, Swift's default `throws(any Error)`, and MoonBit's open `Error` all note the same trade-off: erasing concrete error types prevents exhaustive handling and degrades docs/diagnostics.
4. **Silent wildcard swallowing:** Requiring `_` (e.g., on open `Error` types) or overusing default arms hides newly added variants from exhaustiveness checks.
5. **Implicit `nil` in sum types:** Odin's `union` includes `nil` by default (requiring `#no_nil` to opt out), which reintroduces an implicit absence state into every ADT unless explicitly suppressed.
6. **Over-boxing JS representations:** Emitting class hierarchies (`new Ok(x)`) or double-wrapped objects (`{ tag: "Id", _0: { name, age } }`) adds GC pressure and produces non-idiomatic `.d.ts` types for TS consumers.
7. **Side-effecting match guards with `|` patterns:** Rust notes that `A | B if side_effect()` can evaluate the guard multiple times (`refs/languages/rust/src/expressions/match-expr.md`).
8. **Warning-only / split nullability & unsound `!` overrides:** C#'s retrofitted nullable reference types (`types.md` §8.9) produce warnings rather than errors, split semantics from `Nullable<T>` value types, and let `expr!` (`expressions.md` §12.8.9) silence analysis without a runtime check.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 Sum Types (ADTs) & JS Representation

| Option | Surface Model | JS / `.d.ts` Representation | Trade-offs |
| --- | --- | --- | --- |
| **A. Rust/Swift/ReScript-style `enum` with named/positional/inline-record payloads** | `enum Shape { Circle(r: f64), Point }` | Flat tagged objects `{ tag: "Circle", r }` (unit variants as `"Point"` or `{ tag: "Point" }`); customizable tag field for TS interop | Cleanest `.d.ts` discriminated unions; monomorphic per variant; unit-as-string saves allocations but mixes `typeof x === "string"` and object checks |
| **B. Uniform tagged objects for all variants** | Same as A | Every variant is `{ tag: "Point" }` (unit variants hoisted to frozen singletons) | Uniform `x.tag` dispatch (single `switch (x.tag)` in JS, great for V8); zero `typeof` branching; slightly less idiomatic for string-only TS enums unless annotated |
| **C. Class-based variants (Gleam style)** | Nominal constructors | `class Circle { ... }` + `instanceof` + unit singletons | Supports `instanceof` across nominal types without colliding tag names; heavier JS output, poorer `.d.ts` ergonomics for plain JSON/TS interop |
| **D. Type-based unions (Odin / TS style)** | `union { A, B }` | Relies on disjoint runtime types or compiler-synthesized tags | Closer to TS `A \| B`, but ambiguous when two variants share a payload type (e.g., `Ok(string) \| Err(string)`) |

### 4.2 Nullability & JS `null` / `undefined`

| Option | Model | Nested Options & JS Interop | Trade-offs |
| --- | --- | --- | --- |
| **A. Built-in `T?` (non-nesting or explicitly flat) + separate JS `Nullish` boundary** | `T?` is `T \| none`; forbid `T??` (or require explicit wrapper ADT) | Compiles `none` to `undefined` (or checks `== null` at FFI boundary); zero allocation, no `Option<Option<T>>` trap | Zero overhead, ergonomic (`?`, `??`, `guard`), clean `.d.ts` (`T \| undefined`); cannot represent `Some(None)` without an explicit ADT |
| **B. Standard ADT `Option<T> = Some(T) \| None` with tagged representation** | Regular generic enum | `{ tag: "Some", value }` / `NONE` singleton; `Option<Option<T>>` works uniformly | 100% uniform with ADTs and generics; allocates on `Some(x)` and requires conversion at JS/TS boundaries |
| **C. ReScript-style unboxed `Option<T>` + compiler boxing for polymorphic/nested cases** | `Option<T>` ADT | Unboxed `T \| undefined` for concrete non-nullish `T`; boxed sentinel when `T` is generic or `Option` | Fast in common case, but adds runtime helper complexity and subtle FFI footguns (`null` vs `undefined`) |

### 4.3 Error Handling & Propagation

| Option | Model | Propagation & Recovery | Trade-offs |
| --- | --- | --- | --- |
| **A. `Result<T, E>` ADT + `?` propagation (Rust style)** | First-class generic value `Ok(T) \| Err(E)` | Postfix `?` (optional explicit error mapping/conversion); `match` / `let ... else` | Explicit, composable as data (arrays, promises, combinators), zero language magic; allocates `Ok`/`Err` wrapper unless inlined/optimized |
| **B. Checked `throws(E)` / `raise E` effect (Swift / MoonBit style)** | Separate error channel in function signature (`fn f() -> T throws E`) | Explicit `try` (Swift) or automatic in throwing fn (MoonBit); `catch` / `to_result` | Avoids wrapping the happy-path return value `T` in `Ok(T)` (zero happy-path allocation if compiled to JS `try/catch` or out-channel); complicates higher-order functions (needs `raise?` or generic `throws(E)`) |
| **C. Zig-style error unions `E!T` + structural error sets** | Error tags are lightweight symbols/strings; `E1 \| E2` merges automatically | `try expr`, `expr catch fallback` | Ergonomic error composition without boilerplate wrapper enums; error payloads (rich error structs) are harder to attach than in `Result<T, E>` |
| **D. Odin-style multi-return `(T, Error)` + `or_return`/`or_else`** | Tuple return `[value, err]` in JS | Postfix `or_return`, `or_else` | Very simple semantics; allocates a 2-element JS array on every call (worse than happy-path unboxed) and lacks sum-type exclusivity (both `T` and `E` slots exist) |

### 4.4 Pattern Matching & Early-Exit Guards

| Option | Constructs | Trade-offs |
| --- | --- | --- |
| **A. Expression-oriented exhaustive `match` + `guard ... else` (or `let ... else`)** | `match` (exhaustive by default, decision-tree compiled to JS `switch`/`if`), `if` guards, `guard Pat = expr else { diverge }` | Covers both multi-branch dispatch and flat early-exit invariants cleanly; decision-tree compiler prevents redundant checks |
| **B. Add explicit partial opt-out (`#partial match` or required `else`)** | Exhaustive by default; explicit marker when intentionally non-exhaustive | Prevents accidental `_` catch-alls from masking newly added variants during refactors |

---

## 5. Open Questions for Decision

1. **ADT JS layout:** Should all enum variants compile to uniform tagged objects (`{ tag: "..." }`, with frozen singletons for unit variants) for fast `switch (x.tag)` dispatch, or should unit-only enums compile to raw string/number literals for direct TS enum compatibility?
2. **Tag customization for TS interop:** Should NORN support ReScript-like `@tag("kind")` / `@as("...")` annotations on ADTs so external TS discriminated unions can be matched natively without adapter layers?
3. **Nullability & `Option<Option<T>>`:** Should NORN disallow nested optionals (`T??` forbidden, requiring a named ADT for 3-state semantics) to guarantee zero-overhead unboxed `T | undefined` compilation, or allow arbitrary nesting via boxed `Option<T>`?
4. **JS `null` vs. `undefined` boundary:** Should NORN unify `null` and `undefined` at the JS FFI boundary (e.g., normalizing `== null` into `none` on ingress), or distinguish them with a separate `Nullable<T>` interop type?
5. **Error model:** Should pure NORN errors be first-class `Result<T, E>` values (composable, uniform with ADTs, `?` propagation), checked `throws(E)` / `raise E` (zero happy-path wrapper allocation, needs error polymorphism for HOFs), or structural error unions (`E!T`)?
6. **Error composition:** If using `Result<T, E>` or `throws(E)`, should error types compose via explicit conversion (no hidden coercion), structural union of error types (`ErrA | ErrB`), or trait-based `From`?
7. **Early-exit syntax:** Should NORN adopt `guard let ... else { ... }` (Swift/MoonBit), `let Pat = expr else { ... }` (Rust), or rely solely on `?` + `match`?
8. **Exhaustiveness escape hatch:** Should non-exhaustive matching use a wildcard `_` arm, an explicit opt-out like Odin's `#partial`, or MoonBit's `#non_exhaustive` library attribute for semver-safe public enums?
