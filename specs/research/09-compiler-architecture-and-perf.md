# 09 — Compiler Architecture, Performance, and Diagnostics (Odin Target)

> Neutral research input for Track 09 — no architectural decisions are made in this document.

## 1. Findings from References

### Cross-Reference Architecture Matrix

| Dimension | Oxc (Rust) | Zig (`std.zig`) | typescript-go (Go) | Odin Compiler (C++) | Gleam (Rust) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **AST Layout** | Arena-allocated typed AST (`oxc_ast`) | `#soa`-style `MultiArrayList` + `extra_data: []u32` | Per-kind typed arenas (`core.Arena[T]`) | Variable-sized discriminated union in arena | Boxed recursive `enum` (`Untyped` → `Typed`) |
| **Node References** | Arena references (`&'a T`) | `u32` index handles (`Node.Index`, `ExtraIndex`) | Go pointers (`*ast.Node`) | Raw pointers (`Ast *`) | `Box<T>` / `Vec<T>` |
| **Span / Position** | 8-byte `Span { start: u32, end: u32 }` | `u32` byte offset in `TokenList`; `Span { start, end, main }` | `core.TextRange` + lazy UTF-8/16 `PositionMap` | 16-byte `TokenPos { file_id, offset, line, col }` per token | 8-byte `SrcSpan { start: u32, end: u32 }` |
| **Parallelism** | File-level parallel; single-threaded per file | Per-file AST parse; independent source units | `WorkGroup` parse/bind; FENNEL-partitioned `CheckerPool` | Thread-local permanent arenas; atomic node flags | Module-level compilation units |
| **Trivia / Comments** | Sorted `Comment` side-table (binary search) | Not in AST/tokens; formatter scans raw source gaps | Scanned on demand from source | `CommentGroup` token slices on `AstFile` | `ModuleExtra` sorted `SrcSpan` side-tables |
| **Diagnostics** | `LabeledSpan` + codes + JSON/pretty reporters | Compact `Ast.Error` tagged union; lazy render | Structured `Diagnostic` (code, chain, relatedInfo) | Direct error emission with `TokenPos` | Rich typed error enums + `Label`/`ExtraLabel` |

### Key Grounded Findings

- **Oxc (`refs/compilers/oxc/`):**
  - **Arena & zero-copy pipeline** (`refs/compilers/oxc/ARCHITECTURE.md`): Single arena (`oxc_allocator`) per compilation unit eliminates `Rc`/`Arc` and enables linear memory scans during AST traversal. Short strings are inlined via `CompactString`; no other hot-path heap allocations occur.
  - **Compact 8-byte spans & labeled spans** (`refs/compilers/oxc/crates/oxc_span/src/span.rs`, `labeled_span.rs`): `Span { start: u32, end: u32 }` caps file size at 4 GiB to halve span memory across the AST. `LabeledSpan` attaches optional label text and a `primary: bool` flag for multi-span diagnostics.
  - **SoA SIMD lexer** (`refs/compilers/oxc/crates/oxc_lexer/src/tokens.rs`, `token.rs`, `lib.rs`): `Tokens` separates `kinds: Vec<TokenKind>` and `spans: Vec<Span>` plus side lanes (`numbers`, `strings`, `cooked`, `templates`, `atoms`, `comments`, `diags`). `TokenKind` (`#[repr(u8)]`) partitions discriminants (`[32, 128)` punctuators, `>= 128` keywords) for SIMD range checks, requiring 64 bytes of trailing zero-padding (`PAD = 64`) on source buffers. Lexer diagnostics are fixed 12-byte `#[repr(C)]` structs (`refs/compilers/oxc/crates/oxc_lexer/src/error.rs`).
  - **Trivia side-table** (`refs/compilers/oxc/crates/oxc_ast/src/trivia.rs`): Comments live in a sorted slice queried in $O(\log n)$ via `binary_search_by` / `partition_point` (`comments_range`, `get_comment_at`, `has_comments_between`).
  - **Isolated declarations** (`refs/compilers/oxc/crates/oxc_isolated_declarations/src/lib.rs`): Emits `.d.ts` directly from a single file's AST without full-program typechecking when exported signatures are explicit.

- **Zig (`refs/languages/zig/lib/std/zig/`):**
  - **Flat SoA AST** (`refs/languages/zig/lib/std/zig/Ast.zig`): `TokenList` (`MultiArrayList` of `{ tag, start: u32 }`) and `NodeList` (`MultiArrayList` of `{ tag: Tag, main_token: TokenIndex, data: Data }`) enforce `@sizeOf(Tag) == 1` and `@sizeOf(Data) == 8` (13 bytes per node, zero padding). Variable-arity payloads spill into a flat `extra_data: []u32` array referenced by `ExtraIndex` / `SubRange`. Optional handles use `maxInt(u32)` sentinels (`OptionalIndex`, `OptionalTokenIndex`).
  - **Empirical pre-allocation** (`refs/languages/zig/lib/std/zig/Ast.zig`): Pre-sizes token buffers to `source.len / 8` and node buffers to `(tokens.len + 2) / 2` to avoid repeated reallocations.
  - **Zero-allocation tokenizer** (`refs/languages/zig/lib/std/zig/tokenizer.zig`): Streams over sentinel-terminated `[:0]const u8` source with a comptime `StaticStringMap` for keyword lookup, storing only `(tag, start)` in the AST and computing token end lazily.
  - **Source-gap formatting** (`refs/languages/zig/lib/std/zig/Ast/Render.zig`): Regular comments are absent from the token stream and AST; the formatter scans raw source bytes between token offsets to emit comments and supports AST-level `Fixups` (omit, replace, rename, insert parens) during rendering.
  - **Compact parse errors** (`refs/languages/zig/lib/std/zig/Ast.zig`): `Ast.Error` stores `{ tag, is_note, token_is_prev, token, extra }` and formats human-readable strings lazily only when reporting.

- **typescript-go (`refs/compilers/typescript-go/internal/`):**
  - **Per-kind typed arenas** (`refs/compilers/typescript-go/internal/ast/ast_generated.go`, `ast.go`): `NodeFactory` owns one `core.Arena[T]` per AST node struct type, batching allocations and keeping homogeneous nodes contiguous without GC churn.
  - **Parallel parse/bind + isolated checker pool** (`refs/compilers/typescript-go/internal/compiler/filesparser.go`, `program.go`, `checkerpool.go`): Parsing and binding run across files via `WorkGroup`. Because TypeScript typechecking is demand-driven and stateful, `checkerPool` runs $k$ independent `*checker.Checker` instances (each with its own symbol/type/instantiation caches and mutex) and partitions the import graph using weighted FENNEL streaming graph partitioning to balance critical-path latency against cache duplication.
  - **UTF-8 / UTF-16 bridging** (`refs/compilers/typescript-go/internal/ast/positionmap.go`): Stores UTF-8 offsets internally and builds a lazy `PositionMap` with an `asciiOnly` fast path and $O(\log n)$ cumulative delta binary search for JS/TS/LSP UTF-16 code units.
  - **Structured diagnostics** (`refs/compilers/typescript-go/internal/ast/diagnostic.go`): Carries `code: int32`, `category`, `loc`, `messageKey`, `messageArgs`, `messageChain`, and `relatedInformation`.

- **Odin Compiler (`refs/languages/odin-compiler/src/`):**
  - **Variable-size arena nodes** (`refs/languages/odin-compiler/src/parser.hpp`, `parser.cpp`): `alloc_ast_node` allocates exact variant sizes (`ast_node_size(kind)`) from a thread-local permanent arena (`ThreadArena_Permanent`), avoiding max-union bloat while keeping pointer-based traversal.
  - **Embedded semantic state & eager positions** (`refs/languages/odin-compiler/src/parser.hpp`, `tokenizer.cpp`): `Ast` embeds `AstTypeAndValue` and `std::atomic<u8> viral_state_flags` directly in every node; every `Token` embeds a 16-byte `TokenPos { file_id, offset, line, column }` plus a `String` slice.

- **Gleam (`refs/languages/gleam/compiler-core/src/`):**
  - **Two-phase AST** (`refs/languages/gleam/compiler-core/src/ast.rs`, `ast/untyped.rs`): Parameterizes `Module<Info, Definitions>` into `UntypedModule` and `TypedModule`, using heap-boxed `enum` nodes, 8-byte `SrcSpan`, and `EcoString`.
  - **Rich trivia side-tables** (`refs/languages/gleam/compiler-core/src/parse/extra.rs`): `ModuleExtra` stores sorted `Vec<SrcSpan>` for `module_comments`, `doc_comments`, `comments` plus `Vec<u32>` for `empty_lines`, `new_lines`, and `trailing_commas`, queried via binary search.
  - **Intent-specific parse errors** (`refs/languages/gleam/compiler-core/src/parse/error.rs`): Enumerates targeted failure modes (e.g., `UnsupportedProceduralOperator`, `VisuallySimilarInvalidCharacter`, `IncorrectName { kind }`) to produce actionable diagnostics.

---

## 2. AI-First, Explicitness & Performance Signals

- **Odin `#soa` + `u32` handles + arenas align performance and memory safety:**
  - Odin natively provides `#soa[dynamic]T` and `#soa[]T`, directly mirroring Zig's `MultiArrayList` and Oxc's SoA token lanes without manual parallel-array boilerplate. Keeping 1-byte `Node_Kind` / `Token_Kind` tags in a dedicated contiguous array maximizes cache-line density during linear scans.
  - Representing AST/symbol/type links as `distinct u32` handles (`Node_Id`, `Token_Id`, `Extra_Id`, `Symbol_Id`, `Type_Id`, `String_Id`) halves pointer size on 64-bit targets, preserves type safety between handle domains, leverages Odin's built-in bounds checking on slice indexing, eliminates dangling pointers and per-node frees, and makes buffers trivially relocatable or cacheable.
  - Optional handles using `max(u32)` sentinels avoid extra `Maybe(T)` tag bytes and alignment padding inside compact node payloads.
  - Per-file or per-phase `vmem.Arena` / `mem.Arena` allocators allow bulk $O(1)$ teardown after each phase or file, keeping peak RSS low and predictable.
  - Interning identifiers to `String_Id :: distinct u32` (backed by zero-copy slices into source buffers or a contiguous interned byte pool) turns identifier equality and hashing into integer operations and prevents string duplication across AST, symbols, and type tables.
- **Explicit signatures unlock lock-free parallelism:**
  - When module exports and function signatures carry explicit type annotations, `.d.ts` emission and module interface extraction run per-file in parallel immediately after parsing (matching the model proven by `oxc_isolated_declarations`).
  - Explicit signatures partition compilation into lock-free stages:
    1. **Per-file parallel lex + parse:** Each worker owns its own arena, token stream, AST, and local interner/diagnostic buffer.
    2. **Module interface & symbol assembly:** Collects exported types/signatures into an immutable, read-only table (with content hashes per module interface for incremental invalidation).
    3. **Per-file or per-function parallel typecheck & codegen:** Workers read immutable ASTs and module interfaces with zero mutex contention and emit per-unit JS, `.d.ts`, and diagnostics.
  - This avoids `typescript-go`'s FENNEL checker-pool complexity and duplicated per-checker caches, which are primarily needed because TypeScript allows unannotated cross-file inference.
- **Structured diagnostics as an AI-agent API:**
  - Combining compact internal diagnostic records (Zig/Oxc lexer) with rich structured rendering (Oxc `LabeledSpan`, `typescript-go` `relatedInformation`, Gleam intent-specific error variants) serves both humans and AI agents.
  - A deterministic `--format=json` mode exposing stable error codes (e.g., `E0104`), severity, file path, UTF-8 byte spans + line/column, primary/secondary labeled spans, and machine-applicable `Fix_Edit { start, end, replacement }` entries lets AI agents self-correct in one pass without fragile regex parsing of terminal prose.
- **Single frontend for the entire toolchain:**
  - Retaining comment/trivia access via side-tables (Oxc/Gleam) or source-gap scanning (Zig) lets the compiler, formatter, linter, test runner, and LSP share one lexer/parser/AST without paying full CST overhead during standard builds.

---

## 3. Traps & Anti-Patterns to Avoid

- **Eager line/column tracking per token:** Storing `{ file_id, offset, line, column }` on every token (as in Odin's `TokenPos`) inflates token memory by 2–4x. Store 4-byte offsets or 8-byte `Span`s and compute line/column lazily from a per-file newline-offset table only for diagnostics and LSP requests.
- **Mutating AST nodes with typechecker state:** Embedding `TypeAndValue` or atomic flags directly inside AST nodes (Odin `parser.hpp`) bloats parse-only tools (formatter, linter) and blocks sharing immutable ASTs across parallel threads or incremental LSP snapshots.
- **Pointer-heavy heap ASTs:** Recursive `Box`/`Vec`-style trees (Gleam) increase allocator traffic and cache misses compared to flat arena or `#soa` layouts.
- **Global locks on symbol/type tables:** Contended mutexes erase multi-core scaling. Prefer phase barriers with immutable read-only tables, or thread-local arenas/caches merged deterministically after worker completion.
- **Non-deterministic parallel diagnostic output:** Parallel checking produces diagnostics in arbitrary completion order. Always sort diagnostics deterministically by `(file_id, span.start, span.end, code)` before printing or serializing.
- **Ignoring UTF-8 vs. UTF-16 divergence:** JS/TS source maps and LSP positions use UTF-16 code units by default, while Odin strings are UTF-8. Keep all internal spans in UTF-8 byte offsets (`u32`) and translate lazily at the LSP/source-map boundary using an ASCII fast path (like `typescript-go/internal/ast/positionmap.go`).
- **Two-parser drift:** Maintaining a separate parser for a formatter or LSP leads to syntax divergence; design the primary parser/trivia strategy for reuse from day one.

---

## 4. Design Options & Trade-offs for NORN

### 4.1 Lexer & String Interning (Odin)

| Option | Mechanism | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Pre-Lexed `#soa` Token Stream** (Zig / Oxc `Tokens`) | Lex entire file into `#soa[]Token { kind: u8, start: u32 }` (or `kinds` + `spans`) before parsing; optional SIMD whitespace/identifier skipping with 64-byte padded source buffer | Fast linear parser lookahead, trivial token indexing (`Token_Id`), clean separation of lexer and parser, enables SIMD batching | Requires upfront memory for the full file's token array (mitigated by 5–9 B/token SoA layout) |
| **B. On-Demand Streaming Lexer** (Odin / `typescript-go` scanner) | Parser pulls one token at a time with small lookahead buffer | Zero token-array allocation for single-pass parse | Harder to reference arbitrary tokens by `Token_Id` in a compact AST or scan backward for trivia |
| **C. String Interning Scope** | **C1:** Per-file interner merged at interface phase<br>**C2:** Global sharded concurrent interner | **C1:** Zero synchronization during parallel lex/parse<br>**C2:** Single canonical `String_Id` across all files immediately | **C1:** Requires remapping or `(File_Id, Local_String_Id)` at module boundaries<br>**C2:** Requires shard locking or lock-free table complexity |

### 4.2 AST & Memory Layout (Odin)

| Option | Mechanism | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Flat `#soa` Index AST** (Zig `Ast.zig`) | `#soa[]Node { tag: u8, main_token: Token_Id, data: [2]u32 }` + `extra_data: []u32` | Ultra-low RAM (~13 B/node), zero padding, maximum cache locality, bounds-checked `u32` handles, trivial serialization | Manual decoding of `extra_data` slices; less self-documenting than named structs |
| **B. Per-File Arena Tagged Unions / Typed Pools** (Oxc / `typescript-go`) | Per-file `vmem.Arena` holding typed node structs (or per-kind pools) linked via `u32` handles or arena pointers | Ergonomic direct field access in Odin, clear type safety per node kind, fast bulk free | Larger per-node footprint (padding/union size unless split into per-kind pools); lower cache density for linear scans |
| **C. Immutable AST + Semantic Side-Tables vs. Two-Phase AST** | **C1:** Immutable AST + dense arrays indexed by `Node_Id` (`node_types: []Type_Id`)<br>**C2:** Distinct `Untyped_Ast` → `Typed_Ast` (Gleam) | **C1:** Zero AST cloning, parse-only tools pay zero semantic memory, safe parallel reads<br>**C2:** Invalid/untyped states unrepresentable in codegen | **C1:** Parallel arrays must stay aligned with `Node_Id`<br>**C2:** Higher peak RAM and extra allocation/copy pass |

### 4.3 Parallelism & Incremental Architecture

| Option | Mechanism | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Phase-Barrier Data Parallelism** | Parallel per-file lex/parse → build immutable module interfaces → parallel per-file or per-function typecheck & JS/`.d.ts` emit | Simple, zero locks during hot phases, scales linearly with cores, leverages explicit signatures directly | Full-module recheck on edit unless paired with interface fingerprinting |
| **B. Isolated Worker Pool + Graph Partitioning** (`typescript-go`) | $k$ thread-local checker instances with independent caches; FENNEL-partitioned file assignment | Handles demand-driven cross-file type inference without shared locks | Significant memory duplication across $k$ caches; sensitive to partition/stream order |
| **C. Demand-Driven Query Engine (Incremental)** | Memoized fine-grained queries with dependency tracking (interface hash vs. body hash) | Optimal incremental latency for LSP and watch mode | High architectural complexity; harder to keep allocation overhead minimal in Odin |

### 4.4 Diagnostics Architecture

| Option | Mechanism | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. Compact Error Table + Lazy Render** (Zig / Oxc lexer) | Store small fixed-size `Diagnostic` structs (`code`, `span`, `token`/`node` payload) in a per-file array; format text/JSON only at reporting time | Zero string allocation on the hot path; trivial to sort deterministically | Complex multi-label or dynamic fix hints require an auxiliary payload arena |
| **B. Structured Multi-Label + Fix-Hint Diagnostics** (Oxc `LabeledSpan` + `typescript-go` + Gleam) | Stable `code`, `severity`, primary + secondary `LabeledSpan`s, `related` notes, and typed `Fix_Edit { span, replacement }`; dual human + JSON renderers | Ideal for AI agents (one-shot self-repair) and LSP code actions; high human clarity | Requires disciplined maintenance of error codes, JSON schema, and fix-span validity |

### 4.5 Frontend Reuse & Trivia Preservation

| Option | Mechanism | Pros | Cons |
| :--- | :--- | :--- | :--- |
| **A. AST + Sorted Trivia Side-Table** (Oxc `trivia.rs` / Gleam `ModuleExtra`) | Lexer records comments/blank lines in sorted `[]Span` side-tables; AST stays clean | Fast compiler hot path; $O(\log n)$ range queries for formatter, linter, and doc extraction | Formatter must map side-table comments back to AST gaps |
| **B. Source-Gap Scanning** (Zig `Ast/Render.zig`) | Regular comments are discarded during lexing; formatter scans raw source between `Token_Id` offsets | Zero memory overhead for comments during compilation | Requires valid parse/token stream; slightly more work for comment-aware lint rules (e.g., ignore directives) |
| **C. Lossless CST (Red-Green Tree)** | Every whitespace/comment token is stored in the syntax tree; typed AST facade wraps CST | Exact round-trip formatting and incremental re-parsing for LSP | Highest memory footprint and implementation complexity |

---

## 5. Open Questions for Decision

1. **AST representation:** Should NORN adopt a Zig-style `#soa` flat `Node` + `extra_data: []u32` layout for minimum RAM/maximum speed, or per-kind typed arena pools for higher code ergonomics?
2. **Semantic attachment:** Should type and symbol information live in dense side-tables indexed by `Node_Id` (keeping the AST immutable for formatter/linter/LSP reuse), or produce a separate typed IR/AST?
3. **File size & handle width:** Is a `u32` byte-offset span (4 GiB max file size) acceptable across the entire toolchain, with lazy UTF-8→UTF-16 conversion at LSP/source-map boundaries?
4. **Parallelism granularity:** Assuming explicit function/module signatures, should v1 target phase-barrier parallelism (per-file parse + per-function/per-file check & emit) with interface hashing for incremental rebuilds, or invest early in a demand-driven query engine?
5. **Trivia strategy:** Should the frontend use a sorted comment/trivia side-table (Oxc/Gleam) or source-gap scanning (Zig) to serve the formatter, linter, and doc/directive tools?
6. **AI-first diagnostic contract:** Should machine-applicable fix hints (`Fix_Edit`), secondary labeled spans, and a versioned `--format=json` diagnostic schema be first-class requirements from the first compiler milestone?
