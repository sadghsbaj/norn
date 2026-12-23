package intern

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
test_local_deduplication :: proc(t: ^testing.T) {
	it: Local_Interner
	local_init(&it)
	defer local_destroy(&it)

	id_a, err_a := local_intern(&it, "alpha")
	testing.expect_value(t, err_a, nil)
	testing.expect_value(t, id_a, Local_String_Id(0))

	id_b, err_b := local_intern(&it, "beta")
	testing.expect_value(t, err_b, nil)
	testing.expect_value(t, id_b, Local_String_Id(1))

	id_a2, err_a2 := local_intern(&it, "alpha")
	testing.expect_value(t, err_a2, nil)
	testing.expect_value(t, id_a2, id_a)

	id_utf8, err_utf8 := local_intern(&it, "naïve_日本語_🚀\x00tail")
	testing.expect_value(t, err_utf8, nil)
	testing.expect_value(t, id_utf8, Local_String_Id(2))

	id_utf8_dup, err_utf8_dup := local_intern(&it, "naïve_日本語_🚀\x00tail")
	testing.expect_value(t, err_utf8_dup, nil)
	testing.expect_value(t, id_utf8_dup, id_utf8)

	testing.expect_value(t, local_count(&it), 3)
	testing.expect_value(t, local_get(&it, id_a), "alpha")
	testing.expect_value(t, local_get(&it, id_b), "beta")
	testing.expect_value(t, local_get(&it, id_utf8), "naïve_日本語_🚀\x00tail")
}

@(test)
test_empty_string :: proc(t: ^testing.T) {
	local: Local_Interner
	local_init(&local)
	defer local_destroy(&local)

	empty_1, err_1 := local_intern(&local, "")
	testing.expect_value(t, err_1, nil)
	testing.expect_value(t, empty_1, Local_String_Id(0))
	testing.expect_value(t, local_count(&local), 1)
	testing.expect_value(t, local_get(&local, empty_1), "")

	empty_2, err_2 := local_intern(&local, "")
	testing.expect_value(t, err_2, nil)
	testing.expect_value(t, empty_2, empty_1)
	testing.expect_value(t, local_count(&local), 1)

	other, err_other := local_intern(&local, "non-empty")
	testing.expect_value(t, err_other, nil)
	testing.expect_value(t, other, Local_String_Id(1))
	testing.expect_value(t, local_get(&local, empty_1), "")
	testing.expect_value(t, local_get(&local, other), "non-empty")

	g: Global_Interner
	global_init(&g)
	defer global_destroy(&g)

	g_empty, g_err := global_intern(&g, "")
	testing.expect_value(t, g_err, nil)
	testing.expect_value(t, global_count(&g), 1)
	testing.expect_value(t, global_get(&g, g_empty), "")

	remap, merge_err := merge_local(&g, &local)
	defer delete(remap)
	testing.expect_value(t, merge_err, nil)
	testing.expect_value(t, len(remap), 2)
	testing.expect_value(t, remap[u32(empty_1)], g_empty)
	testing.expect_value(t, global_get(&g, remap[u32(other)]), "non-empty")
}

@(test)
test_owned_copy_survives_source_mutation_and_free :: proc(t: ^testing.T) {
	it: Local_Interner
	local_init(&it)
	defer local_destroy(&it)

	buf := make([]u8, 16)
	copy(buf, "ephemeral_ident!")
	id, err := local_intern(&it, string(buf))
	testing.expect_value(t, err, nil)

	for i in 0 ..< len(buf) {
		buf[i] = 'X'
	}
	delete(buf)

	testing.expect_value(t, local_get(&it, id), "ephemeral_ident!")

	dup_id, dup_err := local_intern(&it, "ephemeral_ident!")
	testing.expect_value(t, dup_err, nil)
	testing.expect_value(t, dup_id, id)

	mut_id, mut_err := local_intern(&it, "XXXXXXXXXXXXXXXX")
	testing.expect_value(t, mut_err, nil)
	testing.expect(t, mut_id != id)
	testing.expect_value(t, local_count(&it), 2)
}

@(test)
test_many_strings_across_slab_growths :: proc(t: ^testing.T) {
	// Exercise both a small slab size (hundreds of slabs) and the default 16 KiB slab size.
	slab_sizes := [?]int{64, DEFAULT_SLAB_SIZE}
	counts := [?]int{2000, 4000}

	for slab_size, case_idx in slab_sizes {
		n := counts[case_idx]

		it: Local_Interner
		local_init(&it, slab_size = slab_size)
		defer local_destroy(&it)

		ids := make([]Local_String_Id, n)
		defer delete(ids)

		expected := make([]string, n)
		defer {
			for s in expected {
				delete(s)
			}
			delete(expected)
		}

		for i in 0 ..< n {
			s := fmt.aprintf("symbol_with_stable_backing_%06d_payload", i)
			expected[i] = s

			id, err := local_intern(&it, s)
			testing.expect_value(t, err, nil)
			testing.expect_value(t, id, Local_String_Id(i))
			ids[i] = id
		}

		testing.expect_value(t, local_count(&it), n)
		testing.expect(t, len(it.table.slabs) > 1)

		// Verify every single earlier slice remained intact across all slab allocations.
		for i in 0 ..< n {
			testing.expect_value(t, local_get(&it, ids[i]), expected[i])
			dup_id, dup_err := local_intern(&it, expected[i])
			testing.expect_value(t, dup_err, nil)
			testing.expect_value(t, dup_id, ids[i])
		}
		testing.expect_value(t, local_count(&it), n)
	}
}

@(test)
test_oversized_strings :: proc(t: ^testing.T) {
	it: Local_Interner
	local_init(&it, slab_size = 128)
	defer local_destroy(&it)

	small_before, err_sb := local_intern(&it, "small_before")
	testing.expect_value(t, err_sb, nil)
	slab_ptr_before := raw_data(it.table.current_slab)
	offset_before := it.table.current_offset

	big_1 := strings.repeat("A", 512)
	defer delete(big_1)
	big_2 := strings.repeat("B", DEFAULT_SLAB_SIZE + 4096)
	defer delete(big_2)

	id_big_1, err_b1 := local_intern(&it, big_1)
	testing.expect_value(t, err_b1, nil)
	id_big_2, err_b2 := local_intern(&it, big_2)
	testing.expect_value(t, err_b2, nil)

	// Oversized allocations must leave current_slab untouched for subsequent normal strings.
	testing.expect_value(t, raw_data(it.table.current_slab), slab_ptr_before)
	testing.expect_value(t, it.table.current_offset, offset_before)

	small_after, err_sa := local_intern(&it, "small_after")
	testing.expect_value(t, err_sa, nil)
	testing.expect_value(t, raw_data(it.table.current_slab), slab_ptr_before)

	// Deduplication of oversized strings works and returns exact bytes.
	id_big_1_dup, err_b1d := local_intern(&it, big_1)
	testing.expect_value(t, err_b1d, nil)
	testing.expect_value(t, id_big_1_dup, id_big_1)

	testing.expect_value(t, local_count(&it), 4)
	testing.expect_value(t, local_get(&it, small_before), "small_before")
	testing.expect_value(t, local_get(&it, id_big_1), big_1)
	testing.expect_value(t, local_get(&it, id_big_2), big_2)
	testing.expect_value(t, local_get(&it, small_after), "small_after")
}

@(test)
test_merge_multiple_locals_into_global :: proc(t: ^testing.T) {
	g: Global_Interner
	global_init(&g, slab_size = 128)
	defer global_destroy(&g)

	pre_id, pre_err := global_intern(&g, "shared_all")
	testing.expect_value(t, pre_err, nil)

	local_a: Local_Interner
	local_init(&local_a, slab_size = 64)

	local_b: Local_Interner
	local_init(&local_b, slab_size = 64)

	local_empty: Local_Interner
	local_init(&local_empty)
	defer local_destroy(&local_empty)

	big_shared := strings.repeat("Z", 300)
	defer delete(big_shared)

	a_only, _ := local_intern(&local_a, "only_a")
	a_shared_ab, _ := local_intern(&local_a, "shared_ab")
	a_shared_all, _ := local_intern(&local_a, "shared_all")
	a_empty, _ := local_intern(&local_a, "")
	a_big, _ := local_intern(&local_a, big_shared)

	b_shared_ab, _ := local_intern(&local_b, "shared_ab")
	b_only, _ := local_intern(&local_b, "only_b")
	b_big, _ := local_intern(&local_b, big_shared)
	b_shared_all, _ := local_intern(&local_b, "shared_all")

	remap_a, err_ma := merge_local(&g, &local_a)
	defer delete(remap_a)
	testing.expect_value(t, err_ma, nil)
	testing.expect_value(t, len(remap_a), local_count(&local_a))

	remap_b, err_mb := merge_local(&g, &local_b)
	defer delete(remap_b)
	testing.expect_value(t, err_mb, nil)
	testing.expect_value(t, len(remap_b), local_count(&local_b))

	remap_empty, err_me := merge_local(&g, &local_empty)
	defer delete(remap_empty)
	testing.expect_value(t, err_me, nil)
	testing.expect_value(t, len(remap_empty), 0)

	// Destroy locals immediately to verify global owns all merged string bytes.
	local_destroy(&local_a)
	local_destroy(&local_b)

	testing.expect_value(t, remap_a[u32(a_shared_all)], pre_id)
	testing.expect_value(t, remap_b[u32(b_shared_all)], pre_id)
	testing.expect_value(t, remap_a[u32(a_shared_ab)], remap_b[u32(b_shared_ab)])
	testing.expect_value(t, remap_a[u32(a_big)], remap_b[u32(b_big)])
	testing.expect(t, remap_a[u32(a_only)] != remap_b[u32(b_only)])

	testing.expect_value(t, global_count(&g), 6)
	testing.expect_value(t, global_get(&g, remap_a[u32(a_only)]), "only_a")
	testing.expect_value(t, global_get(&g, remap_b[u32(b_only)]), "only_b")
	testing.expect_value(t, global_get(&g, remap_a[u32(a_shared_ab)]), "shared_ab")
	testing.expect_value(t, global_get(&g, remap_a[u32(a_shared_all)]), "shared_all")
	testing.expect_value(t, global_get(&g, remap_a[u32(a_empty)]), "")
	testing.expect_value(t, global_get(&g, remap_a[u32(a_big)]), big_shared)
}

@(test)
test_bounds_safe_get_and_nil_guards :: proc(t: ^testing.T) {
	local: Local_Interner
	local_init(&local)
	defer local_destroy(&local)

	testing.expect_value(t, local_count(&local), 0)
	testing.expect_value(t, local_get(&local, NO_LOCAL_STRING), "")
	testing.expect_value(t, local_get(&local, Local_String_Id(0)), "")
	testing.expect_value(t, local_get(&local, Local_String_Id(999)), "")

	id, err := local_intern(&local, "valid")
	testing.expect_value(t, err, nil)
	testing.expect_value(t, local_get(&local, id), "valid")
	testing.expect_value(t, local_get(&local, Local_String_Id(1)), "")
	testing.expect_value(t, local_get(&local, NO_LOCAL_STRING), "")

	g: Global_Interner
	global_init(&g)
	defer global_destroy(&g)

	testing.expect_value(t, global_count(&g), 0)
	testing.expect_value(t, global_get(&g, NO_STRING), "")
	testing.expect_value(t, global_get(&g, String_Id(0)), "")
	testing.expect_value(t, global_get(&g, String_Id(42)), "")

	// Nil receiver guards and double-destroy safety.
	testing.expect_value(t, local_get(nil, Local_String_Id(0)), "")
	testing.expect_value(t, global_get(nil, String_Id(0)), "")
	testing.expect_value(t, local_count(nil), 0)
	testing.expect_value(t, global_count(nil), 0)

	nil_local_id, nil_local_err := local_intern(nil, "x")
	testing.expect_value(t, nil_local_id, NO_LOCAL_STRING)
	testing.expect_value(t, nil_local_err, .Invalid_Argument)

	nil_global_id, nil_global_err := global_intern(nil, "x")
	testing.expect_value(t, nil_global_id, NO_STRING)
	testing.expect_value(t, nil_global_err, .Invalid_Argument)

	nil_remap, nil_merge_err := merge_local(nil, &local)
	testing.expect_value(t, len(nil_remap), 0)
	testing.expect_value(t, nil_merge_err, .Invalid_Argument)

	local_destroy(nil)
	global_destroy(nil)

	temp: Local_Interner
	local_init(&temp)
	_, _ = local_intern(&temp, "once")
	local_destroy(&temp)
	local_destroy(&temp)
}

@(test)
test_zero_value_interner :: proc(t: ^testing.T) {
	local: Local_Interner
	defer local_destroy(&local)

	id, err := local_intern(&local, "lazy_init")
	testing.expect_value(t, err, nil)
	testing.expect_value(t, local_get(&local, id), "lazy_init")
	testing.expect_value(t, local_count(&local), 1)
}

@(test)
test_substring_of_interned_string :: proc(t: ^testing.T) {
	local: Local_Interner
	local_init(&local, slab_size = 16)
	defer local_destroy(&local)

	full_id, err_full := local_intern(&local, "prefix_middle_suffix")
	testing.expect_value(t, err_full, nil)

	full := local_get(&local, full_id)
	sub_id, err_sub := local_intern(&local, full[7:13])
	testing.expect_value(t, err_sub, nil)
	testing.expect_value(t, local_get(&local, sub_id), "middle")
	testing.expect_value(t, local_get(&local, full_id), "prefix_middle_suffix")
}

@(private = "file")
Failing_Allocator_State :: struct {
	backing:            runtime.Allocator,
	succeed_alloc_left: int,
}

@(private = "file")
failing_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> (
	[]u8,
	runtime.Allocator_Error,
) {
	state := (^Failing_Allocator_State)(allocator_data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if state.succeed_alloc_left <= 0 {
			return nil, .Out_Of_Memory
		}
		state.succeed_alloc_left -= 1
	}
	return state.backing.procedure(
		state.backing.data,
		mode,
		size,
		alignment,
		old_memory,
		old_size,
		location,
	)
}

@(test)
test_allocator_failure_rollback :: proc(t: ^testing.T) {
	// Fail at every allocation step to verify rollback leaves zero leaks and consistent state.
	for budget in 0 ..< 8 {
		state := Failing_Allocator_State {
			backing            = context.allocator,
			succeed_alloc_left = budget,
		}
		failing_alloc := runtime.Allocator {
			procedure = failing_allocator_proc,
			data      = &state,
		}

		local: Local_Interner
		local_init(&local, allocator = failing_alloc, slab_size = 16)
		defer local_destroy(&local)

		id, err := local_intern(&local, "trigger_oom_string_oversized")
		if err != nil {
			testing.expect_value(t, id, NO_LOCAL_STRING)
			testing.expect_value(t, local_count(&local), 0)
			testing.expect_value(t, len(local.table.lookup), 0)
		} else {
			testing.expect_value(t, local_count(&local), 1)
			testing.expect_value(t, local_get(&local, id), "trigger_oom_string_oversized")
		}
	}

	// Verify merge_local frees partial remap slice if global_intern fails partway through.
	local: Local_Interner
	local_init(&local)
	defer local_destroy(&local)
	_, _ = local_intern(&local, "first_item")
	_, _ = local_intern(&local, "second_item_triggers_slab_or_map")

	for budget in 0 ..< 6 {
		state := Failing_Allocator_State {
			backing            = context.allocator,
			succeed_alloc_left = budget,
		}
		failing_alloc := runtime.Allocator {
			procedure = failing_allocator_proc,
			data      = &state,
		}

		g: Global_Interner
		global_init(&g, allocator = failing_alloc, slab_size = 12)
		defer global_destroy(&g)

		remap, err := merge_local(&g, &local, allocator = failing_alloc)
		if err != nil {
			testing.expect_value(t, len(remap), 0)
		} else {
			testing.expect_value(t, len(remap), 2)
			delete(remap, failing_alloc)
		}
	}
}
