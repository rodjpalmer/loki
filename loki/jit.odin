package loki

import "core:fmt"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:strings"

// ---------------------------------------------------------------------------
// JIT: bytecode -> x86-64
// ---------------------------------------------------------------------------
//
// vm_load translates every function that only computes with numbers and bools:
// int/float/bool (and sized scalar, rune, enum) params and locals, arithmetic,
// comparisons, loops, reads of numeric globals, sqrt/abs, and calls to other
// such functions. All other functions stay in the interpreter.
//
// Such a function has no side effects, and the whole error story rests on
// that: when native code meets anything exceptional (division by zero, a
// failed assert, recursion too deep) it gives up ("traps"), and the VM runs the
// same call again in the interpreter, which raises the error with the usual
// message, line and traceback. So never add an op here that writes anything
// the script can see, unless traps can no longer happen after it.
//
// Internal calling convention (only the entry thunk knows the host's):
//   rbp                      ^Jit_Ctx, always
//   args 0..5, by position   rcx rdx r8 r9 r10 r11 / xmm0..5; the rest in ctx.args
//   result                   rax / xmm0
//   rbx rsi rdi r12..r15, xmm6..15 (low half)   kept by the callee: hold locals
//   r8..r11, xmm2..5         expression temporaries
//   rax rcx rdx, xmm0 xmm1   scratch
//
// Expressions are evaluated on a compile-time copy of the VM's stack whose
// entries say where each value is. At block boundaries every entry is moved to
// its own spill slot, [rsp + 8*depth], so all paths into a block agree.

JIT_SUPPORTED :: ODIN_ARCH == .amd64

@(private) JIT_ARGS       :: 16         // most parameters
@(private) JIT_REG_ARGS   :: 6
@(private) JIT_MAX_STACK  :: 64         // expression depth
@(private) JIT_MAX_LOCALS :: 128
@(private) JIT_NATIVE_STACK :: 192 * 1024 // native stack one call from the VM may use

// Static kind of a local or stack entry. Tells apart exactly what Value_Kind
// does, so results come back with the kind the interpreter gives them.
@(private)
Jit_Kind :: enum u8 { None, Int, UInt, Float, Bool,
	Ref, // any other Value, in memory (native.odin only)
}

@(private)
Jit_Ctx :: struct {
	saved_rsp:   u64,
	stack_limit: u64,
	globals:     rawptr,
	fret:        f64,
	depth:       i32, // script frames left
	trapped:     i32,
	args:        [JIT_ARGS]u64,
}

@(private)
Jit_Func :: struct {
	entry:         rawptr,
	params:        []Jit_Kind,
	ret:           Jit_Kind, // None: void
	reads_globals: bool,     // itself, or something it calls
	worth_entry:   bool,     // big enough to pay for crossing over from the interpreter
	size:          int,
}

@(private)
Jit_Program :: struct {
	mem:       []byte, // read + execute
	thunk:     rawptr,
	max_slots: int,    // most VM stack slots one frame of any compiled function needs
}

// The same convention on every OS, so there is one thunk.
when JIT_SUPPORTED {
	@(private)
	Jit_Thunk :: #type proc "win64" (ctx: ^Jit_Ctx, entry: rawptr) -> u64
} else {
	@(private)
	Jit_Thunk :: #type proc "c" (ctx: ^Jit_Ctx, entry: rawptr) -> u64 // never called
}

@(private)
jit_kind_of_type :: proc(t: ^Type) -> Jit_Kind {
	#partial switch t.kind {
	case .Int:         return .UInt if is_unsigned_scalar(t.scalar) else .Int
	case .Enum, .Rune: return .Int
	case .Float:       return .Float
	case .Bool:        return .Bool
	}
	return .None
}

@(private)
jit_kind_of_value :: #force_inline proc(k: Value_Kind) -> Jit_Kind {
	#partial switch k {
	case .Int:   return .Int
	case .UInt:  return .UInt
	case .Float: return .Float
	case .Bool:  return .Bool
	}
	return .None
}

@(private)
jit_is_int :: #force_inline proc(k: Jit_Kind) -> bool { return k == .Int || k == .UInt }

// Natives the JIT replaces by an instruction. Compared by address, so a host
// that binds its own "sqrt" still gets it called.
@(private)
native_sqrt  :: proc(vm: ^VM, a: []Value) -> Value { return val_float(math.sqrt(a[0].f)) }
@(private)
native_abs   :: proc(vm: ^VM, a: []Value) -> Value { return val_float(abs(a[0].f)) }
@(private)
native_sign  :: proc(vm: ^VM, a: []Value) -> Value {
	if a[0].f > 0 do return val_float(1)
	if a[0].f < 0 do return val_float(-1)
	return val_float(0)
}
@(private)
native_min   :: proc(vm: ^VM, a: []Value) -> Value { return val_float(min(a[0].f, a[1].f)) }
@(private)
native_max   :: proc(vm: ^VM, a: []Value) -> Value { return val_float(max(a[0].f, a[1].f)) }
@(private)
native_clamp :: proc(vm: ^VM, a: []Value) -> Value { return val_float(clamp(a[0].f, a[1].f, a[2].f)) }
@(private)
native_imin  :: proc(vm: ^VM, a: []Value) -> Value { return val_int(min(a[0].i, a[1].i)) }
@(private)
native_imax  :: proc(vm: ^VM, a: []Value) -> Value { return val_int(max(a[0].i, a[1].i)) }
@(private)
native_iabs  :: proc(vm: ^VM, a: []Value) -> Value { return val_int(abs(a[0].i)) }

@(private)
jit_is_builtin :: proc(p: Native_Proc) -> bool {
	return p == native_sqrt || p == native_abs || p == native_sign ||
	       p == native_min || p == native_max || p == native_clamp ||
	       p == native_imin || p == native_imax || p == native_iabs
}

// --- entering native code ----------------------------------------------------------

// True if a call to `f` from the interpreter should go to jit_run.
@(private)
jit_ready :: #force_inline proc(vm: ^VM, f: ^Func) -> bool {
	return f.jit != nil && vm.use_jit && !vm.jit_suspended && f.jit.worth_entry &&
	       !(vm.jit_initing && f.jit.reads_globals)
}

// Calls `f` with its arguments on the stack, and replaces them by the result
// (nothing for void), just as Call and Ret would.
@(private)
jit_run :: proc(vm: ^VM, f: ^Func, argc: int) -> bool {
	jf := f.jit
	jp := &vm.prog.jit
	base := vm.sp - argc
	// Script frames that fit, whichever runs out first: frames or stack slots.
	depth := min(len(vm.frames) - vm.fc, (len(vm.stack) - base - 256) / jp.max_slots)
	usable := depth >= 1 && argc == len(jf.params)

	ctx: Jit_Ctx = ---
	if usable {
		#no_bounds_check for k, i in jf.params {
			v := vm.stack[base + i]
			if jit_kind_of_value(v.kind) != k {
				usable = false
				break
			}
			ctx.args[i] = u64(v.b) if k == .Bool else v.uv
		}
	}
	if usable {
		ctx.depth = i32(depth)
		ctx.trapped = 0
		here := u64(uintptr(&ctx))
		ctx.stack_limit = here - min(here, JIT_NATIVE_STACK)
		ctx.globals = raw_data(vm.globals)
		r := (Jit_Thunk)(jp.thunk)(&ctx, jf.entry)
		if ctx.trapped == 0 {
			vm.sp = base
			v: Value
			switch jf.ret {
			case .None, .Ref: return true
			case .Int:   v = val_int(i64(r))
			case .UInt:  v = val_uint(r)
			case .Float: v = val_float(ctx.fret)
			case .Bool:  v = val_bool(r != 0)
			}
			vm.stack[base] = v
			vm.sp = base + 1
			return true
		}
	}

	// Let the interpreter do it. The JIT stays off meanwhile: trying again at
	// every level of a recursion that is too deep would take forever.
	vm.jit_suspended = true
	ok := execute(vm, f, argc)
	vm.jit_suspended = false
	if ok && f.ret.kind == .Void do vm.sp -= 1 // execute leaves a null for void
	return ok
}

// Says whether a function runs as native code, and if not, why.
vm_jit_status :: proc(vm: ^VM, name: string) -> string {
	if vm.prog == nil do return ""
	for f in vm.prog.funcs {
		if f.name != name do continue
		if !vm.use_jit || !JIT_SUPPORTED do return "jit: off"
		if f.jit != nil {
			if !f.jit.worth_entry {
				return fmt.tprintf("jit: native code, %d bytes (used when native code calls it; too small to enter from the interpreter)", f.jit.size)
			}
			return fmt.tprintf("jit: native code, %d bytes", f.jit.size)
		}
		if f.jit_why == "" do return "jit: interpreted"
		pc := f.jit_why_pc
		if pc < 0 || pc >= len(f.code) do return fmt.tprintf("jit: interpreted (%s)", f.jit_why)
		ins := f.code[pc]
		if ins.op == .Call {
			return fmt.tprintf("jit: interpreted (%s, line %d: %s)", f.jit_why, f.lines[pc], vm.prog.funcs[ins.a].name)
		}
		return fmt.tprintf("jit: interpreted (%s, line %d: %v)", f.jit_why, f.lines[pc], ins.op)
	}
	return ""
}

@(private)
jit_destroy :: proc(prog: ^Program) {
	if len(prog.jit.mem) > 0 do virtual.release(raw_data(prog.jit.mem), uint(len(prog.jit.mem)))
	prog.jit = {}
}

// --- which functions, and the kinds of everything in them --------------------------

@(private)
Jit_Analysis :: struct {
	f:         ^Func,
	leader:    []bool,
	reached:   []bool,       // for leaders. Not the same as a nil state: with no locals that is empty
	states:    [][]Jit_Kind, // at each reached leader: locals, then the stack
	max_depth: int,
	has_call:  bool, // calls a script function
	has_loop:  bool,
}

@(private)
jit_reject :: proc(f: ^Func, pc: int, why: string) -> bool {
	f.jit_why = why
	f.jit_why_pc = pc
	return false
}

@(private)
jit_is_cond :: #force_inline proc(op: Op) -> bool { return op == .Jmp_False || op == .Jmp_True }

// Fast check: is there anything in `f` that native code can't do?
@(private)
jit_scan :: proc(prog: ^Program, f: ^Func, aot := false) -> bool {
	if f.native != nil do return false
	if f.owner != nil do return jit_reject(f, -1, "a method")
	if f.n_captures > 0 do return jit_reject(f, -1, "a lambda with captures")
	if len(f.params) > JIT_ARGS || f.n_locals > JIT_MAX_LOCALS do return jit_reject(f, -1, "too many locals")
	if len(f.code) == 0 || len(f.code) > 20_000 do return jit_reject(f, -1, "code size")
	for p in f.params {
		if jit_kind_of_type(p) == .None do return jit_reject(f, -1, "a parameter isn't a number or bool")
	}
	if f.ret != nil && f.ret.kind != .Void && jit_kind_of_type(f.ret) == .None do return jit_reject(f, -1, "the result isn't a number or bool")

	for ins, pc in f.code {
		#partial switch ins.op {
		case .Nop, .Pop, .Load_Local, .Load_Local_Val, .Store_Local, .Store_Local_Val, .Inc_Local_I,
		     .Take_Local, .Clear_Local,
		     .Add_I, .Sub_I, .Mul_I, .Div_I, .Mod_I, .And_I, .Or_I, .Xor_I, .Shl_I, .Shr_I,
		     .Div_U, .Mod_U, .Shr_U, .Add_F, .Sub_F, .Mul_F, .Div_F, .Mod_F, .Neg_I, .Neg_F, .Not, .BNot,
		     .Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I, .Lt_U, .Le_U, .Gt_U, .Ge_U,
		     .Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F, .Eq_B, .Ne_B,
		     .I2F, .U2F, .F2I, .F2U, .B2I, .Narrow, .Jmp, .Jmp_False, .Jmp_True, .Ret, .Ret_Void, .Missing_Ret, .Dup:
		case .Init_Check:
			if !aot do return jit_reject(f, pc, "unsupported")
		case .Const, .Const_Val:
			if jit_kind_of_value(prog.consts[ins.a].kind) == .None do return jit_reject(f, pc, "not a number or bool")
		case .Zero:
			if jit_kind_of_type(prog.types[ins.a]) == .None do return jit_reject(f, pc, "not a number or bool")
		case .Load_Global:
			if jit_kind_of_type(prog.globals[ins.a].type) == .None do return jit_reject(f, pc, "a global that isn't a number or bool")
		case .Store_Global:
			if !aot do return jit_reject(f, pc, "unsupported")
			if jit_kind_of_type(prog.globals[ins.a].type) == .None do return jit_reject(f, pc, "a global that isn't a number or bool")
		case .Assert:
			if ins.a != 0 do return jit_reject(f, pc, "unsupported")
		case .Call:
			g := prog.funcs[ins.a]
			if g.native != nil && !jit_is_builtin(g.native) {
				return jit_reject(f, pc, "calls a host function")
			}
		case:
			return jit_reject(f, pc, "unsupported")
		}
	}
	return true
}

// Finds the blocks, and the kind of every local and stack entry at the start of
// each. Slots are reused for variables of different types, so a local has a
// kind only where all paths agree; reading one that has none rejects `f`.
@(private)
jit_analyse :: proc(prog: ^Program, f: ^Func) -> (an: Jit_Analysis, ok: bool) {
	alloc := context.temp_allocator
	n := len(f.code)
	an.f = f
	an.leader = make([]bool, n + 1, alloc)
	an.reached = make([]bool, n + 1, alloc)
	an.states = make([][]Jit_Kind, n + 1, alloc)
	for ins, pc in f.code {
		#partial switch ins.op {
		case .Jmp, .Jmp_False, .Jmp_True:
			if ins.a < 0 || int(ins.a) >= n || pc + 1 >= n do return an, jit_reject(f, pc, "jump out of range")
			an.leader[ins.a] = true
			an.leader[pc + 1] = true
			if int(ins.a) <= pc do an.has_loop = true
		case .Call:
			if prog.funcs[ins.a].native == nil do an.has_call = true
		}
	}

	work := make([dynamic]int, alloc)
	cur := make([dynamic]Jit_Kind, alloc)

	// Merges `cur` into the state at `to`.
	flow :: proc(an: ^Jit_Analysis, work: ^[dynamic]int, cur: []Jit_Kind, to: int) -> bool {
		st := an.states[to]
		if !an.reached[to] {
			an.reached[to] = true
			st = make([]Jit_Kind, len(cur), context.temp_allocator)
			copy(st, cur)
			an.states[to] = st
			append(work, to)
			return true
		}
		if len(st) != len(cur) do return false
		changed := false
		for k, i in cur {
			if st[i] == k || st[i] == .None do continue
			if i >= an.f.n_locals do return false
			st[i] = .None
			changed = true
		}
		if changed do append(work, to)
		return true
	}

	for p in f.params do append(&cur, jit_kind_of_type(p))
	for len(cur) < f.n_locals do append(&cur, Jit_Kind.None)
	an.leader[0] = true
	flow(&an, &work, cur[:], 0)

	for len(work) > 0 {
		pc := pop(&work)
		clear(&cur)
		append(&cur, ..an.states[pc])
		block: for {
			ins := f.code[pc]
			if why := jit_step(prog, f, ins, &cur); why != "" do return an, jit_reject(f, pc, why)
			depth := len(cur) - f.n_locals
			if depth > JIT_MAX_STACK do return an, jit_reject(f, pc, "expression too deep")
			an.max_depth = max(an.max_depth, depth)
			#partial switch ins.op {
			case .Ret, .Ret_Void, .Missing_Ret:
				break block
			case .Jmp, .Jmp_False, .Jmp_True:
				if !flow(&an, &work, cur[:], int(ins.a)) do return an, jit_reject(f, pc, "paths disagree")
				if ins.op == .Jmp do break block
			}
			pc += 1
			if pc >= n do return an, jit_reject(f, pc - 1, "runs off the end")
			if an.leader[pc] {
				if !flow(&an, &work, cur[:], pc) do return an, jit_reject(f, pc, "paths disagree")
				break block
			}
		}
	}
	return an, true
}

// The effect of one instruction on the kinds. Returns why not, or "".
@(private)
jit_step :: proc(prog: ^Program, f: ^Func, ins: Instr, cur: ^[dynamic]Jit_Kind) -> string {
	BAD :: "unexpected operand"
	nl := f.n_locals
	sp := len(cur) - nl
	need :: proc(op: Op) -> int {
		#partial switch op {
		case .Pop, .Store_Local, .Store_Local_Val, .Store_Global, .Neg_I, .Neg_F, .Not, .BNot, .F2I, .F2U, .B2I, .Narrow,
		     .Jmp_False, .Jmp_True, .Ret, .Assert:
			return 1
		case .Add_I ..= .Mod_F, .Eq_I ..= .Ne_B:
			return 2
		}
		return 0
	}
	if sp < need(ins.op) do return BAD
	top := len(cur) - 1

	#partial switch ins.op {
	case .Nop, .Init_Check, .Jmp, .Ret_Void, .Missing_Ret:
	case .Const, .Const_Val: append(cur, jit_kind_of_value(prog.consts[ins.a].kind))
	case .Zero:              append(cur, jit_kind_of_type(prog.types[ins.a]))
	case .Load_Global:       append(cur, jit_kind_of_type(prog.globals[ins.a].type))
	case .Store_Global:
		if cur[top] != jit_kind_of_type(prog.globals[ins.a].type) do return BAD
		pop(cur)
	case .Pop:               pop(cur)
	case .Dup:
		n := int(ins.a)
		if n < 1 || sp < n do return BAD
		for _ in 0 ..< n do append(cur, cur[len(cur) - n])
	case .Load_Local, .Load_Local_Val, .Take_Local:
		k := cur[ins.a]
		if k == .None do return "reads a local before it is set"
		if ins.op == .Take_Local do cur[ins.a] = .None
		append(cur, k)
	case .Store_Local, .Store_Local_Val: cur[ins.a] = pop(cur)
	case .Clear_Local:                   cur[ins.a] = .None
	case .Inc_Local_I:
		if !jit_is_int(cur[ins.a]) do return BAD
	case .Add_I, .Sub_I, .Mul_I, .Div_I, .Mod_I, .And_I, .Or_I, .Xor_I, .Shl_I, .Shr_I, .Div_U, .Mod_U, .Shr_U:
		if !jit_is_int(cur[top]) || !jit_is_int(cur[top - 1]) do return BAD
		pop(cur) // the result has the left operand's kind
	case .Add_F, .Sub_F, .Mul_F, .Div_F, .Mod_F:
		if cur[top] != .Float || cur[top - 1] != .Float do return BAD
		pop(cur)
	case .Neg_I, .BNot:
		if !jit_is_int(cur[top]) do return BAD
	case .Neg_F:
		if cur[top] != .Float do return BAD
	case .Not:
		if cur[top] != .Bool do return BAD
	case .Eq_I, .Ne_I, .Lt_I, .Le_I, .Gt_I, .Ge_I, .Lt_U, .Le_U, .Gt_U, .Ge_U:
		if !jit_is_int(cur[top]) || !jit_is_int(cur[top - 1]) do return BAD
		pop(cur)
		cur[top - 1] = .Bool
	case .Eq_F, .Ne_F, .Lt_F, .Le_F, .Gt_F, .Ge_F:
		if cur[top] != .Float || cur[top - 1] != .Float do return BAD
		pop(cur)
		cur[top - 1] = .Bool
	case .Eq_B, .Ne_B:
		if cur[top] != .Bool || cur[top - 1] != .Bool do return BAD
		pop(cur)
	case .I2F, .U2F:
		if int(ins.a) >= sp || !jit_is_int(cur[top - int(ins.a)]) do return BAD
		cur[top - int(ins.a)] = .Float
	case .F2I:
		if cur[top] != .Float do return BAD
		cur[top] = .Int
	case .F2U:
		if cur[top] != .Float do return BAD
		cur[top] = .UInt
	case .B2I:
		if cur[top] != .Bool do return BAD
		cur[top] = .Int
	case .Narrow:
		switch Scalar_Kind(ins.a) {
		case .None, .Bool:
		case .I8, .I16, .I32, .I64:
			if !jit_is_int(cur[top]) do return BAD
			cur[top] = .Int
		case .U8, .U16, .U32, .U64:
			if !jit_is_int(cur[top]) do return BAD
			cur[top] = .UInt
		case .F32, .F64:
			if cur[top] != .Float do return BAD
		}
	case .Jmp_False, .Jmp_True, .Assert:
		if cur[top] != .Bool do return BAD
		pop(cur)
	case .Ret:
		if f.ret.kind == .Void || cur[top] != jit_kind_of_type(f.ret) do return BAD
		pop(cur)
	case .Call:
		g := prog.funcs[ins.a]
		argc := int(ins.b)
		if argc != len(g.params) || sp < argc do return BAD
		for p, i in g.params {
			if cur[len(cur) - argc + i] != jit_kind_of_type(p) do return BAD
		}
		resize(cur, len(cur) - argc)
		if g.ret.kind != .Void do append(cur, jit_kind_of_type(g.ret))
	case:
		return "unsupported"
	}
	return ""
}

// Translates what it can of `prog`. Never fails: whatever can't be translated
// is interpreted.
@(private)
jit_compile_program :: proc(prog: ^Program) {
	when JIT_SUPPORTED {
		alloc := context.temp_allocator
		found := make([dynamic]Jit_Analysis, alloc)
		slot_of := make([]int, len(prog.funcs), alloc) // function -> index in found, or -1
		for f, i in prog.funcs {
			slot_of[i] = -1
			if f.index != i || !jit_scan(prog, f) do continue
			if an, ok := jit_analyse(prog, f); ok {
				slot_of[i] = len(found)
				append(&found, an)
			}
		}
		// Native code only calls native code.
		for changed := true; changed; {
			changed = false
			for an in found {
				if slot_of[an.f.index] < 0 || !an.has_call do continue
				for ins, pc in an.f.code {
					if ins.op != .Call do continue
					g := prog.funcs[ins.a]
					if g.native != nil || slot_of[g.index] >= 0 do continue
					jit_reject(an.f, pc, "calls an interpreted function")
					slot_of[an.f.index] = -1
					changed = true
					break
				}
			}
		}

		j: Jit
		j.prog = prog
		j.code = make([dynamic]u8, 0, 4096, alloc)
		j.pool = make([dynamic]u64, alloc)
		j.pool_fix = make([dynamic]Jit_Fix, alloc)
		j.call_fix = make([dynamic]Jit_Fix, alloc)
		j.ents = make([dynamic]Jit_Ent, alloc)
		j.kinds = make([dynamic]Jit_Kind, alloc)
		j.vars = make([dynamic]Jit_Var, alloc)
		thunk := jit_emit_thunk(&j)

		starts := make([]int, len(prog.funcs), alloc)
		sizes := make([]int, len(prog.funcs), alloc)
		any_found := false
		for &an in found {
			i := an.f.index
			if slot_of[i] < 0 do continue
			for len(j.code) % 16 != 0 do append(&j.code, 0x90)
			starts[i] = len(j.code)
			jit_emit_func(&j, &an)
			sizes[i] = len(j.code) - starts[i]
			prog.jit.max_slots = max(prog.jit.max_slots, an.f.n_locals + an.max_depth, 1)
			any_found = true
		}
		if !any_found do return

		for fx in j.call_fix do jit_patch32(&j, fx.at, starts[fx.target])
		for len(j.code) % 8 != 0 do append(&j.code, 0x90)
		pool_at := len(j.code)
		for fx in j.pool_fix do jit_patch32(&j, fx.at, pool_at + 8 * fx.target)
		for x in j.pool {
			for b in 0 ..< uint(8) do append(&j.code, u8(x >> (8 * b)))
		}

		mem, err := virtual.reserve_and_commit(uint(len(j.code)))
		if err != nil do return
		copy(mem, j.code[:])
		if !virtual.protect(raw_data(mem), uint(len(mem)), {.Read, .Execute}) {
			virtual.release(raw_data(mem), uint(len(mem)))
			return
		}
		prog.jit.mem = mem
		prog.jit.thunk = &mem[thunk]

		for an in found {
			f := an.f
			if slot_of[f.index] < 0 do continue
			jf := new(Jit_Func)
			jf.entry = &mem[starts[f.index]]
			jf.size = sizes[f.index]
			jf.ret = .None if f.ret.kind == .Void else jit_kind_of_type(f.ret)
			jf.params = make([]Jit_Kind, len(f.params))
			for p, i in f.params do jf.params[i] = jit_kind_of_type(p)
			jf.worth_entry = an.has_loop || an.has_call || len(f.code) >= 16
			for ins in f.code do if ins.op == .Load_Global do jf.reads_globals = true
			f.jit = jf
		}
		for changed := true; changed; {
			changed = false
			for an in found {
				f := an.f
				if f.jit == nil || f.jit.reads_globals do continue
				for ins in f.code {
					if ins.op != .Call do continue
					g := prog.funcs[ins.a]
					if g.jit != nil && g.jit.reads_globals {
						f.jit.reads_globals = true
						changed = true
						break
					}
				}
			}
		}
	}
}

// --- encoding ----------------------------------------------------------------------

@(private) RAX :: 0
@(private) RCX :: 1
@(private) RDX :: 2
@(private) RBX :: 3
@(private) RSP :: 4
@(private) RBP :: 5
@(private) RSI :: 6
@(private) RDI :: 7

@(private, rodata)
JIT_ARG_REGS := [JIT_REG_ARGS]int{RCX, RDX, 8, 9, 10, 11}
@(private, rodata)
JIT_VAR_REGS := [7]int{RBX, RSI, RDI, 12, 13, 14, 15}

@(private) JIT_INT_TEMP   :: 8 // r8..r11
@(private) JIT_FLOAT_TEMP :: 2 // xmm2..xmm5
@(private) JIT_FLOAT_VAR  :: 6 // xmm6..xmm15

// Condition codes (the low bits of jcc and setcc).
@(private) CC_B  :: 0x2
@(private) CC_AE :: 0x3
@(private) CC_E  :: 0x4
@(private) CC_NE :: 0x5
@(private) CC_BE :: 0x6
@(private) CC_A  :: 0x7
@(private) CC_NS :: 0x9
@(private) CC_P  :: 0xA
@(private) CC_NP :: 0xB
@(private) CC_L  :: 0xC
@(private) CC_GE :: 0xD
@(private) CC_LE :: 0xE
@(private) CC_G  :: 0xF
// Float == and != also look at the parity flag, which is set for NaN.
@(private) CC_FEQ :: 0x10
@(private) CC_FNE :: 0x11

@(private)
Jit_Fix :: struct {
	at:     int, // of a rel32
	target: int, // bytecode index, function index or pool index
}

@(private)
Jit_Opnd_Kind :: enum u8 { Reg, Mem, Pool }

@(private)
Jit_Opnd :: struct {
	kind:  Jit_Opnd_Kind,
	reg:   int, // Reg; base for Mem
	disp:  int, // Mem; index for Pool
	index: int, // Mem: a register times scale (1, 2, 4 or 8), if scale isn't 0
	scale: int,
}

@(private)
Jit_Ent_Kind :: enum u8 {
	Imm,   // bits
	Var,   // still in the local's home; copied out before the local changes
	Temp,  // in temporary register reg
	Spill, // in the spill slot of its own depth

	// Only for kind Ref (native.odin), which can also be Var: borrowed from a local.
	Slot,  // in the VM stack slot of its own depth, which owns a reference
	Loan,  // the same, but without a reference of its own
	Glob,  // still in global number reg
	Const, // constant number reg, or null if that is -1
}

@(private)
Jit_Ent :: struct {
	where_: Jit_Ent_Kind,
	kind:   Jit_Kind,
	reg:    int,
	bits:   u64,
}

// A local slot has two of these, one for each register class.
@(private)
Jit_Var :: struct {
	weight: int,
	reg:    int, // -1: in memory
	home:   int, // [rsp + home]
}

@(private)
Jit_Aot_Trap :: struct {
	fixup_at: int,
	msg:      string,
}

@(private)
Jit :: struct {
	prog:      ^Program,
	code:      [dynamic]u8,
	pool:      [dynamic]u64,
	pool_fix:  [dynamic]Jit_Fix,
	call_fix:  [dynamic]Jit_Fix,
	trap:      int, // code offset (VM JIT mode)
	aot:       bool,
	aot_traps: [dynamic]Jit_Aot_Trap, // per-site traps (AOT mode)

	// the function being emitted
	an:       ^Jit_Analysis,
	ents:     [dynamic]Jit_Ent,
	kinds:    [dynamic]Jit_Kind, // of the locals, here
	vars:     [dynamic]Jit_Var,
	jumps:    [dynamic]Jit_Fix,
	saved:    [dynamic]int, // int registers to keep
	fsaved:   [dynamic]int, // float registers to keep
	fsave_at: int,
	frame:    int,
	spill_at: int, // where the spill slots start

	nat: ^Nat, // native.odin: any Loki function. nil: only numbers
}

@(private)
jreg :: #force_inline proc(r: int) -> Jit_Opnd { return {kind = .Reg, reg = r} }
@(private)
jmem :: #force_inline proc(base, disp: int) -> Jit_Opnd { return {kind = .Mem, reg = base, disp = disp} }
@(private)
jctx :: #force_inline proc(off: uintptr) -> Jit_Opnd { return {kind = .Mem, reg = RBP, disp = int(off)} }

@(private)
jit_u8 :: #force_inline proc(j: ^Jit, bs: ..u8) { append(&j.code, ..bs) }

@(private)
jit_i32 :: proc(j: ^Jit, v: int) {
	x := u32(i32(v))
	append(&j.code, u8(x), u8(x >> 8), u8(x >> 16), u8(x >> 24))
}

@(private)
jit_patch32 :: proc(j: ^Jit, at, target: int) {
	x := u32(i32(target - (at + 4)))
	for b in 0 ..< 4 do j.code[at + b] = u8(x >> uint(8 * b))
}

// [prefix] [REX] [0F] op modrm. Nothing may follow a Pool operand's disp32.
@(private)
jit_ins :: proc(j: ^Jit, prefix: u8, w: bool, esc: bool, op: u8, reg: int, rm: Jit_Opnd) {
	if prefix != 0 do append(&j.code, prefix)
	rex: u8 = 0x40
	if w do rex |= 8
	if reg >= 8 do rex |= 4
	if rm.kind != .Pool && rm.reg >= 8 do rex |= 1
	if rm.scale != 0 && rm.index >= 8 do rex |= 2
	if rex != 0x40 do append(&j.code, rex)
	if esc do append(&j.code, 0x0F)
	r := u8(reg & 7) << 3
	switch rm.kind {
	case .Reg:
		append(&j.code, op, 0xC0 | r | u8(rm.reg & 7))
	case .Pool:
		append(&j.code, op, r | 5)
		append(&j.pool_fix, Jit_Fix{len(j.code), rm.disp})
		jit_i32(j, 0)
	case .Mem:
		b := u8(rm.reg & 7)
		short := rm.disp >= -128 && rm.disp <= 127
		if rm.scale != 0 {
			ss: u8 = 0 if rm.scale == 1 else 1 if rm.scale == 2 else 2 if rm.scale == 4 else 3
			append(&j.code, op, (0x40 if short else 0x80) | r | 4, ss << 6 | u8(rm.index & 7) << 3 | b)
		} else {
			append(&j.code, op, (0x40 if short else 0x80) | r | b)
			if b == 4 do append(&j.code, 0x24)
		}
		if short do append(&j.code, u8(i8(rm.disp)))
		else do jit_i32(j, rm.disp)
	}
}

@(private) jit_op    :: #force_inline proc(j: ^Jit, op: u8, reg: int, rm: Jit_Opnd) { jit_ins(j, 0, true, false, op, reg, rm) }
@(private) jit_load  :: #force_inline proc(j: ^Jit, reg: int, rm: Jit_Opnd) { jit_ins(j, 0, true, false, 0x8B, reg, rm) }
@(private) jit_store :: #force_inline proc(j: ^Jit, rm: Jit_Opnd, reg: int) { jit_ins(j, 0, true, false, 0x89, reg, rm) }
// Scalar double instruction.
@(private) jit_sd :: #force_inline proc(j: ^Jit, op: u8, x: int, rm: Jit_Opnd) { jit_ins(j, 0xF2, false, true, op, x, rm) }

@(private)
jit_fload :: proc(j: ^Jit, x: int, rm: Jit_Opnd) {
	if rm.kind == .Reg {
		if rm.reg != x do jit_ins(j, 0, false, true, 0x28, x, rm) // movaps
	} else {
		jit_sd(j, 0x10, x, rm)
	}
}

@(private)
jit_fits32 :: #force_inline proc(v: u64) -> bool { return i64(v) == i64(i32(i64(v))) }

@(private)
jit_mov_imm :: proc(j: ^Jit, reg: int, v: u64) {
	switch {
	case v == 0:
		jit_ins(j, 0, false, false, 0x31, reg, jreg(reg)) // xor (changes the flags)
	case v <= 0xFFFFFFFF:
		if reg >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0xB8 + u8(reg & 7))
		jit_i32(j, int(i32(u32(v))))
	case jit_fits32(v):
		jit_op(j, 0xC7, 0, jreg(reg))
		jit_i32(j, int(i64(v)))
	case:
		jit_u8(j, 0x49 if reg >= 8 else 0x48, 0xB8 + u8(reg & 7))
		for b in 0 ..< uint(8) do jit_u8(j, u8(v >> (8 * b)))
	}
}

// add 0, or 1, and 4, sub 5, xor 6, cmp 7 (the /digit; the r, r/m opcode is 8*digit + 3)
@(private)
jit_alu_imm :: proc(j: ^Jit, digit: int, rm: Jit_Opnd, v: int) {
	if v >= -128 && v <= 127 {
		jit_op(j, 0x83, digit, rm)
		jit_u8(j, u8(i8(v)))
	} else {
		jit_op(j, 0x81, digit, rm)
		jit_i32(j, v)
	}
}

@(private)
jit_shift_imm :: proc(j: ^Jit, digit, reg, n: int) { // shl 4, shr 5, sar 7
	jit_op(j, 0xC1, digit, jreg(reg))
	jit_u8(j, u8(n))
}

@(private)
jit_pool :: proc(j: ^Jit, bits: u64) -> Jit_Opnd {
	for x, i in j.pool do if x == bits do return {kind = .Pool, disp = i}
	append(&j.pool, bits)
	return {kind = .Pool, disp = len(j.pool) - 1}
}

@(private)
jit_aot_trap_msg :: proc(f: ^Func, pc: int, what: string) -> string {
	line := f.lines[pc] if (pc >= 0 && pc < len(f.lines)) else 0
	file := f.file if f.file != "" else "script"
	return fmt.tprintf("%s:%d: in %s(): runtime error: %s", file, line, f.name, what)
}

@(private)
jit_trap_if :: proc(j: ^Jit, cc: u8, pc := -1, what := "") {
	if j.nat != nil {
		nat_trap(j, int(cc), pc, nat_error_of(what))
		return
	}
	jit_u8(j, 0x0F, 0x80 | cc)
	at := len(j.code)
	jit_i32(j, 0)
	if j.aot {
		append(&j.aot_traps, Jit_Aot_Trap{at, jit_aot_trap_msg(j.an.f, pc, what)})
	} else {
		jit_patch32(j, at, j.trap)
	}
}

@(private)
jit_trap_jmp :: proc(j: ^Jit, pc := -1, what := "") {
	if j.nat != nil {
		nat_trap(j, -1, pc, nat_error_of(what))
		return
	}
	jit_u8(j, 0xE9)
	at := len(j.code)
	jit_i32(j, 0)
	if j.aot {
		append(&j.aot_traps, Jit_Aot_Trap{at, jit_aot_trap_msg(j.an.f, pc, what)})
	} else {
		jit_patch32(j, at, j.trap)
	}
}

// Short forward jumps inside one instruction's code. cc < 0: always.
@(private)
jit_skip :: proc(j: ^Jit, cc: int) -> int {
	jit_u8(j, 0xEB if cc < 0 else 0x70 | u8(cc), 0)
	return len(j.code)
}
@(private)
jit_land :: proc(j: ^Jit, from: int) {
	d := len(j.code) - from
	assert(d <= 127)
	j.code[from - 1] = u8(d)
}

// jmp / jcc to a bytecode index.
@(private)
jit_jump :: proc(j: ^Jit, cc: int, target: int) {
	if cc < 0 do jit_u8(j, 0xE9)
	else do jit_u8(j, 0x0F, 0x80 | u8(cc))
	if j.nat != nil && nat_edge(j, target) do return // by way of a conversion
	append(&j.jumps, Jit_Fix{len(j.code), target})
	jit_i32(j, 0)
}

// --- where values are ----------------------------------------------------------------

@(private)
jit_var :: #force_inline proc(j: ^Jit, slot: int, k: Jit_Kind) -> ^Jit_Var {
	return &j.vars[slot * 2 + (1 if k == .Float else 0)]
}

@(private)
jit_var_opnd :: proc(j: ^Jit, slot: int, k: Jit_Kind) -> Jit_Opnd {
	v := jit_var(j, slot, k)
	return jreg(v.reg) if v.reg >= 0 else jmem(RSP, v.home)
}

// Where entry `d` can be read. An int constant has no such place unless
// `scratch` (a register to load it into) is given.
@(private)
jit_opnd :: proc(j: ^Jit, d: int, scratch := -1) -> Jit_Opnd {
	e := j.ents[d]
	switch e.where_ {
	case .Temp:  return jreg(e.reg)
	case .Spill: return jmem(RSP, j.spill_at + 8 * d)
	case .Var:   return jit_var_opnd(j, e.reg, e.kind)
	case .Imm:
		if e.kind == .Float do return jit_pool(j, e.bits)
		assert(scratch >= 0)
		jit_mov_imm(j, scratch, e.bits)
		return jreg(scratch)
	case .Slot, .Loan, .Glob, .Const:
	}
	unreachable()
}

// Copies entry `d` to a register of its class.
@(private)
jit_to_reg :: proc(j: ^Jit, d: int, reg: int) {
	e := j.ents[d]
	if e.kind == .Float {
		if e.where_ == .Imm && e.bits == 0 {
			jit_ins(j, 0, false, true, 0x57, reg, jreg(reg)) // xorps
		} else {
			jit_fload(j, reg, jit_opnd(j, d))
		}
		return
	}
	if e.where_ == .Imm {
		jit_mov_imm(j, reg, e.bits)
		return
	}
	o := jit_opnd(j, d)
	if o.kind != .Reg || o.reg != reg do jit_load(j, reg, o)
}

// Stores entry `d` to memory, through rax or xmm0 if need be.
@(private)
jit_to_mem :: proc(j: ^Jit, d: int, m: Jit_Opnd) {
	e := j.ents[d]
	if e.where_ == .Imm && jit_fits32(e.bits) {
		jit_op(j, 0xC7, 0, m)
		jit_i32(j, int(i64(e.bits)))
		return
	}
	if e.kind == .Float {
		x := 0
		if o := jit_opnd(j, d); o.kind == .Reg do x = o.reg
		else do jit_fload(j, 0, o)
		jit_sd(j, 0x11, x, m)
		return
	}
	r := RAX
	if o := jit_opnd(j, d, RAX); o.kind == .Reg do r = o.reg
	else do jit_load(j, RAX, o)
	jit_store(j, m, r)
}

@(private)
jit_spill :: proc(j: ^Jit, d: int) {
	if j.ents[d].where_ == .Spill do return
	if j.ents[d].kind == .Ref {
		nat_own(j, d)
		return
	}
	jit_to_mem(j, d, jmem(RSP, j.spill_at + 8 * d))
	j.ents[d].where_ = .Spill
}

// Puts the first n entries in their spill slots, as the start of a block expects.
@(private)
jit_flush :: proc(j: ^Jit, n: int) {
	for d in 0 ..< n do jit_spill(j, d)
}

// A free temporary. May spill an entry to get one, so look at entries after this.
@(private)
jit_temp :: proc(j: ^Jit, float: bool) -> int {
	first := JIT_FLOAT_TEMP if float else JIT_INT_TEMP
	used: [4]bool
	oldest := -1
	for e, d in j.ents {
		if e.where_ == .Temp && (e.kind == .Float) == float {
			used[e.reg - first] = true
			if oldest < 0 do oldest = d
		}
	}
	for u, i in used do if !u do return first + i
	reg := j.ents[oldest].reg
	jit_spill(j, oldest)
	return reg
}

// Makes entry `d` a temporary its owner may overwrite.
@(private)
jit_own :: proc(j: ^Jit, d: int) -> int {
	if j.ents[d].where_ == .Temp do return j.ents[d].reg
	float := j.ents[d].kind == .Float
	reg := jit_temp(j, float)
	jit_to_reg(j, d, reg)
	j.ents[d].where_ = .Temp
	j.ents[d].reg = reg
	return reg
}

@(private)
jit_push_temp :: proc(j: ^Jit, k: Jit_Kind, reg: int) {
	append(&j.ents, Jit_Ent{where_ = .Temp, kind = k, reg = reg})
}

// The local is about to change: entries that still refer to it take a copy.
@(private)
jit_detach :: proc(j: ^Jit, slot: int, float: bool, n: int) {
	for d in 0 ..< n {
		e := j.ents[d]
		if e.where_ == .Var && e.reg == slot && (e.kind == .Float) == float do jit_own(j, d)
	}
}

// --- code ----------------------------------------------------------------------------

@(private)
jit_emit_thunk :: proc(j: ^Jit) -> int {
	keep := [7]int{RBX, RSI, RDI, 12, 13, 14, 15}
	push :: proc(j: ^Jit, r: int) {
		if r >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0x50 + u8(r & 7))
	}

	start := len(j.code)
	push(j, RBP)
	for r in keep do push(j, r)
	jit_alu_imm(j, 5, jreg(RSP), 168)
	for i in 0 ..< 10 do jit_ins(j, 0, false, true, 0x11, 6 + i, jmem(RSP, 16 * i)) // movups
	jit_load(j, RBP, jreg(RCX))
	jit_load(j, RAX, jreg(RDX))
	jit_store(j, jctx(offset_of(Jit_Ctx, saved_rsp)), RSP)
	for i in 0 ..< JIT_REG_ARGS {
		at := jctx(offset_of(Jit_Ctx, args) + uintptr(8 * i))
		jit_load(j, JIT_ARG_REGS[i], at)
		jit_sd(j, 0x10, i, at)
	}
	jit_u8(j, 0xFF, 0xD0) // call rax
	jit_sd(j, 0x11, 0, jctx(offset_of(Jit_Ctx, fret)))

	exit_at := len(j.code)
	for i in 0 ..< 10 do jit_ins(j, 0, false, true, 0x10, 6 + i, jmem(RSP, 16 * i))
	jit_alu_imm(j, 0, jreg(RSP), 168)
	#reverse for r in keep {
		if r >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0x58 + u8(r & 7))
	}
	jit_u8(j, 0x5D, 0xC3) // pop rbp; ret

	// trap: back to the thunk's own frame, however deep we are
	j.trap = len(j.code)
	jit_load(j, RSP, jctx(offset_of(Jit_Ctx, saved_rsp)))
	jit_ins(j, 0, false, false, 0xC7, 0, jctx(offset_of(Jit_Ctx, trapped)))
	jit_i32(j, 1)
	jit_u8(j, 0xE9)
	jit_i32(j, 0)
	jit_patch32(j, len(j.code) - 4, exit_at)
	return start
}

// Follows jumps that only pass on a known condition: `a && b` as a condition
// compiles to "if !a goto X; ...; X: false; if false goto Y".
@(private)
jit_thread :: proc(j: ^Jit, target: int) -> int {
	code := j.an.f.code[:]
	t := target
	for _ in 0 ..< 8 {
		ins := code[t]
		if ins.op == .Jmp {
			t = int(ins.a)
			continue
		}
		if ins.op != .Const_Val || !jit_is_cond(code[t + 1].op) do break
		v := j.prog.consts[ins.a]
		if v.kind != .Bool do break
		t = int(code[t + 1].a) if v.b == (code[t + 1].op == .Jmp_True) else t + 2
	}
	return t
}

// If the condition computed just before `pc` is only used to branch, gives
// where to go when it is true and false, and the next instruction to emit.
@(private)
jit_branch_at :: proc(j: ^Jit, pc: int) -> (yes, no, next: int, ok: bool) {
	code := j.an.f.code[:]
	p := pc
	flip := false
	for code[p].op == .Not && !j.an.leader[p] {
		flip = !flip
		p += 1
	}
	if j.an.leader[p] do return
	next = p + 1
	if code[p].op == .Jmp do p = int(code[p].a) // the end of an && or ||
	if !jit_is_cond(code[p].op) do return
	yes, no = p + 1, int(code[p].a)
	if code[p].op == .Jmp_True do yes, no = no, yes
	if flip do yes, no = no, yes
	return jit_thread(j, yes), jit_thread(j, no), next, true
}

// Branches on the flags. Returns true if it can fall through to `next`.
@(private)
jit_branch :: proc(j: ^Jit, cc: int, yes, no, next: int) -> bool {
	switch cc {
	case CC_FEQ:
		jit_jump(j, CC_NE, no)
		jit_jump(j, CC_P, no)
		if yes == next do return true
		jit_jump(j, -1, yes)
	case CC_FNE:
		jit_jump(j, CC_NE, yes)
		jit_jump(j, CC_P, yes)
		if no == next do return true
		jit_jump(j, -1, no)
	case:
		if yes == next {
			jit_jump(j, cc ~ 1, no)
			return true
		}
		jit_jump(j, cc, yes)
		if no == next do return true
		jit_jump(j, -1, no)
	}
	return false
}

@(private)
jit_emit_func :: proc(j: ^Jit, an: ^Jit_Analysis) {
	f := an.f
	alloc := context.temp_allocator
	n := len(f.code)
	j.an = an
	clear(&j.ents)
	j.jumps = make([dynamic]Jit_Fix, alloc)
	j.saved = make([dynamic]int, alloc)
	j.fsaved = make([dynamic]int, alloc)

	resize(&j.kinds, f.n_locals)
	resize(&j.vars, f.n_locals * 2)
	jit_assign_vars(j)
	j.fsave_at = j.frame
	j.frame += 8 * len(j.fsaved)
	// Nothing probes the stack, so a frame must stay below a page. The limits on
	// locals and expression depth see to that.
	assert(j.frame < 4000)

	// --- prologue ---
	if !j.aot && an.has_call {
		jit_ins(j, 0, false, false, 0x83, 5, jctx(offset_of(Jit_Ctx, depth))) // sub dword, 1
		jit_u8(j, 1)
		jit_trap_if(j, CC_LE) // no frame left for a callee
		jit_op(j, 0x3B, RSP, jctx(offset_of(Jit_Ctx, stack_limit)))
		jit_trap_if(j, CC_B)
	}
	for r in j.saved {
		if r >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0x50 + u8(r & 7))
	}
	if j.frame > 0 do jit_alu_imm(j, 5, jreg(RSP), j.frame)
	for x, i in j.fsaved do jit_sd(j, 0x11, x, jmem(RSP, j.fsave_at + 8 * i))
	for p, i in f.params {
		k := jit_kind_of_type(p)
		if jit_var(j, i, k).weight == 0 do continue
		to := jit_var_opnd(j, i, k)
		if k == .Float {
			x := i
			if i >= JIT_REG_ARGS {
				x = 0
				jit_sd(j, 0x10, 0, jctx(offset_of(Jit_Ctx, args) + uintptr(8 * i)))
			}
			if to.kind == .Reg do jit_fload(j, to.reg, jreg(x))
			else do jit_sd(j, 0x11, x, to)
		} else {
			r := RAX
			if i < JIT_REG_ARGS do r = JIT_ARG_REGS[i]
			else do jit_load(j, RAX, jctx(offset_of(Jit_Ctx, args) + uintptr(8 * i)))
			jit_store(j, to, r)
		}
	}

	// --- body ---
	at := make([]int, n, alloc)
	live := false // does control reach here from the instruction above?
	for pc := 0; pc < n; {
		if an.leader[pc] {
			if !an.reached[pc] {
				live = false
			} else {
				if live do jit_flush(j, len(j.ents))
				st := an.states[pc]
				copy(j.kinds[:], st[:f.n_locals])
				clear(&j.ents)
				for k in st[f.n_locals:] do append(&j.ents, Jit_Ent{where_ = .Spill, kind = k})
				live = true
			}
		}
		at[pc] = len(j.code)
		if !live {
			pc += 1
			continue
		}
		pc, live = jit_emit_ins(j, pc)
	}
	for fx in j.jumps do jit_patch32(j, fx.at, at[fx.target])
}

// Gives the most used locals registers, and all others a place in the frame.
@(private)
jit_assign_vars :: proc(j: ^Jit) {
	f := j.an.f
	n := len(f.code)
	for i in 0 ..< f.n_locals * 2 do j.vars[i] = {reg = -1}

	nest := make([]int, n + 1, context.temp_allocator)
	for ins, pc in f.code {
		#partial switch ins.op {
		case .Jmp, .Jmp_False, .Jmp_True:
			if int(ins.a) <= pc do for i in int(ins.a) ..= pc do nest[i] += 1
		}
	}
	cur := make([dynamic]Jit_Kind, context.temp_allocator)
	reach := false
	for ins, pc in f.code {
		if j.an.leader[pc] {
			reach = j.an.reached[pc]
			if reach {
				clear(&cur)
				append(&cur, ..j.an.states[pc])
			}
		}
		if !reach do continue
		w := 1
		for _ in 0 ..< min(nest[pc], 5) do w *= 8
		#partial switch ins.op {
		case .Load_Local, .Load_Local_Val, .Take_Local, .Inc_Local_I:
			jit_var(j, int(ins.a), cur[ins.a]).weight += w
			jit_step(j.prog, f, ins, &cur)
		case .Store_Local, .Store_Local_Val:
			jit_step(j.prog, f, ins, &cur)
			jit_var(j, int(ins.a), cur[ins.a]).weight += w
		case .Ret, .Ret_Void, .Missing_Ret, .Jmp:
			reach = false
		case:
			jit_step(j.prog, f, ins, &cur)
		}
	}

	for class in 0 ..< 2 {
		count := len(JIT_VAR_REGS) if class == 0 else 16 - JIT_FLOAT_VAR
		for r in 0 ..< count {
			best := -1
			for s in 0 ..< f.n_locals {
				v := j.vars[s * 2 + class]
				// a register costs a save and a restore
				if v.reg < 0 && v.weight > 2 && (best < 0 || v.weight > j.vars[best].weight) do best = s * 2 + class
			}
			if best < 0 do break
			if class == 0 {
				j.vars[best].reg = JIT_VAR_REGS[r]
				append(&j.saved, JIT_VAR_REGS[r])
			} else {
				j.vars[best].reg = JIT_FLOAT_VAR + r
				append(&j.fsaved, JIT_FLOAT_VAR + r)
			}
		}
	}
	j.frame = 8 * j.an.max_depth
	for &v in j.vars[:f.n_locals * 2] {
		if v.weight > 0 && v.reg < 0 {
			v.home = j.frame
			j.frame += 8
		}
	}
}

// Emits the instruction at pc (or a few that belong together). Returns the next
// one to emit, and whether control can fall through to it.
@(private)
jit_emit_ins :: proc(j: ^Jit, pc: int) -> (next: int, live: bool) {
	f := j.an.f
	ins := f.code[pc]
	sp := len(j.ents)
	next, live = pc + 1, true

	#partial switch ins.op {
	case .Nop, .Init_Check:

	case .Const, .Const_Val:
		v := j.prog.consts[ins.a]
		k := jit_kind_of_value(v.kind)
		append(&j.ents, Jit_Ent{where_ = .Imm, kind = k, bits = u64(v.b) if k == .Bool else v.uv})

	case .Zero:
		append(&j.ents, Jit_Ent{where_ = .Imm, kind = jit_kind_of_type(j.prog.types[ins.a])})

	case .Pop:
		pop(&j.ents)

	case .Dup:
		k := int(ins.a)
		for _ in 0 ..< k {
			d := len(j.ents) - k
			if j.ents[d].where_ == .Temp || j.ents[d].where_ == .Spill {
				reg := jit_temp(j, j.ents[d].kind == .Float)
				jit_to_reg(j, d, reg)
				jit_push_temp(j, j.ents[d].kind, reg)
			} else {
				append(&j.ents, j.ents[d])
			}
		}

	case .Load_Local, .Load_Local_Val, .Take_Local:
		append(&j.ents, Jit_Ent{where_ = .Var, kind = j.kinds[ins.a], reg = int(ins.a)})
		if ins.op == .Take_Local do j.kinds[ins.a] = .None

	case .Clear_Local:
		j.kinds[ins.a] = .None

	case .Store_Local, .Store_Local_Val:
		slot := int(ins.a)
		k := j.ents[sp - 1].kind
		jit_detach(j, slot, k == .Float, sp - 1)
		e := j.ents[sp - 1]
		if e.where_ != .Var || e.reg != slot {
			to := jit_var_opnd(j, slot, k)
			if to.kind == .Reg do jit_to_reg(j, sp - 1, to.reg)
			else do jit_to_mem(j, sp - 1, to)
		}
		pop(&j.ents)
		j.kinds[slot] = k

	case .Inc_Local_I:
		jit_detach(j, int(ins.a), false, sp)
		jit_alu_imm(j, 0, jit_var_opnd(j, int(ins.a), .Int), int(ins.b))

	case .Load_Global:
		k := jit_kind_of_type(j.prog.globals[ins.a].type)
		reg := jit_temp(j, k == .Float)
		at: Jit_Opnd
		if j.aot {
			at = jmem(RBP, size_of(Jit_Ctx) + 8 * int(ins.a))
		} else {
			jit_load(j, RAX, jctx(offset_of(Jit_Ctx, globals)))
			at = jmem(RAX, int(ins.a) * size_of(Value) + int(offset_of(Value, u)))
		}
		#partial switch k {
		case .Float: jit_fload(j, reg, at)
		case .Bool:  jit_ins(j, 0, true, true, 0xB6, reg, at) // movzx r, byte
		case:        jit_load(j, reg, at)
		}
		jit_push_temp(j, k, reg)

	case .Store_Global:
		at := jmem(RBP, size_of(Jit_Ctx) + 8 * int(ins.a))
		jit_to_mem(j, sp - 1, at)
		pop(&j.ents)

	case .Add_I: jit_alu(j, 0, true)
	case .Or_I:  jit_alu(j, 1, true)
	case .And_I: jit_alu(j, 4, true)
	case .Sub_I: jit_alu(j, 5, false)
	case .Xor_I: jit_alu(j, 6, true)
	case .Mul_I: jit_mul(j)
	case .Div_I: jit_div(j, pc, true, false)
	case .Mod_I: jit_div(j, pc, true, true)
	case .Div_U: jit_div(j, pc, false, false)
	case .Mod_U: jit_div(j, pc, false, true)
	case .Shl_I: jit_shift(j, 4)
	case .Shr_U: jit_shift(j, 5)
	case .Shr_I: jit_shift(j, 7)

	case .Neg_I: jit_op(j, 0xF7, 3, jreg(jit_own(j, sp - 1)))
	case .BNot:  jit_op(j, 0xF7, 2, jreg(jit_own(j, sp - 1)))

	case .Not:
		if yes, no, after, ok := jit_branch_at(j, pc + 1); ok {
			return jit_cond_branch(j, no, yes, after)
		}
		jit_alu_imm(j, 6, jreg(jit_own(j, sp - 1)), 1)

	case .Add_F: jit_farith(j, 0x58)
	case .Mul_F: jit_farith(j, 0x59)
	case .Sub_F: jit_farith(j, 0x5C)
	case .Div_F: jit_farith(j, 0x5E)
	case .Mod_F:
		// Exact IEEE-754 remainder via x87 fprem loop (matches math.mod).
		x := jit_own(j, sp - 2)
		jit_to_reg(j, sp - 1, 1)
		jit_alu_imm(j, 5, jreg(RSP), 16)
		jit_sd(j, 0x11, 1, jmem(RSP, 0))
		jit_sd(j, 0x11, x, jmem(RSP, 8))
		jit_u8(j, 0xDD, 0x04, 0x24)             // fld qword [rsp]
		jit_u8(j, 0xDD, 0x44, 0x24, 0x08)       // fld qword [rsp + 8]
		again := len(j.code)
		jit_u8(j, 0xD9, 0xF8)                   // fprem
		jit_u8(j, 0xDF, 0xE0)                   // fnstsw ax
		jit_u8(j, 0xA9, 0x00, 0x04, 0x00, 0x00) // test eax, 0x400
		jit_u8(j, 0x75, u8(i8(again - (len(j.code) + 2)))) // jnz again
		jit_u8(j, 0xDD, 0xD9)                   // fstp st(1)
		jit_u8(j, 0xDD, 0x1C, 0x24)             // fstp qword [rsp]
		jit_sd(j, 0x10, x, jmem(RSP, 0))        // movsd x, [rsp]
		jit_alu_imm(j, 0, jreg(RSP), 16)
		pop(&j.ents)
	case .Neg_F:
		reg := jit_own(j, sp - 1)
		jit_fload(j, 0, jit_pool(j, 1 << 63))
		jit_ins(j, 0, false, true, 0x57, reg, jreg(0)) // xorps

	case .Eq_I, .Eq_B: return jit_compare(j, pc, CC_E, false, false)
	case .Ne_I, .Ne_B: return jit_compare(j, pc, CC_NE, false, false)
	case .Lt_I: return jit_compare(j, pc, CC_L, false, false)
	case .Le_I: return jit_compare(j, pc, CC_LE, false, false)
	case .Gt_I: return jit_compare(j, pc, CC_G, false, false)
	case .Ge_I: return jit_compare(j, pc, CC_GE, false, false)
	case .Lt_U: return jit_compare(j, pc, CC_B, false, false)
	case .Le_U: return jit_compare(j, pc, CC_BE, false, false)
	case .Gt_U: return jit_compare(j, pc, CC_A, false, false)
	case .Ge_U: return jit_compare(j, pc, CC_AE, false, false)
	// NaN makes ucomisd say "below", so < and <= are asked the other way round.
	case .Eq_F: return jit_compare(j, pc, CC_FEQ, true, false)
	case .Ne_F: return jit_compare(j, pc, CC_FNE, true, false)
	case .Gt_F: return jit_compare(j, pc, CC_A, true, false)
	case .Ge_F: return jit_compare(j, pc, CC_AE, true, false)
	case .Lt_F: return jit_compare(j, pc, CC_A, true, true)
	case .Le_F: return jit_compare(j, pc, CC_AE, true, true)

	case .I2F:
		d := sp - 1 - int(ins.a)
		e := j.ents[d]
		if e.where_ == .Imm {
			j.ents[d].bits = transmute(u64)f64(i64(e.bits))
			j.ents[d].kind = .Float
		} else {
			x := jit_temp(j, true)
			from := jit_opnd(j, d)
			jit_ins(j, 0, false, true, 0x57, x, jreg(x))
			jit_ins(j, 0xF2, true, true, 0x2A, x, from) // cvtsi2sd
			j.ents[d] = Jit_Ent{where_ = .Temp, kind = .Float, reg = x}
		}
	case .U2F:
		d := sp - 1 - int(ins.a)
		e := j.ents[d]
		if e.where_ == .Imm {
			j.ents[d].bits = transmute(u64)f64(e.bits)
			j.ents[d].kind = .Float
		} else {
			x := jit_temp(j, true)
			jit_to_reg(j, d, RAX)
			jit_ins(j, 0, false, true, 0x57, x, jreg(x))
			jit_op(j, 0x85, RAX, jreg(RAX))
			pos := jit_skip(j, CC_NS)
			jit_load(j, RCX, jreg(RAX))
			jit_shift_imm(j, 5, RCX, 1)
			jit_alu_imm(j, 4, jreg(RAX), 1)
			jit_op(j, 0x0B, RCX, jreg(RAX))
			jit_ins(j, 0xF2, true, true, 0x2A, x, jreg(RCX))
			jit_sd(j, 0x58, x, jreg(x))
			done := jit_skip(j, -1)
			jit_land(j, pos)
			jit_ins(j, 0xF2, true, true, 0x2A, x, jreg(RAX))
			jit_land(j, done)
			j.ents[d] = Jit_Ent{where_ = .Temp, kind = .Float, reg = x}
		}
	case .F2I:
		r := jit_temp(j, false)
		jit_ins(j, 0xF2, true, true, 0x2C, r, jit_opnd(j, sp - 1)) // cvttsd2si
		j.ents[sp - 1] = Jit_Ent{where_ = .Temp, kind = .Int, reg = r}
	case .F2U:
		r := jit_temp(j, false)
		jit_to_reg(j, sp - 1, 0)
		p2p63 := jit_pool(j, transmute(u64)f64(9223372036854775808.0))
		jit_ins(j, 0x66, false, true, 0x2E, 0, p2p63)
		hi := jit_skip(j, CC_AE)
		jit_ins(j, 0xF2, true, true, 0x2C, r, jreg(0))
		done := jit_skip(j, -1)
		jit_land(j, hi)
		jit_sd(j, 0x5C, 0, p2p63)
		jit_ins(j, 0xF2, true, true, 0x2C, r, jreg(0))
		jit_mov_imm(j, RAX, 1 << 63)
		jit_op(j, 0x33, r, jreg(RAX))
		jit_land(j, done)
		j.ents[sp - 1] = Jit_Ent{where_ = .Temp, kind = .UInt, reg = r}
	case .B2I:
		j.ents[sp - 1].kind = .Int

	case .Narrow:
		s := Scalar_Kind(ins.a)
		switch s {
		case .None, .Bool, .F64:
		case .I64: j.ents[sp - 1].kind = .Int
		case .U64: j.ents[sp - 1].kind = .UInt
		case .I8, .I16, .I32, .U8, .U16, .U32:
			r := jit_own(j, sp - 1)
			#partial switch s {
			case .I8:  jit_ins(j, 0, true, true, 0xBE, r, jreg(r))
			case .I16: jit_ins(j, 0, true, true, 0xBF, r, jreg(r))
			case .I32: jit_op(j, 0x63, r, jreg(r))
			case .U8:  jit_ins(j, 0, true, true, 0xB6, r, jreg(r))
			case .U16: jit_ins(j, 0, true, true, 0xB7, r, jreg(r))
			case .U32: jit_ins(j, 0, false, false, 0x8B, r, jreg(r))
			}
			j.ents[sp - 1].kind = .UInt if is_unsigned_scalar(s) else .Int
		case .F32:
			x := jit_own(j, sp - 1)
			jit_ins(j, 0xF2, false, true, 0x5A, x, jreg(x)) // cvtsd2ss
			jit_ins(j, 0xF3, false, true, 0x5A, x, jreg(x)) // cvtss2sd
		}

	case .Jmp:
		jit_flush(j, sp)
		if t := jit_thread(j, int(ins.a)); t != pc + 1 do jit_jump(j, -1, t)
		live = false

	case .Jmp_False, .Jmp_True:
		yes, no := pc + 1, int(ins.a)
		if ins.op == .Jmp_True do yes, no = no, yes
		return jit_cond_branch(j, jit_thread(j, yes), jit_thread(j, no), pc + 1)

	case .Assert:
		jit_test_top(j)
		jit_trap_if(j, CC_E, pc, "assertion failed")
		pop(&j.ents)

	case .Missing_Ret:
		jit_trap_jmp(j, pc, fmt.tprintf("function '%s' reached its end without returning a value", f.name))
		live = false

	case .Ret, .Ret_Void:
		if ins.op == .Ret do jit_to_reg(j, sp - 1, 0) // rax or xmm0
		for x, i in j.fsaved do jit_sd(j, 0x10, x, jmem(RSP, j.fsave_at + 8 * i))
		if j.frame > 0 do jit_alu_imm(j, 0, jreg(RSP), j.frame)
		#reverse for r in j.saved {
			if r >= 8 do jit_u8(j, 0x41)
			jit_u8(j, 0x58 + u8(r & 7))
		}
		if !j.aot && j.an.has_call {
			jit_ins(j, 0, false, false, 0x83, 0, jctx(offset_of(Jit_Ctx, depth)))
			jit_u8(j, 1)
		}
		jit_u8(j, 0xC3)
		live = false

	case .Call:
		g := j.prog.funcs[ins.a]
		if g.native == nil {
			jit_call(j, g, pc)
		} else {
			jit_emit_builtin(j, g.native)
		}

	case:
		unreachable() // jit_scan let through something this doesn't handle
	}
	return
}

@(private)
jit_alu :: proc(j: ^Jit, digit: int, commutes: bool) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	if commutes && j.ents[a].where_ != .Temp && (j.ents[b].where_ == .Temp || j.ents[a].where_ == .Imm) {
		jit_swap_operands(j)
	}
	reg := jit_own(j, a)
	e := j.ents[b]
	if e.where_ == .Imm && jit_fits32(e.bits) {
		jit_alu_imm(j, digit, jreg(reg), int(i64(e.bits)))
	} else {
		jit_op(j, u8(8 * digit + 3), reg, jit_opnd(j, b, RAX))
	}
	pop(&j.ents)
}

// Swaps the top two. A spill slot belongs to a depth, so a spilled entry is
// loaded first. The result keeps the left operand's kind, so kinds stay put.
@(private)
jit_swap_operands :: proc(j: ^Jit) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	if j.ents[a].where_ == .Spill do jit_own(j, a)
	if j.ents[b].where_ == .Spill do jit_own(j, b)
	if j.ents[a].where_ == .Spill do return // loading b pushed a out again
	j.ents[a], j.ents[b] = j.ents[b], j.ents[a]
	j.ents[a].kind, j.ents[b].kind = j.ents[b].kind, j.ents[a].kind
}

@(private)
jit_mul :: proc(j: ^Jit) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	if j.ents[a].where_ != .Temp && (j.ents[b].where_ == .Temp || j.ents[a].where_ == .Imm) do jit_swap_operands(j)
	reg := jit_own(j, a)
	e := j.ents[b]
	if e.where_ == .Imm && jit_fits32(e.bits) {
		jit_op(j, 0x69, reg, jreg(reg))
		jit_i32(j, int(i64(e.bits)))
	} else {
		jit_ins(j, 0, true, true, 0xAF, reg, jit_opnd(j, b, RAX))
	}
	pop(&j.ents)
}

@(private)
jit_shift :: proc(j: ^Jit, digit: int) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	reg := jit_own(j, a)
	if e := j.ents[b]; e.where_ == .Imm {
		if n := int(e.bits & 63); n != 0 do jit_shift_imm(j, digit, reg, n)
	} else {
		jit_to_reg(j, b, RCX)
		jit_op(j, 0xD3, digit, jreg(reg)) // by cl, which counts modulo 64
	}
	pop(&j.ents)
}

@(private)
jit_div :: proc(j: ^Jit, pc: int, signed, mod: bool) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	kind := j.ents[a].kind
	e := j.ents[b]
	done :: proc(j: ^Jit, kind: Jit_Kind, from: int) {
		pop(&j.ents)
		pop(&j.ents)
		reg := jit_temp(j, false)
		jit_load(j, reg, jreg(from))
		jit_push_temp(j, kind, reg)
	}

	// A power of two (the ones whose mask fits an imm32).
	if e.where_ == .Imm && signed && e.bits >= 2 && e.bits <= 1 << 30 && e.bits & (e.bits - 1) == 0 {
		k := 0
		for u64(1) << uint(k) != e.bits do k += 1
		jit_to_reg(j, a, RAX)
		jit_u8(j, 0x48, 0x99)            // cqo
		jit_shift_imm(j, 5, RDX, 64 - k) // rounds negative numbers towards zero
		jit_op(j, 0x03, RAX, jreg(RDX))
		if mod {
			jit_alu_imm(j, 4, jreg(RAX), int(e.bits) - 1)
			jit_op(j, 0x2B, RAX, jreg(RDX))
		} else {
			jit_shift_imm(j, 7, RAX, k)
		}
		done(j, kind, RAX)
		return
	}

	jit_to_reg(j, b, RCX)
	jit_to_reg(j, a, RAX)
	if e.where_ != .Imm || e.bits == 0 {
		jit_op(j, 0x85, RCX, jreg(RCX))
		jit_trap_if(j, CC_E, pc, "integer modulo by zero" if mod else "integer division by zero")
	}
	// Dividing 32-bit numbers is much faster on many CPUs.
	jit_load(j, RDX, jreg(RAX))
	jit_op(j, 0x0B, RDX, jreg(RCX))
	jit_shift_imm(j, 5, RDX, 32)
	big := jit_skip(j, CC_NE)
	jit_u8(j, 0x31, 0xD2, 0xF7, 0xF1) // xor edx, edx; div ecx
	end := jit_skip(j, -1)
	jit_land(j, big)
	if signed {
		// The smallest int divided by -1 would fault.
		jit_alu_imm(j, 7, jreg(RCX), -1)
		normal := jit_skip(j, CC_NE)
		if mod do jit_u8(j, 0x31, 0xD2)
		else do jit_op(j, 0xF7, 3, jreg(RAX))
		end2 := jit_skip(j, -1)
		jit_land(j, normal)
		jit_u8(j, 0x48, 0x99)
		jit_op(j, 0xF7, 7, jreg(RCX))
		jit_land(j, end2)
	} else {
		jit_u8(j, 0x31, 0xD2)
		jit_op(j, 0xF7, 6, jreg(RCX))
	}
	jit_land(j, end)
	done(j, kind, RDX if mod else RAX)
}

@(private)
jit_farith :: proc(j: ^Jit, op: u8) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	x := jit_own(j, a)
	jit_sd(j, op, x, jit_opnd(j, b))
	pop(&j.ents)
}

// Sets the flags from the bool on top: "equal" means false.
@(private)
jit_test_top :: proc(j: ^Jit) {
	o := jit_opnd(j, len(j.ents) - 1, RAX)
	if o.kind == .Reg do jit_op(j, 0x85, o.reg, o)
	else do jit_alu_imm(j, 7, o, 0)
}

// Pops the bool on top and branches on it. `after` is the next one to emit.
@(private)
jit_cond_branch :: proc(j: ^Jit, yes, no, after: int) -> (next: int, live: bool) {
	jit_flush(j, len(j.ents) - 1)
	jit_test_top(j)
	pop(&j.ents)
	return after, jit_branch(j, CC_NE, yes, no, after)
}

@(private)
jit_compare :: proc(j: ^Jit, pc: int, cc: int, float, swap: bool) -> (next: int, live: bool) {
	a, b := len(j.ents) - 2, len(j.ents) - 1
	yes, no, after, branch := jit_branch_at(j, pc + 1)
	if branch do jit_flush(j, a)

	if swap do a, b = b, a
	if float {
		x := 0
		if o := jit_opnd(j, a); o.kind == .Reg do x = o.reg
		else do jit_fload(j, 0, o)
		jit_ins(j, 0x66, false, true, 0x2E, x, jit_opnd(j, b)) // ucomisd
	} else {
		o := jit_opnd(j, a, RAX)
		e := j.ents[b]
		if e.where_ == .Imm && jit_fits32(e.bits) {
			if e.bits == 0 && o.kind == .Reg && (cc == CC_E || cc == CC_NE) do jit_op(j, 0x85, o.reg, o)
			else do jit_alu_imm(j, 7, o, int(i64(e.bits)))
		} else {
			if o.kind != .Reg {
				jit_load(j, RAX, o)
				o = jreg(RAX)
			}
			jit_op(j, 0x3B, o.reg, jit_opnd(j, b, RCX))
		}
	}
	pop(&j.ents)
	pop(&j.ents)
	if branch do return after, jit_branch(j, cc, yes, no, after)

	set :: proc(j: ^Jit, cc: u8, reg: int) { jit_ins(j, 0, false, true, 0x90 | cc, 0, jreg(reg)) }
	switch cc {
	case CC_FEQ:
		set(j, CC_E, RAX)
		set(j, CC_NP, RCX)
		jit_u8(j, 0x20, 0xC8) // and al, cl
	case CC_FNE:
		set(j, CC_NE, RAX)
		set(j, CC_P, RCX)
		jit_u8(j, 0x08, 0xC8) // or al, cl
	case:
		set(j, u8(cc), RAX)
	}
	reg := jit_temp(j, false)
	jit_ins(j, 0, true, true, 0xB6, reg, jreg(RAX)) // movzx
	jit_push_temp(j, .Bool, reg)
	return pc + 1, true
}

@(private)
jit_call :: proc(j: ^Jit, g: ^Func, pc: int) {
	argc := len(g.params)
	first := len(j.ents) - argc
	// Temporaries don't survive a call. Locals do: the callee keeps their registers.
	for d in 0 ..< first do if j.ents[d].where_ == .Temp do jit_spill(j, d)
	for i in JIT_REG_ARGS ..< argc {
		jit_to_mem(j, first + i, jctx(offset_of(Jit_Ctx, args) + uintptr(8 * i)))
	}
	// Argument registers overlap the temporaries. A single temporary can simply
	// move first, as nothing else is read from a register it could overwrite.
	in_reg := min(argc, JIT_REG_ARGS)
	for float in ([2]bool{false, true}) {
		count, only := 0, -1
		for i in 0 ..< in_reg {
			e := j.ents[first + i]
			if e.where_ == .Temp && (e.kind == .Float) == float {
				count += 1
				only = i
			}
		}
		if count > 1 {
			for i in 0 ..< in_reg {
				e := j.ents[first + i]
				if e.where_ == .Temp && (e.kind == .Float) == float do jit_spill(j, first + i)
			}
			only = -1
		}
		if only >= 0 do jit_to_reg(j, first + only, only if float else JIT_ARG_REGS[only])
		for i in 0 ..< in_reg {
			if i == only || (j.ents[first + i].kind == .Float) != float do continue
			jit_to_reg(j, first + i, i if float else JIT_ARG_REGS[i])
		}
	}
	if j.aot {
		seen := make(map[int]bool, 16, context.temp_allocator)
		if jit_aot_reaches(j.prog, g.index, j.an.f.index, &seen) {
			jit_op(j, 0x3B, RSP, jctx(offset_of(Jit_Ctx, stack_limit)))
			jit_trap_if(j, CC_B, pc, "call stack overflow (too much recursion)")
		}
	}
	jit_u8(j, 0xE8)
	append(&j.call_fix, Jit_Fix{len(j.code), g.index})
	jit_i32(j, 0)
	resize(&j.ents, first)
	if g.ret.kind == .Void do return
	k := jit_kind_of_type(g.ret)
	reg := jit_temp(j, k == .Float)
	if k == .Float do jit_fload(j, reg, jreg(0))
	else do jit_load(j, reg, jreg(RAX))
	jit_push_temp(j, k, reg)
}


@(private)
jit_minmax_f64 :: proc(j: ^Jit, op: u8, x: int) {
	// x = min/max(x, xmm1), where a NaN loses to a number (matching Odin min/max).
	// SSE2 minsd/maxsd returns its second operand when either operand is NaN.
	jit_ins(j, 0x66, false, true, 0x2E, x, jreg(x)) // ucomisd x, x
	is_nan := jit_skip(j, CC_P)
	jit_sd(j, op, 1, jreg(x))                       // minsd/maxsd xmm1, x
	jit_land(j, is_nan)
	jit_fload(j, x, jreg(1))                        // movaps x, xmm1
}

@(private)
jit_emit_builtin :: proc(j: ^Jit, fn: Native_Proc) {
	sp := len(j.ents)
	switch fn {
	case native_sqrt:
		x := jit_own(j, sp - 1)
		jit_sd(j, 0x51, x, jreg(x))
	case native_abs:
		x := jit_own(j, sp - 1)
		jit_fload(j, 0, jit_pool(j, 1 << 63 - 1))
		jit_ins(j, 0, false, true, 0x54, x, jreg(0)) // andps
	case native_min:
		x := jit_own(j, sp - 2)
		jit_to_reg(j, sp - 1, 1)
		jit_minmax_f64(j, 0x5D, x)
		pop(&j.ents)
	case native_max:
		x := jit_own(j, sp - 2)
		jit_to_reg(j, sp - 1, 1)
		jit_minmax_f64(j, 0x5F, x)
		pop(&j.ents)
	case native_clamp:
		x := jit_own(j, sp - 3)
		jit_to_reg(j, sp - 2, 1)
		jit_minmax_f64(j, 0x5F, x)
		jit_to_reg(j, sp - 1, 1)
		jit_minmax_f64(j, 0x5D, x)
		pop(&j.ents)
		pop(&j.ents)
	case native_sign:
		x := jit_own(j, sp - 1)
		jit_ins(j, 0, false, true, 0x57, 0, jreg(0)) // xorps xmm0, xmm0
		jit_ins(j, 0x66, false, true, 0x2E, x, jreg(0)) // ucomisd x, xmm0
		is_pos := jit_skip(j, CC_A)
		is_nan := jit_skip(j, CC_P)
		is_zero := jit_skip(j, CC_AE)
		jit_fload(j, x, jit_pool(j, transmute(u64)f64(-1.0)))
		done1 := jit_skip(j, -1)
		jit_land(j, is_pos)
		jit_fload(j, x, jit_pool(j, transmute(u64)f64(1.0)))
		done2 := jit_skip(j, -1)
		jit_land(j, is_nan)
		jit_land(j, is_zero)
		jit_fload(j, x, jreg(0))
		jit_land(j, done1)
		jit_land(j, done2)
	case native_imin, native_imax:
		r := jit_own(j, sp - 2)
		jit_to_reg(j, sp - 1, RAX)
		jit_op(j, 0x3B, RAX, jreg(r))
		jit_ins(j, 0, true, true, 0x4C if fn == native_imin else 0x4F, r, jreg(RAX)) // cmovl / cmovg
		pop(&j.ents)
	case native_iabs:
		r := jit_own(j, sp - 1)
		jit_load(j, RAX, jreg(r))
		jit_shift_imm(j, 7, RAX, 63)
		jit_op(j, 0x33, r, jreg(RAX))
		jit_op(j, 0x2B, r, jreg(RAX))
	case:
		unreachable()
	}
}

// ---------------------------------------------------------------------------
// Shared AOT x86-64 codegen for tools/loki-c -native
// ---------------------------------------------------------------------------

// Stack a recursive AOT call chain may use (main thread has 1 MB on Windows).
AOT_STACK_LIMIT :: 512 * 1024

Aot_Target :: enum {
	Pe64,  // writes runtime error messages to stderr via kernel32 WriteFile
	Elf64, // writes runtime error messages to stderr via Linux sys_write
	Run,   // stores message pointer/length in _rt_msg/_rt_len for loki-c -run
}

Aot_Fixup :: struct {
	patch_offset: int,
	label:        string,
	extra_bytes:  int,
}

Aot_Data_Label :: struct {
	name:   string,
	offset: int,
}

Aot_Func_Info :: struct {
	name:   string,
	offset: int,
	size:   int,
}

Aot_Output :: struct {
	text:        []u8,
	data:        []u8,
	data_labels: []Aot_Data_Label,
	fixups:      []Aot_Fixup,
	funcs:       []Aot_Func_Info,
	pool_offset: int,
	pool_count:  int,
}

aot_output_destroy :: proc(o: ^Aot_Output, allocator := context.allocator) {
	delete(o.text, allocator)
	delete(o.data, allocator)
	delete(o.data_labels, allocator)
	delete(o.fixups, allocator)
	delete(o.funcs, allocator)
	o^ = {}
}

@(private)
jit_aot_reaches :: proc(prog: ^Program, from, to: int, seen: ^map[int]bool) -> bool {
	if from == to do return true
	if seen[from] do return false
	seen[from] = true
	for ins in prog.funcs[from].code {
		if ins.op == .Call && prog.funcs[ins.a].native == nil && jit_aot_reaches(prog, int(ins.a), to, seen) {
			return true
		}
	}
	return false
}

@(private)
jit_aot_format_err :: proc(prog: ^Program, f: ^Func, allocator: mem.Allocator) -> string {
	pc := f.jit_why_pc
	if pc >= 0 && pc < len(f.code) {
		ins := f.code[pc]
		if (ins.op == .Const || ins.op == .Const_Val) && f.jit_why == "not a number or bool" {
			return fmt.aprintf("native backend: function '%s' uses non-scalar constant (%v) — omit -native to build a full-Loki standalone binary",
				f.name, prog.consts[ins.a].kind, allocator = allocator)
		}
		if ins.op == .Call && f.jit_why == "calls a host function" {
			g := prog.funcs[ins.a]
			return fmt.aprintf("native backend: native function '%s' is not available in -native mode (omit -native to build a full-Loki standalone binary)",
				g.name, allocator = allocator)
		}
		line := f.lines[pc] if pc < len(f.lines) else 0
		return fmt.aprintf("native backend: function '%s' (line %d): %s (%v) — omit -native to build a full-Loki standalone binary",
			f.name, line, f.jit_why, ins.op, allocator = allocator)
	}
	return fmt.aprintf("native backend: function '%s': %s — omit -native to build a full-Loki standalone binary",
		f.name, f.jit_why, allocator = allocator)
}

// Compiles all reachable pure-compute functions in `prog` (starting from __init
// and main) into standalone x86-64 machine code using the JIT's register
// allocator, virtual stack, immediate folding, and branch fusion.
jit_compile_aot :: proc(prog: ^Program, target: Aot_Target, allocator := context.allocator) -> (out: Aot_Output, err: string) {
	main_fn, has_main := prog.func_by_name["main"]
	if !has_main || main_fn == nil {
		return {}, strings.clone("native backend: script must define main()", allocator)
	}
	if len(main_fn.params) != 0 {
		return {}, strings.clone("native backend: main() must take 0 parameters", allocator)
	}
	if main_fn.ret != nil && main_fn.ret.kind != .Void && jit_kind_of_type(main_fn.ret) == .None {
		return {}, fmt.aprintf("native backend: unsupported main() return type '%s' (use int, bool, or void)", main_fn.ret.name, allocator = allocator)
	}

	tmp := context.temp_allocator
	order := make([dynamic]int, tmp)
	visited := make(map[int]bool, 32, tmp)

	collect :: proc(prog: ^Program, fn_idx: int, visited: ^map[int]bool, order: ^[dynamic]int, allocator: mem.Allocator) -> string {
		if fn_idx < 0 || fn_idx >= len(prog.funcs) do return ""
		if visited[fn_idx] do return ""
		f := prog.funcs[fn_idx]
		if f.native != nil {
			if !jit_is_builtin(f.native) {
				return fmt.aprintf("native backend: native function '%s' is not available in -native mode (omit -native to build a full-Loki standalone binary)",
					f.name, allocator = allocator)
			}
			return ""
		}
		visited[fn_idx] = true
		append(order, fn_idx)
		for ins in f.code {
			if ins.op == .Call {
				if cerr := collect(prog, int(ins.a), visited, order, allocator); cerr != "" do return cerr
			}
		}
		return ""
	}

	run_init := prog.init != nil && len(prog.init.code) > 0
	if run_init {
		if cerr := collect(prog, prog.init.index, &visited, &order, allocator); cerr != "" do return {}, cerr
	}
	if cerr := collect(prog, main_fn.index, &visited, &order, allocator); cerr != "" do return {}, cerr

	analyses := make([]Jit_Analysis, len(order), tmp)
	for fn_idx, i in order {
		f := prog.funcs[fn_idx]
		if !jit_scan(prog, f, aot = true) {
			return {}, jit_aot_format_err(prog, f, allocator)
		}
		an, ok := jit_analyse(prog, f)
		if !ok {
			return {}, jit_aot_format_err(prog, f, allocator)
		}
		analyses[i] = an
	}

	j: Jit
	j.prog = prog
	j.aot = true
	j.code = make([dynamic]u8, 0, 4096, tmp)
	j.pool = make([dynamic]u64, tmp)
	j.pool_fix = make([dynamic]Jit_Fix, tmp)
	j.call_fix = make([dynamic]Jit_Fix, tmp)
	j.ents = make([dynamic]Jit_Ent, tmp)
	j.kinds = make([dynamic]Jit_Kind, tmp)
	j.vars = make([dynamic]Jit_Var, tmp)
	j.aot_traps = make([dynamic]Jit_Aot_Trap, tmp)

	fixups := make([dynamic]Aot_Fixup, tmp)
	funcs := make([dynamic]Aot_Func_Info, tmp)

	// --- _loki_entry (C ABI entry point, offset 0) ---
	keep := [7]int{RBX, RSI, RDI, 12, 13, 14, 15}
	push_r :: proc(j: ^Jit, r: int) {
		if r >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0x50 + u8(r & 7))
	}
	pop_r :: proc(j: ^Jit, r: int) {
		if r >= 8 do jit_u8(j, 0x41)
		jit_u8(j, 0x58 + u8(r & 7))
	}

	entry_start := len(j.code)
	push_r(&j, RBP)
	for r in keep do push_r(&j, r)
	jit_alu_imm(&j, 5, jreg(RSP), 168) // 10 * 16 + 8 -> rsp is 16-byte aligned
	for i in 0 ..< 10 do jit_ins(&j, 0, false, true, 0x11, 6 + i, jmem(RSP, 16 * i)) // movups [rsp+16i], xmm(6+i)

	// lea rbp, [rip + _aot_ctx]
	jit_u8(&j, 0x48, 0x8D, 0x2D)
	append(&fixups, Aot_Fixup{len(j.code), "_aot_ctx", 0})
	jit_i32(&j, 0)

	jit_store(&j, jctx(offset_of(Jit_Ctx, saved_rsp)), RSP)
	jit_ins(&j, 0, true, false, 0x8D, RAX, jmem(RSP, -AOT_STACK_LIMIT)) // lea rax, [rsp - AOT_STACK_LIMIT]
	jit_store(&j, jctx(offset_of(Jit_Ctx, stack_limit)), RAX)

	if run_init {
		jit_u8(&j, 0xE8)
		append(&j.call_fix, Jit_Fix{len(j.code), prog.init.index})
		jit_i32(&j, 0)
	}
	jit_u8(&j, 0xE8)
	append(&j.call_fix, Jit_Fix{len(j.code), main_fn.index})
	jit_i32(&j, 0)

	if main_fn.ret == nil || main_fn.ret.kind == .Void {
		jit_mov_imm(&j, RAX, 0)
	} else if main_fn.ret.kind == .Float {
		jit_u8(&j, 0x66, 0x48, 0x0F, 0x7E, 0xC0) // movq rax, xmm0
	}

	exit_at := len(j.code)
	for i in 0 ..< 10 do jit_ins(&j, 0, false, true, 0x10, 6 + i, jmem(RSP, 16 * i)) // movups xmm(6+i), [rsp+16i]
	jit_alu_imm(&j, 0, jreg(RSP), 168)
	#reverse for r in keep do pop_r(&j, r)
	pop_r(&j, RBP)
	jit_u8(&j, 0xC3)
	append(&funcs, Aot_Func_Info{"_loki_entry", entry_start, len(j.code) - entry_start})

	// --- Reachable user functions ---
	starts := make([]int, len(prog.funcs), tmp)
	for &an in analyses {
		f := an.f
		for len(j.code) % 16 != 0 do append(&j.code, 0x90)
		starts[f.index] = len(j.code)
		jit_emit_func(&j, &an)
		append(&funcs, Aot_Func_Info{f.name, starts[f.index], len(j.code) - starts[f.index]})
	}
	for fx in j.call_fix do jit_patch32(&j, fx.at, starts[fx.target])

	// --- Runtime error trap stubs & messages (only if any trap exists) ---
	has_traps := len(j.aot_traps) > 0
	if has_traps {
		trap_start := len(j.code)
		msg_fix := make([]int, len(j.aot_traps), tmp)
		jmp_fix := make([]int, len(j.aot_traps), tmp)
		for t, i in j.aot_traps {
			jit_patch32(&j, t.fixup_at, len(j.code))
			// lea rdx, [rip + _msg_i]
			jit_u8(&j, 0x48, 0x8D, 0x15)
			msg_fix[i] = len(j.code)
			jit_i32(&j, 0)
			// mov r8, len(msg) + 1
			jit_mov_imm(&j, 8, u64(len(t.msg) + 1))
			// jmp _loki_trap
			jit_u8(&j, 0xE9)
			jmp_fix[i] = len(j.code)
			jit_i32(&j, 0)
		}

		loki_trap_at := len(j.code)
		for at in jmp_fix do jit_patch32(&j, at, loki_trap_at)

		jit_load(&j, RSP, jctx(offset_of(Jit_Ctx, saved_rsp)))
		switch target {
		case .Pe64:
			jit_alu_imm(&j, 5, jreg(RSP), 64)
			jit_store(&j, jmem(RSP, 48), RDX)
			jit_store(&j, jmem(RSP, 56), 8)
			jit_mov_imm(&j, RCX, transmute(u64)i64(-12)) // STD_ERROR_HANDLE
			jit_u8(&j, 0xFF, 0x15)
			append(&fixups, Aot_Fixup{len(j.code), "_imp_GetStdHandle", 0})
			jit_i32(&j, 0)
			jit_load(&j, RCX, jreg(RAX))
			jit_load(&j, RDX, jmem(RSP, 48))
			jit_load(&j, 8, jmem(RSP, 56))
			jit_ins(&j, 0, true, false, 0x8D, 9, jmem(RSP, 40)) // lea r9, [rsp + 40]
			jit_op(&j, 0xC7, 0, jmem(RSP, 32))
			jit_i32(&j, 0)
			jit_u8(&j, 0xFF, 0x15)
			append(&fixups, Aot_Fixup{len(j.code), "_imp_WriteFile", 0})
			jit_i32(&j, 0)
			jit_alu_imm(&j, 0, jreg(RSP), 64)
		case .Elf64:
			jit_load(&j, RSI, jreg(RDX))
			jit_load(&j, RDX, jreg(8))
			jit_mov_imm(&j, RDI, 2)
			jit_mov_imm(&j, RAX, 1)
			jit_u8(&j, 0x0F, 0x05) // syscall
		case .Run:
			jit_u8(&j, 0x48, 0x89, 0x15) // mov [rip + _rt_msg], rdx
			append(&fixups, Aot_Fixup{len(j.code), "_rt_msg", 0})
			jit_i32(&j, 0)
			jit_u8(&j, 0x4C, 0x89, 0x05) // mov [rip + _rt_len], r8
			append(&fixups, Aot_Fixup{len(j.code), "_rt_len", 0})
			jit_i32(&j, 0)
		}
		jit_mov_imm(&j, RAX, 1)
		jit_u8(&j, 0xE9)
		exit_jmp := len(j.code)
		jit_i32(&j, 0)
		jit_patch32(&j, exit_jmp, exit_at)
		append(&funcs, Aot_Func_Info{"_loki_trap", trap_start, len(j.code) - trap_start})

		for t, i in j.aot_traps {
			jit_patch32(&j, msg_fix[i], len(j.code))
			append(&j.code, ..transmute([]u8)t.msg)
			append(&j.code, '\n')
		}
	}

	// --- Float constant pool ---
	pool_at := len(j.code)
	if len(j.pool) > 0 {
		for len(j.code) % 8 != 0 do append(&j.code, 0x90)
		pool_at = len(j.code)
		for fx in j.pool_fix do jit_patch32(&j, fx.at, pool_at + 8 * fx.target)
		for x in j.pool {
			for b in 0 ..< uint(8) do append(&j.code, u8(x >> (8 * b)))
		}
	}

	// --- .data section: _aot_ctx + globals + target runtime slots ---
	data_labels := make([dynamic]Aot_Data_Label, tmp)
	append(&data_labels, Aot_Data_Label{"_aot_ctx", 0})
	data_size := size_of(Jit_Ctx) + len(prog.globals) * 8
	if has_traps {
		switch target {
		case .Pe64:
			append(&data_labels, Aot_Data_Label{"_imp_GetStdHandle", data_size})
			data_size += 8
			append(&data_labels, Aot_Data_Label{"_imp_WriteFile", data_size})
			data_size += 8
		case .Run:
			append(&data_labels, Aot_Data_Label{"_rt_msg", data_size})
			data_size += 8
			append(&data_labels, Aot_Data_Label{"_rt_len", data_size})
			data_size += 8
		case .Elf64:
		}
	}

	out.text = make([]u8, len(j.code), allocator)
	copy(out.text, j.code[:])
	out.data = make([]u8, data_size, allocator) // zero-initialized
	out.data_labels = make([]Aot_Data_Label, len(data_labels), allocator)
	copy(out.data_labels, data_labels[:])
	out.fixups = make([]Aot_Fixup, len(fixups), allocator)
	copy(out.fixups, fixups[:])
	out.funcs = make([]Aot_Func_Info, len(funcs), allocator)
	copy(out.funcs, funcs[:])
	out.pool_offset = pool_at
	out.pool_count = len(j.pool)
	return out, ""
}
