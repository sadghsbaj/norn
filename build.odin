package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

SRC_DIR :: "src"
CLI_DIR :: "src/cli"
COLLECTION_FLAG :: "-collection:norn=src"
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
	fmt.println("  ci         Run fmt-check, check, test, and build verification")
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
	defer destroy_string_list(&files)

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

	slice.sort(files[:])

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

	tool_files := make([dynamic]string)
	defer destroy_string_list(&tool_files)

	if !collect_direct_odin_files(TOOLS_DIR, &tool_files) {
		return 1
	}

	for tool in tool_files {
		if code := run_odin_strict("check", {tool, "-file"}); code != 0 {
			return code
		}
	}

	pkgs := make([dynamic]Package_Dir)
	defer destroy_package_dirs(&pkgs)

	if !collect_odin_packages(SRC_DIR, &pkgs) {
		return 1
	}

	if len(pkgs) == 0 {
		fmt.println("note: no .odin files in src/ yet; skipped checking src/")
		return 0
	}

	for pkg in pkgs {
		code: int
		if is_cli_dir(pkg.path) {
			code = run_odin_strict("check", {pkg.path, COLLECTION_FLAG})
		} else {
			code = run_odin_strict("check", {pkg.path, "-no-entry-point", COLLECTION_FLAG})
		}
		if code != 0 {
			return code
		}
	}

	return 0
}

cmd_test :: proc() -> int {
	tool_files := make([dynamic]string)
	defer destroy_string_list(&tool_files)

	if !collect_direct_odin_files(TOOLS_DIR, &tool_files) {
		return 1
	}

	for tool in tool_files {
		has_tests, read_ok := file_has_tests(tool)
		if !read_ok {
			return 1
		}
		if !has_tests {
			continue
		}
		if code := run_odin_test({tool, "-file"}); code != 0 {
			return code
		}
	}

	pkgs := make([dynamic]Package_Dir)
	defer destroy_package_dirs(&pkgs)

	if !collect_odin_packages(SRC_DIR, &pkgs) {
		return 1
	}

	if len(pkgs) == 0 {
		fmt.println("note: no .odin files in src/ yet; skipped compiler tests")
		return 0
	}

	ran_tests := 0
	for pkg in pkgs {
		if !pkg.has_tests {
			continue
		}
		if code := run_odin_test({pkg.path, COLLECTION_FLAG}); code != 0 {
			return code
		}
		ran_tests += 1
	}

	if ran_tests == 0 {
		fmt.println("note: no *_test.odin files in src/ yet; skipped compiler tests")
	}

	return 0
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
	if !has_direct_odin_files(CLI_DIR) {
		fmt.eprintf("error: no .odin files in %s/ yet; nothing to build\n", CLI_DIR)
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
		return run_odin_strict("build", {CLI_DIR, COLLECTION_FLAG, "-o:speed", "-out:" + BIN_PATH})
	}

	return run_odin_strict("build", {CLI_DIR, COLLECTION_FLAG, "-debug", "-out:" + BIN_PATH})
}

cmd_ci :: proc() -> int {
	if code := cmd_fmt_check(); code != 0 {
		return code
	}
	if code := cmd_check(); code != 0 {
		return code
	}
	if code := cmd_test(); code != 0 {
		return code
	}
	if has_direct_odin_files(CLI_DIR) {
		return verify_ci_build()
	}
	return 0
}

verify_ci_build :: proc() -> int {
	tmp_dir, out_bin, tmp_ok := make_temp_binary_path("norn-ci-build")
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

	return run_odin_strict("build", {CLI_DIR, COLLECTION_FLAG, "-debug", out_flag})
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

Package_Dir :: struct {
	path:      string,
	has_tests: bool,
}

destroy_string_list :: proc(items: ^[dynamic]string) {
	for item in items {
		delete(item)
	}
	delete(items^)
}

destroy_package_dirs :: proc(pkgs: ^[dynamic]Package_Dir) {
	for pkg in pkgs {
		delete(pkg.path)
	}
	delete(pkgs^)
}

is_cli_dir :: proc(dir: string) -> bool {
	when ODIN_OS == .Windows {
		return dir == CLI_DIR || dir == "src\\cli"
	} else {
		return dir == CLI_DIR
	}
}

collect_direct_odin_files :: proc(dir: string, files: ^[dynamic]string) -> bool {
	if !os.is_directory(dir) {
		return true
	}

	entries, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		fmt.eprintf("error: failed reading %s/: %s\n", dir, os.error_string(err))
		return false
	}
	defer os.file_info_slice_delete(entries, context.allocator)

	for entry in entries {
		if entry.type != .Regular || !strings.has_suffix(entry.name, ".odin") {
			continue
		}

		path, join_err := os.join_path({dir, entry.name}, context.allocator)
		if join_err != nil {
			fmt.eprintf("error: failed constructing path for %s/%s\n", dir, entry.name)
			return false
		}
		append(files, path)
	}

	slice.sort(files[:])
	return true
}

file_has_tests :: proc(path: string) -> (has_tests: bool, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintf("error: failed reading %s: %s\n", path, os.error_string(err))
		return false, false
	}
	defer delete(data)

	content := string(data)
	for line in strings.split_lines_iterator(&content) {
		trimmed := strings.trim_space(line)
		if strings.has_prefix(trimmed, "@(test)") ||
		   strings.has_prefix(trimmed, "@(test,") ||
		   strings.has_prefix(trimmed, "@(test ") {
			return true, true
		}
	}

	return false, true
}

has_direct_odin_files :: proc(dir: string) -> bool {
	if !os.is_directory(dir) {
		return false
	}

	entries, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		return false
	}
	defer os.file_info_slice_delete(entries, context.allocator)

	for entry in entries {
		if entry.type == .Regular && strings.has_suffix(entry.fullpath, ".odin") {
			return true
		}
	}

	return false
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

collect_odin_packages :: proc(root: string, pkgs: ^[dynamic]Package_Dir) -> bool {
	if !os.is_directory(root) {
		return true
	}

	cwd, cwd_err := os.get_working_directory(context.allocator)
	if cwd_err != nil {
		fmt.eprintf("error: failed to get working directory: %s\n", os.error_string(cwd_err))
		return false
	}
	defer delete(cwd)

	seen := make(map[string]int)
	defer delete(seen)

	w := os.walker_create(root)
	defer os.walker_destroy(&w)

	for info in os.walker_walk(&w) {
		if info.type != .Regular || !strings.has_suffix(info.fullpath, ".odin") {
			continue
		}

		is_test := strings.has_suffix(info.fullpath, "_test.odin")
		raw_dir := os.dir(info.fullpath)
		rel_dir, rel_ok := to_workspace_rel_path(cwd, raw_dir)
		if !rel_ok {
			return false
		}

		if idx, exists := seen[rel_dir]; exists {
			delete(rel_dir)
			if is_test {
				pkgs[idx].has_tests = true
			}
			continue
		}

		idx := len(pkgs)
		append(pkgs, Package_Dir{path = rel_dir, has_tests = is_test})
		seen[rel_dir] = idx
	}

	if err_path, walk_err := os.walker_error(&w); walk_err != nil {
		fmt.eprintf("error: failed walking %s: %s\n", err_path, os.error_string(walk_err))
		return false
	}

	slice.sort_by(pkgs[:], proc(a, b: Package_Dir) -> bool {
		return a.path < b.path
	})

	return true
}

to_workspace_rel_path :: proc(cwd: string, dir: string) -> (rel: string, ok: bool) {
	if os.is_absolute_path(dir) {
		path, err := os.get_relative_path(cwd, dir, context.allocator)
		if err != nil {
			fmt.eprintf(
				"error: failed resolving relative path for %s: %s\n",
				dir,
				os.error_string(err),
			)
			return "", false
		}
		return path, true
	}

	cleaned, clean_err := os.clean_path(dir, context.allocator)
	if clean_err != nil {
		fmt.eprintf("error: failed normalizing path %s\n", dir)
		return "", false
	}
	return cleaned, true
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
