# ADR 0004: ADTs, Non-Nesting Optionals, `Result` Errors, and Exhaustive Matching

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/03-adts-nullability-errors.md`, `specs/research/07-js-emission-and-optimization.md`, `specs/research/08-dts-emission-and-ts-compat.md`

## Context

Pure NORN code must eliminate untyped JS exceptions, `null`/`undefined` confusion, and partial case handling, while still compiling to fast, V8-friendly JavaScript and idiomatic TypeScript discriminated unions in `.d.ts`.

## Decision

1. **Algebraic Data Types (`enum`):**
   - `enum` supports unit variants, positional payloads, and inline-record payloads (`NotFound { id: UserId }`). Enum payload fields cannot be `mut`, and empty `Foo()` / `Bar {}` payloads are disallowed.
   - **JS & `.d.ts` layout:**
     - Pure unit-only enums (`enum Color { Red, Green, Blue }`) compile to bare string literals (`"Red" | "Green" | "Blue"`).
     - Enums with any payload variant compile to **uniform tagged plain JS objects** (`{ tag: "Click", x, y }`, positional payloads `{ tag: "Add", _0, _1 }`), with unit variants hoisted as `/* @__PURE__ */ Object.freeze({ tag: "Quit" })` singletons so matching compiles to a single V8 `switch (x.tag)` without `typeof` branching.
     - Optional `@tag("kind")` and `@as("...")` annotations support zero-adapter matching against external TypeScript discriminated unions. Field names colliding with the tag key, duplicate `@as` values, and `__proto__` tag/field names are compile errors.
2. **Zero-allocation nullability (`T?`) with strict `NonUndefined` soundness:**
   - Built-in optional type `T?` compiles unboxed to `T | undefined` (`none` -> `void 0`), constructed directly or via `some(x)` and matched refutably via `some(pat)` / `none`.
   - **Strict `NonUndefined` invariant:** `T?` is allowed only when `T` is statically guaranteed non-undefined—forbidding `T??` (including through aliases), `void?`, `unknown?`, `JsNullable[T]?`, `distinct`/`opaque` hiding an optional base, `email?: string?`, and instantiating a generic `T` with an undefined-capable type wherever `T?` appears. Arbitrary nesting/parametricity uses the standard generic `Option[T]` enum or `Result[T, E]`.
   - Operators `?.` (`.field`, `.(args)`, `.[idx]`) and `??` lower safely—using direct JS `?.`/`??` when `T` cannot be JS `null` and explicit `!== void 0` checks for `JsNull`/`unknown` or static-method receivers (`user?.greet()`).
   - Short panic-unwrap operators (`.?`, `!`) are forbidden; intentional panics require an explicit `expect(opt, "reason")` call.
   - JavaScript `null` is handled explicitly at `extern` boundaries via `JsNull[T]` (`T | null`) and `JsNullable[T]` (`T | null | undefined`) with explicit conversion to `T?`.
   - Structs support optional fields (`email?: string`) whose absent keys are omitted from emitted JS object literals (aligned with TS `exactOptionalPropertyTypes`).
3. **Recoverable `Result[T, E]` errors vs. unrecoverable `panic` traps:**
   - Recoverable errors in pure NORN use `Result[T, E]` (`Ok(T) | Err(E)`), compiling to `{ ok: true, value: T } | { ok: false, error: E }`.
   - Postfix **`.try`** (an ordinary `PostfixOp`, eliminating `?` vs. `?.`/`??`/prefix-unary collisions) propagates `Err(E)` early when the enclosing function returns a compatible `Result[_, E]` (and may also propagate `none` on `T?` in functions returning `U?`). Error type conversion is always explicit (no hidden `From` trait coercions).
   - Unrecoverable programming bugs trigger a controlled **`panic`** (out-of-bounds `xs[i]` / `xs[i] = v` where indices are strictly `i32`/`u32` and bounds-checked to prevent `undefined` leaks and sparse array holes; `i32`/`u32`/`bigint` division/modulo by zero and `MIN_I32 / -1`; `bigint(NaN / non-integer)`; explicit `expect()`). Non-trapping collection lookup uses `xs.get(i) -> T?` (or `xs.try_get(i) -> Result[T, OutOfBounds]`).
   - Pure NORN code has no `throw` / `try-catch`; throwing JS APIs are wrapped at the `extern` boundary (see ADR 0007).
4. **Exhaustive `match` and `guard ... else`:**
   - `match` is exhaustive at compile time (compiled via decision trees to optimal JS `switch`/`if` chains; arms with `if` guards do not contribute to exhaustiveness). Enum variants in patterns must be qualified (`Event::Quit`) except prelude `Ok`, `Err`, `some`, and `none`, so bare `Ident` is always an irrefutable variable binding.
   - `guard let pat = expr else { diverge }` (e.g., `guard let some(email) = user.email else { ... }`) and `guard cond else { diverge }` flatten precondition checks while statically verifying that the `else` branch diverges (`return`, `break`, `continue`, or `never`).

## Alternatives Considered

- **Checked `throws E` effect (Swift / MoonBit):** Avoids `{ ok: true, value }` allocation on the happy path, but TypeScript `.d.ts` has no checked exceptions (losing error types for TS library consumers) and higher-order functions require error polymorphism (`raise?`).
- **Boxed `Option[T]` ADT:** Supports arbitrary `Option[Option[T]]` nesting, but allocates wrappers on every `Some(x)` and adds friction at JS/TS boundaries.
- **Class-based variants (Gleam style):** Enables `instanceof`, but introduces runtime base-class overhead and poor TypeScript/JSON interoperability.

## Consequences

- **Positive:** 1:1 TypeScript discriminated unions and `Result` narrowing in `.d.ts`, zero boxing for `T?`, no `Option<Option<T>>` footgun, no hidden exception control flow, and uniform V8 `switch (x.tag)` dispatch.
- **Trade-offs:** `Result[T, E]` allocates a small 2-field object on the happy path unless escape-analyzed by V8 or inlined; 3-state optional values require defining a named `enum`.
