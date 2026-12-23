package cli

import "core:bufio"
import "core:fmt"
import "core:io"
import "core:os"
import "core:strings"
import "norn:diag"
import "norn:lexer"
import "norn:source"

VERSION :: "0.1.0-dev"
IO_BUF_SIZE :: 16 * 1024

main :: proc() {
	out_buf: [IO_BUF_SIZE]u8
	err_buf: [IO_BUF_SIZE]u8

	out_bw: bufio.Writer
	err_bw: bufio.Writer
	bufio.writer_init_with_buf(&out_bw, io.to_writer(os.to_stream(os.stdout)), out_buf[:])
	bufio.writer_init_with_buf(&err_bw, io.to_writer(os.to_stream(os.stderr)), err_buf[:])

	exit_code := run_cli(
		os.args[1:],
		bufio.writer_to_writer(&out_bw),
		bufio.writer_to_writer(&err_bw),
	)

	out_flush_err := bufio.writer_flush(&out_bw)
	err_flush_err := bufio.writer_flush(&err_bw)
	if exit_code == 0 && (out_flush_err != .None || err_flush_err != .None) {
		exit_code = 1
	}

	if exit_code != 0 {
		os.exit(exit_code)
	}
}

run_cli :: proc(args: []string, out_w: io.Writer, err_w: io.Writer) -> int {
	if len(args) == 0 {
		print_help(out_w)
		return 0
	}

	switch args[0] {
	case "help", "-h", "--help":
		print_help(out_w)
		return 0
	case "version", "--version":
		fmt.wprintf(out_w, "norn %s\n", VERSION)
		return 0
	case "lex":
		return cmd_lex(args[1:], out_w, err_w)
	case:
		fmt.wprintf(err_w, "error: unknown command %q\n\n", args[0])
		print_help(err_w)
		return 1
	}
}

print_help :: proc(w: io.Writer) {
	fmt.wprintln(w, "Usage: norn <command> [options]")
	fmt.wprintln(w, "")
	fmt.wprintln(w, "Commands:")
	fmt.wprintln(w, "  lex [--format=json] [--] <file>  Tokenize a NORN source file")
	fmt.wprintln(w, "  version                          Show compiler version")
	fmt.wprintln(w, "  help                             Show this help message")
}

cmd_lex :: proc(args: []string, out_w: io.Writer, err_w: io.Writer) -> int {
	json_mode := false
	options_done := false
	file_path := ""

	for arg in args {
		if !options_done {
			switch {
			case arg == "--":
				options_done = true
				continue
			case arg == "--format=json":
				json_mode = true
				continue
			case strings.has_prefix(arg, "-"):
				fmt.wprintf(err_w, "error: unknown option %q\n", arg)
				return 1
			}
		}

		if len(file_path) == 0 {
			file_path = arg
		} else {
			fmt.wprintf(err_w, "error: unexpected extra argument %q\n", arg)
			return 1
		}
	}

	if len(file_path) == 0 {
		fmt.wprintln(err_w, "error: missing input file path")
		return 1
	}

	info, stat_err := os.stat(file_path, context.allocator)
	if stat_err != nil {
		fmt.wprintf(err_w, "error: failed reading %s: %s\n", file_path, os.error_string(stat_err))
		return 1
	}
	defer os.file_info_delete(info, context.allocator)

	if info.type != .Regular {
		return emit_load_error(
			file_path,
			"input path must be a regular file",
			json_mode,
			out_w,
			err_w,
		)
	}
	if info.size > i64(source.MAX_FILE_SIZE) {
		return emit_load_error(
			file_path,
			source_error_message(.Too_Large),
			json_mode,
			out_w,
			err_w,
		)
	}

	raw_bytes, read_err := os.read_entire_file(file_path, context.allocator)
	if read_err != nil {
		fmt.wprintf(err_w, "error: failed reading %s: %s\n", file_path, os.error_string(read_err))
		return 1
	}

	sf, src_err := source.source_init(source.File_Id(0), file_path, raw_bytes)
	delete(raw_bytes)
	if src_err != .None {
		return emit_load_error(file_path, source_error_message(src_err), json_mode, out_w, err_w)
	}
	defer source.source_destroy(&sf)

	return lex_source(&sf, json_mode, out_w, err_w)
}

lex_bytes :: proc(
	file_path: string,
	raw_bytes: []u8,
	json_mode: bool,
	out_w: io.Writer,
	err_w: io.Writer,
) -> int {
	sf, src_err := source.source_init(source.File_Id(0), file_path, raw_bytes)
	if src_err != .None {
		return emit_load_error(file_path, source_error_message(src_err), json_mode, out_w, err_w)
	}
	defer source.source_destroy(&sf)

	return lex_source(&sf, json_mode, out_w, err_w)
}

lex_source :: proc(
	sf: ^source.Source_File,
	json_mode: bool,
	out_w: io.Writer,
	err_w: io.Writer,
) -> int {
	bag: diag.Bag
	diag.bag_init(&bag)
	defer diag.bag_destroy(&bag)

	lex_res, lex_err := lexer.lex(sf, &bag)
	if lex_err != nil {
		return emit_load_error(
			sf.path,
			"out of memory while lexing source file",
			json_mode,
			out_w,
			err_w,
		)
	}
	defer lexer.lex_result_destroy(&lex_res)

	diag.bag_sort_deterministic(&bag)

	if json_mode {
		files := [1]^source.Source_File{sf}
		if render_err := diag.render_json(out_w, bag.diagnostics[:], files[:]);
		   render_err != .None {
			return 1
		}
		if diag.bag_has_errors(&bag) {
			return 1
		}
		return 0
	}

	for i in 0 ..< len(lex_res.tokens) {
		tok := lex_res.tokens[i]
		sp := lexer.token_span(sf, tok)
		lc := source.line_col(sf, sp.start)
		fmt.wprintf(
			out_w,
			"%d:%d\t%s\t%q\n",
			lc.line,
			lc.col,
			lexer.token_kind_name(tok.kind),
			source.span_slice(sf, sp),
		)
	}

	if diag.bag_has_errors(&bag) {
		for d in bag.diagnostics {
			if render_err := diag.render_human(err_w, d, sf); render_err != .None {
				return 1
			}
		}
		if bag.truncated_count > 0 {
			fmt.wprintf(err_w, "note: %d additional diagnostic(s) omitted\n", bag.truncated_count)
		}
		return 1
	}

	return 0
}

emit_load_error :: proc(
	file_path: string,
	msg: string,
	json_mode: bool,
	out_w: io.Writer,
	err_w: io.Writer,
) -> int {
	if json_mode {
		stub := source.Source_File {
			id   = source.File_Id(0),
			path = file_path,
		}
		files := [1]^source.Source_File{&stub}
		d := diag.Diagnostic {
			code     = "E0000",
			severity = .Error,
			file_id  = stub.id,
			span     = {0, 0},
			message  = msg,
		}
		diags := [1]diag.Diagnostic{d}
		_ = diag.render_json(out_w, diags[:], files[:])
		return 1
	}

	fmt.wprintf(err_w, "%s: error[E0000]: %s\n", file_path, msg)
	return 1
}

source_error_message :: proc(err: source.Source_Error) -> string {
	switch err {
	case .None:
		return ""
	case .Too_Large:
		return "source file exceeds maximum supported size (2 GiB - 1)"
	case .Utf8_Bom:
		return "UTF-8 BOM is not allowed in NORN source files"
	case .Invalid_Utf8:
		return "source file is not valid UTF-8"
	case .Allocator_Error:
		return "out of memory while loading source file"
	}
	return "unknown source error"
}
