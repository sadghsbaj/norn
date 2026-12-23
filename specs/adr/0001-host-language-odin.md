# ADR 0001: Implement Compiler and Toolchain in Odin

- **Status:** Accepted
- **Date:** 2026-12-23

## Context

NORN targets extreme compilation speed and low memory usage while remaining clean to develop iteratively alongside AI agents. The toolchain will eventually cover compilation to JavaScript and `.d.ts`, linting, formatting, testing, and language server (LSP) support.

## Decision

Implement the NORN compiler, task runner (`build.odin`), and native toolchain in **Odin**, using strict compiler checks (`ols.json`), deterministic formatting (`odinfmt.json`), and runtime memory checking (`odin test` memory tracking plus `-sanitize:address`).

## Alternatives Considered

- **GC languages (Go, C#, JVM):** Capable of fast CLI builds, but long-lived LSP/watch workflows and tight memory budgets push against the runtime and data-layout model.
- **Rust:** Strong compile-time memory/concurrency guarantees, mature JS/WASM FFI ecosystem (`napi-rs`, `wasm-bindgen`), and high LLM familiarity, at the cost of slower build times and more ceremony around compiler data structures.
- **Zig / C:** Zig was ruled out due to language churn; C was ruled out due to ergonomics and safety overhead.

## Consequences

- **Positive:** Fast compile-edit-test loops, first-class arena/allocator support (`context.allocator`), direct data-oriented layouts, and zero-dependency native builds.
- **Trade-offs to manage explicitly:**
  - Memory safety and concurrency correctness are not borrow-checked at compile time; the compiler architecture must rely on arenas, index handles instead of raw pointers, strict `-vet` checks (`-vet-nil-deref`, `-vet-uninitialized`, `-vet-atomic-access`), ASan, memory tracking, and fuzzing.
  - JS/TS ecosystem integration will favor native CLI binaries / IPC workers or thin C-ABI bridges over Rust-specific binding frameworks.
  - AI-assisted development must verify APIs and edits directly against the installed `odin` toolchain (`odin doc`, `odin check`, `odin test`).
