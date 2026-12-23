# 01 — Syntax, Grammar, and Parse Performance

> Neutral research input for NORN language design. No design decisions are made in this document.

## 1. Findings from References

### Reference Matrix

| Language / Compiler | Grammar Class & Parser | Generics Delimiter | Anonymous Fn / Closure | Statement Termination | Struct Literal vs. Block | Primary Reference Files |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Zig** | LL(k) constant-lookahead PEG; hand-written RD + partial-order Pratt (`operTable`) | None (comptime `fn` args via `(...)`) | None | Explicit `;` (no ASI) | Resolved via `.{ ... }` or `T{ ... }` (control headers use parens `if (c)`) | `refs/languages/zig/doc/langref/grammar.peg`, `refs/languages/zig/lib/std/zig/Parse.zig` |
| **Odin** | Hand-written RD + precedence climbing; `expr_level` state | `(` `)` with `$T` (`struct($T: typeid)`) | `proc(...) { ... }` | Lexer ASI (`insert_semicolon`) + `;` | `expr_level = -1` disables `T{...}` in `if`/`for`/`switch` headers | `refs/languages/odin-compiler/odin.ebnf`, `refs/languages/odin-compiler/src/tokenizer.cpp`, `refs/languages/odin-compiler/src/parser.cpp` |
| **Gleam** | LL(2) (`token0`, `token1`) hand-written RD + 2-stack operator precedence | `(` `)` (`List(Int)`) | `fn(...) { ... }` | None (no `;`, no ASI; keyword-led bindings) | No `{}` record literals (constructor call syntax `User(...)`) | `refs/languages/gleam/compiler-core/src/parse.rs`, `refs/languages/gleam/compiler-core/src/parse/token.rs` |
| **Go** | Hand-written RD; minimal lookahead | `[` `]` (`Map[K, V]`) | `func(...) { ... }` | Lexer ASI after fixed token set + `;` | Forbidden unparenthesized `T{...}` in `if`/`for`/`switch` headers | `refs/languages/go/doc/go_spec.html` |
| **Rust** | Hand-written RD + Pratt; context flags | `<` `>` (turbofish `::<T>` in exprs) | `\|a, b\| ...` | Explicit `;` (block-final expr omits `;`) | `Expression except StructExpression` in `if`/`while`/`match` headers | `refs/languages/rust/src/paths.md`, `refs/languages/rust/src/expressions/if-expr.md`, `refs/languages/rust/src/comments.md` |
| **ReScript** | Hand-written RD + Pratt; 2-slot cursor + `lookahead`/`try_parse` rollback | `<` `>` (individual `<`/`>` tokens joined in exprs) | `(a, b) => ...` (speculative) | Newline-sensitive / optional `;` | Distinct record `{a: 1}` vs. block; cursor speculation | `refs/languages/rescript-compiler/syntax/ParserCursor.md`, `refs/languages/rescript-compiler/syntax/parser/res_grammar.ml` |
| **Oxc (JS/TS)** | Hand-written RD + Pratt; `ParserCheckpoint` rewind + cover grammar | `<` `>` (speculative + failure/delimiter caches) | `(a, b) => ...` (cover grammar + rewind) | Parser ASI (`can_insert_semicolon`) + `;` | `{` starts block in stmt pos, object in expr pos | `refs/compilers/oxc/crates/oxc_parser/src/cursor.rs`, `js/arrow.rs`, `ts/type_arguments.rs`, `context.rs` |

### Key Architectural Observations

- **Constant-lookahead LL(k) guarantees linear parse time:** Zig's formal grammar (`refs/languages/zig/doc/langref/grammar.peg`) explicitly bans unbounded lookahead via negative lookahead guards so recursive descent stays worst-case $O(n)$ with zero backtracking. Gleam's parser (`refs/languages/gleam/compiler-core/src/parse.rs`) needs only a 2-token buffer (`token0`, `token1`) and never rewinds.
- **Angle-bracket generics (`<T>`) impose measurable parser complexity:**
  - In **Oxc** (`refs/compilers/oxc/crates/oxc_parser/src/ts/type_arguments.rs`), `[a < b, a < b, ...]` can trigger repeated speculative parses; Oxc maintains a lazy `TypeArgumentLookahead` struct with an `unclosed` set and a context-keyed `FxHashMap<(u32, Context), TypeArgumentFailure>` cache, plus special handling for `<<` (`Kind::ShiftLeft`) splitting in `f<<T>() => T>()`.
  - In **Rust** (`refs/languages/rust/src/paths.md`), expression-position generics require turbofish `::<T>` to avoid `<` comparison ambiguity.
  - In **ReScript** (`refs/languages/rescript-compiler/syntax/ParserCursor.md`), the scanner emits single `<` and `>` tokens (except `<=`) and `peek_binary_operator` joins adjacent tokens into `>=`, `>>`, `>>>`, `<<` only in expression context so `array<option<int>>` does not collide with `>>`.
  - **Go** (`[T]` in `refs/languages/go/doc/go_spec.html`), **Gleam** (`(T)` in `refs/languages/gleam/compiler-core/src/parse.rs`), and **Odin** (`($T)` in `refs/languages/odin-compiler/odin.ebnf`) eliminate `<` vs. generics ambiguity entirely.
- **Arrow functions `(a, b) => ...` vs. keyword-led lambdas:**
  - **Oxc** (`refs/compilers/oxc/crates/oxc_parser/src/js/arrow.rs`, 940 lines) requires cover grammars (`CoverParenthesizedExpressionAndArrowParameterList`), `ParserCheckpoint` + `rewind`, and contextual flags (`allow_return_type_in_arrow_function`) because `(a): T => ...` collides with ternary `cond ? (a) : b`.
  - **ReScript** (`refs/languages/rescript-compiler/syntax/ParserCursor.md`) uses `peek2` fast-paths plus full checkpoint rollback (`lookahead`/`try_parse`) covering scanner positions, cached tokens, comments, diagnostics, breadcrumbs, and recovery regions.
  - **Gleam** (`fn(x) { ... }`), **Go** (`func(x) { ... }`), and **Odin** (`proc(x) { ... }`) are LL(1) at the leading keyword. **Rust** (`|x| ...`) is LL(1) in expression position (with `||` disambiguated as an empty-param closure vs. logical OR by prefix vs. infix position).
- **Declaration syntax:**
  - **Keyword-led** (Zig `const`/`var`/`fn`, Gleam `pub`/`fn`/`type`/`const`/`let`, Rust `fn`/`let`/`const`/`struct`/`enum`/`type`, Go top-level `func`/`var`/`const`/`type`): every declaration starts with an unambiguous leading token, simplifying both top-level dispatch and error-recovery synchronization (`findNextContainerMember` in `refs/languages/zig/lib/std/zig/Parse.zig`).
  - **Colon-operator-led** (Odin `x := 1`, `Foo :: struct {}`, `bar :: proc() {}` in `refs/languages/odin-compiler/odin.ebnf`): uniform `IdentList ":" [Type] (":" | "=") ExprList` grammar, but requires parsing an `IdentList` / `Expr` prefix before knowing whether a statement is a declaration, assignment, or expression statement.
- **Statement termination & ASI:**
  - **Explicit `;`** (Zig, Rust): zero newline sensitivity; unambiguous multi-line expressions and chained calls (`foo\n(bar)` or `a\n+ b`).
  - **Lexer-level ASI** (Go `refs/languages/go/doc/go_spec.html`, Odin `refs/languages/odin-compiler/src/tokenizer.cpp`): newline emits `;` only after a fixed set of ending tokens (`Ident`, literals, `)`, `]`, `}`, `return`, `break`, `continue`, etc.). Forces opening `{` on the same line as `if`/`func`/`proc` and prevents leading-operator line breaks (`a\n+ b` inserts `;` after `a`).
  - **Parser-level ASI** (Oxc `refs/compilers/oxc/crates/oxc_parser/src/cursor.rs`): `can_insert_semicolon()` checks `;`, `}`, `EOF`, or `token.is_on_new_line()`, which interacts with JS hazards like `return\nexpr` and `foo()\n[a, b]`.
  - **No semicolons, no ASI** (Gleam `refs/languages/gleam/compiler-core/src/parse.rs`): works because Gleam lacks postfix `[i]` indexing and uses keyword-led statements (`let`, `use`, `assert`), though `f\n(x)` still parses as a call `f(x)`.
- **Comments, doc comments, and strings:**
  - **Line-independent lexing (Zig):** `refs/languages/zig/doc/langref.html.in` and `refs/languages/zig/lib/std/zig/tokenizer.zig` forbid `/* ... */` block comments and use `\\` per-line prefixes for multiline strings. Every line can be tokenized independently.
  - **Doc comments:** Zig (`///`, `//!`), Rust (`///`, `//!`, `/**`, `/*!` in `refs/languages/rust/src/comments.md`), and Gleam (`///`, `////` in `refs/languages/gleam/compiler-core/src/parse/token.rs`) treat doc comments as structured tokens attached to declarations/modules, warning or erroring on detached doc comments.
  - **Nestable block comments:** Odin (`refs/languages/odin-compiler/odin.ebnf`) and Rust (`refs/languages/rust/src/comments.md`) allow nested `/* /* */ */`.
  - **Contextual lexing cost:** Oxc (`refs/compilers/oxc/crates/oxc_parser/src/ts/type_arguments.rs`) and ReScript (`refs/languages/rescript-compiler/syntax/ParserCursor.md`) must discard lookahead and re-lex when encountering `/` (division vs. regex) or `}` inside template string interpolation `` `${...}` ``.
- **Error recovery:**
  - **Zig** (`refs/languages/zig/lib/std/zig/Parse.zig`): brace-balanced synchronization (`findNextContainerMember`, `findNextStmt`) to keyword prefixes, `;`, or `}`.
  - **ReScript** (`refs/languages/rescript-compiler/syntax/parser/res_grammar.ml`, `ParserCursor.md`): grammar-context breadcrumb stack (`Es6ArrowExpr`, `LetBinding`, `RecordDecl`, etc.) + persistent recovery regions that suppress cascading secondary errors without corrupting speculative probes.
  - **Gleam** (`refs/languages/gleam/compiler-core/src/parse.rs`): fail-fast (`Result<Parsed, ParseError>`), returning on the first parse error (while deferring lex errors to `ensure_no_errors`).

## 2. AI-First, Explicitness & Performance Signals

### Grammar & Parse Performance (Odin Implementation)
- **Zero-backtracking LL(1)/LL(2) + Pratt** eliminates checkpoint structs, lexer rewinding, comment-stream rollback, and speculative caches (`ParserCheckpoint` in Oxc, `try_parse` in ReScript). In Odin, this maps cleanly to a flat token array (`[]Token`) + single integer cursor (`tok_i: u32`) + flat SoA/index-based AST (as in `refs/languages/zig/lib/std/zig/Parse.zig`).
- **Context-free lexing** (no regex `/` vs. division ambiguity; no `>>` splitting; no template `}` re-lexing unless deliberately chosen) allows lexing the entire source buffer in a single tight pass into a dense token array before parsing begins.
- **Partial-order operator precedence** (Zig `operTable` in `refs/languages/zig/lib/std/zig/Parse.zig`): rejecting unparenthesized mixes of bitwise/arithmetic or chained comparisons (`a < b < c`) prevents silent precedence bugs while keeping the Pratt table a flat enum-indexed array lookup.

### Explicitness & AI-Agent Token Accuracy
- **Keyword-led constructs** (`fn`, `let`, `const`, `type`, `struct`, `enum`, etc.) give both the parser and autoregressive LLMs an immediate, unambiguous syntactic commitment at token 0, reducing local edit ambiguity and improving error-recovery anchor points.
- **Uniform trailing commas** (supported across Zig, Odin, Gleam, Go, Rust, ReScript) minimize multi-line diff churn when agents add or reorder parameters, fields, imports, or arguments.
- **Line-independent lexical constructs** (e.g., `//` / `///` comments, `\\` multiline strings as in Zig) prevent unclosed-delimiter cascades across a file during partial edits or streaming generation.
- **Structured doc comments** (`///` / `//!`) parsed as tokens enable direct emission into TypeScript `.d.ts` JSDoc comments without ad-hoc comment-table heuristics.

## 3. Traps & Anti-Patterns to Avoid

| Trap / Anti-Pattern | Observed Cost in References | Concrete Evidence |
| :--- | :--- | :--- |
| **`<T>` generics in expression position** | Exponential backtracking on `[a < b, ...]`, `>>` / `<<` token splitting, or mandatory turbofish `::<T>` noise. | `refs/compilers/oxc/crates/oxc_parser/src/ts/type_arguments.rs`; `refs/languages/rust/src/paths.md`; `refs/languages/rescript-compiler/syntax/ParserCursor.md` |
| **Unprefixed `(a, b) => ...` arrows** | Requires cover grammars, full parser/lexer/comment checkpoints, and return-type vs. ternary disambiguation. | `refs/compilers/oxc/crates/oxc_parser/src/js/arrow.rs` (940 LOC), `cursor.rs`; `refs/languages/rescript-compiler/syntax/ParserCursor.md` |
| **JS-style parser ASI** | Silent misparses on `return\nexpr`, `a()\n[x]`, and `a()\n(b)`; requires newline-tracking in every statement parser. | `refs/compilers/oxc/crates/oxc_parser/src/cursor.rs` (`can_insert_semicolon`) |
| **Context-sensitive lexer modes (`/` regex, `` `${}` ``)** | Breaks one-pass tokenization; forces lexer rewinds and invalidates lookahead buffers. | `refs/languages/rescript-compiler/syntax/ParserCursor.md`; `refs/compilers/oxc/crates/oxc_parser/src/ts/type_arguments.rs` |
| **Unrestricted `Type { ... }` in bare control headers** | Ambiguous between struct literal and control-flow block (`if x == T { ... }`), requiring parser state hacks (`expr_level = -1`) or parenthesization rules. | `refs/languages/go/doc/go_spec.html`; `refs/languages/odin-compiler/src/parser.cpp`; `refs/languages/rust/src/expressions/if-expr.md` |
| **Implicit grammar context flags (`In`, `Yield`, `Await`)** | Contextual keywords and operator exclusions leak across expression productions and invalidate failure caches. | `refs/compilers/oxc/crates/oxc_parser/src/context.rs` (`Context` bitflags) |
| **Fail-fast parsing without recovery** | Poor IDE/LSP and agent feedback loops—only the first syntax error per file is reported. | `refs/languages/gleam/compiler-core/src/parse.rs` |

## 4. Design Options & Trade-offs for NORN

### 4.1 Generics Delimiters
- **Option A — Square brackets `[T]` (Go style):**
  - *Pros:* Zero `<` comparison ambiguity; no `>>` splitting; visually distinct from value call `(...)`; familiar to Go/Scala/Python-typing users and LLMs.
  - *Cons:* Must disambiguate `foo[T](x)` (generic instantiation) from `arr[i](x)` (indexing then calling) in expression position—solvable either syntactically (requiring distinct syntax or deferring to type-checking if unified as `IndexOrTypeArgs`) or semantically.
- **Option B — Parentheses `(T)` (Gleam / Odin style):**
  - *Pros:* Completely eliminates `<` ambiguity; unifies type and value parameter syntax.
  - *Cons:* In expression position, `foo(T)(x)` collides with curried calls unless type args are only in type annotations or prefixed (e.g., `$T`).
- **Option C — Angle brackets `<T>` with explicit disambiguation (Rust `::<T>` or TS-like restricted):**
  - *Pros:* Highest visual alignment with TypeScript `.d.ts` ecosystem.
  - *Cons:* Without a prefix like `::<T>`, requires speculative parsing, `>>` splitting, and lookahead caches (Oxc/ReScript complexity); with `::<T>`, adds syntactic friction in expressions.

### 4.2 Declaration & Anonymous Function Syntax
- **Option A — Keyword-led declarations (`fn`, `let`, `const`, `type`, `struct`, `enum`) + keyword-led lambdas (`fn(x) { ... }` or `fn(x) => expr`):**
  - *Pros:* Strictly LL(1); trivial error-recovery sync points; zero cover grammar or backtracking; high LLM accuracy.
  - *Cons:* Slightly more verbose for short inline callbacks (e.g., `.map(fn(x) => x + 1)` vs. `.map(x => x + 1)`).
- **Option B — Keyword-led declarations + `|x| expr` closures (Rust style):**
  - *Pros:* Concise inline callbacks; LL(1) in expression position without `(a, b) =>` cover grammar.
  - *Cons:* Visual overload of `|` with bitwise OR / union types; `||` requires prefix-vs-infix disambiguation.
- **Option C — Colon-operator declarations (`name :: value`, `name := value`, Odin style):**
  - *Pros:* Uniform syntax across functions, types, and constants; concise.
  - *Cons:* Harder LL(1) dispatch and recovery at statement/top-level (starts with identifier, not keyword); less familiar to JS/TS ecosystem developers.

### 4.3 Statement Termination & Delimiters
- **Option A — Explicit semicolons `;` (Zig / Rust style):**
  - *Pros:* Completely newline-insensitive; zero ASI traps; unambiguous multi-line method chaining and expression formatting; trivial lexer and parser.
  - *Cons:* Extra delimiter noise on every statement; friction for users coming from Go/Odin/Python/semicolon-free TS.
- **Option B — Strict lexer-level ASI (Go / Odin style):**
  - *Pros:* Clean, semicolon-free source in the common case; deterministic single-token lexer rule (`insert_semicolon` flag) rather than complex parser heuristics.
  - *Cons:* Enforces brace placement (`if cond {` on same line); breaks leading-operator line wraps (`a\n+ b`); still allows optional `;` for single-line separation.
- **Option C — Expression-oriented blocks with no semicolons (Gleam style):**
  - *Pros:* Minimal punctuation.
  - *Cons:* Only ambiguity-free if the language restricts postfix syntax (`a[i]`, `f(x)` across lines) or makes newlines significant for postfix operators.

### 4.4 Struct Literals vs. Control-Flow Blocks
- **Option A — Parenthesized control-flow conditions (`if (cond) { ... }`, Zig/TS style):**
  - *Pros:* Completely eliminates `if x == T { ... }` ambiguity without parser state flags.
  - *Cons:* Extra parens around every `if`/`while` condition.
- **Option B — Bare conditions + explicit literal prefix or restricted header (Odin/Go/Rust style):**
  - *Pros:* Cleaner `if cond { ... }` headers.
  - *Cons:* Requires either an unambiguous literal prefix (e.g., `T.{ ... }` or `new T { ... }`) or a parser flag disallowing bare `T { ... }` inside control-flow headers.

### 4.5 String Literals, Interpolation & Comments
- **Option A — Pure context-free lexer (double-quoted strings, `\\` or raw strings, no `${}` interpolation, `//` + `///` + `//!` comments only):**
  - *Pros:* Line-independent, one-pass lexing; zero lexer-parser feedback loops; clean diffs.
  - *Cons:* No inline string interpolation (requires format functions or concatenation); no `/* ... */` inline block comments.
- **Option B — Context-free strings + nestable `/* ... */` comments (Odin / Rust style):**
  - *Pros:* Supports inline/block commenting without breaking nested comments.
  - *Cons:* Loses strict line-independent lexing.
- **Option C — Interpolated template strings (`` `...${expr}...` ``, JS/TS/ReScript style):**
  - *Pros:* Ergonomic and idiomatic for JS/TS targets; maps 1:1 to JS template literals.
  - *Cons:* Requires either a stateful lexer brace-depth stack for `${...}` or parser-driven re-lexing on `}`.

### 4.6 Error Recovery Strategy
- **Option A — Brace-balanced keyword synchronization (Zig style):**
  - *Pros:* Small, fast, zero-allocation recovery (`findNextContainerMember`, `findNextStmt`); fits flat Odin parser well.
  - *Cons:* Coarse-grained inside expressions; can skip an entire statement on a minor typo.
- **Option B — Breadcrumb-guided recovery with diagnostic regions (ReScript style):**
  - *Pros:* High-quality LSP/IDE diagnostics with contextual messages ("expected ... in record declaration") and suppressed cascades.
  - *Cons:* Higher parser complexity and maintenance surface (`res_grammar.ml` + region tracking).

## 5. Open Questions for Decision

1. **Generics syntax vs. TS familiarity:** Should NORN eliminate `<T>` parsing ambiguity using `[T]` (or `(T)`), or retain `<T>` with explicit expression-position disambiguation (e.g., `::<T>`) to mirror TypeScript?
2. **Lambda ergonomics vs. LL(1) purity:** Is a keyword-led lambda (`fn(x) => ...` / `fn(x) { ... }`) or `|x| ...` acceptable, or is JS-style `(x) => ...` (with cover-grammar/checkpoint cost) considered essential?
3. **Semicolons vs. lexer ASI:** Should NORN require explicit `;` (Rust/Zig), adopt Go/Odin-style lexer ASI, or use another rule?
4. **Control-flow headers vs. struct literals:** Should `if`/`while`/`match` require parentheses around conditions, use a distinct struct-literal prefix (e.g., `T.{...}`), or disallow bare struct literals in control headers?
5. **String interpolation & block comments:** Is strict one-pass, line-independent lexing (no `${}` interpolation, no `/* */`) worth trading off against JS-style template interpolation and nestable block comments?
6. **Precedence strictness:** Should NORN adopt Zig's partial-order precedence (requiring parentheses when mixing bitwise/arithmetic or chaining comparisons) or standard C/JS total-order precedence?
7. **Error recovery depth:** Should the initial parser target Zig-style statement/declaration synchronization, or invest early in ReScript-style breadcrumb recovery for LSP use?
