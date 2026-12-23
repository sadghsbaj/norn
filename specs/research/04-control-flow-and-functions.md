# 04 — Control Flow, Loops, Functions, and "One Way" Discipline

> Neutral research input for NORN's language specification. No design decisions are made here.

## 1. Findings from References

### 1.1 Loop Constructs, Ranges & Labels

| Language | Loop Forms | Range Syntax | Labeled `break`/`continue` | Loop-as-Expression |
|---|---|---|---|---|
| **Odin** | Unified `for` only (`for init; cond; post`, `for cond`, `for`, `for x in ...`) | `a..<b` (half-open), `a..=b` (closed); `#reverse` directive | Yes (`label: for`, `break label`, also on `if`/blocks) | No |
| **Go** | Unified `for` only (`for init; cond; post`, `for cond`, `for`, `for k, v := range x`) | `for i := range n` (`0..n-1`, Go 1.22+); iterator funcs `yield` (Go 1.23+) | Yes (`Label: for`, `break`/`continue Label`) | No |
| **Zig** | `while` (with optional continue-expr, optional/error capture) and `for` (slices/arrays/ranges, multi-object zip) | `0..5` (half-open), `0..` (unbounded zip index) | Yes (`lbl: while`, `break :lbl val`, also labeled `switch` + `continue :sw`) | Yes (`break val` / `else val`) |
| **Rust** | `loop`, `while` / `while let`, `for pat in iter`, labeled blocks | `a..b` (half-open), `a..=b` (closed), partial `a..`/`..b`/`..` | Yes (`'lbl: loop`, `break 'lbl val`) | `loop` & labeled blocks only |
| **Swift** | `for-in`, `while`, `repeat-while` | `a..<b` (half-open), `a...b` (closed), one-sided `a...`/`..<b` | Yes (`lbl: while`, `break`/`continue lbl`, also on `if`/`switch`) | No |
| **MoonBit** | `while`, C-style `for` (immutable loop vars + simultaneous update), `for x in iter` | `a..<b`, `a..<=b`, `a>..b`, `a>=..b` (ascending & descending) | Yes (`lbl~: while`, `break lbl~ val`, labeled blocks; unlabeled `break` inside labeled loop deprecated) | Yes (`break val` / `nobreak val`) |
| **Gleam** | None (recursion + tail-call optimization + stdlib higher-order functions) | None built-in | N/A | N/A |

- **Unified `for` rationale:** Odin (`refs/languages/odin/content/docs/faq.md`, *Why does Odin not have a `while` statement?*) and Go (`refs/languages/go/doc/go_spec.html`, `#For_statements`) omit `while` because optional semicolons let `for cond {}` and `for {}` cover predicate and infinite loops with one keyword.
- **Explicit split rationale:** Rust (`refs/languages/rust/src/expressions/loop-expr.md`) separates `loop` so the type checker knows an infinite loop without `break` diverges (`!`), and restricts `for` to `IntoIterator` (no C-style 3-clause loop). Zig (`refs/languages/zig/doc/langref/test_for.zig`) restricts `for` to bounded multi-object iteration (`for (items, 0..) |e, i|`) and uses `while` for general conditions and nullable/error streams (`refs/languages/zig/doc/langref.html.in`, `while`).
- **Functional loop discipline:** MoonBit's C-style `for` binds immutable loop variables updated simultaneously, and supports `continue expr1, expr2` to pass next-iteration state explicitly (`refs/languages/moonbit/next/language/fundamentals.md`, *For Loop*). Gleam relies solely on recursion + TCO (`refs/languages/gleam-tour/src/content/chapter2_flow_control/lesson05_recursion/en.html`, `lesson06_tail_calls/en.html`).

### 1.2 Expression-Oriented vs. Statement-Oriented Design

| Language | `if` / `switch` (`match`) as Expressions | Function Return Model | Ternary Operator | Early-Exit `guard` |
|---|---|---|---|---|
| **Odin** | Statements only | Explicit `return` (naked `return` allowed with named results) | Two forms: `x if cond else y` and `cond ? x : y` | No |
| **Go** | Statements only | Explicit `return` (naked `return` allowed with named results) | None | No |
| **Zig** | Expressions (`if`, `switch`, `while`, `for`, labeled blocks) | Explicit `return` (blocks return via `break :blk val`) | Eliminated (`if (c) a else b`) | No |
| **Rust** | Expressions (`if`, `match`, blocks, `loop`) | Implicit tail expression (no `;`) + explicit `return` for early exit | Eliminated (`if c { a } else { b }`) | `let ... else { diverge }` |
| **Swift** | Expressions (`if`, `switch` in single-expr branches) | Explicit `return`; implicit return for single-expression functions/closures | Kept (`a ? b : c`) | Yes (`guard cond else { exit }`) |
| **MoonBit** | Expressions (`if`, `match`, blocks, `for`/`while` with `nobreak`) | Implicit tail expression + explicit `return` | Eliminated (`if c { a } else { b }`) | Yes (`guard cond else { ... }`, `guard!`) |
| **Gleam** | Fully expression-oriented (`case`, blocks; no `if` keyword) | Implicit tail expression only (no `return` keyword) | None | `use` / `case` |

- **Ternary elimination:** Zig (`refs/languages/zig/doc/langref/test_if.zig`), Rust (`refs/languages/rust/src/expressions/if-expr.md`), and MoonBit (`refs/languages/moonbit/next/language/fundamentals.md`, *Conditional Expressions*) eliminate `?:` by making `if` an expression. Odin keeps two ternary syntaxes (`refs/languages/odin/content/docs/overview.md`, *Ternary operators*); Go omits ternaries completely.
- **Exhaustiveness & no implicit fallthrough:** Odin, Go, Zig, Rust, Swift, MoonBit, and Gleam all reject C-style implicit switch fallthrough. Odin and Go require explicit `fallthrough`; Swift requires explicit `fallthrough` (`refs/languages/swift/TSPL.docc/LanguageGuide/ControlFlow.md`); Zig, Rust, MoonBit, and Gleam have no fallthrough and enforce exhaustiveness (Odin enforces exhaustiveness on enums/unions unless `#partial switch`, `refs/languages/odin/content/docs/overview.md`).
- **Flattening indentation:** Swift (`refs/languages/swift/TSPL.docc/LanguageGuide/ControlFlow.md`, *Early Exit*) and MoonBit (`refs/languages/moonbit/next/language/fundamentals.md`, *Guard Statement*) provide `guard` to enforce preconditions and bind unwrapped values into the enclosing scope without rightward drift.

### 1.3 Zero Hidden Control Flow, Coercions & `defer`

| Language | Condition Type | Numeric Coercions | `defer` / `errdefer` | Switch Fallthrough |
|---|---|---|---|---|
| **Odin** | Strict `bool` | None (untyped constants adapt); explicit `cast(T)` / `T(x)` / `transmute` | Block-scoped LIFO `defer` (cannot mutate return) | Explicit `fallthrough` only |
| **Go** | Strict `bool` | None (untyped constants adapt); explicit `T(x)` | Function-scoped LIFO `defer` (args eval'd eagerly; can mutate named returns) | Explicit `fallthrough` only |
| **Zig** | `bool`, `?T` (`\|v\|`), `E!T` (`\|v\| else \|e\|`) | Lossless widening only (e.g., `u53`→`f64`); explicit `@intCast`, `@floatFromInt`, `@bitCast` | Block-scoped LIFO `defer` + `errdefer` | None (exhaustive) |
| **Rust** | Strict `bool` (+ `if let` / `let` chains) | None for numerics; restricted non-numeric coercions (`&mut T`→`&T`, deref) + explicit `as` | None (RAII `Drop` destructors) | None (exhaustive `match`) |
| **Swift** | Strict `bool` (+ `if let` optional binding) | None; explicit initializers `Double(x)` | Block-scoped LIFO `defer` | Explicit `fallthrough` only |
| **MoonBit** | Strict `bool` (+ `is` pattern expr) | None; explicit conversion methods | Block-scoped LIFO `defer` + `errdefer` (forbids `return`/`break`/`continue`) | None (`match` exhaustiveness warning) |
| **Gleam** | Strict `Bool` (via `case`) | None (separate `+` vs `+.`, explicit `int.to_float`) | None (immutable/functional; `use` for cleanup) | None (exhaustive `case`) |

- **Strict `bool` conditions (no truthiness):** All seven reference languages reject non-boolean values in `if`/`while` conditions (e.g., Swift explicitly errors on `if i {}`, `refs/languages/swift/TSPL.docc/LanguageGuide/TheBasics.md`; Odin requires `bool` even in ternaries, `refs/languages/odin/content/docs/overview.md`; Go/Rust/MoonBit/Gleam require `bool`; Zig permits only `bool`, `?T` with `|val|` capture, or `E!T` with `|val| else |err|`, `refs/languages/zig/doc/langref/test_if.zig`).
- **Coercions & casts:**
  - **No implicit numeric conversion:** Odin (`refs/languages/odin/content/docs/faq.md`, *Why does Odin not have implicit numeric type conversions?*), Go (`refs/languages/go/doc/go_spec.html`, `#Conversions`), Rust (`refs/languages/rust/src/type-coercions.md`), Swift, and Gleam forbid implicit numeric conversions between concrete types (Odin/Go allow untyped numeric constants to adapt to a target type).
  - **Lossless-only coercion:** Zig permits implicit coercion only when guaranteed lossless and unambiguous (e.g., widening integers, `i54`/`u53` to `f64`), requiring named builtin casts (`@intCast`, `@floatFromInt`, `@bitCast`, `@truncate`) for any lossy/unsafe conversion (`refs/languages/zig/doc/langref.html.in`, *Casting*).
- **`defer` semantics:**
  - **Block-scoped LIFO:** Odin (`refs/languages/odin/content/docs/overview.md`, *`defer` statement*), Zig (`refs/languages/zig/doc/langref.html.in`, *defer* + *errdefer*), Swift (`refs/languages/swift/TSPL.docc/LanguageGuide/ControlFlow.md`, *Deferred Actions*), and MoonBit (`refs/languages/moonbit/next/language/fundamentals.md`, *`defer` and `errdefer` expressions*). All disallow `return` (and MoonBit disallows `break`/`continue`) inside `defer`.
  - **Function-scoped LIFO:** Go (`refs/languages/go/doc/go_spec.html`, `#Defer_statements`) evaluates arguments immediately at the `defer` statement, runs deferred calls at function exit, and allows deferred closures to mutate named return values.
  - **Typed resource disposal (`using` / `await using`):** C# (`refs/languages/csharp/standard/statements.md` §13.14) binds read-only `IDisposable` / `IAsyncDisposable` resources via scoped `using` statements or block-scoped `using` declarations (disposed LIFO at scope exit via `try/finally`), offering a typed alternative to arbitrary `defer` actions.
- **Definite assignment analysis:** C# (`refs/languages/csharp/standard/variables.md` §9.4) uses static flow analysis to prove every local variable (and individual struct field) is assigned on all control-flow paths before any read, preventing uninitialized-read bugs without forcing dummy default initializers.

### 1.4 Functions, Closures, Parameters, Methods & Shadowing

| Language | Closures | Named / Labeled Args | Default Args | Methods vs. Plain Functions | Variable Shadowing |
|---|---|---|---|---|---|
| **Odin** | Non-capturing `proc` literals only | Optional named args (`f(x=1)`); positional cannot follow named | Compile-time constants only | Plain `proc` only; no methods, no UFCS | Allowed (`x := x` idiom for mutable copy of immutable param; `-vet` warns otherwise) |
| **Go** | Capturing `func` literals | No | No | Receiver methods `func (p *T) M()` in same package | Allowed in inner blocks; forbidden in same block |
| **Zig** | No capturing closures | No (struct literal options idiom) | No (struct field defaults instead) | `fn` inside `struct`/`enum`/`union` namespace (`x.m()`) | **Strictly forbidden** across enclosing scopes |
| **Rust** | Capturing `\|x\| ...` (inferred borrow / `move`) | No | No | `impl T` & trait methods with auto-ref/deref lookup | Allowed freely (same block & inner blocks) |
| **Swift** | Capturing `{ x in ... }` + `$0` + trailing closures | Required by default (`label param: T`, `_` to omit) | Yes (any expression) | Methods on `struct`/`class`/`enum` + `extension` | Allowed in inner scopes |
| **MoonBit** | Capturing `fn(...)` & arrow `x => ...` (effects inferred only on arrows) | Opt-in `label~ : T`, call as `label=v` or shorthand `label~` | Yes (evaluated per call; `label? : T` wraps `Option`) | Type-scoped functions `fn T::m(self: T)` callable as `x.m()` or `T::m(x)` | Allowed for `let`; **forbidden** for block/loop labels (`E0036`) |
| **Gleam** | Capturing `fn(x) { ... }` | Optional external labels (`label name: T`), shorthand `label:` | No | Plain module functions + pipe `\|>` | Allowed via re-`let` (immutable rebinding) |

- **Odin's anti-method / anti-UFCS rationale:** `refs/languages/odin/content/docs/faq.md` argues methods create a "rabbit hole" (inheritance, visibility, dispatch, dialects of `foo(&x)` vs `x.foo()`) and UFCS is ambiguous when a struct has a field with the same name as a procedure.
- **MoonBit's middle ground:** Methods are ordinary top-level functions namespaced by type (`fn Type::method(self: Type)`), defined in the type's package, callable via `x.method()` or `Type::method(x)`, avoiding inheritance/classes while enabling dot-autocomplete and per-type overloading (`refs/languages/moonbit/next/language/methods.md`).
- **Gleam's pipe & zero-cost labels:** `|>` passes the LHS as the first argument to plain functions (`refs/languages/gleam-tour/src/content/chapter1_functions/lesson06_pipelines/en.html`), and labeled arguments compile away with zero runtime object/dictionary allocation (`lesson07_labelled_arguments/en.html`).

## 2. AI-First, Explicitness & Performance Signals

- **"One way" reduces token entropy and dialect drift:** Languages with a single canonical form for loops (Odin/Go `for`), conditionals (Zig/Rust/MoonBit `if`-expression without ternary), and conversions (explicit casts only) shrink the grammar surface an LLM must choose from and prevent mixed styles within one codebase.
- **Explicit top-level signatures, inferred locals:** MoonBit mandates explicit parameter/return types on top-level `fn` while inferring local functions (`refs/languages/moonbit/next/language/fundamentals.md`), matching Rust/Zig/Go/Odin. This keeps `.d.ts` emission deterministic, fast (no whole-program type inference), and gives AI agents local context without reading function bodies.
- **Zero-cost JS loop lowering:** `for` over integer ranges (`0..<n`) and indexed arrays lowers directly to JS `for (let i = 0; i < n; i++)`, which V8/JSC optimize into tight unboxed loops. By contrast, Rust-style `Iterator` objects or Gleam-style tail recursion incur allocation/call overhead unless the compiler performs aggressive fusion or tail-call-to-loop lowering (ES engines largely lack PTC/TCO).
- **JS `try/finally` cost for `defer`:** Block-scoped `defer` (Odin/Zig/Swift/MoonBit) maps cleanly to JS `try { ... } finally { ... }` per scope, with zero runtime closure stack (unlike Go's function-scoped `defer`). However, emitting `try/finally` around hot inner loops can inhibit JIT optimizations in older engines and adds nesting; `errdefer` maps to `try { ... } catch (e) { cleanup(); throw e; }`.
- **Expression-oriented lowering to JS:** JS `if`/`switch` are statements. Simple `if (c) a else b` lowers cleanly to JS `c ? a : b`, whereas multi-statement expression blocks (`let x = if cond { ... } else { ... }`) require either hoisting a temporary `let x; if (cond) { ... x = ...; }` (zero allocation, fast) or an IIFE (closure allocation).
- **Named/labeled arguments & `.d.ts`:** Compile-time reordering of labeled arguments (Odin/Swift/Gleam/MoonBit) has zero runtime cost in NORN-to-NORN calls—unlike JS options objects `{ width, height }` which allocate. For JS/TS callers, positional parameters with clear `.d.ts` parameter names (or an explicit options-struct convention) preserve zero-overhead ABI.

## 3. Traps & Anti-Patterns to Avoid

- **Loop variable capture bug (Go pre-1.22):** Sharing one mutable loop variable across iterations caused closures created inside loops to observe the final value (`refs/languages/go/doc/go_spec.html`, `#For_clause`). JS `let` in `for (let i = ...)` creates per-iteration bindings; NORN must ensure closures capturing loop variables have per-iteration semantics.
- **Function-scoped `defer` traps (Go):** Running `defer` at function exit rather than block exit causes resource leaks inside loops (`for ... { defer close() }` accumulates until function return) and hidden return-value mutation via named results (`refs/languages/go/doc/go_spec.html`, `#Defer_statements`).
- **Redundant syntax & shorthand proliferation:** Odin's dual ternaries (`a if c else b` and `c ? a : b`) and dual casts (`cast(T)x` and `T(x)`), Swift's layered closure shorthands (`{ a, b in }`, `$0`, trailing closures, autoclosures; `refs/languages/swift/TSPL.docc/LanguageGuide/Closures.md`), and MoonBit's now-deprecated `_` partial application (`refs/languages/moonbit/next/language/fundamentals.md`) all create multiple ways to write the same construct, weakening "one way" discipline.
- **Implicit method lookup complexity:** Rust's multi-step auto-deref / auto-ref method resolution can silently dispatch to a `&self` trait method over an inherent `&mut self` method (`refs/languages/rust/src/expressions/method-call-expr.md`).
- **Unlabeled `break` ambiguity:** Mixing `switch` and `for` with unlabeled `break` (Go/Odin/Swift) makes it easy to break the wrong construct. MoonBit deprecates unlabeled `break`/`continue` inside labeled loops and forbids label shadowing (`E0036`, `refs/languages/moonbit/next/language/fundamentals.md`).
- **Unrestricted shadowing vs. over-strict shadowing:** Unrestricted shadowing (Rust/MoonBit/Gleam) lets AI or humans silently mask an outer variable or bug; Zig's absolute ban on shadowing (`refs/languages/zig/doc/langref.html.in`, *Shadowing*) prevents bugs but forces noisy renames (`x2`, `x_trimmed`) when transforming immutable values.
- **Implicit truthiness & fallthrough:** Both are major bug sources in C/JS; every modern reference language in this survey eliminates them.

## 4. Design Options & Trade-offs for NORN

### 4.1 Loop Constructs & Ranges

| Option | Design | Pros | Cons |
|---|---|---|---|
| **A. Unified `for` (Odin/Go)** | Single `for` keyword: `for`, `for cond`, `for x in iter`, optional `for i := 0; i < n; i += 1` | Minimal keywords; one loop construct; clean JS `for`/`while` lowering | `for` overloads 3–4 syntactic shapes; infinite loop divergence less obvious than `loop` |
| **B. Explicit `for` + `while` (+ `loop`) (Rust/Zig/MoonBit)** | `for x in range/collection` for iteration; `while cond` for predicates; optional `loop` for infinite | Each keyword states intent unambiguously; eliminates C-style 3-clause loop bugs; `loop` cleanly types divergence | 2–3 loop keywords instead of 1 |
| **C. Strict `for..in` + `while` (No C-style 3-clause)** | Only `for x in 0..<n` / `for x, i in arr` and `while cond` (or `loop`) | Eliminates off-by-one/mutation bugs in 3-clause headers; compiles directly to fast JS `for` | Complex multi-index/step loops require `while` or range helpers |

- **Range syntax options:**
  - **Option R1 (`0..<n` half-open, `0..=n` closed — Odin/Swift/MoonBit):** Visually unmistakable whether the upper bound is excluded (`<`) or included (`=`); avoids Rust/Zig `..` ambiguity.
  - **Option R2 (`0..n` half-open, `0..=n` closed — Rust/Zig):** Shorter and ubiquitous in Rust/Zig, but `..` is less self-documenting to readers/LLMs than `..<`.

### 4.2 Expression vs. Statement Model & Returns

| Option | Design | Pros | Cons |
|---|---|---|---|
| **A. Full expression-oriented (Rust/MoonBit)** | `if`, `match`, blocks return last expression; implicit tail return + explicit `return`; no ternary | Eliminates `?:`; concise value initialization (`const x = if ...`); composable | Semicolon presence/absence changes block type (Rust's `;` footgun); multi-statement exprs need temp-var hoisting in JS |
| **B. Statement-oriented + `if`/`match` expressions (Zig/Swift hybrid)** | Statements require explicit `return`; `if`/`match` are expressions (no ternary); no implicit tail return on multi-statement functions | Explicit `return` makes every exit point visible; zero `;` ambiguity; clean JS mapping | Slightly more verbose in short functions/closures |
| **C. Pure statement-oriented (Go/Odin)** | `if`/`switch` are statements; explicit `return` only; either no ternary (Go) or single ternary | 1-to-1 correspondence with JS statements; simplest compiler & lowering | Forces mutable uninitialized `let x; if ... { x = ... }` or ternary operator |

### 4.3 Cleanup & Control Transfer (`defer`, `guard`, Labels)

- **Cleanup options:**
  - **Option D1: Block-scoped `defer` (Odin/Swift/Zig/MoonBit)** — LIFO on scope exit, forbids `return`/`break`/`continue` inside `defer`; lowers to JS `try/finally`. Predictable, zero hidden closure stack.
  - **Option D2: Block-scoped `defer` + `errdefer` (Zig/MoonBit)** — Adds error-path-only cleanup; pairs well with explicit error propagation (`try`/`?`).
  - **Option D3: No `defer` (typed `using` / `try/finally`)** — Rely on explicit `try/finally` or scoped resource declarations (`using` / `await using`, as in C# `statements.md` §13.14 and JS TC39 Explicit Resource Management). Avoids arbitrary deferred-statement control flow, but requires resources to implement a disposal protocol rather than wrapping ad-hoc cleanup lambdas.
- **Early-exit `guard`:** Including `guard cond else { return/break }` (Swift/MoonBit) flattens nested checks, at the cost of a second conditional keyword alongside `if`.
- **Labels:** Supporting labeled `break`/`continue` on loops (and optionally blocks) while forbidding label shadowing (MoonBit `E0036`) and disallowing `goto` prevents unstructured jumps while keeping nested-loop exits clean (maps directly to JS labeled `break`/`continue`).

### 4.4 Functions, Parameters, Methods & Shadowing

- **Methods vs. Functions:**
  - **Option M1: Plain functions + pipe `|>` (Gleam/Odin-inspired)** — Zero method-resolution rules, no `this` binding hazards in JS, clean tree-shaking. Less familiar to TS/JS developers expecting `arr.map(...)`.
  - **Option M2: Type-scoped methods `fn Type::name(self: Type)` (MoonBit/Zig-inspired)** — Dot-call `x.name()` compiles to static function call `Type_name(x)` (no JS prototype/class overhead, no `this` bugs, full tree-shaking), no inheritance. Requires clear rules for JS/TS interop types.
  - **Option M3: Class/struct methods (Swift/TS-aligned)** — Closest `.d.ts` and JS class ergonomics, but reintroduces `this`, OOP complexity, and dialect splits.
- **Named/labeled & default arguments:**
  - **Option P1: Positional only (Rust/Go/Zig)** — Simplest grammar and 1-to-1 JS call ABI; uses struct literals for multi-option APIs.
  - **Option P2: Optional named arguments + compile-time/const defaults (Odin/Gleam/MoonBit)** — Self-documenting calls at zero runtime cost (reordered at compile time to positional JS args); positional-after-named forbidden.
  - **Option P3: Required argument labels by default (Swift)** — Maximum call-site clarity, but diverges heavily from JS/TS conventions and adds friction to function-value types.
- **Closures:** Capturing closures are effectively mandatory for the JS/TS ecosystem (callbacks, `Array.map`, event handlers, async). Choosing one closure syntax (e.g., `(x) => expr` or `fn(x) { ... }`) avoids Swift's multi-shorthand complexity.
- **Shadowing:**
  - **Option S1: Strictly forbidden (Zig)** — Eliminates all shadowing bugs; every identifier in a function has one meaning. Forces manual renaming on immutable pipelines.
  - **Option S2: Forbidden in inner scopes, or error/lint by default (Odin `-vet` / MoonBit labels)** — Allows intentional same-scope rebinding or parameter copying while flagging accidental outer-scope hiding.
  - **Option S3: Allowed freely (Rust/Gleam)** — Ergonomic with immutable-by-default bindings (`let x = parse(x)`), but risks accidental masking in longer functions.

## 5. Open Questions for Decision

1. **Loop surface:** Should NORN use a single unified `for` (Odin/Go) or separate `for..in` + `while` (and optional `loop`) without C-style 3-clause headers?
2. **Range syntax:** Should half-open ranges use `0..<n` (explicit, Odin/Swift/MoonBit) or `0..n` (terser, Rust/Zig)? Should descending ranges (`a>..b` or `#reverse`) be built-in?
3. **Expression model & returns:** Should `if`/`match` be expressions (eliminating `?:`), and should function bodies require explicit `return` or allow implicit tail-expression return?
4. **Control-flow additions:** Are block-scoped `defer` (and `errdefer`) and `guard` worth the language surface and JS `try/finally` lowering rules, or should NORN stay minimal?
5. **Call syntax & methods:** Plain functions + `|>` (Gleam/Odin), type-scoped static methods `Type::fn` with dot-call (MoonBit), or JS-aligned methods?
6. **Arguments & shadowing:** Should NORN support compile-time named/default arguments, and what should the variable shadowing rule be (strict Zig-style ban vs. controlled rebinding)?
