# ADR 0005: Control Flow, Explicit Returns, Static Type Methods, and Strict Scoping

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/04-control-flow-and-functions.md`

## Context

To keep NORN predictable for AI agents and simple to lower to fast JavaScript, control flow must follow "one clear way", avoid hidden transfers or implicit conversions, and avoid OOP/JS `this` hazards.

## Decision

1. **Intent-separated loops without C-style 3-clause `for`:**
   - `for item in items`, `for i, item in items`, `for i in 0..<n` (half-open), and `for i in 0..=n` (closed) handle deterministic iteration and lower directly to tight JS `for` loops without iterator allocations.
   - `while cond { ... }` handles predicate loops.
   - `loop { ... }` handles explicit infinite loops and types as diverging (`never`) unless exited by `break`.
   - Labeled `break` and `continue` are supported; label shadowing is a compile error. Loop bindings have per-iteration closure capture semantics.
2. **Expression conditionals with explicit function returns:**
   - `if` and `match` are expressions, eliminating the ternary operator `?:`. Multi-statement expression branches lower to hoisted temporary variables in JS (zero IIFE closure allocation).
   - Function and block bodies (`{ ... }`) **always require an explicit `return`** to return a value; implicit tail-expression returns are disallowed (preventing Rust's trailing-semicolon return-type pitfall). Single-expression lambdas (`fn(x) => expr`) are the sole implicit-return form.
3. **Zero hidden control flow & deterministic cleanup:**
   - All conditions require strict `bool` (no truthiness).
   - `match` has no implicit fallthrough.
   - Block-scoped LIFO `defer { ... }` / `defer stmt;` lowers directly to JS `try { ... } finally { ... }`. `return`, `break`, and `continue` are forbidden inside `defer`.
   - Definite assignment analysis ensures local variables are initialized on every path before use.
4. **Strict ban on variable shadowing (Zig-style):**
   - Redeclaring a variable name that is already visible in the same or an enclosing function scope is a compile error.
5. **Type-scoped static methods (MoonBit-style), no OOP classes, no `|>`:**
   - Functions may be scoped to a type in its defining module via `fn Type::name(self: Type, ...) -> R` and invoked as either `x.name(...)` or `Type::name(x, ...)`.
   - Methods lower to flat static JS function calls (`Type$name(x, ...)`): zero prototype chains, zero JS `this` binding bugs, no inheritance, and full bundler tree-shaking.
   - No `|>` pipe operator is included (avoiding two competing chaining styles alongside dot-calls).

## Alternatives Considered

- **Unified `for` (Odin / Go):** Uses one keyword instead of three, but overloads multiple syntactic forms and loses explicit `loop` divergence typing.
- **Implicit tail-expression returns (Rust / Gleam / MoonBit):** Slightly more concise, but couples `;` presence to block return types and obscures exit points for AI agents.
- **Plain functions + `|>` pipe (Gleam / Odin):** Creates a stylistic clash with JS `extern type` dot-methods (`arr.map(...)` vs. `array.map(arr, ...)`).
- **Allowing variable shadowing (Rust / Gleam):** Convenient for immutable rebinding chains, but increases silent masking bugs during AI edits.

## Consequences

- **Positive:** Clear single-purpose loop forms with fast JS lowering, unmistakable `0..<n`/`0..=n` ranges, zero `?:` duplication, zero `this` hazards, and unambiguous variable identity within every function.
- **Trade-offs:** Slightly more explicit naming when transforming values without shadowing; explicit `return` required at the end of non-void functions.
