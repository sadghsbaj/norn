# NORN v1 Language Overview (Living Specification)

This document is the single source of truth for the accepted v1 language design of NORN. Rationale and rejected alternatives live in `specs/adr/0001` through `specs/adr/0008`.

---

## 1. Core Design Principles

1. **AI-first explicitness ("one clear way"):** Minimize competing syntax forms, forbid implicit conversions and hidden control flow, and keep contracts locally readable without whole-program reasoning.
2. **Guaranteed linear parsing:** Context-free one-pass lexing and LL(1)/LL(2) recursive-descent + Pratt parsing with zero backtracking.
3. **Soundness over compatibility magic:** No `any`, no implicit truthiness, no untyped JS exceptions in pure NORN, and no Turing-complete type-level programming.
4. **Honest JS performance & first-class `.d.ts`:** Zero mandatory runtime prelude, V8-monomorphic plain JS output, native `TypedArray` support, and O(file) isolated `.d.ts` declarations validated against `tsc --strict`.

---

## 2. Lexical & Syntactic Rules (ADR 0002)

- **File extension:** `.norn` (1 file = 1 module -> 1 `.js` + 1 `.d.ts`).
- **Comments:** `//` line comments, `///` item doc comments (emitted as `.d.ts` JSDoc), `//!` module doc comments. No `/* ... */` block comments.
- **Strings:** Double-quoted `"..."` strings and Zig-style `\\` line-prefixed multiline strings. No `${expr}` template interpolation and no `/.../` regex literals in the v1 lexer.
- **Declarations (keyword-led):** `fn`, `let`, `const`, `struct`, `enum`, `distinct`, `extern`, `import`, `pub` (`trait` and `impl` reserved for v1.1).
- **Anonymous functions:** `fn(x: i32) => x + 1` (single expression) or `fn(x: i32) -> i32 { return x + 1; }` (block body).
- **Generics:** Square brackets `[T]` (`Result[T, E]`, `Array[User]`, `fn map[T, U](...)`).
- **Statement termination:** Explicit `;` on statements (blocks ending in `}` take no trailing `;`). Trailing commas are allowed in all multi-line lists.
- **Control-flow headers:** Unparenthesized conditions (`if cond { ... }`, `while cond { ... }`); bare `T { ... }` struct literals are disallowed directly inside control-flow headers (wrap in parens `(T { ... })` if needed).
- **Operator precedence:** Partial-order Pratt table—mixing bitwise and arithmetic operators requires explicit parentheses; chained comparisons (`a < b < c`) are forbidden.

---

## 3. Types, Numerics, Mutability, and Generics (ADR 0003)

- **Inference boundary:** All top-level functions, methods, public constants, and exported declarations require explicit type annotations. Local `let` bindings, closures, and untyped literals infer locally.
- **Nominal core:** `struct`, `enum`, `distinct`, and `opaque` types are nominal.
  - `distinct type UserId = string;` — distinct in NORN, zero runtime cost in JS (`string`), branded with `unique symbol` in `.d.ts`.
  - `pub opaque type Token = ...;` — fields/constructors private to the defining module, nominal in `.d.ts`, zero runtime wrappers.
- **No `any`:** Untrusted/dynamic values use `unknown` and must be narrowed or validated explicitly.
- **Scalar numeric types (JS-honest):**
  - `f64` — JS `number` (IEEE-754 double, exact integers up to 2^53 - 1).
  - `i32` / `u32` — 32-bit signed/unsigned integers (`| 0`, `>>> 0`, `Math.imul`).
  - `bigint` — JS `BigInt`.
  - Untyped numeric literals adapt to the expected numeric type; conversions between concrete types are always explicit (`f64(x)`, `i32(x)`, `u32(x)`, `bigint(x)`).
- **Packed byte/binary storage:** Native JS `TypedArray`s (`Int8Array`, `Uint8Array`, `Uint8ClampedArray`, `Int16Array`, `Uint16Array`, `Int32Array`, `Uint32Array`, `Float32Array`, `Float64Array`, `BigInt64Array`, `BigUint64Array`), `ArrayBuffer`, and `DataView` are first-class zero-cost stdlib types.
- **Mutability:** Immutable by default (`let`, struct fields). Opt-in via `mut` (`let mut x`, `mut field: T`). Collections separate `ReadonlyArray[T]` and `Array[T]`. Enforced statically and emitted as `readonly` / `ReadonlyArray<T>` in `.d.ts`.
- **Generics roadmap:** Unconstrained `[T]` generics in v1 MVP; coherent nominal `trait` + `impl Trait for Type` (with orphan rule) in v1.1.

---

## 4. ADTs, Nullability, Errors, and Pattern Matching (ADR 0004)

- **Enums (ADTs):**
  - Pure unit enums (`enum Color { Red, Green }`) -> bare string literals (`"Red" | "Green"`).
  - Payload enums (`enum Event { Click { x: f64, y: f64 }, Quit }`) -> uniform tagged plain JS objects (`{ tag: "Click", x, y }`, unit variants hoisted as `/* @__PURE__ */ Object.freeze({ tag: "Quit" })`), enabling single `switch (e.tag)` dispatch and 1:1 TS discriminated unions.
  - Optional `@tag("kind")` / `@as("...")` for direct TS discriminated-union interop.
- **Nullability (`T?`):**
  - Compiles unboxed to `T | undefined` (`none` -> `undefined`).
  - Nested optionals (`T??`) are forbidden (use a named `enum` for 3-state logic).
  - `?.` and `??` compile 1:1 to JS. Short panic unwraps (`.?`, `!`) are forbidden; use explicit `expect(opt, "reason")` when trapping intentionally.
  - Optional struct fields (`email?: string`) omit absent keys in JS object literals.
  - JS `null` is handled explicitly at `extern` boundaries via `JsNull[T]` / `JsNullable[T]`.
- **Error handling (`Result[T, E]`):**
  - Built-in `Result[T, E]` (`Ok(T) | Err(E)`) compiles to `{ ok: true, value: T } | { ok: false, error: E }`.
  - Postfix `?` propagates `Err(E)` early (and `none` for `T?` in `U?`-returning functions). Error conversion is always explicit.
  - Pure NORN code cannot `throw` untyped JS exceptions.
- **Matching & early exits:**
  - `match` is exhaustive at compile time (compiled via decision trees to optimal JS `switch`/`if`) and supports `if` guards.
  - `guard let pat = expr else { diverge }` and `guard cond else { diverge }` enforce diverging `else` branches.

---

## 5. Control Flow, Functions, Methods, and Scoping (ADR 0005)

- **Loops:** `for item in items`, `for i, item in items`, `for i in 0..<n` (half-open), `for i in 0..=n` (closed), `while cond`, and `loop` (diverging `never` unless broken). No C-style 3-clause `for`. Labeled `break`/`continue` allowed; label shadowing forbidden; per-iteration closure capture guaranteed.
- **Expressions & returns:** `if` and `match` are expressions (no ternary `?:`). All block-bodied functions require explicit `return`; only single-expression `fn(x) => expr` lambdas omit `return`.
- **Strictness & cleanup:** Strict `bool` conditions, definite assignment analysis, zero switch fallthrough, strict ban on variable shadowing (Zig-style), and block-scoped LIFO `defer` (lowers to JS `try/finally`; no `return`/`break`/`continue` inside `defer`).
- **Methods:** Type-scoped static methods `fn Type::method(self: Type, ...) -> R` callable as `x.method(...)` or `Type::method(x, ...)`, lowering to flat static JS functions `Type$method(x, ...)` (no prototypes, no `this`, no inheritance, full tree-shaking). No `|>` pipe operator.

---

## 6. Modules, Visibility, and `async`/`await` (ADR 0006)

- **Modules:** 1 file = 1 pure ESM module (`.js` + `.d.ts`, no CJS). Strictly acyclic import graph (compile error on cycles). Explicit named or namespace imports; no `import *` or wildcard `export *`.
- **Visibility:** Private by default, `pub` to export, `pub opaque type` for nominal encapsulation. Referencing a private type in a `pub` signature is a compile error.
- **Async:** `async fn f(...) -> T` resolves to `T` internally, exposes call type `Promise[T]`, compiles 1:1 to JS `async function`, and composes cleanly with `Result[T, E]` (`Promise[Result[T, E]]`). Every suspension point requires `await`. Discarding/floating a `Promise` is a compile error; no `async void`, no silent `Promise[Promise[T]]` flattening.

---

## 7. JS/TS Interop & Emission Summary (ADR 0007)

- **FFI blocks:** Scoped `extern "specifier" { ... }`, `extern global { ... }`, and `extern type Name { ... }` blocks inline zero-cost at call sites. `throws` on an `extern` function wraps JS exceptions at the boundary into `Result[T, JsError]`. No untracked raw JS strings inside `.norn`.
- **Web APIs & npm:** Curated zero-cost ES + `TypedArray` + WinterCG stdlib in core; separate `norn bindgen` CLI tool (Phase 2+) generates editable `.norn` `extern` blocks from `.d.ts`.
- **JS output:** Plain V8-monomorphic objects with fixed key order, explicit field-copy updates (no `{ ...spread }`), `/* @__PURE__ */` on pure top-level initializers, targeted semantic optimizations only, and direct `CodeBuffer` + VLQ source maps.
- **`.d.ts` output:** Direct O(file) isolated emission alongside `.js`, preserving JSDoc, `readonly`/`ReadonlyArray<T>`, `.js` relative import specifiers, and `export {};` on empty modules.

---

## 8. End-to-End Reference Example

### NORN (`user_label.norn`)

```norn
import { fetch_text } from "./http.norn";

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
	let raw = await fetch_text("/users/" + string(id))?;
	let user = parse_user(raw)?;

	guard let email = user.email else {
		return Ok(user.name);
	}

	return Ok(user.name + " <" + email + ">");
}
```

### Emitted JavaScript (`user_label.js`)

```js
import { fetch_text } from "./http.js";

export async function load_label(id) {
	const _r0 = await fetch_text("/users/" + id);
	if (!_r0.ok) return _r0;
	const raw = _r0.value;

	const _r1 = parse_user(raw);
	if (!_r1.ok) return _r1;
	const user = _r1.value;

	const email = user.email;
	if (email === undefined) {
		return { ok: true, value: user.name };
	}

	return { ok: true, value: user.name + " <" + email + ">" };
}
```

### Emitted TypeScript Declarations (`user_label.d.ts`)

```ts
declare const UserIdBrand: unique symbol;

/** Strongly typed nominal user identifier (erased at runtime). */
export type UserId = string & { readonly [UserIdBrand]: true };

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
