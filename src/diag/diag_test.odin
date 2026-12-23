package diag

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:mem"
import "core:strings"
import "core:testing"
import "norn:source"

@(test)
test_bag_add_error_counts_and_cloning :: proc(t: ^testing.T) {
	bag: Bag
	bag_init(&bag)
	defer bag_destroy(&bag)

	testing.expect_value(t, bag_count(&bag), 0)
	testing.expect(t, !bag_has_errors(&bag), "empty bag must not have errors")

	// Warning and note should not flip bag_has_errors.
	warn_err := bag_add(
		&bag,
		Diagnostic {
			code = "W0001",
			severity = .Warning,
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 3},
			message = "unused variable",
		},
	)
	testing.expect_value(t, warn_err, runtime.Allocator_Error.None)
	testing.expect_value(t, bag_count(&bag), 1)
	testing.expect(t, !bag_has_errors(&bag), "warning alone must not mark bag as having errors")

	// Transient formatted strings and stack slices must be deeply cloned by bag_add.
	{
		transient_msg := fmt.aprintf("unexpected token `%s`", "@")
		defer delete(transient_msg)

		transient_label := fmt.aprintf("invalid char at %d", 8)
		defer delete(transient_label)

		transient_note := fmt.aprintf("hint %d", 1)
		defer delete(transient_note)

		transient_rep := fmt.aprintf("id_%d", 42)
		defer delete(transient_rep)

		labels := [?]Labeled_Span {
			{
				file_id = source.File_Id(0),
				span = source.Span{start = 8, end = 9},
				label = transient_label,
				primary = true,
			},
		}
		notes := [?]string{transient_note}
		fixes := [?]Fix_Edit {
			{
				file_id = source.File_Id(0),
				span = source.Span{start = 8, end = 9},
				replacement = transient_rep,
			},
		}

		add_err := bag_add(
			&bag,
			Diagnostic {
				code = "E0001",
				severity = .Error,
				file_id = source.File_Id(0),
				span = source.Span{start = 8, end = 9},
				message = transient_msg,
				labels = labels[:],
				notes = notes[:],
				fixes = fixes[:],
			},
		)
		testing.expect_value(t, add_err, runtime.Allocator_Error.None)
	}

	// Convenience helper bag_error.
	helper_err := bag_error(
		&bag,
		"E0002",
		source.File_Id(1),
		source.Span{start = 2, end = 5},
		"bad",
	)
	testing.expect_value(t, helper_err, runtime.Allocator_Error.None)

	testing.expect_value(t, bag_count(&bag), 3)
	testing.expect(t, bag_has_errors(&bag), "bag should report errors")
	testing.expect_value(t, bag.error_count, 2)

	// Verify deep-cloned contents remain intact after transient buffers were freed.
	d := bag.diagnostics[1]
	testing.expect_value(t, d.code, "E0001")
	testing.expect_value(t, d.message, "unexpected token `@`")
	testing.expect_value(t, len(d.labels), 1)
	testing.expect_value(t, d.labels[0].label, "invalid char at 8")
	testing.expect_value(t, len(d.notes), 1)
	testing.expect_value(t, d.notes[0], "hint 1")
	testing.expect_value(t, len(d.fixes), 1)
	testing.expect_value(t, d.fixes[0].replacement, "id_42")
}

@(test)
test_bag_nil_and_zero_init_safety :: proc(t: ^testing.T) {
	bag_init(nil)
	bag_destroy(nil)
	bag_sort_deterministic(nil)
	testing.expect_value(t, bag_count(nil), 0)
	testing.expect(t, !bag_has_errors(nil), "nil bag must not have errors")
	testing.expect_value(
		t,
		bag_error(nil, "E0001", source.File_Id(0), source.Span{}, "msg"),
		runtime.Allocator_Error.Invalid_Argument,
	)

	// Zero-initialized Bag without explicit bag_init should still work cleanly.
	zero_bag: Bag
	defer bag_destroy(&zero_bag)

	err := bag_error(&zero_bag, "E0010", source.File_Id(0), source.Span{start = 0, end = 1}, "ok")
	testing.expect_value(t, err, runtime.Allocator_Error.None)
	testing.expect_value(t, bag_count(&zero_bag), 1)
	testing.expect(t, bag_has_errors(&zero_bag), "zero-init bag should track errors")
}

@(test)
test_bag_sort_deterministic :: proc(t: ^testing.T) {
	bag: Bag
	bag_init(&bag)
	defer bag_destroy(&bag)

	// Insert intentionally unsorted across file_id, span.start, span.end, code, message.
	_ = bag_error(&bag, "E0002", source.File_Id(2), source.Span{start = 1, end = 2}, "m")
	_ = bag_error(&bag, "E0001", source.File_Id(1), source.Span{start = 5, end = 8}, "zeta")
	_ = bag_error(&bag, "E0001", source.File_Id(1), source.Span{start = 5, end = 8}, "alpha")
	_ = bag_error(&bag, "E0000", source.File_Id(1), source.Span{start = 5, end = 8}, "zzz")
	_ = bag_error(&bag, "E0009", source.File_Id(1), source.Span{start = 5, end = 6}, "shorter end")
	_ = bag_error(
		&bag,
		"E0099",
		source.File_Id(1),
		source.Span{start = 2, end = 9},
		"earlier start",
	)
	_ = bag_error(&bag, "E0050", source.File_Id(0), source.Span{start = 99, end = 100}, "file 0")

	bag_sort_deterministic(&bag)

	testing.expect_value(t, bag.diagnostics[0].file_id, source.File_Id(0))
	testing.expect_value(t, bag.diagnostics[1].span.start, u32(2))
	testing.expect_value(t, bag.diagnostics[2].span.end, u32(6))
	testing.expect_value(t, bag.diagnostics[3].code, "E0000")
	testing.expect_value(t, bag.diagnostics[4].code, "E0001")
	testing.expect_value(t, bag.diagnostics[4].message, "alpha")
	testing.expect_value(t, bag.diagnostics[5].code, "E0001")
	testing.expect_value(t, bag.diagnostics[5].message, "zeta")
	testing.expect_value(t, bag.diagnostics[6].file_id, source.File_Id(2))

	// Sorting again must remain identical.
	bag_sort_deterministic(&bag)
	testing.expect_value(t, bag.diagnostics[4].message, "alpha")
	testing.expect_value(t, bag.diagnostics[5].message, "zeta")
}

@(test)
test_render_human_ascii_labels_and_notes :: proc(t: ^testing.T) {
	src := "let x = 1;\nlet x = 2;\n"
	file, src_err := source.source_init(source.File_Id(0), "dup.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// Line 1: "let x = 1;\n" -> 'x' at byte 4..5
	// Line 2: "let x = 2;\n" -> 'x' at byte 15..16
	labels := [?]Labeled_Span {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 15, end = 16},
			label = "redeclared here",
			primary = true,
		},
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 4, end = 5},
			label = "first declared here",
			primary = false,
		},
		{
			file_id = source.File_Id(99),
			span = source.Span{start = 0, end = 1},
			label = "external context",
			primary = false,
		},
	}
	notes := [?]string{"shadowing is disallowed in the same scope"}

	d := Diagnostic {
		code = "E0102",
		severity = .Error,
		file_id = source.File_Id(0),
		span = source.Span{start = 15, end = 16},
		message = "duplicate binding `x`",
		labels = labels[:],
		notes = notes[:],
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	render_err := render_human(strings.to_writer(&b), d, &file)
	testing.expect_value(t, render_err, io.Error.None)

	expected := strings.concatenate(
		{
			"dup.norn:2:5: error[E0102]: duplicate binding `x`\n",
			"  |\n",
			"2 | let x = 2;\n",
			"  |     ^ redeclared here\n",
			"  |\n",
			"1 | let x = 1;\n",
			"  |     - first declared here\n",
			"  = label: external context\n",
			"  = note: shadowing is disallowed in the same scope\n",
		},
	)
	defer delete(expected)

	testing.expect_value(t, strings.to_string(b), expected)
}

@(test)
test_render_human_utf8_multiline_eof_and_nil_file :: proc(t: ^testing.T) {
	// Line 1: "\taé😀foo\n"
	// Bytes: '\t'(0), 'a'(1), 'é'(2..4), '😀'(4..8), 'f'(8), 'o'(9), 'o'(10), '\n'(11)
	// Line 2: "bar\n" (12..16)
	src := "\taé😀foo\nbar\n"
	file, src_err := source.source_init(source.File_Id(1), "utf8.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// 1) UTF-8 + tab prefix with multi-char span "foo" (8..11).
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "W0002",
			severity = .Warning,
			file_id = source.File_Id(1),
			span = source.Span{start = 8, end = 11},
			message = "check utf8 alignment",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)

		expected := strings.concatenate(
			{
				"utf8.norn:1:9: warning[W0002]: check utf8 alignment\n",
				"  |\n",
				"1 |     aé😀foo\n",
				"  |        ^~~\n",
			},
		)
		defer delete(expected)
		testing.expect_value(t, strings.to_string(b), expected)
	}

	// 2) Multi-line span (from 'f' on line 1 to 'r' on line 2) must clamp to end of line 1.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0003",
			severity = .Error,
			file_id = source.File_Id(1),
			span = source.Span{start = 8, end = 15},
			message = "unterminated block",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		out := strings.to_string(b)
		testing.expect(
			t,
			strings.contains(out, "  |        ^~~\n"),
			"multiline span should underline to line end",
		)
	}

	// 3) EOF / out-of-range span must not panic and renders a single caret.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0004",
			severity = .Error,
			file_id = source.File_Id(1),
			span = source.Span{start = 999, end = 1200},
			message = "unexpected EOF",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		out := strings.to_string(b)
		testing.expect(
			t,
			strings.contains(out, "utf8.norn:3:1: error[E0004]: unexpected EOF\n"),
			"EOF line/col",
		)
		testing.expect(t, strings.contains(out, "  | ^\n"), "EOF should render single caret")
	}

	// 4) Nil file fallback must not panic and still renders notes and labels.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		notes := [?]string{"internal detail"}
		d := Diagnostic {
			code = "",
			severity = .Note,
			file_id = source.NO_FILE,
			span = source.Span{start = 0, end = 0},
			message = "global notice",
			notes = notes[:],
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, nil), io.Error.None)
		expected := "note: global notice\n = note: internal detail\n"
		testing.expect_value(t, strings.to_string(b), expected)
	}
}

@(test)
test_render_json_schema_utf16_and_fixes :: proc(t: ^testing.T) {
	// Line 1: "a😀z\n" -> 'a'(0), '😀'(1..5, 2 UTF-16 units), 'z'(5, UTF-16 col 3)
	src := "a😀z\nlet y = 1;"
	file0, err0 := source.source_init(source.File_Id(0), "emoji.norn", transmute([]u8)src)
	defer source.source_destroy(&file0)
	testing.expect_value(t, err0, source.Source_Error.None)
	files := [?]^source.Source_File{&file0}

	labels := [?]Labeled_Span {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 5, end = 6},
			label = "after emoji",
			primary = true,
		},
	}
	notes := [?]string{"surrogate pair takes 2 UTF-16 code units"}
	fixes := [?]Fix_Edit {
		{file_id = source.File_Id(0), span = source.Span{start = 5, end = 6}, replacement = "w"},
	}

	diags := [?]Diagnostic {
		{
			code = "E0020",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 5, end = 6},
			message = "bad char after emoji",
			labels = labels[:],
			notes = notes[:],
			fixes = fixes[:],
		},
		{
			code = "W0099",
			severity = .Warning,
			file_id = source.File_Id(404),
			span = source.Span{start = 10, end = 12},
			message = "missing source file",
		},
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	render_err := render_json(strings.to_writer(&b), diags[:], files[:])
	testing.expect_value(t, render_err, io.Error.None)

	parsed, parse_err := json.parse_string(strings.to_string(b), .JSON, parse_integers = true)
	defer json.destroy_value(parsed)
	testing.expect_value(t, parse_err, json.Error.None)

	root := parsed.(json.Object)
	testing.expect_value(t, root["schema_version"].(json.Integer), json.Integer(1))

	arr := root["diagnostics"].(json.Array)
	testing.expect_value(t, len(arr), 2)

	// Verify first diagnostic including UTF-16 position after surrogate pair and Fix_Edit.
	d0 := arr[0].(json.Object)
	testing.expect_value(t, d0["code"].(json.String), "E0020")
	testing.expect_value(t, d0["severity"].(json.String), "error")
	testing.expect_value(t, d0["file"].(json.String), "emoji.norn")
	testing.expect_value(t, d0["message"].(json.String), "bad char after emoji")

	span0 := d0["span"].(json.Object)
	testing.expect_value(t, span0["start"].(json.Integer), json.Integer(5))
	testing.expect_value(t, span0["end"].(json.Integer), json.Integer(6))
	testing.expect_value(t, span0["line"].(json.Integer), json.Integer(1))
	testing.expect_value(t, span0["col"].(json.Integer), json.Integer(6))
	testing.expect_value(t, span0["utf16_line"].(json.Integer), json.Integer(0))
	testing.expect_value(t, span0["utf16_col"].(json.Integer), json.Integer(3))

	lbls0 := d0["labels"].(json.Array)
	testing.expect_value(t, len(lbls0), 1)
	lbl0 := lbls0[0].(json.Object)
	testing.expect_value(t, lbl0["file"].(json.String), "emoji.norn")
	testing.expect_value(t, lbl0["label"].(json.String), "after emoji")
	testing.expect_value(t, lbl0["primary"].(json.Boolean), true)

	notes0 := d0["notes"].(json.Array)
	testing.expect_value(t, len(notes0), 1)
	testing.expect_value(t, notes0[0].(json.String), "surrogate pair takes 2 UTF-16 code units")

	fixes0 := d0["fixes"].(json.Array)
	testing.expect_value(t, len(fixes0), 1)
	fix0 := fixes0[0].(json.Object)
	testing.expect_value(t, fix0["file"].(json.String), "emoji.norn")
	testing.expect_value(t, fix0["replacement"].(json.String), "w")
	fix0_span := fix0["span"].(json.Object)
	testing.expect_value(t, fix0_span["utf16_col"].(json.Integer), json.Integer(3))

	// Verify second diagnostic with missing file falls back to null file and zero line/col.
	d1 := arr[1].(json.Object)
	testing.expect_value(t, d1["code"].(json.String), "W0099")
	testing.expect_value(t, d1["severity"].(json.String), "warning")
	_, is_null := d1["file"].(json.Null)
	testing.expect(t, is_null, "missing file should serialize as JSON null")
	span1 := d1["span"].(json.Object)
	testing.expect_value(t, span1["start"].(json.Integer), json.Integer(10))
	testing.expect_value(t, span1["end"].(json.Integer), json.Integer(12))
	testing.expect_value(t, span1["line"].(json.Integer), json.Integer(0))
	testing.expect_value(t, span1["col"].(json.Integer), json.Integer(0))
	testing.expect_value(t, span1["utf16_line"].(json.Integer), json.Integer(0))
	testing.expect_value(t, span1["utf16_col"].(json.Integer), json.Integer(0))
}

@(test)
test_render_json_rfc8259_escaping_and_empty :: proc(t: ^testing.T) {
	// Test empty diagnostics slice first.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		testing.expect_value(t, render_json(strings.to_writer(&b), nil, nil), io.Error.None)
		testing.expect_value(
			t,
			strings.to_string(b),
			"{\"schema_version\":1,\"diagnostics\":[]}\n",
		)
	}

	// Build a tricky message containing quotes, backslashes, standard escapes, and raw control chars.
	tricky_bytes := [?]u8 {
		'a',
		'"',
		'\\',
		'\n',
		'\r',
		'\t',
		'\b',
		'\f',
		0x00,
		0x01,
		0x1B,
		0x1F,
		'z',
	}
	tricky := string(tricky_bytes[:])

	src := "x"
	file0, src_err := source.source_init(
		source.File_Id(0),
		`dir\"weird"\file.norn`,
		transmute([]u8)src,
	)
	defer source.source_destroy(&file0)
	testing.expect_value(t, src_err, source.Source_Error.None)
	files := [?]^source.Source_File{&file0}

	fixes := [?]Fix_Edit {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 1},
			replacement = tricky,
		},
	}
	diags := [?]Diagnostic {
		{
			code = "E0099",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 1},
			message = tricky,
			fixes = fixes[:],
		},
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	testing.expect_value(t, render_json(strings.to_writer(&b), diags[:], files[:]), io.Error.None)
	raw_json := strings.to_string(b)

	// Confirm control bytes are explicitly escaped in raw output.
	testing.expect(t, strings.contains(raw_json, `\u0000`), "NUL must be escaped as \\u0000")
	testing.expect(t, strings.contains(raw_json, `\u001b`), "ESC must be escaped as \\u001b")
	testing.expect(t, strings.contains(raw_json, `\u001f`), "0x1F must be escaped as \\u001f")

	// Strict JSON parse must succeed and round-trip every byte identically.
	parsed, parse_err := json.parse_string(raw_json, .JSON, parse_integers = true)
	defer json.destroy_value(parsed)
	testing.expect_value(t, parse_err, json.Error.None)

	root := parsed.(json.Object)
	d0 := root["diagnostics"].(json.Array)[0].(json.Object)
	testing.expect_value(t, d0["file"].(json.String), `dir\"weird"\file.norn`)
	testing.expect_value(t, d0["message"].(json.String), tricky)
	fix0 := d0["fixes"].(json.Array)[0].(json.Object)
	testing.expect_value(t, fix0["replacement"].(json.String), tricky)
}

@(private = "file")
Failing_Allocator_State :: struct {
	backing:    mem.Allocator,
	fail_on:    int,
	alloc_seen: int,
}

@(private = "file")
failing_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> (
	[]byte,
	runtime.Allocator_Error,
) {
	state := (^Failing_Allocator_State)(allocator_data)
	if mode == .Alloc ||
	   mode == .Alloc_Non_Zeroed ||
	   mode == .Resize ||
	   mode == .Resize_Non_Zeroed {
		state.alloc_seen += 1
		if state.alloc_seen == state.fail_on {
			return nil, .Out_Of_Memory
		}
	}
	return state.backing.procedure(
		state.backing.data,
		mode,
		size,
		alignment,
		old_memory,
		old_size,
		loc,
	)
}

@(test)
test_bag_add_oom_rollback :: proc(t: ^testing.T) {
	labels := [?]Labeled_Span {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 1},
			label = "lbl1",
			primary = true,
		},
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 2, end = 3},
			label = "lbl2",
			primary = false,
		},
	}
	notes := [?]string{"note1", "note2"}
	fixes := [?]Fix_Edit {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 1},
			replacement = "rep1",
		},
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 2, end = 3},
			replacement = "rep2",
		},
	}
	d := Diagnostic {
		code = "E0001",
		severity = .Error,
		file_id = source.File_Id(0),
		span = source.Span{start = 0, end = 1},
		message = "failure test",
		labels = labels[:],
		notes = notes[:],
		fixes = fixes[:],
	}

	// Exhaustively fail every single allocation point inside bag_add (code, message,
	// labels slice, each label string, notes slice, each note string, fixes slice,
	// each fix string, and diagnostics dynamic array growth) and verify zero leaks.
	for fail_step := 1; fail_step <= 15; fail_step += 1 {
		state := Failing_Allocator_State {
			backing = context.allocator,
			fail_on = fail_step,
		}
		alloc := mem.Allocator {
			procedure = failing_allocator_proc,
			data      = &state,
		}

		bag: Bag
		bag_init(&bag, alloc)
		err := bag_add(&bag, d)
		if err != nil {
			testing.expect_value(t, bag_count(&bag), 0)
			testing.expect(
				t,
				!bag_has_errors(&bag),
				"failed bag_add must not increment error_count",
			)
		}
		bag_destroy(&bag)
	}
}

@(test)
test_bag_max_diagnostics_cap :: proc(t: ^testing.T) {
	// Default cap enforces DEFAULT_MAX_DIAGNOSTICS while keeping error_count and truncated_count exact.
	{
		bag: Bag
		bag_init(&bag)
		defer bag_destroy(&bag)

		testing.expect_value(t, bag.max_diagnostics, DEFAULT_MAX_DIAGNOSTICS)

		total := DEFAULT_MAX_DIAGNOSTICS + 10
		for i in 0 ..< total {
			err := bag_error(
				&bag,
				"E0001",
				source.File_Id(0),
				source.Span{start = u32(i), end = u32(i + 1)},
				"flood",
			)
			testing.expect_value(t, err, runtime.Allocator_Error.None)
		}

		testing.expect_value(t, bag_count(&bag), DEFAULT_MAX_DIAGNOSTICS)
		testing.expect_value(t, bag.truncated_count, 10)
		testing.expect_value(t, bag.error_count, total)
		testing.expect(t, bag_has_errors(&bag), "capped bag must report errors")
	}

	// If warnings fill the cap and a subsequent error is truncated, bag_has_errors must still flip true.
	{
		bag: Bag
		bag_init(&bag, max_diagnostics = 2)
		defer bag_destroy(&bag)

		for _ in 0 ..< 2 {
			err := bag_add(
				&bag,
				Diagnostic {
					code = "W0001",
					severity = .Warning,
					file_id = source.File_Id(0),
					span = source.Span{start = 0, end = 1},
					message = "warn",
				},
			)
			testing.expect_value(t, err, runtime.Allocator_Error.None)
		}
		testing.expect(t, !bag_has_errors(&bag), "warnings alone must not mark errors")

		err := bag_error(
			&bag,
			"E9999",
			source.File_Id(0),
			source.Span{start = 2, end = 3},
			"truncated error",
		)
		testing.expect_value(t, err, runtime.Allocator_Error.None)
		testing.expect_value(t, bag_count(&bag), 2)
		testing.expect_value(t, bag.truncated_count, 1)
		testing.expect_value(t, bag.error_count, 1)
		testing.expect(t, bag_has_errors(&bag), "truncated error must still set bag_has_errors")
	}

	// max_diagnostics = 0 disables the cap.
	{
		bag: Bag
		bag_init(&bag, max_diagnostics = 0)
		defer bag_destroy(&bag)

		total := DEFAULT_MAX_DIAGNOSTICS + 5
		for i in 0 ..< total {
			err := bag_error(
				&bag,
				"E0001",
				source.File_Id(0),
				source.Span{start = u32(i), end = u32(i + 1)},
				"unlimited",
			)
			testing.expect_value(t, err, runtime.Allocator_Error.None)
		}
		testing.expect_value(t, bag_count(&bag), total)
		testing.expect_value(t, bag.truncated_count, 0)
	}
}

@(test)
test_render_human_bare_cr_and_control_chars :: proc(t: ^testing.T) {
	// Bare '\r' (not followed by '\n') and BEL (0x07) must be sanitized to single spaces.
	src := "let a\r = \x071;\n"
	file, src_err := source.source_init(source.File_Id(0), "ctrl.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// "1;" starts at byte 10, ends at byte 12.
	d := Diagnostic {
		code = "E0011",
		severity = .Error,
		file_id = source.File_Id(0),
		span = source.Span{start = 10, end = 12},
		message = "bad literal",
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
	out := strings.to_string(b)

	testing.expect(t, !strings.contains(out, "\r"), "rendered snippet must not emit raw CR")
	testing.expect(t, !strings.contains(out, "\x07"), "rendered snippet must not emit raw BEL")

	expected := strings.concatenate(
		{
			"ctrl.norn:1:11: error[E0011]: bad literal\n",
			"  |\n",
			"1 | let a  =  1;\n",
			"  |           ^~\n",
		},
	)
	defer delete(expected)
	testing.expect_value(t, out, expected)
}

@(test)
test_render_human_tab_inside_underlined_span :: proc(t: ^testing.T) {
	src := "a\tb\tc\n"
	file, src_err := source.source_init(source.File_Id(0), "tabs.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// Primary span covers "a\tb" (bytes 0..3 -> 1 + 4 + 1 = 6 display cols).
	// Secondary label covers "\tc" (bytes 3..5 -> 4 + 1 = 5 display cols starting at col 6).
	labels := [?]Labeled_Span {
		{
			file_id = source.File_Id(0),
			span = source.Span{start = 3, end = 5},
			label = "trailing tab",
			primary = false,
		},
	}
	d := Diagnostic {
		code = "E0012",
		severity = .Error,
		file_id = source.File_Id(0),
		span = source.Span{start = 0, end = 3},
		message = "tab inside span",
		labels = labels[:],
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)

	expected := strings.concatenate(
		{
			"tabs.norn:1:1: error[E0012]: tab inside span\n",
			"  |\n",
			"1 | a    b    c\n",
			"  | ^~~~~~\n",
			"  |\n",
			"1 | a    b    c\n",
			"  |       ----- trailing tab\n",
		},
	)
	defer delete(expected)
	testing.expect_value(t, strings.to_string(b), expected)
}

@(test)
test_render_human_mismatched_file_id :: proc(t: ^testing.T) {
	src := "secret_other_file_content\n"
	file, src_err := source.source_init(source.File_Id(1), "other.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// Diagnostic belongs to File_Id(2), while caller mistakenly passes File_Id(1).
	labels := [?]Labeled_Span {
		{
			file_id = source.File_Id(2),
			span = source.Span{start = 0, end = 5},
			label = "primary in file 2",
			primary = true,
		},
	}
	notes := [?]string{"no snippet should be leaked"}
	d := Diagnostic {
		code = "E0013",
		severity = .Error,
		file_id = source.File_Id(2),
		span = source.Span{start = 0, end = 5},
		message = "file id mismatch",
		labels = labels[:],
		notes = notes[:],
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
	out := strings.to_string(b)

	testing.expect(
		t,
		!strings.contains(out, "other.norn"),
		"mismatched file path must not appear in header",
	)
	testing.expect(
		t,
		!strings.contains(out, "secret_other_file_content"),
		"mismatched file snippet must not be rendered",
	)

	expected := strings.concatenate(
		{
			"error[E0013]: file id mismatch\n",
			" = label: primary in file 2\n",
			" = note: no snippet should be leaked\n",
		},
	)
	defer delete(expected)
	testing.expect_value(t, out, expected)
}

@(test)
test_render_human_mid_codepoint_utf8_span :: proc(t: ^testing.T) {
	// 'a'(0), '😀'(1..5), 'z'(5)
	src := "a😀z\n"
	file, src_err := source.source_init(source.File_Id(0), "mid.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// 1) Both start and end inside '😀' (bytes 2..4) snap to [1, 5) -> single caret under '😀'.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0014",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 2, end = 4},
			message = "mid emoji",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)

		expected := strings.concatenate(
			{"mid.norn:1:3: error[E0014]: mid emoji\n", "  |\n", "1 | a😀z\n", "  |  ^\n"},
		)
		defer delete(expected)
		testing.expect_value(t, strings.to_string(b), expected)
	}

	// 2) Start inside '😀' to end of 'z' (bytes 2..6) snaps to [1, 6) -> covers "😀z".
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0015",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 2, end = 6},
			message = "mid emoji to z",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)

		expected := strings.concatenate(
			{"mid.norn:1:3: error[E0015]: mid emoji to z\n", "  |\n", "1 | a😀z\n", "  |  ^~\n"},
		)
		defer delete(expected)
		testing.expect_value(t, strings.to_string(b), expected)
	}
}

@(test)
test_render_human_long_line_windowing :: proc(t: ^testing.T) {
	// Construct a 606-byte single line with markers at start, middle, and end.
	lb: strings.Builder
	strings.builder_init(&lb)
	defer strings.builder_destroy(&lb)

	strings.write_string(&lb, "HEAD")
	for _ in 0 ..< 296 {
		strings.write_byte(&lb, 'a')
	}
	strings.write_string(&lb, "NEEDLE") // bytes 300..306
	for _ in 0 ..< 294 {
		strings.write_byte(&lb, 'b')
	}
	strings.write_string(&lb, "TAIL") // bytes 600..604
	strings.write_byte(&lb, '\n')

	src := strings.to_string(lb)
	file, src_err := source.source_init(source.File_Id(0), "long.norn", transmute([]u8)src)
	defer source.source_destroy(&file)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// 1) Middle span: windowed with both "... " and " ...", caret aligned directly under NEEDLE.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0016",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 300, end = 306},
			message = "middle needle",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		out := strings.to_string(b)

		lines := strings.split_lines(out)
		defer delete(lines)
		testing.expect_value(t, len(lines), 5) // 4 lines + trailing empty line

		code_content := strings.trim_prefix(lines[2], "1 | ")
		caret_content := strings.trim_prefix(lines[3], "  | ")

		testing.expect(
			t,
			len(code_content) <= MAX_SNIPPET_COLS,
			"windowed snippet must not exceed MAX_SNIPPET_COLS",
		)
		testing.expect(
			t,
			strings.has_prefix(code_content, "... "),
			"middle window needs left ellipsis",
		)
		testing.expect(
			t,
			strings.has_suffix(code_content, " ..."),
			"middle window needs right ellipsis",
		)

		needle_idx := strings.index(code_content, "NEEDLE")
		caret_idx := strings.index(caret_content, "^~~~~~")
		testing.expect(t, needle_idx >= 0, "NEEDLE must be visible in windowed excerpt")
		testing.expect_value(t, caret_idx, needle_idx)
	}

	// 2) Start span: no left ellipsis, right ellipsis present, caret aligned under HEAD.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0017",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 0, end = 4},
			message = "start head",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		lines := strings.split_lines(strings.to_string(b))
		defer delete(lines)

		code_content := strings.trim_prefix(lines[2], "1 | ")
		caret_content := strings.trim_prefix(lines[3], "  | ")
		testing.expect(
			t,
			len(code_content) <= MAX_SNIPPET_COLS,
			"start window <= MAX_SNIPPET_COLS",
		)
		testing.expect(t, strings.has_prefix(code_content, "HEAD"), "start window begins at col 0")
		testing.expect(
			t,
			strings.has_suffix(code_content, " ..."),
			"start window needs right ellipsis",
		)
		testing.expect_value(t, caret_content, "^~~~")
	}

	// 3) End span: left ellipsis present, no right ellipsis, caret aligned under TAIL.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0018",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 600, end = 604},
			message = "end tail",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		lines := strings.split_lines(strings.to_string(b))
		defer delete(lines)

		code_content := strings.trim_prefix(lines[2], "1 | ")
		caret_content := strings.trim_prefix(lines[3], "  | ")
		testing.expect(t, len(code_content) <= MAX_SNIPPET_COLS, "end window <= MAX_SNIPPET_COLS")
		testing.expect(
			t,
			strings.has_prefix(code_content, "... "),
			"end window needs left ellipsis",
		)
		testing.expect(t, strings.has_suffix(code_content, "TAIL"), "end window reaches EOL")

		tail_idx := strings.index(code_content, "TAIL")
		caret_idx := strings.index(caret_content, "^~~~")
		testing.expect(t, tail_idx >= 0, "TAIL must be visible in end window")
		testing.expect_value(t, caret_idx, tail_idx)
	}

	// 4) Span wider than MAX_SNIPPET_COLS (tests batched tildes > 64 bytes and clamping before " ...").
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)

		d := Diagnostic {
			code = "E0019",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 100, end = 400},
			message = "huge span",
		}
		testing.expect_value(t, render_human(strings.to_writer(&b), d, &file), io.Error.None)
		lines := strings.split_lines(strings.to_string(b))
		defer delete(lines)

		code_content := strings.trim_prefix(lines[2], "1 | ")
		caret_content := strings.trim_prefix(lines[3], "  | ")
		testing.expect(
			t,
			len(code_content) <= MAX_SNIPPET_COLS,
			"huge span window <= MAX_SNIPPET_COLS",
		)
		testing.expect(
			t,
			len(caret_content) <= MAX_SNIPPET_COLS - len(" ..."),
			"underline must stop before right ellipsis",
		)
	}
}

@(test)
test_render_json_invalid_utf8_path :: proc(t: ^testing.T) {
	// Non-UTF-8 Linux path bytes (0xFF, 0xFE, lone continuation 0x80) mixed with valid UTF-8 ("é").
	bad_path_bytes := [?]u8 {
		'd',
		'i',
		'r',
		'/',
		0xFF,
		0xFE,
		'_',
		0xC3,
		0xA9,
		'_',
		0x80,
		'.',
		'n',
		'o',
		'r',
		'n',
	}
	bad_path := string(bad_path_bytes[:])

	src := "let x = 1;"
	file0, src_err := source.source_init(source.File_Id(0), bad_path, transmute([]u8)src)
	defer source.source_destroy(&file0)
	testing.expect_value(t, src_err, source.Source_Error.None)

	// Include a nil pointer in files slice to verify nil-element safety.
	files := [?]^source.Source_File{nil, &file0}
	diags := [?]Diagnostic {
		{
			code = "E0021",
			severity = .Error,
			file_id = source.File_Id(0),
			span = source.Span{start = 4, end = 5},
			message = "invalid path utf8",
		},
	}

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	testing.expect_value(t, render_json(strings.to_writer(&b), diags[:], files[:]), io.Error.None)
	raw_json := strings.to_string(b)

	testing.expect(
		t,
		strings.contains(raw_json, `\uFFFD`),
		"invalid UTF-8 bytes must be escaped as \\uFFFD",
	)

	// Strict RFC-8259 JSON parser must succeed cleanly.
	parsed, parse_err := json.parse_string(raw_json, .JSON, parse_integers = true)
	defer json.destroy_value(parsed)
	testing.expect_value(t, parse_err, json.Error.None)

	root := parsed.(json.Object)
	d0 := root["diagnostics"].(json.Array)[0].(json.Object)
	testing.expect_value(t, d0["file"].(json.String), "dir/\uFFFD\uFFFD_é_\uFFFD.norn")
}
