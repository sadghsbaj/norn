package lexer

import "norn:source"

Token_Id :: distinct u32
NO_TOKEN :: Token_Id(max(u32))

// All 102 NORN v1 token kinds (see specs/language/grammar.md §2).
// Ordered in contiguous ranges for fast O(1) classification.
Token_Kind :: enum u8 {
	// Special & literals (11)
	Invalid,
	Eof,
	Ident,
	Underscore,
	Int_Lit,
	Big_Int_Lit,
	Float_Lit,
	String_Lit,
	Multiline_String_Line,
	Doc_Comment,
	Module_Doc_Comment,

	// Punctuators & operators — delimiters (15)
	L_Paren,
	R_Paren,
	L_Brace,
	R_Brace,
	L_Bracket,
	R_Bracket,
	Comma,
	Semicolon,
	Colon,
	Colon_Colon,
	Dot,
	Question_Dot,
	Dot_Dot,
	Dot_Dot_Dot,
	At,

	// Punctuators & operators — ranges & arrows (4)
	Dot_Dot_Lt,
	Dot_Dot_Eq,
	Arrow,
	Fat_Arrow,

	// Punctuators & operators — assignment (12)
	Assign,
	Plus_Assign,
	Minus_Assign,
	Star_Assign,
	Slash_Assign,
	Percent_Assign,
	Amp_Assign,
	Pipe_Assign,
	Caret_Assign,
	Shl_Assign,
	Shr_Assign,
	Ushr_Assign,

	// Punctuators & operators — logical & nullish (5)
	Amp_Amp,
	Pipe_Pipe,
	Bang,
	Question_Question,
	Question,

	// Punctuators & operators — comparison (6)
	Eq_Eq,
	Bang_Eq,
	Lt,
	Lt_Eq,
	Gt,
	Gt_Eq,

	// Punctuators & operators — arithmetic & bitwise (12)
	Plus,
	Minus,
	Star,
	Slash,
	Percent,
	Amp,
	Pipe,
	Caret,
	Tilde,
	Shl,
	Shr,
	Ushr,

	// Active keywords — declarations & modules (15)
	Kw_Pub,
	Kw_Opaque,
	Kw_Distinct,
	Kw_Fn,
	Kw_Async,
	Kw_Let,
	Kw_Mut,
	Kw_Const,
	Kw_Struct,
	Kw_Enum,
	Kw_Type,
	Kw_Extern,
	Kw_Import,
	Kw_As,
	Kw_Throws,

	// Active keywords — control flow (14)
	Kw_If,
	Kw_Else,
	Kw_Match,
	Kw_Guard,
	Kw_For,
	Kw_In,
	Kw_While,
	Kw_Loop,
	Kw_Break,
	Kw_Continue,
	Kw_Return,
	Kw_Defer,
	Kw_Await,
	Kw_Try,

	// Active keywords — values & receiver (5)
	Kw_True,
	Kw_False,
	Kw_None,
	Kw_Some,
	Kw_Self,

	// Reserved keywords for v1.1 forward compatibility (3)
	Kw_Trait,
	Kw_Impl,
	Kw_Where,
}

#assert(len(Token_Kind) == 102)
#assert(size_of(Token_Kind) == 1)

// Compact 5-byte logical token stored in #soa[dynamic]Token.
// Token end offsets are computed lazily via token_span.
Token :: struct {
	kind:  Token_Kind,
	start: u32,
}

Trivia_Kind :: enum u8 {
	Line_Comment,
}

Trivia_Span :: struct {
	kind: Trivia_Kind,
	span: source.Span,
}

// Resolves an identifier lexeme to its active or reserved keyword Token_Kind,
// or .Ident if it is not a keyword. Zero allocations via length bucketing.
lookup_keyword :: proc(lexeme: string) -> Token_Kind {
	switch len(lexeme) {
	case 2:
		switch lexeme {
		case "as":
			return .Kw_As
		case "fn":
			return .Kw_Fn
		case "if":
			return .Kw_If
		case "in":
			return .Kw_In
		}
	case 3:
		switch lexeme {
		case "for":
			return .Kw_For
		case "let":
			return .Kw_Let
		case "mut":
			return .Kw_Mut
		case "pub":
			return .Kw_Pub
		case "try":
			return .Kw_Try
		}
	case 4:
		switch lexeme {
		case "else":
			return .Kw_Else
		case "enum":
			return .Kw_Enum
		case "impl":
			return .Kw_Impl
		case "loop":
			return .Kw_Loop
		case "none":
			return .Kw_None
		case "self":
			return .Kw_Self
		case "some":
			return .Kw_Some
		case "true":
			return .Kw_True
		case "type":
			return .Kw_Type
		}
	case 5:
		switch lexeme {
		case "async":
			return .Kw_Async
		case "await":
			return .Kw_Await
		case "break":
			return .Kw_Break
		case "const":
			return .Kw_Const
		case "defer":
			return .Kw_Defer
		case "false":
			return .Kw_False
		case "guard":
			return .Kw_Guard
		case "match":
			return .Kw_Match
		case "trait":
			return .Kw_Trait
		case "where":
			return .Kw_Where
		case "while":
			return .Kw_While
		}
	case 6:
		switch lexeme {
		case "extern":
			return .Kw_Extern
		case "import":
			return .Kw_Import
		case "opaque":
			return .Kw_Opaque
		case "return":
			return .Kw_Return
		case "struct":
			return .Kw_Struct
		case "throws":
			return .Kw_Throws
		}
	case 8:
		switch lexeme {
		case "continue":
			return .Kw_Continue
		case "distinct":
			return .Kw_Distinct
		}
	}
	return .Ident
}

// Returns true for all active and v1.1 reserved keywords.
is_keyword :: proc(kind: Token_Kind) -> bool {
	return kind >= .Kw_Pub && kind <= .Kw_Where
}

// Returns true for keywords reserved for v1.1 forward compatibility (trait, impl, where).
is_reserved_keyword :: proc(kind: Token_Kind) -> bool {
	return kind >= .Kw_Trait && kind <= .Kw_Where
}

@(rodata)
@(private = "file")
TOKEN_KIND_NAMES := [Token_Kind]string {
	.Invalid               = "invalid",
	.Eof                   = "eof",
	.Ident                 = "ident",
	.Underscore            = "_",
	.Int_Lit               = "int",
	.Big_Int_Lit           = "bigint",
	.Float_Lit             = "float",
	.String_Lit            = "string",
	.Multiline_String_Line = "multiline_string_line",
	.Doc_Comment           = "doc_comment",
	.Module_Doc_Comment    = "module_doc_comment",
	.L_Paren               = "(",
	.R_Paren               = ")",
	.L_Brace               = "{",
	.R_Brace               = "}",
	.L_Bracket             = "[",
	.R_Bracket             = "]",
	.Comma                 = ",",
	.Semicolon             = ";",
	.Colon                 = ":",
	.Colon_Colon           = "::",
	.Dot                   = ".",
	.Question_Dot          = "?.",
	.Dot_Dot               = "..",
	.Dot_Dot_Dot           = "...",
	.At                    = "@",
	.Dot_Dot_Lt            = "..<",
	.Dot_Dot_Eq            = "..=",
	.Arrow                 = "->",
	.Fat_Arrow             = "=>",
	.Assign                = "=",
	.Plus_Assign           = "+=",
	.Minus_Assign          = "-=",
	.Star_Assign           = "*=",
	.Slash_Assign          = "/=",
	.Percent_Assign        = "%=",
	.Amp_Assign            = "&=",
	.Pipe_Assign           = "|=",
	.Caret_Assign          = "^=",
	.Shl_Assign            = "<<=",
	.Shr_Assign            = ">>=",
	.Ushr_Assign           = ">>>=",
	.Amp_Amp               = "&&",
	.Pipe_Pipe             = "||",
	.Bang                  = "!",
	.Question_Question     = "??",
	.Question              = "?",
	.Eq_Eq                 = "==",
	.Bang_Eq               = "!=",
	.Lt                    = "<",
	.Lt_Eq                 = "<=",
	.Gt                    = ">",
	.Gt_Eq                 = ">=",
	.Plus                  = "+",
	.Minus                 = "-",
	.Star                  = "*",
	.Slash                 = "/",
	.Percent               = "%",
	.Amp                   = "&",
	.Pipe                  = "|",
	.Caret                 = "^",
	.Tilde                 = "~",
	.Shl                   = "<<",
	.Shr                   = ">>",
	.Ushr                  = ">>>",
	.Kw_Pub                = "pub",
	.Kw_Opaque             = "opaque",
	.Kw_Distinct           = "distinct",
	.Kw_Fn                 = "fn",
	.Kw_Async              = "async",
	.Kw_Let                = "let",
	.Kw_Mut                = "mut",
	.Kw_Const              = "const",
	.Kw_Struct             = "struct",
	.Kw_Enum               = "enum",
	.Kw_Type               = "type",
	.Kw_Extern             = "extern",
	.Kw_Import             = "import",
	.Kw_As                 = "as",
	.Kw_Throws             = "throws",
	.Kw_If                 = "if",
	.Kw_Else               = "else",
	.Kw_Match              = "match",
	.Kw_Guard              = "guard",
	.Kw_For                = "for",
	.Kw_In                 = "in",
	.Kw_While              = "while",
	.Kw_Loop               = "loop",
	.Kw_Break              = "break",
	.Kw_Continue           = "continue",
	.Kw_Return             = "return",
	.Kw_Defer              = "defer",
	.Kw_Await              = "await",
	.Kw_Try                = "try",
	.Kw_True               = "true",
	.Kw_False              = "false",
	.Kw_None               = "none",
	.Kw_Some               = "some",
	.Kw_Self               = "self",
	.Kw_Trait              = "trait",
	.Kw_Impl               = "impl",
	.Kw_Where              = "where",
}

// Returns a human-readable display name for kind.
token_kind_name :: proc(kind: Token_Kind) -> string {
	if int(kind) < len(TOKEN_KIND_NAMES) {
		return TOKEN_KIND_NAMES[kind]
	}
	return "<unknown>"
}
