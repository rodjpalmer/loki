package loki_data

import "base:runtime"
import "core:compress/lz4"
import "core:encoding/endian"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import loki ".."

// ---------------------------------------------------------------------------
// High-Frequency ClickHouse / Arrow-Style Columnar Engine
// ---------------------------------------------------------------------------
//
// Features:
//   - Arrow-aligned contiguous column buffers (Int64, Float64, Bool,
//     dictionary-encoded strings, Binary) + Arrow C Data Interface structs
//   - ClickHouse-style immutable sorted segments with 4,096-row granule
//     min/max zone maps for O(1) block pruning
//   - Delta + LZ4 compressed segment persistence (`save` / `load_column_table`)
//   - Vectorized Odin query execution (selection vectors, hash join, hash
//     group/aggregate, time/value bucketing, multi-key sort) with ZERO Loki
//     VM calls per row
//   - Zero-copy GPU visualization path: `|> to_batch` -> `pack_f32(...)` ->
//     `gpu.vertex_buffer_bytes(...)`, plus LTTB time-series downsampling

GRANULE_SIZE :: 4096

// Arrow C Data Interface structs (zero-copy interop layout with DuckDB / Polars / PyArrow).
Arrow_Schema :: struct {
	format:       cstring,
	name:         cstring,
	metadata:     cstring,
	flags:        i64,
	n_children:   i64,
	children:     [^]^Arrow_Schema,
	dictionary:   ^Arrow_Schema,
	release:      proc "c" (schema: ^Arrow_Schema),
	private_data: rawptr,
}

Arrow_Array :: struct {
	length:       i64,
	null_count:   i64,
	offset:       i64,
	n_buffers:    i64,
	n_children:   i64,
	buffers:      [^]rawptr,
	children:     [^]^Arrow_Array,
	dictionary:   ^Arrow_Array,
	release:      proc "c" (array: ^Arrow_Array),
	private_data: rawptr,
}

Col_Kind :: enum u8 {
	Int64,
	Float64,
	Bool,
	Dict_String,
	Binary,
}

Col_Field :: struct {
	name: string,
	kind: Col_Kind,
	type: ^loki.Type,
}

Granule_Stats :: struct {
	min_i: i64,
	max_i: i64,
	min_f: f64,
	max_f: f64,
	count: int,
}

Col_Buf :: struct {
	kind:      Col_Kind,
	ints:      [dynamic]i64,
	floats:    [dynamic]f64,
	bools:     [dynamic]u8,
	dict_ids:  [dynamic]u32,
	dict_strs: [dynamic]string,
	dict_map:  map[string]u32,
	bins:      [dynamic][]u8,
}

Col_Segment :: struct {
	n_rows:   int,
	cols:     []Col_Buf,
	granules: [][]Granule_Stats, // [col_idx][granule_idx]
}

Column_Table_Entry :: struct {
	name:         string,
	schema:       []Col_Field,
	sort_col:     int, // -1 = unsorted
	hot:          Col_Segment,
	segments:     [dynamic]Col_Segment,
	last_pruned:  int,
	owner:        loki.Owner,
	closed:       bool,
}

Batch_Entry :: struct {
	schema: []Col_Field,
	seg:    Col_Segment,
	owner:  loki.Owner,
	closed: bool,
}

@(private) col_mu:      sync.Mutex
@(private) col_tables:  map[i64]^Column_Table_Entry
@(private) col_batches: map[i64]^Batch_Entry
@(private) col_next_id: i64 = 1

// ---------------------------------------------------------------------------
// Lifecycle & memory helpers (all heap-allocated for cross-call persistence)
// ---------------------------------------------------------------------------

@(private)
col_kind_from_type :: proc(t: ^loki.Type) -> (Col_Kind, bool) {
	#partial switch t.kind {
	case .Int, .Enum, .Rune: return .Int64, true
	case .Float:             return .Float64, true
	case .Bool:              return .Bool, true
	case .String:            return .Dict_String, true
	case .Binary:            return .Binary, true
	}
	return .Int64, false
}

@(private)
arrow_format_for :: proc(k: Col_Kind) -> string {
	switch k {
	case .Int64:       return "l"
	case .Float64:     return "g"
	case .Bool:        return "b"
	case .Dict_String: return "u(dict:I)"
	case .Binary:      return "z"
	}
	return "?"
}

@(private)
col_alloc :: #force_inline proc(a: runtime.Allocator) -> runtime.Allocator {
	return a if a.procedure != nil else runtime.heap_allocator()
}

@(private)
col_buf_init :: proc(cb: ^Col_Buf, kind: Col_Kind, cap_hint := 0, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	cb.kind = kind
	switch kind {
	case .Int64:       cb.ints = make([dynamic]i64, 0, cap_hint, allocator)
	case .Float64:     cb.floats = make([dynamic]f64, 0, cap_hint, allocator)
	case .Bool:        cb.bools = make([dynamic]u8, 0, cap_hint, allocator)
	case .Dict_String:
		cb.dict_ids = make([dynamic]u32, 0, cap_hint, allocator)
		cb.dict_strs = make([dynamic]string, 0, 16, allocator)
		cb.dict_map = make(map[string]u32, 16, allocator)
	case .Binary:
		cb.bins = make([dynamic][]u8, 0, cap_hint, allocator)
	}
}

@(private)
col_buf_destroy :: proc(cb: ^Col_Buf, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	context.allocator = allocator
	switch cb.kind {
	case .Int64:   delete(cb.ints)
	case .Float64: delete(cb.floats)
	case .Bool:    delete(cb.bools)
	case .Dict_String:
		delete(cb.dict_ids)
		for s in cb.dict_strs do delete(s)
		delete(cb.dict_strs)
		delete(cb.dict_map)
	case .Binary:
		for b in cb.bins do delete(b)
		delete(cb.bins)
	}
	cb^ = {}
}

@(private)
col_buf_intern :: proc(cb: ^Col_Buf, s: string, allocator: runtime.Allocator = {}) -> u32 {
	allocator := col_alloc(allocator)
	if id, ok := cb.dict_map[s]; ok do return id
	id := u32(len(cb.dict_strs))
	cloned := strings.clone(s, allocator)
	append(&cb.dict_strs, cloned)
	cb.dict_map[cloned] = id
	return id
}

@(private)
col_buf_push_loki :: proc(cb: ^Col_Buf, v: loki.Value, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	switch cb.kind {
	case .Int64:   append(&cb.ints, loki.as_int(v))
	case .Float64: append(&cb.floats, loki.as_float(v))
	case .Bool:    append(&cb.bools, 1 if loki.as_bool(v) else 0)
	case .Dict_String:
		id := col_buf_intern(cb, loki.as_string(v), allocator)
		append(&cb.dict_ids, id)
	case .Binary:
		bs := loki.as_bytes(v)
		cp := make([]u8, len(bs), allocator)
		copy(cp, bs)
		append(&cb.bins, cp)
	}
}

@(private)
col_buf_push_copy :: proc(dst, src: ^Col_Buf, row: int, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	switch dst.kind {
	case .Int64:   append(&dst.ints, src.ints[row])
	case .Float64: append(&dst.floats, src.floats[row])
	case .Bool:    append(&dst.bools, src.bools[row])
	case .Dict_String:
		s := src.dict_strs[src.dict_ids[row]]
		id := col_buf_intern(dst, s, allocator)
		append(&dst.dict_ids, id)
	case .Binary:
		bs := src.bins[row]
		cp := make([]u8, len(bs), allocator)
		copy(cp, bs)
		append(&dst.bins, cp)
	}
}

@(private)
col_buf_push_zero :: proc(dst: ^Col_Buf, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	switch dst.kind {
	case .Int64:   append(&dst.ints, 0)
	case .Float64: append(&dst.floats, 0)
	case .Bool:    append(&dst.bools, 0)
	case .Dict_String:
		id := col_buf_intern(dst, "", allocator)
		append(&dst.dict_ids, id)
	case .Binary:
		append(&dst.bins, nil)
	}
}

@(private)
col_seg_init :: proc(seg: ^Col_Segment, schema: []Col_Field, cap_hint := 0, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	seg.n_rows = 0
	seg.cols = make([]Col_Buf, len(schema), allocator)
	for f, i in schema do col_buf_init(&seg.cols[i], f.kind, cap_hint, allocator)
	seg.granules = nil
}

@(private)
col_seg_destroy :: proc(seg: ^Col_Segment, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	context.allocator = allocator
	for &c in seg.cols do col_buf_destroy(&c, allocator)
	delete(seg.cols)
	for g in seg.granules do delete(g)
	delete(seg.granules)
	seg^ = {}
}

@(private)
col_seg_build_granules :: proc(seg: ^Col_Segment, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	context.allocator = allocator
	for g in seg.granules do delete(g)
	delete(seg.granules)
	seg.granules = nil
	if seg.n_rows == 0 do return

	n_g := (seg.n_rows + GRANULE_SIZE - 1) / GRANULE_SIZE
	seg.granules = make([][]Granule_Stats, len(seg.cols), allocator)
	for &col, ci in seg.cols {
		gs := make([]Granule_Stats, n_g, allocator)
		for gi in 0 ..< n_g {
			lo := gi * GRANULE_SIZE
			hi := min(lo + GRANULE_SIZE, seg.n_rows)
			st := Granule_Stats{count = hi - lo}
			switch col.kind {
			case .Int64:
				mn, mx := col.ints[lo], col.ints[lo]
				for r in lo + 1 ..< hi {
					v := col.ints[r]
					if v < mn do mn = v
					if v > mx do mx = v
				}
				st.min_i, st.max_i = mn, mx
				st.min_f, st.max_f = f64(mn), f64(mx)
			case .Float64:
				mn, mx := col.floats[lo], col.floats[lo]
				for r in lo + 1 ..< hi {
					v := col.floats[r]
					if v < mn do mn = v
					if v > mx do mx = v
				}
				st.min_f, st.max_f = mn, mx
			case .Bool:
				mn, mx := i64(col.bools[lo]), i64(col.bools[lo])
				for r in lo + 1 ..< hi {
					v := i64(col.bools[r])
					if v < mn do mn = v
					if v > mx do mx = v
				}
				st.min_i, st.max_i = mn, mx
			case .Dict_String, .Binary:
			}
			gs[gi] = st
		}
		seg.granules[ci] = gs
	}
}

@(private)
clone_schema :: proc(src: []Col_Field, allocator: runtime.Allocator = {}) -> []Col_Field {
	allocator := col_alloc(allocator)
	dst := make([]Col_Field, len(src), allocator)
	for f, i in src {
		dst[i] = Col_Field{name = strings.clone(f.name, allocator), kind = f.kind, type = f.type}
	}
	return dst
}

@(private)
free_schema :: proc(s: []Col_Field, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	context.allocator = allocator
	for f in s do delete(f.name)
	delete(s)
}

@(private)
schema_from_type :: proc(row_t: ^loki.Type, allocator: runtime.Allocator = {}) -> ([]Col_Field, string) {
	allocator := col_alloc(allocator)
	if row_t == nil || row_t.kind != .Struct {
		return nil, "requires a struct Type (use type_of(MyStruct))"
	}
	if len(row_t.fields) == 0 {
		return nil, fmt.tprintf("struct '%s' has no fields", row_t.name)
	}
	out := make([]Col_Field, len(row_t.fields), allocator)
	for f, i in row_t.fields {
		ck, ok := col_kind_from_type(f.type)
		if !ok {
			for j in 0 ..< i do delete(out[j].name, allocator)
			delete(out, allocator)
			return nil, fmt.tprintf("field '%s.%s' has type '%s' which cannot be stored in a columnar table", row_t.name, f.name, loki.type_name(f.type))
		}
		out[i] = Col_Field{name = strings.clone(f.name, allocator), kind = ck, type = f.type}
	}
	return out, ""
}

@(private)
column_shutdown :: proc() {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	context.allocator = runtime.heap_allocator()
	for _, t in col_tables {
		col_seg_destroy(&t.hot)
		for &s in t.segments do col_seg_destroy(&s)
		delete(t.segments)
		free_schema(t.schema)
		delete(t.name)
		loki.owner_free(t.owner)
		free(t)
	}
	delete(col_tables)
	col_tables = {}

	for _, b in col_batches {
		col_seg_destroy(&b.seg)
		free_schema(b.schema)
		loki.owner_free(b.owner)
		free(b)
	}
	delete(col_batches)
	col_batches = {}
}

@(private)
get_col_table_locked :: proc(vm: ^loki.VM, v: loki.Value) -> (^Column_Table_Entry, bool) {
	f, ok := loki.struct_field(v, "id")
	if !ok do return nil, false
	e, found := col_tables[loki.as_int(f)]
	if !found || e.closed || !loki.vm_may_use(vm, e.owner) do return nil, false
	return e, true
}

@(private)
get_batch_locked :: proc(vm: ^loki.VM, v: loki.Value) -> (^Batch_Entry, bool) {
	f, ok := loki.struct_field(v, "id")
	if !ok do return nil, false
	e, found := col_batches[loki.as_int(f)]
	if !found || e.closed || !loki.vm_may_use(vm, e.owner) do return nil, false
	return e, true
}

@(private)
find_col_index :: proc(schema: []Col_Field, name: string) -> int {
	for f, i in schema {
		if f.name == name do return i
	}
	return -1
}

// ---------------------------------------------------------------------------
// ColumnTable natives
// ---------------------------------------------------------------------------

@(private)
col_create_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	name := loki.as_string(a[0])
	row_t := loki.as_type(a[1])
	schema, err := schema_from_type(row_t)
	if err != "" do return loki.vm_fail(vm, .Invalid, "column_table: %s", err)

	e := new(Column_Table_Entry, runtime.heap_allocator())
	e.owner = loki.owner_make(vm)
	e.name = strings.clone(name, runtime.heap_allocator())
	e.schema = schema
	e.sort_col = -1
	e.segments = make([dynamic]Col_Segment, 0, 4, runtime.heap_allocator())
	col_seg_init(&e.hot, schema, 1024)

	id := col_next_id
	col_next_id += 1
	if col_tables == nil do col_tables = make(map[i64]^Column_Table_Entry, 8, runtime.heap_allocator())
	col_tables[id] = e

	out := loki.vm_new_struct(vm, "data.ColumnTable")
	loki.struct_set(out, "id", loki.int_value(id))
	loki.struct_set(out, "name", loki.vm_string(vm, name))
	loki.struct_set(out, "row_type", loki.type_value(row_t))
	return out
}

@(private)
col_set_sort_key :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	col_name := loki.as_string(a[1])
	idx := find_col_index(t.schema, col_name)
	if idx < 0 do return loki.vm_fail(vm, .Invalid, "column table '%s' has no column '%s'", t.name, col_name)
	t.sort_col = idx
	return {}
}

@(private)
col_append :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	if loki.struct_field_count(a[1]) != len(t.schema) {
		return loki.vm_fail(vm, .Invalid, "append to '%s': row does not match schema (%d fields)", t.name, len(t.schema))
	}
	for i in 0 ..< len(t.schema) {
		fv := loki.struct_get_index(a[1], i)
		col_buf_push_loki(&t.hot.cols[i], fv)
		loki.vm_release(vm, fv)
	}
	t.hot.n_rows += 1
	return {}
}

@(private)
col_append_many :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	if a[1].kind != .Slice do return loki.vm_fail(vm, .Invalid, "append_many to '%s': expected a slice of rows", t.name)
	nrows := loki.slice_len(a[1])
	for ridx in 0 ..< nrows {
		rv := loki.slice_get(a[1], ridx)
		if loki.struct_field_count(rv) != len(t.schema) {
			loki.vm_release(vm, rv)
			return loki.vm_fail(vm, .Invalid, "append_many to '%s': row does not match schema", t.name)
		}
		for i in 0 ..< len(t.schema) {
			fv := loki.struct_get_index(rv, i)
			col_buf_push_loki(&t.hot.cols[i], fv)
			loki.vm_release(vm, fv)
		}
		loki.vm_release(vm, rv)
		t.hot.n_rows += 1
	}
	return {}
}

@(private="file", thread_local)
flush_sort_col: ^Col_Buf

@(private)
col_flush_locked :: proc(t: ^Column_Table_Entry) {
	if t.hot.n_rows == 0 do return
	seg: Col_Segment
	if t.sort_col >= 0 && t.hot.n_rows > 1 {
		// Sort rows by primary sort key into a fresh immutable segment.
		perm := make([]int, t.hot.n_rows, context.temp_allocator)
		for i in 0 ..< t.hot.n_rows do perm[i] = i
		flush_sort_col = &t.hot.cols[t.sort_col]
		slice.sort_by(perm, proc(a, b: int) -> bool {
			c := flush_sort_col
			switch c.kind {
			case .Int64:   return c.ints[a] < c.ints[b]
			case .Float64: return c.floats[a] < c.floats[b]
			case .Bool:    return c.bools[a] < c.bools[b]
			case .Dict_String:
				return c.dict_strs[c.dict_ids[a]] < c.dict_strs[c.dict_ids[b]]
			case .Binary:
				return string(c.bins[a]) < string(c.bins[b])
			}
			return a < b
		})
		col_seg_init(&seg, t.schema, t.hot.n_rows)
		for r in perm {
			for ci in 0 ..< len(t.schema) {
				col_buf_push_copy(&seg.cols[ci], &t.hot.cols[ci], r)
			}
		}
		seg.n_rows = t.hot.n_rows
		col_seg_destroy(&t.hot)
		col_seg_init(&t.hot, t.schema, 1024)
	} else {
		seg = t.hot
		col_seg_init(&t.hot, t.schema, 1024)
	}
	col_seg_build_granules(&seg)
	append(&t.segments, seg)
}

@(private)
col_flush :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	col_flush_locked(t)
	return {}
}

@(private)
col_row_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.int_value(0)
	total := t.hot.n_rows
	for s in t.segments do total += s.n_rows
	return loki.int_value(i64(total))
}

@(private)
col_segment_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.int_value(0)
	return loki.int_value(i64(len(t.segments)))
}

@(private)
col_last_pruned :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.int_value(0)
	return loki.int_value(i64(t.last_pruned))
}

@(private)
col_clear :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return {}
	col_seg_destroy(&t.hot)
	for &s in t.segments do col_seg_destroy(&s)
	clear(&t.segments)
	col_seg_init(&t.hot, t.schema, 1024)
	t.last_pruned = 0
	return {}
}

@(private)
col_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return {}
	col_seg_destroy(&t.hot)
	for &s in t.segments do col_seg_destroy(&s)
	delete(t.segments)
	t.segments = nil
	t.closed = true
	return {}
}

// ---------------------------------------------------------------------------
// Compressed on-disk persistence: delta encoding + LZ4 (format "LKC1")
// ---------------------------------------------------------------------------

@(private)
put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	b: [4]u8
	endian.put_u32(b[:], .Little, v)
	append(buf, ..b[:])
}

@(private)
put_i64 :: proc(buf: ^[dynamic]u8, v: i64) {
	b: [8]u8
	endian.put_u64(b[:], .Little, transmute(u64)v)
	append(buf, ..b[:])
}

@(private)
put_f64 :: proc(buf: ^[dynamic]u8, v: f64) {
	b: [8]u8
	endian.put_u64(b[:], .Little, transmute(u64)v)
	append(buf, ..b[:])
}

@(private)
put_str :: proc(buf: ^[dynamic]u8, s: string) {
	put_u32(buf, u32(len(s)))
	append(buf, ..transmute([]u8)s)
}

@(private)
Bin_Reader :: struct {
	data: []u8,
	pos:  int,
	err:  bool,
}

@(private)
rd_bytes :: proc(r: ^Bin_Reader, n: int) -> []u8 {
	if r.err || n < 0 || r.pos + n > len(r.data) {
		r.err = true
		return nil
	}
	out := r.data[r.pos : r.pos + n]
	r.pos += n
	return out
}

@(private)
rd_u32 :: proc(r: ^Bin_Reader) -> u32 {
	b := rd_bytes(r, 4)
	if r.err do return 0
	v, _ := endian.get_u32(b, .Little)
	return v
}

@(private)
rd_i64 :: proc(r: ^Bin_Reader) -> i64 {
	b := rd_bytes(r, 8)
	if r.err do return 0
	v, _ := endian.get_u64(b, .Little)
	return transmute(i64)v
}

@(private)
rd_f64 :: proc(r: ^Bin_Reader) -> f64 {
	b := rd_bytes(r, 8)
	if r.err do return 0
	v, _ := endian.get_u64(b, .Little)
	return transmute(f64)v
}

@(private)
rd_str :: proc(r: ^Bin_Reader) -> string {
	n := int(rd_u32(r))
	b := rd_bytes(r, n)
	if r.err do return ""
	return string(b)
}

@(private)
col_save :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	path := loki.as_string(a[1])

	// Flush hot rows into a sorted immutable segment before saving.
	col_flush_locked(t)

	raw := make([dynamic]u8, 0, 4096, context.temp_allocator)
	append(&raw, 'L', 'K', 'C', '1')
	put_str(&raw, t.name)
	put_u32(&raw, u32(t.sort_col + 1)) // 0 = none, 1+ = col idx + 1
	put_u32(&raw, u32(len(t.schema)))
	for f in t.schema {
		put_str(&raw, f.name)
		append(&raw, u8(f.kind))
	}
	put_u32(&raw, u32(len(t.segments)))

	lz := new(lz4.LZ4, context.temp_allocator)
	col_raw := make([dynamic]u8, context.temp_allocator)

	for &seg in t.segments {
		put_u32(&raw, u32(seg.n_rows))
		for &col in seg.cols {
			clear(&col_raw)
			switch col.kind {
			case .Int64:
				// Delta encode for high LZ4 compression on timestamps / sorted IDs.
				prev: i64 = 0
				for v in col.ints {
					put_i64(&col_raw, v - prev)
					prev = v
				}
			case .Float64:
				for v in col.floats do put_f64(&col_raw, v)
			case .Bool:
				append(&col_raw, ..col.bools[:])
			case .Dict_String:
				put_u32(&col_raw, u32(len(col.dict_strs)))
				for s in col.dict_strs do put_str(&col_raw, s)
				for id in col.dict_ids do put_u32(&col_raw, id)
			case .Binary:
				for bs in col.bins {
					put_u32(&col_raw, u32(len(bs)))
					append(&col_raw, ..bs)
				}
			}
			bound := lz4.compress_frame_bound(len(col_raw))
			lz_buf := make([]u8, bound, context.temp_allocator)
			written, cerr := lz4.compress_frame_to_slice(lz, lz_buf, col_raw[:])
			if cerr != nil {
				return loki.vm_fail(vm, .Failed, "column save LZ4 compress failed")
			}
			put_u32(&raw, u32(len(col_raw)))
			put_u32(&raw, u32(written))
			append(&raw, ..lz_buf[:written])
		}
	}

	if werr := os.write_entire_file(path, raw[:]); werr != nil {
		return loki.vm_fail(vm, .Failed, "save '%s': %v", path, werr)
	}
	return {}
}

@(private)
col_load_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	path := loki.as_string(a[0])
	row_t := loki.as_type(a[1])

	schema, serr := schema_from_type(row_t)
	if serr != "" do return loki.vm_fail(vm, .Invalid, "load_column_table: %s", serr)

	file_bytes, rerr := loki.vm_file_read(vm, path, context.temp_allocator)
	if rerr != nil {
		free_schema(schema)
		return loki.vm_fail(vm, .NotFound, "load_column_table '%s': %v", path, rerr)
	}

	r := Bin_Reader{data = file_bytes}
	magic := rd_bytes(&r, 4)
	if r.err || string(magic) != "LKC1" {
		free_schema(schema)
		return loki.vm_fail(vm, .Invalid, "'%s' is not a Loki columnar file (bad magic)", path)
	}
	tname := rd_str(&r)
	sort_encoded := int(rd_u32(&r))
	n_cols := int(rd_u32(&r))
	if r.err || n_cols != len(schema) {
		free_schema(schema)
		return loki.vm_fail(vm, .Invalid, "'%s': column count mismatch (%d vs %d)", path, n_cols, len(schema))
	}
	for i in 0 ..< n_cols {
		cname := rd_str(&r)
		kb := rd_bytes(&r, 1)
		if r.err || cname != schema[i].name || Col_Kind(kb[0]) != schema[i].kind {
			free_schema(schema)
			return loki.vm_fail(vm, .Invalid, "'%s': schema mismatch at column %d ('%s')", path, i, cname)
		}
	}

	n_segs := int(rd_u32(&r))
	if r.err {
		free_schema(schema)
		return loki.vm_fail(vm, .Invalid, "'%s': corrupt header", path)
	}

	e := new(Column_Table_Entry, runtime.heap_allocator())
	e.owner = loki.owner_make(vm)
	e.name = strings.clone(tname, runtime.heap_allocator())
	e.schema = schema
	e.sort_col = sort_encoded - 1
	e.segments = make([dynamic]Col_Segment, 0, n_segs, runtime.heap_allocator())
	col_seg_init(&e.hot, schema, 256)

	decomp := make([dynamic]u8, context.temp_allocator)
	for _ in 0 ..< n_segs {
		nrows := int(rd_u32(&r))
		seg: Col_Segment
		col_seg_init(&seg, schema, nrows)
		seg.n_rows = nrows
		for ci in 0 ..< n_cols {
			orig_len := int(rd_u32(&r))
			comp_len := int(rd_u32(&r))
			comp_bytes := rd_bytes(&r, comp_len)
			if r.err {
				col_seg_destroy(&seg)
				for &s in e.segments do col_seg_destroy(&s)
				delete(e.segments)
				col_seg_destroy(&e.hot)
				free_schema(e.schema)
				delete(e.name, runtime.heap_allocator())
				free(e)
				return loki.vm_fail(vm, .Invalid, "'%s': truncated segment data", path)
			}
			clear(&decomp)
			if derr := lz4.decompress_frame(&decomp, comp_bytes, orig_len); derr != nil {
				col_seg_destroy(&seg)
				for &s in e.segments do col_seg_destroy(&s)
				delete(e.segments)
				col_seg_destroy(&e.hot)
				free_schema(e.schema)
				delete(e.name, runtime.heap_allocator())
				free(e)
				return loki.vm_fail(vm, .Invalid, "'%s': LZ4 decompression failed", path)
			}
			cr := Bin_Reader{data = decomp[:]}
			col := &seg.cols[ci]
			switch col.kind {
			case .Int64:
				prev: i64 = 0
				for _ in 0 ..< nrows {
					prev += rd_i64(&cr)
					append(&col.ints, prev)
				}
			case .Float64:
				for _ in 0 ..< nrows do append(&col.floats, rd_f64(&cr))
			case .Bool:
				bs := rd_bytes(&cr, nrows)
				append(&col.bools, ..bs)
			case .Dict_String:
				nd := int(rd_u32(&cr))
				for _ in 0 ..< nd {
					s := rd_str(&cr)
					col_buf_intern(col, s)
				}
				for _ in 0 ..< nrows do append(&col.dict_ids, rd_u32(&cr))
			case .Binary:
				for _ in 0 ..< nrows {
					blen := int(rd_u32(&cr))
					bs := rd_bytes(&cr, blen)
					cp := make([]u8, len(bs), runtime.heap_allocator())
					copy(cp, bs)
					append(&col.bins, cp)
				}
			}
		}
		col_seg_build_granules(&seg)
		append(&e.segments, seg)
	}

	id := col_next_id
	col_next_id += 1
	if col_tables == nil do col_tables = make(map[i64]^Column_Table_Entry, 8, runtime.heap_allocator())
	col_tables[id] = e

	out := loki.vm_new_struct(vm, "data.ColumnTable")
	loki.struct_set(out, "id", loki.int_value(id))
	loki.struct_set(out, "name", loki.vm_string(vm, tname))
	loki.struct_set(out, "row_type", loki.type_value(row_t))
	return out
}

// ---------------------------------------------------------------------------
// Batch registration & zero-copy GPU / visualization helpers
// ---------------------------------------------------------------------------

@(private)
register_batch_locked :: proc(vm: ^loki.VM, schema: []Col_Field, seg: Col_Segment, row_t: ^loki.Type) -> loki.Value {
	be := new(Batch_Entry, runtime.heap_allocator())
	be.owner = loki.owner_make(vm)
	be.schema = schema
	be.seg = seg
	id := col_next_id
	col_next_id += 1
	if col_batches == nil do col_batches = make(map[i64]^Batch_Entry, 16, runtime.heap_allocator())
	col_batches[id] = be

	out := loki.vm_new_struct(vm, "data.Batch")
	loki.struct_set(out, "id", loki.int_value(id))
	loki.struct_set(out, "row_type", loki.type_value(row_t))
	return out
}

@(private)
col_to_batch :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	t, ok := get_col_table_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")
	rt_f, _ := loki.struct_field(a[0], "row_type")
	row_t := loki.as_type(rt_f)

	total := t.hot.n_rows
	for s in t.segments do total += s.n_rows
	seg: Col_Segment
	col_seg_init(&seg, t.schema, total)
	for &s in t.segments {
		for r in 0 ..< s.n_rows {
			for ci in 0 ..< len(t.schema) do col_buf_push_copy(&seg.cols[ci], &s.cols[ci], r)
		}
	}
	for r in 0 ..< t.hot.n_rows {
		for ci in 0 ..< len(t.schema) do col_buf_push_copy(&seg.cols[ci], &t.hot.cols[ci], r)
	}
	seg.n_rows = total
	col_seg_build_granules(&seg)
	return register_batch_locked(vm, clone_schema(t.schema), seg, row_t)
}

@(private)
batch_len :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.int_value(0)
	return loki.int_value(i64(b.seg.n_rows))
}

@(private)
batch_columns :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_new_slice(vm, "string", nil)
	items := make([]loki.Value, len(b.schema), context.temp_allocator)
	for f, i in b.schema do items[i] = loki.vm_string(vm, f.name)
	return loki.vm_new_slice(vm, "string", items)
}

@(private)
col_as_f64 :: #force_inline proc(cb: ^Col_Buf, row: int) -> f64 {
	switch cb.kind {
	case .Float64: return cb.floats[row]
	case .Int64:   return f64(cb.ints[row])
	case .Bool:    return 1.0 if cb.bools[row] != 0 else 0.0
	case .Dict_String, .Binary: return 0
	}
	return 0
}

@(private)
col_as_i64 :: #force_inline proc(cb: ^Col_Buf, row: int) -> i64 {
	switch cb.kind {
	case .Int64:   return cb.ints[row]
	case .Float64: return i64(cb.floats[row])
	case .Bool:    return i64(cb.bools[row])
	case .Dict_String, .Binary: return 0
	}
	return 0
}

@(private)
batch_col_f32 :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	cname := loki.as_string(a[1])
	ci := find_col_index(b.schema, cname)
	if ci < 0 do return loki.vm_fail(vm, .Invalid, "batch has no column '%s'", cname)
	cb := &b.seg.cols[ci]
	if cb.kind == .Dict_String || cb.kind == .Binary {
		return loki.vm_fail(vm, .Invalid, "column '%s' is not numeric", cname)
	}
	out := make([]f32, b.seg.n_rows, context.temp_allocator)
	for i in 0 ..< b.seg.n_rows do out[i] = f32(col_as_f64(cb, i))
	bytes := slice.to_bytes(out)
	return loki.vm_binary(vm, bytes)
}

@(private)
batch_col_i32 :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	cname := loki.as_string(a[1])
	ci := find_col_index(b.schema, cname)
	if ci < 0 do return loki.vm_fail(vm, .Invalid, "batch has no column '%s'", cname)
	cb := &b.seg.cols[ci]
	out := make([]i32, b.seg.n_rows, context.temp_allocator)
	for i in 0 ..< b.seg.n_rows do out[i] = i32(col_as_i64(cb, i))
	return loki.vm_binary(vm, slice.to_bytes(out))
}

@(private)
batch_col_f64 :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	cname := loki.as_string(a[1])
	ci := find_col_index(b.schema, cname)
	if ci < 0 do return loki.vm_fail(vm, .Invalid, "batch has no column '%s'", cname)
	cb := &b.seg.cols[ci]
	items := make([]loki.Value, b.seg.n_rows, context.temp_allocator)
	for i in 0 ..< b.seg.n_rows do items[i] = loki.float_value(col_as_f64(cb, i))
	return loki.vm_new_slice(vm, "float", items)
}

@(private)
batch_col_i64 :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	cname := loki.as_string(a[1])
	ci := find_col_index(b.schema, cname)
	if ci < 0 do return loki.vm_fail(vm, .Invalid, "batch has no column '%s'", cname)
	cb := &b.seg.cols[ci]
	items := make([]loki.Value, b.seg.n_rows, context.temp_allocator)
	for i in 0 ..< b.seg.n_rows do items[i] = loki.int_value(col_as_i64(cb, i))
	return loki.vm_new_slice(vm, "int", items)
}

// Packs multiple numeric columns interleaved as tightly packed f32 bytes
// (directly uploadable to sdl:gpu via gpu.vertex_buffer_bytes).
@(private)
batch_pack_f32 :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	names := loki.as_slice(a[1])
	k := len(names)
	if k == 0 do return loki.vm_binary(vm, nil)

	cidxs := make([]int, k, context.temp_allocator)
	for nv, i in names {
		cname := loki.as_string(nv)
		ci := find_col_index(b.schema, cname)
		if ci < 0 do return loki.vm_fail(vm, .Invalid, "pack_f32: batch has no column '%s'", cname)
		if b.seg.cols[ci].kind == .Dict_String || b.seg.cols[ci].kind == .Binary {
			return loki.vm_fail(vm, .Invalid, "pack_f32: column '%s' is not numeric", cname)
		}
		cidxs[i] = ci
	}

	out := make([]f32, b.seg.n_rows * k, context.temp_allocator)
	for r in 0 ..< b.seg.n_rows {
		base := r * k
		for ci, j in cidxs {
			out[base + j] = f32(col_as_f64(&b.seg.cols[ci], r))
		}
	}
	return loki.vm_binary(vm, slice.to_bytes(out))
}

// Largest-Triangle-Three-Buckets (LTTB) visual downsampling for time series.
@(private)
batch_downsample_lttb :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")
	rt_f, _ := loki.struct_field(a[0], "row_type")
	row_t := loki.as_type(rt_f)

	xname := loki.as_string(a[1])
	yname := loki.as_string(a[2])
	target := int(loki.as_int(a[3]))
	if target < 3 do return loki.vm_fail(vm, .Invalid, "downsample_lttb: target_points must be at least 3")

	xi := find_col_index(b.schema, xname)
	yi := find_col_index(b.schema, yname)
	if xi < 0 do return loki.vm_fail(vm, .Invalid, "downsample_lttb: no column '%s'", xname)
	if yi < 0 do return loki.vm_fail(vm, .Invalid, "downsample_lttb: no column '%s'", yname)

	n := b.seg.n_rows
	picked := make([dynamic]int, 0, min(n, target), context.temp_allocator)
	if n <= target {
		for i in 0 ..< n do append(&picked, i)
	} else {
		cx := &b.seg.cols[xi]
		cy := &b.seg.cols[yi]
		every := f64(n - 2) / f64(target - 2)
		append(&picked, 0)
		a_idx := 0
		for i in 0 ..< target - 2 {
			// Compute average point of next bucket.
			avg_lo := int(math.floor(f64(i + 1) * every)) + 1
			avg_hi := int(math.floor(f64(i + 2) * every)) + 1
			if avg_hi > n do avg_hi = n
			avg_x, avg_y: f64 = 0, 0
			avg_cnt := avg_hi - avg_lo
			for j in avg_lo ..< avg_hi {
				avg_x += col_as_f64(cx, j)
				avg_y += col_as_f64(cy, j)
			}
			if avg_cnt > 0 {
				avg_x /= f64(avg_cnt)
				avg_y /= f64(avg_cnt)
			}

			// Pick point in current bucket maximizing triangle area with (a, point, avg).
			cur_lo := int(math.floor(f64(i) * every)) + 1
			cur_hi := int(math.floor(f64(i + 1) * every)) + 1
			if cur_hi > n - 1 do cur_hi = n - 1
			ax := col_as_f64(cx, a_idx)
			ay := col_as_f64(cy, a_idx)
			best_area: f64 = -1
			best_idx := cur_lo
			for j in cur_lo ..< cur_hi {
				px := col_as_f64(cx, j)
				py := col_as_f64(cy, j)
				area := abs((ax - avg_x) * (py - ay) - (ax - px) * (avg_y - ay)) * 0.5
				if area > best_area {
					best_area = area
					best_idx = j
				}
			}
			append(&picked, best_idx)
			a_idx = best_idx
		}
		append(&picked, n - 1)
	}

	seg: Col_Segment
	col_seg_init(&seg, b.schema, len(picked))
	for r in picked {
		for ci in 0 ..< len(b.schema) do col_buf_push_copy(&seg.cols[ci], &b.seg.cols[ci], r)
	}
	seg.n_rows = len(picked)
	col_seg_build_granules(&seg)
	return register_batch_locked(vm, clone_schema(b.schema), seg, row_t)
}

@(private)
batch_arrow_info :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return loki.vm_string(vm, "Batch(closed)")
	sb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&sb, "ArrowBatch(rows=%d, cols=[", b.seg.n_rows)
	for f, i in b.schema {
		if i > 0 do strings.write_string(&sb, ", ")
		fmt.sbprintf(&sb, "%s:%s", f.name, arrow_format_for(f.kind))
	}
	strings.write_string(&sb, "])")
	return loki.vm_string(vm, strings.to_string(sb))
}

@(private)
batch_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)
	b, ok := get_batch_locked(vm, a[0])
	if !ok do return {}
	col_seg_destroy(&b.seg)
	b.closed = true
	return {}
}

// ---------------------------------------------------------------------------
// Vectorized Odin Query Engine (ColumnTable & Batch)
// ---------------------------------------------------------------------------

// Scalar value used during vectorized Odin evaluation (no VM allocations!).
@(private)
CV_Kind :: enum u8 { Null, Int, Float, Bool, Str, Bin }

@(private)
CVal :: struct {
	kind: CV_Kind,
	i:    i64,
	f:    f64,
	b:    bool,
	s:    string,
	bin:  []u8,
}

@(private)
cval_number :: proc(v: CVal) -> f64 {
	#partial switch v.kind {
	case .Float: return v.f
	case .Bool:  return 1 if v.b else 0
	}
	return f64(v.i)
}

@(private)
cval_from_loki :: proc(v: loki.Value) -> CVal {
	#partial switch v.kind {
	case .Nil:   return CVal{kind = .Null}
	case .Int:   return CVal{kind = .Int, i = loki.as_int(v)}
	case .Float: return CVal{kind = .Float, f = loki.as_float(v)}
	case .Bool:  return CVal{kind = .Bool, b = loki.as_bool(v)}
	case .Str:   return CVal{kind = .Str, s = loki.as_string(v)}
	case .Bin:   return CVal{kind = .Bin, bin = loki.as_bytes(v)}
	}
	return {}
}

@(private)
cval_from_col :: #force_inline proc(cb: ^Col_Buf, row: int) -> CVal {
	switch cb.kind {
	case .Int64:       return CVal{kind = .Int, i = cb.ints[row]}
	case .Float64:     return CVal{kind = .Float, f = cb.floats[row]}
	case .Bool:        return CVal{kind = .Bool, b = cb.bools[row] != 0}
	case .Dict_String: return CVal{kind = .Str, s = cb.dict_strs[cb.dict_ids[row]]}
	case .Binary:      return CVal{kind = .Bin, bin = cb.bins[row]}
	}
	return {}
}

@(private)
cval_to_loki :: proc(vm: ^loki.VM, v: CVal, t: ^loki.Type) -> loki.Value {
	#partial switch t.kind {
	case .Int:
		return loki.narrow_value(loki.int_value(v.i if v.kind == .Int else i64(v.f)), t.scalar)
	case .Enum, .Rune:
		return loki.int_value(v.i if v.kind == .Int else i64(v.f))
	case .Float:
		return loki.narrow_value(loki.float_value(v.f if v.kind == .Float else f64(v.i)), t.scalar)
	case .Bool:
		return loki.bool_value(v.b)
	case .String:
		return loki.vm_string(vm, v.s)
	case .Binary:
		return loki.vm_binary(vm, v.bin)
	}
	return {}
}

@(private)
cval_push_buf :: proc(cb: ^Col_Buf, v: CVal, allocator: runtime.Allocator = {}) {
	allocator := col_alloc(allocator)
	switch cb.kind {
	case .Int64:   append(&cb.ints, v.i if v.kind == .Int else i64(v.f))
	case .Float64: append(&cb.floats, v.f if v.kind == .Float else f64(v.i))
	case .Bool:    append(&cb.bools, 1 if v.b else 0)
	case .Dict_String:
		id := col_buf_intern(cb, v.s, allocator)
		append(&cb.dict_ids, id)
	case .Binary:
		cp := make([]u8, len(v.bin), allocator)
		copy(cp, v.bin)
		append(&cb.bins, cp)
	}
}

@(private)
cval_cmp :: #force_inline proc(a, b: CVal) -> int {
	if a.kind == .Int && b.kind == .Int {
		if a.i < b.i do return -1
		if a.i > b.i do return 1
		return 0
	}
	if (a.kind == .Float || a.kind == .Int) && (b.kind == .Float || b.kind == .Int) {
		fa := a.f if a.kind == .Float else f64(a.i)
		fb := b.f if b.kind == .Float else f64(b.i)
		if fa < fb do return -1
		if fa > fb do return 1
		return 0
	}
	if a.kind == .Bool && b.kind == .Bool {
		if a.b == b.b do return 0
		return 1 if a.b else -1
	}
	if a.kind == .Str && b.kind == .Str {
		return strings.compare(a.s, b.s)
	}
	if a.kind == .Bin && b.kind == .Bin {
		return strings.compare(string(a.bin), string(b.bin))
	}
	return 0
}

@(private)
cval_hash :: proc(v: CVal) -> u64 {
	switch v.kind {
	case .Null: return 0x517cc1b727220a95
	case .Int:
		x := u64(v.i)
		x ~= x >> 30; x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27; x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Float:
		f := 0.0 if v.f == 0.0 else v.f
		x := transmute(u64)f
		x ~= x >> 30; x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27; x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Bool: return 0x9e3779b97f4a7c15 if v.b else 0x632be59bd9b4e019
	case .Str:
		h: u64 = 0xcbf29ce484222325
		for b in transmute([]u8)v.s { h ~= u64(b); h *= 0x100000001b3 }
		return h
	case .Bin:
		h: u64 = 0xcbf29ce484222325
		for b in v.bin { h ~= u64(b); h *= 0x100000001b3 }
		return h
	}
	return 0
}

// Column layout mapping for the working columnar frame during a query:
//   table_offsets[ti] = starting column index in `frame.seg.cols` for table `ti`
//   derived_offset    = starting column index for derived / grouped columns
@(private)
Work_Frame :: struct {
	schema:        [dynamic]Col_Field,
	seg:           Col_Segment,
	table_offsets: [dynamic]int,
	derived_off:   int,
	grouped:       bool,
}

@(private)
work_frame_destroy :: proc(wf: ^Work_Frame) {
	col_seg_destroy(&wf.seg, context.temp_allocator)
	delete(wf.schema)
	delete(wf.table_offsets)
}

@(private)
resolve_col_idx :: #force_inline proc(wf: ^Work_Frame, e: ^loki.QExpr) -> int {
	if e.table_idx >= 0 {
		return wf.table_offsets[e.table_idx] + e.col_idx
	}
	return wf.derived_off + e.col_idx
}

// ClickHouse-style granule zone-map pruning!
// Returns false if the granule is PROVEN to contain zero rows matching `e`.
@(private)
granule_can_match :: proc(seg: ^Col_Segment, gi: int, e: ^loki.QExpr, params: []CVal) -> bool {
	if e == nil || len(seg.granules) == 0 do return true
	if e.kind == .Binary && e.op == .AndAnd {
		return granule_can_match(seg, gi, e.a, params) && granule_can_match(seg, gi, e.b, params)
	}
	if e.kind == .Binary && e.a.kind == .Col && e.a.table_idx == 0 {
		ci := e.a.col_idx
		if ci < 0 || ci >= len(seg.granules) || gi >= len(seg.granules[ci]) do return true
		ck := seg.cols[ci].kind
		if ck != .Int64 && ck != .Float64 do return true

		rhs: CVal
		if e.b.kind == .Int_Lit {
			rhs = CVal{kind = .Int, i = e.b.ival}
		} else if e.b.kind == .Float_Lit {
			rhs = CVal{kind = .Float, f = e.b.fval}
		} else if e.b.kind == .Param {
			rhs = params[e.b.param_idx]
		} else {
			return true
		}

		gs := seg.granules[ci][gi]
		if ck == .Int64 && rhs.kind == .Int {
			v := rhs.i
			#partial switch e.op {
			case .Gt:   return gs.max_i > v
			case .GtEq: return gs.max_i >= v
			case .Lt:   return gs.min_i < v
			case .LtEq: return gs.min_i <= v
			case .EqEq: return v >= gs.min_i && v <= gs.max_i
			}
		} else if rhs.kind == .Float || rhs.kind == .Int {
			v := rhs.f if rhs.kind == .Float else f64(rhs.i)
			#partial switch e.op {
			case .Gt:   return gs.max_f > v
			case .GtEq: return gs.max_f >= v
			case .Lt:   return gs.min_f < v
			case .LtEq: return gs.min_f <= v
			case .EqEq: return v >= gs.min_f && v <= gs.max_f
			}
		}
	}
	return true
}

// Evaluates a QExpr on row `r` of a Work_Frame.
@(private)
eval_qexpr_col :: proc(wf: ^Work_Frame, row: int, e: ^loki.QExpr, params: []CVal) -> CVal {
	switch e.kind {
	case .Col:
		ci := resolve_col_idx(wf, e)
		return cval_from_col(&wf.seg.cols[ci], row)
	case .Param:     return params[e.param_idx]
	case .Int_Lit:   return CVal{kind = .Int, i = e.ival}
	case .Float_Lit: return CVal{kind = .Float, f = e.fval}
	case .Bool_Lit:  return CVal{kind = .Bool, b = e.bval}
	case .Str_Lit:   return CVal{kind = .Str, s = e.sval}
	case .Null_Lit:  return CVal{kind = .Null}
	case .Unary:
		v := eval_qexpr_col(wf, row, e.a, params)
		#partial switch e.op {
		case .Minus:
			if v.kind == .Float do return CVal{kind = .Float, f = -v.f}
			return CVal{kind = .Int, i = -v.i}
		case .Bang:
			return CVal{kind = .Bool, b = !v.b}
		case .Tilde:
			return CVal{kind = .Int, i = ~v.i}
		}
	case .Like:
		v := eval_qexpr_col(wf, row, e.a, params)
		return CVal{kind = .Bool, b = loki.glob_match_text(e.sval, v.s, e.bval)}
	case .Binary:
		if e.op == .AndAnd {
			lv := eval_qexpr_col(wf, row, e.a, params)
			if !lv.b do return CVal{kind = .Bool, b = false}
			return eval_qexpr_col(wf, row, e.b, params)
		}
		if e.op == .OrOr {
			lv := eval_qexpr_col(wf, row, e.a, params)
			if lv.b do return CVal{kind = .Bool, b = true}
			return eval_qexpr_col(wf, row, e.b, params)
		}
		lv := eval_qexpr_col(wf, row, e.a, params)
		rv := eval_qexpr_col(wf, row, e.b, params)
		#partial switch e.op {
		case .EqEq: return CVal{kind = .Bool, b = cval_cmp(lv, rv) == 0}
		case .NotEq:return CVal{kind = .Bool, b = cval_cmp(lv, rv) != 0}
		case .Lt:   return CVal{kind = .Bool, b = cval_cmp(lv, rv) < 0}
		case .LtEq: return CVal{kind = .Bool, b = cval_cmp(lv, rv) <= 0}
		case .Gt:   return CVal{kind = .Bool, b = cval_cmp(lv, rv) > 0}
		case .GtEq: return CVal{kind = .Bool, b = cval_cmp(lv, rv) >= 0}
		case .Plus:
			if lv.kind == .Str && rv.kind == .Str {
				return CVal{kind = .Str, s = strings.concatenate({lv.s, rv.s}, context.temp_allocator)}
			}
			if lv.kind == .Float || rv.kind == .Float {
				return CVal{kind = .Float, f = (lv.f if lv.kind == .Float else f64(lv.i)) + (rv.f if rv.kind == .Float else f64(rv.i))}
			}
			return CVal{kind = .Int, i = lv.i + rv.i}
		case .Minus:
			if lv.kind == .Float || rv.kind == .Float {
				return CVal{kind = .Float, f = (lv.f if lv.kind == .Float else f64(lv.i)) - (rv.f if rv.kind == .Float else f64(rv.i))}
			}
			return CVal{kind = .Int, i = lv.i - rv.i}
		case .Star:
			if lv.kind == .Float || rv.kind == .Float {
				return CVal{kind = .Float, f = (lv.f if lv.kind == .Float else f64(lv.i)) * (rv.f if rv.kind == .Float else f64(rv.i))}
			}
			return CVal{kind = .Int, i = lv.i * rv.i}
		case .Slash:
			if lv.kind == .Float || rv.kind == .Float {
				d := rv.f if rv.kind == .Float else f64(rv.i)
				return CVal{kind = .Float, f = (lv.f if lv.kind == .Float else f64(lv.i)) / d if d != 0 else 0}
			}
			return CVal{kind = .Int, i = lv.i / rv.i if rv.i != 0 else 0}
		case .Percent:
			if lv.kind == .Float || rv.kind == .Float {
				d := rv.f if rv.kind == .Float else f64(rv.i)
				return CVal{kind = .Float, f = math.mod(lv.f if lv.kind == .Float else f64(lv.i), d) if d != 0 else 0}
			}
			return CVal{kind = .Int, i = lv.i % rv.i if rv.i != 0 else 0}
		case .Amp:   return CVal{kind = .Int, i = lv.i & rv.i}
		case .Pipe:  return CVal{kind = .Int, i = lv.i | rv.i}
		case .Caret: return CVal{kind = .Int, i = lv.i ~ rv.i}
		case .Shl:   return CVal{kind = .Int, i = lv.i << u64(rv.i)}
		case .Shr:   return CVal{kind = .Int, i = lv.i >> u64(rv.i)}
		}
	case .Bucket:
		lv := eval_qexpr_col(wf, row, e.a, params)
		rv := eval_qexpr_col(wf, row, e.b, params)
		if lv.kind == .Float || rv.kind == .Float {
			fv := lv.f if lv.kind == .Float else f64(lv.i)
			sv := rv.f if rv.kind == .Float else f64(rv.i)
			if sv == 0 do return CVal{kind = .Float, f = 0}
			return CVal{kind = .Float, f = math.floor(fv / sv) * sv}
		}
		if rv.i == 0 do return CVal{kind = .Int, i = 0}
		return CVal{kind = .Int, i = lv.i - math.floor_mod(lv.i, rv.i)}
	case .Call:
		switch e.name {
		case "lower":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Str, s = strings.to_lower(v.s, context.temp_allocator)}
		case "upper":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Str, s = strings.to_upper(v.s, context.temp_allocator)}
		case "len":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Int, i = i64(len(v.s) if v.kind == .Str else len(v.bin))}
		case "abs":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Float, f = abs(v.f if v.kind == .Float else f64(v.i))}
		case "iabs":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Int, i = abs(v.i)}
		case "floor":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Float, f = math.floor(v.f if v.kind == .Float else f64(v.i))}
		case "ceil":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Float, f = math.ceil(v.f if v.kind == .Float else f64(v.i))}
		case "round":
			v := eval_qexpr_col(wf, row, e.args[0], params)
			return CVal{kind = .Float, f = math.round(v.f if v.kind == .Float else f64(v.i))}
		case "min", "imin":
			a := eval_qexpr_col(wf, row, e.args[0], params)
			b := eval_qexpr_col(wf, row, e.args[1], params)
			return a if cval_cmp(a, b) <= 0 else b
		case "max", "imax":
			a := eval_qexpr_col(wf, row, e.args[0], params)
			b := eval_qexpr_col(wf, row, e.args[1], params)
			return a if cval_cmp(a, b) >= 0 else b
		case "clamp":
			x := eval_qexpr_col(wf, row, e.args[0], params)
			lo := eval_qexpr_col(wf, row, e.args[1], params)
			hi := eval_qexpr_col(wf, row, e.args[2], params)
			if cval_cmp(x, lo) < 0 do return lo
			if cval_cmp(x, hi) > 0 do return hi
			return x
		}
	case .Agg, .Struct_Lit:
	}
	return {}
}

// Helper: scans a list of segments into a Work_Frame, applying optional first
// `where` predicate with ClickHouse granule zone-map pruning!
@(private)
scan_segments_into_frame :: proc(
	schema: []Col_Field,
	segs: []^Col_Segment,
	pushdown_where: ^loki.QExpr,
	params: []CVal,
	pruned_count: ^int,
) -> Work_Frame {
	wf := Work_Frame{
		schema        = make([dynamic]Col_Field, 0, len(schema) + 4, context.temp_allocator),
		table_offsets = make([dynamic]int, 0, 4, context.temp_allocator),
	}
	append(&wf.schema, ..schema)
	append(&wf.table_offsets, 0)
	wf.derived_off = len(schema)

	col_seg_init(&wf.seg, wf.schema[:], 256, context.temp_allocator)

	// Temporary single-segment wrapper for evaluating pushdown_where directly on source columns.
	tmp_wf := Work_Frame{
		schema        = wf.schema,
		table_offsets = wf.table_offsets,
		derived_off   = len(schema),
	}

	sel := make([dynamic]int, 0, GRANULE_SIZE, context.temp_allocator)
	for seg in segs {
		if seg.n_rows == 0 do continue
		tmp_wf.seg = seg^
		if pushdown_where == nil {
			for r in 0 ..< seg.n_rows {
				for ci in 0 ..< len(schema) do col_buf_push_copy(&wf.seg.cols[ci], &seg.cols[ci], r, context.temp_allocator)
			}
			wf.seg.n_rows += seg.n_rows
			continue
		}

		n_g := (seg.n_rows + GRANULE_SIZE - 1) / GRANULE_SIZE
		for gi in 0 ..< n_g {
			if len(seg.granules) > 0 && !granule_can_match(seg, gi, pushdown_where, params) {
				if pruned_count != nil do pruned_count^ += 1
				continue
			}
			lo := gi * GRANULE_SIZE
			hi := min(lo + GRANULE_SIZE, seg.n_rows)
			clear(&sel)
			for r in lo ..< hi {
				if eval_qexpr_col(&tmp_wf, r, pushdown_where, params).b {
					append(&sel, r)
				}
			}
			for r in sel {
				for ci in 0 ..< len(schema) do col_buf_push_copy(&wf.seg.cols[ci], &seg.cols[ci], r, context.temp_allocator)
			}
			wf.seg.n_rows += len(sel)
		}
	}
	return wf
}

@(private="file", thread_local)
col_order_keys: [][]CVal
@(private="file", thread_local)
col_order_desc: []bool

@(private)
run_column_table_query :: proc(vm: ^loki.VM, plan: ^loki.Query_Plan, sources, params: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)

	t, ok := get_col_table_locked(vm, sources[0])
	if !ok do return loki.vm_fail(vm, .Closed, "column table is closed")

	segs := make([dynamic]^Col_Segment, 0, len(t.segments) + 1, context.temp_allocator)
	for i in 0 ..< len(t.segments) do append(&segs, &t.segments[i])
	if t.hot.n_rows > 0 do append(&segs, &t.hot)

	t.last_pruned = 0
	return run_column_engine(vm, plan, t.schema, segs[:], sources, params, &t.last_pruned)
}

@(private)
run_batch_query :: proc(vm: ^loki.VM, plan: ^loki.Query_Plan, sources, params: []loki.Value) -> loki.Value {
	sync.mutex_lock(&col_mu)
	defer sync.mutex_unlock(&col_mu)

	b, ok := get_batch_locked(vm, sources[0])
	if !ok do return loki.vm_fail(vm, .Closed, "batch is closed")

	segs := [1]^Col_Segment{&b.seg}
	return run_column_engine(vm, plan, b.schema, segs[:], sources, params, nil)
}

@(private)
run_column_engine :: proc(
	vm:           ^loki.VM,
	plan:         ^loki.Query_Plan,
	schema:       []Col_Field,
	segs:         []^Col_Segment,
	sources:      []loki.Value,
	loki_params:  []loki.Value,
	pruned_count: ^int,
) -> loki.Value {
	cparams := make([]CVal, len(loki_params), context.temp_allocator)
	for v, i in loki_params do cparams[i] = cval_from_loki(v)

	// Push down the first leading `Where` stage directly into segment scan for
	// ClickHouse granule zone-map pruning!
	first_stage := 0
	pushdown: ^loki.QExpr
	if len(plan.stages) > 0 && plan.stages[0].kind == .Where {
		pushdown = plan.stages[0].expr
		first_stage = 1
	}

	wf := scan_segments_into_frame(schema, segs, pushdown, cparams, pruned_count)

	// Collect any trailing Set_Op stages to apply after projection.
	set_ops := make([dynamic]loki.Query_Stage, context.temp_allocator)
	has_select := false

	for si in first_stage ..< len(plan.stages) {
		st := plan.stages[si]
		switch st.kind {
		case .Where:
			sel := make([dynamic]int, 0, wf.seg.n_rows, context.temp_allocator)
			for r in 0 ..< wf.seg.n_rows {
				if eval_qexpr_col(&wf, r, st.expr, cparams).b do append(&sel, r)
			}
			nseg: Col_Segment
			col_seg_init(&nseg, wf.schema[:], len(sel), context.temp_allocator)
			for r in sel {
				for ci in 0 ..< len(wf.schema) do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], r, context.temp_allocator)
			}
			nseg.n_rows = len(sel)
			wf.seg = nseg

		case .Join:
			// Load right-hand ColumnTable or Batch into a temporary segment.
			r_schema: []Col_Field
			r_segs := make([dynamic]^Col_Segment, context.temp_allocator)
			if rt, rok := get_col_table_locked(vm, sources[st.source_idx]); rok {
				r_schema = rt.schema
				for i in 0 ..< len(rt.segments) do append(&r_segs, &rt.segments[i])
				if rt.hot.n_rows > 0 do append(&r_segs, &rt.hot)
			} else if rb, bok := get_batch_locked(vm, sources[st.source_idx]); bok {
				r_schema = rb.schema
				append(&r_segs, &rb.seg)
			} else {
				return loki.vm_fail(vm, .Closed, "joined columnar table or batch is closed")
			}

			rwf := scan_segments_into_frame(r_schema, r_segs[:], nil, cparams, nil)
			left_cols := len(wf.schema)
			right_cols := len(r_schema)
			new_tidx := len(wf.table_offsets)

			// Build combined schema
			new_schema := make([dynamic]Col_Field, 0, left_cols + right_cols, context.temp_allocator)
			append(&new_schema, ..wf.schema[:])
			append(&new_schema, ..r_schema)
			new_offsets := make([dynamic]int, 0, len(wf.table_offsets) + 1, context.temp_allocator)
			append(&new_offsets, ..wf.table_offsets[:])
			append(&new_offsets, left_cols)

			// Detect equi-join `left_col == right_col` for O(N + M) hash join!
			use_hash := false
			l_expr, r_expr: ^loki.QExpr
			if st.expr.kind == .Binary && st.expr.op == .EqEq {
				if st.expr.a.kind == .Col && st.expr.b.kind == .Col {
					if st.expr.a.table_idx < new_tidx && st.expr.b.table_idx == new_tidx {
						use_hash = true; l_expr = st.expr.a; r_expr = st.expr.b
					} else if st.expr.b.table_idx < new_tidx && st.expr.a.table_idx == new_tidx {
						use_hash = true; l_expr = st.expr.b; r_expr = st.expr.a
					}
				}
			}

			nseg: Col_Segment
			col_seg_init(&nseg, new_schema[:], wf.seg.n_rows, context.temp_allocator)

			if use_hash {
				// Build hash table on right-hand join key
				r_ci := r_expr.col_idx
				hm := make(map[u64][dynamic]int, max(16, rwf.seg.n_rows), context.temp_allocator)
				for rr in 0 ..< rwf.seg.n_rows {
					kv := cval_from_col(&rwf.seg.cols[r_ci], rr)
					h := cval_hash(kv)
					lst := hm[h]
					append(&lst, rr)
					hm[h] = lst
				}
				l_ci := resolve_col_idx(&wf, l_expr)
				for lr in 0 ..< wf.seg.n_rows {
					lkv := cval_from_col(&wf.seg.cols[l_ci], lr)
					h := cval_hash(lkv)
					matched := false
					if cands, ok := hm[h]; ok {
						for rr in cands {
							rkv := cval_from_col(&rwf.seg.cols[r_ci], rr)
							if cval_cmp(lkv, rkv) == 0 {
								matched = true
								for ci in 0 ..< left_cols do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], lr, context.temp_allocator)
								for ci in 0 ..< right_cols do col_buf_push_copy(&nseg.cols[left_cols + ci], &rwf.seg.cols[ci], rr, context.temp_allocator)
								nseg.n_rows += 1
							}
						}
					}
					if st.left_join && !matched {
						for ci in 0 ..< left_cols do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], lr, context.temp_allocator)
						for ci in 0 ..< right_cols do col_buf_push_zero(&nseg.cols[left_cols + ci], context.temp_allocator)
						nseg.n_rows += 1
					}
				}
			} else {
				// General predicate fallback
				probe := Work_Frame{schema = new_schema, table_offsets = new_offsets, derived_off = left_cols + right_cols}
				col_seg_init(&probe.seg, new_schema[:], 1, context.temp_allocator)
				probe.seg.n_rows = 1
				for lr in 0 ..< wf.seg.n_rows {
					matched := false
					for rr in 0 ..< rwf.seg.n_rows {
						for ci in 0 ..< left_cols {
							clear_col_1(&probe.seg.cols[ci])
							col_buf_push_copy(&probe.seg.cols[ci], &wf.seg.cols[ci], lr, context.temp_allocator)
						}
						for ci in 0 ..< right_cols {
							clear_col_1(&probe.seg.cols[left_cols + ci])
							col_buf_push_copy(&probe.seg.cols[left_cols + ci], &rwf.seg.cols[ci], rr, context.temp_allocator)
						}
						if eval_qexpr_col(&probe, 0, st.expr, cparams).b {
							matched = true
							for ci in 0 ..< left_cols do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], lr, context.temp_allocator)
							for ci in 0 ..< right_cols do col_buf_push_copy(&nseg.cols[left_cols + ci], &rwf.seg.cols[ci], rr, context.temp_allocator)
							nseg.n_rows += 1
						}
					}
					if st.left_join && !matched {
						for ci in 0 ..< left_cols do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], lr, context.temp_allocator)
						for ci in 0 ..< right_cols do col_buf_push_zero(&nseg.cols[left_cols + ci], context.temp_allocator)
						nseg.n_rows += 1
					}
				}
			}
			wf.schema = new_schema
			wf.table_offsets = new_offsets
			wf.derived_off = len(wf.schema)
			wf.seg = nseg

		case .Derive:
			old_n := len(wf.seg.cols)
			new_cols := make([]Col_Buf, old_n + len(st.derived), context.temp_allocator)
			copy(new_cols[:old_n], wf.seg.cols)
			wf.seg.cols = new_cols
			for d, di in st.derived {
				ck, _ := col_kind_from_type(d.type)
				append(&wf.schema, Col_Field{name = d.name, kind = ck, type = d.type})
				cb := &wf.seg.cols[old_n + di]
				col_buf_init(cb, ck, wf.seg.n_rows, context.temp_allocator)
				for r in 0 ..< wf.seg.n_rows {
					cval_push_buf(cb, eval_qexpr_col(&wf, r, d.expr, cparams), context.temp_allocator)
				}
			}

		case .Group:
			CAgg :: struct {
				count:   i64,
				sum_i:   i64,
				sum_f:   f64,
				min_v:   CVal,
				max_v:   CVal,
				has_val: bool,
				stat:    loki.Stat_Acc,
				seen:    map[u64][dynamic]CVal, // count_distinct
			}
			CBucket :: struct {
				keys: []CVal,
				accs: []CAgg,
			}
			nk := len(st.group_keys)
			na := len(st.aggs)
			buckets := make([dynamic]CBucket, context.temp_allocator)
			hm := make(map[u64][dynamic]int, 32, context.temp_allocator)

			if nk == 0 && wf.seg.n_rows == 0 {
				append(&buckets, CBucket{accs = make([]CAgg, na, context.temp_allocator)})
			}

			for r in 0 ..< wf.seg.n_rows {
				kv := make([]CVal, nk, context.temp_allocator)
				h: u64 = 0xcbf29ce484222325
				for gk, ki in st.group_keys {
					kv[ki] = eval_qexpr_col(&wf, r, gk.expr, cparams)
					h ~= cval_hash(kv[ki]) + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)
				}
				bi := -1
				if cands, ok := hm[h]; ok {
					for ci in cands {
						eq := true
						for ki in 0 ..< nk {
							if cval_cmp(buckets[ci].keys[ki], kv[ki]) != 0 { eq = false; break }
						}
						if eq { bi = ci; break }
					}
				}
				if bi < 0 {
					bi = len(buckets)
					append(&buckets, CBucket{keys = kv, accs = make([]CAgg, na, context.temp_allocator)})
					lst := hm[h]
					append(&lst, bi)
					hm[h] = lst
				}
				b := &buckets[bi]
				for ag, ai in st.aggs {
					acc := &b.accs[ai]
					if ag.op == .Count {
						acc.count += 1
						continue
					}
					av := eval_qexpr_col(&wf, r, ag.expr, cparams)
					if av.kind == .Null do continue
					if ag.op == .Count_Distinct {
						if acc.seen == nil do acc.seen = make(map[u64][dynamic]CVal, 16, context.temp_allocator)
						h := cval_hash(av)
						vals := acc.seen[h]
						if vals == nil do vals = make([dynamic]CVal, 0, 1, context.temp_allocator)
						known := false
						for v in vals do known ||= cval_cmp(v, av) == 0
						if known do continue
						append(&vals, av)
						acc.seen[h] = vals
					}
					acc.count += 1
					switch ag.op {
					case .Count, .Count_Distinct:
					case .Stddev, .Variance, .Median, .Quantile, .Corr:
						y: f64
						#partial switch ag.op {
						case .Quantile: y = loki.as_float(loki_params[ag.param_idx])
						case .Corr:
							yv := eval_qexpr_col(&wf, r, ag.expr2, cparams)
							y = cval_number(yv)
						}
						if acc.stat.values == nil do acc.stat.values = make([dynamic]f64, context.temp_allocator)
						loki.stat_add(&acc.stat, ag.op, cval_number(av), y)
					case .Sum, .Avg:
						if av.kind == .Float do acc.sum_f += av.f
						else { acc.sum_i += i64(av.b) if av.kind == .Bool else av.i; acc.sum_f += cval_number(av) }
					case .Min:
						if !acc.has_val || cval_cmp(av, acc.min_v) < 0 { acc.min_v = av; acc.has_val = true }
					case .Max:
						if !acc.has_val || cval_cmp(av, acc.max_v) > 0 { acc.max_v = av; acc.has_val = true }
					}
				}
			}

			new_schema := make([dynamic]Col_Field, 0, nk + na, context.temp_allocator)
			for gk in st.group_keys {
				ck, _ := col_kind_from_type(gk.type)
				append(&new_schema, Col_Field{name = gk.name, kind = ck, type = gk.type})
			}
			for ag in st.aggs {
				ck, _ := col_kind_from_type(ag.type)
				append(&new_schema, Col_Field{name = ag.name, kind = ck, type = ag.type})
			}
			nseg: Col_Segment
			col_seg_init(&nseg, new_schema[:], len(buckets), context.temp_allocator)
			for &b in buckets {
				for ki in 0 ..< nk do cval_push_buf(&nseg.cols[ki], b.keys[ki], context.temp_allocator)
				for ag, ai in st.aggs {
					acc := &b.accs[ai]
					cv: CVal
					switch ag.op {
					case .Count, .Count_Distinct: cv = CVal{kind = .Int, i = acc.count}
					case .Stddev, .Variance, .Median, .Quantile, .Corr:
						cv = CVal{kind = .Float, f = loki.stat_result(&acc.stat, ag.op)}
					case .Sum:
						cv = CVal{kind = .Float, f = acc.sum_f} if ag.type.kind == .Float else CVal{kind = .Int, i = acc.sum_i}
					case .Avg:
						cv = CVal{kind = .Float, f = acc.sum_f / f64(acc.count) if acc.count > 0 else 0}
					case .Min:
						cv = acc.min_v if acc.has_val else CVal{}
					case .Max:
						cv = acc.max_v if acc.has_val else CVal{}
					}
					cval_push_buf(&nseg.cols[nk + ai], cv, context.temp_allocator)
				}
			}
			nseg.n_rows = len(buckets)
			wf.schema = new_schema
			clear(&wf.table_offsets)
			wf.derived_off = 0
			wf.grouped = true
			wf.seg = nseg

		case .Distinct:
			nk := len(st.dist_exprs) if len(st.dist_exprs) > 0 else len(wf.schema)
			seen := make([dynamic][]CVal, context.temp_allocator)
			hm := make(map[u64][dynamic]int, 32, context.temp_allocator)
			sel := make([dynamic]int, 0, wf.seg.n_rows, context.temp_allocator)
			for r in 0 ..< wf.seg.n_rows {
				kv := make([]CVal, nk, context.temp_allocator)
				h: u64 = 0xcbf29ce484222325
				if len(st.dist_exprs) > 0 {
					for de, i in st.dist_exprs {
						kv[i] = eval_qexpr_col(&wf, r, de, cparams)
						h ~= cval_hash(kv[i]) + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)
					}
				} else {
					for ci in 0 ..< len(wf.schema) {
						kv[ci] = cval_from_col(&wf.seg.cols[ci], r)
						h ~= cval_hash(kv[ci]) + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)
					}
				}
				dup := false
				if cands, ok := hm[h]; ok {
					for ci in cands {
						eq := true
						for i in 0 ..< nk {
							if cval_cmp(seen[ci][i], kv[i]) != 0 { eq = false; break }
						}
						if eq { dup = true; break }
					}
				}
				if !dup {
					idx := len(seen)
					append(&seen, kv)
					lst := hm[h]
					append(&lst, idx)
					hm[h] = lst
					append(&sel, r)
				}
			}
			nseg: Col_Segment
			col_seg_init(&nseg, wf.schema[:], len(sel), context.temp_allocator)
			for r in sel {
				for ci in 0 ..< len(wf.schema) do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], r, context.temp_allocator)
			}
			nseg.n_rows = len(sel)
			wf.seg = nseg

		case .Order:
			n := wf.seg.n_rows
			if n > 1 {
				keys := make([][]CVal, n, context.temp_allocator)
				descs := make([]bool, len(st.orders), context.temp_allocator)
				for ot, i in st.orders do descs[i] = ot.desc
				for r in 0 ..< n {
					ks := make([]CVal, len(st.orders), context.temp_allocator)
					for ot, i in st.orders do ks[i] = eval_qexpr_col(&wf, r, ot.expr, cparams)
					keys[r] = ks
				}
				perm := make([]int, n, context.temp_allocator)
				for i in 0 ..< n do perm[i] = i
				col_order_keys = keys
				col_order_desc = descs
				slice.sort_by(perm, proc(a, b: int) -> bool {
					for desc, i in col_order_desc {
						c := cval_cmp(col_order_keys[a][i], col_order_keys[b][i])
						if c != 0 do return c > 0 if desc else c < 0
					}
					return a < b
				})
				nseg: Col_Segment
				col_seg_init(&nseg, wf.schema[:], n, context.temp_allocator)
				for r in perm {
					for ci in 0 ..< len(wf.schema) do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], r, context.temp_allocator)
				}
				nseg.n_rows = n
				wf.seg = nseg
			}

		case .Skip:
			sk := int(loki.as_int(loki_params[st.param_idx]))
			if sk > 0 {
				if sk >= wf.seg.n_rows {
					nseg: Col_Segment
					col_seg_init(&nseg, wf.schema[:], 0, context.temp_allocator)
					wf.seg = nseg
				} else {
					n := wf.seg.n_rows - sk
					nseg: Col_Segment
					col_seg_init(&nseg, wf.schema[:], n, context.temp_allocator)
					for r in sk ..< wf.seg.n_rows {
						for ci in 0 ..< len(wf.schema) do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], r, context.temp_allocator)
					}
					nseg.n_rows = n
					wf.seg = nseg
				}
			}

		case .Take:
			tk := int(loki.as_int(loki_params[st.param_idx]))
			if tk < 0 do tk = 0
			if tk < wf.seg.n_rows {
				nseg: Col_Segment
				col_seg_init(&nseg, wf.schema[:], tk, context.temp_allocator)
				for r in 0 ..< tk {
					for ci in 0 ..< len(wf.schema) do col_buf_push_copy(&nseg.cols[ci], &wf.seg.cols[ci], r, context.temp_allocator)
				}
				nseg.n_rows = tk
				wf.seg = nseg
			}

		case .Select:
			has_select = true
			se := st.expr
			if se.kind == .Struct_Lit {
				out_schema, err := schema_from_type(se.type, context.temp_allocator)
				if err != "" do return loki.vm_fail(vm, .Invalid, "column select: %s", err)
				nseg: Col_Segment
				col_seg_init(&nseg, out_schema, wf.seg.n_rows, context.temp_allocator)
				for r in 0 ..< wf.seg.n_rows {
					for ae, fi in se.args {
						cval_push_buf(&nseg.cols[fi], eval_qexpr_col(&wf, r, ae, cparams), context.temp_allocator)
					}
				}
				nseg.n_rows = wf.seg.n_rows
				clear(&wf.schema)
				append(&wf.schema, ..out_schema)
				wf.seg = nseg
			} else if se.kind == .Col && se.col_idx == -1 && se.type.kind == .Struct {
				off := wf.table_offsets[se.table_idx]
				nf := len(se.type.fields)
				out_schema := make([dynamic]Col_Field, 0, nf, context.temp_allocator)
				append(&out_schema, ..wf.schema[off : off + nf])
				nseg: Col_Segment
				col_seg_init(&nseg, out_schema[:], wf.seg.n_rows, context.temp_allocator)
				for r in 0 ..< wf.seg.n_rows {
					for fi in 0 ..< nf do col_buf_push_copy(&nseg.cols[fi], &wf.seg.cols[off + fi], r, context.temp_allocator)
				}
				nseg.n_rows = wf.seg.n_rows
				wf.schema = out_schema
				wf.seg = nseg
			} else {
				ck, _ := col_kind_from_type(se.type)
				out_schema := make([dynamic]Col_Field, 1, context.temp_allocator)
				out_schema[0] = Col_Field{name = "value", kind = ck, type = se.type}
				nseg: Col_Segment
				col_seg_init(&nseg, out_schema[:], wf.seg.n_rows, context.temp_allocator)
				for r in 0 ..< wf.seg.n_rows {
					cval_push_buf(&nseg.cols[0], eval_qexpr_col(&wf, r, se, cparams), context.temp_allocator)
				}
				nseg.n_rows = wf.seg.n_rows
				wf.schema = out_schema
				wf.seg = nseg
			}
			clear(&wf.table_offsets)
			append(&wf.table_offsets, 0)
			wf.derived_off = len(wf.schema)

		case .Set_Op:
			append(&set_ops, st)

		case .To_Batch:
		}
	}

	// Zero-copy batch return (`|> to_batch`) — NO Loki struct allocations!
	if plan.to_batch {
		n_out_cols := len(wf.schema)
		if !has_select && plan.out_elem.kind == .Struct {
			n_out_cols = len(plan.out_elem.fields)
		}
		heap_schema := clone_schema(wf.schema[:n_out_cols], runtime.heap_allocator())
		heap_seg: Col_Segment
		col_seg_init(&heap_seg, heap_schema, wf.seg.n_rows, runtime.heap_allocator())
		for r in 0 ..< wf.seg.n_rows {
			for ci in 0 ..< n_out_cols do col_buf_push_copy(&heap_seg.cols[ci], &wf.seg.cols[ci], r, runtime.heap_allocator())
		}
		heap_seg.n_rows = wf.seg.n_rows
		col_seg_build_granules(&heap_seg, runtime.heap_allocator())
		return register_batch_locked(vm, heap_schema, heap_seg, plan.out_elem)
	}

	// Hydrate final Loki slice `Out[]`
	out_t := plan.out_elem
	items := make([dynamic]loki.Value, 0, wf.seg.n_rows, context.temp_allocator)
	if out_t.kind == .Struct {
		fvals := make([]loki.Value, len(out_t.fields), context.temp_allocator)
		for r in 0 ..< wf.seg.n_rows {
			for f, fi in out_t.fields {
				cv := cval_from_col(&wf.seg.cols[fi], r)
				fvals[fi] = cval_to_loki(vm, cv, f.type)
			}
			append(&items, loki.vm_make_struct_values(vm, out_t, fvals))
		}
	} else {
		for r in 0 ..< wf.seg.n_rows {
			cv := cval_from_col(&wf.seg.cols[0], r)
			append(&items, cval_to_loki(vm, cv, out_t))
		}
	}

	if len(set_ops) > 0 {
		for sop in set_ops {
			rhs_src := sources[sop.source_idx]
			nr := loki.slice_len(rhs_src)
			rhs_vals := make([]loki.Value, nr, context.temp_allocator)
			for ri in 0 ..< nr do rhs_vals[ri] = loki.slice_get(rhs_src, ri)
			apply_set_op_values(vm, &items, rhs_vals, sop.set_op)
			for rv in rhs_vals do loki.vm_release(vm, rv)
		}
	}

	return loki.vm_new_slice_type(vm, out_t, items[:])
}

@(private="file")
clear_col_1 :: proc(cb: ^Col_Buf) {
	switch cb.kind {
	case .Int64:       clear(&cb.ints)
	case .Float64:     clear(&cb.floats)
	case .Bool:        clear(&cb.bools)
	case .Dict_String: clear(&cb.dict_ids)
	case .Binary:      clear(&cb.bins)
	}
}
