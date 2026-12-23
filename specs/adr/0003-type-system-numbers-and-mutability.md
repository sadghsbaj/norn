# ADR 0003: Core Type System, JS-Honest Numerics, Generics, and Mutability

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/02-type-system-core.md`, `specs/research/08-dts-emission-and-ts-compat.md`

## Context

TypeScript's structural subtyping, `any` escape hatches, bivariant methods, and Turing-complete type-level programming create severe checker complexity and unsoundness. Conversely, systems languages with full fixed-width scalar towers (`i8..i64`, `f32`) incur runtime bit-masking overhead on JavaScript engines, while 32-bit default integers silently overflow JS timestamps and IDs.

## Decision

1. **Mandatory top-level signatures, local-only inference:**
   - All top-level functions, methods, constants (`const`), and exported declarations require explicit parameter and return/value type annotations.
   - Local `let` bindings, closures, and untyped literals use local type inference.
2. **Nominal-first core without TS complexity cliffs:**
   - `struct`, `enum`, `distinct`, and `opaque` types are nominal.
   - No `any` type; untrusted values use `unknown` and require explicit narrowing or validation.
   - No conditional types, mapped types, template-literal types, implicit conversions, or bivariant methods.
   - `distinct type Name = Base` creates a nominal wrapper over a non-optional base type with zero JS runtime cost (erased in JS, type-only `unique symbol` brand in `.d.ts`, automatic `Name::from(x)` and `.inner()` conversions for any underlying type).
   - Built-in `==`/`!=` applies to primitives and unit enums in v1; structural equality on structs and payload enums arrives via v1.1 traits.
3. **JS-honest numeric scalars + first-class `TypedArray` storage:**
   - Core scalar numeric types are strictly **`f64`** (JS `number`, exact integers up to 2^53 - 1 and IEEE-754 floats), **`i32`** (signed 32-bit integer: `| 0`, `Math.imul(a, b) | 0`, `(-x) | 0`), **`u32`** (unsigned 32-bit integer: `>>> 0` on arithmetic and all bitwise ops, `Math.imul(a, b) >>> 0`), and **`bigint`** (JS `BigInt`; `>>>` disallowed; `i32(b)` -> `Number(BigInt.asIntN(32, b))`).
   - No implicit conversions between concrete numeric types; untyped numeric literals adapt to the expected numeric type, and concrete conversions are explicit (`f64(x)`, `i32(x)`, `u32(x)`, `bigint(x)`).
   - Byte-level and packed memory optimization is provided by first-class stdlib bindings to native JS `TypedArray`s (`Int8Array`, `Uint8Array`, `Uint8ClampedArray`, `Int16Array`, `Uint16Array`, `Int32Array`, `Uint32Array`, `Float32Array`, `Float64Array`, `BigInt64Array`, `BigUint64Array`), `ArrayBuffer`, and `DataView`.
4. **Zero-cost compile-time mutability & variance:**
   - Bindings (`let`) and struct fields are immutable by default; mutation opts in via `mut` (`let mut x`, `mut field: T`). Top-level `const` bindings must be deeply immutable (no mutable containers or `mut` struct fields) and free of forward-read TDZ cycles.
   - Collections separate `ReadonlyArray[T]` (covariant in `T`) vs. `Array[T]` (invariant in `T`); structs with `mut` fields are invariant in their mutated type parameters; function types are contravariant in parameters and covariant in return type. Immutability is enforced statically and emitted as `readonly` / `ReadonlyArray<T>` in `.d.ts` with zero runtime freezing or CoW overhead.
5. **Staged generics & constraints:**
   - v1 MVP supports unconstrained parametric generics `[T]`.
   - Coherent nominal traits (`trait` + `impl Trait for Type` with orphan rule) are the planned v1.1 constraint mechanism; structural duck-typed generic constraints are rejected.

## Alternatives Considered

- **Default 32-bit `int` (ReScript style):** Causes silent overflow on JS epoch timestamps, file sizes, and IDs > 2^31 - 1.
- **Full scalar tower (`i8..i64`, `u8..u64`, `f32`) in v1:** Scalar `i8`/`u8`/`f32` emit extra JS bit-shifts / `Math.fround` per operation without saving JS register memory; real byte-level performance on JS comes from `TypedArray`s + `i32`/`u32` loops. Additional scalar widths can still be added additively later if needed (e.g., for a future Wasm target).
- **Structural records or structural generic interfaces:** Reintroduces excess-property quirks, slower structural checker paths, and duck-typing ambiguities.
- **Full Hindley-Milner inference on public exports:** Blocks O(file) isolated `.d.ts` emission and lock-free parallel checking.

## Consequences

- **Positive:** O(1) nominal type identity, lock-free parallel per-file/per-function typechecking, O(file) `.d.ts` generation, V8-optimal numeric codegen, and full byte-level performance via native `TypedArray`s.
- **Trade-offs:** Exported functions always carry explicit signatures; generic algorithms requiring operator/trait bounds wait for v1.1 traits (or take explicit function parameters in v1).
