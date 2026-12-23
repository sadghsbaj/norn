# NORN Specifications

This directory separates living specifications, architectural decisions, and active implementation plans:

- `language/` — Living specification of NORN itself (principles, syntax, types, semantics, JS/TS interop, emission). Always reflects the current target state.
- `compiler/` — Living architecture and design docs for the Odin compiler and toolchain.
- `adr/` — Numbered Architecture & Language Decision Records (`0001-short-title.md`). Capture context, chosen option, rejected alternatives, and trade-offs. Decisions are never silently rewritten; later changes supersede earlier ADRs (`Superseded by 00XX`).
- `plans/` — Time-bounded implementation and milestone plans (`001-short-title.md`), kept separate from living specs and ADRs.
- `research/` — Neutral comparative analyses mined from `refs/` that inform ADRs without making decisions.
