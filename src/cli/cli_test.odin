package cli

import "core:encoding/json"
import "core:strings"
import "core:testing"

@(test)
test_cli_version_and_help :: proc(t: ^testing.T) {
	out_b := strings.builder_make()
	defer strings.builder_destroy(&out_b)
	err_b := strings.builder_make()
	defer strings.builder_destroy(&err_b)

	code := run_cli({"version"}, strings.to_writer(&out_b), strings.to_writer(&err_b))
	testing.expect_value(t, code, 0)
	testing.expect_value(t, strings.to_string(out_b), "norn 0.1.0-dev\n")
	testing.expect_value(t, strings.to_string(err_b), "")

	strings.builder_reset(&out_b)
	code_help := run_cli({"--help"}, strings.to_writer(&out_b), strings.to_writer(&err_b))
	testing.expect_value(t, code_help, 0)
	testing.expect(t, strings.contains(strings.to_string(out_b), "Usage: norn"))

	code_unknown := run_cli({"nope"}, strings.to_writer(&out_b), strings.to_writer(&err_b))
	testing.expect_value(t, code_unknown, 1)
	testing.expect(t, strings.contains(strings.to_string(err_b), "unknown command"))
}

@(test)
test_cli_lex_bytes_ok_and_json_errors :: proc(t: ^testing.T) {
	out_b := strings.builder_make()
	defer strings.builder_destroy(&out_b)
	err_b := strings.builder_make()
	defer strings.builder_destroy(&err_b)

	src := "pub fn add(a: i32, b: i32) -> i32 { return a + b; }\n"
	code := lex_bytes(
		"add.norn",
		transmute([]u8)src,
		false,
		strings.to_writer(&out_b),
		strings.to_writer(&err_b),
	)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(strings.to_string(out_b), "pub"))
	testing.expect_value(t, strings.to_string(err_b), "")

	strings.builder_reset(&out_b)
	strings.builder_reset(&err_b)

	bad_src := "let x = 01;\n"
	bad_code := lex_bytes(
		"bad.norn",
		transmute([]u8)bad_src,
		true,
		strings.to_writer(&out_b),
		strings.to_writer(&err_b),
	)
	testing.expect_value(t, bad_code, 1)

	parsed, json_err := json.parse_string(strings.to_string(out_b), .JSON)
	testing.expect_value(t, json_err, json.Error.None)
	defer json.destroy_value(parsed)
}

@(test)
test_cli_lex_bytes_rejects_bom_with_file_path_in_json :: proc(t: ^testing.T) {
	out_b := strings.builder_make()
	defer strings.builder_destroy(&out_b)
	err_b := strings.builder_make()
	defer strings.builder_destroy(&err_b)

	bom_bytes := [?]u8{0xEF, 0xBB, 0xBF, 'a'}
	code := lex_bytes(
		"bom.norn",
		bom_bytes[:],
		true,
		strings.to_writer(&out_b),
		strings.to_writer(&err_b),
	)
	testing.expect_value(t, code, 1)

	out_str := strings.to_string(out_b)
	testing.expect(t, strings.contains(out_str, "E0000"))
	testing.expect(t, strings.contains(out_str, "\"bom.norn\""))

	parsed, json_err := json.parse_string(out_str, .JSON)
	testing.expect_value(t, json_err, json.Error.None)
	defer json.destroy_value(parsed)
}

@(test)
test_cli_lex_dash_dash_separator :: proc(t: ^testing.T) {
	out_b := strings.builder_make()
	defer strings.builder_destroy(&out_b)
	err_b := strings.builder_make()
	defer strings.builder_destroy(&err_b)

	code := run_cli(
		{"lex", "--", "-missing-file.norn"},
		strings.to_writer(&out_b),
		strings.to_writer(&err_b),
	)
	testing.expect_value(t, code, 1)
	testing.expect(
		t,
		strings.contains(strings.to_string(err_b), "failed reading -missing-file.norn"),
	)
}
