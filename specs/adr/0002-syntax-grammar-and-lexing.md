# ADR 0002: LL(1)/LL(2) Syntax, Context-Free Lexing, and Explicit Delimiters

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/01-syntax-and-parsing.md`

## Context

NORN is designed to be AI-first, explicit ("one clear way"), and extremely fast to lex and parse in Odin. Reference compilers (`oxc`, `rescript-compiler`) show that `<T>` generics, unprefixed `(a, b) =>` arrows, parser-level ASI, and context-sensitive lexer modes (`/` regex, `` `${expr}` `` templates) are the dominant sources of parser complexity, backtracking, and subtle ambiguity bugs.

## Decision

1. **Zero-backtracking LL(1)/LL(2) grammar + Pratt expressions:**
   - All declarations are **keyword-led**: `fn`, `let`, `const`, `struct`, `enum`, `distinct`, `opaque`, `type`, `extern`, `import`, `pub` (`trait`, `impl`, and `where` reserved for v1.1; `from` is contextual in `import` clauses; `new` is not a keyword).
   - Standalone `_` is a dedicated `Underscore` discard token.
   - Anonymous functions are **keyword-led**: `fn(x: i32) => x + 1` (single expression) or `fn(x: i32) -> i32 { return x + 1; }` (block body).
   - Generics use **square brackets** `[T]` in types/declarations (`Result[T, E]`, `Array[User]`, `fn Box[T]::map[U](...)`) and `::[T]` for explicit expression-position type arguments (`parse::[User](raw)`, `b.map::[U](f)`), eliminating `<` comparison ambiguity, `>>` splitting, and `arr[i]` indexing ambiguity.
   - In statement position, `if` and `match` always dispatch to `IfStmt` / `MatchStmt` (strictly LL(1)). Function types sit above trailing `?`, so `fn(i32) -> string?` parses unambiguously as `fn(i32) -> (string?)` and optional function types require `(fn(i32) -> string)?`.
   - Control-flow conditions (`if cond { ... }`, `while cond { ... }`) are unparenthesized; bare struct literals `T { ... }` are disallowed directly in control-flow headers (resolved by a single boolean parser flag threaded into `LambdaBody`; parenthesizing `(T { ... })` remains valid).
2. **Explicit statement termination (`;`):**
   - Statements terminate explicitly with `;` (blocks ending in `}` do not take a trailing `;`). Assignment is statement-only (never an expression). Whitespace and line breaks never change statement boundaries.
   - Uniform trailing commas are permitted in all multi-line parameter, field, variant, import, and argument lists.
3. **Partial-order operator precedence (Zig-style):**
   - Mixing bitwise and arithmetic operators without parentheses is a compile error.
   - Chained comparisons (`a < b < c`) are disallowed.
   - Nullish coalescing (`??`) is incomparable with all other binary operator groups without parentheses.
4. **Context-free one-pass lexer (v1):**
   - UTF-8 without BOM, max file size `2 GiB - 1` (`max(i32)`), ASCII-only identifiers (`[A-Za-z_][A-Za-z0-9_]*`), leaving `$` completely reserved for compiler-emitted JS temporaries and mangled reserved words.
   - Comments: line comments `//`, item doc comments `///`, and module doc comments `//!` only. No `/* ... */` block comments.
   - Strings: single-line double-quoted `"..."` strings (no raw newlines/U+2028/U+2029; valid Unicode escapes excluding surrogates) and Zig-style `\\` raw multiline strings (adjacent lines joined only with no intervening blank lines or comments). No `${expr}` template interpolation and no `/.../` regex literals in the lexer.
   - Strict numeric literal boundaries: malformed prefixes/exponents or trailing identifier characters emit a single `Invalid` token rather than backtracking or splitting.
   - Structured doc comments (`///`, `//!`) are emitted as tokens and attached to declarations for direct `.d.ts` JSDoc generation.

## Alternatives Considered

- **Angle-bracket generics `<T>` + `(a, b) =>` arrows:** Higher visual familiarity with TypeScript, but requires cover grammars, checkpoints/rewinding, failure caches, or turbofish `::<T>`.
- **Go/Odin lexer-level ASI:** Eliminates `;` noise, but couples grammar to line breaks (`a\n+ b`, `{` placement) and adds formatting/generation edge cases.
- **Interpolated template strings and nested `/* */` comments:** Convenient for JS authors, but breaks strictly line-independent, context-free one-pass lexing.

## Consequences

- **Positive:** Guaranteed linear-time parsing with zero backtracking, tiny one-pass `#soa` lexer in Odin, deterministic error-recovery anchors at every declaration keyword, and minimal syntactic ambiguity for AI agents.
- **Trade-offs:** Slightly more verbose inline callbacks (`fn(x) => ...`) and explicit `;` on statements; string formatting uses explicit library calls/concatenation rather than `` `${...}` `` in v1.
