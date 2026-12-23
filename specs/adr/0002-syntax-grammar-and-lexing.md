# ADR 0002: LL(1)/LL(2) Syntax, Context-Free Lexing, and Explicit Delimiters

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/01-syntax-and-parsing.md`

## Context

NORN is designed to be AI-first, explicit ("one clear way"), and extremely fast to lex and parse in Odin. Reference compilers (`oxc`, `rescript-compiler`) show that `<T>` generics, unprefixed `(a, b) =>` arrows, parser-level ASI, and context-sensitive lexer modes (`/` regex, `` `${expr}` `` templates) are the dominant sources of parser complexity, backtracking, and subtle ambiguity bugs.

## Decision

1. **Zero-backtracking LL(1)/LL(2) grammar + Pratt expressions:**
   - All declarations are **keyword-led**: `fn`, `let`, `const`, `struct`, `enum`, `distinct`, `extern`, `import`, `pub` (and `trait`/`impl` reserved for v1.1).
   - Anonymous functions are **keyword-led**: `fn(x: i32) => x + 1` (single expression) or `fn(x: i32) -> i32 { return x + 1; }` (block body).
   - Generics use **square brackets** `[T]` (`Result[T, E]`, `Array[User]`, `fn map[T, U](...)`), eliminating `<` comparison ambiguity and `>>` token splitting.
   - Control-flow conditions (`if cond { ... }`, `while cond { ... }`) are unparenthesized; bare struct literals `T { ... }` are disallowed directly in control-flow headers (resolved by a single boolean parser flag; parenthesizing `(T { ... })` remains valid).
2. **Explicit statement termination (`;`):**
   - Statements terminate explicitly with `;` (blocks ending in `}` do not take a trailing `;`). Whitespace and line breaks never change statement boundaries.
   - Uniform trailing commas are permitted in all multi-line parameter, field, variant, import, and argument lists.
3. **Partial-order operator precedence (Zig-style):**
   - Mixing bitwise and arithmetic operators without parentheses is a compile error.
   - Chained comparisons (`a < b < c`) are disallowed.
4. **Context-free, line-independent one-pass lexer (v1):**
   - Comments: line comments `//`, item doc comments `///`, and module doc comments `//!` only. No `/* ... */` block comments.
   - Strings: double-quoted `"..."` strings and Zig-style `\\` line-prefixed multiline strings. No `${expr}` template interpolation and no `/.../` regex literals in the lexer.
   - Structured doc comments (`///`, `//!`) are emitted as tokens and attached to declarations for direct `.d.ts` JSDoc generation.

## Alternatives Considered

- **Angle-bracket generics `<T>` + `(a, b) =>` arrows:** Higher visual familiarity with TypeScript, but requires cover grammars, checkpoints/rewinding, failure caches, or turbofish `::<T>`.
- **Go/Odin lexer-level ASI:** Eliminates `;` noise, but couples grammar to line breaks (`a\n+ b`, `{` placement) and adds formatting/generation edge cases.
- **Interpolated template strings and nested `/* */` comments:** Convenient for JS authors, but breaks strictly line-independent, context-free one-pass lexing.

## Consequences

- **Positive:** Guaranteed linear-time parsing with zero backtracking, tiny one-pass `#soa` lexer in Odin, deterministic error-recovery anchors at every declaration keyword, and minimal syntactic ambiguity for AI agents.
- **Trade-offs:** Slightly more verbose inline callbacks (`fn(x) => ...`) and explicit `;` on statements; string formatting uses explicit library calls/concatenation rather than `` `${...}` `` in v1.
