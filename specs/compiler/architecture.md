# NORN Compiler Architecture (Odin Living Specification)

This document defines the active engineering architecture for the NORN compiler and toolchain implemented in Odin (see ADRs 0001 and 0008).

---

## 1. Planned Package Layout (`-collection:norn=src`)

All compiler logic lives in reusable library packages under `src/`, with `main` isolated in `src/cli/` so `benchmarks/` and `tools/` can import compiler packages directly:

```text
src/
├── cli/          # Executable entry point, CLI flags, human & JSON diagnostic rendering
├── driver/       # Compilation orchestration, thread pool, module graph, phase barriers
├── source/       # Source buffers (64-byte padded), Span, lazy line/col & UTF-16 Position_Map
├── diag/         # Compact internal Diagnostic records, Fix_Edit, deterministic sorting
├── intern/       # String interner (String_Id :: distinct u32)
├── lexer/        # Context-free one-pass #soa tokenizer + sorted trivia/comment side-table
├── ast/          # Flat #soa Node table + extra_data: []u32 + typed decoding helpers
├── parser/       # Zero-backtracking LL(1)/LL(2) recursive descent + partial-order Pratt parser
├── sema/         # Module interfaces, acyclic graph check, parallel typechecker, exhaustiveness
├── opt/          # Targeted semantic passes (constant folding, dead branches, decision trees)
├── emit_js/      # Direct CodeBuffer JS emitter + SWAR-accelerated VLQ SourcemapBuilder
└── emit_dts/     # O(file) isolated .d.ts emitter (JSDoc, brands, discriminated unions)
```

*(Packages are created incrementally as each milestone starts, not pre-created empty.)*

---

## 2. Core Data Layout & Memory Safety Invariants

- **Typed `u32` handles:** `File_Id`, `Token_Id`, `Node_Id`, `Extra_Id`, `Symbol_Id`, `Type_Id`, `String_Id` are all `distinct u32` with `NO_ID :: max(u32)` sentinels.
- **No raw AST pointers:** All tree/symbol/type links index into contiguous slices (`#soa[]T` or `[]T`), benefiting from Odin's bounds checks and halving link size on 64-bit targets.
- **Compact spans:** `Span :: struct { start: u32, end: u32 }` (UTF-8 byte offsets; 4 GiB max file size). Line/column and UTF-16 code units are computed lazily on demand.
- **Pre-lexed token stream:** `#soa[]Token { kind: Token_Kind, start: u32 }` (`Token_Kind :: enum u8`) with empirical pre-allocation (`source.len / 8`). Source buffers carry 64 trailing zero bytes to support future SIMD fast paths.
- **Flat `#soa` AST:** `#soa[]Node { kind: Node_Kind, main_token: Token_Id, data: [2]u32 }` (~13 bytes/node) + `extra_data: []u32` for variable-arity lists (pre-allocated to `(tokens.len + 2) / 2`).
- **Arena lifetimes:** Each file/phase owns a dedicated `vmem.Arena` (or `mem.Arena`) freed in O(1) at teardown. Every test suite runs under `-sanitize:address` (Linux/macOS) and `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true`.
- **Immutable AST + side-tables:** Semantic outputs (`node_types: []Type_Id`, resolved symbol maps) and comments/trivia (`[]Trivia_Span`, sorted for binary search) live outside the AST so formatter, linter, test runner, and LSP share one parser with zero semantic bloat.

---

## 3. Lock-Free Three-Phase Pipeline

1. **Phase 1 — Per-File Parallel Frontend (Zero Locks):**
   - Worker owns a file arena, lexes tokens + trivia, parses the immutable `#soa` AST, extracts exported module signatures + content hash, and can emit isolated `.d.ts` directly.
   - Writes errors to a worker-local diagnostic buffer.
2. **Phase 2 — Module Graph & Interface Barrier:**
   - Resolves import specifiers, verifies the module graph is strictly acyclic (reporting cycle paths deterministically), merges local string interners into canonical IDs, and freezes an immutable read-only module interface table.
3. **Phase 3 — Per-File / Per-Function Parallel Backend (Zero Locks):**
   - Typechecks function bodies against immutable ASTs and read-only module interfaces, checks `match` exhaustiveness, definite assignment, non-shadowing, and unused Promises.
   - Runs targeted semantic lowering/optimizations (decision-tree match compilation, constant folding, dead-branch elimination, newtype erasure).
   - Emits `.js` + optional `.js.map` via direct `CodeBuffer` and `.d.ts` in parallel.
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

- **Odin unit tests:** Colocated `src/<pkg>/*_test.odin`, executed via `odin run build.odin -file -- ci` (formatting, strict `-vet` flags, ASan, zero-leak tracking).
- **End-to-end conformance tests (`tests/`):** `.norn` fixtures paired with expected `.js`, `.d.ts`, and diagnostic JSON snapshots.
- **External ground-truth validation:** Emitted `.js` is executed with `node` (runtime assertions) and emitted `.d.ts` is typechecked with `tsc --noEmit --strict --exactOptionalPropertyTypes` across `NodeNext` and `Bundler` module resolution configs.
