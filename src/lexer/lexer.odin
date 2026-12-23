package lexer

import "base:runtime"
import "core:unicode/utf8"
import "norn:diag"
import "norn:source"

// Cap initial token capacity (~5 MiB for 5-byte SOA tokens) so large
// comment-heavy files do not trigger huge speculative upfront allocations.
MAX_INITIAL_TOKEN_CAP :: 1 << 20

ERR_UNEXPECTED_CHAR :: "E0001"
ERR_INVALID_NUMBER :: "E0002"
ERR_UNTERMINATED_STRING :: "E0003"
ERR_INVALID_ESCAPE :: "E0004"

Lex_Result :: struct {
	tokens: #soa[dynamic]Token,
	trivia: [dynamic]Trivia_Span,
}

lex_result_destroy :: proc(res: ^Lex_Result) {
	if res == nil {
		return
	}
	delete(res.tokens)
	delete(res.trivia)
	res^ = {}
}

// Performs strictly one-pass, context-free, zero-backtracking lexical analysis
// of `file`. On success, the returned token stream always ends with a `.Eof`
// token at `u32(len(file.text))` (or `0` when `file == nil`), and regular `//`
// comments are recorded in `trivia`. On any allocation failure, destroys partial
// buffers and returns `{}, err`.
lex :: proc(
	file: ^source.Source_File,
	diags: ^diag.Bag,
	allocator := context.allocator,
) -> (
	res: Lex_Result,
	err: runtime.Allocator_Error,
) {
	res.trivia.allocator = allocator
	if file == nil {
		res.tokens, err = make(#soa[dynamic]Token, 0, 1, allocator)
		if err != nil {
			lex_result_destroy(&res)
			return {}, err
		}
		if _, err = append_soa(&res.tokens, Token{kind = .Eof, start = 0}); err != nil {
			lex_result_destroy(&res)
			return {}, err
		}
		return res, nil
	}

	text := file.text
	text_len := u32(len(text))
	initial_cap := min(len(text) / 8 + 16, MAX_INITIAL_TOKEN_CAP)
	res.tokens, err = make(#soa[dynamic]Token, 0, initial_cap, allocator)
	if err != nil {
		lex_result_destroy(&res)
		return {}, err
	}

	pos: u32 = 0
	for {
		for pos < text_len && is_ascii_whitespace(text[pos]) {
			pos += 1
		}

		if pos >= text_len {
			if _, err = append_soa(&res.tokens, Token{kind = .Eof, start = text_len}); err != nil {
				lex_result_destroy(&res)
				return {}, err
			}
			break
		}

		item, scan_err := scan_one(text, file.id, pos, diags)
		if scan_err != nil {
			lex_result_destroy(&res)
			return {}, scan_err
		}

		switch item.outcome {
		case .Token:
			if _, err = append_soa(&res.tokens, Token{kind = item.token_kind, start = item.start});
			   err != nil {
				lex_result_destroy(&res)
				return {}, err
			}
		case .Trivia:
			if _, err = append(
				&res.trivia,
				Trivia_Span {
					kind = item.trivia_kind,
					span = source.Span{start = item.start, end = item.end},
				},
			); err != nil {
				lex_result_destroy(&res)
				return {}, err
			}
		}

		// Guarantee strict forward progress on every iteration.
		if item.end > pos {
			pos = item.end
		} else {
			pos += 1
		}
	}

	return res, nil
}

// Re-scans a single token starting at `tok.start` using the exact same scanner
// as `lex` so token spans can never drift out of sync.
token_span :: proc(file: ^source.Source_File, tok: Token) -> source.Span {
	if file == nil {
		return {}
	}

	text_len := u32(len(file.text))
	if tok.kind == .Eof || tok.start >= text_len {
		clamped := min(tok.start, text_len)
		return source.Span{start = clamped, end = clamped}
	}

	item, _ := scan_one(file.text, file.id, tok.start, nil)
	return source.Span{start = item.start, end = item.end}
}

// Returns true iff ONLY a single line break (`\n` or `\r\n`) followed by zero
// or more ASCII horizontal whitespace bytes (`' '` or `'\t'`) separates
// `prev_span.end` and `next_start` (no blank lines, no intervening comments).
multiline_lines_adjacent :: proc(
	file: ^source.Source_File,
	prev_span: source.Span,
	next_start: u32,
) -> bool {
	if file == nil {
		return false
	}

	text := file.text
	text_len := u32(len(text))
	if prev_span.end >= next_start || next_start > text_len {
		return false
	}

	i := prev_span.end
	if text[i] == '\r' {
		i += 1
		if i >= next_start || text[i] != '\n' {
			return false
		}
		i += 1
	} else if text[i] == '\n' {
		i += 1
	} else {
		return false
	}

	for i < next_start {
		b := text[i]
		if b != ' ' && b != '\t' {
			return false
		}
		i += 1
	}

	return true
}

// Binary-searches a sorted trivia slice for all entries completely contained
// within the byte range `[start, end)`.
find_trivia_in_range :: proc(trivia: []Trivia_Span, start: u32, end: u32) -> []Trivia_Span {
	if len(trivia) == 0 || start >= end {
		return nil
	}

	// Lower bound: first index with span.start >= start.
	lo := 0
	hi := len(trivia)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if trivia[mid].span.start < start {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	range_start := lo

	// Upper bound: first index >= range_start with span.end > end.
	lo = range_start
	hi = len(trivia)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if trivia[mid].span.end <= end {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	range_end := lo

	if range_start >= range_end {
		return nil
	}
	return trivia[range_start:range_end]
}

@(private = "file")
Scan_Outcome :: enum u8 {
	Token,
	Trivia,
}

@(private = "file")
Scan_Item :: struct {
	outcome:     Scan_Outcome,
	token_kind:  Token_Kind,
	trivia_kind: Trivia_Kind,
	start:       u32,
	end:         u32,
}

@(private = "file")
Number_Base :: enum u8 {
	Dec,
	Hex,
	Bin,
	Oct,
}

@(private = "file")
scan_token :: #force_inline proc(
	kind: Token_Kind,
	start, end: u32,
) -> (
	Scan_Item,
	runtime.Allocator_Error,
) {
	return Scan_Item{outcome = .Token, token_kind = kind, start = start, end = end}, nil
}

@(private = "file")
scan_trivia :: #force_inline proc(
	kind: Trivia_Kind,
	start, end: u32,
) -> (
	Scan_Item,
	runtime.Allocator_Error,
) {
	return Scan_Item{outcome = .Trivia, trivia_kind = kind, start = start, end = end}, nil
}

// Shared low-level scanner invoked by both `lex` (with `diags`) and
// `token_span` (with `diags = nil`). Expects `pos < len(text)`.
@(private = "file")
scan_one :: proc(
	text: string,
	file_id: source.File_Id,
	pos: u32,
	diags: ^diag.Bag,
) -> (
	Scan_Item,
	runtime.Allocator_Error,
) {
	text_len := u32(len(text))
	b := text[pos]

	// Identifiers, discard `_`, and keywords.
	if is_ident_start(b) {
		end := pos + 1
		for end < text_len && is_ident_continue(text[end]) {
			end += 1
		}
		lexeme := text[pos:end]
		if len(lexeme) == 1 && lexeme[0] == '_' {
			return scan_token(.Underscore, pos, end)
		}
		return scan_token(lookup_keyword(lexeme), pos, end)
	}

	// Numeric literals.
	if is_dec_digit(b) {
		return scan_number(text, file_id, pos, diags)
	}

	// Double-quoted single-line string literals.
	if b == '"' {
		return scan_string(text, file_id, pos, diags)
	}

	// Zig-style multiline raw string lines (`\\...`).
	if b == '\\' {
		if pos + 1 < text_len && text[pos + 1] == '\\' {
			end := scan_line_end(text, pos + 2)
			return scan_token(.Multiline_String_Line, pos, end)
		}
		end := pos + 1
		if err := report_error(
			diags,
			ERR_UNEXPECTED_CHAR,
			file_id,
			source.Span{start = pos, end = end},
			"unexpected character `\\`",
		); err != nil {
			return {}, err
		}
		return scan_token(.Invalid, pos, end)
	}

	// Comments, `/=`, and `/`.
	if b == '/' {
		if pos + 1 < text_len {
			next := text[pos + 1]
			if next == '/' {
				end := scan_line_end(text, pos + 2)
				if pos + 2 < text_len && text[pos + 2] == '!' {
					return scan_token(.Module_Doc_Comment, pos, end)
				}
				if pos + 2 < text_len && text[pos + 2] == '/' {
					// Four or more slashes (`////...`) lex as regular line comment trivia.
					if pos + 3 < text_len && text[pos + 3] == '/' {
						return scan_trivia(.Line_Comment, pos, end)
					}
					return scan_token(.Doc_Comment, pos, end)
				}
				return scan_trivia(.Line_Comment, pos, end)
			}
			if next == '=' {
				return scan_token(.Slash_Assign, pos, pos + 2)
			}
		}
		return scan_token(.Slash, pos, pos + 1)
	}

	// Punctuators & operators (maximal munch).
	switch b {
	case '(':
		return scan_token(.L_Paren, pos, pos + 1)
	case ')':
		return scan_token(.R_Paren, pos, pos + 1)
	case '{':
		return scan_token(.L_Brace, pos, pos + 1)
	case '}':
		return scan_token(.R_Brace, pos, pos + 1)
	case '[':
		return scan_token(.L_Bracket, pos, pos + 1)
	case ']':
		return scan_token(.R_Bracket, pos, pos + 1)
	case ',':
		return scan_token(.Comma, pos, pos + 1)
	case ';':
		return scan_token(.Semicolon, pos, pos + 1)
	case '@':
		return scan_token(.At, pos, pos + 1)
	case '~':
		return scan_token(.Tilde, pos, pos + 1)

	case ':':
		if pos + 1 < text_len && text[pos + 1] == ':' {
			return scan_token(.Colon_Colon, pos, pos + 2)
		}
		return scan_token(.Colon, pos, pos + 1)

	case '.':
		if pos + 1 < text_len && text[pos + 1] == '.' {
			if pos + 2 < text_len {
				switch text[pos + 2] {
				case '.':
					return scan_token(.Dot_Dot_Dot, pos, pos + 3)
				case '<':
					return scan_token(.Dot_Dot_Lt, pos, pos + 3)
				case '=':
					return scan_token(.Dot_Dot_Eq, pos, pos + 3)
				}
			}
			return scan_token(.Dot_Dot, pos, pos + 2)
		}
		return scan_token(.Dot, pos, pos + 1)

	case '?':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '.':
				return scan_token(.Question_Dot, pos, pos + 2)
			case '?':
				return scan_token(.Question_Question, pos, pos + 2)
			}
		}
		return scan_token(.Question, pos, pos + 1)

	case '=':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '=':
				return scan_token(.Eq_Eq, pos, pos + 2)
			case '>':
				return scan_token(.Fat_Arrow, pos, pos + 2)
			}
		}
		return scan_token(.Assign, pos, pos + 1)

	case '!':
		if pos + 1 < text_len && text[pos + 1] == '=' {
			return scan_token(.Bang_Eq, pos, pos + 2)
		}
		return scan_token(.Bang, pos, pos + 1)

	case '+':
		if pos + 1 < text_len && text[pos + 1] == '=' {
			return scan_token(.Plus_Assign, pos, pos + 2)
		}
		return scan_token(.Plus, pos, pos + 1)

	case '-':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '>':
				return scan_token(.Arrow, pos, pos + 2)
			case '=':
				return scan_token(.Minus_Assign, pos, pos + 2)
			}
		}
		return scan_token(.Minus, pos, pos + 1)

	case '*':
		if pos + 1 < text_len && text[pos + 1] == '=' {
			return scan_token(.Star_Assign, pos, pos + 2)
		}
		return scan_token(.Star, pos, pos + 1)

	case '%':
		if pos + 1 < text_len && text[pos + 1] == '=' {
			return scan_token(.Percent_Assign, pos, pos + 2)
		}
		return scan_token(.Percent, pos, pos + 1)

	case '&':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '&':
				return scan_token(.Amp_Amp, pos, pos + 2)
			case '=':
				return scan_token(.Amp_Assign, pos, pos + 2)
			}
		}
		return scan_token(.Amp, pos, pos + 1)

	case '|':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '|':
				return scan_token(.Pipe_Pipe, pos, pos + 2)
			case '=':
				return scan_token(.Pipe_Assign, pos, pos + 2)
			}
		}
		return scan_token(.Pipe, pos, pos + 1)

	case '^':
		if pos + 1 < text_len && text[pos + 1] == '=' {
			return scan_token(.Caret_Assign, pos, pos + 2)
		}
		return scan_token(.Caret, pos, pos + 1)

	case '<':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '<':
				if pos + 2 < text_len && text[pos + 2] == '=' {
					return scan_token(.Shl_Assign, pos, pos + 3)
				}
				return scan_token(.Shl, pos, pos + 2)
			case '=':
				return scan_token(.Lt_Eq, pos, pos + 2)
			}
		}
		return scan_token(.Lt, pos, pos + 1)

	case '>':
		if pos + 1 < text_len {
			switch text[pos + 1] {
			case '>':
				if pos + 2 < text_len {
					switch text[pos + 2] {
					case '>':
						if pos + 3 < text_len && text[pos + 3] == '=' {
							return scan_token(.Ushr_Assign, pos, pos + 4)
						}
						return scan_token(.Ushr, pos, pos + 3)
					case '=':
						return scan_token(.Shr_Assign, pos, pos + 3)
					}
				}
				return scan_token(.Shr, pos, pos + 2)
			case '=':
				return scan_token(.Gt_Eq, pos, pos + 2)
			}
		}
		return scan_token(.Gt, pos, pos + 1)
	}

	// Unexpected ASCII or non-ASCII UTF-8 character: consume full UTF-8 codepoint.
	width := utf8_char_len(text, pos)
	end := min(pos + width, text_len)
	msg := b >= 0x80 ? "unexpected non-ASCII character" : "unexpected character"
	if err := report_error(
		diags,
		ERR_UNEXPECTED_CHAR,
		file_id,
		source.Span{start = pos, end = end},
		msg,
	); err != nil {
		return {}, err
	}
	return scan_token(.Invalid, pos, end)
}

// Scans from `body_start` up to `\n` (excluding an immediately preceding `\r`
// on CRLF) or EOF.
@(private = "file")
scan_line_end :: proc(text: string, body_start: u32) -> u32 {
	text_len := u32(len(text))
	end := body_start
	for end < text_len && text[end] != '\n' {
		end += 1
	}
	if end < text_len && text[end] == '\n' && end > body_start && text[end - 1] == '\r' {
		end -= 1
	}
	return end
}

// Scans decimal/hex/binary/octal integer, BigInt, and float literals according
// to grammar.md §1 commit and boundary rules.
@(private = "file")
scan_number :: proc(
	text: string,
	file_id: source.File_Id,
	start: u32,
	diags: ^diag.Bag,
) -> (
	Scan_Item,
	runtime.Allocator_Error,
) {
	text_len := u32(len(text))
	pos := start

	// Prefixed integer literals: 0x / 0b / 0o.
	if text[pos] == '0' && pos + 1 < text_len {
		base: Number_Base
		has_prefix := false
		switch text[pos + 1] {
		case 'x':
			base = .Hex
			has_prefix = true
		case 'b':
			base = .Bin
			has_prefix = true
		case 'o':
			base = .Oct
			has_prefix = true
		}

		if has_prefix {
			pos += 2
			end_digits, valid, err_msg := scan_digit_run(text, pos, base)
			pos = end_digits

			is_bigint := false
			if valid && pos < text_len && text[pos] == 'n' {
				is_bigint = true
				pos += 1
			}

			// Boundary rule: no trailing identifier/digit characters allowed.
			if pos < text_len && is_ident_continue(text[pos]) {
				if valid {
					valid = false
					err_msg = "invalid trailing characters in numeric literal"
				}
				for pos < text_len && is_ident_continue(text[pos]) {
					pos += 1
				}
			}

			if !valid {
				if err := report_error(
					diags,
					ERR_INVALID_NUMBER,
					file_id,
					source.Span{start = start, end = pos},
					err_msg,
				); err != nil {
					return {}, err
				}
				return scan_token(.Invalid, start, pos)
			}

			kind: Token_Kind = is_bigint ? .Big_Int_Lit : .Int_Lit
			return scan_token(kind, start, pos)
		}
	}

	// Decimal integer or float literal.
	valid := true
	err_msg := ""

	if text[pos] == '0' {
		pos += 1
		if pos < text_len && (is_dec_digit(text[pos]) || text[pos] == '_') {
			valid = false
			if text[pos] == '_' {
				err_msg = "invalid underscore placement in numeric literal"
			} else {
				err_msg = "leading zeros are not allowed in decimal numeric literals"
			}
			for pos < text_len && (is_dec_digit(text[pos]) || text[pos] == '_') {
				pos += 1
			}
		}
	} else {
		end_int, int_ok, int_err := scan_digit_run(text, pos, .Dec)
		pos = end_int
		if !int_ok {
			valid = false
			err_msg = int_err
		}
	}

	is_float := false

	// Fractional part: `.` starts a float ONLY when immediately followed by `[0-9]`.
	if pos + 1 < text_len && text[pos] == '.' && is_dec_digit(text[pos + 1]) {
		is_float = true
		pos += 1
		end_frac, frac_ok, frac_err := scan_digit_run(text, pos, .Dec)
		pos = end_frac
		if !frac_ok && valid {
			valid = false
			err_msg = frac_err
		}
	}

	// Exponent part: `[eE][+-]?[0-9](_?[0-9])*`.
	if pos < text_len && (text[pos] == 'e' || text[pos] == 'E') {
		is_float = true
		pos += 1
		if pos < text_len && (text[pos] == '+' || text[pos] == '-') {
			pos += 1
		}
		end_exp, exp_ok, exp_err := scan_digit_run(text, pos, .Dec)
		pos = end_exp
		if !exp_ok && valid {
			valid = false
			err_msg = exp_err
		}
	}

	// BigInt suffix `n` is valid only on valid integer literals.
	is_bigint := false
	if !is_float && valid && pos < text_len && text[pos] == 'n' {
		is_bigint = true
		pos += 1
	}

	// Boundary rule: consume any remaining contiguous `[A-Za-z0-9_]` into one Invalid token.
	if pos < text_len && is_ident_continue(text[pos]) {
		if valid {
			valid = false
			if is_float &&
			   text[pos] == 'n' &&
			   (pos + 1 >= text_len || !is_ident_continue(text[pos + 1])) {
				err_msg = "bigint suffix `n` is not allowed on float literals"
			} else {
				err_msg = "invalid suffix in numeric literal"
			}
		}
		for pos < text_len && is_ident_continue(text[pos]) {
			pos += 1
		}
	}

	if !valid {
		if err := report_error(
			diags,
			ERR_INVALID_NUMBER,
			file_id,
			source.Span{start = start, end = pos},
			err_msg,
		); err != nil {
			return {}, err
		}
		return scan_token(.Invalid, start, pos)
	}

	if is_float {
		return scan_token(.Float_Lit, start, pos)
	}
	if is_bigint {
		return scan_token(.Big_Int_Lit, start, pos)
	}
	return scan_token(.Int_Lit, start, pos)
}

// Scans a run of base digits and underscores, validating:
// - at least one digit,
// - no leading underscore,
// - no consecutive underscores,
// - no trailing underscore.
@(private = "file")
scan_digit_run :: proc(
	text: string,
	start: u32,
	base: Number_Base,
) -> (
	end: u32,
	valid: bool,
	err_msg: string,
) {
	text_len := u32(len(text))
	pos := start
	valid = true
	digit_count := 0
	prev_underscore := false

	for pos < text_len {
		b := text[pos]
		if is_base_digit(b, base) {
			digit_count += 1
			prev_underscore = false
			pos += 1
			continue
		}
		if b == '_' {
			if digit_count == 0 {
				if valid {
					valid = false
					err_msg = "leading underscore in numeric literal"
				}
			} else if prev_underscore {
				if valid {
					valid = false
					err_msg = "consecutive underscores in numeric literal"
				}
			}
			prev_underscore = true
			pos += 1
			continue
		}
		break
	}

	if digit_count == 0 {
		if valid {
			valid = false
			err_msg = "expected digits in numeric literal"
		}
	} else if prev_underscore {
		if valid {
			valid = false
			err_msg = "trailing underscore in numeric literal"
		}
	}

	return pos, valid, err_msg
}

// Scans a single-line double-quoted string literal (`"..."`), validating all
// escape sequences and rejecting raw line terminators (`\n`, `\r`, U+2028, U+2029).
@(private = "file")
scan_string :: proc(
	text: string,
	file_id: source.File_Id,
	start: u32,
	diags: ^diag.Bag,
) -> (
	Scan_Item,
	runtime.Allocator_Error,
) {
	text_len := u32(len(text))
	pos := start + 1
	has_error := false

	for pos < text_len {
		b := text[pos]
		if b == '"' {
			pos += 1
			kind: Token_Kind = has_error ? .Invalid : .String_Lit
			return scan_token(kind, start, pos)
		}

		if b == '\n' || b == '\r' {
			if err := report_error(
				diags,
				ERR_UNTERMINATED_STRING,
				file_id,
				source.Span{start = start, end = pos},
				"unterminated string literal",
			); err != nil {
				return {}, err
			}
			return scan_token(.Invalid, start, pos)
		}

		if is_unicode_line_sep(text, pos) {
			if err := report_error(
				diags,
				ERR_UNTERMINATED_STRING,
				file_id,
				source.Span{start = start, end = pos},
				"unterminated string literal: unescaped Unicode line separator",
			); err != nil {
				return {}, err
			}
			return scan_token(.Invalid, start, pos)
		}

		if b == '\\' {
			esc_start := pos
			pos += 1
			if pos >= text_len {
				if err := report_error(
					diags,
					ERR_UNTERMINATED_STRING,
					file_id,
					source.Span{start = start, end = pos},
					"unterminated string literal",
				); err != nil {
					return {}, err
				}
				return scan_token(.Invalid, start, pos)
			}

			esc := text[pos]
			switch esc {
			case '\\', '"', 'n', 'r', 't', '0':
				pos += 1

			case 'x':
				pos += 1
				if pos + 2 <= text_len && is_hex_digit(text[pos]) && is_hex_digit(text[pos + 1]) {
					pos += 2
				} else {
					if pos < text_len && is_hex_digit(text[pos]) {
						pos += 1
					}
					has_error = true
					if err := report_error(
						diags,
						ERR_INVALID_ESCAPE,
						file_id,
						source.Span{start = esc_start, end = pos},
						"invalid hex escape sequence; expected two hex digits (\\xHH)",
					); err != nil {
						return {}, err
					}
				}

			case 'u':
				pos += 1
				if pos >= text_len || text[pos] != '{' {
					has_error = true
					if err := report_error(
						diags,
						ERR_INVALID_ESCAPE,
						file_id,
						source.Span{start = esc_start, end = pos},
						"invalid unicode escape sequence; expected \\u{H...}",
					); err != nil {
						return {}, err
					}
				} else {
					pos += 1 // consume '{'
					scalar: u32 = 0
					digit_count := 0
					overflow := false
					bad_digit := false

					for pos < text_len {
						c := text[pos]
						// Stop before `\` as well so an unterminated `\u{...` never eats
						// a subsequent `\"` escape and desynchronizes string closing quotes.
						if c == '}' ||
						   c == '"' ||
						   c == '\\' ||
						   c == '\n' ||
						   c == '\r' ||
						   is_unicode_line_sep(text, pos) {
							break
						}
						if v, ok := hex_digit_value(c); ok {
							digit_count += 1
							if digit_count <= 6 {
								scalar = (scalar << 4) | u32(v)
							} else {
								overflow = true
							}
							pos += 1
						} else {
							bad_digit = true
							pos += utf8_char_len(text, pos)
						}
					}

					closed := pos < text_len && text[pos] == '}'
					if closed {
						pos += 1
					}

					esc_span := source.Span {
						start = esc_start,
						end   = pos,
					}
					u_err_msg := ""
					if !closed {
						u_err_msg = "unterminated unicode escape sequence; expected `}`"
					} else if bad_digit {
						u_err_msg = "invalid hex digit in unicode escape sequence"
					} else if digit_count == 0 {
						u_err_msg = "empty unicode escape sequence; expected 1 to 6 hex digits"
					} else if overflow || digit_count > 6 {
						u_err_msg = "unicode escape sequence exceeds 6 hex digits"
					} else if scalar > 0x10FFFF {
						u_err_msg = "unicode escape scalar exceeds U+10FFFF"
					} else if scalar >= 0xD800 && scalar <= 0xDFFF {
						u_err_msg = "unicode escape cannot encode UTF-16 surrogate code point"
					}

					if len(u_err_msg) > 0 {
						has_error = true
						if err := report_error(
							diags,
							ERR_INVALID_ESCAPE,
							file_id,
							esc_span,
							u_err_msg,
						); err != nil {
							return {}, err
						}
					}
				}

			case '\n', '\r':
				if err := report_error(
					diags,
					ERR_UNTERMINATED_STRING,
					file_id,
					source.Span{start = start, end = pos},
					"unterminated string literal",
				); err != nil {
					return {}, err
				}
				return scan_token(.Invalid, start, pos)

			case:
				if is_unicode_line_sep(text, pos) {
					if err := report_error(
						diags,
						ERR_UNTERMINATED_STRING,
						file_id,
						source.Span{start = start, end = pos},
						"unterminated string literal: unescaped Unicode line separator",
					); err != nil {
						return {}, err
					}
					return scan_token(.Invalid, start, pos)
				}
				pos += utf8_char_len(text, pos)
				has_error = true
				if err := report_error(
					diags,
					ERR_INVALID_ESCAPE,
					file_id,
					source.Span{start = esc_start, end = pos},
					"invalid escape sequence in string literal",
				); err != nil {
					return {}, err
				}
			}
			continue
		}

		pos += 1
	}

	if err := report_error(
		diags,
		ERR_UNTERMINATED_STRING,
		file_id,
		source.Span{start = start, end = pos},
		"unterminated string literal",
	); err != nil {
		return {}, err
	}
	return scan_token(.Invalid, start, pos)
}

@(private = "file")
report_error :: proc(
	diags: ^diag.Bag,
	code: string,
	file_id: source.File_Id,
	span: source.Span,
	message: string,
) -> runtime.Allocator_Error {
	if diags == nil {
		return nil
	}
	return diag.bag_error(diags, code, file_id, span, message)
}

@(private = "file")
is_ascii_whitespace :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t' || b == '\r' || b == '\n'
}

@(private = "file")
is_ident_start :: proc(b: u8) -> bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || b == '_'
}

@(private = "file")
is_ident_continue :: proc(b: u8) -> bool {
	return is_ident_start(b) || (b >= '0' && b <= '9')
}

@(private = "file")
is_dec_digit :: proc(b: u8) -> bool {
	return b >= '0' && b <= '9'
}

@(private = "file")
is_hex_digit :: proc(b: u8) -> bool {
	return (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F')
}

@(private = "file")
is_base_digit :: proc(b: u8, base: Number_Base) -> bool {
	switch base {
	case .Dec:
		return b >= '0' && b <= '9'
	case .Hex:
		return is_hex_digit(b)
	case .Bin:
		return b == '0' || b == '1'
	case .Oct:
		return b >= '0' && b <= '7'
	}
	return false
}

@(private = "file")
hex_digit_value :: proc(b: u8) -> (u8, bool) {
	if b >= '0' && b <= '9' {
		return b - '0', true
	}
	if b >= 'a' && b <= 'f' {
		return b - 'a' + 10, true
	}
	if b >= 'A' && b <= 'F' {
		return b - 'A' + 10, true
	}
	return 0, false
}

// Detects UTF-8 encoded U+2028 (E2 80 A8) and U+2029 (E2 80 A9).
@(private = "file")
is_unicode_line_sep :: proc(text: string, pos: u32) -> bool {
	if pos + 2 >= u32(len(text)) {
		return false
	}
	return(
		text[pos] == 0xE2 &&
		text[pos + 1] == 0x80 &&
		(text[pos + 2] == 0xA8 || text[pos + 2] == 0xA9) \
	)
}

@(private = "file")
utf8_char_len :: proc(text: string, pos: u32) -> u32 {
	if pos >= u32(len(text)) {
		return 0
	}
	if text[pos] < utf8.RUNE_SELF {
		return 1
	}
	_, width := utf8.decode_rune_in_string(text[pos:])
	if width <= 0 {
		return 1
	}
	return u32(width)
}
