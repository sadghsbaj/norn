# ADR 0008: Data-Oriented Odin Compiler Architecture, Parallelism, and AI-First Diagnostics

- **Status:** Accepted
- **Date:** 2026-12-23
- **Research Input:** `specs/research/09-compiler-architecture-and-perf.md`, `specs/research/07-js-emission-and-optimization.md`

## Context

NORN aims to surpass modern fast JS/TS compilers (`tsgo`, `oxc`) in compilation speed and low memory usage while upholding Odin memory safety without a borrow checker and serving compiler, formatter, linter, test runner, and LSP from one unified frontend.

## Decision

1. **Flat `#soa` data layouts, `distinct u32` handles, and per-worker arenas:**
   - Source files are capped strictly at **`2 GiB - 1` (`max(i32)`)** so 8-byte `Span :: struct { start, end: u32 }` UTF-8 byte offsets plus 64-byte SIMD padding never overflow `u32` or collide with `NO_ID :: max(u32)` (line/column computed lazily via a per-file newline-offset table; UTF-16 positions bridged lazily via an ASCII-fast-path `Position_Map` for source maps and LSP).
   - **Pre-lexed `#soa` token stream:** `#soa[]Token { kind: Token_Kind, start: u32 }` (1-byte `Token_Kind`, end offset recomputed lazily by re-lexing from `start`) with 64-byte trailing zero-padding on source buffers to enable future SIMD fast paths.
   - **Flat `#soa` index-based AST (Zig-style):** `#soa[]Node { kind: Node_Kind, main_token: Token_Id, data: [2]u32 }` (~13 bytes/node) plus flat `extra_data: []u32` populated via a parser-owned scratch stack for nested variable-arity lists.
   - All cross-references use typed `distinct u32` handles (`Node_Id`, `Token_Id`, `Extra_Id`, `Symbol_Id`, `Type_Id`, `Local_String_Id`, canonical `String_Id`, `File_Id`) with `max(u32)` as the optional sentinel—halving pointer memory, maximizing cache locality, preventing handle-domain mixups, and relying on Odin's built-in bounds checks instead of raw pointers.
   - Production builds use **per-worker-thread / per-phase** `vmem.Arena` allocators (avoiding per-file VMA exhaustion / `vm.max_map_count` limits and ASan shadow blowup), while `odin test` runs over heap-backed `Tracking_Allocator` arenas so `ODIN_TEST_FAIL_ON_BAD_MEMORY` and ASan catch every leak and out-of-bounds access.
2. **Immutable AST + semantic & trivia side-tables (unified frontend):**
   - The AST is strictly immutable after parsing. Typechecking writes into dense `Node_Id`-indexed side-tables (`node_types: []Type_Id`, resolved symbols), keeping parse-only tools (formatter, syntax linter) free of semantic memory overhead.
   - Comments and trivia are stored in a sorted `[]Span` side-table per file (Oxc/Gleam-style, $O(\log n)$ binary search), allowing one parser to power compiler, formatter, linter, test runner, and LSP without full red-green CST overhead.
3. **Lock-free three-phase parallelism:**
   - **Phase 1 (parallel worklist per file):** Synchronized import-discovery worklist feeds newly discovered `.norn` files to worker threads; each worker lexes, parses, and extracts syntactic imports/exports using its own worker arena, `Local_String_Id` interner, and local diagnostic buffer.
   - **Phase 2 (barrier):** Build acyclic module graph, validate intra-file `const` order, merge `Local_String_Id`s via read-only per-file remap tables (keeping ASTs immutable), validate exported signatures, compute **transitive Merkle interface hashes**, and freeze read-only global type and module interface tables.
   - **Phase 3 (lock-free parallel per file):** Each worker checks bodies with a file-local `Type_Table` overlay probing the frozen global table first → runs targeted semantic lowering/optimization → emits `.js` + VLQ `.js.map` via direct `CodeBuffer` and O(file) `.d.ts` in parallel.
4. **AI-first structured diagnostics from milestone 1:**
   - Hot paths record compact fixed-size internal diagnostic entries and render text/JSON lazily.
   - Diagnostics are deterministically sorted by `(file_id, span.start, span.end, code)` across parallel workers.
   - Every diagnostic carries a stable code (e.g., `E0001`), severity, primary and secondary labeled spans, optional related notes, and optional machine-applicable `Fix_Edit { span, replacement }`.
   - CLI exposes both crisp human output and a versioned `--format=json` mode for AI agents and tooling.

## Alternatives Considered

- **Pointer-based arena tagged unions (Oxc / Odin compiler style):** Slightly more ergonomic field access in Odin, but higher per-node memory footprint and raw-pointer lifetime discipline.
- **Isolated checker pools with graph partitioning (`typescript-go`):** Required for unannotated cross-file inference in TypeScript, but unnecessary cache duplication when module signatures are explicit.
- **Full lossless red-green CST:** Simplifies exact round-trip formatting, but significantly increases memory footprint and parser complexity during standard builds.

## Consequences

- **Positive:** Minimal RAM (~13 B/node), strong cache locality, zero lock contention during hot phases, built-in bounds-checked handle safety in Odin, unified single frontend, and machine-actionable diagnostics for AI agents from day one.
- **Trade-offs:** Decoding variable-arity `extra_data` slices requires disciplined helper procedures; per-file string interners require a lightweight merge/remap step at the interface barrier.
