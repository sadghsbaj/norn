package fetch_refs

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

MANIFEST_PATH :: "tools/refs.json"
REFS_ROOT :: "refs"
STAGING_ROOT :: "refs/.tmp"
STATE_FILE :: ".ref-state"
CLEANUP_VERSION :: 1

ALLOWED_CATEGORIES :: [?]string{"languages", "compilers"}

JUNK_DIRS :: [?]string {
	".git",
	".github",
	".vscode",
	".circleci",
	".gitlab",
	"node_modules",
	"__pycache__",
	"assets",
	"images",
	"img",
	"imgs",
	"media",
	"fonts",
	"static",
	"public",
	"videos",
	"icons",
	"screenshots",
	"locale",
	"locales",
	"i18n",
	"zh",
	"zh-CN",
	"zh-Hans",
	"ja",
	"ko",
}

JUNK_FILENAMES :: [?]string {
	".DS_Store",
	"Thumbs.db",
	"package-lock.json",
	"yarn.lock",
	"pnpm-lock.yaml",
	"Cargo.lock",
	"bun.lock",
	"bun.lockb",
}

JUNK_SUFFIXES :: [?]string {
	".min.js",
	".min.css",
	".map",
	".png",
	".jpg",
	".jpeg",
	".gif",
	".webp",
	".svg",
	".ico",
	".bmp",
	".tiff",
	".avif",
	".mp4",
	".webm",
	".mov",
	".mp3",
	".wav",
	".woff",
	".woff2",
	".ttf",
	".otf",
	".eot",
	".pdf",
	".zip",
	".tar",
	".gz",
	".bz2",
	".xz",
	".7z",
	".wasm",
	".exe",
	".dll",
	".so",
	".dylib",
	".a",
	".lib",
	".o",
	".obj",
	".pyc",
	".class",
	".jar",
}

Manifest :: struct {
	refs: []Ref_Entry,
}

Ref_Entry :: struct {
	name:         string,
	category:     string,
	url:          string,
	commit:       string,
	paths:        []string,
	exclude_dirs: []string,
	description:  string,
}

Ref_Status :: enum {
	Missing,
	Outdated,
	Synced,
}

Cli_Options :: struct {
	only:      [dynamic]string,
	force:     bool,
	list:      bool,
	show_help: bool,
}

main :: proc() {
	exit_code := run_cli(os.args[1:])
	if exit_code != 0 {
		os.exit(exit_code)
	}
}

run_cli :: proc(args: []string) -> int {
	opts, parse_ok := parse_cli(args)
	defer delete(opts.only)
	if !parse_ok {
		return 1
	}

	if opts.show_help {
		print_help()
		return 0
	}

	manifest, load_ok := load_manifest(MANIFEST_PATH)
	defer destroy_manifest(&manifest)
	if !load_ok {
		return 1
	}

	if err_msg, valid := validate_manifest(manifest); !valid {
		fmt.eprintf("error: invalid manifest %s: %s\n", MANIFEST_PATH, err_msg)
		return 1
	}

	selected, select_ok := select_entries(manifest, opts.only[:])
	defer delete(selected)
	if !select_ok {
		return 1
	}

	if opts.list {
		print_status_table(selected[:])
		return 0
	}

	return sync_entries(manifest, selected[:], opts.force, len(opts.only) == 0)
}

print_help :: proc() {
	fmt.println("Usage: odin run tools/fetch_refs.odin -file -- [options]")
	fmt.println("   or: odin run build.odin -file -- refs [options]")
	fmt.println("")
	fmt.println("Options:")
	fmt.println(
		"  --only <name>[,<name>...]  Sync or list only the named reference(s) (repeatable)",
	)
	fmt.println("  --force                    Re-fetch and re-clean even when already synced")
	fmt.println("  --list                     Show manifest entries and their local sync status")
	fmt.println("  -h, --help                 Show this help message")
}

parse_cli :: proc(args: []string) -> (opts: Cli_Options, ok: bool) {
	i := 0
	for i < len(args) {
		arg := args[i]
		switch {
		case arg == "-h" || arg == "--help":
			opts.show_help = true
			i += 1
		case arg == "--force":
			opts.force = true
			i += 1
		case arg == "--list":
			opts.list = true
			i += 1
		case arg == "--only":
			if i + 1 >= len(args) || strings.has_prefix(args[i + 1], "-") {
				fmt.eprintln("error: --only requires at least one reference name")
				return opts, false
			}
			i += 1
			for i < len(args) && !strings.has_prefix(args[i], "-") {
				if !append_only_names(&opts.only, args[i]) {
					return opts, false
				}
				i += 1
			}
		case strings.has_prefix(arg, "--only="):
			raw := arg[len("--only="):]
			if !append_only_names(&opts.only, raw) {
				return opts, false
			}
			i += 1
		case:
			fmt.eprintf("error: unknown argument %q\n\n", arg)
			print_help()
			return opts, false
		}
	}

	return opts, true
}

append_only_names :: proc(dst: ^[dynamic]string, raw: string) -> bool {
	if len(raw) == 0 {
		fmt.eprintln("error: empty reference name in --only")
		return false
	}

	rest := raw
	added := 0
	for part in strings.split_iterator(&rest, ",") {
		if len(part) == 0 {
			fmt.eprintf("error: empty reference name in --only value %q\n", raw)
			return false
		}
		if !slice.contains(dst[:], part) {
			append(dst, part)
		}
		added += 1
	}

	return added > 0
}

load_manifest :: proc(path: string) -> (manifest: Manifest, ok: bool) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		fmt.eprintf("error: failed to read %s: %s\n", path, os.error_string(read_err))
		return manifest, false
	}
	defer delete(data)

	return load_manifest_bytes(data, path)
}

load_manifest_bytes :: proc(data: []byte, source_name: string) -> (manifest: Manifest, ok: bool) {
	unmarshal_err := json.unmarshal(
		data,
		&manifest,
		.JSON,
		context.allocator,
		{.Disallow_Unknown_Fields},
	)
	if unmarshal_err != nil {
		switch e in unmarshal_err {
		case json.Unsupported_Type_Error:
			fmt.eprintf(
				"error: failed to parse %s: unsupported type for field %q\n",
				source_name,
				e.field,
			)
			delete(e.field)
		case json.Unknown_Field_Error:
			fmt.eprintf("error: failed to parse %s: unknown field %q\n", source_name, e.field)
			delete(e.field)
		case json.Error, json.Unmarshal_Data_Error:
			fmt.eprintf("error: failed to parse %s: %v\n", source_name, unmarshal_err)
		}
		destroy_manifest(&manifest)
		return {}, false
	}

	return manifest, true
}

destroy_manifest :: proc(manifest: ^Manifest) {
	for &entry in manifest.refs {
		delete(entry.name)
		delete(entry.category)
		delete(entry.url)
		delete(entry.commit)
		delete(entry.description)
		for p in entry.paths {
			delete(p)
		}
		delete(entry.paths)
		for excl in entry.exclude_dirs {
			delete(excl)
		}
		delete(entry.exclude_dirs)
	}
	delete(manifest.refs)
	manifest.refs = nil
}

validate_manifest :: proc(manifest: Manifest) -> (err_msg: string, ok: bool) {
	if len(manifest.refs) == 0 {
		return "manifest contains no refs", false
	}

	seen_names := make(map[string]struct{}, len(manifest.refs))
	defer delete(seen_names)

	for entry in manifest.refs {
		if reason, entry_ok := validate_entry(entry); !entry_ok {
			return reason, false
		}
		if entry.name in seen_names {
			return "duplicate reference name in manifest", false
		}
		seen_names[entry.name] = {}
	}

	return "", true
}

validate_entry :: proc(entry: Ref_Entry) -> (err_msg: string, ok: bool) {
	if !is_allowed_category(entry.category) {
		return "unsupported or unsafe category (expected 'languages' or 'compilers')", false
	}
	if !is_valid_name_segment(entry.name) {
		return "invalid reference name (must match [a-zA-Z0-9_-] and not start with '.')", false
	}
	if !is_valid_repo_url(entry.url) {
		return "invalid repository URL (must be an https:// URL without whitespace/control chars)",
			false
	}
	if !is_valid_commit_sha(entry.commit) {
		return "invalid pinned commit (must be a 40- or 64-character lowercase hex SHA)", false
	}
	if len(entry.paths) == 0 {
		return "entry must declare at least one sparse-checkout path", false
	}
	for p in entry.paths {
		if !is_valid_relative_path(p) {
			return "unsafe or invalid sparse-checkout path", false
		}
	}
	for excl in entry.exclude_dirs {
		if !is_valid_relative_path(excl) {
			return "unsafe or invalid exclude_dirs entry", false
		}
	}

	return "", true
}

is_allowed_category :: proc(category: string) -> bool {
	for allowed in ALLOWED_CATEGORIES {
		if category == allowed {
			return true
		}
	}
	return false
}

is_valid_name_segment :: proc(name: string) -> bool {
	if len(name) == 0 || name[0] == '.' {
		return false
	}
	for i := 0; i < len(name); i += 1 {
		b := name[i]
		is_alpha := (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
		is_digit := b >= '0' && b <= '9'
		is_punct := b == '-' || b == '_'
		if !is_alpha && !is_digit && !is_punct {
			return false
		}
	}
	return true
}

is_valid_repo_url :: proc(url: string) -> bool {
	if !strings.has_prefix(url, "https://") || len(url) <= len("https://") {
		return false
	}
	for i := 0; i < len(url); i += 1 {
		b := url[i]
		if b <= 0x20 || b >= 0x7f {
			return false
		}
	}
	return true
}

is_valid_commit_sha :: proc(sha: string) -> bool {
	if len(sha) != 40 && len(sha) != 64 {
		return false
	}
	for i := 0; i < len(sha); i += 1 {
		b := sha[i]
		is_hex := (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f')
		if !is_hex {
			return false
		}
	}
	return true
}

// Rejects absolute paths, traversal segments, backslashes, drive prefixes,
// empty segments, trailing slashes, control characters, and gitignore negation.
is_valid_relative_path :: proc(path: string) -> bool {
	if len(path) == 0 {
		return false
	}
	if path[0] == '/' || path[len(path) - 1] == '/' || path[0] == '!' {
		return false
	}
	for i := 0; i < len(path); i += 1 {
		b := path[i]
		if b < 0x20 || b == 0x7f || b == '\\' || b == ':' {
			return false
		}
	}

	rest := path
	for seg in strings.split_iterator(&rest, "/") {
		if len(seg) == 0 || seg == "." || seg == ".." {
			return false
		}
	}

	return true
}

select_entries :: proc(
	manifest: Manifest,
	only: []string,
) -> (
	selected: [dynamic]Ref_Entry,
	ok: bool,
) {
	if len(only) == 0 {
		selected = make([dynamic]Ref_Entry, 0, len(manifest.refs))
		for entry in manifest.refs {
			append(&selected, entry)
		}
		return selected, true
	}

	selected = make([dynamic]Ref_Entry, 0, len(only))
	for requested in only {
		found := false
		for entry in manifest.refs {
			if entry.name == requested {
				append(&selected, entry)
				found = true
				break
			}
		}
		if !found {
			fmt.eprintf(
				"error: unknown reference %q (use --list to inspect available entries)\n",
				requested,
			)
			delete(selected)
			return nil, false
		}
	}

	return selected, true
}

print_status_table :: proc(entries: []Ref_Entry) {
	fmt.printf("%-11s %-18s %-10s %s\n", "CATEGORY", "NAME", "COMMIT", "STATUS")
	for entry in entries {
		target_dir := entry_target_dir(entry)
		defer delete(target_dir)

		status := get_entry_status(entry, target_dir)
		short_sha := entry.commit[:min(10, len(entry.commit))]
		fmt.printf(
			"%-11s %-18s %-10s %s\n",
			entry.category,
			entry.name,
			short_sha,
			status_string(status),
		)
	}
}

status_string :: proc(status: Ref_Status) -> string {
	switch status {
	case .Missing:
		return "missing"
	case .Outdated:
		return "outdated"
	case .Synced:
		return "synced"
	}
	return "unknown"
}

entry_target_dir :: proc(entry: Ref_Entry, allocator := context.allocator) -> string {
	return join_path_must({REFS_ROOT, entry.category, entry.name}, allocator)
}

format_ref_state :: proc(entry: Ref_Entry, allocator := context.allocator) -> string {
	paths_sorted := slice.clone(entry.paths)
	defer delete(paths_sorted)
	slice.sort(paths_sorted)

	excludes_sorted := slice.clone(entry.exclude_dirs)
	defer delete(excludes_sorted)
	slice.sort(excludes_sorted)

	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "cleanup_version=%d\n", CLEANUP_VERSION)
	fmt.sbprintf(&b, "url=%s\n", entry.url)
	fmt.sbprintf(&b, "commit=%s\n", entry.commit)
	for p in paths_sorted {
		fmt.sbprintf(&b, "path=%s\n", p)
	}
	for excl in excludes_sorted {
		fmt.sbprintf(&b, "exclude_dir=%s\n", excl)
	}

	return strings.to_string(b)
}

get_entry_status :: proc(entry: Ref_Entry, target_dir: string) -> Ref_Status {
	if !os.is_directory(target_dir) {
		return .Missing
	}

	state_path := join_path_must({target_dir, STATE_FILE})
	defer delete(state_path)

	actual, read_err := os.read_entire_file(state_path, context.allocator)
	if read_err != nil {
		return .Outdated
	}
	defer delete(actual)

	expected := format_ref_state(entry)
	defer delete(expected)

	if string(actual) == expected {
		return .Synced
	}

	return .Outdated
}

sync_entries :: proc(
	manifest: Manifest,
	selected: []Ref_Entry,
	force: bool,
	prune_stale: bool,
) -> int {
	if err := ensure_dir(REFS_ROOT); err != nil {
		fmt.eprintf("error: failed to create %s/: %s\n", REFS_ROOT, os.error_string(err))
		return 1
	}

	synced_count := 0
	skipped_count := 0
	failed_count := 0

	for entry in selected {
		target_dir := entry_target_dir(entry)
		defer delete(target_dir)

		if !force && get_entry_status(entry, target_dir) == .Synced {
			fmt.printf("[skip] %s/%s\n", entry.category, entry.name)
			skipped_count += 1
			continue
		}

		short_sha := entry.commit[:min(10, len(entry.commit))]
		fmt.printf("[sync] %s/%s (%s)\n", entry.category, entry.name, short_sha)
		file_count, ok := sync_single_entry(entry, target_dir)
		if !ok {
			fmt.eprintf("[fail] %s/%s\n", entry.category, entry.name)
			failed_count += 1
			continue
		}
		fmt.printf("       kept %d files\n", file_count)
		synced_count += 1
	}

	if prune_stale {
		if !prune_stale_entries(manifest) {
			failed_count += 1
		}
	}

	if os.exists(STAGING_ROOT) {
		_ = os.remove_all(STAGING_ROOT)
	}

	fmt.printf(
		"done: %d synced, %d skipped, %d failed\n",
		synced_count,
		skipped_count,
		failed_count,
	)

	return 0 if failed_count == 0 else 1
}

sync_single_entry :: proc(entry: Ref_Entry, target_dir: string) -> (file_count: int, ok: bool) {
	stage_dir := join_path_must({STAGING_ROOT, entry.name})
	defer delete(stage_dir)

	if os.exists(stage_dir) {
		if err := os.remove_all(stage_dir); err != nil {
			fmt.eprintf(
				"error: failed to clean stale stage %s: %s\n",
				stage_dir,
				os.error_string(err),
			)
			return 0, false
		}
	}

	if err := ensure_dir(stage_dir); err != nil {
		fmt.eprintf("error: failed to create stage %s: %s\n", stage_dir, os.error_string(err))
		return 0, false
	}

	committed := false
	defer if !committed {
		_ = os.remove_all(stage_dir)
	}

	if !fetch_into_stage(entry, stage_dir) {
		return 0, false
	}

	kept_files, clean_ok := clean_staged_tree(stage_dir, entry.exclude_dirs)
	if !clean_ok {
		return 0, false
	}
	if kept_files == 0 {
		fmt.eprintf(
			"error: no files remained for %s/%s after sparse-checkout and cleanup; check manifest paths\n",
			entry.category,
			entry.name,
		)
		return 0, false
	}

	state_content := format_ref_state(entry)
	defer delete(state_content)

	state_path := join_path_must({stage_dir, STATE_FILE})
	defer delete(state_path)

	if err := os.write_entire_file(state_path, state_content); err != nil {
		fmt.eprintf("error: failed to write %s: %s\n", state_path, os.error_string(err))
		return 0, false
	}

	cat_dir := join_path_must({REFS_ROOT, entry.category})
	defer delete(cat_dir)

	if err := ensure_dir(cat_dir); err != nil {
		fmt.eprintf("error: failed to create %s: %s\n", cat_dir, os.error_string(err))
		return 0, false
	}

	if !replace_target_atomically(stage_dir, target_dir, entry.name) {
		return 0, false
	}
	committed = true

	return kept_files, true
}

fetch_into_stage :: proc(entry: Ref_Entry, stage_dir: string) -> bool {
	if !run_git(stage_dir, {"init", "-q"}) {
		return false
	}
	if !run_git(stage_dir, {"remote", "add", "origin", entry.url}) {
		return false
	}
	if !run_git(stage_dir, {"sparse-checkout", "init", "--no-cone"}) {
		return false
	}

	// Anchor every relative path with a leading '/' so --no-cone matches only
	// from repository root rather than any nested directory with the same name.
	anchored := make([dynamic]string, 0, len(entry.paths))
	defer {
		for p in anchored {
			delete(p)
		}
		delete(anchored)
	}
	for p in entry.paths {
		append(&anchored, strings.concatenate({"/", p}))
	}

	sparse_args := make([dynamic]string, 0, 4 + len(anchored))
	defer delete(sparse_args)
	append(&sparse_args, "sparse-checkout", "set", "--no-cone", "--")
	append(&sparse_args, ..anchored[:])

	if !run_git(stage_dir, sparse_args[:]) {
		return false
	}
	if !run_git(
		stage_dir,
		{"fetch", "--depth", "1", "--filter=blob:none", "origin", entry.commit},
	) {
		return false
	}
	if !run_git(
		stage_dir,
		{"-c", "advice.detachedHead=false", "checkout", "-q", "--detach", "FETCH_HEAD"},
	) {
		return false
	}

	return true
}

run_git :: proc(work_dir: string, git_args: []string) -> bool {
	cmd := make([dynamic]string, 0, 3 + len(git_args))
	defer delete(cmd)
	append(&cmd, "git", "-c", "credential.interactive=never")
	append(&cmd, ..git_args)

	state, stdout_buf, stderr_buf, exec_err := os.process_exec(
		{working_dir = work_dir, command = cmd[:]},
		context.allocator,
	)
	defer delete(stdout_buf)
	defer delete(stderr_buf)

	if exec_err != nil {
		fmt.eprintf("error: failed to run git %s: %s\n", git_args[0], os.error_string(exec_err))
		return false
	}

	if !state.exited || state.exit_code != 0 {
		fmt.eprintf("error: git %s failed (exit %d)\n", git_args[0], state.exit_code)
		if len(stderr_buf) > 0 {
			fmt.eprint(string(stderr_buf))
		}
		return false
	}

	return true
}

replace_target_atomically :: proc(stage_dir, target_dir, name: string) -> bool {
	backup_name := strings.concatenate({name, ".old"})
	defer delete(backup_name)
	backup_dir := join_path_must({STAGING_ROOT, backup_name})
	defer delete(backup_dir)

	if os.exists(backup_dir) {
		_ = os.remove_all(backup_dir)
	}

	had_existing := os.exists(target_dir)
	if had_existing {
		if err := os.rename(target_dir, backup_dir); err != nil {
			fmt.eprintf(
				"error: failed to move existing %s aside: %s\n",
				target_dir,
				os.error_string(err),
			)
			return false
		}
	}

	if err := os.rename(stage_dir, target_dir); err != nil {
		fmt.eprintf(
			"error: failed to move %s into %s: %s\n",
			stage_dir,
			target_dir,
			os.error_string(err),
		)
		if had_existing {
			_ = os.rename(backup_dir, target_dir)
		}
		return false
	}

	if had_existing {
		if err := os.remove_all(backup_dir); err != nil {
			fmt.eprintf(
				"warning: failed to remove old backup %s: %s\n",
				backup_dir,
				os.error_string(err),
			)
		}
	}

	return true
}

clean_staged_tree :: proc(
	stage_dir: string,
	exclude_dirs: []string,
) -> (
	file_count: int,
	ok: bool,
) {
	git_dir := join_path_must({stage_dir, ".git"})
	defer delete(git_dir)

	if os.exists(git_dir) {
		if err := os.remove_all(git_dir); err != nil {
			fmt.eprintf("error: failed to remove %s: %s\n", git_dir, os.error_string(err))
			return 0, false
		}
	}

	_, total_files, clean_ok := clean_dir_recursive(stage_dir, "", exclude_dirs)
	return total_files, clean_ok
}

clean_dir_recursive :: proc(
	dir_path: string,
	rel_prefix: string,
	exclude_dirs: []string,
) -> (
	has_entries: bool,
	file_count: int,
	ok: bool,
) {
	entries, read_err := os.read_all_directory_by_path(dir_path, context.allocator)
	if read_err != nil {
		fmt.eprintf(
			"error: failed to read directory %s: %s\n",
			dir_path,
			os.error_string(read_err),
		)
		return false, 0, false
	}
	defer os.file_info_slice_delete(entries, context.allocator)

	kept := 0
	for entry in entries {
		if entry.type == .Directory {
			child_rel: string
			allocated_rel := false
			if len(rel_prefix) == 0 {
				child_rel = entry.name
			} else {
				child_rel = strings.concatenate({rel_prefix, "/", entry.name})
				allocated_rel = true
			}
			defer if allocated_rel {
				delete(child_rel)
			}

			if should_remove_dir(entry.name, child_rel, exclude_dirs) {
				if err := os.remove_all(entry.fullpath); err != nil {
					fmt.eprintf(
						"error: failed to remove directory %s: %s\n",
						entry.fullpath,
						os.error_string(err),
					)
					return false, 0, false
				}
				continue
			}

			child_has_entries, child_files, child_ok := clean_dir_recursive(
				entry.fullpath,
				child_rel,
				exclude_dirs,
			)
			if !child_ok {
				return false, 0, false
			}

			if !child_has_entries {
				if err := os.remove(entry.fullpath); err != nil {
					fmt.eprintf(
						"error: failed to prune empty directory %s: %s\n",
						entry.fullpath,
						os.error_string(err),
					)
					return false, 0, false
				}
				continue
			}

			kept += 1
			file_count += child_files
		} else {
			if should_remove_file(entry.name) {
				if err := os.remove(entry.fullpath); err != nil {
					fmt.eprintf(
						"error: failed to remove file %s: %s\n",
						entry.fullpath,
						os.error_string(err),
					)
					return false, 0, false
				}
				continue
			}

			kept += 1
			file_count += 1
		}
	}

	return kept > 0, file_count, true
}

should_remove_dir :: proc(dir_name: string, rel_path: string, exclude_dirs: []string) -> bool {
	for junk in JUNK_DIRS {
		if strings.equal_fold(dir_name, junk) {
			return true
		}
	}

	for excl in exclude_dirs {
		if strings.contains_rune(excl, '/') {
			if rel_path == excl {
				return true
			}
		} else if dir_name == excl {
			return true
		}
	}

	return false
}

should_remove_file :: proc(filename: string) -> bool {
	for junk_name in JUNK_FILENAMES {
		if strings.equal_fold(filename, junk_name) {
			return true
		}
	}

	for suffix in JUNK_SUFFIXES {
		if has_suffix_ascii_fold(filename, suffix) {
			return true
		}
	}

	return false
}

has_suffix_ascii_fold :: proc(s, suffix: string) -> bool {
	if len(s) < len(suffix) {
		return false
	}
	tail := s[len(s) - len(suffix):]
	for i := 0; i < len(suffix); i += 1 {
		a := tail[i]
		b := suffix[i]
		if a >= 'A' && a <= 'Z' {
			a += 'a' - 'A'
		}
		if b >= 'A' && b <= 'Z' {
			b += 'a' - 'A'
		}
		if a != b {
			return false
		}
	}
	return true
}

prune_stale_entries :: proc(manifest: Manifest) -> bool {
	all_ok := true
	for cat in ALLOWED_CATEGORIES {
		cat_dir := join_path_must({REFS_ROOT, cat})
		defer delete(cat_dir)

		if !os.is_directory(cat_dir) {
			continue
		}

		entries, read_err := os.read_all_directory_by_path(cat_dir, context.allocator)
		if read_err != nil {
			fmt.eprintf("error: failed to read %s: %s\n", cat_dir, os.error_string(read_err))
			all_ok = false
			continue
		}
		defer os.file_info_slice_delete(entries, context.allocator)

		for fs_entry in entries {
			if manifest_contains(manifest, cat, fs_entry.name) {
				continue
			}

			fmt.printf("[prune] %s/%s\n", cat, fs_entry.name)
			if err := os.remove_all(fs_entry.fullpath); err != nil {
				fmt.eprintf(
					"error: failed to prune %s: %s\n",
					fs_entry.fullpath,
					os.error_string(err),
				)
				all_ok = false
			}
		}
	}

	return all_ok
}

manifest_contains :: proc(manifest: Manifest, category, name: string) -> bool {
	for entry in manifest.refs {
		if entry.category == category && entry.name == name {
			return true
		}
	}
	return false
}

ensure_dir :: proc(path: string) -> os.Error {
	if os.is_directory(path) {
		return nil
	}
	err := os.make_directory_all(path)
	if err == .Exist && os.is_directory(path) {
		return nil
	}
	return err
}

join_path_must :: proc(elems: []string, allocator := context.allocator) -> string {
	joined, err := os.join_path(elems, allocator)
	assert(err == nil, "allocation failure joining path")
	return joined
}

@(test)
test_path_safety_validation :: proc(t: ^testing.T) {
	valid_paths := [?]string {
		"src",
		"doc/go_spec.html",
		"crates/oxc_parser",
		"TSPL.docc/LanguageGuide",
	}
	for p in valid_paths {
		testing.expectf(t, is_valid_relative_path(p), "expected valid path: %q", p)
	}

	invalid_paths := [?]string {
		"",
		"/",
		"/etc/passwd",
		"src/",
		"..",
		"../secret",
		"a/../b",
		".",
		"./src",
		"a/./b",
		"a//b",
		"a\\b",
		"C:foo",
		"!src",
		"src/\x00foo",
		"src\nfoo",
	}
	for p in invalid_paths {
		testing.expectf(
			t,
			!is_valid_relative_path(p),
			"expected invalid path to be rejected: %q",
			p,
		)
	}

	testing.expect(t, is_valid_name_segment("typescript-go"))
	testing.expect(t, is_valid_name_segment("odin_compiler"))
	testing.expect(t, !is_valid_name_segment(""))
	testing.expect(t, !is_valid_name_segment(".tmp"))
	testing.expect(t, !is_valid_name_segment(".."))
	testing.expect(t, !is_valid_name_segment("a/b"))
	testing.expect(t, !is_valid_name_segment("a\\b"))
	testing.expect(t, !is_valid_name_segment("bad name"))

	testing.expect(t, is_allowed_category("languages"))
	testing.expect(t, is_allowed_category("compilers"))
	testing.expect(t, !is_allowed_category("../etc"))
	testing.expect(t, !is_allowed_category("other"))

	testing.expect(t, is_valid_repo_url("https://github.com/rust-lang/reference.git"))
	testing.expect(t, !is_valid_repo_url("file:///etc/passwd"))
	testing.expect(t, !is_valid_repo_url("--upload-pack=evil"))
	testing.expect(t, !is_valid_repo_url("https://github.com/a/b\n"))

	valid_sha := "e88e83147c199adbf35ebf3619278fb20d310037"
	testing.expect(t, is_valid_commit_sha(valid_sha))
	testing.expect(t, !is_valid_commit_sha("main"))
	testing.expect(t, !is_valid_commit_sha("E88E83147C199ADBF35EBF3619278FB20D310037"))
	testing.expect(t, !is_valid_commit_sha("e88e8314"))

	dup_entry := Ref_Entry {
		name     = "rust",
		category = "languages",
		url      = "https://github.com/rust-lang/reference.git",
		commit   = valid_sha,
		paths    = {"src"},
	}
	dup_manifest := Manifest {
		refs = {dup_entry, dup_entry},
	}
	_, dup_ok := validate_manifest(dup_manifest)
	testing.expect(t, !dup_ok, "duplicate names must be rejected")
}

@(test)
test_ref_state_determinism :: proc(t: ^testing.T) {
	sha_a := "e88e83147c199adbf35ebf3619278fb20d310037"
	sha_b := "064367fc155b98a87caf3d7b2c421e8caf0519c2"

	entry_1 := Ref_Entry {
		name         = "zig",
		category     = "languages",
		url          = "https://github.com/ziglang/zig.git",
		commit       = sha_a,
		paths        = {"lib/std/zig", "doc/langref"},
		exclude_dirs = {"system", "llvm"},
	}
	entry_2 := Ref_Entry {
		name         = "zig",
		category     = "languages",
		url          = "https://github.com/ziglang/zig.git",
		commit       = sha_a,
		paths        = {"doc/langref", "lib/std/zig"},
		exclude_dirs = {"llvm", "system"},
	}
	entry_diff_commit := Ref_Entry {
		name         = "zig",
		category     = "languages",
		url          = "https://github.com/ziglang/zig.git",
		commit       = sha_b,
		paths        = {"doc/langref", "lib/std/zig"},
		exclude_dirs = {"llvm", "system"},
	}
	entry_diff_exclude := Ref_Entry {
		name         = "zig",
		category     = "languages",
		url          = "https://github.com/ziglang/zig.git",
		commit       = sha_a,
		paths        = {"doc/langref", "lib/std/zig"},
		exclude_dirs = {"llvm"},
	}

	s1 := format_ref_state(entry_1)
	defer delete(s1)
	s2 := format_ref_state(entry_2)
	defer delete(s2)
	s_commit := format_ref_state(entry_diff_commit)
	defer delete(s_commit)
	s_excl := format_ref_state(entry_diff_exclude)
	defer delete(s_excl)

	testing.expect_value(t, s1, s2)
	testing.expect(t, s1 != s_commit, "different commit must change .ref-state")
	testing.expect(t, s1 != s_excl, "different exclude_dirs must change .ref-state")
	testing.expect(t, strings.contains(s1, "cleanup_version="))
}

@(test)
test_cleanup_filters :: proc(t: ^testing.T) {
	excludes := [?]string{"llvm", "nested/custom_skip"}

	testing.expect(t, should_remove_dir(".github", ".github", excludes[:]))
	testing.expect(t, should_remove_dir("Assets", "TSPL.docc/Assets", excludes[:]))
	testing.expect(t, should_remove_dir("node_modules", "pkg/node_modules", excludes[:]))
	testing.expect(t, should_remove_dir("zh-CN", "docs/zh-CN", excludes[:]))
	testing.expect(t, should_remove_dir("llvm", "lib/std/zig/llvm", excludes[:]))
	testing.expect(t, should_remove_dir("custom_skip", "nested/custom_skip", excludes[:]))
	testing.expect(t, !should_remove_dir("custom_skip", "other/custom_skip", excludes[:]))
	testing.expect(t, !should_remove_dir("compiler", "packages/svelte/src/compiler", excludes[:]))
	testing.expect(t, !should_remove_dir("parser", "internal/parser", excludes[:]))

	remove_files := [?]string {
		"diagram.png",
		"LOGO.SVG",
		"bundle.min.js",
		"style.min.css",
		"index.js.map",
		"font.woff2",
		"archive.tar.gz",
		"module.wasm",
		"package-lock.json",
		"pnpm-lock.yaml",
		"Cargo.lock",
		".DS_Store",
		"Thumbs.db",
	}
	for f in remove_files {
		testing.expectf(t, should_remove_file(f), "expected file to be removed: %q", f)
	}

	keep_files := [?]string {
		"parser.odin",
		"ast.rs",
		"checker.go",
		"lib.esnext.d.ts",
		"compiler.js",
		"overview.md",
		"manual.mdx",
		"go_spec.html",
		"Parse.zig",
		"emit_type.ml",
		"package.json",
	}
	for f in keep_files {
		testing.expectf(t, !should_remove_file(f), "expected file to be kept: %q", f)
	}
}

@(test)
test_clean_staged_tree_and_state :: proc(t: ^testing.T) {
	tmp_base, tmp_err := os.temp_directory(context.allocator)
	testing.expect(t, tmp_err == nil)
	defer delete(tmp_base)

	stage_dir, dir_err := os.make_directory_temp(
		tmp_base,
		"norn-fetch-refs-test-*",
		context.allocator,
	)
	testing.expect(t, dir_err == nil)
	defer {
		_ = os.remove_all(stage_dir)
		delete(stage_dir)
	}

	dirs_to_create := [?]string {
		".git/objects",
		"src/parser",
		"src/assets",
		"src/empty_only_media",
		"src/excluded_dir",
		"src/deep/empty",
	}
	for rel in dirs_to_create {
		full := join_path_must({stage_dir, rel})
		defer delete(full)
		testing.expect(t, os.make_directory_all(full) == nil)
	}

	files_to_create := [?]string {
		".git/HEAD",
		"src/parser/lexer.odin",
		"src/parser/bundle.min.js",
		"src/parser/Cargo.lock",
		"src/assets/logo.png",
		"src/empty_only_media/banner.webp",
		"src/excluded_dir/ignored.md",
		"src/README.md",
	}
	for rel in files_to_create {
		full := join_path_must({stage_dir, rel})
		defer delete(full)
		testing.expect(t, os.write_entire_file(full, "test") == nil)
	}

	excludes := [?]string{"excluded_dir"}
	kept_files, ok := clean_staged_tree(stage_dir, excludes[:])
	testing.expect(t, ok)
	testing.expect_value(t, kept_files, 2)

	kept_1 := join_path_must({stage_dir, "src/parser/lexer.odin"})
	defer delete(kept_1)
	kept_2 := join_path_must({stage_dir, "src/README.md"})
	defer delete(kept_2)
	testing.expect(t, os.is_file(kept_1))
	testing.expect(t, os.is_file(kept_2))

	removed_paths := [?]string {
		".git",
		"src/assets",
		"src/empty_only_media",
		"src/excluded_dir",
		"src/deep",
		"src/parser/bundle.min.js",
		"src/parser/Cargo.lock",
	}
	for rel in removed_paths {
		full := join_path_must({stage_dir, rel})
		defer delete(full)
		testing.expectf(t, !os.exists(full), "expected %s to be removed", rel)
	}

	entry := Ref_Entry {
		name         = "demo",
		category     = "languages",
		url          = "https://github.com/example/demo.git",
		commit       = "e88e83147c199adbf35ebf3619278fb20d310037",
		paths        = {"src"},
		exclude_dirs = {"excluded_dir"},
	}
	testing.expect_value(t, get_entry_status(entry, stage_dir), Ref_Status.Outdated)

	state_content := format_ref_state(entry)
	defer delete(state_content)
	state_path := join_path_must({stage_dir, STATE_FILE})
	defer delete(state_path)
	testing.expect(t, os.write_entire_file(state_path, state_content) == nil)
	testing.expect_value(t, get_entry_status(entry, stage_dir), Ref_Status.Synced)
}

@(test)
test_cli_and_manifest_parsing :: proc(t: ^testing.T) {
	opts, ok := parse_cli(
		{"--force", "--only", "rust,zig", "--only=oxc", "--only", "svelte", "solid"},
	)
	defer delete(opts.only)
	testing.expect(t, ok)
	testing.expect(t, opts.force)
	testing.expect_value(t, len(opts.only), 5)

	sample_json := `{
		"refs": [
			{
				"name": "rust",
				"category": "languages",
				"url": "https://github.com/rust-lang/reference.git",
				"commit": "e88e83147c199adbf35ebf3619278fb20d310037",
				"paths": ["src"],
				"exclude_dirs": ["theme"]
			}
		]
	}`
	manifest, load_ok := load_manifest_bytes(transmute([]byte)sample_json, "inline")
	defer destroy_manifest(&manifest)
	testing.expect(t, load_ok)
	_, valid := validate_manifest(manifest)
	testing.expect(t, valid)
	testing.expect_value(t, len(manifest.refs), 1)
	testing.expect_value(t, manifest.refs[0].name, "rust")
}

@(test)
test_project_manifest_valid :: proc(t: ^testing.T) {
	if !os.is_file(MANIFEST_PATH) {
		return
	}
	manifest, ok := load_manifest(MANIFEST_PATH)
	defer destroy_manifest(&manifest)
	testing.expect(t, ok, "tools/refs.json must parse cleanly")
	if ok {
		reason, valid := validate_manifest(manifest)
		testing.expectf(t, valid, "tools/refs.json must pass validation: %s", reason)
	}
}
