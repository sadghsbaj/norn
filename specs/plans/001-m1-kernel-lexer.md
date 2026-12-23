# Plan 001: Milestone M1 — Compiler Kernel & Frontend Lexer

This plan locks down the exact package contracts, Odin data layouts, invariants, and exit criteria for **M1** before implementation starts (see `ROADMAP.md`, `specs/language/grammar.md` §1–2, and `specs/compiler/architecture.md`).

---

## 1. Build, Collection & CI Wiring

- **`ols.json`:** Add `"collections": [{ "name": "norn", "path": "src" }]`.
- **`build.odin`:**
  - Add `-collection:norn=src` to `STRICT_FLAGS` (or compiler invocations targeting `src/`).
  - Entry package for `build`/`release`/`check`/`test` becomes `src/cli` (`CLI_DIR :: "src/cli"`), with `test` running `odin test src/cli -all-packages` plus every package under `src/` (or `src/cli` importing all M1 packages so `-all-packages` exercises every `@(test)` under `src/`!).
  - Keep `-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true` and `-sanitize:address` (Linux/macOS).
  - Scope `-vet-unused-procedures` safely once library packages are stable (or use `-vet` + existing strict flags across all `src/` packages).
- **`.github/workflows/ci.yml`:**
  - Trigger on `push` (`main`) and `pull_request`.
  - Install pinned Odin release + `odinfmt` (from `DanielGavin/ols`) on `ubuntu-latest` and run `odin run build.odin -file -- ci`.

---

## 2. Package Contracts

### 2.1 `norn:source` (`src/source/source.odin`, `src/source/source_test.odin`)

Zero internal dependencies.

```odin
package source

SIMD_PADDING :: 64
MAX_FILE_SIZE :: max(i32) // 2 GiB - 1

File_Id :: distinct u32
NO_FILE :: File_Id(max(u32))

Span :: struct {
	start: u32, // inclusive UTF-8 byte offset
	end:   u32, // exclusive UTF-8 byte offset
}

Line_Col :: struct {
	line: u32, // 1-based
	col:  u32, // 1-based UTF-8 byte column (or scalar column, clearly documented)
}

Utf16_Pos :: struct {
	line: u32, // 0-based (LSP standard)
	col:  u32, // 0-based UTF-16 code units (LSP / source map standard)
}

Source_Error :: enum {
	None,
	Too_Large,
	Utf8_Bom,
	Invalid_Utf8,
	Allocator_Error,
}

Source_File :: struct {
	id:           File_Id,
	path:         string,      // owned copy
	raw:          []u8,        // allocated length = len(text) + SIMD_PADDING (trailing 64 zero bytes)
	text:         string,      // slice view raw[:text_len]
	line_starts:  []u32,       // lazily built on first line_col/utf16 lookup
	ascii_only:   bool,        // computed when building line_starts
	allocator:    mem.Allocator,
}
```

Required procedures:
- `source_init(id: File_Id, path: string, content: []u8, allocator := context.allocator) -> (file: Source_File, err: Source_Error)`
  - Validates `len(content) <= int(MAX_FILE_SIZE)`, rejects UTF-8 BOM (`0xEF, 0xBB, 0xBF`), validates UTF-8 (`utf8.valid_string`), allocates `len(content) + SIMD_PADDING` zero-initialized buffer, copies bytes.
- `source_destroy(file: ^Source_File)` — frees `path`, `raw`, `line_starts`.
- `span_slice(file: ^Source_File, span: Span) -> string` — bounds-safe slice helper.
- `line_col(file: ^Source_File, offset: u32) -> Line_Col` — lazily computes `line_starts` once and binary-searches `offset`.
- `utf16_pos(file: ^Source_File, offset: u32) -> Utf16_Pos` — lazy ASCII fast path (`ascii_only == true` -> direct byte offset), otherwise counts UTF-16 code units (surrogate pairs = 2) on the target line.

---

### 2.2 `norn:intern` (`src/intern/intern.odin`, `src/intern/intern_test.odin`)

Zero internal dependencies.

```odin
package intern

Local_String_Id :: distinct u32
String_Id :: distinct u32

NO_LOCAL_STRING :: Local_String_Id(max(u32))
NO_STRING :: String_Id(max(u32))
```

- `Local_Interner`: per-worker/per-file deduplicating table (`string -> Local_String_Id`, contiguous backing byte storage + `[]string` lookup slice so strings never dangle even if source buffers drop; `intern`, `get`, `count`, `init`, `destroy`).
- `Global_Interner`: canonical Phase 2 interner (`String_Id`) with `merge_local(g: ^Global_Interner, local: ^Local_Interner, allocator := context.allocator) -> (remap: []String_Id, err: runtime.Allocator_Error)` producing an immutable remap table (`remap[u32(local_id)] == canonical_id`).

---

### 2.3 `norn:diag` (`src/diag/diag.odin`, `src/diag/diag_test.odin`)

Depends only on `norn:source`.

```odin
package diag

Severity :: enum u8 {
	Error,
	Warning,
	Note,
}

Labeled_Span :: struct {
	file_id: source.File_Id,
	span:    source.Span,
	label:   string,
	primary: bool,
}

Fix_Edit :: struct {
	file_id:     source.File_Id,
	span:        source.Span,
	replacement: string,
}

Diagnostic :: struct {
	code:     string,          // stable code, e.g. "E0001"
	severity: Severity,
	file_id:  source.File_Id,
	span:     source.Span,
	message:  string,
	labels:   []Labeled_Span,
	notes:    []string,
	fixes:    []Fix_Edit,
}
```

Required features:
- `Bag` collector (`bag_init`, `bag_destroy`, `bag_add`, `bag_has_errors`, `bag_sort_deterministic` sorting by `(file_id, span.start, span.end, code, message)`).
- `render_human(w: io.Writer, d: Diagnostic, file: ^source.Source_File)` — crisp human terminal output with `path:line:col`, error code, message, source line + caret underline, secondary labels, and notes.
- `render_json(w: io.Writer, diags: []Diagnostic, files: []source.Source_File)` — deterministic, properly JSON-escaped versioned schema (`{ "schema_version": 1, "diagnostics": [...] }`) including `code`, `severity`, `file`, `span` (`start`, `end`, `line`, `col`, `utf16_line`, `utf16_col`), `message`, `labels`, `notes`, and `fixes`.

---

### 2.4 `norn:lexer` (`src/lexer/token.odin`, `src/lexer/lexer.odin`, `src/lexer/lexer_test.odin`)

Depends only on `norn:source` and `norn:diag`.

- `Token_Kind :: enum u8` implementing **all 102 token kinds** from `specs/language/grammar.md` §2, organized in contiguous ranges (literals/special, punctuators/operators, active keywords, reserved keywords `trait`/`impl`/`where`).
- `Token_Id :: distinct u32`, `NO_TOKEN :: Token_Id(max(u32))`.
- `Token :: struct { kind: Token_Kind, start: u32 }` stored in `#soa[dynamic]Token` (5 bytes/token, pre-allocated to `len(file.text) / 8 + 16`).
- `Trivia_Kind :: enum u8 { Line_Comment }`, `Trivia_Span :: struct { kind: Trivia_Kind, span: source.Span }` stored in sorted `[dynamic]Trivia_Span` (with `find_trivia_in_range` binary search helper).
- `Lex_Result :: struct { tokens: #soa[dynamic]Token, trivia: [dynamic]Trivia_Span }` + `lex_result_destroy`.
- `lex(file: ^source.Source_File, diags: ^diag.Bag, allocator := context.allocator) -> Lex_Result` — strictly one-pass, context-free, zero backtracking:
  - Enforces all rules in `grammar.md` §1: ASCII identifiers + `_` (`Underscore`), exact numeric commit/boundary rules (no `01`, `1_`, `1__0`, `1_.5`, `42_n`, `123abc`, `1.5n`; `0..<n` and `0.foo` handled via 1-byte peek), single-line `"..."` strings (rejects raw `\n`, `\r`, U+2028, U+2029; validates escapes `\xHH` and `\u{H...}` excluding surrogates `0xD800..0xDFFF`), Zig-style `\\` multiline lines (CRLF stripped, EOF safe), `//` vs `///` vs `////` vs `//!`, maximal-munch punctuators (`...`, `..<`, `..=`, `..`, `>>>=`, `>>>`, `>>=`, `>>`, `?.`, `??`, etc.), and reserved keywords emitting clear diagnostics or reserved token kinds as specified.
  - Note on `MultilineStringLine` adjacency: store or expose a helper `multiline_lines_adjacent(file: ^source.Source_File, prev_end: u32, next_start: u32) -> bool` verifying only a single `\n` (optional `\r\n`) + horizontal whitespace (`' '`/`'\t'`) lies between consecutive `\\` lines (no blank lines, no `//` comments).
- `token_span(file: ^source.Source_File, tok: Token) -> source.Span` — Zig-style lazy re-lex from `tok.start` to compute exact `end` byte offset (verified 100% consistent with `lex`!).

---

### 2.5 `src/cli` (`src/cli/main.odin`)

Minimal M1 entry point importing `norn:source`, `norn:intern`, `norn:diag`, `norn:lexer` so `odin check src/cli`, `odin test src/cli -all-packages`, and `odin build src/cli` validate the entire M1 kernel end-to-end. Supports `norn version` and `norn lex [--format=json] <file>` for immediate manual/CLI testing.

---

## 3. Exit Criteria for M1

1. `odin run build.odin -file -- ci` passes with zero warnings/errors, ASan clean, zero memory leaks under `ODIN_TEST_FAIL_ON_BAD_MEMORY=true`.
2. Unit tests cover every package, all 102 tokens, every lexical edge case in `grammar.md` §1–2, deterministic diagnostic sorting & JSON output, and malformed/fuzz inputs (guaranteed termination, zero panics/OOB/leaks).
3. Two read-only red-team subagents (Safety/Perf + Lexer/Spec Compliance) audit M1; every real finding is fixed and locked down with a regression test before committing M1.
