package intern

import "base:runtime"

Local_String_Id :: distinct u32
String_Id :: distinct u32

NO_LOCAL_STRING :: Local_String_Id(max(u32))
NO_STRING :: String_Id(max(u32))

DEFAULT_SLAB_SIZE :: 16 * 1024

Local_Interner :: struct {
	table: String_Table,
}

Global_Interner :: struct {
	table: String_Table,
}

// Backing storage shared by Local_Interner and Global_Interner.
// Each slab in `slabs` is heap-allocated once and never resized or moved,
// so string slices in `entries` and `lookup` remain valid until destroy.
@(private = "file")
String_Table :: struct {
	allocator:      runtime.Allocator,
	slab_size:      int,
	slabs:          [dynamic][]u8,
	current_slab:   []u8,
	current_offset: int,
	entries:        [dynamic]string,
	lookup:         map[string]u32,
}

local_init :: proc(
	it: ^Local_Interner,
	allocator := context.allocator,
	slab_size := DEFAULT_SLAB_SIZE,
) {
	if it == nil {
		return
	}
	table_init(&it.table, allocator, slab_size)
}

local_destroy :: proc(it: ^Local_Interner) {
	if it == nil {
		return
	}
	table_destroy(&it.table)
}

local_intern :: proc(
	it: ^Local_Interner,
	s: string,
) -> (
	Local_String_Id,
	runtime.Allocator_Error,
) {
	if it == nil {
		return NO_LOCAL_STRING, .Invalid_Argument
	}
	id, err := table_intern(&it.table, s)
	if err != nil {
		return NO_LOCAL_STRING, err
	}
	return Local_String_Id(id), nil
}

local_get :: proc(it: ^Local_Interner, id: Local_String_Id) -> string {
	if it == nil {
		return ""
	}
	return table_get(&it.table, u32(id))
}

local_count :: proc(it: ^Local_Interner) -> int {
	if it == nil {
		return 0
	}
	return len(it.table.entries)
}

global_init :: proc(
	it: ^Global_Interner,
	allocator := context.allocator,
	slab_size := DEFAULT_SLAB_SIZE,
) {
	if it == nil {
		return
	}
	table_init(&it.table, allocator, slab_size)
}

global_destroy :: proc(it: ^Global_Interner) {
	if it == nil {
		return
	}
	table_destroy(&it.table)
}

global_intern :: proc(it: ^Global_Interner, s: string) -> (String_Id, runtime.Allocator_Error) {
	if it == nil {
		return NO_STRING, .Invalid_Argument
	}
	id, err := table_intern(&it.table, s)
	if err != nil {
		return NO_STRING, err
	}
	return String_Id(id), nil
}

global_get :: proc(it: ^Global_Interner, id: String_Id) -> string {
	if it == nil {
		return ""
	}
	return table_get(&it.table, u32(id))
}

global_count :: proc(it: ^Global_Interner) -> int {
	if it == nil {
		return 0
	}
	return len(it.table.entries)
}

// Interns every string from `local` into `g` and returns a remap table indexed by
// `u32(local_id)` such that `remap[u32(local_id)]` is the canonical `String_Id`.
merge_local :: proc(
	g: ^Global_Interner,
	local: ^Local_Interner,
	allocator := context.allocator,
) -> (
	remap: []String_Id,
	err: runtime.Allocator_Error,
) {
	if g == nil {
		return nil, .Invalid_Argument
	}
	if local == nil || len(local.table.entries) == 0 {
		return nil, nil
	}

	remap = make([]String_Id, len(local.table.entries), allocator) or_return
	for s, i in local.table.entries {
		global_id, intern_err := global_intern(g, s)
		if intern_err != nil {
			delete(remap, allocator)
			return nil, intern_err
		}
		remap[i] = global_id
	}
	return remap, nil
}

@(private = "file")
table_init :: proc(t: ^String_Table, allocator: runtime.Allocator, slab_size: int) {
	t^ = {}
	t.allocator = allocator
	t.slab_size = slab_size > 0 ? slab_size : DEFAULT_SLAB_SIZE
	t.slabs.allocator = allocator
	t.entries.allocator = allocator
	t.lookup = make(map[string]u32, allocator = allocator)
}

@(private = "file")
table_destroy :: proc(t: ^String_Table) {
	for slab in t.slabs {
		delete(slab, t.allocator)
	}
	delete(t.slabs)
	delete(t.entries)
	delete(t.lookup)
	t^ = {}
}

@(private = "file")
table_intern :: proc(t: ^String_Table, s: string) -> (u32, runtime.Allocator_Error) {
	if t.allocator.procedure == nil {
		t.allocator = context.allocator
		t.slabs.allocator = t.allocator
		t.entries.allocator = t.allocator
		t.lookup.allocator = t.allocator
	}
	if t.slab_size <= 0 {
		t.slab_size = DEFAULT_SLAB_SIZE
	}

	key_ptr, val_ptr, inserted, map_err := map_entry(&t.lookup, s)
	if map_err != nil {
		return max(u32), map_err
	}
	if !inserted {
		return val_ptr^, nil
	}

	// Reserve max(u32) strictly for the NO_LOCAL_STRING / NO_STRING sentinels.
	if u64(len(t.entries)) >= u64(max(u32)) {
		delete_key(&t.lookup, s)
		return max(u32), .Out_Of_Memory
	}

	id := u32(len(t.entries))
	if _, append_err := append(&t.entries, ""); append_err != nil {
		delete_key(&t.lookup, s)
		return max(u32), append_err
	}

	owned, copy_err := table_copy_string(t, s)
	if copy_err != nil {
		pop(&t.entries)
		delete_key(&t.lookup, s)
		return max(u32), copy_err
	}

	t.entries[id] = owned
	key_ptr^ = owned
	val_ptr^ = id
	return id, nil
}

@(private = "file")
table_copy_string :: proc(t: ^String_Table, s: string) -> (string, runtime.Allocator_Error) {
	if len(s) == 0 {
		return "", nil
	}

	if len(s) > t.slab_size {
		// Oversized strings get a dedicated slice so remaining capacity in
		// current_slab stays available for normal-sized strings.
		buf, alloc_err := make([]u8, len(s), t.allocator)
		if alloc_err != nil {
			return "", alloc_err
		}
		if _, append_err := append(&t.slabs, buf); append_err != nil {
			delete(buf, t.allocator)
			return "", append_err
		}
		copy(buf, s)
		return string(buf), nil
	}

	if len(s) > len(t.current_slab) - t.current_offset {
		slab, alloc_err := make([]u8, t.slab_size, t.allocator)
		if alloc_err != nil {
			return "", alloc_err
		}
		if _, append_err := append(&t.slabs, slab); append_err != nil {
			delete(slab, t.allocator)
			return "", append_err
		}
		t.current_slab = slab
		t.current_offset = 0
	}

	start := t.current_offset
	end := start + len(s)
	dst := t.current_slab[start:end]
	copy(dst, s)
	t.current_offset = end
	return string(dst), nil
}

@(private = "file")
table_get :: proc(t: ^String_Table, id: u32) -> string {
	if id == max(u32) || u64(id) >= u64(len(t.entries)) {
		return ""
	}
	return t.entries[id]
}
