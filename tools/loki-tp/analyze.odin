// Reachability & forward CFG static type inference over a compiled loki.Program.
// Infers the exact concrete ^loki.Type of every local slot and expression stack
// entry at every basic block and instruction so emit.odin can generate 100%
// statically-typed native Odin code (zero tagged Value boxing).
package main

import "core:fmt"
import "core:mem"
import loki "../../loki"

// Canonical Odin-level storage type ID for local/stack slot naming.
// Multiple Loki types that share an identical Odin computation representation
// (e.g. i8/i16/i32/i64/enum/rune -> i64) still keep their ^loki.Type for
// field/struct/enum/cast semantics while sharing clean variable names.
TP_Func_Analysis :: struct {
	f:             ^loki.Func,
	leaders:       []bool,
	reached:       []bool,
	block_id:      []int,          // leader pc -> sequential block number (0, 1, ...)
	n_blocks:      int,
	states:        [][]^loki.Type, // at each reached leader: [0..n_locals) locals, [n_locals..) stack
	marks:         map[int]int,    // Mark local slot -> stack depth
	capture_types: []^loki.Type,   // for lambdas: types of captured values (0..n_captures-1)
	uses_iface:    bool,
}

TP_Program :: struct {
	prog:           ^loki.Program,
	order:          [dynamic]int,                // reachable user func indices
	reachable:      map[int]bool,                // func index -> reachable
	analyses:       map[int]^TP_Func_Analysis,   // func index -> analysis
	capture_types:  map[int][]^loki.Type,        // lambda func index -> capture types
	used_types:     map[int]bool,                // type index -> referenced
	used_ifaces:    map[int]bool,                // interface type index -> used
	used_iface_ops: bool,                        // true if Call_Iface / Iface_Field / Is / Cast / Any is used
	used_glob:      bool,                        // true if Glob_Match is used
	used_str_iter:  bool,                        // true if Str_Next / Str_Next_Char is used
	used_format:    bool,                        // true if Format is used
	used_sort:      bool,                        // true if Slice_Sort is used
	used_time:      bool,                        // true if time() / sleep() is used
	used_rand:      bool,                        // true if rand / rand_int / rand_seed is used
	used_sys:       bool,                        // true if loki:sys natives are used
	used_io:        bool,                        // true if loki:io natives are used
	has_init:       bool,
	main_fn:        ^loki.Func,
	err:            string,
}

// Normalizes a Loki scalar type to its canonical computation type for locals
// and stack temporaries (matching Loki VM semantics: signed ints run in i64,
// unsigned ints run in u64, floats run in f64, narrowed explicitly by Narrow).
tp_compute_type :: proc(prog: ^loki.Program, t: ^loki.Type) -> ^loki.Type {
	if t == nil do return nil
	#partial switch t.kind {
	case .Int:
		if loki.is_unsigned_scalar(t.scalar) do return prog.t_u64
		return prog.t_int
	case .Float:
		return prog.t_float
	case .Enum, .Rune:
		return prog.t_int
	}
	return t
}

tp_is_signed_int :: proc(t: ^loki.Type) -> bool {
	if t == nil do return false
	#partial switch t.kind {
	case .Int:
		return !loki.is_unsigned_scalar(t.scalar)
	case .Enum, .Rune:
		return true
	}
	return false
}

tp_is_unsigned_int :: proc(t: ^loki.Type) -> bool {
	return t != nil && t.kind == .Int && loki.is_unsigned_scalar(t.scalar)
}

tp_is_int_like :: proc(t: ^loki.Type) -> bool {
	return tp_is_signed_int(t) || tp_is_unsigned_int(t)
}

tp_is_supported_native :: proc(name: string) -> bool {
	switch name {
	case "sqrt", "sin", "cos", "tan", "asin", "acos", "atan2",
	     "log", "log2", "log10", "exp", "abs", "sign",
	     "floor", "ceil", "round", "pow",
	     "min", "max", "clamp", "lerp", "move_toward", "remap", "wrap",
	     "is_nan", "is_inf", "imin", "imax", "iabs",
	     "rand", "rand_int", "rand_seed",
	     "str_find", "parse_int", "parse_float",
	     "char", "rune_count", "runes", "runes_to_string", "rune_at", "rune_size",
	     "utf8_valid", "is_utf8", "decode_utf8", "upper", "lower",
	     "char_count", "chars", "char_at", "substr", "truncate", "reverse", "text_width", "is_char_boundary",
	     "time", "sleep",
	     "io.join", "io.find_byte",
	     "sys.args", "sys.env", "sys.has_env", "sys.set_env", "sys.cwd", "sys.chdir", "sys.exit":
		return true
	}
	return false
}

// Collects all reachable functions, types, and analyses starting from __init and main().
tp_analyze_program :: proc(prog: ^loki.Program, allocator := context.temp_allocator) -> (tp: TP_Program, err: string) {
	tp.prog = prog
	tp.order = make([dynamic]int, allocator)
	tp.reachable = make(map[int]bool, 32, allocator)
	tp.analyses = make(map[int]^TP_Func_Analysis, 32, allocator)
	tp.capture_types = make(map[int][]^loki.Type, 16, allocator)
	tp.used_types = make(map[int]bool, 64, allocator)
	tp.used_ifaces = make(map[int]bool, 16, allocator)

	main_fn, has_main := prog.func_by_name["main"]
	if !has_main || main_fn == nil {
		return tp, "loki-tp: script must define main()"
	}
	if len(main_fn.params) != 0 {
		return tp, "loki-tp: main() must take 0 parameters"
	}
	tp.main_fn = main_fn
	tp.has_init = prog.init != nil && len(prog.init.code) > 0

	queue := make([dynamic]int, allocator)
	enqueue :: proc(tp: ^TP_Program, queue: ^[dynamic]int, idx: int) {
		if idx < 0 || idx >= len(tp.prog.funcs) do return
		if tp.reachable[idx] do return
		f := tp.prog.funcs[idx]
		if f.native != nil {
			if !tp_is_supported_native(f.name) {
				if tp.err == "" {
					tp.err = fmt.aprintf("loki-tp: native function '%s' is not supported by the Odin transpiler (use loki-c for full host-module binaries)", f.name)
				}
			}
			switch f.name {
			case "time", "sleep": tp.used_time = true
			case "rand", "rand_int", "rand_seed": tp.used_rand = true
			case "io.join", "io.find_byte": tp.used_io = true
			case "sys.args", "sys.env", "sys.has_env", "sys.set_env", "sys.cwd", "sys.chdir", "sys.exit": tp.used_sys = true
			}
			return
		}
		tp.reachable[idx] = true
		append(&tp.order, idx)
		append(queue, idx)
	}

	if tp.has_init do enqueue(&tp, &queue, prog.init.index)
	enqueue(&tp, &queue, main_fn.index)

	// Mark types from globals.
	for g in prog.globals {
		tp_mark_type(&tp, g.type)
	}
	if prog.t_error != nil do tp_mark_type(&tp, prog.t_error)

	// Iteratively discover reachable functions and analyze them (lambdas may
	// need a second pass once their Make_Closure site records capture types).
	for qi := 0; qi < len(queue); qi += 1 {
		if tp.err != "" do return tp, tp.err
		fn_idx := queue[qi]
		f := prog.funcs[fn_idx]
		tp_mark_type(&tp, f.ret)
		tp_mark_type(&tp, f.owner)
		for p in f.params do tp_mark_type(&tp, p)

		// Discover statically referenced functions & types in bytecode.
		for ins in f.code {
			#partial switch ins.op {
			case .Call, .Call_Method, .Make_Bound:
				enqueue(&tp, &queue, int(ins.a))
			case .Make_Closure:
				// Defer enqueuing lambda until after we analyze this enclosing function
				// so capture_types[ins.a] is populated first!
			case .Const, .Const_Val:
				v := prog.consts[ins.a]
				if v.kind == .Func && v.obj != nil {
					fo := (^loki.Func_Obj)(v.obj)
					if fo.func != nil do enqueue(&tp, &queue, fo.func.index)
				}
			case .Make_Struct, .Make_Array, .Make_Fixed_Array, .Make_Slice,
			     .Fixed_To_Slice, .Zero, .Enum_Str, .Own_Slice, .Is, .Cast,
			     .Slice_Push, .Slice_Remove, .Make_Map, .Map_Keys, .Map_Values:
				if int(ins.a) >= 0 && int(ins.a) < len(prog.types) {
					tp_mark_type(&tp, prog.types[ins.a])
				}
			case .Call_Iface, .Iface_Field, .Iface_Set_Field, .Make_Bound_Iface:
				tp.used_iface_ops = true
			case .Glob_Match:
				tp.used_glob = true
			case .Str_Next, .Str_Next_Char:
				tp.used_str_iter = true
			case .Format:
				tp.used_format = true
			case .Slice_Sort:
				tp.used_sort = true
			case .Spawn, .Queue_Send, .Queue_Recv, .Queue_Pending, .Queue_Close, .Queue_Closed:
				return tp, fmt.aprintf("loki-tp: concurrency (%v) in '%s' is not yet supported by loki-tp (use loki-c for full Loki binaries)", ins.op, f.name)
			case .Run_Query:
				return tp, fmt.aprintf("loki-tp: query pipelines in '%s' are not yet supported by loki-tp (use loki-c for full Loki binaries)", f.name)
			case .Type_Of:
				return tp, fmt.aprintf("loki-tp: runtime reflection (type_of) in '%s' is not yet supported by loki-tp (use loki-c for full Loki binaries)", f.name)
			}
		}
		if tp.err != "" do return tp, tp.err

		// Run CFG type analysis on this function.
		an, aerr := tp_analyze_func(&tp, f, allocator)
		if aerr != "" do return tp, aerr
		tp.analyses[fn_idx] = an

		// Now enqueue any closures discovered while analyzing this function.
		for ins in f.code {
			if ins.op == .Make_Closure {
				enqueue(&tp, &queue, int(ins.a))
			}
		}

		// If interface dispatch is used, also enqueue methods on every used struct/class
		// whose method names match any used interface (or any Call_Iface name).
		if tp.used_iface_ops {
			for tid, _ in tp.used_types {
				t := prog.types[tid]
				if t.kind != .Struct do continue
				for m in t.methods {
					if m.func != nil do enqueue(&tp, &queue, m.func.index)
				}
			}
		}
	}

	if tp.err != "" do return tp, tp.err
	return tp, ""
}

tp_mark_type :: proc(tp: ^TP_Program, t: ^loki.Type) {
	if t == nil do return
	if tp.used_types[t.index] do return
	tp.used_types[t.index] = true
	if t.kind == .Interface {
		tp.used_ifaces[t.index] = true
		tp.used_iface_ops = true
	}
	if t.elem != nil do tp_mark_type(tp, t.elem)
	if t.key != nil do tp_mark_type(tp, t.key)
	if t.ret != nil do tp_mark_type(tp, t.ret)
	for p in t.params do tp_mark_type(tp, p)
	for f in t.fields do tp_mark_type(tp, f.type)
	for m in t.methods {
		tp_mark_type(tp, m.ret)
		for p in m.params do tp_mark_type(tp, p)
	}
}

// Forward dataflow type inference over one function's bytecode.
tp_analyze_func :: proc(tp: ^TP_Program, f: ^loki.Func, allocator := context.temp_allocator) -> (an: ^TP_Func_Analysis, err: string) {
	prog := tp.prog
	n := len(f.code)
	an = new(TP_Func_Analysis, allocator)
	an.f = f
	an.leaders = make([]bool, n + 1, allocator)
	an.reached = make([]bool, n + 1, allocator)
	an.block_id = make([]int, n + 1, allocator)
	an.states = make([][]^loki.Type, n + 1, allocator)
	an.marks = make(map[int]int, 8, allocator)
	if ct, ok := tp.capture_types[f.index]; ok {
		an.capture_types = ct
	}

	// Mark basic-block leaders.
	an.leaders[0] = true
	for pc := 0; pc < n; pc += 1 {
		ins := f.code[pc]
		#partial switch ins.op {
		case .Jmp, .Jmp_False, .Jmp_True, .Jmp_Ok:
			if ins.a >= 0 && int(ins.a) <= n do an.leaders[ins.a] = true
			if pc + 1 <= n do an.leaders[pc + 1] = true
		case .Str_Next, .Str_Next_Char, .Map_Next:
			// Fused with the immediately following Jmp_False.
			if pc + 1 < n && f.code[pc + 1].op == .Jmp_False {
				exit_pc := int(f.code[pc + 1].a)
				if exit_pc >= 0 && exit_pc <= n do an.leaders[exit_pc] = true
				if pc + 2 <= n do an.leaders[pc + 2] = true
				pc += 1 // skip fused Jmp_False
			}
		case .Ret, .Ret_Void, .Missing_Ret:
			if pc + 1 < n do an.leaders[pc + 1] = true
		}
	}

	// Assign sequential block IDs to leaders.
	bid := 0
	for pc in 0 ..= n {
		if an.leaders[pc] {
			an.block_id[pc] = bid
			bid += 1
		} else {
			an.block_id[pc] = -1
		}
	}
	an.n_blocks = bid

	work := make([dynamic]int, allocator)
	cur := make([dynamic]^loki.Type, allocator)

	merge_type :: proc(prog: ^loki.Program, a, b: ^loki.Type) -> (^loki.Type, bool) {
		if a == b do return a, true
		if a == nil do return nil, true
		if b == nil do return nil, false
		if a == prog.t_null do return b, true
		if b == prog.t_null do return a, true
		// Interface / Any supertype unification.
		if a.kind == .Interface || b.kind == .Interface {
			if a.kind == .Interface && (a == prog.t_any || b.kind != .Interface) do return a, true
			if b.kind == .Interface && (b == prog.t_any || a.kind != .Interface) do return b, true
			return prog.t_any, true
		}
		// Compute-equivalent scalars (e.g. int and enum/i32).
		ca := tp_compute_type(prog, a)
		cb := tp_compute_type(prog, b)
		if ca == cb do return ca, true
		return nil, false
	}

	flow :: proc(prog: ^loki.Program, an: ^TP_Func_Analysis, work: ^[dynamic]int, cur: []^loki.Type, to: int, allocator: mem.Allocator) -> bool {
		if to < 0 || to >= len(an.states) do return false
		if !an.reached[to] {
			an.reached[to] = true
			st := make([]^loki.Type, len(cur), allocator)
			copy(st, cur)
			an.states[to] = st
			append(work, to)
			return true
		}
		st := an.states[to]
		if len(st) != len(cur) do return false
		changed := false
		for k, i in cur {
			if st[i] == k do continue
			if i < an.f.n_locals {
				// Local slot: nil means dead/uninitialized across merged paths.
				if st[i] == nil do continue
				m, ok := merge_type(prog, st[i], k)
				if !ok {
					st[i] = nil
					changed = true
				} else if m != st[i] {
					st[i] = m
					changed = true
				}
			} else {
				m, ok := merge_type(prog, st[i], k)
				if !ok do return false
				if m != st[i] {
					st[i] = m
					changed = true
				}
			}
		}
		if changed do append(work, to)
		return true
	}

	// Initial state at pc = 0: optional `this` receiver + params + nil for other locals.
	if f.owner != nil {
		append(&cur, tp_compute_type(prog, f.owner))
	}
	for p in f.params {
		append(&cur, tp_compute_type(prog, p))
	}
	for len(cur) < f.n_locals {
		append(&cur, nil)
	}
	flow(prog, an, &work, cur[:], 0, allocator)

	for len(work) > 0 {
		pc := pop(&work)
		clear(&cur)
		append(&cur, ..an.states[pc])

		block: for pc < n {
			ins := f.code[pc]

			// Handle fused Str_Next / Str_Next_Char / Map_Next + Jmp_False.
			if (ins.op == .Str_Next || ins.op == .Str_Next_Char || ins.op == .Map_Next) &&
			   pc + 1 < n && f.code[pc + 1].op == .Jmp_False {
				exit_pc := int(f.code[pc + 1].a)
				subj_t := pop(&cur)
				// False branch: subject popped, jump to exit_pc.
				if !flow(prog, an, &work, cur[:], exit_pc, allocator) {
					return nil, fmt.aprintf("loki-tp: stack mismatch at %s:%d (%v)", f.name, f.lines[pc], ins.op)
				}
				// True branch: push (idx, elem) or (key, val), flow to pc + 2.
				#partial switch ins.op {
				case .Str_Next:
					append(&cur, prog.t_int)
					append(&cur, prog.t_int) // rune computes as i64
				case .Str_Next_Char:
					append(&cur, prog.t_int)
					append(&cur, prog.t_string)
				case .Map_Next:
					if subj_t == nil || subj_t.kind != .Map {
						return nil, fmt.aprintf("loki-tp: Map_Next on non-map in %s", f.name)
					}
					append(&cur, tp_compute_type(prog, subj_t.key))
					append(&cur, tp_compute_type(prog, subj_t.elem))
				}
				if pc + 2 <= n {
					if !flow(prog, an, &work, cur[:], pc + 2, allocator) {
						return nil, fmt.aprintf("loki-tp: stack mismatch after %v in %s", ins.op, f.name)
					}
				}
				break block
			}

			// Handle Jmp_Ok (splits Result<T> into ok=T at target, err=Result<T> at pc+1).
			if ins.op == .Jmp_Ok {
				top := len(cur) - 1
				res_t := cur[top]
				ok_t: ^loki.Type = res_t
				if res_t != nil && res_t.kind == .Result {
					ok_t = prog.t_null if res_t.elem.kind == .Void else tp_compute_type(prog, res_t.elem)
				}
				cur[top] = ok_t
				if !flow(prog, an, &work, cur[:], int(ins.a), allocator) {
					return nil, fmt.aprintf("loki-tp: stack mismatch on Jmp_Ok target in %s", f.name)
				}
				cur[top] = res_t
				if pc + 1 < n {
					if !flow(prog, an, &work, cur[:], pc + 1, allocator) {
						return nil, fmt.aprintf("loki-tp: stack mismatch on Jmp_Ok fallthrough in %s", f.name)
					}
				}
				break block
			}

			if serr := tp_step(tp, an, f, ins, &cur, allocator); serr != "" {
				return nil, fmt.aprintf("loki-tp: %s (in %s, pc=%d, op=%v)", serr, f.name, pc, ins.op)
			}

			#partial switch ins.op {
			case .Ret, .Ret_Void, .Missing_Ret:
				break block
			case .Jmp:
				if !flow(prog, an, &work, cur[:], int(ins.a), allocator) {
					return nil, fmt.aprintf("loki-tp: stack mismatch on Jmp in %s (pc=%d)", f.name, pc)
				}
				break block
			case .Jmp_False, .Jmp_True:
				if !flow(prog, an, &work, cur[:], int(ins.a), allocator) {
					return nil, fmt.aprintf("loki-tp: stack mismatch on %v in %s (pc=%d)", ins.op, f.name, pc)
				}
			}

			pc += 1
			if pc < n && an.leaders[pc] {
				if !flow(prog, an, &work, cur[:], pc, allocator) {
					return nil, fmt.aprintf("loki-tp: stack mismatch at block merge in %s (pc=%d)", f.name, pc)
				}
				break block
			}
		}
	}

	return an, ""
}

// Simulates the type-stack effect of one instruction on `cur` (`[0..n_locals)` locals + stack).
tp_step :: proc(
	tp: ^TP_Program,
	an: ^TP_Func_Analysis,
	f: ^loki.Func,
	ins: loki.Instr,
	cur: ^[dynamic]^loki.Type,
	allocator := context.temp_allocator,
) -> string {
	prog := tp.prog
	nl := f.n_locals
	sp := len(cur) - nl

	#partial switch ins.op {
	case .Nop, .Init_Check, .Jmp, .Ret_Void, .Missing_Ret, .Inc_Local_I:
		return ""

	case .Const, .Const_Val:
		v := prog.consts[ins.a]
		#partial switch v.kind {
		case .Nil:    append(cur, prog.t_null)
		case .Int:    append(cur, prog.t_int)
		case .UInt:   append(cur, prog.t_u64)
		case .Float:  append(cur, prog.t_float)
		case .Bool:   append(cur, prog.t_bool)
		case .Str:    append(cur, prog.t_string)
		case .Bin:    append(cur, prog.t_binary)
		case .Func:
			fo := (^loki.Func_Obj)(v.obj)
			ft := tp_func_type(prog, fo.func)
			tp_mark_type(tp, ft)
			append(cur, ft)
		case:
			return fmt.tprintf("unsupported constant kind %v", v.kind)
		}

	case .Push_Nil:
		append(cur, prog.t_null)

	case .Zero:
		t := prog.types[ins.a]
		tp_mark_type(tp, t)
		append(cur, tp_compute_type(prog, t))

	case .Pop:
		if sp < 1 do return "stack underflow on Pop"
		pop(cur)

	case .Dup:
		k := int(ins.a)
		if k < 1 || sp < k do return "stack underflow on Dup"
		for _ in 0 ..< k {
			append(cur, cur[len(cur) - k])
		}

	case .Load_Local, .Load_Local_Val, .Take_Local:
		t := cur[ins.a]
		if t == nil do t = prog.t_null
		if ins.op == .Take_Local do cur[ins.a] = nil
		append(cur, t)

	case .Store_Local, .Store_Local_Val:
		if sp < 1 do return "stack underflow on Store_Local"
		cur[ins.a] = pop(cur)

	case .Clear_Local:
		cur[ins.a] = nil

	case .Load_Global:
		gt := prog.globals[ins.a].type
		tp_mark_type(tp, gt)
		append(cur, tp_compute_type(prog, gt))

	case .Store_Global:
		if sp < 1 do return "stack underflow on Store_Global"
		pop(cur)

	case .Field:
		if sp < 1 do return "stack underflow on Field"
		st := pop(cur)
		if st == nil || st.kind != .Struct || int(ins.a) >= len(st.fields) {
			return fmt.tprintf("Field on invalid type %v", st)
		}
		ft := st.fields[ins.a].type
		tp_mark_type(tp, ft)
		append(cur, tp_compute_type(prog, ft))

	case .Set_Field:
		if sp < 2 do return "stack underflow on Set_Field"
		pop(cur); pop(cur)

	case .Set_Val_Field:
		if sp < 2 do return "stack underflow on Set_Val_Field"
		pop(cur) // value popped, struct stays on stack

	case .Copy_Struct:
		if sp < 1 do return "stack underflow on Copy_Struct"
		// struct stays on stack with same type

	case .Index:
		if sp < 2 do return "stack underflow on Index"
		pop(cur)
		ct := pop(cur)
		if ct == nil || (ct.kind != .Slice && ct.kind != .Fixed_Array && ct.kind != .Binary) {
			return fmt.tprintf("Index on invalid type %v", ct)
		}
		if ct.kind == .Binary {
			append(cur, prog.t_int)
		} else {
			tp_mark_type(tp, ct.elem)
			append(cur, tp_compute_type(prog, ct.elem))
		}

	case .Set_Index:
		if sp < 3 do return "stack underflow on Set_Index"
		pop(cur); pop(cur); pop(cur)

	case .Set_Val_Index:
		if sp < 3 do return "stack underflow on Set_Val_Index"
		pop(cur); pop(cur) // val and idx popped, fixed array stays

	case .Index_Local:
		if sp < 1 do return "stack underflow on Index_Local"
		pop(cur)
		lt := cur[ins.a]
		if lt == nil || (lt.kind != .Slice && lt.kind != .Fixed_Array) {
			return fmt.tprintf("Index_Local on invalid local type %v", lt)
		}
		tp_mark_type(tp, lt.elem)
		append(cur, tp_compute_type(prog, lt.elem))

	case .Set_Index_Local:
		if sp < 2 do return "stack underflow on Set_Index_Local"
		pop(cur); pop(cur)

	case .Str_Index:
		if sp < 2 do return "stack underflow on Str_Index"
		pop(cur); pop(cur)
		append(cur, prog.t_int)

	case .Slice:
		n_pop := 1 + (1 if (ins.a & 1) != 0 else 0) + (1 if (ins.a & 2) != 0 else 0)
		if sp < n_pop do return "stack underflow on Slice"
		for _ in 1 ..< n_pop do pop(cur)
		// container stays on top with same type (string / binary / slice)

	case .Fixed_To_Slice:
		n_pop := 1 + (1 if (ins.b & 1) != 0 else 0) + (1 if (ins.b & 2) != 0 else 0)
		if sp < n_pop do return "stack underflow on Fixed_To_Slice"
		for _ in 0 ..< n_pop do pop(cur)
		st := prog.types[ins.a]
		tp_mark_type(tp, st)
		append(cur, st)

	case .Len:
		if sp < 1 do return "stack underflow on Len"
		pop(cur)
		append(cur, prog.t_int)

	case .Add_I, .Sub_I, .Mul_I, .Div_I, .Mod_I, .And_I, .Or_I, .Xor_I, .Shl_I, .Shr_I,
	     .Div_U, .Mod_U, .Shr_U:
		if sp < 2 do return "stack underflow on int binop"
		pop(cur) // result keeps left operand's signed/unsigned kind

	case .Add_F, .Sub_F, .Mul_F, .Div_F, .Mod_F:
		if sp < 2 do return "stack underflow on float binop"
		pop(cur)
		cur[len(cur) - 1] = prog.t_float

	case .Neg_I, .Neg_F, .Not, .BNot:
		if sp < 1 do return "stack underflow on unary"

	case .Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I,
	     .Lt_U, .Le_U, .Gt_U, .Ge_U,
	     .Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F,
	     .Eq_B, .Ne_B, .Eq_Ref, .Ne_Ref, .Eq_Val, .Ne_Val, .Cmp_S:
		if sp < 2 do return "stack underflow on comparison"
		pop(cur)
		cur[len(cur) - 1] = prog.t_bool

	case .Concat:
		if sp < 2 do return "stack underflow on Concat"
		pop(cur)
		cur[len(cur) - 1] = prog.t_string

	case .I2F, .U2F:
		d := len(cur) - 1 - int(ins.a)
		if d < nl do return "stack underflow on I2F/U2F"
		cur[d] = prog.t_float

	case .F2I, .B2I:
		if sp < 1 do return "stack underflow on F2I/B2I"
		cur[len(cur) - 1] = prog.t_int

	case .F2U:
		if sp < 1 do return "stack underflow on F2U"
		cur[len(cur) - 1] = prog.t_u64

	case .Narrow:
		if sp < 1 do return "stack underflow on Narrow"
		s := loki.Scalar_Kind(ins.a)
		switch s {
		case .None, .Bool:
		case .I8, .I16, .I32, .I64: cur[len(cur) - 1] = prog.t_int
		case .U8, .U16, .U32, .U64: cur[len(cur) - 1] = prog.t_u64
		case .F32, .F64:            cur[len(cur) - 1] = prog.t_float
		}

	case .Jmp_False, .Jmp_True:
		if sp < 1 do return "stack underflow on Jmp_False/True"
		pop(cur)

	case .Ret:
		if sp < 1 do return "stack underflow on Ret"
		pop(cur)

	case .Call, .Call_Method:
		g := prog.funcs[ins.a]
		argc := int(ins.b)
		if sp < argc do return "stack underflow on Call"
		resize(cur, len(cur) - argc)
		if g.ret != nil && g.ret.kind != .Void {
			tp_mark_type(tp, g.ret)
			append(cur, tp_compute_type(prog, g.ret))
		}

	case .Call_Iface:
		argc := int(ins.b)
		if sp < argc do return "stack underflow on Call_Iface"
		recv_t := cur[len(cur) - argc]
		mname := prog.names[ins.a]
		ret_t: ^loki.Type = nil
		if recv_t != nil && (recv_t.kind == .Interface || recv_t.kind == .Struct) {
			for m in recv_t.methods {
				if m.name == mname {
					ret_t = m.ret
					break
				}
			}
		}
		resize(cur, len(cur) - argc)
		if ret_t != nil && ret_t.kind != .Void {
			tp_mark_type(tp, ret_t)
			append(cur, tp_compute_type(prog, ret_t))
		}

	case .To_Err:
		if sp < 1 do return "stack underflow on To_Err"
		// Function returns T!, so stack top becomes f.ret (Result<T>).
		cur[len(cur) - 1] = f.ret

	case .From_Err:
		if sp < 1 do return "stack underflow on From_Err"
		cur[len(cur) - 1] = prog.t_error

	case .Mark:
		an.marks[int(ins.a)] = sp

	case .Drop_To:
		target_sp := 0
		if ins.a >= 0 {
			if m, ok := an.marks[int(ins.a)]; ok do target_sp = m
		}
		if target_sp < sp do resize(cur, nl + target_sp)

	case .Make_Struct:
		t := prog.types[ins.a]
		nf := len(t.fields)
		if sp < nf do return "stack underflow on Make_Struct"
		resize(cur, len(cur) - nf)
		tp_mark_type(tp, t)
		append(cur, t)

	case .Make_Array:
		t := prog.types[ins.a]
		cnt := int(ins.b)
		if sp < cnt do return "stack underflow on Make_Array"
		resize(cur, len(cur) - cnt)
		tp_mark_type(tp, t)
		append(cur, t)

	case .Make_Fixed_Array:
		t := prog.types[ins.a]
		cnt := int(ins.b)
		if sp < cnt do return "stack underflow on Make_Fixed_Array"
		resize(cur, len(cur) - cnt)
		tp_mark_type(tp, t)
		append(cur, t)

	case .Make_Slice:
		if sp < 1 do return "stack underflow on Make_Slice"
		pop(cur)
		t := prog.types[ins.a]
		tp_mark_type(tp, t)
		append(cur, t)

	case .Enum_Str, .Rune_Str, .To_Str:
		if sp < 1 do return "stack underflow on To_Str"
		cur[len(cur) - 1] = prog.t_string

	case .To_Bin:
		if sp < 1 do return "stack underflow on To_Bin"
		cur[len(cur) - 1] = prog.t_binary

	case .Glob_Match:
		if sp < 1 do return "stack underflow on Glob_Match"
		slot := int(ins.b & 0xFFFF)
		ncaps := int((ins.b >> 16) & 0x3FFF)
		for k in 0 ..< ncaps {
			cur[slot + k] = prog.t_string
		}
		cur[len(cur) - 1] = prog.t_bool

	case .Print:
		argc := int(ins.a)
		if sp < argc do return "stack underflow on Print"
		resize(cur, len(cur) - argc)

	case .Format:
		argc := int(ins.a)
		if sp < argc do return "stack underflow on Format"
		resize(cur, len(cur) - argc)
		append(cur, prog.t_string)

	case .Assert:
		n_pop := 2 if ins.a == 1 else 1
		if sp < n_pop do return "stack underflow on Assert"
		resize(cur, len(cur) - n_pop)

	case .Own_Slice:
		if sp < 1 do return "stack underflow on Own_Slice"
		t := prog.types[ins.a]
		tp_mark_type(tp, t)
		cur[len(cur) - 1] = t

	case .Clone:
		if sp < 1 do return "stack underflow on Clone"

	case .Collect:
		append(cur, prog.t_int)

	case .Iface_Field:
		if sp < 1 do return "stack underflow on Iface_Field"
		it := pop(cur)
		fname := prog.names[ins.a]
		ft: ^loki.Type = prog.t_any
		if it != nil && (it.kind == .Interface || it.kind == .Struct) {
			for fld in it.fields {
				if fld.name == fname {
					ft = fld.type
					break
				}
			}
		} else if fname == "len" && it != nil && (it.kind == .String || it.kind == .Slice || it.kind == .Fixed_Array || it.kind == .Binary || it.kind == .Map) {
			ft = prog.t_int
		}
		tp_mark_type(tp, ft)
		append(cur, tp_compute_type(prog, ft))

	case .Iface_Set_Field:
		if sp < 2 do return "stack underflow on Iface_Set_Field"
		pop(cur); pop(cur)

	case .Is:
		if sp < 1 do return "stack underflow on Is"
		cur[len(cur) - 1] = prog.t_bool

	case .Cast:
		if sp < 1 do return "stack underflow on Cast"
		t := prog.types[ins.a]
		tp_mark_type(tp, t)
		cur[len(cur) - 1] = tp_compute_type(prog, t)

	case .Slice_Push:
		if sp < 2 do return "stack underflow on Slice_Push"
		pop(cur)
		st := prog.types[ins.a]
		tp_mark_type(tp, st)
		cur[len(cur) - 1] = st

	case .Slice_Pop:
		if sp < 1 do return "stack underflow on Slice_Pop"
		st := cur[len(cur) - 1]
		if st == nil || st.kind != .Slice do return "Slice_Pop on non-slice"
		append(cur, tp_compute_type(prog, st.elem))

	case .Slice_Clear:
		if sp < 1 do return "stack underflow on Slice_Clear"

	case .Slice_Remove:
		if sp < 2 do return "stack underflow on Slice_Remove"
		pop(cur)
		st := prog.types[ins.a]
		tp_mark_type(tp, st)
		cur[len(cur) - 1] = st

	case .Slice_Sort:
		n_pop := 2 if ins.a == 1 else 1
		if sp < n_pop do return "stack underflow on Slice_Sort"
		resize(cur, len(cur) - n_pop)

	case .Make_Map:
		t := prog.types[ins.a]
		n_pop := int(ins.b) * 2
		if sp < n_pop do return "stack underflow on Make_Map"
		resize(cur, len(cur) - n_pop)
		tp_mark_type(tp, t)
		append(cur, t)

	case .Map_Get:
		if sp < 2 do return "stack underflow on Map_Get"
		pop(cur)
		mt := pop(cur)
		if mt == nil || mt.kind != .Map do return "Map_Get on non-map"
		tp_mark_type(tp, mt.elem)
		append(cur, tp_compute_type(prog, mt.elem))

	case .Map_Get_Or:
		if sp < 3 do return "stack underflow on Map_Get_Or"
		pop(cur); pop(cur)
		mt := pop(cur)
		if mt == nil || mt.kind != .Map do return "Map_Get_Or on non-map"
		tp_mark_type(tp, mt.elem)
		append(cur, tp_compute_type(prog, mt.elem))

	case .Map_Set:
		if sp < 3 do return "stack underflow on Map_Set"
		pop(cur); pop(cur); pop(cur)

	case .Map_Has, .Map_Remove:
		if sp < 2 do return "stack underflow on Map_Has/Remove"
		pop(cur); pop(cur)
		append(cur, prog.t_bool)

	case .Map_Clear:
		if sp < 1 do return "stack underflow on Map_Clear"
		pop(cur)

	case .Map_Keys, .Map_Values:
		if sp < 1 do return "stack underflow on Map_Keys/Values"
		st := prog.types[ins.a]
		tp_mark_type(tp, st)
		cur[len(cur) - 1] = st

	case .Call_Value:
		argc := int(ins.b)
		if sp < argc + 1 do return "stack underflow on Call_Value"
		ft := cur[len(cur) - argc - 1]
		resize(cur, len(cur) - argc - 1)
		if ft != nil && ft.kind == .Func && ft.ret != nil && ft.ret.kind != .Void {
			tp_mark_type(tp, ft.ret)
			append(cur, tp_compute_type(prog, ft.ret))
		}

	case .Call_Field:
		argc := int(ins.b & 0xFFFF)
		if sp < argc + 1 do return "stack underflow on Call_Field"
		st := cur[len(cur) - argc - 1]
		ft: ^loki.Type = nil
		if st != nil && st.kind == .Struct && int(ins.a) < len(st.fields) {
			ft = st.fields[ins.a].type
		}
		resize(cur, len(cur) - argc - 1)
		if ft != nil && ft.kind == .Func && ft.ret != nil && ft.ret.kind != .Void {
			tp_mark_type(tp, ft.ret)
			append(cur, tp_compute_type(prog, ft.ret))
		}

	case .Make_Bound:
		if sp < 1 do return "stack underflow on Make_Bound"
		g := prog.funcs[ins.a]
		ft := tp_func_type(prog, g)
		tp_mark_type(tp, ft)
		cur[len(cur) - 1] = ft

	case .Make_Bound_Iface:
		if sp < 1 do return "stack underflow on Make_Bound_Iface"
		it := cur[len(cur) - 1]
		mname := prog.names[ins.a]
		ft: ^loki.Type = prog.t_any
		if it != nil && (it.kind == .Interface || it.kind == .Struct) {
			for m in it.methods {
				if m.name == mname {
					ft = tp_method_func_type(prog, m.params, m.ret)
					tp_mark_type(tp, ft)
					break
				}
			}
		}
		cur[len(cur) - 1] = ft

	case .Make_Closure:
		g := prog.funcs[ins.a]
		nc := int(ins.b)
		if sp < nc do return "stack underflow on Make_Closure"
		caps := make([]^loki.Type, nc, allocator)
		for i in 0 ..< nc {
			caps[i] = cur[len(cur) - nc + i]
		}
		tp.capture_types[g.index] = caps
		resize(cur, len(cur) - nc)
		ft := tp_func_type(prog, g)
		tp_mark_type(tp, ft)
		append(cur, ft)

	case .Load_Capture:
		idx := int(ins.a)
		if idx < 0 || idx >= len(an.capture_types) {
			return fmt.tprintf("capture index %d out of range", idx)
		}
		append(cur, an.capture_types[idx])

	case:
		return fmt.tprintf("unsupported opcode %v", ins.op)
	}
	return ""
}

// Finds or synthesizes a Func ^loki.Type for a user function/method/lambda.
tp_func_type :: proc(prog: ^loki.Program, f: ^loki.Func) -> ^loki.Type {
	return tp_method_func_type(prog, f.params[:], f.ret)
}

tp_method_func_type :: proc(prog: ^loki.Program, params: []^loki.Type, ret: ^loki.Type) -> ^loki.Type {
	// Look up an existing matching Func type in prog.types first.
	for t in prog.types {
		if t.kind != .Func do continue
		if len(t.params) != len(params) do continue
		if t.ret != ret do continue
		match := true
		for p, i in params {
			if t.params[i] != p { match = false; break }
		}
		if match do return t
	}
	// Synthesize a temporary Type in prog's arena (using temp_allocator is safe for tp lifetime).
	t := new(loki.Type, context.temp_allocator)
	t.kind = .Func
	t.params = params
	t.ret = ret if ret != nil else prog.t_void
	t.index = len(prog.types)
	append(&prog.types, t)
	return t
}
