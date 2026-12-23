# ADR 0004: ADTs, Non-Nesting Optionals, `Result` Errors, and Exhaustive Matching

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/03-adts-nullability-errors.md`, `specs/research/07-js-emission-and-optimization.md`, `specs/research/08-dts-emission-and-ts-compat.md`

## Context

Pure NORN code must eliminate untyped JS exceptions, `null`/`undefined` confusion, and partial case handling, while still compiling to fast, V8-friendly JavaScript and idiomatic TypeScript discriminated unions in `.d.ts`.

## Decision

1. **Algebraic Data Types (`enum`):**
   - `enum` supports unit variants, positional payloads, and inline-record payloads (`NotFound { id: UserId }`).
   - **JS & `.d.ts` layout:**
     - Pure unit-only enums (`enum Color { Red, Green, Blue }`) compile to bare string literals (`"Red" | "Green" | "Blue"`).
     - Enums with any payload variant compile to **uniform tagged plain JS objects** (`{ tag: "Click", x, y }`), with unit variants hoisted as `/* @__PURE__ */ Object.freeze({ tag: "Quit" })` singletons so matching compiles to a single V8 `switch (x.tag)` without `typeof` branching.
     - Optional `@tag("kind")` and `@as("...")` annotations support zero-adapter matching against external TypeScript discriminated unions.
2. **Zero-allocation nullability (`T?`) without `T??`:**
   - Built-in optional type `T?` compiles unboxed to `T | undefined` (`none` -> `undefined`).
   - **Nested optionals (`T??`) are a compile error.** Three-state semantics must use an explicit named `enum`, eliminating ReScript-style `Option<Option<T>>` runtime boxing.
   - Operators `?.` (optional chaining) and `??` (fallback) compile 1:1 to JS `?.` and `??`.
   - Short panic-unwrap operators (`.?`, `!`) are forbidden; intentional panics require an explicit `expect(opt, "reason")` call.
   - JavaScript `null` is handled explicitly at `extern` boundaries via `JsNull[T]` (`T | null`) and `JsNullable[T]` (`T | null | undefined`) with explicit conversion to `T?`.
   - Structs support optional fields (`email?: string`) whose absent keys are omitted from emitted JS object literals (aligned with TS `exactOptionalPropertyTypes`).
3. **First-class `Result[T, E]` error handling:**
   - Recoverable errors in pure NORN use `Result[T, E]` (`Ok(T) | Err(E)`), compiling to `{ ok: true, value: T } | { ok: false, error: E }`.
   - Postfix `?` propagates `Err(E)` early when the enclosing function returns a compatible `Result[_, E]` (and may also propagate `none` on `T?` in functions returning `U?`). Error type conversion is always explicit (no hidden `From` trait coercions).
   - Untyped JS `throw` is forbidden in pure NORN code; throwing JS APIs are wrapped at the `extern` boundary (see ADR 0007).
4. **Exhaustive `match` and `guard ... else`:**
   - `match` is exhaustive at compile time (compiled via decision trees to optimal JS `switch`/`if` chains) and supports `if` pattern guards.
   - `guard let pat = expr else { diverge }` and `guard cond else { diverge }` flatten precondition checks while statically verifying that the `else` branch diverges (`return`, `break`, `continue`, or `never`).

## Alternatives Considered

- **Checked `throws E` effect (Swift / MoonBit):** Avoids `{ ok: true, value }` allocation on the happy path, but TypeScript `.d.ts` has no checked exceptions (losing error types for TS library consumers) and higher-order functions require error polymorphism (`raise?`).
- **Boxed `Option[T]` ADT:** Supports arbitrary `Option[Option[T]]` nesting, but allocates wrappers on every `Some(x)` and adds friction at JS/TS boundaries.
- **Class-based variants (Gleam style):** Enables `instanceof`, but introduces runtime base-class overhead and poor TypeScript/JSON interoperability.

## Consequences

- **Positive:** 1:1 TypeScript discriminated unions and `Result` narrowing in `.d.ts`, zero boxing for `T?`, no `Option<Option<T>>` footgun, no hidden exception control flow, and uniform V8 `switch (x.tag)` dispatch.
- **Trade-offs:** `Result[T, E]` allocates a small 2-field object on the happy path unless escape-analyzed by V8 or inlined; 3-state optional values require defining a named `enum`.
