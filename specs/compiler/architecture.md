# NORN Compiler Architecture (Odin Living Specification)

This document defines the active engineering architecture for the NORN compiler and toolchain implemented in Odin (see ADRs 0001 and 0008).

---

## 1. Planned Package Layout (`-collection:norn=src`)

All compiler logic lives in reusable library packages under `src/`, with `main` isolated in `src/cli/` so `benchmarks/` and `tools/` can import compiler packages directly:

```text
src/
├── cli/          # Executable entry point, CLI flags, human & JSON diagnostic rendering
├── driver/       # Compilation orchestration, worklist, thread pool, module graph, phase barriers
├── source/       # Source buffers (64-byte padded), Span, lazy line/col & UTF-16 Position_Map
├── diag/         # Compact internal Diagnostic records, Fix_Edit, deterministic sorting
├── intern/       # String interner (Local_String_Id vs. canonical String_Id)
├── lexer/        # Context-free one-pass #soa tokenizer + sorted trivia/comment side-table
├── ast/          # Flat #soa Node table + extra_data: []u32 + scratch-stack helpers
├── parser/       # Zero-backtracking LL(1)/LL(2) recursive descent + partial-order Pratt parser
├── sema/         # Module interfaces, acyclic graph check, parallel typechecker, exhaustiveness
├── opt/          # Targeted semantic passes (constant folding, dead branches, decision trees)
├── emit_js/      # Direct CodeBuffer JS emitter + SWAR-accelerated VLQ SourcemapBuilder
└── emit_dts/     # O(file) parallel .d.ts emitter (JSDoc, unique-symbol brands, discriminated unions)
```

*(Packages are created incrementally as each milestone starts, not pre-created empty.)*

---

## 2. Core Data Layout & Memory Safety Invariants

- **Typed `u32` handles:** `File_Id`, `Token_Id`, `Node_Id`, `Extra_Id`, `Symbol_Id`, `Type_Id`, `Local_String_Id`, and canonical `String_Id` are all `distinct u32` with `NO_ID :: max(u32)` sentinels. Keeping `Local_String_Id` and `String_Id` distinct prevents accidental handle mixing between Phase 1 and Phase 2/3.
- **No raw AST pointers:** All tree/symbol/type links index into contiguous slices (`#soa[]T` or `[]T`), benefiting from Odin's bounds checks and halving link size on 64-bit targets.
- **Compact spans & file size limit:** `Span :: struct { start: u32, end: u32 }` (UTF-8 byte offsets). Source files are capped strictly at **`2 GiB - 1` (`max(i32)`)** so `len + 64` SIMD padding never overflows `u32` or collides with `NO_ID`. Line/column and UTF-16 code units are computed lazily on demand.
- **Pre-lexed token stream:** `#soa[]Token { kind: Token_Kind, start: u32 }` (`Token_Kind :: enum u8`) with empirical pre-allocation (`source.len / 8`). Source buffers carry 64 trailing zero bytes for SIMD fast paths. Token end offsets are recomputed lazily by re-lexing from `start` on demand (Zig-style, keeping tokens at 5 bytes).
- **Flat `#soa` AST + scratch stack:** `#soa[]Node { kind: Node_Kind, main_token: Token_Id, data: [2]u32 }` (~13 bytes/node) + `extra_data: []u32` for variable-arity payloads (pre-allocated to `(tokens.len + 2) / 2`). Nested variable-arity parsing buffers indices on a parser-owned scratch stack and flushes contiguously into `extra_data` on completion so nested lists never interleave.
- **Arena lifetimes & test verification:**
  - Production builds use **per-worker-thread / per-phase** `vmem.Arena` allocators (NOT one `vmem.Arena` per file, avoiding Linux `vm.max_map_count` limits and ASan shadow-memory blowup). Dynamic growth buffers (`#soa[dynamic]Node`, scratch stacks) live in heap/backing allocators and copy or finalize cleanly rather than leaking abandoned growth arrays in bump arenas.
  - Because `vmem.Arena` bypasses `Tracking_Allocator` via direct `mmap`/`VirtualAlloc`, test builds (`odin test`) run with a heap-backed `mem.Dynamic_Arena` / `Tracking_Allocator` under `-sanitize:address` and `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true` so leaks and out-of-bounds accesses are caught reliably.
- **Immutable AST + side-tables:** Semantic outputs (`node_types: []Type_Id`, resolved symbols) and comments/trivia (`[]Trivia_Span`, sorted for binary search) live outside the AST so formatter, linter, test runner, and LSP share one parser with zero semantic bloat.

---

## 3. Lock-Free Three-Phase Pipeline

1. **Phase 1 — Parallel Frontend Worklist (Discover, Lex, Parse):**
   - A synchronized import-discovery worklist feeds newly discovered `.norn` paths (deduplicated by canonical path) to worker threads.
   - Each worker uses its own worker arena, local string interner (`Local_String_Id`), and local diagnostic buffer to lex tokens + trivia, parse the immutable `#soa` AST, and extract syntactic import specifiers and exported declarations.
2. **Phase 2 — Module Graph, Interner Merge & Interface Barrier:**
   - Resolves import specifiers, verifies the module graph is strictly acyclic (reporting cycle paths deterministically), and validates intra-file `const` dependency order (preventing forward-read TDZ).
   - Merges per-file `Local_String_Id` tables into canonical `String_Id`s via a read-only `[]String_Id` remap table per file (leaving Phase 1 ASTs strictly immutable).
   - Resolves exported signatures (checking `NonUndefined`, `Promise[Promise[T]]`, `pub` visibility leaks, and `Type::method` attachments), computes **transitive Merkle interface hashes** over the acyclic graph for sound incremental invalidation, and freezes the read-only global `Type_Table` and module interfaces.
3. **Phase 3 — Per-File Parallel Check, Lower & Emit (Zero Locks):**
   - Parallelized strictly **per file** (never concurrently mutating one file's `node_types` across functions). Each worker maintains a file-local `Type_Table` overlay that probes the frozen Phase 2 global table first (preserving O(1) `Type_Id` equality for signature types).
   - Typechecks function bodies against immutable ASTs and frozen module interfaces, verifying `match` exhaustiveness, definite assignment, non-shadowing, and unused Promises.
   - Runs targeted semantic lowering/optimizations (decision-tree match compilation, constant folding, dead-branch elimination, newtype erasure, safe range/numeric lowering).
   - Emits `.js` + optional `.js.map` via direct `CodeBuffer` and O(file) `.d.ts` (including automatic re-export of `pub fn Type::*` methods on `pub import { Type }`).
   - Merges and sorts all diagnostics deterministically by `(file_id, span.start, span.end, code)`.

---

## 4. AI-First Diagnostics Contract

- Every diagnostic carries:
  - Stable `code` (e.g., `E0001`, `W0001`)
  - `severity` (`error`, `warning`, `note`)
  - Primary `Span` + optional secondary `Labeled_Span`s
  - Optional machine-applicable `Fix_Edit { span: Span, replacement: string }`
- CLI supports human-readable terminal rendering and versioned `--format=json` output for AI agents and editors.

---

## 5. Verification & Conformance Harness

- **Odin unit tests:** Colocated `src/<pkg>/*_test.odin`, executed via `odin run build.odin -file -- ci` (formatting, strict `-vet` flags, ASan, `ODIN_TEST_FAIL_ON_BAD_MEMORY=true` over heap-backed tracking allocators).
- **End-to-end conformance tests (`tests/`):** `.norn` fixtures paired with expected `.js`, `.d.ts`, and diagnostic JSON snapshots.
- **External ground-truth validation:** Emitted `.js` is executed with `node` (runtime assertions) and emitted `.d.ts` is typechecked with `tsc --noEmit --strict --exactOptionalPropertyTypes` across `NodeNext` and `Bundler` module resolution configs.
