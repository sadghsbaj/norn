# NORN — Agent Guidelines

NORN is an explicit, modern, AI-first programming language for the JavaScript/TypeScript ecosystem, designed to compile cleanly and with maximum speed and low memory usage into JavaScript and TypeScript type declarations. The compiler and toolchain are implemented in Odin (formatted per `odinfmt.json` and checked strictly per `ols.json`).

## Language

- **Chat with the user:** German.
- **Everything else:** Clean, professional English (code, comments, documentation, specs, tests, commit messages, skills, and guidelines).

## Communication

- Be polite, direct, human, and technical.
- State technical concepts in plain, precise language: skip everyday analogies, avoid jargon overload, and do not over-explain standard concepts.
- Match the project's slow-and-steady pace: discuss trade-offs clearly before locking in major language or architecture decisions, and verify assumptions instead of guessing.

## Code & Engineering

- Write clean, idiomatic code with clear, logical naming.
- Treat speed and low memory usage as first-class concerns—data layout, allocations, and hot paths matter.
- Treat safety and security as first-class concerns—prioritize memory safety, clear ownership and lifetimes, bounds checks, and safe handling of untrusted input.
- Keep local complexity manageable within the realities of compiler code, without enforcing arbitrary file-size limits; larger cohesive files are fine when they keep related logic together.
- **Comments:** Avoid filler comments that merely restate the code. Add concise, high-signal comments where they help future readers and AI agents understand non-obvious intent, invariants, or tricky edge cases.

## Git

- Keep commits atomic and logically split—do not bundle unrelated changes into one commit.
- Write short, direct commit messages in English; avoid long essays or filler bullet lists, adding a brief body only when non-obvious context is genuinely needed.
