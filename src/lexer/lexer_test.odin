package lexer

import "base:runtime"
import "core:mem"
import "core:testing"
import "norn:diag"
import "norn:source"

@(private = "file")
Expected_Token :: struct {
	kind:   Token_Kind,
	lexeme: string,
}

@(private = "file")
lex_helper :: proc(
	t: ^testing.T,
	src: string,
) -> (
	file: source.Source_File,
	bag: diag.Bag,
	res: Lex_Result,
) {
	err: source.Source_Error
	file, err = source.source_init(source.File_Id(0), "test.norn", transmute([]u8)src)
	testing.expect_value(t, err, source.Source_Error.None)
	diag.bag_init(&bag)
	lex_err: runtime.Allocator_Error
	res, lex_err = lex(&file, &bag)
	testing.expect_value(t, lex_err, runtime.Allocator_Error.None)
	return file, bag, res
}

@(private = "file")
expect_tokens :: proc(
	t: ^testing.T,
	file: ^source.Source_File,
	res: ^Lex_Result,
	expected: []Expected_Token,
) {
	// Token stream must always end with Eof at len(file.text).
	testing.expect_value(t, len(res.tokens), len(expected) + 1)
	if len(res.tokens) != len(expected) + 1 {
		return
	}

	for exp, i in expected {
		tok := res.tokens[i]
		testing.expect_value(t, tok.kind, exp.kind)
		span := token_span(file, tok)
		testing.expect_value(t, source.span_slice(file, span), exp.lexeme)
	}

	eof := res.tokens[len(expected)]
	testing.expect_value(t, eof.kind, Token_Kind.Eof)
	testing.expect_value(t, eof.start, u32(len(file.text)))
	eof_span := token_span(file, eof)
	testing.expect_value(
		t,
		eof_span,
		source.Span{start = u32(len(file.text)), end = u32(len(file.text))},
	)
}

@(test)
test_all_102_token_kinds_roundtrip :: proc(t: ^testing.T) {
	Case :: struct {
		kind:       Token_Kind,
		src:        string,
		lexeme:     string,
		expect_err: bool,
	}

	cases := [?]Case {
		// Special & literals (11)
		{.Invalid, "$", "$", true},
		{.Eof, "", "", false},
		{.Ident, "foo_123", "foo_123", false},
		{.Underscore, "_", "_", false},
		{.Int_Lit, "42", "42", false},
		{.Big_Int_Lit, "42n", "42n", false},
		{.Float_Lit, "3.14", "3.14", false},
		{.String_Lit, `"hi"`, `"hi"`, false},
		{.Multiline_String_Line, `\\raw line`, `\\raw line`, false},
		{.Doc_Comment, "/// item doc", "/// item doc", false},
		{.Module_Doc_Comment, "//! module doc", "//! module doc", false},

		// Delimiters (15)
		{.L_Paren, "(", "(", false},
		{.R_Paren, ")", ")", false},
		{.L_Brace, "{", "{", false},
		{.R_Brace, "}", "}", false},
		{.L_Bracket, "[", "[", false},
		{.R_Bracket, "]", "]", false},
		{.Comma, ",", ",", false},
		{.Semicolon, ";", ";", false},
		{.Colon, ":", ":", false},
		{.Colon_Colon, "::", "::", false},
		{.Dot, ".", ".", false},
		{.Question_Dot, "?.", "?.", false},
		{.Dot_Dot, "..", "..", false},
		{.Dot_Dot_Dot, "...", "...", false},
		{.At, "@", "@", false},

		// Ranges & arrows (4)
		{.Dot_Dot_Lt, "..<", "..<", false},
		{.Dot_Dot_Eq, "..=", "..=", false},
		{.Arrow, "->", "->", false},
		{.Fat_Arrow, "=>", "=>", false},

		// Assignment (12)
		{.Assign, "=", "=", false},
		{.Plus_Assign, "+=", "+=", false},
		{.Minus_Assign, "-=", "-=", false},
		{.Star_Assign, "*=", "*=", false},
		{.Slash_Assign, "/=", "/=", false},
		{.Percent_Assign, "%=", "%=", false},
		{.Amp_Assign, "&=", "&=", false},
		{.Pipe_Assign, "|=", "|=", false},
		{.Caret_Assign, "^=", "^=", false},
		{.Shl_Assign, "<<=", "<<=", false},
		{.Shr_Assign, ">>=", ">>=", false},
		{.Ushr_Assign, ">>>=", ">>>=", false},

		// Logical & nullish (5)
		{.Amp_Amp, "&&", "&&", false},
		{.Pipe_Pipe, "||", "||", false},
		{.Bang, "!", "!", false},
		{.Question_Question, "??", "??", false},
		{.Question, "?", "?", false},

		// Comparison (6)
		{.Eq_Eq, "==", "==", false},
		{.Bang_Eq, "!=", "!=", false},
		{.Lt, "<", "<", false},
		{.Lt_Eq, "<=", "<=", false},
		{.Gt, ">", ">", false},
		{.Gt_Eq, ">=", ">=", false},

		// Arithmetic & bitwise (12)
		{.Plus, "+", "+", false},
		{.Minus, "-", "-", false},
		{.Star, "*", "*", false},
		{.Slash, "/", "/", false},
		{.Percent, "%", "%", false},
		{.Amp, "&", "&", false},
		{.Pipe, "|", "|", false},
		{.Caret, "^", "^", false},
		{.Tilde, "~", "~", false},
		{.Shl, "<<", "<<", false},
		{.Shr, ">>", ">>", false},
		{.Ushr, ">>>", ">>>", false},

		// Active keywords — declarations & modules (15)
		{.Kw_Pub, "pub", "pub", false},
		{.Kw_Opaque, "opaque", "opaque", false},
		{.Kw_Distinct, "distinct", "distinct", false},
		{.Kw_Fn, "fn", "fn", false},
		{.Kw_Async, "async", "async", false},
		{.Kw_Let, "let", "let", false},
		{.Kw_Mut, "mut", "mut", false},
		{.Kw_Const, "const", "const", false},
		{.Kw_Struct, "struct", "struct", false},
		{.Kw_Enum, "enum", "enum", false},
		{.Kw_Type, "type", "type", false},
		{.Kw_Extern, "extern", "extern", false},
		{.Kw_Import, "import", "import", false},
		{.Kw_As, "as", "as", false},
		{.Kw_Throws, "throws", "throws", false},

		// Active keywords — control flow (14)
		{.Kw_If, "if", "if", false},
		{.Kw_Else, "else", "else", false},
		{.Kw_Match, "match", "match", false},
		{.Kw_Guard, "guard", "guard", false},
		{.Kw_For, "for", "for", false},
		{.Kw_In, "in", "in", false},
		{.Kw_While, "while", "while", false},
		{.Kw_Loop, "loop", "loop", false},
		{.Kw_Break, "break", "break", false},
		{.Kw_Continue, "continue", "continue", false},
		{.Kw_Return, "return", "return", false},
		{.Kw_Defer, "defer", "defer", false},
		{.Kw_Await, "await", "await", false},
		{.Kw_Try, "try", "try", false},

		// Active keywords — values & receiver (5)
		{.Kw_True, "true", "true", false},
		{.Kw_False, "false", "false", false},
		{.Kw_None, "none", "none", false},
		{.Kw_Some, "some", "some", false},
		{.Kw_Self, "self", "self", false},

		// Reserved keywords v1.1 (3)
		{.Kw_Trait, "trait", "trait", false},
		{.Kw_Impl, "impl", "impl", false},
		{.Kw_Where, "where", "where", false},
	}

	testing.expect_value(t, len(cases), len(Token_Kind))

	seen: [Token_Kind]bool
	for c in cases {
		testing.expect(t, !seen[c.kind], "duplicate Token_Kind in test table")
		seen[c.kind] = true
		testing.expect(t, len(token_kind_name(c.kind)) > 0, "token_kind_name must be non-empty")

		file, bag, res := lex_helper(t, c.src)
		defer source.source_destroy(&file)
		defer diag.bag_destroy(&bag)
		defer lex_result_destroy(&res)

		if c.kind == .Eof {
			testing.expect_value(t, len(res.tokens), 1)
			testing.expect_value(t, res.tokens[0].kind, Token_Kind.Eof)
			testing.expect_value(
				t,
				token_span(&file, res.tokens[0]),
				source.Span{start = 0, end = 0},
			)
		} else {
			expect_tokens(t, &file, &res, {{c.kind, c.lexeme}})
		}

		testing.expect_value(t, diag.bag_has_errors(&bag), c.expect_err)
	}

	for kind in Token_Kind {
		testing.expect(t, seen[kind], "every Token_Kind must be tested")
	}

	// Verify keyword helpers and out-of-range token_kind_name.
	testing.expect(t, is_keyword(.Kw_Pub), "Kw_Pub must be keyword")
	testing.expect(t, is_keyword(.Kw_Self), "Kw_Self must be keyword")
	testing.expect(t, is_keyword(.Kw_Trait), "Kw_Trait must be keyword")
	testing.expect(t, is_keyword(.Kw_Where), "Kw_Where must be keyword")
	testing.expect(t, !is_keyword(.Ident), "Ident must not be keyword")
	testing.expect(t, !is_keyword(.Underscore), "Underscore must not be keyword")
	testing.expect(t, !is_reserved_keyword(.Kw_Self), "Kw_Self must not be reserved")
	testing.expect(t, is_reserved_keyword(.Kw_Trait), "Kw_Trait must be reserved")
	testing.expect(t, is_reserved_keyword(.Kw_Impl), "Kw_Impl must be reserved")
	testing.expect(t, is_reserved_keyword(.Kw_Where), "Kw_Where must be reserved")
	testing.expect_value(t, token_kind_name(Token_Kind(255)), "<unknown>")
}

@(test)
test_user_label_reference_program :: proc(t: ^testing.T) {
	src := `import { fetch_text } from "./http.norn";
import { parse_user } from "./codec.norn";

/// Strongly typed nominal user identifier (erased at runtime).
pub distinct type UserId = string;

pub struct User {
	id: UserId,
	name: string,
	email?: string,
}

pub enum LoadError {
	NotFound { id: UserId },
	Network { message: string },
}

/// Loads a user profile and returns its display label.
pub async fn load_label(id: UserId) -> Result[string, LoadError] {
	let raw = fetch_text("/users/" + id.inner()).await.try;
	let user = parse_user(raw).try;

	guard let some(email) = user.email else {
		return Ok(user.name);
	}

	return Ok(user.name + " <" + email + ">");
}
`

	file, bag, res := lex_helper(t, src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "reference program must lex with zero errors")
	testing.expect_value(t, len(res.trivia), 0)

	expected := [?]Expected_Token {
		{.Kw_Import, "import"},
		{.L_Brace, "{"},
		{.Ident, "fetch_text"},
		{.R_Brace, "}"},
		{.Ident, "from"},
		{.String_Lit, `"./http.norn"`},
		{.Semicolon, ";"},
		{.Kw_Import, "import"},
		{.L_Brace, "{"},
		{.Ident, "parse_user"},
		{.R_Brace, "}"},
		{.Ident, "from"},
		{.String_Lit, `"./codec.norn"`},
		{.Semicolon, ";"},
		{.Doc_Comment, "/// Strongly typed nominal user identifier (erased at runtime)."},
		{.Kw_Pub, "pub"},
		{.Kw_Distinct, "distinct"},
		{.Kw_Type, "type"},
		{.Ident, "UserId"},
		{.Assign, "="},
		{.Ident, "string"},
		{.Semicolon, ";"},
		{.Kw_Pub, "pub"},
		{.Kw_Struct, "struct"},
		{.Ident, "User"},
		{.L_Brace, "{"},
		{.Ident, "id"},
		{.Colon, ":"},
		{.Ident, "UserId"},
		{.Comma, ","},
		{.Ident, "name"},
		{.Colon, ":"},
		{.Ident, "string"},
		{.Comma, ","},
		{.Ident, "email"},
		{.Question, "?"},
		{.Colon, ":"},
		{.Ident, "string"},
		{.Comma, ","},
		{.R_Brace, "}"},
		{.Kw_Pub, "pub"},
		{.Kw_Enum, "enum"},
		{.Ident, "LoadError"},
		{.L_Brace, "{"},
		{.Ident, "NotFound"},
		{.L_Brace, "{"},
		{.Ident, "id"},
		{.Colon, ":"},
		{.Ident, "UserId"},
		{.R_Brace, "}"},
		{.Comma, ","},
		{.Ident, "Network"},
		{.L_Brace, "{"},
		{.Ident, "message"},
		{.Colon, ":"},
		{.Ident, "string"},
		{.R_Brace, "}"},
		{.Comma, ","},
		{.R_Brace, "}"},
		{.Doc_Comment, "/// Loads a user profile and returns its display label."},
		{.Kw_Pub, "pub"},
		{.Kw_Async, "async"},
		{.Kw_Fn, "fn"},
		{.Ident, "load_label"},
		{.L_Paren, "("},
		{.Ident, "id"},
		{.Colon, ":"},
		{.Ident, "UserId"},
		{.R_Paren, ")"},
		{.Arrow, "->"},
		{.Ident, "Result"},
		{.L_Bracket, "["},
		{.Ident, "string"},
		{.Comma, ","},
		{.Ident, "LoadError"},
		{.R_Bracket, "]"},
		{.L_Brace, "{"},
		{.Kw_Let, "let"},
		{.Ident, "raw"},
		{.Assign, "="},
		{.Ident, "fetch_text"},
		{.L_Paren, "("},
		{.String_Lit, `"/users/"`},
		{.Plus, "+"},
		{.Ident, "id"},
		{.Dot, "."},
		{.Ident, "inner"},
		{.L_Paren, "("},
		{.R_Paren, ")"},
		{.R_Paren, ")"},
		{.Dot, "."},
		{.Kw_Await, "await"},
		{.Dot, "."},
		{.Kw_Try, "try"},
		{.Semicolon, ";"},
		{.Kw_Let, "let"},
		{.Ident, "user"},
		{.Assign, "="},
		{.Ident, "parse_user"},
		{.L_Paren, "("},
		{.Ident, "raw"},
		{.R_Paren, ")"},
		{.Dot, "."},
		{.Kw_Try, "try"},
		{.Semicolon, ";"},
		{.Kw_Guard, "guard"},
		{.Kw_Let, "let"},
		{.Kw_Some, "some"},
		{.L_Paren, "("},
		{.Ident, "email"},
		{.R_Paren, ")"},
		{.Assign, "="},
		{.Ident, "user"},
		{.Dot, "."},
		{.Ident, "email"},
		{.Kw_Else, "else"},
		{.L_Brace, "{"},
		{.Kw_Return, "return"},
		{.Ident, "Ok"},
		{.L_Paren, "("},
		{.Ident, "user"},
		{.Dot, "."},
		{.Ident, "name"},
		{.R_Paren, ")"},
		{.Semicolon, ";"},
		{.R_Brace, "}"},
		{.Kw_Return, "return"},
		{.Ident, "Ok"},
		{.L_Paren, "("},
		{.Ident, "user"},
		{.Dot, "."},
		{.Ident, "name"},
		{.Plus, "+"},
		{.String_Lit, `" <"`},
		{.Plus, "+"},
		{.Ident, "email"},
		{.Plus, "+"},
		{.String_Lit, `">"`},
		{.R_Paren, ")"},
		{.Semicolon, ";"},
		{.R_Brace, "}"},
	}

	expect_tokens(t, &file, &res, expected[:])
}

@(test)
test_identifiers_contextual_and_invalid_chars :: proc(t: ^testing.T) {
	// `_` vs `_foo`, `from` & `new` as Ident, `/*` as `/` `*`, `$` rejected.
	file, bag, res := lex_helper(t, "_ _foo __ from new /* */ $")
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Underscore, "_"},
			{.Ident, "_foo"},
			{.Ident, "__"},
			{.Ident, "from"},
			{.Ident, "new"},
			{.Slash, "/"},
			{.Star, "*"},
			{.Star, "*"},
			{.Slash, "/"},
			{.Invalid, "$"},
		},
	)
	testing.expect_value(t, diag.bag_count(&bag), 1)
	testing.expect_value(t, bag.diagnostics[0].code, ERR_UNEXPECTED_CHAR)

	// Non-ASCII UTF-8 characters and non-ASCII whitespace (NBSP U+00A0, form-feed) emit Invalid
	// without ever splitting mid-codepoint.
	file2, bag2, res2 := lex_helper(t, "é\u00A0😀\x0c`#")
	defer source.source_destroy(&file2)
	defer diag.bag_destroy(&bag2)
	defer lex_result_destroy(&res2)

	expect_tokens(
		t,
		&file2,
		&res2,
		{
			{.Invalid, "é"},
			{.Invalid, "\u00A0"},
			{.Invalid, "😀"},
			{.Invalid, "\x0c"},
			{.Invalid, "`"},
			{.Invalid, "#"},
		},
	)
	testing.expect_value(t, diag.bag_count(&bag2), 6)
}

@(test)
test_numeric_literals_valid_and_peek_rules :: proc(t: ^testing.T) {
	src := "0 0n 42 1_000_000 0xFF_FFn 0b1010_0101 0o755n 0.5 0e5 1e+5 1E-1_0 3.14_15e+2 0..<n 0..=n 0.to_string() 0x1e+5 0._5"
	file, bag, res := lex_helper(t, src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "all valid numeric cases must have zero errors")
	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Int_Lit, "0"},
			{.Big_Int_Lit, "0n"},
			{.Int_Lit, "42"},
			{.Int_Lit, "1_000_000"},
			{.Big_Int_Lit, "0xFF_FFn"},
			{.Int_Lit, "0b1010_0101"},
			{.Big_Int_Lit, "0o755n"},
			{.Float_Lit, "0.5"},
			{.Float_Lit, "0e5"},
			{.Float_Lit, "1e+5"},
			{.Float_Lit, "1E-1_0"},
			{.Float_Lit, "3.14_15e+2"},
			{.Int_Lit, "0"},
			{.Dot_Dot_Lt, "..<"},
			{.Ident, "n"},
			{.Int_Lit, "0"},
			{.Dot_Dot_Eq, "..="},
			{.Ident, "n"},
			{.Int_Lit, "0"},
			{.Dot, "."},
			{.Ident, "to_string"},
			{.L_Paren, "("},
			{.R_Paren, ")"},
			{.Int_Lit, "0x1e"},
			{.Plus, "+"},
			{.Int_Lit, "5"},
			{.Int_Lit, "0"},
			{.Dot, "."},
			{.Ident, "_5"},
		},
	)
}

@(test)
test_numeric_literals_invalid_commit_and_boundary :: proc(t: ^testing.T) {
	bad_cases := [?]string {
		"01",
		"08",
		"00",
		"0_1",
		"01n",
		"1_",
		"1__0",
		"1_.5",
		"42_n",
		"42nn",
		"0XFF",
		"0x",
		"0x_1",
		"0x1_",
		"0x1__2",
		"0x1_n",
		"0xn",
		"0x1g",
		"0b",
		"0b2",
		"0o",
		"0o8",
		"123abc",
		"1.5n",
		"1.5_0_",
		"1.5__0",
		"1e",
		"1e+",
		"1e-",
		"1e-x",
		"1e_5",
		"1e5_",
		"1e5__2",
		"1e5n",
		"01.5",
		"01e+5",
	}

	for bad in bad_cases {
		file, bag, res := lex_helper(t, bad)
		defer source.source_destroy(&file)
		defer diag.bag_destroy(&bag)
		defer lex_result_destroy(&res)

		expect_tokens(t, &file, &res, {{.Invalid, bad}})
		testing.expect_value(t, diag.bag_count(&bag), 1)
		if diag.bag_count(&bag) == 1 {
			testing.expect_value(t, bag.diagnostics[0].code, ERR_INVALID_NUMBER)
			testing.expect_value(
				t,
				bag.diagnostics[0].span,
				source.Span{start = 0, end = u32(len(bad))},
			)
		}
	}
}

@(test)
test_comments_and_trivia_binary_search :: proc(t: ^testing.T) {
	src := "//! module doc\r\n/// item doc\r\n//// regular 4-slash\r\n// regular 2-slash\nlet x = 1; // trailing\n///\n////"
	file, bag, res := lex_helper(t, src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "valid comments must not emit errors")

	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Module_Doc_Comment, "//! module doc"},
			{.Doc_Comment, "/// item doc"},
			{.Kw_Let, "let"},
			{.Ident, "x"},
			{.Assign, "="},
			{.Int_Lit, "1"},
			{.Semicolon, ";"},
			{.Doc_Comment, "///"},
		},
	)

	// Trivia must hold the 4 regular line comments in sorted order, with CRLF '\r' stripped.
	testing.expect_value(t, len(res.trivia), 4)
	if len(res.trivia) == 4 {
		testing.expect_value(t, res.trivia[0].kind, Trivia_Kind.Line_Comment)
		testing.expect_value(
			t,
			source.span_slice(&file, res.trivia[0].span),
			"//// regular 4-slash",
		)
		testing.expect_value(t, source.span_slice(&file, res.trivia[1].span), "// regular 2-slash")
		testing.expect_value(t, source.span_slice(&file, res.trivia[2].span), "// trailing")
		testing.expect_value(t, source.span_slice(&file, res.trivia[3].span), "////")

		// Binary search range queries.
		all := find_trivia_in_range(res.trivia[:], 0, u32(len(src)))
		testing.expect_value(t, len(all), 4)

		exact_mid := find_trivia_in_range(
			res.trivia[:],
			res.trivia[1].span.start,
			res.trivia[2].span.end,
		)
		testing.expect_value(t, len(exact_mid), 2)
		if len(exact_mid) == 2 {
			testing.expect_value(t, exact_mid[0].span, res.trivia[1].span)
			testing.expect_value(t, exact_mid[1].span, res.trivia[2].span)
		}

		// Partial overlap at start or end must be excluded.
		partial := find_trivia_in_range(
			res.trivia[:],
			res.trivia[0].span.start + 1,
			res.trivia[1].span.end - 1,
		)
		testing.expect_value(t, len(partial), 0)

		// Empty/inverted ranges return empty.
		testing.expect_value(t, len(find_trivia_in_range(res.trivia[:], 10, 10)), 0)
		testing.expect_value(t, len(find_trivia_in_range(res.trivia[:], 20, 10)), 0)
		testing.expect_value(t, len(find_trivia_in_range(nil, 0, 100)), 0)
	}
}

@(test)
test_double_quoted_strings_valid_and_invalid :: proc(t: ^testing.T) {
	// Valid escapes: \\, \", \n, \r, \t, \0, \xHH, \u{...} including boundary scalars.
	valid_src := `"" "hello" "\\\"\n\r\t\0\x00\xFF\x0a\u{0}\u{7F}\u{D7FF}\u{E000}\u{1F600}\u{10FFFF}"`
	file, bag, res := lex_helper(t, valid_src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "valid string escapes must have zero errors")
	expect_tokens(
		t,
		&file,
		&res,
		{
			{.String_Lit, `""`},
			{.String_Lit, `"hello"`},
			{
				.String_Lit,
				`"\\\"\n\r\t\0\x00\xFF\x0a\u{0}\u{7F}\u{D7FF}\u{E000}\u{1F600}\u{10FFFF}"`,
			},
		},
	)

	// Invalid escapes keep scanning cleanly to closing quote so subsequent tokens stay synced.
	invalid_escapes := [?]string {
		`"\q"`,
		`"\x"`,
		`"\x1"`,
		`"\xGG"`,
		`"\u"`,
		`"\u1234"`,
		`"\u{}"`,
		`"\u{1234567}"`,
		`"\u{0000000}"`,
		`"\u{D800}"`,
		`"\u{DFFF}"`,
		`"\u{110000}"`,
		`"\u{12G4}"`,
		`"\u{123"`,
	}

	for bad in invalid_escapes {
		src := string_concat_for_test(bad, " let ok = 1;")
		defer delete(src)

		f, b, r := lex_helper(t, src)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(
			t,
			&f,
			&r,
			{
				{.Invalid, bad},
				{.Kw_Let, "let"},
				{.Ident, "ok"},
				{.Assign, "="},
				{.Int_Lit, "1"},
				{.Semicolon, ";"},
			},
		)
		testing.expect(t, diag.bag_has_errors(&b), "invalid escape must emit diagnostic")
		if diag.bag_count(&b) > 0 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_INVALID_ESCAPE)
		}
	}

	// Raw \n terminates string without consuming \n.
	{
		f, b, r := lex_helper(t, "\"abc\nlet x = 1;")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(
			t,
			&f,
			&r,
			{
				{.Invalid, `"abc`},
				{.Kw_Let, "let"},
				{.Ident, "x"},
				{.Assign, "="},
				{.Int_Lit, "1"},
				{.Semicolon, ";"},
			},
		)
		testing.expect_value(t, diag.bag_count(&b), 1)
		testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
	}

	// Raw \r terminates string without consuming \r.
	{
		f, b, r := lex_helper(t, "\"abc\r\nnext")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"abc`}, {.Ident, "next"}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
	}

	// Unterminated at EOF and trailing backslash before EOF.
	for unterm in ([?]string{`"unterminated`, `"trailing\`}) {
		f, b, r := lex_helper(t, unterm)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, unterm}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
	}

	// Raw UTF-8 U+2028 (LS) and U+2029 (PS) terminate string as unterminated/invalid.
	for sep in ([?]string{"\u2028", "\u2029"}) {
		src := string_concat_for_test(`"line`, sep)
		defer delete(src)

		f, b, r := lex_helper(t, src)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"line`}, {.Invalid, sep}})
		testing.expect_value(t, diag.bag_count(&b), 2)
		testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
		testing.expect_value(t, b.diagnostics[1].code, ERR_UNEXPECTED_CHAR)
	}
}

@(test)
test_multiline_string_lines_and_adjacency :: proc(t: ^testing.T) {
	// LF, CRLF, indented adjacency, blank line break, comment break, and EOF line.
	src := "\\\\first\n\t  \\\\second\r\n  \\\\third\r\n\r\n\\\\after_blank\n// comment\n\\\\after_comment\n\\\\eof_line"
	file, bag, res := lex_helper(t, src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "multiline string lines must lex cleanly")
	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Multiline_String_Line, `\\first`},
			{.Multiline_String_Line, `\\second`},
			{.Multiline_String_Line, `\\third`},
			{.Multiline_String_Line, `\\after_blank`},
			{.Multiline_String_Line, `\\after_comment`},
			{.Multiline_String_Line, `\\eof_line`},
		},
	)
	testing.expect_value(t, len(res.trivia), 1)

	s0 := token_span(&file, res.tokens[0])
	s1 := token_span(&file, res.tokens[1])
	s2 := token_span(&file, res.tokens[2])
	s3 := token_span(&file, res.tokens[3])
	s4 := token_span(&file, res.tokens[4])

	testing.expect(
		t,
		multiline_lines_adjacent(&file, s0, res.tokens[1].start),
		"LF + indent must be adjacent",
	)
	testing.expect(
		t,
		multiline_lines_adjacent(&file, s1, res.tokens[2].start),
		"CRLF + indent must be adjacent",
	)
	testing.expect(
		t,
		!multiline_lines_adjacent(&file, s2, res.tokens[3].start),
		"blank line breaks adjacency",
	)
	testing.expect(
		t,
		!multiline_lines_adjacent(&file, s3, res.tokens[4].start),
		"comment breaks adjacency",
	)
	testing.expect(
		t,
		multiline_lines_adjacent(&file, s4, res.tokens[5].start),
		"LF before EOF line is adjacent",
	)

	// Empty multiline line with CRLF and standalone `\` error.
	f2, b2, r2 := lex_helper(t, "\\\\\r\n\\\\\n\\")
	defer source.source_destroy(&f2)
	defer diag.bag_destroy(&b2)
	defer lex_result_destroy(&r2)

	expect_tokens(
		t,
		&f2,
		&r2,
		{{.Multiline_String_Line, `\\`}, {.Multiline_String_Line, `\\`}, {.Invalid, `\`}},
	)
	testing.expect(
		t,
		multiline_lines_adjacent(&f2, token_span(&f2, r2.tokens[0]), r2.tokens[1].start),
		"empty CRLF multiline lines must be adjacent",
	)
	testing.expect_value(t, diag.bag_count(&b2), 1)
	testing.expect_value(t, b2.diagnostics[0].code, ERR_UNEXPECTED_CHAR)
}

@(test)
test_maximal_munch_punctuator_sequences :: proc(t: ^testing.T) {
	src := ">>>=>>> >>=>> <<=<< ... ..< ..= .. ?. ?? ? :: : -> => == != <= >="
	file, bag, res := lex_helper(t, src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "punctuators must lex with zero errors")
	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Ushr_Assign, ">>>="},
			{.Ushr, ">>>"},
			{.Shr_Assign, ">>="},
			{.Shr, ">>"},
			{.Shl_Assign, "<<="},
			{.Shl, "<<"},
			{.Dot_Dot_Dot, "..."},
			{.Dot_Dot_Lt, "..<"},
			{.Dot_Dot_Eq, "..="},
			{.Dot_Dot, ".."},
			{.Question_Dot, "?."},
			{.Question_Question, "??"},
			{.Question, "?"},
			{.Colon_Colon, "::"},
			{.Colon, ":"},
			{.Arrow, "->"},
			{.Fat_Arrow, "=>"},
			{.Eq_Eq, "=="},
			{.Bang_Eq, "!="},
			{.Lt_Eq, "<="},
			{.Gt_Eq, ">="},
		},
	)
}

@(test)
test_nil_safety :: proc(t: ^testing.T) {
	res, lex_err := lex(nil, nil)
	defer lex_result_destroy(&res)

	testing.expect_value(t, lex_err, runtime.Allocator_Error.None)
	testing.expect_value(t, len(res.tokens), 1)
	testing.expect_value(t, res.tokens[0].kind, Token_Kind.Eof)
	testing.expect_value(t, token_span(nil, res.tokens[0]), source.Span{})
	testing.expect(
		t,
		!multiline_lines_adjacent(nil, source.Span{}, 1),
		"nil file must return false",
	)
	lex_result_destroy(nil)
}

@(test)
test_deterministic_adversarial_fuzz_stress :: proc(t: ^testing.T) {
	// Deterministic xorshift64* generator building hundreds of adversarial valid UTF-8
	// byte streams (punctuation clusters, quotes, escapes, backslashes, numbers, Unicode).
	alphabet := [?]string {
		" ",
		"\t",
		"\r",
		"\n",
		"\r\n",
		"0",
		"1",
		"9",
		"_",
		".",
		"e",
		"E",
		"+",
		"-",
		"x",
		"X",
		"b",
		"o",
		"n",
		"f",
		"g",
		`"`,
		`\`,
		`\\`,
		`\n`,
		`\x`,
		`\x1`,
		`\xFF`,
		`\u`,
		`\u{`,
		`}`,
		`\u{D800}`,
		`\u{1F600}`,
		"/",
		"//",
		"///",
		"////",
		"//!",
		"/*",
		"*/",
		">",
		"<",
		"=",
		"!",
		"?",
		":",
		"&",
		"|",
		"^",
		"~",
		"@",
		"$",
		"#",
		"`",
		"'",
		"a",
		"foo",
		"pub",
		"trait",
		"impl",
		"where",
		"from",
		"é",
		"€",
		"😀",
		"\u00A0",
		"\u2028",
		"\u2029",
		"\x00",
		"\x0b",
	}

	state: u64 = 0x9E3779B97F4A7C15
	next_rand :: proc(s: ^u64) -> u64 {
		x := s^
		x ~= x >> 12
		x ~= x << 25
		x ~= x >> 27
		s^ = x
		return x * 0x2545F4914F6CDD1D
	}

	buf := make([dynamic]u8, 0, 512)
	defer delete(buf)

	for iter in 0 ..< 400 {
		clear(&buf)
		piece_count := int(next_rand(&state) % 48) + 1
		for _ in 0 ..< piece_count {
			piece := alphabet[int(next_rand(&state) % u64(len(alphabet)))]
			append(&buf, ..transmute([]u8)piece)
		}

		file, err := source.source_init(source.File_Id(u32(iter)), "fuzz.norn", buf[:])
		testing.expect_value(t, err, source.Source_Error.None)
		defer source.source_destroy(&file)

		bag: diag.Bag
		diag.bag_init(&bag)
		defer diag.bag_destroy(&bag)

		res, lex_err := lex(&file, &bag)
		testing.expect_value(t, lex_err, runtime.Allocator_Error.None)
		defer lex_result_destroy(&res)

		text_len := u32(len(file.text))
		testing.expect(t, len(res.tokens) >= 1, "token stream must always have at least Eof")

		// Verify strict monotonicity of token starts, non-overlapping spans,
		// and exact token_span consistency with the token stream.
		prev_end: u32 = 0
		for i in 0 ..< len(res.tokens) - 1 {
			tok := res.tokens[i]
			testing.expect(t, tok.kind != .Eof, "non-final token must not be Eof")
			span := token_span(&file, tok)
			testing.expect_value(t, span.start, tok.start)
			testing.expect(t, span.end > span.start, "non-EOF token must have non-empty span")
			testing.expect(
				t,
				span.start >= prev_end,
				"token spans must be monotonic and non-overlapping",
			)
			testing.expect(t, span.end <= text_len, "token span must not exceed text length")
			prev_end = span.end
		}

		eof := res.tokens[len(res.tokens) - 1]
		testing.expect_value(t, eof.kind, Token_Kind.Eof)
		testing.expect_value(t, eof.start, text_len)
		testing.expect_value(
			t,
			token_span(&file, eof),
			source.Span{start = text_len, end = text_len},
		)

		// Verify trivia ordering and non-overlap.
		prev_trivia_end: u32 = 0
		for tr in res.trivia {
			testing.expect(
				t,
				tr.span.start >= prev_trivia_end,
				"trivia must be sorted and non-overlapping",
			)
			testing.expect(t, tr.span.end > tr.span.start, "trivia span must be non-empty")
			testing.expect(t, tr.span.end <= text_len, "trivia span must not exceed text length")
			prev_trivia_end = tr.span.end
		}
	}
}

@(private = "file")
string_concat_for_test :: proc(a, b: string) -> string {
	out := make([]u8, len(a) + len(b))
	copy(out[:len(a)], a)
	copy(out[len(a):], b)
	return string(out)
}

@(test)
test_spec_m7_numeric_edge_cases :: proc(t: ^testing.T) {
	// Valid zero-prefixed floats, zero hex bigint, and dot peek splits (1._5, 1.2.3).
	valid_src := "0.0 0e0 0e+0 0e-0 0x0n 1._5 1.2.3"
	file, bag, res := lex_helper(t, valid_src)
	defer source.source_destroy(&file)
	defer diag.bag_destroy(&bag)
	defer lex_result_destroy(&res)

	testing.expect(t, !diag.bag_has_errors(&bag), "valid numeric edge cases must have zero errors")
	expect_tokens(
		t,
		&file,
		&res,
		{
			{.Float_Lit, "0.0"},
			{.Float_Lit, "0e0"},
			{.Float_Lit, "0e+0"},
			{.Float_Lit, "0e-0"},
			{.Big_Int_Lit, "0x0n"},
			{.Int_Lit, "1"},
			{.Dot, "."},
			{.Ident, "_5"},
			{.Float_Lit, "1.2"},
			{.Dot, "."},
			{.Int_Lit, "3"},
		},
	)

	// Invalid exponent/base/trailing underscore edge cases.
	bad_cases := [?]string{"0e_1", "0e+_1", "0b_1", "0o_7", "0.5_"}
	for bad in bad_cases {
		f, b, r := lex_helper(t, bad)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, bad}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_INVALID_NUMBER)
		}
	}

	// Spec M2: single `0` followed by `_` reports underscore placement error,
	// not the leading-zero error.
	zero_underscore_cases := [?]string{"0_0", "0_", "0_n", "0_.5", "0_e5"}
	for bad in zero_underscore_cases {
		f, b, r := lex_helper(t, bad)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, bad}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_INVALID_NUMBER)
			testing.expect_value(
				t,
				b.diagnostics[0].message,
				"invalid underscore placement in numeric literal",
			)
		}
	}

	// Leading zero followed by another decimal digit keeps the leading-zero message.
	for bad in ([?]string{"00", "01", "08", "01n", "01.5"}) {
		f, b, r := lex_helper(t, bad)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, bad}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_INVALID_NUMBER)
			testing.expect_value(
				t,
				b.diagnostics[0].message,
				"leading zeros are not allowed in decimal numeric literals",
			)
		}
	}
}

@(test)
test_spec_m1_m7_string_escape_and_line_break_edge_cases :: proc(t: ^testing.T) {
	// Spec M1: unterminated `\u{...` before `\"` must not eat the backslash and
	// must keep the string synchronized through the final closing quote.
	{
		src := `let s = "\u{12\"hello";`
		f, b, r := lex_helper(t, src)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(
			t,
			&f,
			&r,
			{
				{.Kw_Let, "let"},
				{.Ident, "s"},
				{.Assign, "="},
				{.Invalid, `"\u{12\"hello"`},
				{.Semicolon, ";"},
			},
		)
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_INVALID_ESCAPE)
			testing.expect_value(t, source.span_slice(&f, b.diagnostics[0].span), `\u{12`)
		}
	}

	// Escaped quote immediately at EOF is unterminated.
	{
		f, b, r := lex_helper(t, `"\"`)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"\"`}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
		}
	}

	// Backslash immediately before raw \n, \r, or U+2028 terminates the string
	// without consuming the line terminator.
	{
		f, b, r := lex_helper(t, "\"abc\\\nnext")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"abc\`}, {.Ident, "next"}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
		}
	}
	{
		f, b, r := lex_helper(t, "\"abc\\\rnext")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"abc\`}, {.Ident, "next"}})
		testing.expect_value(t, diag.bag_count(&b), 1)
		if diag.bag_count(&b) == 1 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
		}
	}
	{
		src := string_concat_for_test(`"abc\`, "\u2028next")
		defer delete(src)

		f, b, r := lex_helper(t, src)
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		expect_tokens(t, &f, &r, {{.Invalid, `"abc\`}, {.Invalid, "\u2028"}, {.Ident, "next"}})
		testing.expect_value(t, diag.bag_count(&b), 2)
		if diag.bag_count(&b) == 2 {
			testing.expect_value(t, b.diagnostics[0].code, ERR_UNTERMINATED_STRING)
			testing.expect_value(t, b.diagnostics[1].code, ERR_UNEXPECTED_CHAR)
		}
	}
}

@(test)
test_spec_m7_multiline_cr_and_doc_comment_edge_cases :: proc(t: ^testing.T) {
	// Bare \r inside multiline raw line before \n is preserved verbatim.
	{
		f, b, r := lex_helper(t, "\\\\a\rb\n")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		testing.expect(t, !diag.bag_has_errors(&b), "bare CR inside multiline line is raw")
		expect_tokens(t, &f, &r, {{.Multiline_String_Line, "\\\\a\rb"}})
	}

	// Trailing bare \r at EOF is preserved verbatim (only CRLF strips \r).
	{
		f, b, r := lex_helper(t, "\\\\a\r")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		testing.expect(t, !diag.bag_has_errors(&b), "trailing CR at EOF in multiline line is raw")
		expect_tokens(t, &f, &r, {{.Multiline_String_Line, "\\\\a\r"}})
	}

	// Bare \r between two multiline lines after CRLF breaks adjacency.
	{
		f, b, r := lex_helper(t, "\\\\a\r\n\r\\\\b")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		testing.expect(t, !diag.bag_has_errors(&b), "bare CR whitespace must lex cleanly")
		expect_tokens(
			t,
			&f,
			&r,
			{{.Multiline_String_Line, `\\a`}, {.Multiline_String_Line, `\\b`}},
		)
		testing.expect(
			t,
			!multiline_lines_adjacent(&f, token_span(&f, r.tokens[0]), r.tokens[1].start),
			"bare CR between multiline lines must break adjacency",
		)
	}

	// `//!` at EOF.
	{
		f, b, r := lex_helper(t, "//!")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		testing.expect(t, !diag.bag_has_errors(&b), "module doc comment at EOF must succeed")
		expect_tokens(t, &f, &r, {{.Module_Doc_Comment, "//!"}})
	}

	// `///\r\n` strips CRLF `\r`.
	{
		f, b, r := lex_helper(t, "///\r\n")
		defer source.source_destroy(&f)
		defer diag.bag_destroy(&b)
		defer lex_result_destroy(&r)

		testing.expect(t, !diag.bag_has_errors(&b), "empty doc comment with CRLF must succeed")
		expect_tokens(t, &f, &r, {{.Doc_Comment, "///"}})
	}
}

@(private = "file")
Fail_After_Allocator :: struct {
	backing:   mem.Allocator,
	remaining: int,
}

@(private = "file")
fail_after_allocator_proc :: proc(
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
	state := (^Fail_After_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if state.remaining <= 0 {
			return nil, .Out_Of_Memory
		}
		state.remaining -= 1
	case .Free, .Free_All, .Query_Features, .Query_Info:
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
test_oom_rollback_zero_leaks :: proc(t: ^testing.T) {
	// Source exercising initial token allocation, SOA token growth past initial_cap,
	// trivia growth, and diagnostic allocations.
	src := "a+b+c+d+e+f+g+h+i+j+k+l+m+n+o+p+q+r+s+t // c1\n// c2\n// c3\n// c4\n// c5\n$ 01 \"\\q\""
	file, src_err := source.source_init(source.File_Id(0), "oom.norn", transmute([]u8)src)
	testing.expect_value(t, src_err, source.Source_Error.None)
	defer source.source_destroy(&file)

	state := Fail_After_Allocator {
		backing = context.allocator,
	}
	fail_alloc := mem.Allocator {
		procedure = fail_after_allocator_proc,
		data      = &state,
	}

	// Exhaustively fail at every allocation count from 0 until lex succeeds.
	oom_hits := 0
	succeeded := false
	for limit in 0 ..< 256 {
		state.remaining = limit
		bag: diag.Bag
		diag.bag_init(&bag, fail_alloc)

		res, err := lex(&file, &bag, fail_alloc)
		if err == nil {
			succeeded = true
			testing.expect(t, len(res.tokens) > 1, "successful lex must produce tokens")
			testing.expect_value(t, res.tokens[len(res.tokens) - 1].kind, Token_Kind.Eof)
			lex_result_destroy(&res)
			diag.bag_destroy(&bag)
			break
		}

		oom_hits += 1
		testing.expect_value(t, err, runtime.Allocator_Error.Out_Of_Memory)
		testing.expect_value(t, len(res.tokens), 0)
		testing.expect_value(t, len(res.trivia), 0)
		lex_result_destroy(&res)
		diag.bag_destroy(&bag)
	}
	testing.expect(t, oom_hits >= 3, "must observe multiple distinct OOM rollback points")
	testing.expect(
		t,
		succeeded,
		"lex must eventually succeed once allocation budget is sufficient",
	)

	// OOM during diag.bag_error while lex itself uses a healthy allocator must still
	// roll back partial token/trivia buffers and return Out_Of_Memory.
	{
		state.remaining = 0
		bag: diag.Bag
		diag.bag_init(&bag, fail_alloc)
		defer diag.bag_destroy(&bag)

		res, err := lex(&file, &bag)
		defer lex_result_destroy(&res)

		testing.expect_value(t, err, runtime.Allocator_Error.Out_Of_Memory)
		testing.expect_value(t, len(res.tokens), 0)
		testing.expect_value(t, len(res.trivia), 0)
	}

	// OOM on lex(nil, nil) must return Out_Of_Memory with zero leaks.
	{
		state.remaining = 0
		res, err := lex(nil, nil, fail_alloc)
		defer lex_result_destroy(&res)

		testing.expect_value(t, err, runtime.Allocator_Error.Out_Of_Memory)
		testing.expect_value(t, len(res.tokens), 0)
	}
}

@(test)
test_adversarial_64k_single_line_dollar_stress :: proc(t: ^testing.T) {
	COUNT :: 64 * 1024
	raw := make([]u8, COUNT)
	defer delete(raw)
	mem.set(raw_data(raw), '$', COUNT)

	file, src_err := source.source_init(source.File_Id(0), "dollars.norn", raw)
	testing.expect_value(t, src_err, source.Source_Error.None)
	defer source.source_destroy(&file)

	bag: diag.Bag
	diag.bag_init(&bag)
	defer diag.bag_destroy(&bag)

	res, lex_err := lex(&file, &bag)
	defer lex_result_destroy(&res)

	testing.expect_value(t, lex_err, runtime.Allocator_Error.None)
	testing.expect_value(t, len(res.tokens), COUNT + 1)
	testing.expect_value(t, len(res.trivia), 0)
	testing.expect(t, diag.bag_has_errors(&bag), "64 KiB `$` input must record errors")
	testing.expect(t, diag.bag_count(&bag) > 0, "64 KiB `$` input must emit diagnostics")

	if len(res.tokens) == COUNT + 1 {
		testing.expect_value(t, res.tokens[0].kind, Token_Kind.Invalid)
		testing.expect_value(t, token_span(&file, res.tokens[0]), source.Span{start = 0, end = 1})
		testing.expect_value(t, res.tokens[COUNT / 2].kind, Token_Kind.Invalid)
		testing.expect_value(
			t,
			token_span(&file, res.tokens[COUNT / 2]),
			source.Span{start = COUNT / 2, end = COUNT / 2 + 1},
		)
		testing.expect_value(t, res.tokens[COUNT - 1].kind, Token_Kind.Invalid)
		testing.expect_value(
			t,
			token_span(&file, res.tokens[COUNT - 1]),
			source.Span{start = COUNT - 1, end = COUNT},
		)
		testing.expect_value(t, res.tokens[COUNT].kind, Token_Kind.Eof)
		testing.expect_value(t, res.tokens[COUNT].start, u32(COUNT))
	}
}
