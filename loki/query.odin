package loki

import "core:math"
import "core:slice"
import "core:strings"

// ---------------------------------------------------------------------------
// Query Plan IR & In-Memory Execution Engine
// ---------------------------------------------------------------------------
//
// A compiled `from ... |> ...` pipeline becomes a Query_Plan owned by the
// Program's arena. Two execution paths share this single IR:
//
//   1. In-memory (`T[]` slices): stages hold compiled closure indices into
//      `params[]` (so arbitrary Loki expressions, methods and outer captures
//      all work), and `execute_query_inmem` runs the relational operators
//      natively in Odin.
//   2. Registered backends (`data.Table<T>`, `data.ColumnTable<T>`,
//      `data.Batch<T>`): stages hold portable `^QExpr` expression trees plus
//      captured scalar `params[]`. At runtime, `execute_query` dispatches to
//      `plan.backend` (SQLite compiles to parameterized SQL; ColumnTable runs
//      vectorized in Odin over Arrow-aligned columns).

Query_Backend_Proc :: #type proc(
	vm:      ^VM,
	plan:    ^Query_Plan,
	sources: []Value, // sources[0] = primary `from`, sources[1..] = join / set-op sources
	params:  []Value, // evaluated outer expressions (bind parameters)
) -> Value

QExpr_Kind :: enum u8 {
	Col,        // column reference (table_idx, alias, name, col_idx)
	Param,      // outer Loki expression evaluated into params[param_idx]
	Int_Lit,
	Float_Lit,
	Bool_Lit,
	Str_Lit,
	Null_Lit,
	Unary,      // op: .Minus, .Bang, .Tilde
	Binary,     // op: arithmetic / comparison / boolean / bitwise
	Like,       // bval: case-insensitive (ilike), sval: glob pattern
	Agg,        // agg: which one, a: inner expr (nil for count()), b: the second of corr and quantile
	Bucket,     // bucket(a, b): floor(a / b) * b
	Call,       // scalar builtins: lower, upper, len, abs, iabs, floor, ceil, round, min, max, imin, imax, clamp
	Struct_Lit, // type: target struct, args: one expr per field in declaration order
}

Query_Set_Kind :: enum u8 {
	Union,
	Union_All,
	Intersect,
	Except,
}

QExpr :: struct {
	kind:      QExpr_Kind,
	type:      ^Type,
	op:        Tok,
	agg:       Query_Agg_Op,
	table_idx: int,     // 0 = primary, 1+ = join, -1 = derived / grouped column
	col_idx:   int,     // field index in struct, or slot index in derived/grouped row
	param_idx: int,     // index in runtime params[]
	alias:     string,  // table alias ("c", "o", or "")
	name:      string,  // column name or builtin call name
	ival:      i64,
	fval:      f64,
	bval:      bool,
	sval:      string,
	a, b:      ^QExpr,
	args:      []^QExpr,
}

Query_Named_Expr :: struct {
	name:   string,
	type:   ^Type,
	expr:   ^QExpr, // backend path
	fn_idx: int,    // in-memory path: index of closure in params[] (-1 if unused)
}

Query_Group_Key :: struct {
	name:      string, // bare name ("name")
	full_name: string, // qualified name if any ("c.name")
	type:      ^Type,
	expr:      ^QExpr,
	fn_idx:    int,
}

Query_Agg_Spec :: struct {
	name:   string,
	op:     Query_Agg_Op,
	type:   ^Type,
	expr:   ^QExpr, // nil for count()
	fn_idx: int,    // -1 for count()
	// corr(x, y): the second column
	expr2:   ^QExpr,
	fn2_idx: int,
	// quantile(x, q): where q is among the parameters
	param_idx: int,
}

Query_Order_Term :: struct {
	expr:   ^QExpr,
	fn_idx: int,
	desc:   bool,
}

Query_Stage_Kind :: enum u8 {
	Where,
	Join,
	Derive,
	Group,
	Distinct,
	Order,
	Skip,
	Take,
	Select,
	Set_Op,
	To_Batch,
}

Query_Stage :: struct {
	kind:       Query_Stage_Kind,
	// Where / Select / Skip / Take
	expr:       ^QExpr,
	fn_idx:     int,
	param_idx:  int, // for Skip / Take integer expressions
	// Join
	left_join:  bool,
	source_idx: int,    // index in runtime sources[]
	alias:      string,
	right_type: ^Type,  // row type of joined source
	// Derive
	derived:    []Query_Named_Expr,
	// Group / Aggregate
	group_keys: []Query_Group_Key,
	aggs:       []Query_Agg_Spec,
	// Distinct
	dist_exprs: []^QExpr,
	dist_fns:   []int,
	// Order
	orders:     []Query_Order_Term,
	// Set_Op
	set_op:     Query_Set_Kind,
}

Query_Plan :: struct {
	index:        int,
	is_backend:   bool,
	backend_name: string, // e.g. "data.Table", "data.ColumnTable", "data.Batch"
	backend:      Query_Backend_Proc `image:"-"`,
	backend_safe: bool,

	source_alias: string,
	source_type:  ^Type, // row element type of primary source
	out_elem:     ^Type, // element type of output slice (or batch row type)
	out_type:     ^Type, // full return type (Out[], Out[]!, data.Batch<Out>!)
	to_batch:     bool,  // true when terminated with |> to_batch

	n_sources:    int,
	n_params:     int,
	stages:       []Query_Stage,
}

// ---------------------------------------------------------------------------
// Dispatch
// ---------------------------------------------------------------------------

@(private)
execute_query :: proc(vm: ^VM, plan: ^Query_Plan, sources, params: []Value) -> (Value, bool) {
	if plan.is_backend {
		if plan.backend == nil {
			vm_raise(vm, "no query backend registered for '%s'", plan.backend_name)
			return {}, false
		}
		if vm.is_worker && !plan.backend_safe {
			vm_raise(vm, "query backend '%s' can only run on the main thread", plan.backend_name)
			return {}, false
		}
		res := plan.backend(vm, plan, sources, params)
		if vm.failed do return {}, false
		return res, true
	}
	return execute_query_inmem(vm, plan, sources, params)
}

// ---------------------------------------------------------------------------
// In-memory slice query execution
// ---------------------------------------------------------------------------

@(private="file")
QRow :: []Value

@(private="file")
q_number :: proc(v: Value) -> f64 {
	#partial switch v.kind {
	case .Float: return v.f
	case .Bool:  return 1 if v.b else 0
	}
	return f64(v.i)
}

@(private="file")
free_rows :: proc(rows: ^[dynamic]QRow) {
	for r in rows {
		for v in r do release(v)
		delete(r)
	}
	delete(rows^)
}

@(private="file")
clone_row :: proc(r: QRow, extra := 0) -> QRow {
	nr := make([]Value, len(r) + extra)
	for v, i in r {
		retain(v)
		nr[i] = v
	}
	return nr
}

// Calls a compiled stage closure on the active VM without resetting vm.failed.
@(private)
call_qfn :: proc(vm: ^VM, fv: Value, args: []Value) -> (Value, bool) {
	if fv.kind != .Func {
		vm_raise(vm, "query internal error: stage function is null")
		return {}, false
	}
	fo := (^Func_Obj)(fv.obj)
	f := fo.func
	if vm.sp + len(args) + 257 >= len(vm.stack) {
		vm_raise(vm, "stack overflow")
		return {}, false
	}
	for a in args {
		retain(a)
		vm.stack[vm.sp] = a
		vm.sp += 1
	}
	closure: ^Func_Obj
	if f.n_captures > 0 {
		retain(fv)
		closure = fo
	}
	if !execute(vm, f, len(args), closure) do return {}, false
	return pop_v(vm), true
}

@(private="file", thread_local)
q_sort_terms: []Query_Order_Term

@(private="file")
execute_query_inmem :: proc(vm: ^VM, plan: ^Query_Plan, sources, params: []Value) -> (Value, bool) {
	context.allocator = vm.allocator
	if len(sources) == 0 || sources[0].kind != .Slice {
		return vm_new_slice_type(vm, plan.out_elem, nil), true
	}

	// Build initial rows: one slot per element of sources[0].
	n0 := slice_len(sources[0])
	rows := make([dynamic]QRow, 0, n0)
	defer free_rows(&rows)
	for i in 0 ..< n0 {
		r := make([]Value, 1)
		r[0] = slice_get(sources[0], i)
		append(&rows, r)
	}

	for st in plan.stages {
		switch st.kind {
		case .Where:
			fn_v := params[st.fn_idx]
			next := make([dynamic]QRow, 0, len(rows))
			for r in rows {
				res, ok := call_qfn(vm, fn_v, r)
				if !ok {
					free_rows(&next)
					return {}, false
				}
				keep := res.kind == .Bool && res.b
				release(res)
				if keep {
					append(&next, r)
				} else {
					for v in r do release(v)
					delete(r)
				}
			}
			delete(rows)
			rows = next

		case .Join:
			has_right := st.source_idx < len(sources) && sources[st.source_idx].kind == .Slice
			right_src := sources[st.source_idx] if has_right else Value{}
			n_right := slice_len(right_src) if has_right else 0
			fn_v := params[st.fn_idx]
			next := make([dynamic]QRow, 0, len(rows))
			arg_buf := make([dynamic]Value)
			defer delete(arg_buf)
			for r in rows {
				matched := false
				for ridx in 0 ..< n_right {
					ri := slice_get(right_src, ridx)
					clear(&arg_buf)
					append(&arg_buf, ..r)
					append(&arg_buf, ri)
					res, ok := call_qfn(vm, fn_v, arg_buf[:])
					if !ok {
						release(ri)
						free_rows(&next)
						return {}, false
					}
					hit := res.kind == .Bool && res.b
					release(res)
					if hit {
						matched = true
						nr := clone_row(r, 1)
						nr[len(r)] = ri
						append(&next, nr)
					} else {
						release(ri)
					}
				}
				if st.left_join && !matched {
					nr := clone_row(r, 1)
					nr[len(r)] = zero_value(st.right_type)
					append(&next, nr)
				}
			}
			free_rows(&rows)
			rows = next

		case .Derive:
			k := len(st.derived)
			next := make([dynamic]QRow, 0, len(rows))
			for r in rows {
				nr := clone_row(r, k)
				for d, di in st.derived {
					val, ok := call_qfn(vm, params[d.fn_idx], nr[:len(r) + di])
					if !ok {
						for v in nr do release(v)
						delete(nr)
						free_rows(&next)
						return {}, false
					}
					nr[len(r) + di] = val
				}
				append(&next, nr)
			}
			free_rows(&rows)
			rows = next

		case .Group:
			Group_Acc :: struct {
				count:   i64,
				sum_i:   i64,
				sum_f:   f64,
				min_v:   Value,
				max_v:   Value,
				has_val: bool,
				stat:    Stat_Acc,
				seen:    map[u64][dynamic]Value, // count_distinct
			}
			Group_Bucket :: struct {
				keys: []Value,
				accs: []Group_Acc,
			}
			buckets := make([dynamic]Group_Bucket)
			hash_map := make(map[u64][dynamic]int)
			defer {
				for &b in buckets {
					for v in b.keys do release(v)
					delete(b.keys)
					for &a in b.accs {
						release(a.min_v)
						release(a.max_v)
						stat_free(&a.stat)
						for _, &vals in a.seen {
							for v in vals do release(v)
							delete(vals)
						}
						delete(a.seen)
					}
					delete(b.accs)
				}
				delete(buckets)
				for _, &lst in hash_map do delete(lst)
				delete(hash_map)
			}

			n_keys := len(st.group_keys)
			n_aggs := len(st.aggs)

			// Whole-table aggregate (no group keys): produce one row even if empty.
			if n_keys == 0 && len(rows) == 0 {
				b := Group_Bucket{accs = make([]Group_Acc, n_aggs)}
				append(&buckets, b)
			}

			for r in rows {
				kv := make([]Value, n_keys)
				for gk, ki in st.group_keys {
					v, ok := call_qfn(vm, params[gk.fn_idx], r)
					if !ok {
						for j in 0 ..< ki do release(kv[j])
						delete(kv)
						return {}, false
					}
					kv[ki] = v
				}
				h := q_hash_tuple(kv)
				bi := -1
				if candidates, found := hash_map[h]; found {
					for ci in candidates {
						if q_equal_tuple(buckets[ci].keys, kv) {
							bi = ci
							break
						}
					}
				}
				if bi < 0 {
					bi = len(buckets)
					append(&buckets, Group_Bucket{keys = kv, accs = make([]Group_Acc, n_aggs)})
					lst := hash_map[h]
					append(&lst, bi)
					hash_map[h] = lst
				} else {
					for v in kv do release(v)
					delete(kv)
				}
				b := &buckets[bi]
				for ag, ai in st.aggs {
					acc := &b.accs[ai]
					if ag.op == .Count {
						acc.count += 1
						continue
					}
					av, ok := call_qfn(vm, params[ag.fn_idx], r)
					if !ok do return {}, false
					if av.kind == .Nil {
						release(av)
						continue
					}
					if ag.op == .Count_Distinct {
						h := q_hash_value(av)
						vals := acc.seen[h]
						known := false
						for v in vals do known ||= q_equal_value(v, av)
						if known {
							release(av)
							continue
						}
						append(&vals, av)
						acc.seen[h] = vals
						acc.count += 1
						continue
					}
					acc.count += 1
					switch ag.op {
					case .Count_Distinct:
					case .Stddev, .Variance, .Median, .Quantile, .Corr:
						y: Value
						#partial switch ag.op {
						case .Quantile: y = params[ag.param_idx]
						case .Corr:
							y, ok = call_qfn(vm, params[ag.fn2_idx], r)
							if !ok do return {}, false
						}
						stat_add(&acc.stat, ag.op, q_number(av), q_number(y))
					case .Count:
					case .Sum, .Avg:
						if av.kind == .Float {
							acc.sum_f += av.f
						} else {
							n := (1 if av.b else 0) if av.kind == .Bool else av.i
							acc.sum_i += n
							acc.sum_f += f64(n)
						}
						release(av)
					case .Min:
						if !acc.has_val || q_cmp_value(av, acc.min_v) < 0 {
							release(acc.min_v)
							acc.min_v = av
							acc.has_val = true
						} else {
							release(av)
						}
					case .Max:
						if !acc.has_val || q_cmp_value(av, acc.max_v) > 0 {
							release(acc.max_v)
							acc.max_v = av
							acc.has_val = true
						} else {
							release(av)
						}
					}
				}
			}

			next := make([dynamic]QRow, 0, len(buckets))
			for &b in buckets {
				nr := make([]Value, n_keys + n_aggs)
				for v, ki in b.keys {
					retain(v)
					nr[ki] = v
				}
				for ag, ai in st.aggs {
					acc := &b.accs[ai]
					out: Value
					switch ag.op {
					case .Count, .Count_Distinct:
						out = val_int(acc.count)
					case .Stddev, .Variance, .Median, .Quantile, .Corr:
						out = val_float(stat_result(&acc.stat, ag.op))
					case .Sum:
						if ag.type.kind == .Float {
							out = val_float(acc.sum_f)
						} else {
							out = val_int(acc.sum_i)
						}
					case .Avg:
						out = val_float(acc.sum_f / f64(acc.count) if acc.count > 0 else 0)
					case .Min:
						if acc.has_val {
							retain(acc.min_v)
							out = acc.min_v
						} else {
							out = zero_value(ag.type)
						}
					case .Max:
						if acc.has_val {
							retain(acc.max_v)
							out = acc.max_v
						} else {
							out = zero_value(ag.type)
						}
					}
					nr[n_keys + ai] = out
				}
				append(&next, nr)
			}
			free_rows(&rows)
			rows = next

		case .Distinct:
			seen_keys := make([dynamic][]Value)
			hash_map := make(map[u64][dynamic]int)
			defer {
				for sk in seen_keys {
					for v in sk do release(v)
					delete(sk)
				}
				delete(seen_keys)
				for _, &lst in hash_map do delete(lst)
				delete(hash_map)
			}
			next := make([dynamic]QRow, 0, len(rows))
			for r in rows {
				kv: []Value
				if len(st.dist_fns) == 0 {
					kv = clone_row(r)
				} else {
					kv = make([]Value, len(st.dist_fns))
					for fi, i in st.dist_fns {
						v, ok := call_qfn(vm, params[fi], r)
						if !ok {
							for j in 0 ..< i do release(kv[j])
							delete(kv)
							free_rows(&next)
							return {}, false
						}
						kv[i] = v
					}
				}
				h := q_hash_tuple(kv)
				dup := false
				if cands, ok := hash_map[h]; ok {
					for ci in cands {
						if q_equal_tuple(seen_keys[ci], kv) {
							dup = true
							break
						}
					}
				}
				if dup {
					for v in kv do release(v)
					delete(kv)
					for v in r do release(v)
					delete(r)
				} else {
					idx := len(seen_keys)
					append(&seen_keys, kv)
					lst := hash_map[h]
					append(&lst, idx)
					hash_map[h] = lst
					append(&next, r)
				}
			}
			delete(rows)
			rows = next

		case .Order:
			Order_Entry :: struct {
				row:  QRow,
				keys: []Value,
				idx:  int,
			}
			entries := make([]Order_Entry, len(rows))
			n_ord := len(st.orders)
			defer {
				for e in entries {
					for v in e.keys do release(v)
					delete(e.keys)
				}
				delete(entries)
			}
			for r, ri in rows {
				ks := make([]Value, n_ord)
				for ot, oi in st.orders {
					v, ok := call_qfn(vm, params[ot.fn_idx], r)
					if !ok {
						for j in 0 ..< oi do release(ks[j])
						delete(ks)
						return {}, false
					}
					ks[oi] = v
				}
				entries[ri] = Order_Entry{row = r, keys = ks, idx = ri}
			}
			q_sort_terms = st.orders
			slice.sort_by(entries, proc(a, b: Order_Entry) -> bool {
				for t, i in q_sort_terms {
					c := q_cmp_value(a.keys[i], b.keys[i])
					if c != 0 {
						return c > 0 if t.desc else c < 0
					}
				}
				return a.idx < b.idx // stable tie-break
			})
			for e, i in entries do rows[i] = e.row

		case .Skip:
			n := int(params[st.param_idx].i)
			if n > 0 {
				if n >= len(rows) {
					free_rows(&rows)
					rows = make([dynamic]QRow)
				} else {
					for i in 0 ..< n {
						for v in rows[i] do release(v)
						delete(rows[i])
					}
					next := make([dynamic]QRow, len(rows) - n)
					copy(next[:], rows[n:])
					delete(rows)
					rows = next
				}
			}

		case .Take:
			n := int(params[st.param_idx].i)
			if n < 0 do n = 0
			if n < len(rows) {
				for i in n ..< len(rows) {
					for v in rows[i] do release(v)
					delete(rows[i])
				}
				resize(&rows, n)
			}

		case .Select:
			fn_v := params[st.fn_idx]
			next := make([dynamic]QRow, 0, len(rows))
			for r in rows {
				v, ok := call_qfn(vm, fn_v, r)
				if !ok {
					free_rows(&next)
					return {}, false
				}
				nr := make([]Value, 1)
				nr[0] = v
				append(&next, nr)
			}
			free_rows(&rows)
			rows = next

		case .Set_Op:
			has_rhs := st.source_idx < len(sources) && sources[st.source_idx].kind == .Slice
			rhs_src := sources[st.source_idx] if has_rhs else Value{}
			n_rhs := slice_len(rhs_src) if has_rhs else 0
			rhs := make([]Value, n_rhs, context.temp_allocator)
			for ri in 0 ..< n_rhs do rhs[ri] = slice_get(rhs_src, ri)
			defer for rv in rhs do release(rv)
			switch st.set_op {
			case .Union_All:
				for item in rhs {
					nr := make([]Value, 1)
					retain(item)
					nr[0] = item
					append(&rows, nr)
				}
			case .Union:
				seen := make([dynamic]Value)
				hm := make(map[u64][dynamic]int)
				defer {
					delete(seen)
					for _, &lst in hm do delete(lst)
					delete(hm)
				}
				next := make([dynamic]QRow)
				add_unique :: proc(next: ^[dynamic]QRow, seen: ^[dynamic]Value, hm: ^map[u64][dynamic]int, v: Value) {
					h := q_hash_value(v)
					if cands, ok := hm^[h]; ok {
						for ci in cands {
							if q_equal_value(seen^[ci], v) do return
						}
					}
					idx := len(seen^)
					append(seen, v)
					lst := hm^[h]
					append(&lst, idx)
					hm^[h] = lst
					nr := make([]Value, 1)
					retain(v)
					nr[0] = v
					append(next, nr)
				}
				for r in rows do add_unique(&next, &seen, &hm, r[0])
				for v in rhs do add_unique(&next, &seen, &hm, v)
				free_rows(&rows)
				rows = next
			case .Intersect, .Except:
				rhs_map := make(map[u64][dynamic]int)
				defer {
					for _, &lst in rhs_map do delete(lst)
					delete(rhs_map)
				}
				for v, i in rhs {
					h := q_hash_value(v)
					lst := rhs_map[h]
					append(&lst, i)
					rhs_map[h] = lst
				}
				seen := make([dynamic]Value)
				seen_hm := make(map[u64][dynamic]int)
				defer {
					delete(seen)
					for _, &lst in seen_hm do delete(lst)
					delete(seen_hm)
				}
				next := make([dynamic]QRow)
				for r in rows {
					v := r[0]
					h := q_hash_value(v)
					in_rhs := false
					if cands, ok := rhs_map[h]; ok {
						for ci in cands {
							if q_equal_value(rhs[ci], v) {
								in_rhs = true
								break
							}
						}
					}
					keep := in_rhs if st.set_op == .Intersect else !in_rhs
					if !keep do continue
					dup := false
					if cands, ok := seen_hm[h]; ok {
						for ci in cands {
							if q_equal_value(seen[ci], v) {
								dup = true
								break
							}
						}
					}
					if dup do continue
					idx := len(seen)
					append(&seen, v)
					lst := seen_hm[h]
					append(&lst, idx)
					seen_hm[h] = lst
					nr := make([]Value, 1)
					retain(v)
					nr[0] = v
					append(&next, nr)
				}
				free_rows(&rows)
				rows = next
			}

		case .To_Batch:
			// No-op on in-memory slices (only used on columnar backends).
		}
	}

	// Collect output slice from row[0] of each surviving row.
	out_items := make([]Value, len(rows))
	defer delete(out_items)
	for r, i in rows {
		retain(r[0])
		out_items[i] = r[0]
	}
	return vm_new_slice_type(vm, plan.out_elem, out_items), true
}

// ---------------------------------------------------------------------------
// Value hashing, equality, and ordering for query operations
// ---------------------------------------------------------------------------

q_hash_value :: proc(v: Value) -> u64 {
	switch v.kind {
	case .Nil, .Err:
		return 0x517cc1b727220a95
	case .Int:
		x := u64(v.i)
		x ~= x >> 30
		x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27
		x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Float:
		x := float_hash_bits(v.f)
		x ~= x >> 30
		x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27
		x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Bool:
		return 0x9e3779b97f4a7c15 if v.b else 0x632be59bd9b4e019
	case .Str, .Bin:
		h: u64 = 0xcbf29ce484222325
		for b in transmute([]u8)str_view(v) {
			h ~= u64(b)
			h *= 0x100000001b3
		}
		return h
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		h: u64 = 0xcbf29ce484222325
		for fv in so.fields {
			h ~= q_hash_value(fv) + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)
		}
		return h
	case .UInt:
		x := v.uv
		x ~= x >> 30
		x *= 0xbf58476d1ce4e5b9
		x ~= x >> 27
		x *= 0x94d049bb133111eb
		x ~= x >> 31
		return x
	case .Packed, .Pod:
		return hash_key(v)
	case .Slice, .Map, .Func, .Queue, .Type:
		return u64(uintptr(v.obj))
	}
	return 0
}

q_hash_tuple :: proc(vals: []Value) -> u64 {
	h: u64 = 0xcbf29ce484222325
	for v in vals {
		h ~= q_hash_value(v) + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)
	}
	return h
}

q_equal_value :: proc(a, b: Value) -> bool {
	if a.kind != b.kind {
		if a.kind == .Int && b.kind == .Float do return f64(a.i) == b.f
		if a.kind == .Float && b.kind == .Int do return a.f == f64(b.i)
		return false
	}
	switch a.kind {
	case .Nil, .Err: return true
	case .Int:       return a.i == b.i
	case .UInt:      return a.uv == b.uv
	case .Float:     return a.f == b.f || (math.is_nan(a.f) && math.is_nan(b.f))
	case .Bool:      return a.b == b.b
	case .Str, .Bin: return str_view(a) == str_view(b)
	case .Packed, .Pod: return val_equal(a, b, nan_equal = true)
	case .Struct:
		if a.obj == b.obj do return true
		sa, sb := (^Struct_Obj)(a.obj), (^Struct_Obj)(b.obj)
		if sa.type != sb.type || len(sa.fields) != len(sb.fields) do return false
		for i in 0 ..< len(sa.fields) {
			if !q_equal_value(sa.fields[i], sb.fields[i]) do return false
		}
		return true
	case .Slice, .Map, .Func, .Queue:
		return a.obj == b.obj
	case .Type:
		return a.type == b.type
	}
	return false
}

q_equal_tuple :: proc(a, b: []Value) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		if !q_equal_value(a[i], b[i]) do return false
	}
	return true
}

q_cmp_value :: proc(a, b: Value) -> int {
	if a.kind == .Nil && b.kind == .Nil do return 0
	if a.kind == .Nil do return -1
	if b.kind == .Nil do return 1
	if a.kind == .Int && b.kind == .Int {
		if a.i < b.i do return -1
		if a.i > b.i do return 1
		return 0
	}
	if a.kind == .UInt && b.kind == .UInt {
		if a.uv < b.uv do return -1
		if a.uv > b.uv do return 1
		return 0
	}
	if (a.kind == .Float || a.kind == .Int || a.kind == .UInt) && (b.kind == .Float || b.kind == .Int || b.kind == .UInt) {
		fa := a.f if a.kind == .Float else (f64(a.uv) if a.kind == .UInt else f64(a.i))
		fb := b.f if b.kind == .Float else (f64(b.uv) if b.kind == .UInt else f64(b.i))
		if fa < fb do return -1
		if fa > fb do return 1
		return 0
	}
	if a.kind == .Bool && b.kind == .Bool {
		if a.b == b.b do return 0
		return 1 if a.b else -1
	}
	if (a.kind == .Str || a.kind == .Bin) && (b.kind == .Str || b.kind == .Bin) {
		return strings.compare(str_view(a), str_view(b))
	}
	return 0
}
