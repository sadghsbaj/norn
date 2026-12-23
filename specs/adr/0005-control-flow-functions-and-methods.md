# ADR 0005: Control Flow, Explicit Returns, Static Type Methods, and Strict Scoping

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/04-control-flow-and-functions.md`

## Context

To keep NORN predictable for AI agents and simple to lower to fast JavaScript, control flow must follow "one clear way", avoid hidden transfers or implicit conversions, and avoid OOP/JS `this` hazards.

## Decision

1. **Intent-separated loops without C-style 3-clause `for`:**
   - `for item in items`, `for i, item in items`, `for i in 0..<n` (half-open), and `for i in 0..=n` (closed) handle deterministic iteration and lower directly to tight JS `for` loops without iterator allocations. Closed `a..=b` lowering uses an exit check `if (i === b) break;` to prevent `i32`/`u32` wrap-around infinite loops at `MAX_I32`/`MAX_U32`, and collection loops re-check `.length` per iteration when mutated.
   - `while cond { ... }` handles predicate loops.
   - `loop { ... }` handles explicit infinite loops and types as diverging (`never`) unless exited by `break`.
   - Labeled `break` and `continue` are supported; label shadowing is a compile error. Loop bindings have per-iteration closure capture semantics.
2. **Single-expression conditionals with explicit function returns:**
   - In expression position, `if` (`if cond { expr } else { expr }`) and `match` (`pat => expr`) take single-expression branches, eliminating the ternary operator `?:` while keeping `return` unambiguous and avoiding block-expression semicolon pitfalls. Multi-statement conditional initialization uses statement-form `if`/`match` paired with definite assignment (`let msg: string; ...`).
   - Function and block bodies (`{ ... }`) **always require an explicit `return`** to return a value; implicit tail-expression returns are disallowed. Single-expression lambdas (`fn(x) => expr`) are the sole implicit-return form.
3. **Zero hidden control flow & deterministic cleanup:**
   - All conditions require strict `bool` (no truthiness). Bare `{ ... }` block statements are permitted for local scoping and `defer` boundaries.
   - `match` has no implicit fallthrough.
   - Block-scoped LIFO `defer` (`defer { ... }` or `defer stmt;` where `stmt` is an assignment or expression statement) lowers directly to JS `try { ... } finally { ... }`. `return`, `break`, `continue`, and `.try` are forbidden inside `defer`.
   - Definite assignment analysis ensures local variables are initialized on every path before use, including before any `defer` or closure that reads them (assignments inside `defer` do not satisfy outer definite assignment).
4. **Strict ban on variable shadowing (Zig-style):**
   - Redeclaring a variable name that is already visible in the same or an enclosing function scope is a compile error. Standalone `_` discard bindings (`let _ = expr;`, `for _, x in ...`, `_: T`) are exempt.
5. **Type-scoped static methods (MoonBit-style), no OOP classes, no `|>`:**
   - Functions may be scoped to a type in its defining module via `fn Type::name(self, ...) -> R` (or `fn Box[T]::map[U](self, ...) -> Box[U]`) and invoked as either `x.name(...)` or `Type::name(x, ...)`.
   - Methods lower to flat static JS named exports (`Type$name(x, ...)`, using `$`-prefixed local import aliases on cross-module name collisions): zero prototype chains, zero JS `this` binding bugs, no inheritance, and full bundler tree-shaking. Re-exporting a type (`pub import { Type }`) automatically re-exports its public static methods.
   - No `|>` pipe operator is included (avoiding two competing chaining styles alongside dot-calls).

## Alternatives Considered

- **Unified `for` (Odin / Go):** Uses one keyword instead of three, but overloads multiple syntactic forms and loses explicit `loop` divergence typing.
- **Implicit tail-expression returns (Rust / Gleam / MoonBit):** Slightly more concise, but couples `;` presence to block return types and obscures exit points for AI agents.
- **Plain functions + `|>` pipe (Gleam / Odin):** Creates a stylistic clash with JS `extern type` dot-methods (`arr.map(...)` vs. `array.map(arr, ...)`).
- **Allowing variable shadowing (Rust / Gleam):** Convenient for immutable rebinding chains, but increases silent masking bugs during AI edits.

## Consequences

- **Positive:** Clear single-purpose loop forms with fast JS lowering, unmistakable `0..<n`/`0..=n` ranges, zero `?:` duplication, zero `this` hazards, and unambiguous variable identity within every function.
- **Trade-offs:** Slightly more explicit naming when transforming values without shadowing; explicit `return` required at the end of non-void functions.
