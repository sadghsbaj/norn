package source

import "core:mem"
import "core:strings"
import "core:unicode/utf8"

// Trailing zero bytes allocated past the end of every source buffer so SIMD
// lexing loops can safely load full vectors without bounds checks per byte.
SIMD_PADDING :: 64

// Maximum supported file size (2 GiB - 1 - SIMD_PADDING) so len(content) +
// SIMD_PADDING never overflows signed 32-bit int or collides with sentinel IDs.
MAX_FILE_SIZE :: max(i32) - SIMD_PADDING

File_Id :: distinct u32
NO_FILE :: File_Id(max(u32))

// Byte range [start, end) within a Source_File's UTF-8 text.
Span :: struct {
	start: u32, // inclusive UTF-8 byte offset
	end:   u32, // exclusive UTF-8 byte offset
}

// Human-facing 1-based line and 1-based UTF-8 byte column position.
Line_Col :: struct {
	line: u32, // 1-based line number
	col:  u32, // 1-based UTF-8 byte column within the line
}

// LSP and source-map position using 0-based line and 0-based UTF-16 code units.
Utf16_Pos :: struct {
	line: u32, // 0-based line number
	col:  u32, // 0-based UTF-16 code unit offset (surrogate pairs count as 2)
}

Source_Error :: enum {
	None,
	Too_Large,
	Utf8_Bom,
	Invalid_Utf8,
	Allocator_Error,
}

Source_File :: struct {
	id:          File_Id,
	path:        string, // owned copy
	raw:         []u8, // len(text) + SIMD_PADDING bytes (trailing 64 bytes are zero)
	text:        string, // slice view into raw[:len(content)]
	line_starts: []u32, // byte offsets of each line start (immutable after init)
	ascii_only:  bool, // true if every byte in text is ASCII (< 0x80)
	allocator:   mem.Allocator,
}

// Initializes an owned, immutable Source_File from raw UTF-8 bytes.
// Rejects inputs exceeding MAX_FILE_SIZE, inputs with a leading UTF-8 BOM, and
// invalid UTF-8 sequences. Guarantees SIMD_PADDING trailing zero bytes in raw
// and eagerly builds line_starts and ascii_only.
source_init :: proc(
	id: File_Id,
	path: string,
	content: []u8,
	allocator := context.allocator,
) -> (
	file: Source_File,
	err: Source_Error,
) {
	if len(content) > int(MAX_FILE_SIZE) {
		return {}, .Too_Large
	}

	if len(content) >= 3 && content[0] == 0xEF && content[1] == 0xBB && content[2] == 0xBF {
		return {}, .Utf8_Bom
	}

	if !utf8.valid_string(string(content)) {
		return {}, .Invalid_Utf8
	}

	raw, raw_err := mem.alloc_bytes_non_zeroed(len(content) + SIMD_PADDING, allocator = allocator)
	if raw_err != nil {
		return {}, .Allocator_Error
	}

	owned_path, path_err := strings.clone(path, allocator)
	if path_err != nil {
		delete(raw, allocator)
		return {}, .Allocator_Error
	}

	line_starts, ascii_only, lines_err := build_line_starts(content, allocator)
	if lines_err != nil {
		delete(owned_path, allocator)
		delete(raw, allocator)
		return {}, .Allocator_Error
	}

	copy(raw[:len(content)], content)
	mem.zero_slice(raw[len(content):])

	file = Source_File {
		id          = id,
		path        = owned_path,
		raw         = raw,
		text        = string(raw[:len(content)]),
		line_starts = line_starts,
		ascii_only  = ascii_only,
		allocator   = allocator,
	}
	return file, .None
}

// Releases all memory owned by file and zeroes the struct.
source_destroy :: proc(file: ^Source_File) {
	if file == nil {
		return
	}

	delete(file.path, file.allocator)
	delete(file.raw, file.allocator)
	delete(file.line_starts, file.allocator)
	file^ = {}
}

// Returns the substring covered by span, clamping out-of-range offsets safely.
// Returns an empty string for nil files, empty spans, or inverted spans.
span_slice :: proc(file: ^Source_File, span: Span) -> string {
	if file == nil {
		return ""
	}

	text_len := u32(len(file.text))
	start := min(span.start, text_len)
	end := min(span.end, text_len)
	if end <= start {
		return ""
	}

	return file.text[start:end]
}

// Returns the text of a 1-based line without its trailing LF or CRLF terminator.
// Bare CR characters not immediately preceding LF are preserved.
// Returns an empty string if file is nil or line is out of range.
line_text :: proc(file: ^Source_File, line: u32) -> string {
	if file == nil || line == 0 {
		return ""
	}

	if u64(line - 1) >= u64(len(file.line_starts)) {
		return ""
	}

	idx := int(line - 1)
	start := file.line_starts[idx]
	end := u32(len(file.text))
	if idx + 1 < len(file.line_starts) {
		end = file.line_starts[idx + 1]
	}

	if end > start && file.text[end - 1] == '\n' {
		end -= 1
		if end > start && file.text[end - 1] == '\r' {
			end -= 1
		}
	}

	return file.text[start:end]
}

// Computes the 1-based line and 1-based UTF-8 byte column for a byte offset.
// Out-of-range offsets are clamped to len(file.text) (EOF).
line_col :: proc(file: ^Source_File, offset: u32) -> Line_Col {
	if file == nil {
		return {}
	}

	if len(file.line_starts) == 0 {
		return Line_Col{line = 1, col = 1}
	}

	clamped := min(offset, u32(len(file.text)))
	line_idx := find_line_index(file.line_starts, clamped)
	line_start := file.line_starts[line_idx]

	return Line_Col{line = line_idx + 1, col = (clamped - line_start) + 1}
}

// Computes the 0-based line and 0-based UTF-16 code unit column for a byte offset.
// Out-of-range offsets are clamped to len(file.text) (EOF).
utf16_pos :: proc(file: ^Source_File, offset: u32) -> Utf16_Pos {
	if file == nil {
		return {}
	}

	if len(file.line_starts) == 0 {
		return Utf16_Pos{line = 0, col = 0}
	}

	clamped := min(offset, u32(len(file.text)))
	line_idx := find_line_index(file.line_starts, clamped)
	line_start := file.line_starts[line_idx]

	return Utf16_Pos{line = line_idx, col = utf16_col_in_line(file, line_start, clamped)}
}

// Computes both the 1-based UTF-8 line/column and the 0-based UTF-16 position
// for a byte offset using a single binary search over line_starts.
// Out-of-range offsets are clamped to len(file.text) (EOF).
line_col_and_utf16 :: proc(file: ^Source_File, offset: u32) -> (Line_Col, Utf16_Pos) {
	if file == nil {
		return {}, {}
	}

	if len(file.line_starts) == 0 {
		return Line_Col{line = 1, col = 1}, Utf16_Pos{line = 0, col = 0}
	}

	clamped := min(offset, u32(len(file.text)))
	line_idx := find_line_index(file.line_starts, clamped)
	line_start := file.line_starts[line_idx]

	lc := Line_Col {
		line = line_idx + 1,
		col  = (clamped - line_start) + 1,
	}
	u16 := Utf16_Pos {
		line = line_idx,
		col  = utf16_col_in_line(file, line_start, clamped),
	}
	return lc, u16
}

@(private = "file")
utf16_col_in_line :: proc(file: ^Source_File, line_start: u32, clamped: u32) -> u32 {
	if file.ascii_only {
		return clamped - line_start
	}

	col: u32 = 0
	pos := line_start
	for pos < clamped {
		b := file.text[pos]
		if b < utf8.RUNE_SELF {
			col += 1
			pos += 1
			continue
		}

		r, width := utf8.decode_rune_in_string(file.text[pos:])
		if width <= 0 || pos + u32(width) > clamped {
			break
		}

		if r > 0xFFFF {
			col += 2
		} else {
			col += 1
		}
		pos += u32(width)
	}

	return col
}

@(private = "file")
build_line_starts :: proc(
	bytes: []u8,
	allocator: mem.Allocator,
) -> (
	starts: []u32,
	ascii_only: bool,
	err: mem.Allocator_Error,
) {
	line_count := 1
	or_bytes: u8 = 0

	for b in bytes {
		or_bytes |= b
		if b == '\n' {
			line_count += 1
		}
	}

	ascii_only = (or_bytes & 0x80) == 0

	starts, err = non_zero_make([]u32, line_count, allocator)
	if err != nil {
		return nil, false, err
	}

	starts[0] = 0
	if line_count > 1 {
		idx := 1
		for b, i in bytes {
			if b == '\n' {
				starts[idx] = u32(i + 1)
				idx += 1
			}
		}
	}

	return starts, ascii_only, nil
}

@(private = "file")
find_line_index :: proc(line_starts: []u32, offset: u32) -> u32 {
	lo: u32 = 0
	hi := u32(len(line_starts))
	for lo + 1 < hi {
		mid := lo + (hi - lo) / 2
		if line_starts[mid] <= offset {
			lo = mid
		} else {
			hi = mid
		}
	}
	return lo
}
