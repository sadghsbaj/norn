package diag

import "base:runtime"
import "core:io"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"
import "norn:source"

SCHEMA_VERSION :: 1
DEFAULT_MAX_DIAGNOSTICS :: 256
MAX_SNIPPET_COLS :: 160

@(private = "file")
TAB_WIDTH :: 4

@(private = "file")
LEFT_ELLIPSIS :: "... "

@(private = "file")
RIGHT_ELLIPSIS :: " ..."

@(private = "file")
spaces_64 := [64]u8 {
	0 ..< 64 = ' ',
}

@(private = "file")
tildes_64 := [64]u8 {
	0 ..< 64 = '~',
}

@(private = "file")
dashes_64 := [64]u8 {
	0 ..< 64 = '-',
}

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
	code:     string, // stable code, e.g. "E0001"
	severity: Severity,
	file_id:  source.File_Id,
	span:     source.Span,
	message:  string,
	labels:   []Labeled_Span,
	notes:    []string,
	fixes:    []Fix_Edit,
}

// Owns all collected diagnostics along with cloned strings and slices so callers
// can pass transient formatted messages safely.
Bag :: struct {
	diagnostics:     [dynamic]Diagnostic,
	error_count:     int,
	max_diagnostics: int, // 0 = unlimited
	truncated_count: int,
	allocator:       mem.Allocator,
}

severity_string :: proc(severity: Severity) -> string {
	switch severity {
	case .Error:
		return "error"
	case .Warning:
		return "warning"
	case .Note:
		return "note"
	}
	return "error"
}

bag_init :: proc(
	bag: ^Bag,
	allocator := context.allocator,
	max_diagnostics := DEFAULT_MAX_DIAGNOSTICS,
) {
	if bag == nil {
		return
	}
	bag^ = {}
	bag.allocator = allocator
	bag.diagnostics.allocator = allocator
	bag.max_diagnostics = max(0, max_diagnostics)
}

bag_destroy :: proc(bag: ^Bag) {
	if bag == nil {
		return
	}
	for d in bag.diagnostics {
		destroy_diagnostic(d, bag.allocator)
	}
	delete(bag.diagnostics)
	bag^ = {}
}

// Deep-clones `d` into `bag`'s allocator and appends it to the bag.
// Rolls back all partial allocations if an allocator error occurs.
// When `max_diagnostics > 0` and the bag is full, drops further diagnostics
// without allocating while still tracking `truncated_count` and `error_count`.
bag_add :: proc(bag: ^Bag, d: Diagnostic) -> runtime.Allocator_Error {
	if bag == nil {
		return .Invalid_Argument
	}
	if bag.max_diagnostics > 0 && len(bag.diagnostics) >= bag.max_diagnostics {
		bag.truncated_count += 1
		if d.severity == .Error {
			bag.error_count += 1
		}
		return nil
	}
	if bag.allocator.procedure == nil {
		bag.allocator = context.allocator
		bag.diagnostics.allocator = bag.allocator
	}

	owned, clone_err := clone_diagnostic(d, bag.allocator)
	if clone_err != nil {
		return clone_err
	}

	if _, append_err := append(&bag.diagnostics, owned); append_err != nil {
		destroy_diagnostic(owned, bag.allocator)
		return append_err
	}

	if owned.severity == .Error {
		bag.error_count += 1
	}
	return nil
}

// Convenience helper for reporting a single-span error diagnostic.
bag_error :: proc(
	bag: ^Bag,
	code: string,
	file_id: source.File_Id,
	span: source.Span,
	message: string,
) -> runtime.Allocator_Error {
	return bag_add(
		bag,
		Diagnostic {
			code = code,
			severity = .Error,
			file_id = file_id,
			span = span,
			message = message,
		},
	)
}

bag_has_errors :: proc(bag: ^Bag) -> bool {
	if bag == nil {
		return false
	}
	return bag.error_count > 0
}

bag_count :: proc(bag: ^Bag) -> int {
	if bag == nil {
		return 0
	}
	return len(bag.diagnostics)
}

// Sorts diagnostics deterministically by (file_id, span.start, span.end, code, message).
bag_sort_deterministic :: proc(bag: ^Bag) {
	if bag == nil || len(bag.diagnostics) <= 1 {
		return
	}
	slice.stable_sort_by(bag.diagnostics[:], diagnostic_less)
}

// Renders a single diagnostic in human-readable terminal format.
// Handles nil/mismatched `file`, empty/EOF spans, control characters, tabs,
// mid-codepoint UTF-8 spans, long lines, and multi-line spans safely.
render_human :: proc(w: io.Writer, d: Diagnostic, file: ^source.Source_File) -> io.Error {
	has_primary_file := file != nil && d.file_id == file.id
	primary_pos: source.Line_Col
	if has_primary_file {
		primary_pos = source.line_col(file, d.span.start)
		path := len(file.path) > 0 ? file.path : "<unknown>"
		write_str(w, path) or_return
		write_byte(w, ':') or_return
		write_u32(w, primary_pos.line) or_return
		write_byte(w, ':') or_return
		write_u32(w, primary_pos.col) or_return
		write_str(w, ": ") or_return
	}

	write_str(w, severity_string(d.severity)) or_return
	if len(d.code) > 0 {
		write_byte(w, '[') or_return
		write_str(w, d.code) or_return
		write_byte(w, ']') or_return
	}
	write_str(w, ": ") or_return
	write_str(w, d.message) or_return
	write_byte(w, '\n') or_return

	// Attach a matching primary label inline with the primary caret when present.
	inline_primary_idx := -1
	if has_primary_file {
		for lbl, i in d.labels {
			if lbl.primary && lbl.file_id == d.file_id && lbl.span == d.span {
				inline_primary_idx = i
				break
			}
		}
	}

	max_line: u32 = 0
	if has_primary_file {
		max_line = primary_pos.line
	}
	if file != nil {
		for lbl, i in d.labels {
			if i == inline_primary_idx {
				continue
			}
			if lbl.file_id == file.id {
				lbl_pos := source.line_col(file, lbl.span.start)
				if lbl_pos.line > max_line {
					max_line = lbl_pos.line
				}
			}
		}
	}
	gutter_width := max_line > 0 ? decimal_digits(max_line) : 0

	if has_primary_file {
		write_gutter_empty(w, gutter_width) or_return
		inline_label := inline_primary_idx >= 0 ? d.labels[inline_primary_idx].label : ""
		render_snippet_line(w, file, d.span, inline_label, true, gutter_width) or_return
	}

	for lbl, i in d.labels {
		if i == inline_primary_idx {
			continue
		}
		if file != nil && lbl.file_id == file.id {
			write_gutter_empty(w, gutter_width) or_return
			render_snippet_line(w, file, lbl.span, lbl.label, lbl.primary, gutter_width) or_return
		} else if len(lbl.label) > 0 {
			write_spaces(w, gutter_width) or_return
			write_str(w, " = label: ") or_return
			write_str(w, lbl.label) or_return
			write_byte(w, '\n') or_return
		}
	}

	for note in d.notes {
		write_spaces(w, gutter_width) or_return
		write_str(w, " = note: ") or_return
		write_str(w, note) or_return
		write_byte(w, '\n') or_return
	}

	return .None
}

// Renders diagnostics in deterministic, versioned RFC-8259 JSON format.
render_json :: proc(w: io.Writer, diags: []Diagnostic, files: []^source.Source_File) -> io.Error {
	write_str(w, `{"schema_version":`) or_return
	write_u32(w, SCHEMA_VERSION) or_return
	write_str(w, `,"diagnostics":[`) or_return

	for d, i in diags {
		if i > 0 {
			write_byte(w, ',') or_return
		}
		file := find_source_file(files, d.file_id)

		write_str(w, `{"code":`) or_return
		write_json_string(w, d.code) or_return

		write_str(w, `,"severity":`) or_return
		write_json_string(w, severity_string(d.severity)) or_return

		write_str(w, `,"file":`) or_return
		write_json_file_path(w, file) or_return

		write_str(w, `,"span":`) or_return
		write_json_span(w, d.span, file) or_return

		write_str(w, `,"message":`) or_return
		write_json_string(w, d.message) or_return

		write_str(w, `,"labels":[`) or_return
		for lbl, li in d.labels {
			if li > 0 {
				write_byte(w, ',') or_return
			}
			lbl_file := find_source_file(files, lbl.file_id)
			write_str(w, `{"file":`) or_return
			write_json_file_path(w, lbl_file) or_return
			write_str(w, `,"span":`) or_return
			write_json_span(w, lbl.span, lbl_file) or_return
			write_str(w, `,"label":`) or_return
			write_json_string(w, lbl.label) or_return
			write_str(w, `,"primary":`) or_return
			write_str(w, lbl.primary ? "true" : "false") or_return
			write_byte(w, '}') or_return
		}

		write_str(w, `],"notes":[`) or_return
		for note, ni in d.notes {
			if ni > 0 {
				write_byte(w, ',') or_return
			}
			write_json_string(w, note) or_return
		}

		write_str(w, `],"fixes":[`) or_return
		for fix, fi in d.fixes {
			if fi > 0 {
				write_byte(w, ',') or_return
			}
			fix_file := find_source_file(files, fix.file_id)
			write_str(w, `{"file":`) or_return
			write_json_file_path(w, fix_file) or_return
			write_str(w, `,"span":`) or_return
			write_json_span(w, fix.span, fix_file) or_return
			write_str(w, `,"replacement":`) or_return
			write_json_string(w, fix.replacement) or_return
			write_byte(w, '}') or_return
		}

		write_str(w, `]}`) or_return
	}

	write_str(w, "]}\n") or_return
	return .None
}

@(private = "file")
clone_string :: proc(s: string, allocator: mem.Allocator) -> (string, runtime.Allocator_Error) {
	if len(s) == 0 {
		return "", nil
	}
	return strings.clone(s, allocator)
}

@(private = "file")
clone_diagnostic :: proc(
	d: Diagnostic,
	allocator: mem.Allocator,
) -> (
	owned: Diagnostic,
	err: runtime.Allocator_Error,
) {
	owned.severity = d.severity
	owned.file_id = d.file_id
	owned.span = d.span

	owned.code, err = clone_string(d.code, allocator)
	if err != nil {
		return {}, err
	}

	owned.message, err = clone_string(d.message, allocator)
	if err != nil {
		destroy_diagnostic(owned, allocator)
		return {}, err
	}

	if len(d.labels) > 0 {
		owned.labels, err = make([]Labeled_Span, len(d.labels), allocator)
		if err != nil {
			destroy_diagnostic(owned, allocator)
			return {}, err
		}
		for lbl, i in d.labels {
			cloned_label, lbl_err := clone_string(lbl.label, allocator)
			if lbl_err != nil {
				destroy_diagnostic(owned, allocator)
				return {}, lbl_err
			}
			owned.labels[i] = Labeled_Span {
				file_id = lbl.file_id,
				span    = lbl.span,
				label   = cloned_label,
				primary = lbl.primary,
			}
		}
	}

	if len(d.notes) > 0 {
		owned.notes, err = make([]string, len(d.notes), allocator)
		if err != nil {
			destroy_diagnostic(owned, allocator)
			return {}, err
		}
		for note, i in d.notes {
			cloned_note, note_err := clone_string(note, allocator)
			if note_err != nil {
				destroy_diagnostic(owned, allocator)
				return {}, note_err
			}
			owned.notes[i] = cloned_note
		}
	}

	if len(d.fixes) > 0 {
		owned.fixes, err = make([]Fix_Edit, len(d.fixes), allocator)
		if err != nil {
			destroy_diagnostic(owned, allocator)
			return {}, err
		}
		for fix, i in d.fixes {
			cloned_rep, rep_err := clone_string(fix.replacement, allocator)
			if rep_err != nil {
				destroy_diagnostic(owned, allocator)
				return {}, rep_err
			}
			owned.fixes[i] = Fix_Edit {
				file_id     = fix.file_id,
				span        = fix.span,
				replacement = cloned_rep,
			}
		}
	}

	return owned, nil
}

@(private = "file")
destroy_diagnostic :: proc(d: Diagnostic, allocator: mem.Allocator) {
	delete(d.code, allocator)
	delete(d.message, allocator)

	for lbl in d.labels {
		delete(lbl.label, allocator)
	}
	delete(d.labels, allocator)

	for note in d.notes {
		delete(note, allocator)
	}
	delete(d.notes, allocator)

	for fix in d.fixes {
		delete(fix.replacement, allocator)
	}
	delete(d.fixes, allocator)
}

@(private = "file")
diagnostic_less :: proc(a, b: Diagnostic) -> bool {
	if a.file_id != b.file_id {
		return u32(a.file_id) < u32(b.file_id)
	}
	if a.span.start != b.span.start {
		return a.span.start < b.span.start
	}
	if a.span.end != b.span.end {
		return a.span.end < b.span.end
	}
	if a.code != b.code {
		return a.code < b.code
	}
	if a.message != b.message {
		return a.message < b.message
	}
	return u8(a.severity) < u8(b.severity)
}

@(private = "file")
find_source_file :: proc(
	files: []^source.Source_File,
	file_id: source.File_Id,
) -> ^source.Source_File {
	if file_id == source.NO_FILE || len(files) == 0 {
		return nil
	}

	idx := u64(file_id)
	if idx < u64(len(files)) && files[idx] != nil && files[idx].id == file_id {
		return files[idx]
	}

	for f in files {
		if f != nil && f.id == file_id {
			return f
		}
	}
	return nil
}

@(private = "file")
render_snippet_line :: proc(
	w: io.Writer,
	file: ^source.Source_File,
	span: source.Span,
	label: string,
	primary: bool,
	gutter_width: int,
) -> io.Error {
	text_len := u32(len(file.text))
	clamped_start := min(span.start, text_len)
	clamped_end := min(span.end, text_len)

	start_pos := source.line_col(file, clamped_start)
	line_str := source.line_text(file, start_pos.line)

	start_byte := snap_utf8_floor(line_str, clamp(int(start_pos.col) - 1, 0, len(line_str)))
	end_byte := start_byte
	if clamped_end > clamped_start {
		end_pos := source.line_col(file, clamped_end)
		if end_pos.line == start_pos.line {
			raw_end := clamp(int(end_pos.col) - 1, start_byte, len(line_str))
			end_byte = snap_utf8_ceil(line_str, raw_end)
		} else {
			end_byte = len(line_str)
		}
	}

	win_start := 0
	win_end := len(line_str)
	left_truncated := false
	right_truncated := false
	if !fits_in_cols(line_str, MAX_SNIPPET_COLS) {
		win_start, win_end, left_truncated, right_truncated = compute_snippet_window(
			line_str,
			start_byte,
			end_byte,
		)
	}

	// Source line with right-aligned line number gutter.
	line_digits := decimal_digits(start_pos.line)
	write_spaces(w, gutter_width - line_digits) or_return
	write_u32(w, start_pos.line) or_return
	write_str(w, " | ") or_return
	if left_truncated {
		write_str(w, LEFT_ELLIPSIS) or_return
	}
	write_snippet_sanitized(w, line_str[win_start:win_end]) or_return
	if right_truncated {
		write_str(w, RIGHT_ELLIPSIS) or_return
	}
	write_byte(w, '\n') or_return

	// Caret/underline row.
	write_spaces(w, gutter_width) or_return
	write_str(w, " | ") or_return

	indent_cols := display_cols(line_str[win_start:start_byte])
	if left_truncated {
		indent_cols += len(LEFT_ELLIPSIS)
	}
	write_spaces(w, indent_cols) or_return

	vis_end := clamp(end_byte, start_byte, win_end)
	underline_len := max(1, display_cols(line_str[start_byte:vis_end]))

	if primary {
		write_byte(w, '^') or_return
		if underline_len > 1 {
			write_repeated(w, tildes_64[:], underline_len - 1) or_return
		}
	} else {
		write_repeated(w, dashes_64[:], underline_len) or_return
	}

	if len(label) > 0 {
		write_byte(w, ' ') or_return
		write_str(w, label) or_return
	}
	write_byte(w, '\n') or_return
	return .None
}

// Snaps a byte index backward to a UTF-8 rune boundary (preserving len(s)).
@(private = "file")
snap_utf8_floor :: proc(s: string, idx: int) -> int {
	pos := clamp(idx, 0, len(s))
	for pos > 0 && pos < len(s) && !utf8.rune_start(s[pos]) {
		pos -= 1
	}
	return pos
}

// Snaps a byte index forward to a UTF-8 rune boundary (up to len(s)).
@(private = "file")
snap_utf8_ceil :: proc(s: string, idx: int) -> int {
	pos := clamp(idx, 0, len(s))
	for pos < len(s) && !utf8.rune_start(s[pos]) {
		pos += 1
	}
	return pos
}

@(private = "file")
snippet_rune_cols :: proc(r: rune) -> int {
	if r == '\t' {
		return TAB_WIDTH
	}
	return 1
}

@(private = "file")
display_cols :: proc(s: string) -> int {
	cols := 0
	i := 0
	for i < len(s) {
		b := s[i]
		if b < utf8.RUNE_SELF {
			if b == '\t' {
				cols += TAB_WIDTH
			} else {
				cols += 1
			}
			i += 1
			continue
		}
		_, w := utf8.decode_rune_in_string(s[i:])
		if w <= 0 {
			break
		}
		cols += 1
		i += w
	}
	return cols
}

@(private = "file")
fits_in_cols :: proc(s: string, max_cols: int) -> bool {
	cols := 0
	i := 0
	for i < len(s) {
		b := s[i]
		if b < utf8.RUNE_SELF {
			cols += b == '\t' ? TAB_WIDTH : 1
			if cols > max_cols {
				return false
			}
			i += 1
			continue
		}
		_, w := utf8.decode_rune_in_string(s[i:])
		if w <= 0 {
			break
		}
		cols += 1
		if cols > max_cols {
			return false
		}
		i += w
	}
	return true
}

@(private = "file")
walk_backward_cols :: proc(
	s: string,
	from_byte: int,
	max_cols: int,
) -> (
	byte_pos: int,
	cols: int,
) {
	pos := from_byte
	used := 0
	for pos > 0 {
		r, w := utf8.decode_last_rune_in_string(s[:pos])
		if w <= 0 {
			break
		}
		rc := snippet_rune_cols(r)
		if used + rc > max_cols {
			break
		}
		pos -= w
		used += rc
	}
	return pos, used
}

@(private = "file")
walk_forward_cols :: proc(
	s: string,
	from_byte: int,
	limit_byte: int,
	max_cols: int,
) -> (
	byte_pos: int,
	cols: int,
) {
	pos := from_byte
	used := 0
	for pos < limit_byte {
		r, w := utf8.decode_rune_in_string(s[pos:limit_byte])
		if w <= 0 {
			break
		}
		rc := snippet_rune_cols(r)
		if used + rc > max_cols {
			break
		}
		pos += w
		used += rc
	}
	return pos, used
}

// Selects a UTF-8 aligned excerpt around [start_byte, end_byte) that fits within
// MAX_SNIPPET_COLS including any "... " / " ..." ellipsis markers.
@(private = "file")
compute_snippet_window :: proc(
	line_str: string,
	start_byte: int,
	end_byte: int,
) -> (
	win_start: int,
	win_end: int,
	left_truncated: bool,
	right_truncated: bool,
) {
	inner_budget := MAX_SNIPPET_COLS - len(LEFT_ELLIPSIS) - len(RIGHT_ELLIPSIS)

	_, span_cols := walk_forward_cols(line_str, start_byte, end_byte, MAX_SNIPPET_COLS)
	want_left: int
	if span_cols >= inner_budget {
		want_left = min(16, inner_budget / 4)
	} else {
		want_left = (inner_budget - max(1, span_cols)) / 2
	}

	tail_end, tail_cols := walk_forward_cols(line_str, start_byte, len(line_str), MAX_SNIPPET_COLS)
	need_tail := max(1, tail_cols)
	right_only_budget := MAX_SNIPPET_COLS - len(LEFT_ELLIPSIS)
	if tail_end == len(line_str) && need_tail <= right_only_budget {
		win_start, _ = walk_backward_cols(line_str, start_byte, right_only_budget - need_tail)
		win_end = len(line_str)
		return win_start, win_end, win_start > 0, false
	}

	left_only_budget := MAX_SNIPPET_COLS - len(RIGHT_ELLIPSIS)
	probe_start, _ := walk_backward_cols(line_str, start_byte, want_left + len(LEFT_ELLIPSIS))
	if probe_start == 0 {
		win_start = 0
		win_end, _ = walk_forward_cols(line_str, 0, len(line_str), left_only_budget)
		return win_start, win_end, false, win_end < len(line_str)
	}

	win_start, _ = walk_backward_cols(line_str, start_byte, want_left)
	win_end, _ = walk_forward_cols(line_str, win_start, len(line_str), inner_budget)
	return win_start, win_end, win_start > 0, win_end < len(line_str)
}

// Writes a source snippet slice while expanding `\t` to TAB_WIDTH spaces and
// replacing ASCII control characters (< 0x20 or 0x7F) with a single visible space.
@(private = "file")
write_snippet_sanitized :: proc(w: io.Writer, s: string) -> io.Error {
	chunk_start := 0
	i := 0
	for i < len(s) {
		b := s[i]
		if b < utf8.RUNE_SELF {
			if b >= 0x20 && b != 0x7F {
				i += 1
				continue
			}

			if i > chunk_start {
				write_str(w, s[chunk_start:i]) or_return
			}
			if b == '\t' {
				write_spaces(w, TAB_WIDTH) or_return
			} else {
				write_byte(w, ' ') or_return
			}
			i += 1
			chunk_start = i
			continue
		}

		r, width := utf8.decode_rune_in_string(s[i:])
		if r == utf8.RUNE_ERROR && width == 1 {
			if i > chunk_start {
				write_str(w, s[chunk_start:i]) or_return
			}
			write_str(w, "\uFFFD") or_return
			i += 1
			chunk_start = i
			continue
		}
		i += width
	}

	if chunk_start < len(s) {
		write_str(w, s[chunk_start:]) or_return
	}
	return .None
}

@(private = "file")
write_gutter_empty :: proc(w: io.Writer, gutter_width: int) -> io.Error {
	write_spaces(w, gutter_width) or_return
	write_str(w, " |\n") or_return
	return .None
}

@(private = "file")
write_repeated :: proc(w: io.Writer, fill: []u8, count: int) -> io.Error {
	remaining := count
	for remaining > 0 {
		chunk := min(remaining, len(fill))
		_, err := io.write(w, fill[:chunk])
		if err != nil {
			return err
		}
		remaining -= chunk
	}
	return .None
}

@(private = "file")
write_spaces :: proc(w: io.Writer, count: int) -> io.Error {
	return write_repeated(w, spaces_64[:], count)
}

@(private = "file")
decimal_digits :: proc(v: u32) -> int {
	n := v
	digits := 1
	for n >= 10 {
		n /= 10
		digits += 1
	}
	return digits
}

@(private = "file")
write_json_file_path :: proc(w: io.Writer, file: ^source.Source_File) -> io.Error {
	if file == nil {
		return write_str(w, "null")
	}
	return write_json_string(w, file.path)
}

@(private = "file")
write_json_span :: proc(w: io.Writer, span: source.Span, file: ^source.Source_File) -> io.Error {
	lc, u16 := source.line_col_and_utf16(file, span.start)

	write_str(w, `{"start":`) or_return
	write_u32(w, span.start) or_return
	write_str(w, `,"end":`) or_return
	write_u32(w, span.end) or_return
	write_str(w, `,"line":`) or_return
	write_u32(w, lc.line) or_return
	write_str(w, `,"col":`) or_return
	write_u32(w, lc.col) or_return
	write_str(w, `,"utf16_line":`) or_return
	write_u32(w, u16.line) or_return
	write_str(w, `,"utf16_col":`) or_return
	write_u32(w, u16.col) or_return
	write_byte(w, '}') or_return
	return .None
}

// Writes an RFC-8259 escaped JSON string literal, flushing clean runs in bulk.
// Invalid UTF-8 bytes are replaced with `\uFFFD` so the output is always valid JSON.
@(private = "file")
write_json_string :: proc(w: io.Writer, s: string) -> io.Error {
	hex_digits := "0123456789abcdef"

	write_byte(w, '"') or_return

	chunk_start := 0
	i := 0
	for i < len(s) {
		b := s[i]
		if b < utf8.RUNE_SELF {
			if b >= 0x20 && b != '"' && b != '\\' {
				i += 1
				continue
			}

			if i > chunk_start {
				write_str(w, s[chunk_start:i]) or_return
			}

			switch b {
			case '"':
				write_str(w, `\"`) or_return
			case '\\':
				write_str(w, `\\`) or_return
			case '\b':
				write_str(w, `\b`) or_return
			case '\f':
				write_str(w, `\f`) or_return
			case '\n':
				write_str(w, `\n`) or_return
			case '\r':
				write_str(w, `\r`) or_return
			case '\t':
				write_str(w, `\t`) or_return
			case:
				esc := [6]u8{'\\', 'u', '0', '0', hex_digits[b >> 4], hex_digits[b & 0x0F]}
				write_str(w, string(esc[:])) or_return
			}

			i += 1
			chunk_start = i
			continue
		}

		r, width := utf8.decode_rune_in_string(s[i:])
		if r == utf8.RUNE_ERROR && width == 1 {
			if i > chunk_start {
				write_str(w, s[chunk_start:i]) or_return
			}
			write_str(w, `\uFFFD`) or_return
			i += 1
			chunk_start = i
			continue
		}

		i += width
	}

	if chunk_start < len(s) {
		write_str(w, s[chunk_start:]) or_return
	}

	write_byte(w, '"') or_return
	return .None
}

@(private = "file")
write_str :: proc(w: io.Writer, s: string) -> io.Error {
	_, err := io.write_string(w, s)
	return err
}

@(private = "file")
write_byte :: proc(w: io.Writer, b: u8) -> io.Error {
	return io.write_byte(w, b)
}

@(private = "file")
write_u32 :: proc(w: io.Writer, v: u32) -> io.Error {
	_, err := io.write_uint(w, uint(v))
	return err
}
