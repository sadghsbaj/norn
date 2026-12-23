# NORN v1 Lexical Structure and Formal Grammar

This document is the normative lexical and syntactic specification for NORN v1 (see ADRs `0002`–`0008`). The grammar is intentionally constrained to **context-free one-pass lexing** and **zero-backtracking LL(1)/LL(2) recursive-descent + partial-order Pratt parsing**.

Notation used below:
- `"tok"` — literal token
- `A?` — optional (0 or 1)
- `A*` — zero or more
- `A+` — one or more
- `A | B` — alternation
- `( ... )` — grouping

---

## 1. Source Encoding and Lexical Rules

- **Encoding:** Valid UTF-8 without BOM (a leading UTF-8 BOM `EF BB BF` is a lexical error). Maximum file size is **`2 GiB - 1` (`max(i32)`)** so `u32` byte spans + 64-byte SIMD padding never overflow `u32` or collide with `NO_ID :: max(u32)`.
- **Whitespace:** ASCII space (`0x20`), horizontal tab (`0x09`), `\r` (`0x0D`), and `\n` (`0x0A`) separate tokens and are otherwise ignored. Line breaks never insert semicolons.
- **Comments:**
  - `// ...` until `\n` or EOF — regular comment, recorded in the sorted trivia side-table.
  - `/// ...` — item doc comment token (emitted into `.d.ts` JSDoc with `*/` escaped to `*\/`). Four or more slashes (`////`) lex as a regular comment.
  - `//! ...` — module doc comment token (valid only before the first module item).
  - `/* ... */` block comments do **not** exist in NORN.
- **Identifiers & Discard:**
  - `Ident`: ASCII-only `[A-Za-z_][A-Za-z0-9_]*` excluding standalone `_` and keywords (prevents Unicode confusable attacks, enables fast SIMD scanning, and guarantees `$` is completely reserved for compiler-synthesized JS names/temps).
  - `_` (`Underscore`): standalone discard token, valid only in patterns, `let _ = ...`, `for _, x in ...`, and ignored function/lambda parameters.
- **Numeric Literals:**
  - Decimal int: `0` or `[1-9](_?[0-9])*` (no leading zeros like `01`, no consecutive `__`, no trailing `_`).
  - Hex / Binary / Octal int: `0x[0-9a-fA-F](_?[0-9a-fA-F])*`, `0b[01](_?[01])*`, `0o[0-7](_?[0-7])*`.
  - BigInt: any integer literal immediately suffixed with `n` (`42n`, `0xff_ffn`, never `42_n`).
  - Float: decimal int followed by `\.[0-9](_?[0-9])*` and/or `[eE][+-]?[0-9](_?[0-9])*`.
  - **Strict commit & boundary rules:**
    - `.` starts a float fractional part **only** when immediately followed by `[0-9]` (so `0..<n`, `0..=n`, and `0.to_string()` tokenize cleanly with 1-byte peek).
    - After `0x`/`0b`/`0o` or float `e`/`E`, malformed digits/exponents commit to a single `Invalid` token rather than backtracking.
    - A numeric literal followed immediately by any ASCII identifier character (`[A-Za-z0-9_]`, e.g., `123abc`, `0XFF`, `1.5n`, `01`, `1_`) is a single `Invalid` token—never silently split into a number plus an identifier.
- **String Literals:**
  - Double-quoted `"..."`: single-line only; raw `\n`, `\r`, `U+2028`, and `U+2029` inside `"..."` are lexical errors. Valid escapes: `\\`, `\"`, `\n`, `\r`, `\t`, `\0`, `\xHH` (Unicode scalar `U+0000..U+00FF`, UTF-8 encoded), and `\u{H...}` (1–6 hex digits, `<= 0x10FFFF`, excluding UTF-16 surrogates `0xD800..0xDFFF`). JS emission escapes `\0` before ASCII digits as `\x00`.
  - Multiline raw string (Zig-style): `\\` lexes raw bytes until `\n` (stripping a preceding `\r` on CRLF) or EOF, with no escape processing. Consecutive `MultilineStringLine` tokens form one `MultilineString` **only** when separated strictly by a single newline plus horizontal whitespace (no blank lines and no intervening `//` comments).
  - No `${expr}` template interpolation and no `/.../` regex literals in v1.

---

## 2. Token Table (`Token_Kind :: enum u8`)

### 2.1 Active Keywords (34)

| Category | Keywords |
| --- | --- |
| Declarations & Modules (15) | `pub`, `opaque`, `distinct`, `fn`, `async`, `let`, `mut`, `const`, `struct`, `enum`, `type`, `extern`, `import`, `as`, `throws` |
| Control Flow (14) | `if`, `else`, `match`, `guard`, `for`, `in`, `while`, `loop`, `break`, `continue`, `return`, `defer`, `await`, `try` |
| Values & Receiver (5) | `true`, `false`, `none`, `some`, `self` |

*(Note: `from` is contextual only in `ImportDecl` immediately after `ImportClause`, allowing `from` as an ordinary field/function identifier. `new` is not a keyword; JS constructors use `@new` inside `extern type`.)*

### 2.2 Reserved Keywords (v1.1 Forward Compatibility, 3)

`trait`, `impl`, `where` — lexed as reserved tokens and rejected as identifiers in v1 so v1.1 traits introduce zero breaking changes.

### 2.3 Literals, Comments, and Special Tokens (11)

`Ident`, `Underscore`, `IntLit`, `BigIntLit`, `FloatLit`, `StringLit`, `MultilineStringLine`, `DocComment`, `ModuleDocComment`, `Invalid`, `Eof`

### 2.4 Punctuators and Operators (54)

| Group | Tokens |
| --- | --- |
| Delimiters (15) | `(` `)` `{` `}` `[` `]` `,` `;` `:` `::` `.` `?.` `..` `...` `@` |
| Ranges & Arrows (4) | `..<` `..=` `->` `=>` |
| Assignment (12) | `=` `+=` `-=` `*=` `/=` `%=` `&=` `\|=` `^=` `<<=` `>>=` `>>>=` |
| Logical & Nullish (5) | `&&` `\|\|` `!` `??` `?` |
| Comparison (6) | `==` `!=` `<` `<=` `>` `>=` |
| Arithmetic & Bitwise (12) | `+` `-` `*` `/` `%` `&` `\|` `^` `~` `<<` `>>` `>>>` |

Total: **102 token kinds**, fitting cleanly in `u8` with contiguous ranges for fast classification.

---

## 3. Formal EBNF Grammar

### 3.1 Module and Top-Level Items

```ebnf
Module          := ModuleDoc* TopItem* Eof ;

ModuleDoc       := ModuleDocComment ;
ItemMeta        := ( DocComment | Attribute )* ;
DocComments     := DocComment* ;
Attribute       := "@" Ident ( "(" ( StringLit ( "," StringLit )* ","? )? ")" )? ;

TopItem         := ItemMeta "pub"? ( ImportDecl | ExternBlock | TopDecl ) ;

TopDecl         := FnDecl
                 | ConstDecl
                 | StructDecl
                 | EnumDecl
                 | DistinctDecl
                 | TypeAliasDecl ;
```

- `ItemMeta` allows doc comments and attributes in any order before a declaration. Semantic checking restricts `Attribute` placements to valid v1 attributes (`@tag("...")` on `EnumDecl`, `@as("...")` on `EnumVariant`, `@new` on `ExternFn` inside `ExternType`) and rejects `pub` directly on `ExternBlock` (visibility is per `ExternItem` inside the block).

### 3.2 Imports and Re-Exports

```ebnf
ImportDecl      := "import" ImportClause "from" StringLit ";" ;

ImportClause    := Ident
                 | "{" ImportSpecList? "}" ;

ImportSpecList  := ImportSpec ( "," ImportSpec )* ","? ;
ImportSpec      := Ident ( "as" Ident )? ;
```

- `"from"` is matched contextually as `Ident("from")` after `ImportClause`.
- `pub import { ... } from "...";` performs explicit named re-export (automatically re-exporting public `Type::*` static methods when a type `Type` is re-exported). `pub import mod from "...";` (namespace re-export) and wildcard `import *` are disallowed.
- Namespace imports (`import http from "./http.norn";`) are always accessed via `::` (`http::fetch_text`, `http::Response`) uniformly across expressions, types, and patterns.

### 3.3 Declarations

```ebnf
TypeParams      := "[" Ident ( "," Ident )* ","? "]" ;

ConstDecl       := "const" Ident ":" Type "=" Expr ";" ;

DistinctDecl    := "distinct" "type" Ident TypeParams? "=" Type ";" ;

TypeAliasDecl   := "opaque"? "type" Ident TypeParams? "=" Type ";" ;

StructDecl      := "opaque"? "struct" Ident TypeParams? "{" StructFieldList? "}" ;
StructFieldList := StructField ( "," StructField )* ","? ;
StructField     := DocComments "mut"? Ident "?"? ":" Type ;

EnumDecl        := "opaque"? "enum" Ident TypeParams? "{" EnumVariantList? "}" ;
EnumVariantList := EnumVariant ( "," EnumVariant )* ","? ;
EnumVariant     := ItemMeta Ident VariantPayload? ;
VariantPayload  := "{" EnumFieldList "}"
                 | "(" TypeList ")" ;
EnumFieldList   := EnumField ( "," EnumField )* ","? ;
EnumField       := DocComments Ident "?"? ":" Type ;

FnDecl          := "async"? "fn" FnHeader "(" ParamList? ")" ( "->" Type )? Block ;
FnHeader        := Ident TypeParams? ( "::" Ident TypeParams? )? ;
ParamList       := Param ( "," Param )* ","? ;
Param           := "self" ( ":" Type )?
                 | ( Ident | "_" ) ":" Type ;
```

- **Method headers & `self`:** `fn Type::method(...)` and `fn Box[T]::map[U](self, ...)` parse with zero backtracking (check for `::` after the first optional `TypeParams`). `self` is valid only as the first parameter of a `Type::method`; omitting `: Type` defaults `self` to `Type` (or `Box[T]` using the receiver's `TypeParams`).
- **Enum payloads:** `EnumField` disallows `mut` (enum variants are immutable values), and empty `Foo()` / `Bar {}` payloads are rejected by grammar (use unit variant `Foo`).
- Omitting `-> Type` declares a `void` return type.

### 3.4 Scoped `extern` Blocks (JS/TS Interop)

```ebnf
ExternBlock     := "extern" StringLit? "{" ExternItem* "}" ;

ExternItem      := ItemMeta "pub"? ( ExternFn | ExternConst | ExternType ) ;

ExternFn        := "async"? "fn" Ident TypeParams? "(" ExternParamList? ")" ( "->" Type )?
                   "throws"? ( "as" StringLit )? ";" ;

ExternConst     := "const" Ident ":" Type ( "as" StringLit )? ";" ;

ExternType      := "type" Ident TypeParams? ( "as" StringLit )? ( "{" ExternMember* "}" | ";" ) ;

ExternMember    := ItemMeta ( ExternMethod | ExternConst | ExternField ) ;

ExternMethod    := "async"? "fn" Ident TypeParams? "(" ExternMethodParams? ")" ( "->" Type )?
                   "throws"? ( "as" StringLit )? ";" ;
ExternMethodParams := "self" ( "," ExternParamList? )?
                    | ExternParamList ;

ExternField     := "mut"? Ident "?"? ":" Type ( "as" StringLit )? ";" ;

ExternParamList := ExternParam ( "," ExternParam )* ","? ;
ExternParam     := "..." Ident ":" Type
                 | Ident "?"? ":" Type ;
```

- `extern "specifier" { ... }` binds exports from an ES module; `extern { ... }` binds ambient JS globals.
- Inside `ExternType`:
  - `@new fn name(...) -> Type throws?;` binds a JS constructor (supports overloaded constructors via distinct NORN names, called as `Type::name(...)` -> emits `new JsType(...)`).
  - `fn name(...)` **without** `self` binds a static JS method (`Type::from(...)` -> `JsType.from(...)`).
  - `fn name(self, ...)` **with** `self` binds an instance JS method (`x.text()` -> `x.text()`, trailing comma `fn close(self,);` permitted).
  - `const NAME: Type;` binds a static JS property (`Uint8Array::BYTES_PER_ELEMENT`).
- Rest parameter `...args: Array[T]` is valid only as the final parameter (checked in sema).

### 3.5 Types

```ebnf
Type            := "fn" "(" TypeList? ")" "->" Type
                 | PrimaryType "?"? ;

PrimaryType     := Path ( "[" TypeList "]" )?
                 | "(" Type ")" ;

TypeList        := Type ( "," Type )* ","? ;
Path            := Ident ( "::" Ident )* ;
```

- **Unambiguous optional function types:** `fn(i32) -> string?` always parses as `fn(i32) -> (string?)`. An optional function type requires explicit parentheses: `(fn(i32) -> string)?`.
- **NonUndefined invariant:** `T?` is valid only when `T` is statically guaranteed non-undefined (semantic checking rejects `T??` via parens or aliases, `void?`, `unknown?`, `JsNullable[T]?`, `email?: string?`, and generic instantiation of `T` with an undefined-capable type wherever `T?` appears).

### 3.6 Blocks and Statements

```ebnf
Block           := "{" Stmt* "}" ;

Stmt            := Block
                 | LetStmt
                 | ReturnStmt
                 | BreakStmt
                 | ContinueStmt
                 | DeferStmt
                 | GuardStmt
                 | IfStmt
                 | MatchStmt
                 | LoopStmt
                 | LabeledLoopStmt
                 | AssignOrExprStmt ;

LetStmt         := "let" "mut"? ( Ident | "_" ) ( ":" Type )? ( "=" Expr )? ";" ;

ReturnStmt      := "return" Expr? ";" ;
BreakStmt       := "break" Ident? ";" ;
ContinueStmt    := "continue" Ident? ";" ;

DeferStmt       := "defer" ( Block | AssignOrExprStmt ) ;

GuardStmt       := "guard" "let" Pattern "=" Expr "else" Block
                 | "guard" Expr "else" Block ;

IfStmt          := "if" ExprNoStruct Block ( "else" ( IfStmt | Block ) )? ;

MatchStmt       := "match" ExprNoStruct "{" MatchStmtArm* "}" ;
MatchStmtArm    := Pattern ( "if" Expr )? "=>" Block ","? ;

LabeledLoopStmt := Ident ":" LoopStmt ;
LoopStmt        := ForStmt | WhileStmt | InfLoopStmt ;

ForStmt         := "for" ( Ident | "_" ) ( "," ( Ident | "_" ) )? "in" ForIterable Block ;
ForIterable     := ExprNoStruct ( ( "..<" | "..=" ) ExprNoStruct )? ;

WhileStmt       := "while" ExprNoStruct Block ;
InfLoopStmt     := "loop" Block ;

AssignOrExprStmt := Expr ( AssignOp Expr )? ";" ;
AssignOp        := "=" | "+=" | "-=" | "*=" | "/=" | "%="
                 | "&=" | "|=" | "^=" | "<<=" | ">>=" | ">>>=" ;
```

- **LL(1) statement dispatch:** In statement position, `"if"` and `"match"` **always** start `IfStmt` and `MatchStmt` (zero lookahead conflict with `IfExpr`/`MatchExpr`; wrap in parentheses `(if ...).push(1);` if ever chaining an expression statement).
- **LL(2) loop labels:** `Ident ":"` starts `LabeledLoopStmt`; otherwise `Ident` starts `AssignOrExprStmt`.
- **Assignment is statement-only:** `AssignOp` cannot appear inside expressions. Semantic checking verifies the LHS is a mutable assignable place (`Ident`, field, or index).
- **Discard `_`:** `let _ = expr;` is exempt from non-shadowing; `let mut _ = ...` and `let x;` (neither `: Type` nor `= Expr`) are semantic errors.
- **Explicit returns:** Block bodies never produce implicit tail values; `return` always exits the enclosing function or block-bodied lambda.

### 3.7 Patterns

```ebnf
Pattern         := OrPattern ;
OrPattern       := AtomPattern ( "|" AtomPattern )* ;

AtomPattern     := "_"
                 | "true" | "false" | "none"
                 | "some" "(" Pattern ")"
                 | "-"? ( IntLit | BigIntLit | FloatLit )
                 | StringLit
                 | Path PatternPayload? ;

PatternPayload  := "(" PatternList ")"
                 | "{" FieldPatternList? "}" ;

PatternList     := Pattern ( "," Pattern )* ","? ;

FieldPatternList := ".." ","?
                  | FieldPattern ( "," FieldPattern )* ( "," ".." )? ","? ;

FieldPattern    := Ident ( ":" Pattern )? ;
```

- **Unambiguous optional & variant patterns:**
  - `some(pat)` and `none` match `T?` refutably (`guard let some(email) = user.email else { ... }`).
  - Bare `Ident` is **always** an irrefutable variable binding (never silently matching a user enum variant). Enum variants in patterns must be qualified (`Event::Quit`, `LoadError::NotFound { id }`), except prelude `Ok(pat)` and `Err(pat)`.

### 3.8 Expressions

`Expr` parses with `allow_struct_lit = true`; `ExprNoStruct` parses with `allow_struct_lit = false` (preventing bare `T { ... }` from colliding with `{` of `if`/`while`/`for`/`match` bodies). `allow_struct_lit` is threaded through `LambdaBody` as well.

```ebnf
Expr            := PrattExpr(allow_struct_lit = true) ;
ExprNoStruct    := PrattExpr(allow_struct_lit = false) ;

PrefixExpr      := ( "-" | "!" | "~" ) PrefixExpr
                 | PostfixExpr ;

PostfixExpr     := PrimaryExpr PostfixOp* ;

PostfixOp       := "(" ArgList? ")"
                 | "[" Expr "]"
                 | "." "await"
                 | "." "try"
                 | "." Ident ( "::" "[" TypeList "]" )?
                 | "?." Ident ( "::" "[" TypeList "]" )?
                 | "?." "(" ArgList? ")"
                 | "?." "[" Expr "]" ;

ArgList         := Expr ( "," Expr )* ","? ;

PrimaryExpr     := IntLit | BigIntLit | FloatLit | StringLit | MultilineString
                 | "true" | "false" | "none" | "self"
                 | "some" "(" Expr ")"
                 | "(" Expr ")"
                 | ArrayLit
                 | LambdaExpr
                 | IfExpr
                 | MatchExpr
                 | PathExpr ;

MultilineString := MultilineStringLine+ ;

ArrayLit        := "[" ( Expr ( "," Expr )* ","? )? "]" ;

LambdaExpr      := "async"? "fn" "(" LambdaParamList? ")" ( "->" Type )? LambdaBody ;
LambdaParamList := LambdaParam ( "," LambdaParam )* ","? ;
LambdaParam     := ( Ident | "_" ) ( ":" Type )? ;
LambdaBody      := "=>" PrattExpr(allow_struct_lit)
                 | Block ;

IfExpr          := "if" ExprNoStruct "{" Expr "}" "else" ( IfExpr | "{" Expr "}" ) ;

MatchExpr       := "match" ExprNoStruct "{" MatchExprArmList? "}" ;
MatchExprArmList := MatchExprArm ( "," MatchExprArm )* ","? ;
MatchExprArm    := Pattern ( "if" Expr )? "=>" Expr ;

PathExpr        := Path ( "::" "[" TypeList "]" )? StructLitBody? ;
StructLitBody   := "{" StructLitInner? "}" ;   // parsed only when allow_struct_lit == true
StructLitInner  := ".." Expr ( "," FieldInitList? )?
                 | FieldInitList ;
FieldInitList   := FieldInit ( "," FieldInit )* ","? ;
FieldInit       := Ident ( ":" Expr )? ;
```

- **Optional chaining (`?.`):** Short-circuits left-to-right across a single postfix chain (`a?.b.c` evaluates `.c` only if `a` is present, matching JS semantics, and flattens optional field access on optional receivers to a single `T?`).

---

## 4. Partial-Order Operator Precedence (Pratt Table)

Binary expressions use a partial-order precedence table (Zig-style). Mixing operators from **incomparable** groups without explicit parentheses is a parse error.

**Unary & postfix precedence (above all binary operators):**
1. `PostfixExpr` — calls `f(x)`, indexing `a[i]`, `.await`, `.try`, field/method access `a.b` / `a.m::[T](x)`, optional chaining `a?.b` / `a?.(x)` / `a?.[i]`
2. `PrefixExpr` — `-x`, `!x`, `~x`

Because `.await` and `.try` are ordinary `PostfixOp`s, `-get_num().try`, `!is_valid().try`, `get_arr().try[0]`, and `fetch_text(url).await.try.trim()` all chain cleanly left-to-right with zero parentheses and zero collision with `?.` or `??`.

**Binary operator groups:**

| Group | Operators | Associativity | Relative Order |
| --- | --- | --- | --- |
| **1. Multiplicative** | `*` `/` `%` | Left | Higher than Additive (2) |
| **2. Additive** | `+` `-` | Left | Lower than (1); higher than Comparison (5) |
| **3. Bitwise Shift** | `<<` `>>` `>>>` | Left | **Incomparable** with (1), (2), (4), (8); higher than Comparison (5) |
| **4. Bitwise Logic** | `&` `^` `\|` | Left (same op only) | **Incomparable** with (1), (2), (3), (8), and with each other (`a & b \| c` requires parens); higher than Comparison (5) |
| **5. Comparison** | `==` `!=` `<` `<=` `>` `>=` | **Non-associative** | Lower than (1)–(4); higher than (6)–(7); **incomparable** with (8). Chaining (`a < b < c`) is a parse error |
| **6. Logical AND** | `&&` | Left | Lower than (5); higher than Logical OR (7); **incomparable** with (8) |
| **7. Logical OR** | `\|\|` | Left | Lower than (6); **incomparable** with (8) |
| **8. Nullish Coalescing** | `??` | Left | **Incomparable** with ALL other binary groups (1)–(7) (`(count ?? 0) + 1`, `(flag ?? false) == true`, `(a \|\| b) ?? c` all require explicit parens) |

---

## 5. Ambiguity Verification Checklist

Every classical parsing hazard is resolved without backtracking:

| Hazard | Resolution in NORN | Lookahead Needed |
| --- | --- | --- |
| `<T>` vs. `<` / `>>` splitting | Generics use `[T]` in types and `::[T]` in expressions (single place per construct) | LL(2) on `::` `[` |
| `(a, b) => ...` vs. `(expr)` / ternary | Keyword-led lambdas `fn(a, b) => ...`; no ternary `?:` | LL(1) on `fn` |
| `if`/`match` stmt vs. expr stmt | Statement position always commits to `IfStmt`/`MatchStmt` | LL(1) |
| `fn(i32) -> string?` dangling `?` | `fn` type sits above `PrimaryType "?"?`; optional fn type requires `(fn(...) -> ...)?` | LL(1) |
| `await` / `?` / `?.` / `-` precedence | Postfix `.await` and `.try` live in `PostfixOp`; `?` belongs exclusively to optionals | LL(2) on `.` kw |
| `foo[T](x)` vs. `arr[i](x)` | `arr[i]` is always indexing; explicit expression type args use `foo::[T](x)` / `x.m::[T](y)` | LL(2) on `::` `[` |
| `if x == T { ... }` & `fn() => T { ... }` | `allow_struct_lit = false` in control headers, threaded into `LambdaBody` | LL(1) + 1 bool |
| `User { ..base, x: 1, }` trailing comma | `StructLitInner := ".." Expr ("," FieldInitList?)? \| FieldInitList` | LL(1) |
| `pub` / `opaque` top-level dispatch | `pub` dispatches `ImportDecl` vs `TopDecl`; `opaque` dispatches `struct`/`enum`/`type` | LL(2) |
| `0..<n` vs. float `0.` | Float `.` requires following ASCII digit `[0-9]` | 1-byte peek |
| `label: for ...` vs. `ident` stmt | `Ident ":"` in statement position is exclusively a loop label | LL(2) |
| `return` inside `if`/`match` exprs | `if`/`match` expressions take single-expr branches; `return` always exits enclosing fn | LL(1) |
| `a = b` inside `if` | Assignment is statement-only, not an expression | LL(1) |
| `T??` nested optional | Grammar restricts `PrimaryType "?"?` + semantic `NonUndefined` invariant | LL(1) |
| `/` regex vs. division, `` `${}` `` | Omitted in v1; lexer is 100% context-free and one-pass | 1-byte peek |
| `a & b + c`, `a < b < c`, `x ?? 0 + 1` | Partial-order Pratt table rejects unparenthesized mixes/chains | O(1) table lookup |
