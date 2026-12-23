# 02 — Core Type System, Numbers, Generics, and Mutability

> Neutral research input for NORN's language and compiler design. No decisions are made in this document.

## 1. Findings from References

### 1.1 Nominal vs. Structural Typing, Newtypes, and JS / `.d.ts` Ergonomics

| Language / Compiler | Primary Model | Distinct / Newtype Mechanism | JS Object & `.d.ts` Mapping | Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Gleam** | Strictly nominal (`Type::Named`) + structural tuples/functions; no interfaces/traits. | Single-constructor custom types (`opaque` hides constructors). | Emits ES `class ... extends CustomType` in `.d.mts` with `$` type-name suffixes and `Foo$isBar` type guards; single-use type vars erase to `any`. | `refs/languages/gleam/compiler-core/src/type_.rs`, `refs/languages/gleam/compiler-core/src/javascript/typescript.rs` |
| **ReScript** | Nominal `record` (fixed shape, scope-resolved by field name) + structural `object` (`{"k": T}`) for JS interop. | Type aliases are transparent; private type abbreviations allow nominal wrappers with explicit `:>` upcast. | Records compile directly to plain JS objects `{ age: 5 }`; `genType` emits `.gen.tsx` wrappers mapping records/variants to idiomatic TS types. | `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/record.mdx`, `object.mdx`, `type.mdx`, `typescript-integration.mdx` |
| **MoonBit** | Nominal `struct` and `enum`; type aliases (`type A = B`) are transparent macros. Four-tier visibility (`priv`, abstract default, `pub` read-only, `pub(all)`). | Tuple structs (`struct Id(Int32)`) provide nominal wrappers with pattern matching and `.0` indexing. | Explicit `T::{ ... }` struct literals prevent cross-module ambiguity; `pub` read-only types allow external reads/pattern matching without external construction or mutation. | `refs/languages/moonbit/next/language/fundamentals.md`, `next/language/packages.md` |
| **Odin** | Nominal aggregates (`struct`, `enum`, `union` are always distinct) + explicit `distinct` keyword for primitives/aliases. | `My_Int :: distinct int` creates a distinct type with identical underlying semantics (`#assert(My_Int != int)`). | N/A (native target), but `distinct` cleanly separates type identity from runtime representation. | `refs/languages/odin/content/docs/overview.md` |
| **Rust / Swift / C#** | Nominal structs/classes/enums; explicit trait/protocol/interface conformance. | Tuple structs (Rust), wrapper `struct` (Swift/C#). | N/A (native/CLR targets); C# separates nominal `struct` (value) vs. `class` (reference) and supports explicit interface member implementation. | `refs/languages/rust/src/items/traits.md`, `refs/languages/swift/TSPL.docc/LanguageGuide/Protocols.md`, `refs/languages/csharp/standard/interfaces.md`, `structs.md` |
| **TypeScript (`typescript-go`)** | Purely structural object/interface typing; nominality only approximated via private fields or intersection brands. | Unofficial branded types (`number & { __brand: "Id" }`). | Native `.d.ts` model; fresh object literals trigger special-case `hasExcessProperties` checks that disappear once aliased. | `refs/compilers/typescript-go/internal/checker/relater.go` |

### 1.2 Numeric Model (Especially When Targeting JS)

- **Gleam (`Int`, `Float`)**: Only two numeric types in prelude (`Int`, `Float`), with separate operators (`+` vs `+.`, `/` vs `/.`). On JS, `+`, `-`, `*` emit plain JS operators on `number`, while `DivInt`/`RemainderInt`/`DivFloat` call runtime helpers (`divideInt`, `remainderInt`, `divideFloat`) to preserve integer truncation and divide-by-zero behavior (`refs/languages/gleam/compiler-core/src/type_/prelude.rs`, `compiler-core/src/javascript/expression.rs`, `compiler-core/src/javascript/tests/numbers.rs`).
- **ReScript (`int`, `float`, `bigint`)**: `int` is explicitly 32-bit signed, emitting bitwise truncation like `(a + b) | 0` in JS (which also hints V8 SMI/int32); `float` maps to JS `number`; `bigint` (`42n`) maps to JS `BigInt`. Unified operators (`+`, `-`, `*`, `/`) specialize by operand type (defaulting to `int`), no implicit widening between `int` and `float`, explicit zero-cost coercion `(1 :> float)`. Docs explicitly warn that JS `Date`/epoch numbers overflow 32-bit `int` and must bind as `float` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/primitive-types.mdx`).
- **MoonBit (`Int16/32/64`, `UInt16/32/64`, `Float`, `Double`, `BigInt`)**: Full fixed-width numeric set (`Int` aliases `Int32`, formatter normalizes to `Int32`/`UInt32`). Literals default to `Int32`/`Double` and overload from expected type. Explicit IEEE 754 `NaN` handling with `Float::total_compare`/`Double::total_compare` (`refs/languages/moonbit/next/language/fundamentals.md`).
- **Odin / Rust / Swift (Strict Explicitness)**: No implicit numeric widening or narrowing between typed numbers. Conversions are explicit (`f64(i)` / `cast(f64)i` in Odin; `as` / `From` in Rust; `UInt16(one)` in Swift). Odin uses untyped numeric constants (`I :: 42`) that convert implicitly to compatible concrete numeric types (`refs/languages/odin/content/docs/overview.md`, `refs/languages/rust/src/types/numeric.md`, `refs/languages/rust/src/type-coercions.md`, `refs/languages/swift/TSPL.docc/LanguageGuide/TheBasics.md`).
- **C# (Implicit Widening + User-Defined Conversions)**: Specification partitions numeric conversions into implicit widening (including precision-losing `int`/`long` -> `float` and `long` -> `double`, §10.2.3) and explicit narrowing casts (§10.3.2), plus single-step user-defined implicit conversion operators (§10.5.4) that participate in overload resolution (§12.6.4) (`refs/languages/csharp/standard/conversions.md`, `expressions.md`).

### 1.3 Mutability Model

- **Immutable by default + explicit `mut` / `var`**:
  - **ReScript**: `let` bindings are immutable; local mutable cells use `ref(v)` (a single-mutable-field record `{ contents: v }`, unboxed locally by the compiler); records allow per-field `mutable` modifiers compiling to direct JS property assignment `obj.field = ...` (`refs/languages/rescript/apps/docs/markdown-pages/docs/manual/record.mdx`, `mutation.mdx`).
  - **MoonBit**: Bindings are immutable by default; struct and enum-constructor fields opt into mutability via `mut`; `Ref[T]` boxes mutable scalars. Collections separate owned/mutable (`Array[T]`, `FixedArray[T]`), owned/immutable (`Bytes`), and borrowed views (`ArrayView[T]`, `MutArrayView[T]`, `ReadOnlyArray[T]`), plus package-level read-only `pub struct` (`refs/languages/moonbit/next/language/fundamentals.md`, `next/language/packages.md`).
  - **Swift (Value Semantics / Deep Immutability)**: `struct` and stdlib collections (`Array`, `Dictionary`, `String`) are value types with copy-on-write (CoW) backing. Assigning a struct or collection to `let` makes the entire value deeply immutable; `var` makes it mutable (`refs/languages/swift/TSPL.docc/LanguageGuide/ClassesAndStructures.md`, `CollectionTypes.md`).
  - **Odin**: Procedure parameters are immutable (local rebinding uses `x := x`); variables are mutable (`refs/languages/odin/content/docs/overview.md`).
  - **Rust**: Binding-level `mut` controls mutation of owned values; `&T` vs `&mut T` enforces aliasing XOR mutability; coercions allow `&mut T -> &T` but never the reverse (`refs/languages/rust/src/type-coercions.md`).
  - **C# (`readonly struct` & `readonly` members)**: `readonly struct` requires all instance fields to be `readonly`, and `readonly` struct members make `this` `ref readonly`—preventing field reassignment (shallow: referenced heap objects remain mutable) and forcing a defensive copy if a `readonly` member calls a non-`readonly` member (`refs/languages/csharp/standard/structs.md` §16.2.2, §16.3.2).

### 1.4 Generics, Constraints, and Type-Inference Boundaries

- **Inference scope**:
  - **Full Hindley-Milner (`Gleam`, `ReScript`)**: Top-level function signatures can be omitted and inferred across expressions (`refs/languages/gleam/compiler-core/src/type_.rs`, `refs/languages/rescript/apps/docs/markdown-pages/docs/manual/type.mdx`).
  - **Local-only inference + mandatory top-level signatures (`MoonBit`, `Rust`, `Swift`, `Odin`)**: Top-level functions require explicit parameter and return types; local variables, closures, and literals infer locally (`refs/languages/moonbit/next/language/fundamentals.md`).
  - **TypeScript (`IsolatedDeclarations`)**: `typescript-go` explicitly tracks an `IsolatedDeclarations` mode so `.d.ts` emission can run per-file without running full cross-file type inference (`refs/compilers/typescript-go/internal/compiler/program.go`, `internal/transformers/declarations/transform.go`).
- **Constraints & Dispatch**:
  - **MoonBit Traits**: Explicit `impl Trait for Type`; orphan rule (only trait package or type package may implement) guarantees global coherence; explicit `extend Type with Trait::{m}` opts into dot-syntax to prevent upstream default-method ambiguities; object-safe traits allow runtime polymorphism via `&Trait` (`refs/languages/moonbit/next/language/methods.md`, `next/language/packages.md`).
  - **Rust Traits**: Associated types/consts, `where` clauses, explicit dyn-compatibility rules for `dyn Trait`, standalone const generics (`refs/languages/rust/src/items/generics.md`, `src/items/traits.md`).
  - **Swift Protocols**: Protocol conformance with property `{ get }` / `{ get set }` requirements and protocol extensions (`refs/languages/swift/TSPL.docc/LanguageGuide/Protocols.md`, `Generics.md`).
  - **C# Interfaces**: Explicit declaration-site variance (`in`/`out`) with input/output-safety checks (§19.2.3) and default interface methods resolved via a "most specific implementation" rule that errors on diamond ambiguities (§19.4.10) (`refs/languages/csharp/standard/interfaces.md`).
  - **Odin Parapoly**: Compile-time specialization (`$T: typeid`, `$N: int`, type-pattern specialization `$T/Table`) without a trait/interface hierarchy (`refs/languages/odin/content/docs/overview.md`).
  - **Gleam**: Parametric polymorphism only; no traits/typeclasses (`refs/languages/gleam/compiler-core/src/type_.rs`).

### 1.5 TypeScript Complexity Cliffs & Unsoundness Holes (`typescript-go`)

Inspection of `refs/compilers/typescript-go/internal/checker/` reveals the exact cost of TS's type system:
- **Turing-complete type evaluation**: `checker.go` enforces hard circuit breakers (`instantiationDepth == 100 || instantiationCount >= 5_000_000`) to abort runaway conditional, mapped, and template-literal type instantiations (`Type_instantiation_is_excessively_deep_and_possibly_infinite`) (`refs/compilers/typescript-go/internal/checker/checker.go`).
- **Pervasive `any` unsoundness**: `checker.go` defines 8 distinct internal `any`-flagged types (`anyType`, `autoType`, `wildcardType`, `errorType`, etc.), and `relater.go` short-circuits assignability whenever source or target has `TypeFlagsAny` (`refs/compilers/typescript-go/internal/checker/checker.go`, `relater.go`).
- **Method bivariance**: Even with `strictFunctionTypes`, `relater.go` disables strict contravariant parameter checking for methods and constructors (`kind != ast.KindMethodDeclaration && kind != ast.KindMethodSignature && kind != ast.KindConstructor`), leaving mutable generic containers (e.g., `Array<Sub>` -> `Array<Super>`) unsound (`refs/compilers/typescript-go/internal/checker/relater.go`).
- **Excess-property asymmetry**: Structural subtyping permits extra properties on variables, so `relater.go` bolts on `hasExcessProperties` specifically for fresh object literals and JSX attributes—creating non-compositional behavior where extracting a literal into a `const` silences an error (`refs/compilers/typescript-go/internal/checker/relater.go`).

---

## 2. AI-First, Explicitness & Performance Signals

- **Mandatory top-level function signatures (MoonBit, Rust, TS `IsolatedDeclarations`)**:
  - **Compiler speed**: Enables parallel, per-module/per-function type checking and single-pass `.d.ts` emission without whole-program inference.
  - **AI & human legibility**: Every exported symbol is a self-contained contract; errors stay localized inside function bodies instead of propagating across call graphs.
- **Explicit conversions & unambiguous literals**:
  - Disallowing implicit numeric coercions (Odin/Rust/Swift/ReScript) eliminates silent precision loss (e.g., `i64`/`bigint` vs `f64`, or 32-bit `| 0` truncation on JS timestamps).
  - Type-qualified struct literals (MoonBit `T::{ ... }`) avoid ReScript's scope-order record resolution pitfalls and make generated code locally unambiguous for AI agents.
- **Zero-overhead JS representation**:
  - Plain JS objects for records (ReScript) and direct JS property mutation for `mut` fields compile with zero runtime wrapper cost, unlike Gleam's `class ... extends CustomType` wrapper hierarchy or Swift's runtime CoW reference counting.
  - Erase-only compile-time immutability (`readonly` in `.d.ts` + compiler checks in NORN) avoids `Object.freeze` / persistent-data-structure overhead while preserving static safety inside NORN.
- **Coherent, explicit trait/method resolution (MoonBit)**:
  - Separating `impl Trait for Type` from dot-call attachment (`extend`) and enforcing orphan rules keeps method lookup deterministic, fast, and immune to spooky action-at-a-distance from upstream packages.

---

## 3. Traps & Anti-Patterns to Avoid

1. **Type-level Turing completeness**: Conditional types, recursive mapped types, and template-literal type computation create exponential checker blowups requiring arbitrary recursion caps (TS's 100-depth / 5M-instantiation guard) and unreadable diagnostics.
2. **Unsound `any` and silent method bivariance**: Allowing `any` to silently infect types or making method parameters bivariant breaks soundness guarantees and hides runtime crashes in generic collections.
3. **Freshness-dependent excess-property checking**: Structural subtyping + ad-hoc literal-only excess-property checks (TS) makes refactoring (`const x = {...}; f(x)`) change type-checking outcomes.
4. **32-bit `int` traps on JS**: Defaulting all integers to 32-bit signed (`| 0`) silently corrupts JS timestamps, file sizes, and IDs > 2^31-1 unless developers carefully choose `float`/`f64` or `bigint` at JS boundaries (ReScript pitfall).
5. **Runtime-heavy immutability on JS**: Emulating Swift-style CoW value semantics or deep `Object.freeze` in JS adds allocation/proxy/GC overhead and breaks idiomatic JS/TS interop.
6. **Implicit record resolution by field name**: Resolving `{ age: 5 }` to whichever record was last declared in scope (ReScript) causes fragile shadowing bugs as files grow.
7. **Uncapped HM inference on public APIs**: Allowing omitted public function signatures forces `.d.ts` generation to depend on full body type-checking and breaks parallel module compilation.
8. **Implicit conversion chains & overload resolution complexity**: Combining precision-losing implicit numeric widening (`long` -> `double`), user-defined implicit conversions, and multi-rule overload resolution (C# `conversions.md` §10.2.3, §10.5.4; `expressions.md` §12.6.4) makes call dispatch non-local and error-prone.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 Nominal vs. Structural Typing & Distinct Types

| Option | Description | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Nominal-first + Structural JS Interop Type** (ReScript-inspired) | Nominal `struct`/`record` + `distinct` newtypes for NORN code; dedicated structural record/interface form (or `extern` shape) for JS interop. | Sound, zero excess-property quirks, clean JS object emission; ergonomic JS interop without boilerplate. | Two object-like type concepts to learn; nominality in `.d.ts` still needs private/brand markers if TS consumers must respect it. |
| **B. Purely Nominal + Explicit Traits/Interfaces** (MoonBit/Rust-inspired) | All user types (`struct`, `enum`, `distinct`) are nominal; polymorphism strictly via traits/interfaces. | Simplest, fastest type checker (O(1) nominal identity); no structural subtyping complexity. | Friction when consuming ad-hoc JS option bags / JSON-shaped TS APIs; requires explicit adapter types. |
| **C. Structural Records + Explicit `distinct` Branding** | Records are structural (closed by default, no silent excess properties), while `distinct` opts into nominal identity (emitted as TS branded types). | Seamless 1:1 `.d.ts` mapping with TypeScript; natural JS object feel. | Structural equality checks are costlier in the checker; closed vs. open record subtyping rules require careful design. |

### 4.2 Numeric Model for JS Target

| Option | Description | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. JS-Native Core (`f64`/`number`, `i32`, `u32`, `bigint`)** | Explicit `f64` (JS `number`), `i32`/`u32` (32-bit bitwise/SMI semantics with `| 0` / `>>> 0`), and `bigint` (JS `BigInt`). No implicit conversions. | Exact match to JS engine primitives (V8 SMI/double/BigInt); predictable performance and zero hidden BigInt boxing. | Developers must choose between `f64` (53-bit safe int) and `i32` (32-bit wrap) for general integers; `i64` absent or mapped to `bigint`. |
| **B. `int` (53-bit safe or `f64`-backed) + `f64` + `i32`/`u32` + `bigint`** | `f64` for floats; `i32`/`u32` for bitwise/fast loops; `int` either as 53-bit safe integer or aliased to `i32`; explicit conversions (`f64(x)`). | Avoids 32-bit timestamp overflow if default `int` is 53-bit; keeps `i32` available for hot loops. | 53-bit `int` has non-standard overflow semantics on JS (`Math.trunc` / `Number.isSafeInteger` checks or unchecked drift). |
| **C. Full Fixed-Width (`i8..i64`, `u8..u64`, `f32`, `f64`, `bigint`)** (MoonBit/Rust-style) | Complete systems-style numeric tower; `i64`/`u64` lowered to JS `BigInt` or hi/lo pairs. | Familiar to Rust/Odin/MoonBit users; future-proof if NORN ever adds a Wasm/native backend. | Heavy JS codegen overhead for `i64`/`u64`/`f32` (`Math.fround`, `BigInt` masking); mismatch with TS `.d.ts` (`number` vs `bigint`). |

### 4.3 Mutability Model

| Option | Description | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Shallow Binding `mut` + Per-Field `mut` + Readonly Collection Types** (MoonBit/ReScript-inspired) | `let` immutable / `let mut` rebindable; struct fields immutable unless `mut`; distinct `ReadonlyArray<T>` vs `Array<T>` (or `mut []T` vs `[]T`). | Zero runtime cost in JS; maps cleanly to TS `readonly` properties and `ReadonlyArray<T>`; clear local mutation intent. | Shallow immutability means an immutable binding can still hold a mutable collection unless the type itself is readonly. |
| **B. Deep Transitive Immutability (`const`/`readonly` view modifier)** | Immutability propagates through field access (`readonly T` makes nested fields and collections non-mutating at compile time, erased at runtime). | Strongest static guarantees without CoW/freezing overhead; prevents accidental aliasing mutation across function boundaries. | Adds qualifier polymorphism (`readonly` vs mutable overloads/variance) to the type checker and `.d.ts` emission. |
| **C. Value-Semantics / Copy-on-Write** (Swift-inspired) | Structs/collections behave as deeply immutable values when bound with `let`, copying on mutation. | Eliminates aliasing bugs completely. | High runtime cost in JS (allocations/cloning) and friction with mutable JS ecosystem APIs. |

### 4.4 Generics, Constraints, and Inference Boundaries

| Option | Description | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Parametric Generics + Coherent Traits + Local-Only Inference** (MoonBit-style) | Mandatory types on top-level `fn`/exports; local inference inside bodies; traits with explicit `impl` + orphan rule; erased or dictionary-passed on JS. | Fast parallel type-checking; trivial isolated `.d.ts` emission; expressive ad-hoc polymorphism without TS complexity cliffs. | Dictionary passing for generic trait bounds adds minor JS call-site indirection (unless monomorphized); TS `.d.ts` cannot natively express coherence/orphan rules. |
| **B. Parametric Generics + Structural Interfaces + Local-Only Inference** | Mandatory top-level signatures; constraints expressed as structural interfaces (`<T: Comparable>` checked by method/field shape). | Maps 1:1 to TypeScript `<T extends Comparable>` in `.d.ts`; no orphan-rule friction when wrapping JS objects. | Loses trait coherence and retroactive `impl` for foreign/primitive types without wrapper types. |
| **C. Unconstrained Parametric Generics Only** (Gleam-style) | Only `<T>` generics, no traits/interfaces; behavior passed as explicit function/record arguments. | Ultra-fast, tiny compiler; zero dispatch overhead; trivial `.d.ts`. | Verbose for generic algorithms (`sort`, `hash`, `eq`, `format`) and operator ergonomics. |

---

## 5. Open Questions for Decision

1. **Typing Core**: Should NORN's primary user records/structs be strictly nominal (with a separate structural or `extern` form for JS objects), or closed structural records with explicit `distinct` for nominality?
2. **`.d.ts` Nominality**: For `distinct` / nominal types, should `.d.ts` emit TS branded intersections (`type UserId = string & { readonly __brand: unique symbol }`) or plain underlying TS types?
3. **Default Integer Semantics**: What should the default integer type be when targeting JS—explicit `i32` (fast, 32-bit `| 0`), `f64`/`number` (53-bit safe, matches JS `number`), or no default alias (requiring explicit `i32`/`f64`/`bigint`)?
4. **Numeric Conversions**: Should NORN strictly require explicit conversions everywhere (Odin/Rust/Swift), or permit lossless widening (e.g., `i32` -> `f64`)?
5. **Mutability Depth**: Should NORN use shallow `mut` bindings/fields + separate readonly collection types (Option 4.3A), or deep compile-time `readonly` qualifiers (Option 4.3B)?
6. **Constraint System**: Should generic constraints use coherent nominal traits with explicit `impl` (MoonBit/Rust), structural interfaces (direct `.d.ts` mapping), or unconstrained generics?
7. **Top-Level Signatures**: Confirm whether mandatory explicit parameter/return annotations on all top-level (or all exported) functions should be a hard rule to guarantee parallel checking and isolated `.d.ts` emission.
8. **Escape Hatch**: Since TS's `any` is an unsoundness trap, what is NORN's sanctioned FFI boundary type—strictly `unknown` (requiring explicit narrowing/validation) plus an explicit, grep-able unsafe cast primitive (analogous to ReScript's `%identity` or Odin's `transmute`)?
