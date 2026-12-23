package source

import "base:runtime"
import "core:mem"
import "core:testing"

@(test)
test_empty_file :: proc(t: ^testing.T) {
	file, err := source_init(File_Id(0), "empty.norn", {})
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)
	testing.expect_value(t, file.id, File_Id(0))
	testing.expect_value(t, file.path, "empty.norn")
	testing.expect_value(t, file.text, "")
	testing.expect_value(t, len(file.raw), SIMD_PADDING)
	testing.expect_value(t, len(file.line_starts), 1)
	testing.expect_value(t, file.line_starts[0], u32(0))
	testing.expect(t, file.ascii_only, "empty file should be ASCII-only immediately after init")

	for b in file.raw {
		testing.expect_value(t, b, u8(0))
	}

	testing.expect_value(t, line_col(&file, 0), Line_Col{line = 1, col = 1})
	testing.expect_value(t, line_col(&file, 99), Line_Col{line = 1, col = 1})
	testing.expect_value(t, utf16_pos(&file, 0), Utf16_Pos{line = 0, col = 0})
	testing.expect_value(t, utf16_pos(&file, 99), Utf16_Pos{line = 0, col = 0})
	lc0, u16_0 := line_col_and_utf16(&file, 0)
	testing.expect_value(t, lc0, Line_Col{line = 1, col = 1})
	testing.expect_value(t, u16_0, Utf16_Pos{line = 0, col = 0})

	testing.expect_value(t, span_slice(&file, Span{start = 0, end = 0}), "")
	testing.expect_value(t, span_slice(&file, Span{start = 0, end = 10}), "")
	testing.expect_value(t, line_text(&file, 0), "")
	testing.expect_value(t, line_text(&file, 1), "")
	testing.expect_value(t, line_text(&file, 2), "")
}

@(private = "file")
poison_allocator_proc :: proc(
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
	backing := (^mem.Allocator)(allocator_data)^
	data, err := backing.procedure(backing.data, mode, size, alignment, old_memory, old_size, loc)
	if err == nil && mode == .Alloc_Non_Zeroed {
		mem.set(raw_data(data), 0xAA, len(data))
	}
	return data, err
}

@(test)
test_simd_padding_zeroed :: proc(t: ^testing.T) {
	backing := context.allocator
	poison_alloc := mem.Allocator {
		procedure = poison_allocator_proc,
		data      = &backing,
	}

	src := "fn main() { return 42; }"
	file, err := source_init(File_Id(7), "pad.norn", transmute([]u8)src, poison_alloc)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)
	testing.expect_value(t, file.text, src)
	testing.expect_value(t, len(file.text), len(src))
	testing.expect_value(t, len(file.raw), len(src) + SIMD_PADDING)

	for i := len(file.text); i < len(file.raw); i += 1 {
		testing.expect_value(t, file.raw[i], u8(0))
	}
}

@(test)
test_ascii_single_and_multiline_lf :: proc(t: ^testing.T) {
	src := "let a = 1;\nlet b = 2;\n"
	file, err := source_init(File_Id(1), "lf.norn", transmute([]u8)src)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)

	// line_starts and ascii_only are populated eagerly during source_init (immutable).
	testing.expect_value(t, len(file.line_starts), 3)
	testing.expect_value(t, file.line_starts[0], u32(0))
	testing.expect_value(t, file.line_starts[1], u32(11))
	testing.expect_value(t, file.line_starts[2], u32(22))
	testing.expect(t, file.ascii_only, "ASCII file should enable ascii_only fast path")
	line_starts_ptr := raw_data(file.line_starts)

	// Line 1: "let a = 1;\n" (bytes 0..11)
	testing.expect_value(t, line_col(&file, 0), Line_Col{line = 1, col = 1})
	testing.expect_value(t, line_col(&file, 4), Line_Col{line = 1, col = 5})
	testing.expect_value(t, line_col(&file, 10), Line_Col{line = 1, col = 11})

	// Line 2: "let b = 2;\n" (bytes 11..22)
	testing.expect_value(t, line_col(&file, 11), Line_Col{line = 2, col = 1})
	testing.expect_value(t, line_col(&file, 15), Line_Col{line = 2, col = 5})

	// EOF after trailing '\n' is line 3, col 1.
	eof := u32(len(src))
	testing.expect_value(t, line_col(&file, eof), Line_Col{line = 3, col = 1})
	testing.expect_value(t, line_col(&file, eof + 50), Line_Col{line = 3, col = 1})

	// UTF-16 fast path for ASCII-only files.
	testing.expect(t, file.ascii_only, "ASCII file should enable ascii_only fast path")
	testing.expect_value(t, utf16_pos(&file, 0), Utf16_Pos{line = 0, col = 0})
	testing.expect_value(t, utf16_pos(&file, 15), Utf16_Pos{line = 1, col = 4})
	testing.expect_value(t, utf16_pos(&file, eof), Utf16_Pos{line = 2, col = 0})

	// line_text strips trailing '\n' and handles out-of-range lines safely.
	testing.expect_value(t, line_text(&file, 0), "")
	testing.expect_value(t, line_text(&file, 1), "let a = 1;")
	testing.expect_value(t, line_text(&file, 2), "let b = 2;")
	testing.expect_value(t, line_text(&file, 3), "")
	testing.expect_value(t, line_text(&file, 4), "")
	testing.expect_value(t, raw_data(file.line_starts), line_starts_ptr)
}

@(test)
test_crlf_handling :: proc(t: ^testing.T) {
	src := "first\r\nsecond\r\nthird"
	file, err := source_init(File_Id(2), "crlf.norn", transmute([]u8)src)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)

	// "first\r\n" -> 7 bytes, "second\r\n" -> 8 bytes (start=7), "third" -> 5 bytes (start=15)
	testing.expect_value(t, line_col(&file, 0), Line_Col{line = 1, col = 1})
	testing.expect_value(t, line_col(&file, 5), Line_Col{line = 1, col = 6})
	testing.expect_value(t, line_col(&file, 6), Line_Col{line = 1, col = 7})
	testing.expect_value(t, line_col(&file, 7), Line_Col{line = 2, col = 1})
	testing.expect_value(t, line_col(&file, 15), Line_Col{line = 3, col = 1})
	testing.expect_value(t, line_col(&file, u32(len(src))), Line_Col{line = 3, col = 6})

	testing.expect_value(t, line_text(&file, 1), "first")
	testing.expect_value(t, line_text(&file, 2), "second")
	testing.expect_value(t, line_text(&file, 3), "third")
	testing.expect_value(t, line_text(&file, 4), "")
}

@(test)
test_bare_cr_preserved_and_crlf_stripped :: proc(t: ^testing.T) {
	// CRLF on line 1 is stripped, while bare trailing CR at EOF on line 2 is preserved.
	src := "first\r\nsecond\r"
	file, err := source_init(File_Id(11), "bare_cr.norn", transmute([]u8)src)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)
	testing.expect_value(t, len(file.line_starts), 2)
	testing.expect_value(t, line_text(&file, 1), "first")
	testing.expect_value(t, line_text(&file, 2), "second\r")

	// Single bare CR file.
	cr_only, err_cr := source_init(File_Id(12), "cr_only.norn", transmute([]u8)string("\r"))
	defer source_destroy(&cr_only)
	testing.expect_value(t, err_cr, Source_Error.None)
	testing.expect_value(t, line_text(&cr_only, 1), "\r")

	// Embedded CR and double-CR before LF: only the CR immediately before LF is stripped.
	mixed, err_m := source_init(
		File_Id(13),
		"mixed_cr.norn",
		transmute([]u8)string("a\rb\nx\r\r\n"),
	)
	defer source_destroy(&mixed)
	testing.expect_value(t, err_m, Source_Error.None)
	testing.expect_value(t, line_text(&mixed, 1), "a\rb")
	testing.expect_value(t, line_text(&mixed, 2), "x\r")
	testing.expect_value(t, line_text(&mixed, 3), "")
}

@(test)
test_line_col_and_utf16 :: proc(t: ^testing.T) {
	// ASCII multiline file.
	ascii_src := "let a = 1;\nlet b = 2;\n"
	ascii_file, ascii_err := source_init(File_Id(14), "ascii_both.norn", transmute([]u8)ascii_src)
	defer source_destroy(&ascii_file)
	testing.expect_value(t, ascii_err, Source_Error.None)

	for off := u32(0); off <= u32(len(ascii_src)) + 4; off += 1 {
		lc, u16 := line_col_and_utf16(&ascii_file, off)
		testing.expect_value(t, lc, line_col(&ascii_file, off))
		testing.expect_value(t, u16, utf16_pos(&ascii_file, off))
	}

	// Multibyte UTF-8 with BMP and supplementary-plane emoji (surrogate pairs).
	uni_src := "aé€😀z\n🚀!"
	uni_file, uni_err := source_init(File_Id(15), "uni_both.norn", transmute([]u8)uni_src)
	defer source_destroy(&uni_file)
	testing.expect_value(t, uni_err, Source_Error.None)
	testing.expect(t, !uni_file.ascii_only, "multibyte UTF-8 file must not set ascii_only")

	for off := u32(0); off <= u32(len(uni_src)) + 4; off += 1 {
		lc, u16 := line_col_and_utf16(&uni_file, off)
		testing.expect_value(t, lc, line_col(&uni_file, off))
		testing.expect_value(t, u16, utf16_pos(&uni_file, off))
	}

	// Out-of-range max(u32) offset clamps cleanly to EOF.
	eof_lc, eof_u16 := line_col_and_utf16(&uni_file, max(u32))
	testing.expect_value(t, eof_lc, Line_Col{line = 2, col = 6})
	testing.expect_value(t, eof_u16, Utf16_Pos{line = 1, col = 3})

	// Nil file safety.
	nil_lc, nil_u16 := line_col_and_utf16(nil, 0)
	testing.expect_value(t, nil_lc, Line_Col{})
	testing.expect_value(t, nil_u16, Utf16_Pos{})
}

@(test)
test_multibyte_utf8_and_utf16_surrogates :: proc(t: ^testing.T) {
	// Line 1: "a" (1B) + "é" (2B, U+00E9) + "€" (3B, U+20AC) + "😀" (4B, U+1F600) + "z" (1B) + "\n"
	// Byte offsets:
	//   0: 'a'  (UTF-16 col 0)
	//   1: 'é'  (UTF-16 col 1)
	//   3: '€'  (UTF-16 col 2)
	//   6: '😀' (UTF-16 col 3, takes 2 UTF-16 code units!)
	//  10: 'z'  (UTF-16 col 5)
	//  11: '\n' (UTF-16 col 6)
	// Line 2 (byte 12): "🚀!" -> '🚀' (4B, U+1F680), '!' (1B)
	src := "aé€😀z\n🚀!"
	file, err := source_init(File_Id(3), "unicode.norn", transmute([]u8)src)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)

	// UTF-8 byte columns (1-based)
	testing.expect_value(t, line_col(&file, 0), Line_Col{line = 1, col = 1})
	testing.expect_value(t, line_col(&file, 1), Line_Col{line = 1, col = 2})
	testing.expect_value(t, line_col(&file, 3), Line_Col{line = 1, col = 4})
	testing.expect_value(t, line_col(&file, 6), Line_Col{line = 1, col = 7})
	testing.expect_value(t, line_col(&file, 10), Line_Col{line = 1, col = 11})
	testing.expect_value(t, line_col(&file, 12), Line_Col{line = 2, col = 1})
	testing.expect_value(t, line_col(&file, 16), Line_Col{line = 2, col = 5})
	testing.expect_value(t, line_col(&file, 17), Line_Col{line = 2, col = 6})

	testing.expect(t, !file.ascii_only, "multibyte UTF-8 file must not set ascii_only")

	// UTF-16 code unit columns (0-based)
	testing.expect_value(t, utf16_pos(&file, 0), Utf16_Pos{line = 0, col = 0})
	testing.expect_value(t, utf16_pos(&file, 1), Utf16_Pos{line = 0, col = 1})
	testing.expect_value(t, utf16_pos(&file, 3), Utf16_Pos{line = 0, col = 2})
	testing.expect_value(t, utf16_pos(&file, 6), Utf16_Pos{line = 0, col = 3})
	testing.expect_value(t, utf16_pos(&file, 10), Utf16_Pos{line = 0, col = 5})
	testing.expect_value(t, utf16_pos(&file, 11), Utf16_Pos{line = 0, col = 6})

	// Mid-codepoint offset inside '😀' (bytes 7, 8, 9) stays monotonic at start of '😀'.
	testing.expect_value(t, utf16_pos(&file, 8), Utf16_Pos{line = 0, col = 3})

	// Line 2
	testing.expect_value(t, utf16_pos(&file, 12), Utf16_Pos{line = 1, col = 0})
	testing.expect_value(t, utf16_pos(&file, 16), Utf16_Pos{line = 1, col = 2})
	testing.expect_value(t, utf16_pos(&file, 17), Utf16_Pos{line = 1, col = 3})

	// line_text and span_slice with UTF-8 content
	testing.expect_value(t, line_text(&file, 1), "aé€😀z")
	testing.expect_value(t, line_text(&file, 2), "🚀!")
	testing.expect_value(t, span_slice(&file, Span{start = 6, end = 10}), "😀")
	testing.expect_value(t, span_slice(&file, Span{start = 12, end = 16}), "🚀")
}

@(test)
test_span_slice_bounds_safety :: proc(t: ^testing.T) {
	src := "hello world"
	file, err := source_init(File_Id(4), "slice.norn", transmute([]u8)src)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.None)

	testing.expect_value(t, span_slice(&file, Span{start = 0, end = 5}), "hello")
	testing.expect_value(t, span_slice(&file, Span{start = 6, end = 11}), "world")
	testing.expect_value(t, span_slice(&file, Span{start = 6, end = 999}), "world")
	testing.expect_value(t, span_slice(&file, Span{start = 11, end = 11}), "")
	testing.expect_value(t, span_slice(&file, Span{start = 100, end = 200}), "")
	testing.expect_value(t, span_slice(&file, Span{start = 8, end = 3}), "")

	// Out-of-range line numbers including max(u32) (32-bit wrap guard).
	testing.expect_value(t, line_text(&file, 0), "")
	testing.expect_value(t, line_text(&file, 2), "")
	testing.expect_value(t, line_text(&file, u32(max(i32)) + 1), "")
	testing.expect_value(t, line_text(&file, max(u32)), "")

	// Nil file safety across all helpers.
	testing.expect_value(t, span_slice(nil, Span{start = 0, end = 5}), "")
	testing.expect_value(t, line_text(nil, 1), "")
	testing.expect_value(t, line_col(nil, 0), Line_Col{})
	testing.expect_value(t, utf16_pos(nil, 0), Utf16_Pos{})
	nil_lc, nil_u16 := line_col_and_utf16(nil, 0)
	testing.expect_value(t, nil_lc, Line_Col{})
	testing.expect_value(t, nil_u16, Utf16_Pos{})
}

@(test)
test_reject_utf8_bom :: proc(t: ^testing.T) {
	bom_content := []u8{0xEF, 0xBB, 0xBF, 'l', 'e', 't'}
	file, err := source_init(File_Id(5), "bom.norn", bom_content)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.Utf8_Bom)
	testing.expect(t, file.raw == nil, "raw buffer should be nil on BOM error")
	testing.expect_value(t, file.path, "")
}

@(test)
test_reject_invalid_utf8 :: proc(t: ^testing.T) {
	cases := [?][]u8 {
		{0xFF}, // invalid single byte
		{0xC3, 0x28}, // invalid 2-byte sequence
		{0xE2, 0x82}, // truncated 3-byte sequence
		{0xED, 0xA0, 0x80}, // UTF-16 surrogate U+D800 encoded in UTF-8
		{0xF0, 0x80, 0x80, 0xAF}, // overlong encoding
		{'o', 'k', 0x80, 'x'}, // stray continuation byte
	}

	for bytes in cases {
		file, err := source_init(File_Id(6), "bad.norn", bytes)
		defer source_destroy(&file)
		testing.expect_value(t, err, Source_Error.Invalid_Utf8)
		testing.expect(t, file.raw == nil, "raw buffer should be nil on invalid UTF-8")
	}
}

@(test)
test_reject_too_large :: proc(t: ^testing.T) {
	testing.expect_value(t, MAX_FILE_SIZE, max(i32) - SIMD_PADDING)

	dummy: u8 = 0
	oversized := ([^]u8)(&dummy)[:int(MAX_FILE_SIZE) + 1]

	file, err := source_init(File_Id(8), "huge.norn", oversized)
	defer source_destroy(&file)

	testing.expect_value(t, err, Source_Error.Too_Large)
	testing.expect(t, file.raw == nil, "raw buffer should be nil on Too_Large")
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
	if mode == .Alloc || mode == .Alloc_Non_Zeroed {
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
test_allocator_error_rollback :: proc(t: ^testing.T) {
	src := "let x = 1;\nlet y = 2;\n"

	// Fail on each of the 3 allocations in source_init (raw, path clone, line_starts)
	// and verify rollback leaves zero leaked bytes and zero bad frees.
	for fail_on in 1 ..= 3 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		defer mem.tracking_allocator_destroy(&track)

		state := Failing_Allocator_State {
			backing = mem.tracking_allocator(&track),
			fail_on = fail_on,
		}
		alloc := mem.Allocator {
			procedure = failing_allocator_proc,
			data      = &state,
		}

		file, err := source_init(File_Id(9 + u32(fail_on)), "oom.norn", transmute([]u8)src, alloc)
		defer source_destroy(&file)

		testing.expect_value(t, err, Source_Error.Allocator_Error)
		testing.expect(t, file.raw == nil, "raw buffer should be nil on Allocator_Error")
		testing.expect_value(t, file.path, "")
		testing.expect_value(t, len(file.line_starts), 0)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
		testing.expect_value(t, track.current_memory_allocated, 0)
	}
}
