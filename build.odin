package build

import "core:fmt"
import "core:os"
import "core:strings"

SRC_DIR :: "src"
TOOLS_DIR :: "tools"
FETCH_REFS_TOOL :: "tools/fetch_refs.odin"
OUT_DIR :: "out"
FMT_CONFIG :: "odinfmt.json"

when ODIN_OS == .Windows {
	BIN_PATH :: "out/norn.exe"
} else {
	BIN_PATH :: "out/norn"
}

STRICT_FLAGS :: [?]string {
	"-vet",
	"-vet-using-param",
	"-vet-tabs",
	"-vet-nil-deref",
	"-vet-uninitialized",
	"-vet-atomic-access",
	"-strict-style",
	"-disallow-do",
	"-warnings-as-errors",
	"-sandbox-root:.",
}

main :: proc() {
	exit_code := run_cli(os.args[1:])
	if exit_code != 0 {
		os.exit(exit_code)
	}
}

run_cli :: proc(args: []string) -> int {
	if len(args) == 0 {
		print_help()
		return 0
	}

	switch args[0] {
	case "help", "-h", "--help":
		print_help()
		return 0
	case "fmt":
		return cmd_fmt()
	case "fmt-check":
		return cmd_fmt_check()
	case "check":
		return cmd_check()
	case "test":
		return cmd_test()
	case "refs":
		return cmd_refs(args[1:])
	case "build":
		return cmd_build(release = false)
	case "release":
		return cmd_build(release = true)
	case "ci":
		return cmd_ci()
	case "clean":
		return cmd_clean()
	case:
		fmt.eprintf("error: unknown command %q\n\n", args[0])
		print_help()
		return 1
	}
}

print_help :: proc() {
	fmt.println("Usage: odin run build.odin -file -- <command>")
	fmt.println("")
	fmt.println("Commands:")
	fmt.println("  fmt        Format Odin source files with odinfmt")
	fmt.println("  fmt-check  Verify formatting without modifying files")
	fmt.println("  check      Run strict type and vet checks")
	fmt.println("  test       Run Odin tests with strict checks and sanitizer")
	fmt.println("  refs       Sync external reference repositories into refs/")
	fmt.println("  build      Build debug compiler binary into out/")
	fmt.println("  release    Build optimized compiler binary into out/")
	fmt.println("  ci         Run fmt-check, check, and test")
	fmt.println("  clean      Remove build artifacts")
	fmt.println("  help       Show this help message")
}

cmd_fmt :: proc() -> int {
	if code := run_cmd({"odinfmt", "-config:" + FMT_CONFIG, "-w", "build.odin"}); code != 0 {
		return code
	}

	if has_odin_files(SRC_DIR) {
		if code := run_cmd({"odinfmt", "-config:" + FMT_CONFIG, "-w", SRC_DIR}); code != 0 {
			return code
		}
	} else {
		fmt.println("note: no .odin files in src/ yet; skipped formatting src/")
	}

	if has_odin_files(TOOLS_DIR) {
		if code := run_cmd({"odinfmt", "-config:" + FMT_CONFIG, "-w", TOOLS_DIR}); code != 0 {
			return code
		}
	}

	return 0
}

cmd_fmt_check :: proc() -> int {
	files := make([dynamic]string)
	defer {
		for file in files {
			delete(file)
		}
		delete(files)
	}

	append(&files, strings.clone("build.odin"))
	if has_odin_files(SRC_DIR) {
		if !collect_odin_files(SRC_DIR, &files) {
			return 1
		}
	}
	if has_odin_files(TOOLS_DIR) {
		if !collect_odin_files(TOOLS_DIR, &files) {
			return 1
		}
	}

	unformatted := 0
	for file in files {
		ok, matches := check_file_formatted(file)
		if !ok {
			return 1
		}
		if !matches {
			fmt.eprintf("unformatted: %s\n", file)
			unformatted += 1
		}
	}

	if unformatted > 0 {
		fmt.eprintf(
			"error: %d file(s) need formatting (run: odin run build.odin -file -- fmt)\n",
			unformatted,
		)
		return 1
	}

	return 0
}

cmd_check :: proc() -> int {
	if code := run_odin_strict("check", {"build.odin", "-file"}); code != 0 {
		return code
	}

	if code := run_odin_strict("check", {FETCH_REFS_TOOL, "-file"}); code != 0 {
		return code
	}

	if has_odin_files(SRC_DIR) {
		return run_odin_strict("check", {SRC_DIR})
	}

	fmt.println("note: no .odin files in src/ yet; skipped checking src/")
	return 0
}

cmd_test :: proc() -> int {
	if code := run_odin_test({FETCH_REFS_TOOL, "-file"}); code != 0 {
		return code
	}

	if !has_odin_files(SRC_DIR) {
		fmt.println("note: no .odin files in src/ yet; skipped compiler tests")
		return 0
	}

	return run_odin_test({SRC_DIR, "-all-packages"})
}

cmd_refs :: proc(extra_args: []string) -> int {
	tmp_dir, out_bin, tmp_ok := make_temp_binary_path("norn-fetch-refs")
	if !tmp_ok {
		return 1
	}
	defer {
		_ = os.remove_all(tmp_dir)
		delete(tmp_dir)
		delete(out_bin)
	}

	out_flag := strings.concatenate({"-out:", out_bin})
	defer delete(out_flag)

	cmd := make([dynamic]string, 0, 6 + len(STRICT_FLAGS) + len(extra_args))
	defer delete(cmd)

	append(&cmd, "odin", "run", FETCH_REFS_TOOL, "-file", out_flag)
	for flag in STRICT_FLAGS {
		append(&cmd, flag)
	}
	if len(extra_args) > 0 {
		append(&cmd, "--")
		append(&cmd, ..extra_args)
	}

	return run_cmd(cmd[:])
}

cmd_build :: proc(release: bool) -> int {
	if !has_odin_files(SRC_DIR) {
		fmt.eprintln("error: no .odin files in src/ yet; nothing to build")
		return 1
	}

	if !os.is_directory(OUT_DIR) {
		if err := os.make_directory_all(OUT_DIR); err != nil && err != .Exist {
			fmt.eprintf("error: failed to create %s/: %s\n", OUT_DIR, os.error_string(err))
			return 1
		}
	}

	if release {
		// Keep bounds checks enabled in release builds per safety policy.
		return run_odin_strict("build", {SRC_DIR, "-o:speed", "-out:" + BIN_PATH})
	}

	return run_odin_strict("build", {SRC_DIR, "-debug", "-out:" + BIN_PATH})
}

cmd_ci :: proc() -> int {
	if code := cmd_fmt_check(); code != 0 {
		return code
	}
	if code := cmd_check(); code != 0 {
		return code
	}
	return cmd_test()
}

cmd_clean :: proc() -> int {
	if !os.exists(OUT_DIR) {
		return 0
	}

	if err := os.remove_all(OUT_DIR); err != nil {
		fmt.eprintf("error: failed to remove %s/: %s\n", OUT_DIR, os.error_string(err))
		return 1
	}

	fmt.printf("removed %s/\n", OUT_DIR)
	return 0
}

has_odin_files :: proc(root: string) -> bool {
	if !os.is_directory(root) {
		return false
	}

	w := os.walker_create(root)
	defer os.walker_destroy(&w)

	for info in os.walker_walk(&w) {
		if info.type == .Regular && strings.has_suffix(info.fullpath, ".odin") {
			return true
		}
	}

	return false
}

run_odin_test :: proc(target_args: []string) -> int {
	tmp_dir, out_bin, tmp_ok := make_temp_binary_path("norn-test")
	if !tmp_ok {
		return 1
	}
	defer {
		_ = os.remove_all(tmp_dir)
		delete(tmp_dir)
		delete(out_bin)
	}

	out_flag := strings.concatenate({"-out:", out_bin})
	defer delete(out_flag)

	args := make([dynamic]string, 0, len(target_args) + 3)
	defer delete(args)

	append(&args, ..target_args)
	append(&args, out_flag)
	append(&args, "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true")
	when ODIN_OS == .Linux || ODIN_OS == .Darwin {
		append(&args, "-sanitize:address")
	}

	return run_odin_strict("test", args[:])
}

make_temp_binary_path :: proc(name: string) -> (tmp_dir: string, out_bin: string, ok: bool) {
	tmp_base, base_err := os.temp_directory(context.allocator)
	if base_err != nil {
		fmt.eprintf("error: failed to locate temp directory: %s\n", os.error_string(base_err))
		return "", "", false
	}
	defer delete(tmp_base)

	dir, dir_err := os.make_directory_temp(tmp_base, "norn-build-*", context.allocator)
	if dir_err != nil {
		fmt.eprintf("error: failed to create temp directory: %s\n", os.error_string(dir_err))
		return "", "", false
	}

	when ODIN_OS == .Windows {
		bin_name := strings.concatenate({name, ".exe"})
		defer delete(bin_name)
	} else {
		bin_name := name
	}

	bin_path, join_err := os.join_path({dir, bin_name}, context.allocator)
	if join_err != nil {
		_ = os.remove_all(dir)
		delete(dir)
		fmt.eprintln("error: failed to construct temp binary path")
		return "", "", false
	}

	return dir, bin_path, true
}

run_odin_strict :: proc(subcommand: string, extra_args: []string) -> int {
	cmd := make([dynamic]string, 0, 2 + len(extra_args) + len(STRICT_FLAGS))
	defer delete(cmd)

	append(&cmd, "odin", subcommand)
	append(&cmd, ..extra_args)
	for flag in STRICT_FLAGS {
		append(&cmd, flag)
	}

	return run_cmd(cmd[:])
}

run_cmd :: proc(command: []string) -> int {
	fmt.print("> ")
	for arg, i in command {
		if i > 0 {
			fmt.print(" ")
		}
		fmt.print(arg)
	}
	fmt.println("")

	proc_handle, start_err := os.process_start(
		{command = command, stdin = os.stdin, stdout = os.stdout, stderr = os.stderr},
	)
	if start_err != nil {
		fmt.eprintf("error: failed to start %s: %s\n", command[0], os.error_string(start_err))
		return 1
	}

	state, wait_err := os.process_wait(proc_handle)
	if wait_err != nil {
		fmt.eprintf("error: failed waiting for %s: %s\n", command[0], os.error_string(wait_err))
		return 1
	}

	if !state.exited {
		fmt.eprintf("error: %s terminated abnormally\n", command[0])
		return 1
	}

	return state.exit_code
}

collect_odin_files :: proc(root: string, files: ^[dynamic]string) -> bool {
	w := os.walker_create(root)
	defer os.walker_destroy(&w)

	for info in os.walker_walk(&w) {
		if info.type != .Regular {
			continue
		}
		if strings.has_suffix(info.fullpath, ".odin") {
			append(files, strings.clone(info.fullpath))
		}
	}

	if err_path, walk_err := os.walker_error(&w); walk_err != nil {
		fmt.eprintf("error: failed walking %s: %s\n", err_path, os.error_string(walk_err))
		return false
	}

	return true
}

check_file_formatted :: proc(path: string) -> (ok: bool, matches: bool) {
	actual, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		fmt.eprintf("error: failed reading %s: %s\n", path, os.error_string(read_err))
		return false, false
	}
	defer delete(actual)

	state, formatted, stderr_out, exec_err := os.process_exec(
		{command = {"odinfmt", "-config:" + FMT_CONFIG, path}},
		context.allocator,
	)
	defer delete(formatted)
	defer delete(stderr_out)

	if exec_err != nil {
		fmt.eprintf("error: failed running odinfmt on %s: %s\n", path, os.error_string(exec_err))
		return false, false
	}

	if !state.exited || state.exit_code != 0 {
		if len(stderr_out) > 0 {
			fmt.eprint(string(stderr_out))
		}
		fmt.eprintf("error: odinfmt failed on %s (exit %d)\n", path, state.exit_code)
		return false, false
	}

	return true, string(actual) == string(formatted)
}
