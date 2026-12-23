# NORN v1 Language Overview (Living Specification)

This document is the single source of truth for the accepted v1 language design of NORN. Rationale and rejected alternatives live in `specs/adr/0001` through `specs/adr/0008`, and the formal token/EBNF specification lives in `specs/language/grammar.md`.

---

## 1. Core Design Principles

1. **AI-first explicitness ("one clear way"):** Minimize competing syntax forms, forbid implicit conversions and hidden control flow, and keep contracts locally readable without whole-program reasoning.
2. **Guaranteed linear parsing:** Context-free one-pass lexing and LL(1)/LL(2) recursive-descent + partial-order Pratt parsing with zero backtracking.
3. **Soundness over compatibility magic:** No `any`, no implicit truthiness, no untyped JS exceptions for normal errors, and no Turing-complete type-level programming.
4. **Honest JS performance & first-class `.d.ts`:** Zero mandatory runtime prelude, V8-monomorphic plain JS output, native `TypedArray` support, and O(file) parallel `.d.ts` declarations validated against `tsc --strict`.

---

## 2. Lexical & Syntactic Rules (ADR 0002)

- **File extension:** `.norn` (1 file = 1 module -> 1 `.js` + 1 `.d.ts`; max `2 GiB - 1`, UTF-8 without BOM).
- **Comments:** `//` line comments, `///` item doc comments (emitted as `.d.ts` JSDoc with `*/` escaped), `//!` module doc comments. No `/* ... */` block comments.
- **Identifiers & discard:** ASCII `[A-Za-z_][A-Za-z0-9_]*` (`$` is reserved strictly for compiler-emitted JS temporaries and mangled JS keywords); standalone `_` is the dedicated discard token.
- **Strings:** Single-line double-quoted `"..."` strings and Zig-style `\\` multiline raw strings. No `${expr}` template interpolation and no `/.../` regex literals in v1.
- **Declarations & lambdas (keyword-led):** `fn`, `let`, `const`, `struct`, `enum`, `distinct`, `opaque`, `type`, `extern`, `import`, `pub` (`trait`, `impl`, `where` reserved for v1.1; `from` is contextual). Lambdas use `fn(x: i32) => x + 1` or `fn(x: i32) -> i32 { return x + 1; }`.
- **Generics:** `[T]` in types and declarations (`Result[T, E]`, `fn Box[T]::map[U](self, ...)`), `::[T]` for explicit expression-position type arguments (`parse::[User](raw)`, `b.map::[U](f)`).
- **Statement termination & precedence:** Explicit `;` on statements (blocks ending in `}` take no `;`), uniform trailing commas, statement-only assignments, `if`/`match` always starting statements in statement position, and partial-order Pratt precedence (bitwise/arithmetic mixing, chained comparisons, and unparenthesized `??` mixing are parse errors).

---

## 3. Types, Numerics, Mutability, and Generics (ADR 0003)

- **Inference boundary:** All top-level functions, methods, constants (`const`), and exported declarations require explicit type annotations. Local `let` bindings, closures, and untyped literals infer locally.
- **Nominal core:** `struct`, `enum`, `distinct`, and `opaque` types are nominal.
  - `distinct type UserId = string;` — nominal wrapper over a non-optional base type; zero runtime cost in JS, type-only `unique symbol` brand in `.d.ts`, automatic `UserId::from(s)` and `id.inner()` conversions.
  - `pub opaque type Token = ...;` — representation private to the defining module, type-only `unique symbol` brand in `.d.ts` (with variance encoding for generic opaque types), zero runtime wrappers.
- **No `any`:** Untrusted values use `unknown` and require explicit narrowing or validation.
- **Scalar numeric types (JS-honest):**
  - `f64` — JS `number` (IEEE-754 double, exact integers up to 2^53 - 1).
  - `i32` / `u32` — 32-bit signed/unsigned integers (`| 0`, `>>> 0`, `Math.imul(a, b) | 0`, `Math.imul(a, b) >>> 0`, `(-x) | 0`, `>>> 0` on all `u32` bitwise ops).
  - `bigint` — JS `BigInt` (`>>>` disallowed; `i32(b)` -> `Number(BigInt.asIntN(32, b))`).
  - Untyped literals adapt to the expected numeric type; concrete conversions are explicit (`f64(x)`, `i32(x)`, `u32(x)`, `bigint(x)`).
- **Packed byte/binary storage:** Native JS `TypedArray`s (`Int8Array`, `Uint8Array`, `Uint8ClampedArray`, `Int16Array`, `Uint16Array`, `Int32Array`, `Uint32Array`, `Float32Array`, `Float64Array`, `BigInt64Array`, `BigUint64Array`), `ArrayBuffer`, and `DataView` are first-class zero-cost stdlib types.
- **Mutability & variance:** Immutable by default (`let`, struct fields, `const` must be deeply immutable). Opt-in via `mut`. Collections separate `ReadonlyArray[T]` (covariant) and `Array[T]` (invariant); structs with `mut` fields are invariant. Emitted as `readonly` / `ReadonlyArray<T>` in `.d.ts`.
- **Equality (`==` / `!=`):** Built-in for primitives and unit enums in v1; structural equality on structs/payload enums arrives with v1.1 coherent nominal `trait` / `impl`.
- **Generics roadmap:** Unconstrained `[T]` generics in v1 MVP; coherent nominal `trait` + `impl Trait for Type` (with orphan rule) in v1.1.

---

## 4. ADTs, Nullability, Errors, and Pattern Matching (ADR 0004)

- **Enums (ADTs):**
  - Pure unit enums (`enum Color { Red, Green }`) -> bare string literals (`"Red" | "Green"`).
  - Payload enums (`enum Event { Click { x: f64, y: f64 }, Quit }`) -> uniform tagged plain JS objects (`{ tag: "Click", x, y }`, unit variants hoisted as `/* @__PURE__ */ Object.freeze({ tag: "Quit" })`), enabling single `switch (e.tag)` dispatch and 1:1 TS discriminated unions.
  - Optional `@tag("kind")` / `@as("...")` for direct TS discriminated-union interop (field names colliding with the tag key or `__proto__` are compile errors; enum fields cannot be `mut`).
- **Nullability (`T?`):**
  - Compiles unboxed to `T | undefined` (`none` -> `void 0`), constructed directly or via `some(x)` and matched refutably via `some(pat)` / `none`.
  - **Strict `NonUndefined` invariant:** `T?` is permitted only when `T` is statically guaranteed non-undefined—forbidding `T??`, `void?`, `unknown?`, `JsNullable[T]?`, `distinct`/`opaque` hiding `U?`, and instantiating a generic `T` with an undefined-capable type wherever `T?` appears. Arbitrary nesting uses stdlib `Option[T]` enum or `Result[T, E]`.
  - `?.` (`.field`, `.(args)`, `.[idx]`) and `??` lower safely (handling static-method receivers and JS `null`-capable interop types without conflating `null` and `undefined`). Short panic unwraps (`.?`, `!`) are forbidden; intentional traps use `expect(opt, "reason")`.
  - Optional struct fields (`email?: string`) omit absent keys in JS object literals (aligned with TS `exactOptionalPropertyTypes`). JS `null` is handled explicitly at `extern` boundaries via `JsNull[T]` / `JsNullable[T]`.
- **Recoverable errors (`Result[T, E]`) vs. unrecoverable traps (`panic`):**
  - Recoverable errors use `Result[T, E]` (`Ok(T) | Err(E)`), compiling to `{ ok: true, value: T } | { ok: false, error: E }`.
  - Postfix **`.try`** propagates `Err(E)` early (and `none` for `T?` in `U?`-returning functions). Error conversion is always explicit.
  - Unrecoverable programming bugs—out-of-bounds `xs[i]` / `xs[i] = v` (`i32`/`u32` index only; safe lookup is `xs.get(i)`), `i32`/`u32`/`bigint` division/modulo by zero, `MIN_I32 / -1`, `bigint(NaN)`, and `expect()`—trigger a controlled `panic`. Pure NORN has no `throw` / `try-catch`.
- **Matching & early exits:**
  - `match` is exhaustive at compile time (compiled via decision trees to optimal JS `switch`/`if`; guarded arms do not contribute to exhaustiveness). Enum variants in patterns are qualified (`Event::Quit`) except prelude `Ok`/`Err`/`some`/`none`.
  - `guard let pat = expr else { diverge }` and `guard cond else { diverge }` enforce diverging `else` branches.

---

## 5. Control Flow, Functions, Methods, and Scoping (ADR 0005)

- **Loops:** `for item in items`, `for i, item in items`, `for i in 0..<n` (half-open), `for i in 0..=n` (closed, wrap-safe at `MAX_I32`/`MAX_U32`), `while cond`, and `loop` (diverging `never` unless broken). No C-style 3-clause `for`. Labeled `break`/`continue` allowed; label shadowing forbidden; per-iteration closure capture guaranteed.
- **Expressions & returns:** `if` and `match` are single-expression conditionals in expression position (`if cond { a } else { b }`, `pat => expr`), eliminating ternary `?:`. All block-bodied functions require explicit `return`; only single-expression `fn(x) => expr` lambdas omit `return`.
- **Strictness & cleanup:** Strict `bool` conditions, definite assignment analysis (including before `defer` / closure capture), zero switch fallthrough, strict ban on variable shadowing (Zig-style; `_` discard exempt), bare `{ ... }` block statements allowed, and block-scoped LIFO `defer` (`defer { ... }` or `defer stmt;`, lowers to JS `try/finally`; `return`/`break`/`continue`/`.try` forbidden inside `defer`).
- **Methods:** Type-scoped static methods `fn Type::method(self, ...) -> R` callable as `x.method(...)` or `Type::method(x, ...)`, lowering to flat static JS functions `Type$method(x, ...)` (zero prototypes, zero `this`, no inheritance, full tree-shaking). No `|>` pipe operator.

---

## 6. Modules, Visibility, and `async`/`await` (ADR 0006)

- **Modules:** 1 file = 1 pure ESM module (`.js` + `.d.ts`, no CJS). Strictly acyclic import graph (compile error on cycles) plus intra-file `const` forward-reference check (zero TDZ crashes). Explicit named or namespace (`mod::item`) imports; no `import *` or `export *`.
- **Visibility:** Private by default, `pub` to export, `pub opaque type` for nominal encapsulation. Referencing a private type in a `pub` signature is a compile error. `pub import { Type }` automatically re-exports `Type`'s public static methods.
- **Async:** `async fn f(...) -> T` resolves to `T` internally, exposes call type `Promise[T]`, compiles 1:1 to JS `async function`, and composes cleanly with `Result[T, E]` (`Promise[Result[T, E]]`). Every suspension point uses postfix **`.await`**. Discarding/floating a `Promise` is a compile error (including forbidding `fn() -> Promise[T]` coercion to `fn() -> void`); no `async void`, no `Promise[Promise[T]]` (including via generics/`opaque`), and callable struct fields named `then` are forbidden.

---

## 7. JS/TS Interop & Emission Summary (ADR 0007)

- **FFI blocks:** Scoped `extern "specifier" { ... }` (ESM modules) and `extern { ... }` (JS globals), with `type Name { ... }` supporting `@new` constructors, static JS methods, instance methods (`self`), `const` static fields, and properties. `extern async fn ... -> T throws` returns `Promise[Result[T, JsError]]` (`JsError` wraps `unknown`). No untracked raw JS strings inside `.norn`.
- **Web APIs & npm:** Curated zero-cost ES + `TypedArray` + WinterCG stdlib in core; separate `norn bindgen` CLI tool (Phase 2+) generates editable `.norn` `extern` blocks from `.d.ts`.
- **JS output:** Plain V8-monomorphic objects with fixed key order, side-effect-preserving evaluation order, safe optional-field updates, `$`-prefixed compiler temporaries and mangled JS reserved words, `void 0` for `none`, `/* @__PURE__ */` on pure top-level initializers, targeted semantic optimizations, and direct `CodeBuffer` + VLQ source maps.
- **`.d.ts` output:** Direct O(file) parallel emission in Phase 3 alongside `.js`, preserving JSDoc, `readonly`/`ReadonlyArray<T>`, type-only `unique symbol` brands for `distinct`/`opaque`, `.js` relative import specifiers, and `export {};` on empty modules.

---

## 8. End-to-End Reference Example

### NORN (`user_label.norn`)

```norn
import { fetch_text } from "./http.norn";
import { parse_user } from "./codec.norn";

/// Strongly typed nominal user identifier (erased at runtime).
pub distinct type UserId = string;

pub struct User {
	id: UserId,
	name: string,
	email?: string,
}

pub enum LoadError {
	NotFound { id: UserId },
	Network { message: string },
}

/// Loads a user profile and returns its display label.
pub async fn load_label(id: UserId) -> Result[string, LoadError] {
	let raw = fetch_text("/users/" + id.inner()).await.try;
	let user = parse_user(raw).try;

	guard let some(email) = user.email else {
		return Ok(user.name);
	}

	return Ok(user.name + " <" + email + ">");
}
```

### Emitted JavaScript (`user_label.js`)

```js
import { fetch_text } from "./http.js";
import { parse_user } from "./codec.js";

export async function load_label(id) {
	const $r0 = await fetch_text("/users/" + id);
	if (!$r0.ok) return $r0;
	const raw = $r0.value;

	const $r1 = parse_user(raw);
	if (!$r1.ok) return $r1;
	const user = $r1.value;

	const email = user.email;
	if (email === void 0) {
		return { ok: true, value: user.name };
	}

	return { ok: true, value: user.name + " <" + email + ">" };
}
```

### Emitted TypeScript Declarations (`user_label.d.ts`)

```ts
declare const UserIdBrand: unique symbol;

/** Strongly typed nominal user identifier (erased at runtime). */
export type UserId = string & { readonly [UserIdBrand]: "UserId" };

export type User = {
	readonly id: UserId;
	readonly name: string;
	readonly email?: string;
};

export type LoadError =
	| { readonly tag: "NotFound"; readonly id: UserId }
	| { readonly tag: "Network"; readonly message: string };

/** Loads a user profile and returns its display label. */
export declare function load_label(
	id: UserId,
): Promise<
	| { readonly ok: true; readonly value: string }
	| { readonly ok: false; readonly error: LoadError }
>;
```
