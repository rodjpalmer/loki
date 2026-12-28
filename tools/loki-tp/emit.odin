// Strongly-typed Odin code emitter for tools/loki-tp.
// Translates analyzed loki.Program types, globals, and functions into a single
// self-contained Odin source file compiled by `odin build -o:speed`.
package main

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import loki "../../loki"

TP_Emit :: struct {
	tp:            ^TP_Program,
	prog:          ^loki.Program,
	sb:            strings.Builder,
	err:           string,
	tmp_seq:       int,
	plain_wraps:   map[int]bool, // func indices needing plain-fn Fn_N wrapper procs
	bound_wraps:   map[int]bool, // method func indices needing bound-method wrapper procs
	closure_envs:  map[int]bool, // lambda func indices needing Env_N structs
}

transpile_program :: proc(prog: ^loki.Program, allocator := context.allocator) -> (odin_src: string, err: string) {
	tp, aerr := tp_analyze_program(prog, context.temp_allocator)
	if aerr != "" do return "", strings.clone(aerr, allocator)

	e := TP_Emit{
		tp           = &tp,
		prog         = prog,
		sb           = strings.builder_make(allocator),
		plain_wraps  = make(map[int]bool, 16, context.temp_allocator),
		bound_wraps  = make(map[int]bool, 16, context.temp_allocator),
		closure_envs = make(map[int]bool, 16, context.temp_allocator),
	}

	// Pre-scan for plain-fn refs, bound methods, and closures so wrapper procs/structs can be emitted cleanly.
	for fn_idx in tp.order {
		f := prog.funcs[fn_idx]
		if f.is_lambda && f.n_captures > 0 {
			e.closure_envs[fn_idx] = true
		}
		for ins in f.code {
			#partial switch ins.op {
			case .Const, .Const_Val:
				v := prog.consts[ins.a]
				if v.kind == .Func && v.obj != nil {
					fo := (^loki.Func_Obj)(v.obj)
					if fo.func != nil do e.plain_wraps[fo.func.index] = true
				}
			case .Make_Bound:
				e.bound_wraps[int(ins.a)] = true
			case .Make_Closure:
				e.closure_envs[int(ins.a)] = true
			}
		}
	}

	emit_runtime_prelude(&e.sb, &tp)
	emit_types(&e)
	emit_parse_helpers(&e)
	emit_sort_helper(&e)
	emit_iface_helpers(&e)
	emit_globals(&e)
	emit_wrappers(&e)
	emit_functions(&e)
	emit_main(&e)

	if e.err != "" {
		strings.builder_destroy(&e.sb)
		return "", strings.clone(e.err, allocator)
	}
	return strings.to_string(e.sb), ""
}

// ---------------------------------------------------------------------------
// Type naming & coercions
// ---------------------------------------------------------------------------

odin_storage_type :: proc(e: ^TP_Emit, t: ^loki.Type) -> string {
	if t == nil do return "rawptr"
	#partial switch t.kind {
	case .Void:   return "struct{}"
	case .Null:   return "rawptr"
	case .Bool:   return "bool"
	case .Enum, .Rune: return "i64"
	case .Int:
		#partial switch t.scalar {
		case .I8:  return "i8"
		case .I16: return "i16"
		case .I32: return "i32"
		case .I64: return "i64"
		case .U8:  return "u8"
		case .U16: return "u16"
		case .U32: return "u32"
		case .U64: return "u64"
		case:      return "i64"
		}
	case .Float:
		return "f32" if t.scalar == .F32 else "f64"
	case .String: return "string"
	case .Binary: return "[]u8"
	case .Struct:
		if t.is_value do return fmt.tprintf("T_%d", t.index)
		return fmt.tprintf("^T_%d", t.index)
	case .Fixed_Array:
		return fmt.tprintf("[%d]%s", t.array_len, odin_storage_type(e, t.elem))
	case .Slice:
		return fmt.tprintf("Loki_Slice(%s)", odin_storage_type(e, t.elem))
	case .Map:
		return fmt.tprintf("^Loki_Map(%s, %s)", odin_storage_type(e, t.key), odin_storage_type(e, t.elem))
	case .Interface:
		return "Loki_Any"
	case .Func:
		return fmt.tprintf("Fn_%d", t.index)
	case .Result:
		if t.elem == nil || t.elem.kind == .Void do return "Loki_Res(struct{})"
		return fmt.tprintf("Loki_Res(%s)", odin_type(e, t.elem))
	}
	return "rawptr"
}

odin_type :: proc(e: ^TP_Emit, t: ^loki.Type) -> string {
	return odin_storage_type(e, tp_compute_type(e.prog, t))
}

odin_type_id :: proc(e: ^TP_Emit, t: ^loki.Type) -> int {
	ct := tp_compute_type(e.prog, t)
	if ct == nil do return -1
	return ct.index
}

local_name :: proc(e: ^TP_Emit, slot: int, t: ^loki.Type) -> string {
	return fmt.tprintf("_l%d_%d", slot, odin_type_id(e, t))
}

stack_name :: proc(e: ^TP_Emit, depth: int, t: ^loki.Type) -> string {
	return fmt.tprintf("_s%d_%d", depth, odin_type_id(e, t))
}

widen_from_storage :: proc(e: ^TP_Emit, expr: string, st: ^loki.Type) -> string {
	if st == nil do return expr
	#partial switch st.kind {
	case .Int:
		if loki.is_unsigned_scalar(st.scalar) {
			if st.scalar != .U64 do return fmt.tprintf("u64(%s)", expr)
		} else {
			if st.scalar != .I64 && st.scalar != .None do return fmt.tprintf("i64(%s)", expr)
		}
	case .Float:
		if st.scalar == .F32 do return fmt.tprintf("f64(%s)", expr)
	}
	return expr
}

narrow_to_storage :: proc(e: ^TP_Emit, expr: string, from_t, dst_t: ^loki.Type) -> string {
	coerced := coerce_expr(e, expr, from_t, tp_compute_type(e.prog, dst_t))
	if dst_t == nil do return coerced
	#partial switch dst_t.kind {
	case .Int:
		if dst_t.scalar != .I64 && dst_t.scalar != .U64 && dst_t.scalar != .None {
			return fmt.tprintf("%s(%s)", odin_storage_type(e, dst_t), coerced)
		}
	case .Float:
		if dst_t.scalar == .F32 do return fmt.tprintf("f32(%s)", coerced)
	}
	return coerced
}

coerce_expr :: proc(e: ^TP_Emit, expr: string, from_t, to_t: ^loki.Type) -> string {
	if to_t == nil || from_t == nil do return expr
	cf := tp_compute_type(e.prog, from_t)
	ct := tp_compute_type(e.prog, to_t)
	if cf == ct do return expr

	// Null literal / nil into any target type.
	if cf == e.prog.t_null {
		if (ct.kind == .Struct && !ct.is_value) || ct.kind == .Map || ct.kind == .Null || ct.kind == .Binary {
			return "nil"
		}
		return fmt.tprintf("%s{{}}", odin_type(e, ct))
	}

	// Boxing concrete value into Interface / Any.
	if ct.kind == .Interface && cf.kind != .Interface {
		return fmt.tprintf("_loki_box(%d, %s)", cf.index, expr)
	}

	// Unboxing Interface / Any into concrete type.
	if cf.kind == .Interface && ct.kind != .Interface {
		return fmt.tprintf("((^%s)((%s).ptr))^", odin_type(e, ct), expr)
	}

	// Result wrapping / error propagation.
	if ct.kind == .Result {
		if cf.kind == .Result {
			return fmt.tprintf("%s{{err = (%s).err, is_err = true}}", odin_type(e, ct), expr)
		}
		if ct.elem == nil || ct.elem.kind == .Void {
			return "Loki_Res(struct{}){}"
		}
		inner := coerce_expr(e, expr, cf, ct.elem)
		return fmt.tprintf("%s{{val = %s}}", odin_type(e, ct), inner)
	}

	// Func types with matching signature but different type indices.
	if cf.kind == .Func && ct.kind == .Func {
		return fmt.tprintf("%s{{call = (%s).call, env = (%s).env}}", odin_type(e, ct), expr, expr)
	}

	// Signed <-> unsigned integer conversion (e.g. enum/int/u64 boundary).
	if tp_is_signed_int(cf) && tp_is_unsigned_int(ct) {
		return fmt.tprintf("u64(%s)", expr)
	}
	if tp_is_unsigned_int(cf) && tp_is_signed_int(ct) {
		return fmt.tprintf("i64(%s)", expr)
	}

	return expr
}

// ---------------------------------------------------------------------------
// Top-level declarations: types, helpers, globals, wrappers
// ---------------------------------------------------------------------------

emit_types :: proc(e: ^TP_Emit) {
	sb := &e.sb
	tids := make([dynamic]int, context.temp_allocator)
	for tid in e.tp.used_types do append(&tids, tid)
	slice.sort(tids[:])

	// 1. Structs and Classes
	for tid in tids {
		t := e.prog.types[tid]
		if t.kind != .Struct do continue
		kind_str := "struct" if t.is_value else "class"
		fmt.sbprintf(sb, "// %s %s\n", kind_str, t.name)
		fmt.sbprintf(sb, "T_%d :: struct {{\n", t.index)
		for fld in t.fields {
			fmt.sbprintf(sb, "\tf_%s: %s,\n", fld.name, odin_storage_type(e, fld.type))
		}
		strings.write_string(sb, "}\n\n")
	}

	// 2. Function value wrapper structs
	for tid in tids {
		t := e.prog.types[tid]
		if t.kind != .Func do continue
		fmt.sbprintf(sb, "Fn_%d :: struct {{\n\tcall: proc(env: rawptr", t.index)
		for p, i in t.params {
			fmt.sbprintf(sb, ", p%d: %s", i, odin_type(e, p))
		}
		strings.write_byte(sb, ')')
		if t.ret != nil && t.ret.kind != .Void {
			fmt.sbprintf(sb, " -> %s", odin_type(e, t.ret))
		}
		strings.write_string(sb, ",\n\tenv:  rawptr,\n}\n\n")
	}

	// 3. Closure capture environment structs
	cids := make([dynamic]int, context.temp_allocator)
	for fid in e.closure_envs do append(&cids, fid)
	slice.sort(cids[:])
	for fid in cids {
		caps := e.tp.capture_types[fid]
		fmt.sbprintf(sb, "Env_%d :: struct {{\n", fid)
		for ct, i in caps {
			fmt.sbprintf(sb, "\tc%d: %s,\n", i, odin_type(e, ct))
		}
		strings.write_string(sb, "}\n\n")
	}

	// 4. Enum name lookup helpers (for Enum_Str)
	for tid in tids {
		t := e.prog.types[tid]
		if t.kind != .Enum do continue
		fmt.sbprintf(sb, "_enum_str_%d :: proc(v: i64) -> string {{\n\tswitch v {{\n", t.index)
		for name, i in t.enum_names {
			fmt.sbprintf(sb, "\tcase %d: return %q\n", t.enum_vals[i], name)
		}
		strings.write_string(sb, "\t}\n\treturn fmt.aprintf(\"%d\", v)\n}\n\n")
	}
}

emit_parse_helpers :: proc(e: ^TP_Emit) {
	if e.prog.t_error == nil do return
	et := fmt.tprintf("T_%d", e.prog.t_error.index)
	fmt.sbprintf(&e.sb, `_loki_make_err :: proc(kind: i64, msg: string) -> ^%s {{
	err := new(%s)
	err.f_kind = kind
	err.f_message = msg
	return err
}}

_loki_parse_int :: proc(s: string) -> Loki_Res(i64) {{
	v, ok := strconv.parse_i64(strings.trim_space(s))
	if !ok do return Loki_Res(i64){{err = _loki_make_err(4, fmt.aprintf("cannot parse '%%s' as int", s)), is_err = true}}
	return Loki_Res(i64){{val = v}}
}}

_loki_parse_float :: proc(s: string) -> Loki_Res(f64) {{
	v, ok := strconv.parse_f64(strings.trim_space(s))
	if !ok do return Loki_Res(f64){{err = _loki_make_err(4, fmt.aprintf("cannot parse '%%s' as float", s)), is_err = true}}
	return Loki_Res(f64){{val = v}}
}}

`, et, et)
}

emit_sort_helper :: proc(e: ^TP_Emit) {
	if !e.tp.used_sort do return
	strings.write_string(&e.sb, `_loki_slice_sort_default :: proc(s: Loki_Slice($T)) {
	if s.buf == nil || s.hi - s.lo <= 1 do return
	slice.sort(s.buf[s.lo:s.hi])
}

_loki_slice_sort_cmp :: proc(s: Loki_Slice($T), cmp: $F) {
	if s.buf == nil || s.hi - s.lo <= 1 do return
	arr := s.buf[s.lo:s.hi]
	// Stable in-place insertion/merge sort honoring comparator cmp(a, b) -> bool
	n := len(arr)
	tmp := make([]T, n, context.temp_allocator)
	for width := 1; width < n; width *= 2 {
		for left := 0; left < n; left += 2 * width {
			mid := min(left + width, n)
			right := min(left + 2 * width, n)
			i, j, k := left, mid, left
			for i < mid && j < right {
				if cmp.call(cmp.env, arr[j], arr[i]) {
					tmp[k] = arr[j]; j += 1
				} else {
					tmp[k] = arr[i]; i += 1
				}
				k += 1
			}
			for i < mid { tmp[k] = arr[i]; i += 1; k += 1 }
			for j < right { tmp[k] = arr[j]; j += 1; k += 1 }
			copy(arr[left:right], tmp[left:right])
		}
	}
}

`)
}

emit_iface_helpers :: proc(e: ^TP_Emit) {
	if !e.tp.used_iface_ops do return
	sb := &e.sb

	// Emit helper for `is` type checking against interface or concrete type.
	// Concrete `v is T`: compares `v.tid == T.index`.
	// Interface `v is I`: checks if v.tid is any struct/class satisfying I.
	tids := make([dynamic]int, context.temp_allocator)
	for tid in e.tp.used_types do append(&tids, tid)
	slice.sort(tids[:])

	for tid in tids {
		it := e.prog.types[tid]
		if it.kind != .Interface do continue
		fmt.sbprintf(sb, "_loki_is_iface_%d :: proc(a: Loki_Any) -> bool {{\n\tif a.ptr == nil do return false\n", it.index)
		if it == e.prog.t_any {
			strings.write_string(sb, "\treturn true\n}\n\n")
			continue
		}
		strings.write_string(sb, "\tswitch a.tid {\n")
		for stid in tids {
			st := e.prog.types[stid]
			if st.kind == .Struct && tp_satisfies_interface(st, it) {
				fmt.sbprintf(sb, "\tcase %d: return true\n", st.index)
			}
		}
		strings.write_string(sb, "\t}\n\treturn false\n}\n\n")
	}
}

tp_satisfies_interface :: proc(st, it: ^loki.Type) -> bool {
	if st == nil || it == nil do return false
	for rf in it.fields {
		found := false
		for sf in st.fields {
			if sf.name == rf.name && sf.type == rf.type { found = true; break }
		}
		if !found do return false
	}
	for rm in it.methods {
		found := false
		for sm in st.methods {
			if sm.name == rm.name && len(sm.params) == len(rm.params) && sm.ret == rm.ret {
				ok := true
				for p, i in rm.params do if sm.params[i] != p { ok = false; break }
				if ok { found = true; break }
			}
		}
		if !found do return false
	}
	return true
}

emit_globals :: proc(e: ^TP_Emit) {
	if len(e.prog.globals) == 0 do return
	sb := &e.sb
	strings.write_string(sb, "// --- Globals ---\n")
	for g, i in e.prog.globals {
		fmt.sbprintf(sb, "g_%d: %s // %s\n", i, odin_type(e, g.type), g.name)
	}
	strings.write_byte(sb, '\n')
}

emit_wrappers :: proc(e: ^TP_Emit) {
	sb := &e.sb

	// Plain function reference wrappers (drop unused env).
	pids := make([dynamic]int, context.temp_allocator)
	for fid in e.plain_wraps do append(&pids, fid)
	slice.sort(pids[:])
	for fid in pids {
		f := e.prog.funcs[fid]
		fmt.sbprintf(sb, "_wrap_fn_%d :: proc(_env: rawptr", fid)
		for p, i in f.params {
			fmt.sbprintf(sb, ", p%d: %s", i, odin_type(e, p))
		}
		strings.write_byte(sb, ')')
		has_ret := f.ret != nil && f.ret.kind != .Void
		if has_ret do fmt.sbprintf(sb, " -> %s", odin_type(e, f.ret))
		strings.write_string(sb, " {\n\t")
		if has_ret do strings.write_string(sb, "return ")
		fmt.sbprintf(sb, "fn_%d(", fid)
		for _, i in f.params {
			if i > 0 do strings.write_string(sb, ", ")
			fmt.sbprintf(sb, "p%d", i)
		}
		strings.write_string(sb, ")\n}\n\n")
	}

	// Bound method wrappers (unbox receiver from env).
	bids := make([dynamic]int, context.temp_allocator)
	for fid in e.bound_wraps do append(&bids, fid)
	slice.sort(bids[:])
	for fid in bids {
		f := e.prog.funcs[fid]
		fmt.sbprintf(sb, "_bound_fn_%d :: proc(_env: rawptr", fid)
		for p, i in f.params {
			fmt.sbprintf(sb, ", p%d: %s", i, odin_type(e, p))
		}
		strings.write_byte(sb, ')')
		has_ret := f.ret != nil && f.ret.kind != .Void
		if has_ret do fmt.sbprintf(sb, " -> %s", odin_type(e, f.ret))
		strings.write_string(sb, " {\n\t")
		if has_ret do strings.write_string(sb, "return ")
		recv_expr := fmt.tprintf("(^%s)(_env)^", odin_type(e, f.owner))
		if f.owner != nil && f.owner.kind == .Struct && !f.owner.is_value {
			recv_expr = fmt.tprintf("(%s)(_env)", odin_type(e, f.owner))
		}
		fmt.sbprintf(sb, "fn_%d(%s", fid, recv_expr)
		for _, i in f.params {
			fmt.sbprintf(sb, ", p%d", i)
		}
		strings.write_string(sb, ")\n}\n\n")
	}
}

// ---------------------------------------------------------------------------
// Function emission
// ---------------------------------------------------------------------------

emit_functions :: proc(e: ^TP_Emit) {
	for fn_idx in e.tp.order {
		f := e.prog.funcs[fn_idx]
		an := e.tp.analyses[fn_idx]
		emit_func(e, f, an)
		if e.err != "" do return
	}
}

emit_func :: proc(e: ^TP_Emit, f: ^loki.Func, an: ^TP_Func_Analysis) {
	sb := &e.sb
	fmt.sbprintf(sb, "// func %s\n", f.name)
	fmt.sbprintf(sb, "fn_%d :: proc(", f.index)

	arg_sep := false
	is_closure := f.is_lambda && f.n_captures > 0
	if is_closure {
		strings.write_string(sb, "_env: rawptr")
		arg_sep = true
	}
	if f.owner != nil {
		if arg_sep do strings.write_string(sb, ", ")
		fmt.sbprintf(sb, "_p_this: %s", odin_type(e, f.owner))
		arg_sep = true
	}
	for p, i in f.params {
		if arg_sep do strings.write_string(sb, ", ")
		fmt.sbprintf(sb, "_p%d: %s", i, odin_type(e, p))
		arg_sep = true
	}
	strings.write_byte(sb, ')')
	has_ret := f.ret != nil && f.ret.kind != .Void
	if has_ret {
		fmt.sbprintf(sb, " -> %s", odin_type(e, f.ret))
	}
	strings.write_string(sb, " {\n")

	// Collect all distinct (slot, ctid) locals and (depth, ctid) stack vars needed in this function.
	local_vars := make(map[[2]int]^loki.Type, 16, context.temp_allocator)
	stack_vars := make(map[[2]int]^loki.Type, 16, context.temp_allocator)

	// Record parameter locals.
	slot_cursor := 0
	if f.owner != nil {
		ct := tp_compute_type(e.prog, f.owner)
		local_vars[{slot_cursor, ct.index}] = ct
		slot_cursor += 1
	}
	for p in f.params {
		ct := tp_compute_type(e.prog, p)
		local_vars[{slot_cursor, ct.index}] = ct
		slot_cursor += 1
	}

	// Replay every reached basic block once to discover every (slot, ctid) and (depth, ctid).
	cur := make([dynamic]^loki.Type, context.temp_allocator)
	n := len(f.code)
	for leader_pc in 0 ..< n {
		if !an.leaders[leader_pc] || !an.reached[leader_pc] do continue
		clear(&cur)
		append(&cur, ..an.states[leader_pc])
		for i in 0 ..< f.n_locals {
			if cur[i] != nil {
				ct := tp_compute_type(e.prog, cur[i])
				local_vars[{i, ct.index}] = ct
			}
		}
		for i in f.n_locals ..< len(cur) {
			if cur[i] != nil {
				ct := tp_compute_type(e.prog, cur[i])
				stack_vars[{i - f.n_locals, ct.index}] = ct
			}
		}
		for pc := leader_pc; pc < n; pc += 1 {
			if pc > leader_pc && an.leaders[pc] do break
			ins := f.code[pc]
			if (ins.op == .Str_Next || ins.op == .Str_Next_Char || ins.op == .Map_Next) &&
			   pc + 1 < n && f.code[pc + 1].op == .Jmp_False {
				cur_t := e.prog.t_int
				local_vars[{int(ins.a), cur_t.index}] = cur_t
				break
			}
			if ins.op == .Jmp_Ok {
				// Target block may expect unwrapped type at top.
				top := len(cur) - 1
				if res_t := cur[top]; res_t != nil && res_t.kind == .Result {
					ok_t := e.prog.t_null if res_t.elem.kind == .Void else tp_compute_type(e.prog, res_t.elem)
					stack_vars[{top - f.n_locals, ok_t.index}] = ok_t
				}
				break
			}
			_ = tp_step(e.tp, an, f, ins, &cur, context.temp_allocator)
			for i in 0 ..< f.n_locals {
				if cur[i] != nil {
					ct := tp_compute_type(e.prog, cur[i])
					local_vars[{i, ct.index}] = ct
				}
			}
			for i in f.n_locals ..< len(cur) {
				if cur[i] != nil {
					ct := tp_compute_type(e.prog, cur[i])
					stack_vars[{i - f.n_locals, ct.index}] = ct
				}
			}
			#partial switch ins.op {
			case .Ret, .Ret_Void, .Missing_Ret, .Jmp:
				break
			}
		}
	}

	// Emit local & stack variable declarations deterministically.
	lkeys := make([dynamic][2]int, context.temp_allocator)
	for k in local_vars do append(&lkeys, k)
	slice.sort_by(lkeys[:], proc(a, b: [2]int) -> bool { return a[0] < b[0] || (a[0] == b[0] && a[1] < b[1]) })
	for k in lkeys {
		fmt.sbprintf(sb, "\t_l%d_%d: %s\n", k[0], k[1], odin_type(e, local_vars[k]))
	}
	skeys := make([dynamic][2]int, context.temp_allocator)
	for k in stack_vars do append(&skeys, k)
	slice.sort_by(skeys[:], proc(a, b: [2]int) -> bool { return a[0] < b[0] || (a[0] == b[0] && a[1] < b[1]) })
	for k in skeys {
		fmt.sbprintf(sb, "\t_s%d_%d: %s\n", k[0], k[1], odin_type(e, stack_vars[k]))
	}

	// Copy incoming parameters into their local variables.
	slot_cursor = 0
	if f.owner != nil {
		fmt.sbprintf(sb, "\t%s = _p_this\n", local_name(e, slot_cursor, f.owner))
		slot_cursor += 1
	}
	for p, i in f.params {
		fmt.sbprintf(sb, "\t%s = _p%d\n", local_name(e, slot_cursor, p), i)
		slot_cursor += 1
	}
	if is_closure {
		fmt.sbprintf(sb, "\t_cap := (^Env_%d)(_env)\n\t_ = _cap\n", f.index)
	}

	// Count actually reached blocks.
	reached_pcs := make([dynamic]int, context.temp_allocator)
	for pc in 0 ..< n {
		if an.leaders[pc] && an.reached[pc] do append(&reached_pcs, pc)
	}

	if len(reached_pcs) <= 1 {
		// Single basic block: straight-line Odin code!
		if len(reached_pcs) == 1 {
			clear(&cur)
			append(&cur, ..an.states[reached_pcs[0]])
			terminated := false
			for pc := reached_pcs[0]; pc < n; pc += 1 {
				if !emit_ins_structured(e, an, f, pc, f.code[pc], &cur, "\t", &terminated, nil) do return
				if terminated do break
			}
			if !terminated {
				if has_ret {
					fmt.sbprintf(sb, "\t_loki_panic(\"function '%s' reached its end without returning a value\")\n", f.name)
				} else {
					strings.write_string(sb, "\treturn\n")
				}
			}
		}
		strings.write_string(sb, "}\n\n")
		return
	}

	// Try Stackifier structured labeled-loop / labeled-block emission first
	// so LLVM sees natural loops & direct branches (4x-6x faster than switch _pc!).
	if plan, ok := build_stackify_plan(f, an, reached_pcs[:], context.temp_allocator); ok {
		emit_func_stackified(e, f, an, &plan, has_ret)
		strings.write_string(sb, "}\n\n")
		return
	}

	// Fallback: irreducible CFG -> state-machine switch _pc.
	strings.write_string(sb, "\t_pc := 0\n\tfor {\n\t\tswitch _pc {\n")
	for leader_pc in reached_pcs {
		fmt.sbprintf(sb, "\t\tcase %d:\n", an.block_id[leader_pc])
		clear(&cur)
		append(&cur, ..an.states[leader_pc])

		terminated := false
		for pc := leader_pc; pc < n; pc += 1 {
			if pc > leader_pc && an.leaders[pc] {
				emit_block_transfer(e, an, cur[:], pc, "\t\t")
				fmt.sbprintf(sb, "\t\t_pc = %d; continue\n", an.block_id[pc])
				terminated = true
				break
			}
			ins := f.code[pc]
			if emit_ins(e, an, f, pc, ins, &cur, "\t\t", &terminated) {
				if terminated do break
			} else {
				return
			}
		}
		if !terminated {
			if has_ret {
				fmt.sbprintf(sb, "\t\t_loki_panic(\"function '%s' reached its end without returning a value\")\n", f.name)
			} else {
				strings.write_string(sb, "\t\treturn\n")
			}
		}
	}
	strings.write_string(sb, "\t\t}\n\t}\n}\n\n")
}

// ---------------------------------------------------------------------------
// Stackifier: reducible bytecode -> Odin labeled `for` loops & labeled blocks
// ---------------------------------------------------------------------------

Stackify_Scope :: struct {
	is_loop: bool,
	start:   int, // block index in reached_pcs
	end:     int, // inclusive block index in reached_pcs
	target:  int, // target block index (start for loop continue; end+1 for break)
	label:   string,
}

Stackify_Plan :: struct {
	pcs:       []int,           // reached leader PCs in ascending order
	idx_of_pc: map[int]int,     // leader pc -> index in pcs
	scopes:    []Stackify_Scope,// strictly nested scopes
	opens:     [][]int,         // block idx -> scope indices opening before it (outermost first)
	closes:    [][]int,         // block idx -> scope indices closing after it (innermost first)
}

build_stackify_plan :: proc(
	f: ^loki.Func,
	an: ^TP_Func_Analysis,
	pcs: []int,
	allocator := context.temp_allocator,
) -> (plan: Stackify_Plan, ok: bool) {
	m := len(pcs)
	idx_of_pc := make(map[int]int, m, allocator)
	for pc, i in pcs do idx_of_pc[pc] = i

	Edge :: struct { src, dst: int }
	edges := make([dynamic]Edge, allocator)
	n := len(f.code)

	for bi in 0 ..< m {
		start_pc := pcs[bi]
		end_pc := pcs[bi + 1] if bi + 1 < m else n
		for pc := start_pc; pc < end_pc; pc += 1 {
			if pc > start_pc && an.leaders[pc] do break
			ins := f.code[pc]
			if (ins.op == .Str_Next || ins.op == .Str_Next_Char || ins.op == .Map_Next) &&
			   pc + 1 < n && f.code[pc + 1].op == .Jmp_False {
				exit_pc := int(f.code[pc + 1].a)
				if dst, found := idx_of_pc[exit_pc]; found {
					append(&edges, Edge{bi, dst})
				}
				if dst2, found := idx_of_pc[pc + 2]; found && dst2 != bi + 1 {
					append(&edges, Edge{bi, dst2})
				}
				break
			}
			#partial switch ins.op {
			case .Jmp, .Jmp_False, .Jmp_True, .Jmp_Ok:
				if dst, found := idx_of_pc[int(ins.a)]; found {
					append(&edges, Edge{bi, dst})
				}
				if ins.op == .Jmp || ins.op == .Jmp_Ok do break
			case .Ret, .Ret_Void, .Missing_Ret:
				break
			}
		}
	}

	// 1. Identify loops (any block H with a back-edge src -> H where src >= H).
	loop_end := make([]int, m, allocator)
	for i in 0 ..< m do loop_end[i] = -1
	for ed in edges {
		if ed.dst <= ed.src {
			if ed.src > loop_end[ed.dst] do loop_end[ed.dst] = ed.src
		}
	}
	// Expand nested loops so inner loops lie completely inside outer loops.
	for changed := true; changed; {
		changed = false
		for h in 0 ..< m {
			if loop_end[h] < 0 do continue
			for h2 in h + 1 ..= loop_end[h] {
				if loop_end[h2] > loop_end[h] {
					loop_end[h] = loop_end[h2]
					changed = true
				}
			}
		}
	}

	scopes := make([dynamic]Stackify_Scope, allocator)
	for h in 0 ..< m {
		if loop_end[h] >= 0 {
			append(&scopes, Stackify_Scope{
				is_loop = true,
				start   = h,
				end     = loop_end[h],
				target  = h,
				label   = fmt.tprintf("_L%d", h),
			})
		}
	}

	// 2. For every forward edge src -> dst (dst > src + 1), ensure either an
	//    enclosing loop ends at dst - 1 or a labeled block ends at dst - 1.
	block_start := make([]int, m, allocator)
	for i in 0 ..< m do block_start[i] = -1

	for ed in edges {
		if ed.dst <= ed.src + 1 do continue
		// Check if an existing loop already encloses src and breaks to dst.
		covered := false
		for sc in scopes {
			if sc.is_loop && sc.start <= ed.src && sc.end == ed.dst - 1 {
				covered = true
				break
			}
		}
		if covered do continue
		if block_start[ed.dst] < 0 || ed.src < block_start[ed.dst] {
			block_start[ed.dst] = ed.src
		}
	}

	for dst in 0 ..< m {
		if block_start[dst] < 0 do continue
		append(&scopes, Stackify_Scope{
			is_loop = false,
			start   = block_start[dst],
			end     = dst - 1,
			target  = dst,
			label   = fmt.tprintf("_B%d", dst),
		})
	}

	// Expand block starts leftwards to eliminate any partial overlaps with loops or other blocks.
	for changed := true; changed; {
		changed = false
		for i in 0 ..< len(scopes) {
			if scopes[i].is_loop do continue
			for j in 0 ..< len(scopes) {
				if i == j do continue
				a, b := scopes[j].start, scopes[j].end
				if a < scopes[i].start && scopes[i].start <= b && b < scopes[i].end {
					scopes[i].start = a
					changed = true
				}
			}
		}
	}

	// Sort scopes: outermost first (start asc, end desc, Block before Loop when identical).
	slice.sort_by(scopes[:], proc(a, b: Stackify_Scope) -> bool {
		if a.start != b.start do return a.start < b.start
		if a.end != b.end do return a.end > b.end
		return !a.is_loop && b.is_loop
	})

	// 3. Verify strict nesting of all scopes.
	for i in 0 ..< len(scopes) {
		for j in i + 1 ..< len(scopes) {
			a, b := scopes[i], scopes[j]
			disjoint := a.end < b.start
			nested := a.start <= b.start && b.end <= a.end
			if !disjoint && !nested do return {}, false
		}
	}

	// 4. Verify every non-fallthrough jump has a valid enclosing loop/block label.
	for ed in edges {
		if ed.dst == ed.src + 1 do continue
		if ed.dst <= ed.src {
			found := false
			for sc in scopes {
				if sc.is_loop && sc.start == ed.dst && ed.src <= sc.end { found = true; break }
			}
			if !found do return {}, false
		} else {
			found := false
			for sc in scopes {
				if sc.start <= ed.src && sc.end == ed.dst - 1 { found = true; break }
			}
			if !found do return {}, false
		}
	}

	opens := make([][]int, m, allocator)
	closes := make([][]int, m, allocator)
	open_lists := make([][dynamic]int, m, allocator)
	close_lists := make([][dynamic]int, m, allocator)
	for i in 0 ..< m {
		open_lists[i] = make([dynamic]int, allocator)
		close_lists[i] = make([dynamic]int, allocator)
	}
	for sc, si in scopes {
		append(&open_lists[sc.start], si)
	}
	#reverse for sc, si in scopes {
		append(&close_lists[sc.end], si)
	}
	for i in 0 ..< m {
		opens[i] = open_lists[i][:]
		closes[i] = close_lists[i][:]
	}

	return Stackify_Plan{
		pcs       = pcs,
		idx_of_pc = idx_of_pc,
		scopes    = scopes[:],
		opens     = opens,
		closes    = closes,
	}, true
}

stackify_jump_stmt :: proc(plan: ^Stackify_Plan, src_bi, dst_pc: int) -> string {
	dst_bi, ok := plan.idx_of_pc[dst_pc]
	if !ok do return ""
	if dst_bi == src_bi + 1 do return "" // natural fallthrough
	if dst_bi <= src_bi {
		for sc in plan.scopes {
			if sc.is_loop && sc.start == dst_bi && src_bi <= sc.end {
				return fmt.tprintf("continue %s", sc.label)
			}
		}
	} else {
		// Prefer innermost matching scope.
		#reverse for sc in plan.scopes {
			if sc.start <= src_bi && sc.end == dst_bi - 1 {
				return fmt.tprintf("break %s", sc.label)
			}
		}
	}
	return ""
}

emit_func_stackified :: proc(
	e: ^TP_Emit,
	f: ^loki.Func,
	an: ^TP_Func_Analysis,
	plan: ^Stackify_Plan,
	has_ret: bool,
) {
	sb := &e.sb
	n := len(f.code)
	cur := make([dynamic]^loki.Type, context.temp_allocator)
	depth := 1 // starts inside proc body

	tabs :: proc(d: int) -> string {
		buf := make([]u8, d, context.temp_allocator)
		for i in 0 ..< d do buf[i] = '\t'
		return string(buf)
	}

	last_terminated := false
	for leader_pc, bi in plan.pcs {
		for si in plan.opens[bi] {
			sc := plan.scopes[si]
			if sc.is_loop {
				fmt.sbprintf(sb, "%s%s: for {{\n", tabs(depth), sc.label)
			} else {
				fmt.sbprintf(sb, "%s%s: {{\n", tabs(depth), sc.label)
			}
			depth += 1
		}

		indent := tabs(depth)
		clear(&cur)
		append(&cur, ..an.states[leader_pc])

		terminated := false
		for pc := leader_pc; pc < n; pc += 1 {
			if pc > leader_pc && an.leaders[pc] {
				emit_block_transfer(e, an, cur[:], pc, indent)
				if jstmt := stackify_jump_stmt(plan, bi, pc); jstmt != "" {
					fmt.sbprintf(sb, "%s%s\n", indent, jstmt)
					terminated = true
				}
				break
			}
			if !emit_ins_structured(e, an, f, pc, f.code[pc], &cur, indent, &terminated, plan, bi) do return
			if terminated do break
		}

		// Close any scopes ending after this block.
		for si in plan.closes[bi] {
			sc := plan.scopes[si]
			if sc.is_loop && !terminated {
				// Prevent implicit loop-back if the last block of a loop fell through.
				fmt.sbprintf(sb, "%sbreak %s\n", tabs(depth), sc.label)
				terminated = true
			}
			depth -= 1
			fmt.sbprintf(sb, "%s}}\n", tabs(depth))
			// After closing a scope, control can reach whatever follows if anything broke out of it.
			terminated = false
		}
		last_terminated = terminated
	}

	// Safety tail in case control falls off the end of the last block.
	if has_ret && !last_terminated {
		fmt.sbprintf(sb, "\t_loki_panic(\"function '%s' reached its end without returning a value\")\n", f.name)
	}
}

emit_ins_structured :: proc(
	e: ^TP_Emit,
	an: ^TP_Func_Analysis,
	f: ^loki.Func,
	pc: int,
	ins: loki.Instr,
	cur: ^[dynamic]^loki.Type,
	indent: string,
	terminated: ^bool,
	plan: ^Stackify_Plan,
	bi := 0,
) -> bool {
	if plan == nil {
		return emit_ins(e, an, f, pc, ins, cur, indent, terminated)
	}
	sb := &e.sb
	prog := e.prog
	nl := f.n_locals
	sp := len(cur) - nl

	sv :: proc(e: ^TP_Emit, cur: []^loki.Type, nl, d: int) -> (string, ^loki.Type) {
		t := cur[nl + d]
		return stack_name(e, d, t), t
	}

	// Fused Str_Next / Str_Next_Char / Map_Next + Jmp_False
	if (ins.op == .Str_Next || ins.op == .Str_Next_Char || ins.op == .Map_Next) &&
	   pc + 1 < len(f.code) && f.code[pc + 1].op == .Jmp_False {
		exit_pc := int(f.code[pc + 1].a)
		next_pc := pc + 2
		subj_v, subj_t := sv(e, cur[:], nl, sp - 1)
		cur_var := local_name(e, int(ins.a), prog.t_int)
		e.tmp_seq += 1
		id := e.tmp_seq
		exit_jmp := stackify_jump_stmt(plan, bi, exit_pc)
		#partial switch ins.op {
		case .Str_Next:
			fmt.sbprintf(sb, "%s_i%d, _r%d, _ok%d := _loki_str_next(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			if exit_jmp != "" do fmt.sbprintf(sb, "%s\t%s\n", indent, exit_jmp)
			fmt.sbprintf(sb, "%s}}\n", indent)
			append(cur, prog.t_int); append(cur, prog.t_int)
			fmt.sbprintf(sb, "%s%s = _i%d\n%s%s = _r%d\n",
				indent, stack_name(e, sp - 1, prog.t_int), id, indent, stack_name(e, sp, prog.t_int), id)
		case .Str_Next_Char:
			fmt.sbprintf(sb, "%s_i%d, _c%d, _ok%d := _loki_str_next_char(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			if exit_jmp != "" do fmt.sbprintf(sb, "%s\t%s\n", indent, exit_jmp)
			fmt.sbprintf(sb, "%s}}\n", indent)
			append(cur, prog.t_int); append(cur, prog.t_string)
			fmt.sbprintf(sb, "%s%s = _i%d\n%s%s = _c%d\n",
				indent, stack_name(e, sp - 1, prog.t_int), id, indent, stack_name(e, sp, prog.t_string), id)
		case .Map_Next:
			kt := tp_compute_type(prog, subj_t.key)
			vt := tp_compute_type(prog, subj_t.elem)
			fmt.sbprintf(sb, "%s_k%d, _v%d, _ok%d := _loki_map_next(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			if exit_jmp != "" do fmt.sbprintf(sb, "%s\t%s\n", indent, exit_jmp)
			fmt.sbprintf(sb, "%s}}\n", indent)
			append(cur, kt); append(cur, vt)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, kt), widen_from_storage(e, fmt.tprintf("_k%d", id), subj_t.key))
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp, vt), widen_from_storage(e, fmt.tprintf("_v%d", id), subj_t.elem))
		}
		emit_block_transfer(e, an, cur[:], next_pc, indent)
		if jstmt := stackify_jump_stmt(plan, bi, next_pc); jstmt != "" {
			fmt.sbprintf(sb, "%s%s\n", indent, jstmt)
		}
		terminated^ = true
		return true
	}

	// Structured Jmp_Ok
	if ins.op == .Jmp_Ok {
		top_v, res_t := sv(e, cur[:], nl, sp - 1)
		target_pc := int(ins.a)
		ok_t := prog.t_null if res_t.elem.kind == .Void else tp_compute_type(prog, res_t.elem)
		ok_jmp := stackify_jump_stmt(plan, bi, target_pc)
		fmt.sbprintf(sb, "%sif !(%s).is_err {{\n", indent, top_v)
		if res_t.elem.kind != .Void {
			fmt.sbprintf(sb, "%s\t%s = (%s).val\n", indent, stack_name(e, sp - 1, ok_t), top_v)
		} else {
			fmt.sbprintf(sb, "%s\t%s = nil\n", indent, stack_name(e, sp - 1, ok_t))
		}
		saved := cur[nl + sp - 1]
		cur[nl + sp - 1] = ok_t
		emit_block_transfer(e, an, cur[:], target_pc, fmt.tprintf("%s\t", indent))
		cur[nl + sp - 1] = saved
		if ok_jmp != "" do fmt.sbprintf(sb, "%s\t%s\n", indent, ok_jmp)
		fmt.sbprintf(sb, "%s}}\n", indent)
		emit_block_transfer(e, an, cur[:], pc + 1, indent)
		if jstmt := stackify_jump_stmt(plan, bi, pc + 1); jstmt != "" {
			fmt.sbprintf(sb, "%s%s\n", indent, jstmt)
		}
		terminated^ = true
		return true
	}

	// Structured Jmp
	if ins.op == .Jmp {
		target_pc := int(ins.a)
		emit_block_transfer(e, an, cur[:], target_pc, indent)
		if jstmt := stackify_jump_stmt(plan, bi, target_pc); jstmt != "" {
			fmt.sbprintf(sb, "%s%s\n", indent, jstmt)
			terminated^ = true
		} else {
			// Fallthrough jump to next block: still ends this block!
			terminated^ = true
		}
		return true
	}

	// Structured Jmp_False / Jmp_True
	if ins.op == .Jmp_False || ins.op == .Jmp_True {
		cond_v, _ := sv(e, cur[:], nl, sp - 1)
		target_pc := int(ins.a)
		pop(cur)
		jmp := stackify_jump_stmt(plan, bi, target_pc)
		if jmp != "" {
			cond_expr := fmt.tprintf("!%s", cond_v) if ins.op == .Jmp_False else cond_v
			fmt.sbprintf(sb, "%sif %s {{\n", indent, cond_expr)
			emit_block_transfer(e, an, cur[:], target_pc, fmt.tprintf("%s\t", indent))
			fmt.sbprintf(sb, "%s\t%s\n%s}}\n", indent, jmp, indent)
		}
		return true
	}

	return emit_ins(e, an, f, pc, ins, cur, indent, terminated)
}

// Copies any locals or stack slots whose types narrow/widen on entry to `target_pc`
// (for example `t_null` merging into a concrete class/interface type).
emit_block_transfer :: proc(e: ^TP_Emit, an: ^TP_Func_Analysis, cur: []^loki.Type, target_pc: int, indent: string) {
	if target_pc < 0 || target_pc >= len(an.states) || !an.reached[target_pc] do return
	dst := an.states[target_pc]
	nl := an.f.n_locals
	for i in 0 ..< min(len(cur), len(dst)) {
		if cur[i] == nil || dst[i] == nil do continue
		cf := tp_compute_type(e.prog, cur[i])
		ct := tp_compute_type(e.prog, dst[i])
		if cf == ct do continue
		if i < nl {
			src_v := local_name(e, i, cf)
			dst_v := local_name(e, i, ct)
			fmt.sbprintf(&e.sb, "%s%s = %s\n", indent, dst_v, coerce_expr(e, src_v, cf, ct))
		} else {
			d := i - nl
			src_v := stack_name(e, d, cf)
			dst_v := stack_name(e, d, ct)
			fmt.sbprintf(&e.sb, "%s%s = %s\n", indent, dst_v, coerce_expr(e, src_v, cf, ct))
		}
	}
}

// Emits one instruction (or fused pair) and updates `cur` in lockstep with tp_step.
emit_ins :: proc(
	e: ^TP_Emit,
	an: ^TP_Func_Analysis,
	f: ^loki.Func,
	pc: int,
	ins: loki.Instr,
	cur: ^[dynamic]^loki.Type,
	indent: string,
	terminated: ^bool,
) -> bool {
	sb := &e.sb
	prog := e.prog
	nl := f.n_locals
	sp := len(cur) - nl

	// Helper: name of stack entry at depth d (0 = bottom of expr stack)
	sv :: proc(e: ^TP_Emit, cur: []^loki.Type, nl, d: int) -> (string, ^loki.Type) {
		t := cur[nl + d]
		return stack_name(e, d, t), t
	}

	// --- Fused Str_Next / Str_Next_Char / Map_Next + Jmp_False ---
	if (ins.op == .Str_Next || ins.op == .Str_Next_Char || ins.op == .Map_Next) &&
	   pc + 1 < len(f.code) && f.code[pc + 1].op == .Jmp_False {
		exit_pc := int(f.code[pc + 1].a)
		next_pc := pc + 2
		subj_v, subj_t := sv(e, cur[:], nl, sp - 1)
		cur_var := local_name(e, int(ins.a), prog.t_int)
		e.tmp_seq += 1
		id := e.tmp_seq
		#partial switch ins.op {
		case .Str_Next:
			fmt.sbprintf(sb, "%s_i%d, _r%d, _ok%d := _loki_str_next(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			fmt.sbprintf(sb, "%s\t_pc = %d; continue\n%s}}\n", indent, an.block_id[exit_pc], indent)
			append(cur, prog.t_int)
			append(cur, prog.t_int)
			fmt.sbprintf(sb, "%s%s = _i%d\n", indent, stack_name(e, sp - 1, prog.t_int), id)
			fmt.sbprintf(sb, "%s%s = _r%d\n", indent, stack_name(e, sp, prog.t_int), id)
		case .Str_Next_Char:
			fmt.sbprintf(sb, "%s_i%d, _c%d, _ok%d := _loki_str_next_char(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			fmt.sbprintf(sb, "%s\t_pc = %d; continue\n%s}}\n", indent, an.block_id[exit_pc], indent)
			append(cur, prog.t_int)
			append(cur, prog.t_string)
			fmt.sbprintf(sb, "%s%s = _i%d\n", indent, stack_name(e, sp - 1, prog.t_int), id)
			fmt.sbprintf(sb, "%s%s = _c%d\n", indent, stack_name(e, sp, prog.t_string), id)
		case .Map_Next:
			kt := tp_compute_type(prog, subj_t.key)
			vt := tp_compute_type(prog, subj_t.elem)
			fmt.sbprintf(sb, "%s_k%d, _v%d, _ok%d := _loki_map_next(%s, &%s)\n", indent, id, id, id, subj_v, cur_var)
			fmt.sbprintf(sb, "%sif !_ok%d {{\n", indent, id)
			pop(cur)
			emit_block_transfer(e, an, cur[:], exit_pc, fmt.tprintf("%s\t", indent))
			fmt.sbprintf(sb, "%s\t_pc = %d; continue\n%s}}\n", indent, an.block_id[exit_pc], indent)
			append(cur, kt)
			append(cur, vt)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, kt), widen_from_storage(e, fmt.tprintf("_k%d", id), subj_t.key))
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp, vt), widen_from_storage(e, fmt.tprintf("_v%d", id), subj_t.elem))
		}
		emit_block_transfer(e, an, cur[:], next_pc, indent)
		fmt.sbprintf(sb, "%s_pc = %d; continue\n", indent, an.block_id[next_pc])
		terminated^ = true
		return true
	}

	// --- Jmp_Ok ---
	if ins.op == .Jmp_Ok {
		top_v, res_t := sv(e, cur[:], nl, sp - 1)
		target_pc := int(ins.a)
		ok_t := prog.t_null if res_t.elem.kind == .Void else tp_compute_type(prog, res_t.elem)
		fmt.sbprintf(sb, "%sif !(%s).is_err {{\n", indent, top_v)
		if res_t.elem.kind != .Void {
			fmt.sbprintf(sb, "%s\t%s = (%s).val\n", indent, stack_name(e, sp - 1, ok_t), top_v)
		} else {
			fmt.sbprintf(sb, "%s\t%s = nil\n", indent, stack_name(e, sp - 1, ok_t))
		}
		saved := cur[nl + sp - 1]
		cur[nl + sp - 1] = ok_t
		emit_block_transfer(e, an, cur[:], target_pc, fmt.tprintf("%s\t", indent))
		cur[nl + sp - 1] = saved
		fmt.sbprintf(sb, "%s\t_pc = %d; continue\n%s}}\n", indent, an.block_id[target_pc], indent)
		emit_block_transfer(e, an, cur[:], pc + 1, indent)
		fmt.sbprintf(sb, "%s_pc = %d; continue\n", indent, an.block_id[pc + 1])
		terminated^ = true
		return true
	}

	// --- Normal instructions ---
	#partial switch ins.op {
	case .Nop, .Init_Check, .Mark, .Clear_Local:
		// Clear_Local / Mark are compile-time tracked only.

	case .Drop_To:
		// Handled by tp_step below.

	case .Const, .Const_Val:
		v := prog.consts[ins.a]
		#partial switch v.kind {
		case .Nil:
			fmt.sbprintf(sb, "%s%s = nil\n", indent, stack_name(e, sp, prog.t_null))
		case .Int:
			if v.i == min(i64) {
				fmt.sbprintf(sb, "%s%s = min(i64)\n", indent, stack_name(e, sp, prog.t_int))
			} else {
				fmt.sbprintf(sb, "%s%s = %d\n", indent, stack_name(e, sp, prog.t_int), v.i)
			}
		case .UInt:
			fmt.sbprintf(sb, "%s%s = 0x%X\n", indent, stack_name(e, sp, prog.t_u64), v.uv)
		case .Float:
			if math.is_nan(v.f) || math.is_inf(v.f, 0) {
				fmt.sbprintf(sb, "%s%s = transmute(f64)u64(0x%X)\n", indent, stack_name(e, sp, prog.t_float), transmute(u64)v.f)
			} else {
				fmt.sbprintf(sb, "%s%s = %.17g\n", indent, stack_name(e, sp, prog.t_float), v.f)
			}
		case .Bool:
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp, prog.t_bool), "true" if v.b else "false")
		case .Str:
			fmt.sbprintf(sb, "%s%s = %q\n", indent, stack_name(e, sp, prog.t_string), loki.as_string(v))
		case .Bin:
			bs := loki.as_bytes(v)
			fmt.sbprintf(sb, "%s%s = []u8{{", indent, stack_name(e, sp, prog.t_binary))
			for b, i in bs {
				if i > 0 do strings.write_string(sb, ", ")
				fmt.sbprintf(sb, "%d", b)
			}
			strings.write_string(sb, "}\n")
		case .Func:
			fo := (^loki.Func_Obj)(v.obj)
			ft := tp_func_type(prog, fo.func)
			fmt.sbprintf(sb, "%s%s = %s{{call = _wrap_fn_%d, env = nil}}\n",
				indent, stack_name(e, sp, ft), odin_type(e, ft), fo.func.index)
		}

	case .Push_Nil:
		fmt.sbprintf(sb, "%s%s = nil\n", indent, stack_name(e, sp, prog.t_null))

	case .Zero:
		t := prog.types[ins.a]
		ct := tp_compute_type(prog, t)
		if ct.kind == .Map {
			fmt.sbprintf(sb, "%s%s = _loki_map_new(%s, %s)\n",
				indent, stack_name(e, sp, ct), odin_storage_type(e, ct.key), odin_storage_type(e, ct.elem))
		} else {
			fmt.sbprintf(sb, "%s%s = {{}}\n", indent, stack_name(e, sp, ct))
		}

	case .Pop:
		// No runtime op needed.

	case .Dup:
		k := int(ins.a)
		for i in 0 ..< k {
			src_v, src_t := sv(e, cur[:], nl, sp - k + i)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp + i, src_t), src_v)
		}

	case .Load_Local, .Load_Local_Val, .Take_Local:
		lt := cur[ins.a]
		if lt == nil do lt = prog.t_null
		fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp, lt), local_name(e, int(ins.a), lt))

	case .Store_Local, .Store_Local_Val:
		src_v, src_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = %s\n", indent, local_name(e, int(ins.a), src_t), src_v)

	case .Inc_Local_I:
		lt := cur[ins.a]
		fmt.sbprintf(sb, "%s%s += %d\n", indent, local_name(e, int(ins.a), lt), ins.b)

	case .Load_Global:
		gt := prog.globals[ins.a].type
		fmt.sbprintf(sb, "%s%s = g_%d\n", indent, stack_name(e, sp, gt), ins.a)

	case .Store_Global:
		src_v, src_t := sv(e, cur[:], nl, sp - 1)
		gt := prog.globals[ins.a].type
		fmt.sbprintf(sb, "%sg_%d = %s\n", indent, ins.a, coerce_expr(e, src_v, src_t, gt))

	case .Field:
		obj_v, obj_t := sv(e, cur[:], nl, sp - 1)
		fld := obj_t.fields[ins.a]
		if !obj_t.is_value {
			fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference accessing field '%s'\")\n", indent, obj_v, fld.name)
		}
		expr := widen_from_storage(e, fmt.tprintf("%s.f_%s", obj_v, fld.name), fld.type)
		fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, fld.type), expr)

	case .Set_Field:
		obj_v, obj_t := sv(e, cur[:], nl, sp - 2)
		val_v, val_t := sv(e, cur[:], nl, sp - 1)
		fld := obj_t.fields[ins.a]
		if !obj_t.is_value {
			fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference writing field '%s'\")\n", indent, obj_v, fld.name)
		}
		fmt.sbprintf(sb, "%s%s.f_%s = %s\n", indent, obj_v, fld.name, narrow_to_storage(e, val_v, val_t, fld.type))

	case .Set_Val_Field:
		obj_v, obj_t := sv(e, cur[:], nl, sp - 2)
		val_v, val_t := sv(e, cur[:], nl, sp - 1)
		fld := obj_t.fields[ins.a]
		fmt.sbprintf(sb, "%s%s.f_%s = %s\n", indent, obj_v, fld.name, narrow_to_storage(e, val_v, val_t, fld.type))

	case .Copy_Struct:
		obj_v, obj_t := sv(e, cur[:], nl, sp - 1)
		if !obj_t.is_value {
			fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference\")\n", indent, obj_v)
			e.tmp_seq += 1
			fmt.sbprintf(sb, "%s_cp%d := new(T_%d); _cp%d^ = %s^; %s = _cp%d\n",
				indent, e.tmp_seq, obj_t.index, e.tmp_seq, obj_v, obj_v, e.tmp_seq)
		}
		// Value structs copy by value automatically in Odin!

	case .Index:
		c_v, c_t := sv(e, cur[:], nl, sp - 2)
		i_v, _ := sv(e, cur[:], nl, sp - 1)
		#partial switch c_t.kind {
		case .Slice:
			expr := widen_from_storage(e, fmt.tprintf("_loki_slice_get(%s, %s)", c_v, i_v), c_t.elem)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 2, c_t.elem), expr)
		case .Fixed_Array:
			fmt.sbprintf(sb, "%sif %s < 0 || %s >= %d do _loki_panic(\"array index out of range\")\n", indent, i_v, i_v, c_t.array_len)
			expr := widen_from_storage(e, fmt.tprintf("%s[%s]", c_v, i_v), c_t.elem)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 2, c_t.elem), expr)
		case .Binary:
			fmt.sbprintf(sb, "%s%s = _loki_bin_index(%s, %s)\n", indent, stack_name(e, sp - 2, prog.t_int), c_v, i_v)
		}

	case .Set_Index:
		c_v, c_t := sv(e, cur[:], nl, sp - 3)
		i_v, _ := sv(e, cur[:], nl, sp - 2)
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s_loki_slice_set(%s, %s, %s)\n", indent, c_v, i_v, narrow_to_storage(e, v_v, v_t, c_t.elem))

	case .Set_Val_Index:
		c_v, c_t := sv(e, cur[:], nl, sp - 3)
		i_v, _ := sv(e, cur[:], nl, sp - 2)
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%sif %s < 0 || %s >= %d do _loki_panic(\"array index out of range\")\n", indent, i_v, i_v, c_t.array_len)
		fmt.sbprintf(sb, "%s%s[%s] = %s\n", indent, c_v, i_v, narrow_to_storage(e, v_v, v_t, c_t.elem))

	case .Index_Local:
		lt := cur[ins.a]
		lv := local_name(e, int(ins.a), lt)
		i_v, _ := sv(e, cur[:], nl, sp - 1)
		if lt.kind == .Fixed_Array {
			fmt.sbprintf(sb, "%sif %s < 0 || %s >= %d do _loki_panic(\"array index out of range\")\n", indent, i_v, i_v, lt.array_len)
			expr := widen_from_storage(e, fmt.tprintf("%s[%s]", lv, i_v), lt.elem)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, lt.elem), expr)
		} else {
			expr := widen_from_storage(e, fmt.tprintf("_loki_slice_get(%s, %s)", lv, i_v), lt.elem)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, lt.elem), expr)
		}

	case .Set_Index_Local:
		lt := cur[ins.a]
		lv := local_name(e, int(ins.a), lt)
		i_v, _ := sv(e, cur[:], nl, sp - 2)
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s_loki_slice_set(%s, %s, %s)\n", indent, lv, i_v, narrow_to_storage(e, v_v, v_t, lt.elem))

	case .Str_Index:
		s_v, _ := sv(e, cur[:], nl, sp - 2)
		i_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_str_index(%s, %s)\n", indent, stack_name(e, sp - 2, prog.t_int), s_v, i_v)

	case .Slice:
		has_lo := (ins.a & 1) != 0
		has_hi := (ins.a & 2) != 0
		n_extra := (1 if has_lo else 0) + (1 if has_hi else 0)
		c_idx := sp - 1 - n_extra
		c_v, c_t := sv(e, cur[:], nl, c_idx)
		lo_e := "i64(0)"
		hi_e := ""
		p := c_idx + 1
		if has_lo { lo_e, _ = sv(e, cur[:], nl, p); p += 1 }
		if has_hi { hi_e, _ = sv(e, cur[:], nl, p) }
		#partial switch c_t.kind {
		case .String:
			if hi_e == "" do hi_e = fmt.tprintf("i64(len(%s))", c_v)
			fmt.sbprintf(sb, "%s%s = _loki_str_slice(%s, %s, %s)\n", indent, c_v, c_v, lo_e, hi_e)
		case .Binary:
			if hi_e == "" do hi_e = fmt.tprintf("i64(len(%s))", c_v)
			fmt.sbprintf(sb, "%s%s = _loki_bin_slice(%s, %s, %s)\n", indent, c_v, c_v, lo_e, hi_e)
		case .Slice:
			if hi_e == "" do hi_e = fmt.tprintf("_loki_slice_len(%s)", c_v)
			fmt.sbprintf(sb, "%s%s = _loki_slice_sub(%s, %s, %s)\n", indent, c_v, c_v, lo_e, hi_e)
		}

	case .Fixed_To_Slice:
		st := prog.types[ins.a]
		has_lo := (ins.b & 1) != 0
		has_hi := (ins.b & 2) != 0
		n_extra := (1 if has_lo else 0) + (1 if has_hi else 0)
		c_idx := sp - 1 - n_extra
		c_v, c_t := sv(e, cur[:], nl, c_idx)
		lo_e := "i64(0)"
		hi_e := fmt.tprintf("i64(%d)", c_t.array_len)
		p := c_idx + 1
		if has_lo { lo_e, _ = sv(e, cur[:], nl, p); p += 1 }
		if has_hi { hi_e, _ = sv(e, cur[:], nl, p) }
		e.tmp_seq += 1
		id := e.tmp_seq
		fmt.sbprintf(sb, "%sif %s < 0 || %s < %s || %s > %d do _loki_panic(\"slice bounds out of range\")\n",
			indent, lo_e, hi_e, lo_e, hi_e, c_t.array_len)
		fmt.sbprintf(sb, "%s_b%d := new([dynamic]%s); append(_b%d, ..%s[%s:%s])\n",
			indent, id, odin_storage_type(e, st.elem), id, c_v, lo_e, hi_e)
		fmt.sbprintf(sb, "%s%s = %s{{buf = _b%d, lo = 0, hi = len(_b%d^)}}\n",
			indent, stack_name(e, c_idx, st), odin_type(e, st), id, id)

	case .Len:
		c_v, c_t := sv(e, cur[:], nl, sp - 1)
		dst := stack_name(e, sp - 1, prog.t_int)
		#partial switch c_t.kind {
		case .String, .Binary: fmt.sbprintf(sb, "%s%s = i64(len(%s))\n", indent, dst, c_v)
		case .Slice:           fmt.sbprintf(sb, "%s%s = _loki_slice_len(%s)\n", indent, dst, c_v)
		case .Fixed_Array:     fmt.sbprintf(sb, "%s%s = %d\n", indent, dst, c_t.array_len)
		case .Map:             fmt.sbprintf(sb, "%s%s = _loki_map_len(%s)\n", indent, dst, c_v)
		case:                  fmt.sbprintf(sb, "%s%s = 0\n", indent, dst)
		}

	// --- Arithmetic & Bitwise ---
	case .Add_I: emit_binop(e, cur[:], nl, sp, "+", indent)
	case .Sub_I: emit_binop(e, cur[:], nl, sp, "-", indent)
	case .Mul_I: emit_binop(e, cur[:], nl, sp, "*", indent)
	case .And_I: emit_binop(e, cur[:], nl, sp, "&", indent)
	case .Or_I:  emit_binop(e, cur[:], nl, sp, "|", indent)
	case .Xor_I: emit_binop(e, cur[:], nl, sp, "~", indent) // Odin bitwise XOR is ~
	case .Div_I:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_div_i(%s, %s)\n", indent, a_v, a_v, b_v)
	case .Mod_I:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_mod_i(%s, %s)\n", indent, a_v, a_v, b_v)
	case .Div_U:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_div_u(%s, %s)\n", indent, a_v, a_v, b_v)
	case .Mod_U:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_mod_u(%s, %s)\n", indent, a_v, a_v, b_v)
	case .Shl_I:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = %s << (u64(%s) & 63)\n", indent, a_v, a_v, b_v)
	case .Shr_I:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = %s >> (u64(%s) & 63)\n", indent, a_v, a_v, b_v)
	case .Shr_U:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = u64(%s) >> (u64(%s) & 63)\n", indent, a_v, a_v, b_v)
	case .Add_F: emit_binop(e, cur[:], nl, sp, "+", indent)
	case .Sub_F: emit_binop(e, cur[:], nl, sp, "-", indent)
	case .Mul_F: emit_binop(e, cur[:], nl, sp, "*", indent)
	case .Div_F: emit_binop(e, cur[:], nl, sp, "/", indent)
	case .Mod_F:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = math.mod(%s, %s)\n", indent, a_v, a_v, b_v)
	case .Neg_I, .Neg_F:
		a_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = -%s\n", indent, a_v, a_v)
	case .Not:
		a_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = !%s\n", indent, a_v, a_v)
	case .BNot:
		a_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = ~%s\n", indent, a_v, a_v)

	// --- Comparisons ---
	case .Eq_I, .Eq_F, .Eq_B, .Eq_Val: emit_cmp(e, cur[:], nl, sp, "==", indent)
	case .Ne_I, .Ne_F, .Ne_B, .Ne_Val: emit_cmp(e, cur[:], nl, sp, "!=", indent)
	case .Lt_I, .Lt_U, .Lt_F:          emit_cmp(e, cur[:], nl, sp, "<", indent)
	case .Le_I, .Le_U, .Le_F:          emit_cmp(e, cur[:], nl, sp, "<=", indent)
	case .Gt_I, .Gt_U, .Gt_F:          emit_cmp(e, cur[:], nl, sp, ">", indent)
	case .Ge_I, .Ge_U, .Ge_F:          emit_cmp(e, cur[:], nl, sp, ">=", indent)
	case .Eq_Ref, .Ne_Ref:
		a_v, a_t := sv(e, cur[:], nl, sp - 2)
		b_v, b_t := sv(e, cur[:], nl, sp - 1)
		op_s := "==" if ins.op == .Eq_Ref else "!="
		dst := stack_name(e, sp - 2, prog.t_bool)
		if a_t == prog.t_null && b_t == prog.t_null {
			fmt.sbprintf(sb, "%s%s = %s\n", indent, dst, "true" if ins.op == .Eq_Ref else "false")
		} else if a_t == prog.t_null {
			fmt.sbprintf(sb, "%s%s = %s %s %s\n", indent, dst, coerce_expr(e, a_v, a_t, b_t), op_s, b_v)
		} else if b_t == prog.t_null {
			fmt.sbprintf(sb, "%s%s = %s %s %s\n", indent, dst, a_v, op_s, coerce_expr(e, b_v, b_t, a_t))
		} else {
			fmt.sbprintf(sb, "%s%s = %s %s %s\n", indent, dst, a_v, op_s, b_v)
		}
	case .Cmp_S:
		ops := [6]string{"==", "!=", "<", "<=", ">", ">="}
		emit_cmp(e, cur[:], nl, sp, ops[ins.a], indent)

	case .Concat:
		a_v, _ := sv(e, cur[:], nl, sp - 2); b_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = strings.concatenate({{%s, %s}})\n", indent, a_v, a_v, b_v)

	// --- Conversions & Narrowing ---
	case .I2F, .U2F:
		d := sp - 1 - int(ins.a)
		v, _ := sv(e, cur[:], nl, d)
		fmt.sbprintf(sb, "%s%s = f64(%s)\n", indent, stack_name(e, d, prog.t_float), v)
	case .F2I:
		v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = i64(%s)\n", indent, stack_name(e, sp - 1, prog.t_int), v)
	case .F2U:
		v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = u64(%s)\n", indent, stack_name(e, sp - 1, prog.t_u64), v)
	case .B2I:
		v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = 1 if %s else 0\n", indent, stack_name(e, sp - 1, prog.t_int), v)
	case .Narrow:
		v, _ := sv(e, cur[:], nl, sp - 1)
		sk := loki.Scalar_Kind(ins.a)
		#partial switch sk {
		case .I8:  fmt.sbprintf(sb, "%s%s = i64(i8(%s))\n", indent, stack_name(e, sp - 1, prog.t_int), v)
		case .I16: fmt.sbprintf(sb, "%s%s = i64(i16(%s))\n", indent, stack_name(e, sp - 1, prog.t_int), v)
		case .I32: fmt.sbprintf(sb, "%s%s = i64(i32(%s))\n", indent, stack_name(e, sp - 1, prog.t_int), v)
		case .I64: fmt.sbprintf(sb, "%s%s = i64(%s)\n", indent, stack_name(e, sp - 1, prog.t_int), v)
		case .U8:  fmt.sbprintf(sb, "%s%s = u64(u8(%s))\n", indent, stack_name(e, sp - 1, prog.t_u64), v)
		case .U16: fmt.sbprintf(sb, "%s%s = u64(u16(%s))\n", indent, stack_name(e, sp - 1, prog.t_u64), v)
		case .U32: fmt.sbprintf(sb, "%s%s = u64(u32(%s))\n", indent, stack_name(e, sp - 1, prog.t_u64), v)
		case .U64: fmt.sbprintf(sb, "%s%s = u64(%s)\n", indent, stack_name(e, sp - 1, prog.t_u64), v)
		case .F32: fmt.sbprintf(sb, "%s%s = f64(f32(%s))\n", indent, stack_name(e, sp - 1, prog.t_float), v)
		}

	// --- Control flow ---
	case .Jmp:
		target_pc := int(ins.a)
		emit_block_transfer(e, an, cur[:], target_pc, indent)
		fmt.sbprintf(sb, "%s_pc = %d; continue\n", indent, an.block_id[target_pc])
		terminated^ = true
		return true

	case .Jmp_False, .Jmp_True:
		cond_v, _ := sv(e, cur[:], nl, sp - 1)
		target_pc := int(ins.a)
		pop(cur)
		cond_expr := fmt.tprintf("!%s", cond_v) if ins.op == .Jmp_False else cond_v
		fmt.sbprintf(sb, "%sif %s {{\n", indent, cond_expr)
		emit_block_transfer(e, an, cur[:], target_pc, fmt.tprintf("%s\t", indent))
		fmt.sbprintf(sb, "%s\t_pc = %d; continue\n%s}}\n", indent, an.block_id[target_pc], indent)
		return true // already popped cur

	case .Ret:
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%sreturn %s\n", indent, coerce_expr(e, v_v, v_t, f.ret))
		terminated^ = true
		return true

	case .Ret_Void:
		fmt.sbprintf(sb, "%sreturn\n", indent)
		terminated^ = true
		return true

	case .Missing_Ret:
		fmt.sbprintf(sb, "%s_loki_panic(\"function '%s' reached its end without returning a value\")\n", indent, f.name)
		terminated^ = true
		return true

	case .To_Err:
		v_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"returned a null Error\")\n", indent, v_v)
		fmt.sbprintf(sb, "%s%s = %s{{err = %s, is_err = true}}\n",
			indent, stack_name(e, sp - 1, f.ret), odin_type(e, f.ret), v_v)

	case .From_Err:
		v_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = (^T_%d)((%s).err)\n",
			indent, stack_name(e, sp - 1, prog.t_error), prog.t_error.index, v_v)

	// --- Calls ---
	case .Call, .Call_Method:
		g := prog.funcs[ins.a]
		argc := int(ins.b)
		first := sp - argc
		if g.native != nil {
			emit_native_call(e, g, cur[:], nl, first, indent)
		} else {
			has_ret := g.ret != nil && g.ret.kind != .Void
			strings.write_string(sb, indent)
			if has_ret {
				fmt.sbprintf(sb, "%s = ", stack_name(e, first, g.ret))
			}
			fmt.sbprintf(sb, "fn_%d(", g.index)
			param_idx := 0
			for i in 0 ..< argc {
				if i > 0 do strings.write_string(sb, ", ")
				av, at := sv(e, cur[:], nl, first + i)
				expected_t: ^loki.Type
				if g.owner != nil && i == 0 {
					expected_t = g.owner
				} else {
					expected_t = g.params[param_idx]
					param_idx += 1
				}
				strings.write_string(sb, coerce_expr(e, av, at, expected_t))
			}
			strings.write_string(sb, ")\n")
		}

	case .Call_Value:
		argc := int(ins.b)
		first := sp - argc - 1
		fv, ft := sv(e, cur[:], nl, first)
		fmt.sbprintf(sb, "%sif (%s).call == nil do _loki_panic(\"null function value\")\n", indent, fv)
		has_ret := ft != nil && ft.ret != nil && ft.ret.kind != .Void
		strings.write_string(sb, indent)
		if has_ret do fmt.sbprintf(sb, "%s = ", stack_name(e, first, ft.ret))
		fmt.sbprintf(sb, "(%s).call((%s).env", fv, fv)
		for i in 0 ..< argc {
			av, at := sv(e, cur[:], nl, first + 1 + i)
			fmt.sbprintf(sb, ", %s", coerce_expr(e, av, at, ft.params[i]))
		}
		strings.write_string(sb, ")\n")

	case .Call_Field:
		argc := int(ins.b & 0xFFFF)
		pass_self := (ins.b >> 16) != 0
		first := sp - argc - 1
		ov, ot := sv(e, cur[:], nl, first)
		fld := ot.fields[ins.a]
		ft := fld.type
		if !ot.is_value {
			fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference calling field '%s'\")\n", indent, ov, fld.name)
		}
		e.tmp_seq += 1
		id := e.tmp_seq
		fmt.sbprintf(sb, "%s_cf%d := %s.f_%s\n", indent, id, ov, fld.name)
		fmt.sbprintf(sb, "%sif _cf%d.call == nil do _loki_panic(\"null function field '%s'\")\n", indent, id, fld.name)
		has_ret := ft != nil && ft.ret != nil && ft.ret.kind != .Void
		strings.write_string(sb, indent)
		if has_ret do fmt.sbprintf(sb, "%s = ", stack_name(e, first, ft.ret))
		fmt.sbprintf(sb, "_cf%d.call(_cf%d.env", id, id)
		pi := 0
		if pass_self {
			fmt.sbprintf(sb, ", %s", coerce_expr(e, ov, ot, ft.params[0]))
			pi = 1
		}
		for i in 0 ..< argc {
			av, at := sv(e, cur[:], nl, first + 1 + i)
			fmt.sbprintf(sb, ", %s", coerce_expr(e, av, at, ft.params[pi + i]))
		}
		strings.write_string(sb, ")\n")

	case .Call_Iface:
		argc := int(ins.b)
		first := sp - argc
		rv, rt := sv(e, cur[:], nl, first)
		mname := prog.names[ins.a]
		// Devirtualize directly if receiver has a known concrete struct/class type!
		if rt != nil && rt.kind == .Struct {
			for m in rt.methods {
				if m.name == mname && m.func != nil {
					if !rt.is_value {
						fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference calling '%s'\")\n", indent, rv, mname)
					}
					strings.write_string(sb, indent)
					if m.ret != nil && m.ret.kind != .Void {
						fmt.sbprintf(sb, "%s = ", stack_name(e, first, m.ret))
					}
					fmt.sbprintf(sb, "fn_%d(%s", m.func.index, rv)
					for i in 1 ..< argc {
						av, at := sv(e, cur[:], nl, first + i)
						fmt.sbprintf(sb, ", %s", coerce_expr(e, av, at, m.func.params[i - 1]))
					}
					strings.write_string(sb, ")\n")
					break
				}
			}
		} else {
			var_ret: ^loki.Type = nil
			if rt != nil && rt.kind == .Interface {
				for m in rt.methods {
					if m.name == mname { var_ret = m.ret; break }
				}
			}
			fmt.sbprintf(sb, "%sif (%s).ptr == nil do _loki_panic(\"null interface calling '%s'\")\n", indent, rv, mname)
			fmt.sbprintf(sb, "%sswitch (%s).tid {{\n", indent, rv)
			for tid in e.tp.used_types {
				st := prog.types[tid]
				if st.kind != .Struct do continue
				for m in st.methods {
					if m.name == mname && m.func != nil {
						fmt.sbprintf(sb, "%scase %d:\n%s\t", indent, st.index, indent)
						if var_ret != nil && var_ret.kind != .Void {
							fmt.sbprintf(sb, "%s = ", stack_name(e, first, var_ret))
						}
						recv_unbox := fmt.tprintf("((^%s)((%s).ptr))^", odin_type(e, st), rv)
						fmt.sbprintf(sb, "fn_%d(%s", m.func.index, recv_unbox)
						for i in 1 ..< argc {
							av, at := sv(e, cur[:], nl, first + i)
							fmt.sbprintf(sb, ", %s", coerce_expr(e, av, at, m.func.params[i - 1]))
						}
						strings.write_string(sb, ")\n")
						break
					}
				}
			}
			fmt.sbprintf(sb, "%scase: _loki_panic(\"interface method '%s' not found\")\n%s}}\n", indent, mname, indent)
		}

	case .Iface_Field:
		rv, rt := sv(e, cur[:], nl, sp - 1)
		fname := prog.names[ins.a]
		if rt != nil && rt.kind == .Struct {
			for fld in rt.fields {
				if fld.name == fname {
					if !rt.is_value {
						fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference reading '%s'\")\n", indent, rv, fname)
					}
					val := widen_from_storage(e, fmt.tprintf("%s.f_%s", rv, fname), fld.type)
					fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, fld.type), val)
					break
				}
			}
		} else if fname == "len" && rt != nil && (rt.kind == .String || rt.kind == .Slice || rt.kind == .Fixed_Array || rt.kind == .Binary || rt.kind == .Map) {
			len_e := fmt.tprintf("i64(len(%s))", rv)
			if rt.kind == .Slice do len_e = fmt.tprintf("_loki_slice_len(%s)", rv)
			else if rt.kind == .Map do len_e = fmt.tprintf("_loki_map_len(%s)", rv)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 1, prog.t_int), len_e)
		} else {
			ft: ^loki.Type = prog.t_any
			if rt != nil && rt.kind == .Interface {
				for fld in rt.fields do if fld.name == fname { ft = fld.type; break }
			}
			fmt.sbprintf(sb, "%sif (%s).ptr == nil do _loki_panic(\"null interface reading '%s'\")\n", indent, rv, fname)
			fmt.sbprintf(sb, "%sswitch (%s).tid {{\n", indent, rv)
			for tid in e.tp.used_types {
				st := prog.types[tid]
				if st.kind == .Struct {
					for fld in st.fields {
						if fld.name == fname {
							unbox := fmt.tprintf("((^%s)((%s).ptr))^", odin_type(e, st), rv)
							val := widen_from_storage(e, fmt.tprintf("(%s).f_%s", unbox, fname), fld.type)
							fmt.sbprintf(sb, "%scase %d: %s = %s\n",
								indent, st.index, stack_name(e, sp - 1, ft), coerce_expr(e, val, fld.type, ft))
							break
						}
					}
				} else if fname == "len" && (st.kind == .String || st.kind == .Slice || st.kind == .Fixed_Array || st.kind == .Binary || st.kind == .Map) {
					unbox := fmt.tprintf("((^%s)((%s).ptr))^", odin_type(e, st), rv)
					len_e := fmt.tprintf("i64(len(%s))", unbox)
					if st.kind == .Slice do len_e = fmt.tprintf("_loki_slice_len(%s)", unbox)
					else if st.kind == .Map do len_e = fmt.tprintf("_loki_map_len(%s)", unbox)
					fmt.sbprintf(sb, "%scase %d: %s = %s\n", indent, st.index, stack_name(e, sp - 1, ft), len_e)
				}
			}
			fmt.sbprintf(sb, "%scase: _loki_panic(\"interface field '%s' not found\")\n%s}}\n", indent, fname, indent)
		}

	case .Iface_Set_Field:
		rv, rt := sv(e, cur[:], nl, sp - 2)
		vv, vt := sv(e, cur[:], nl, sp - 1)
		fname := prog.names[ins.a]
		if rt != nil && rt.kind == .Struct && !rt.is_value {
			for fld in rt.fields {
				if fld.name == fname {
					fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference writing '%s'\")\n", indent, rv, fname)
					fmt.sbprintf(sb, "%s%s.f_%s = %s\n", indent, rv, fname, narrow_to_storage(e, vv, vt, fld.type))
					break
				}
			}
		} else {
			fmt.sbprintf(sb, "%sif (%s).ptr == nil do _loki_panic(\"null interface writing '%s'\")\n", indent, rv, fname)
			fmt.sbprintf(sb, "%sswitch (%s).tid {{\n", indent, rv)
			for tid in e.tp.used_types {
				st := prog.types[tid]
				if st.kind == .Struct && !st.is_value {
					for fld in st.fields {
						if fld.name == fname {
							fmt.sbprintf(sb, "%scase %d: ((^%s)((%s).ptr))^.f_%s = %s\n",
								indent, st.index, odin_type(e, st), rv, fname, narrow_to_storage(e, vv, vt, fld.type))
							break
						}
					}
				}
			}
			fmt.sbprintf(sb, "%scase: _loki_panic(\"cannot write field '%s' on this type\")\n%s}}\n", indent, fname, indent)
		}

	case .Is:
		rv, rt := sv(e, cur[:], nl, sp - 1)
		target := prog.types[ins.a]
		dst := stack_name(e, sp - 1, prog.t_bool)
		if rt.kind != .Interface {
			same := tp_compute_type(prog, rt) == tp_compute_type(prog, target)
			fmt.sbprintf(sb, "%s%s = %s\n", indent, dst, "true" if same else "false")
		} else if target.kind == .Interface {
			fmt.sbprintf(sb, "%s%s = _loki_is_iface_%d(%s)\n", indent, dst, target.index, rv)
		} else {
			ct := tp_compute_type(prog, target)
			fmt.sbprintf(sb, "%s%s = (%s).ptr != nil && (%s).tid == %d\n", indent, dst, rv, rv, ct.index)
		}

	case .Cast:
		rv, rt := sv(e, cur[:], nl, sp - 1)
		target := prog.types[ins.a]
		ct := tp_compute_type(prog, target)
		dst := stack_name(e, sp - 1, ct)
		if rt.kind == .Interface && ct.kind != .Interface {
			fmt.sbprintf(sb, "%sif (%s).ptr == nil || (%s).tid != %d do _loki_panic(\"cast failed to '%s'\")\n",
				indent, rv, rv, ct.index, target.name)
			fmt.sbprintf(sb, "%s%s = ((^%s)((%s).ptr))^\n", indent, dst, odin_type(e, ct), rv)
		} else {
			fmt.sbprintf(sb, "%s%s = %s\n", indent, dst, coerce_expr(e, rv, rt, ct))
		}

	// --- Constructors ---
	case .Make_Struct:
		t := prog.types[ins.a]
		nf := len(t.fields)
		first := sp - nf
		if t.is_value {
			fmt.sbprintf(sb, "%s%s = T_%d{{", indent, stack_name(e, first, t), t.index)
			for fld, i in t.fields {
				if i > 0 do strings.write_string(sb, ", ")
				av, at := sv(e, cur[:], nl, first + i)
				fmt.sbprintf(sb, "f_%s = %s", fld.name, narrow_to_storage(e, av, at, fld.type))
			}
			strings.write_string(sb, "}\n")
		} else {
			e.tmp_seq += 1
			id := e.tmp_seq
			fmt.sbprintf(sb, "%s_o%d := new(T_%d); _o%d^ = T_%d{{", indent, id, t.index, id, t.index)
			for fld, i in t.fields {
				if i > 0 do strings.write_string(sb, ", ")
				av, at := sv(e, cur[:], nl, first + i)
				fmt.sbprintf(sb, "f_%s = %s", fld.name, narrow_to_storage(e, av, at, fld.type))
			}
			fmt.sbprintf(sb, "}}; %s = _o%d\n", stack_name(e, first, t), id)
		}

	case .Make_Array:
		t := prog.types[ins.a]
		cnt := int(ins.b)
		first := sp - cnt
		if cnt == 0 {
			fmt.sbprintf(sb, "%s%s = {{}}\n", indent, stack_name(e, first, t))
		} else {
			e.tmp_seq += 1
			id := e.tmp_seq
			fmt.sbprintf(sb, "%s_a%d := new([dynamic]%s); append(_a%d", indent, id, odin_storage_type(e, t.elem), id)
			for i in 0 ..< cnt {
				av, at := sv(e, cur[:], nl, first + i)
				fmt.sbprintf(sb, ", %s", narrow_to_storage(e, av, at, t.elem))
			}
			fmt.sbprintf(sb, "); %s = %s{{buf = _a%d, lo = 0, hi = %d}}\n",
				stack_name(e, first, t), odin_type(e, t), id, cnt)
		}

	case .Make_Fixed_Array:
		t := prog.types[ins.a]
		cnt := int(ins.b)
		first := sp - cnt
		fmt.sbprintf(sb, "%s%s = %s{{", indent, stack_name(e, first, t), odin_type(e, t))
		for i in 0 ..< cnt {
			if i > 0 do strings.write_string(sb, ", ")
			av, at := sv(e, cur[:], nl, first + i)
			strings.write_string(sb, narrow_to_storage(e, av, at, t.elem))
		}
		strings.write_string(sb, "}\n")

	case .Make_Slice:
		t := prog.types[ins.a]
		nv, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_slice_make(%s, %s)\n",
			indent, stack_name(e, sp - 1, t), odin_storage_type(e, t.elem), nv)

	case .Own_Slice:
		// Already statically typed as Loki_Slice(T).

	case .Clone:
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		#partial switch v_t.kind {
		case .Slice:
			fmt.sbprintf(sb, "%s%s = _loki_slice_clone(%s)\n", indent, v_v, v_v)
		case .Map:
			fmt.sbprintf(sb, "%s%s = _loki_map_clone(%s)\n", indent, v_v, v_v)
		case .Struct:
			if !v_t.is_value {
				e.tmp_seq += 1
				id := e.tmp_seq
				fmt.sbprintf(sb, "%sif %s != nil {{ _cl%d := new(T_%d); _cl%d^ = %s^; %s = _cl%d }}\n",
					indent, v_v, id, v_t.index, id, v_v, v_v, id)
			}
		}

	case .Collect:
		fmt.sbprintf(sb, "%s%s = 0\n", indent, stack_name(e, sp, prog.t_int))

	// --- Slice mutations & sort ---
	case .Slice_Push:
		st := prog.types[ins.a]
		s_v, _ := sv(e, cur[:], nl, sp - 2)
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_slice_push(%s, %s)\n", indent, s_v, s_v, narrow_to_storage(e, v_v, v_t, st.elem))

	case .Slice_Pop:
		s_v, s_t := sv(e, cur[:], nl, sp - 1)
		e.tmp_seq += 1
		id := e.tmp_seq
		fmt.sbprintf(sb, "%s_ps%d, _pv%d := _loki_slice_pop(%s)\n", indent, id, id, s_v)
		fmt.sbprintf(sb, "%s%s = _ps%d; %s = %s\n",
			indent, s_v, id, stack_name(e, sp, s_t.elem), widen_from_storage(e, fmt.tprintf("_pv%d", id), s_t.elem))

	case .Slice_Clear:
		s_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = {{}}\n", indent, s_v)

	case .Slice_Remove:
		s_v, _ := sv(e, cur[:], nl, sp - 2)
		i_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_slice_remove(%s, %s)\n", indent, s_v, s_v, i_v)

	case .Slice_Sort:
		if ins.a == 1 {
			s_v, _ := sv(e, cur[:], nl, sp - 2)
			c_v, _ := sv(e, cur[:], nl, sp - 1)
			fmt.sbprintf(sb, "%s_loki_slice_sort_cmp(%s, %s)\n", indent, s_v, c_v)
		} else {
			s_v, _ := sv(e, cur[:], nl, sp - 1)
			fmt.sbprintf(sb, "%s_loki_slice_sort_default(%s)\n", indent, s_v)
		}

	// --- Maps ---
	case .Make_Map:
		t := prog.types[ins.a]
		npairs := int(ins.b)
		first := sp - npairs * 2
		e.tmp_seq += 1
		id := e.tmp_seq
		fmt.sbprintf(sb, "%s_m%d := _loki_map_new(%s, %s)\n", indent, id, odin_storage_type(e, t.key), odin_storage_type(e, t.elem))
		for i in 0 ..< npairs {
			kv, kt := sv(e, cur[:], nl, first + i * 2)
			vv, vt := sv(e, cur[:], nl, first + i * 2 + 1)
			fmt.sbprintf(sb, "%s_loki_map_set(_m%d, %s, %s)\n",
				indent, id, narrow_to_storage(e, kv, kt, t.key), narrow_to_storage(e, vv, vt, t.elem))
		}
		fmt.sbprintf(sb, "%s%s = _m%d\n", indent, stack_name(e, first, t), id)

	case .Map_Get:
		m_v, m_t := sv(e, cur[:], nl, sp - 2)
		k_v, k_t := sv(e, cur[:], nl, sp - 1)
		expr := widen_from_storage(e, fmt.tprintf("_loki_map_get(%s, %s)", m_v, narrow_to_storage(e, k_v, k_t, m_t.key)), m_t.elem)
		fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 2, m_t.elem), expr)

	case .Map_Get_Or:
		m_v, m_t := sv(e, cur[:], nl, sp - 3)
		k_v, k_t := sv(e, cur[:], nl, sp - 2)
		d_v, d_t := sv(e, cur[:], nl, sp - 1)
		expr := widen_from_storage(e, fmt.tprintf("_loki_map_get_or(%s, %s, %s)",
			m_v, narrow_to_storage(e, k_v, k_t, m_t.key), narrow_to_storage(e, d_v, d_t, m_t.elem)), m_t.elem)
		fmt.sbprintf(sb, "%s%s = %s\n", indent, stack_name(e, sp - 3, m_t.elem), expr)

	case .Map_Set:
		m_v, m_t := sv(e, cur[:], nl, sp - 3)
		k_v, k_t := sv(e, cur[:], nl, sp - 2)
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s_loki_map_set(%s, %s, %s)\n",
			indent, m_v, narrow_to_storage(e, k_v, k_t, m_t.key), narrow_to_storage(e, v_v, v_t, m_t.elem))

	case .Map_Has:
		m_v, m_t := sv(e, cur[:], nl, sp - 2)
		k_v, k_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_map_has(%s, %s)\n",
			indent, stack_name(e, sp - 2, prog.t_bool), m_v, narrow_to_storage(e, k_v, k_t, m_t.key))

	case .Map_Remove:
		m_v, m_t := sv(e, cur[:], nl, sp - 2)
		k_v, k_t := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_map_remove(%s, %s)\n",
			indent, stack_name(e, sp - 2, prog.t_bool), m_v, narrow_to_storage(e, k_v, k_t, m_t.key))

	case .Map_Clear:
		m_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s_loki_map_clear(%s)\n", indent, m_v)

	case .Map_Keys:
		m_v, _ := sv(e, cur[:], nl, sp - 1)
		st := prog.types[ins.a]
		fmt.sbprintf(sb, "%s%s = _loki_map_keys(%s)\n", indent, stack_name(e, sp - 1, st), m_v)

	case .Map_Values:
		m_v, _ := sv(e, cur[:], nl, sp - 1)
		st := prog.types[ins.a]
		fmt.sbprintf(sb, "%s%s = _loki_map_values(%s)\n", indent, stack_name(e, sp - 1, st), m_v)

	// --- Closures & Bound Methods ---
	case .Make_Bound:
		g := prog.funcs[ins.a]
		rv, rt := sv(e, cur[:], nl, sp - 1)
		ft := tp_func_type(prog, g)
		if !rt.is_value {
			fmt.sbprintf(sb, "%sif %s == nil do _loki_panic(\"null reference binding method '%s'\")\n", indent, rv, g.name)
			fmt.sbprintf(sb, "%s%s = %s{{call = _bound_fn_%d, env = rawptr(%s)}}\n",
				indent, stack_name(e, sp - 1, ft), odin_type(e, ft), g.index, rv)
		} else {
			e.tmp_seq += 1
			id := e.tmp_seq
			fmt.sbprintf(sb, "%s_br%d := new(%s); _br%d^ = %s; %s = %s{{call = _bound_fn_%d, env = _br%d}}\n",
				indent, id, odin_type(e, rt), id, rv, stack_name(e, sp - 1, ft), odin_type(e, ft), g.index, id)
		}

	case .Make_Closure:
		g := prog.funcs[ins.a]
		nc := int(ins.b)
		first := sp - nc
		ft := tp_func_type(prog, g)
		if nc == 0 {
			fmt.sbprintf(sb, "%s%s = %s{{call = _wrap_fn_%d, env = nil}}\n",
				indent, stack_name(e, first, ft), odin_type(e, ft), g.index)
		} else {
			e.tmp_seq += 1
			id := e.tmp_seq
			fmt.sbprintf(sb, "%s_ce%d := new(Env_%d); _ce%d^ = Env_%d{{", indent, id, g.index, id, g.index)
			for i in 0 ..< nc {
				if i > 0 do strings.write_string(sb, ", ")
				cv, _ := sv(e, cur[:], nl, first + i)
				fmt.sbprintf(sb, "c%d = %s", i, cv)
			}
			fmt.sbprintf(sb, "}}; %s = %s{{call = fn_%d, env = _ce%d}}\n",
				stack_name(e, first, ft), odin_type(e, ft), g.index, id)
		}

	case .Load_Capture:
		ct := an.capture_types[ins.a]
		fmt.sbprintf(sb, "%s%s = _cap.c%d\n", indent, stack_name(e, sp, ct), ins.a)

	// --- Strings, Formatting, Printing, Assert ---
	case .Enum_Str:
		v_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _enum_str_%d(%s)\n", indent, stack_name(e, sp - 1, prog.t_string), ins.a, v_v)

	case .Rune_Str:
		v_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_rune_str(%s)\n", indent, stack_name(e, sp - 1, prog.t_string), v_v)

	case .To_Str:
		v_v, _ := sv(e, cur[:], nl, sp - 1)
		fmt.sbprintf(sb, "%s%s = _loki_to_str(%s)\n", indent, stack_name(e, sp - 1, prog.t_string), v_v)

	case .To_Bin:
		v_v, v_t := sv(e, cur[:], nl, sp - 1)
		dst := stack_name(e, sp - 1, prog.t_binary)
		if v_t.kind == .String {
			fmt.sbprintf(sb, "%s%s = transmute([]u8)%s\n", indent, dst, v_v)
		} else {
			e.tmp_seq += 1
			id := e.tmp_seq
			fmt.sbprintf(sb, "%s_tb%d := %s; %s = ([^]u8)(&_tb%d)[:size_of(_tb%d)]\n",
				indent, id, v_v, dst, id, id)
		}

	case .Glob_Match:
		s_v, _ := sv(e, cur[:], nl, sp - 1)
		pat := loki.as_string(prog.consts[ins.a])
		slot := int(ins.b & 0xFFFF)
		ncaps := int((ins.b >> 16) & 0x3FFF)
		ci := (ins.b >> 30) & 1 != 0
		e.tmp_seq += 1
		id := e.tmp_seq
		if ncaps > 0 {
			fmt.sbprintf(sb, "%s_caps%d: [%d]string\n", indent, id, ncaps)
			fmt.sbprintf(sb, "%s%s = _loki_glob_match(%q, %s, _caps%d[:], %s)\n",
				indent, stack_name(e, sp - 1, prog.t_bool), pat, s_v, id, "true" if ci else "false")
			fmt.sbprintf(sb, "%sif %s {{\n", indent, stack_name(e, sp - 1, prog.t_bool))
			for k in 0 ..< ncaps {
				fmt.sbprintf(sb, "%s\t%s = _caps%d[%d]\n", indent, local_name(e, slot + k, prog.t_string), id, k)
			}
			fmt.sbprintf(sb, "%s}}\n", indent)
		} else {
			fmt.sbprintf(sb, "%s%s = _loki_glob_match(%q, %s, nil, %s)\n",
				indent, stack_name(e, sp - 1, prog.t_bool), pat, s_v, "true" if ci else "false")
		}

	case .Print:
		argc := int(ins.a)
		first := sp - argc
		fmt.sbprintf(sb, "%s_loki_print(", indent)
		for i in 0 ..< argc {
			if i > 0 do strings.write_string(sb, ", ")
			av, _ := sv(e, cur[:], nl, first + i)
			strings.write_string(sb, av)
		}
		strings.write_string(sb, ")\n")

	case .Format:
		argc := int(ins.a)
		first := sp - argc
		tmpl_v, _ := sv(e, cur[:], nl, first)
		fmt.sbprintf(sb, "%s%s = _loki_format(%s", indent, stack_name(e, first, prog.t_string), tmpl_v)
		for i in 1 ..< argc {
			av, _ := sv(e, cur[:], nl, first + i)
			fmt.sbprintf(sb, ", %s", av)
		}
		strings.write_string(sb, ")\n")

	case .Assert:
		if ins.a == 1 {
			c_v, _ := sv(e, cur[:], nl, sp - 2)
			m_v, _ := sv(e, cur[:], nl, sp - 1)
			fmt.sbprintf(sb, "%s_loki_assert(%s, %s)\n", indent, c_v, m_v)
		} else {
			c_v, _ := sv(e, cur[:], nl, sp - 1)
			fmt.sbprintf(sb, "%s_loki_assert(%s)\n", indent, c_v)
		}

	case:
		e.err = fmt.aprintf("loki-tp: unsupported opcode %v in %s", ins.op, f.name)
		return false
	}

	if serr := tp_step(e.tp, an, f, ins, cur, context.temp_allocator); serr != "" {
		e.err = fmt.aprintf("loki-tp: %s (in %s, pc=%d)", serr, f.name, pc)
		return false
	}
	return true
}

emit_binop :: proc(e: ^TP_Emit, cur: []^loki.Type, nl, sp: int, op, indent: string) {
	a_v := stack_name(e, sp - 2, cur[nl + sp - 2])
	b_v := stack_name(e, sp - 1, cur[nl + sp - 1])
	fmt.sbprintf(&e.sb, "%s%s = %s %s %s\n", indent, a_v, a_v, op, b_v)
}

emit_cmp :: proc(e: ^TP_Emit, cur: []^loki.Type, nl, sp: int, op, indent: string) {
	a_v := stack_name(e, sp - 2, cur[nl + sp - 2])
	b_v := stack_name(e, sp - 1, cur[nl + sp - 1])
	dst := stack_name(e, sp - 2, e.prog.t_bool)
	fmt.sbprintf(&e.sb, "%s%s = %s %s %s\n", indent, dst, a_v, op, b_v)
}

emit_native_call :: proc(e: ^TP_Emit, g: ^loki.Func, cur: []^loki.Type, nl, first: int, indent: string) {
	sb := &e.sb
	arg :: proc(e: ^TP_Emit, cur: []^loki.Type, nl, first, i: int) -> string {
		return stack_name(e, first + i, cur[nl + first + i])
	}
	has_ret := g.ret != nil && g.ret.kind != .Void
	dst := stack_name(e, first, g.ret) if has_ret else ""

	assign :: proc(sb: ^strings.Builder, indent, dst, expr: string) {
		fmt.sbprintf(sb, "%s%s = %s\n", indent, dst, expr)
	}

	switch g.name {
	case "sqrt":        assign(sb, indent, dst, fmt.tprintf("math.sqrt(%s)", arg(e, cur, nl, first, 0)))
	case "sin":         assign(sb, indent, dst, fmt.tprintf("math.sin(%s)", arg(e, cur, nl, first, 0)))
	case "cos":         assign(sb, indent, dst, fmt.tprintf("math.cos(%s)", arg(e, cur, nl, first, 0)))
	case "tan":         assign(sb, indent, dst, fmt.tprintf("math.tan(%s)", arg(e, cur, nl, first, 0)))
	case "asin":        assign(sb, indent, dst, fmt.tprintf("math.asin(%s)", arg(e, cur, nl, first, 0)))
	case "acos":        assign(sb, indent, dst, fmt.tprintf("math.acos(%s)", arg(e, cur, nl, first, 0)))
	case "atan2":       assign(sb, indent, dst, fmt.tprintf("math.atan2(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "log":         assign(sb, indent, dst, fmt.tprintf("math.ln(%s)", arg(e, cur, nl, first, 0)))
	case "log2":        assign(sb, indent, dst, fmt.tprintf("math.log2(%s)", arg(e, cur, nl, first, 0)))
	case "log10":       assign(sb, indent, dst, fmt.tprintf("math.log10(%s)", arg(e, cur, nl, first, 0)))
	case "exp":         assign(sb, indent, dst, fmt.tprintf("math.exp(%s)", arg(e, cur, nl, first, 0)))
	case "abs":         assign(sb, indent, dst, fmt.tprintf("abs(%s)", arg(e, cur, nl, first, 0)))
	case "sign":        assign(sb, indent, dst, fmt.tprintf("_loki_sign(%s)", arg(e, cur, nl, first, 0)))
	case "floor":       assign(sb, indent, dst, fmt.tprintf("math.floor(%s)", arg(e, cur, nl, first, 0)))
	case "ceil":        assign(sb, indent, dst, fmt.tprintf("math.ceil(%s)", arg(e, cur, nl, first, 0)))
	case "round":       assign(sb, indent, dst, fmt.tprintf("math.round(%s)", arg(e, cur, nl, first, 0)))
	case "pow":         assign(sb, indent, dst, fmt.tprintf("math.pow(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "min":         assign(sb, indent, dst, fmt.tprintf("min(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "max":         assign(sb, indent, dst, fmt.tprintf("max(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "clamp":       assign(sb, indent, dst, fmt.tprintf("clamp(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "lerp":        assign(sb, indent, dst, fmt.tprintf("_loki_lerp(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "move_toward": assign(sb, indent, dst, fmt.tprintf("_loki_move_toward(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "remap":       assign(sb, indent, dst, fmt.tprintf("_loki_remap(%s, %s, %s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2), arg(e, cur, nl, first, 3), arg(e, cur, nl, first, 4)))
	case "wrap":        assign(sb, indent, dst, fmt.tprintf("_loki_wrap(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "is_nan":      assign(sb, indent, dst, fmt.tprintf("math.is_nan(%s)", arg(e, cur, nl, first, 0)))
	case "is_inf":      assign(sb, indent, dst, fmt.tprintf("math.is_inf(%s, 0)", arg(e, cur, nl, first, 0)))
	case "imin":        assign(sb, indent, dst, fmt.tprintf("min(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "imax":        assign(sb, indent, dst, fmt.tprintf("max(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "iabs":        assign(sb, indent, dst, fmt.tprintf("abs(%s)", arg(e, cur, nl, first, 0)))
	case "rand":        assign(sb, indent, dst, "_loki_rand()")
	case "rand_int":    assign(sb, indent, dst, fmt.tprintf("_loki_rand_int(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "rand_seed":   fmt.sbprintf(sb, "%s_loki_rand_seed(%s)\n", indent, arg(e, cur, nl, first, 0))
	case "str_find":    assign(sb, indent, dst, fmt.tprintf("_loki_str_find(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "parse_int":   assign(sb, indent, dst, fmt.tprintf("_loki_parse_int(%s)", arg(e, cur, nl, first, 0)))
	case "parse_float": assign(sb, indent, dst, fmt.tprintf("_loki_parse_float(%s)", arg(e, cur, nl, first, 0)))
	case "char":        assign(sb, indent, dst, fmt.tprintf("_loki_rune_str(%s)", arg(e, cur, nl, first, 0)))
	case "rune_count":  assign(sb, indent, dst, fmt.tprintf("i64(utf8.rune_count_in_string(%s))", arg(e, cur, nl, first, 0)))
	case "runes":       assign(sb, indent, dst, fmt.tprintf("_loki_runes(%s)", arg(e, cur, nl, first, 0)))
	case "runes_to_string": assign(sb, indent, dst, fmt.tprintf("_loki_runes_to_string(%s)", arg(e, cur, nl, first, 0)))
	case "rune_at":     assign(sb, indent, dst, fmt.tprintf("_loki_rune_at(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "rune_size":   assign(sb, indent, dst, fmt.tprintf("i64(utf8.rune_size(rune(%s)))", arg(e, cur, nl, first, 0)))
	case "utf8_valid":  assign(sb, indent, dst, fmt.tprintf("utf8.valid_string(%s)", arg(e, cur, nl, first, 0)))
	case "is_utf8":     assign(sb, indent, dst, fmt.tprintf("utf8.valid_string(string(%s))", arg(e, cur, nl, first, 0)))
	case "decode_utf8": assign(sb, indent, dst, fmt.tprintf("string(%s)", arg(e, cur, nl, first, 0)))
	case "upper":       assign(sb, indent, dst, fmt.tprintf("strings.to_upper(%s)", arg(e, cur, nl, first, 0)))
	case "lower":       assign(sb, indent, dst, fmt.tprintf("strings.to_lower(%s)", arg(e, cur, nl, first, 0)))
	case "char_count":  assign(sb, indent, dst, fmt.tprintf("_loki_char_count(%s)", arg(e, cur, nl, first, 0)))
	case "chars":       assign(sb, indent, dst, fmt.tprintf("_loki_chars(%s)", arg(e, cur, nl, first, 0)))
	case "char_at":     assign(sb, indent, dst, fmt.tprintf("_loki_char_at(%s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "substr":      assign(sb, indent, dst, fmt.tprintf("_loki_substr(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "truncate":    assign(sb, indent, dst, fmt.tprintf("_loki_truncate(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "reverse":     assign(sb, indent, dst, fmt.tprintf("_loki_reverse(%s)", arg(e, cur, nl, first, 0)))
	case "text_width":  assign(sb, indent, dst, fmt.tprintf("_loki_text_width(%s)", arg(e, cur, nl, first, 0)))
	case "is_char_boundary": assign(sb, indent, dst, fmt.tprintf("_loki_is_char_boundary(%s, int(%s))", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1)))
	case "time":        assign(sb, indent, dst, "_loki_time()")
	case "sleep":       fmt.sbprintf(sb, "%s_loki_sleep(%s)\n", indent, arg(e, cur, nl, first, 0))
	case "io.join":     assign(sb, indent, dst, fmt.tprintf("_loki_io_join(%s)", arg(e, cur, nl, first, 0)))
	case "io.find_byte": assign(sb, indent, dst, fmt.tprintf("_loki_io_find_byte(%s, %s, %s)", arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1), arg(e, cur, nl, first, 2)))
	case "sys.args":    assign(sb, indent, dst, "_loki_sys_args()")
	case "sys.env":     assign(sb, indent, dst, fmt.tprintf("_loki_sys_env(%s)", arg(e, cur, nl, first, 0)))
	case "sys.has_env": assign(sb, indent, dst, fmt.tprintf("_loki_sys_has_env(%s)", arg(e, cur, nl, first, 0)))
	case "sys.set_env": fmt.sbprintf(sb, "%s_loki_sys_set_env(%s, %s)\n", indent, arg(e, cur, nl, first, 0), arg(e, cur, nl, first, 1))
	case "sys.cwd":     assign(sb, indent, dst, "_loki_sys_cwd()")
	case "sys.chdir":   fmt.sbprintf(sb, "%s_ = os.change_directory(%s)\n", indent, arg(e, cur, nl, first, 0))
	case "sys.exit":    fmt.sbprintf(sb, "%sos.exit(int(%s))\n", indent, arg(e, cur, nl, first, 0))
	case:
		e.err = fmt.aprintf("loki-tp: unhandled native '%s'", g.name)
	}
}

emit_main :: proc(e: ^TP_Emit) {
	sb := &e.sb
	strings.write_string(sb, "main :: proc() {\n")
	if e.tp.has_init {
		fmt.sbprintf(sb, "\tfn_%d()\n", e.prog.init.index)
	}
	m := e.tp.main_fn
	if m.ret == nil || m.ret.kind == .Void {
		fmt.sbprintf(sb, "\tfn_%d()\n", m.index)
	} else if m.ret.kind == .Result {
		fmt.sbprintf(sb, "\t_res := fn_%d()\n", m.index)
		fmt.sbprintf(sb, "\tif _res.is_err {{\n\t\t_e := (^T_%d)(_res.err)\n\t\tfmt.eprintln(\"error:\", _e.f_message)\n\t\tos.exit(1)\n\t}}\n", e.prog.t_error.index)
		if m.ret.elem != nil && tp_is_int_like(m.ret.elem) {
			strings.write_string(sb, "\tos.exit(int(_res.val))\n")
		}
	} else if tp_is_int_like(m.ret) {
		fmt.sbprintf(sb, "\tos.exit(int(fn_%d()))\n", m.index)
	} else {
		fmt.sbprintf(sb, "\t_ = fn_%d()\n", m.index)
	}
	strings.write_string(sb, "}\n")
}
