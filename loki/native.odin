// loki-c -native: any Loki program to x86-64, ahead of time.
//
// It takes the types from infer.odin and builds on the JIT (jit.odin): numbers
// and bools are handled by jit_emit_ins, in registers, with the same calling
// convention. Every other value (kind Ref) is a Value in the VM's stack. r15 is
// the running function's base there; native_run.odin has the runtime's side.
//
// On the compile-time stack a Ref can also be borrowed: Var (still in a local),
// Glob (still in a global), Const, or Loan (copied to its slot, but not
// counted). So `a[i].pos.x` touches no reference count. nat_own turns one into
// a Slot, which owns a reference. A borrowed value mustn't outlive what it was
// borrowed from:
//   - a local that changes detaches the entries that refer to it
//   - nat_save, before anything that can run other code, write to an object or
//     free one, makes owners of all Loans and Globs
//
// Calls: arguments that are Refs are owned Slots, which are the callee's first
// locals; numbers are in registers as in the JIT, and from the seventh on in the
// payload of their slot. The caller moves r15. A Ref result is in the callee's
// slot 0. Every function also has an entry for arguments that are all in slots,
// just before the normal one, for calls through values and from the VM.
package loki

import "core:fmt"
import "core:slice"

@(private) NB :: 15 // the base register
@(private) NAT_ARGS_OUT :: 48 // for helpers: 32 bytes they may use, and arguments 5 and 6
@(private) VALUE :: size_of(Value)
@(private) PAYLOAD :: int(offset_of(Value, u))
#assert(offset_of(Value, kind) == 0 && VALUE == 24 && PAYLOAD == 16)

// How a type's values are counted.
@(private)
Nat_Class :: enum u8 {
	None, // not at all
	Obj,  // the payload is an object or nil
	Any,  // depends on the kind
}

@(private)
Nat_Pad :: struct { // stops with an error, out of the way of the normal code
	at:    int, // of the jump to it
	err:   Nat_Error,
	x:     int,
	pc:    int,
	lives: i32,
	count: i32,
}

@(private)
Nat_Edge :: struct { // a jump to a block that expects other kinds
	at:     int,
	target: int,
	locals: []Jit_Kind,
	stack:  []Jit_Kind,
}

@(private)
Nat :: struct {
	tp:    ^TP_Program,
	pure:  []bool, // functions that never use r15
	out:   ^Nat_Program,
	sites: [dynamic]Nat_Site,
	lives: [dynamic]u16,
	release: int, // code offset of the subroutine

	// the function being emitted
	an:     ^TP_Func_Analysis,
	index:  int,
	nl:     int,             // slots of locals; one more than n_locals for a lambda with captures
	types:  [dynamic]^Type,  // after the current instruction: locals, then the stack
	now:    [dynamic]^Type,  // before it
	class:  []Nat_Class,     // of what a local slot may own
	held:   []bool,          // whether a local slot holds Refs at all
	pads:   [dynamic]Nat_Pad,
	edges:  [dynamic]Nat_Edge,
	depth:  int,
	calls:  bool,
}

@(private)
nat_class :: proc(t: ^Type) -> Nat_Class {
	if t == nil do return .None
	#partial switch t.kind {
	case .Interface, .Result: return .Any
	case .String, .Binary, .Slice, .Map, .Func, .Queue, .Table: return .Obj
	case .Struct, .Fixed_Array: return .None if t.is_value && t.layout == .Inline else .Obj
	}
	return .None
}

@(private)
nat_error_of :: proc(what: string) -> Nat_Error {
	switch what {
	case "integer division by zero": return .Div_Zero
	case "integer modulo by zero":   return .Mod_Zero
	case "assertion failed":         return .Assertion
	}
	return .No_Return
}

// Compiles everything that can be reached. The bytecode isn't needed after this.
nat_compile :: proc(prog: ^Program, tests: bool) -> (out: Nat_Program, err: string) {
	when !JIT_SUPPORTED do return {}, "native code needs x86-64"
	alloc := context.temp_allocator
	tp, terr := tp_analyze_program(prog, tests, alloc)
	if terr != "" do return {}, terr

	n: Nat
	n.tp = &tp
	n.out = &out
	n.sites = make([dynamic]Nat_Site, alloc)
	n.lives = make([dynamic]u16, alloc)
	n.pads = make([dynamic]Nat_Pad, alloc)
	n.edges = make([dynamic]Nat_Edge, alloc)
	n.types = make([dynamic]^Type, alloc)
	n.now = make([dynamic]^Type, alloc)
	n.pure = make([]bool, len(prog.funcs), alloc)
	for i in tp.order do n.pure[i] = len(prog.funcs[i].params) <= JIT_REG_ARGS && jit_scan(prog, prog.funcs[i])
	for changed := true; changed; {
		changed = false
		for i in tp.order {
			if !n.pure[i] do continue
			for ins in prog.funcs[i].code {
				if ins.op != .Call || prog.funcs[ins.a].native != nil || n.pure[ins.a] do continue
				n.pure[i] = false
				changed = true
				break
			}
		}
	}

	j: Jit
	j.prog = prog
	j.nat = &n
	j.spill_at = NAT_ARGS_OUT
	j.code = make([dynamic]u8, 0, 64 * 1024, alloc)
	j.pool = make([dynamic]u64, alloc)
	j.pool_fix = make([dynamic]Jit_Fix, alloc)
	j.call_fix = make([dynamic]Jit_Fix, alloc)
	j.ents = make([dynamic]Jit_Ent, alloc)
	j.kinds = make([dynamic]Jit_Kind, alloc)
	j.vars = make([dynamic]Jit_Var, alloc)
	out.funcs = make([]Nat_Func, len(tp.order), alloc)
	nat_emit_thunk(&j)

	starts := make([]int, len(prog.funcs), alloc)
	for i, k in tp.order {
		for len(j.code) % 16 != 0 do append(&j.code, 0x90)
		n.index = k
		n.an = tp.analyses[i]
		out.funcs[k].func = prog.funcs[i]
		out.funcs[k].entry = len(j.code)
		starts[i] = nat_emit_func(&j, prog.funcs[i])
		out.funcs[k].size = len(j.code) - out.funcs[k].entry
	}
	for fx in j.call_fix do jit_patch32(&j, fx.at, starts[fx.target])
	for len(j.code) % 8 != 0 do append(&j.code, 0x90)
	pool_at := len(j.code)
	for fx in j.pool_fix do jit_patch32(&j, fx.at, pool_at + 8 * fx.target)
	for x in j.pool do for b in 0 ..< uint(8) do append(&j.code, u8(x >> (8 * b)))

	j.an = nil
	slice.sort_by(n.sites[:], proc(a, b: Nat_Site) -> bool { return a.ret < b.ret })
	out.text, out.sites, out.lives, out.tests = j.code[:], n.sites[:], n.lives[:], tests
	return out, ""
}

// --- small pieces ----------------------------------------------------------------------

// A place in slot number `slot` of the frame.
@(private)
nslot :: #force_inline proc(slot: int, off := 0) -> Jit_Opnd { return jmem(NB, slot * VALUE + off) }

@(private)
nplus :: #force_inline proc(m: Jit_Opnd, off: int) -> Jit_Opnd {
	m := m
	m.disp += off
	return m
}

@(private)
nat_lea :: proc(j: ^Jit, reg: int, m: Jit_Opnd) { jit_ins(j, 0, true, false, 0x8D, reg, m) }

// mov qword m, v (sign-extended)
@(private)
nat_mov_mem_imm :: proc(j: ^Jit, m: Jit_Opnd, v: int) {
	jit_op(j, 0xC7, 0, m)
	jit_i32(j, v)
}

@(private)
nat_cmp_byte :: proc(j: ^Jit, m: Jit_Opnd, v: int) {
	jit_ins(j, 0, false, false, 0x80, 7, m)
	jit_u8(j, u8(v))
}

// Copies a whole Value, through rax (last, so it can be the source's base) and xmm0.
@(private)
nat_copy :: proc(j: ^Jit, dst, src: Jit_Opnd) {
	jit_ins(j, 0, false, true, 0x10, 0, src) // movups
	jit_load(j, RAX, nplus(src, 16))
	jit_ins(j, 0, false, true, 0x11, 0, dst)
	jit_store(j, nplus(dst, 16), RAX)
}

@(private)
nat_clear :: proc(j: ^Jit, slot: int) {
	nat_mov_mem_imm(j, nslot(slot), 0)
	nat_mov_mem_imm(j, nslot(slot, PAYLOAD), 0)
}

@(private)
NAT_REF_KINDS :: 1 << uint(Value_Kind.Str) | 1 << uint(Value_Kind.Bin) | 1 << uint(Value_Kind.Slice) | 1 << uint(Value_Kind.Struct) |
	1 << uint(Value_Kind.Pod) | 1 << uint(Value_Kind.Map) | 1 << uint(Value_Kind.Func) | 1 << uint(Value_Kind.Queue) | 1 << uint(Value_Kind.Err)

// Skips what follows if the kind in `reg` has no object. Uses rcx.
@(private)
nat_skip_if_plain :: proc(j: ^Jit, reg: int) -> int {
	jit_u8(j, 0xB9)
	jit_i32(j, NAT_REF_KINDS)
	jit_ins(j, 0, false, true, 0xA3, reg, jreg(RCX)) // bt ecx, reg
	return jit_skip(j, CC_AE)
}

// Counts one more reference for the Value at m. Uses rax and rcx.
@(private)
nat_retain :: proc(j: ^Jit, m: Jit_Opnd, class: Nat_Class) {
	if class == .None do return
	plain := -1
	if class == .Any {
		jit_ins(j, 0, false, true, 0xB6, RAX, m)
		plain = nat_skip_if_plain(j, RAX)
	}
	jit_load(j, RAX, nplus(m, PAYLOAD))
	jit_op(j, 0x85, RAX, jreg(RAX))
	null := jit_skip(j, CC_E)
	jit_ins(j, 0, false, false, 0x83, 7, jmem(RAX, int(offset_of(Obj, rc))))
	jit_u8(j, 0)
	immortal := jit_skip(j, CC_L)
	jit_ins(j, 0, false, false, 0xFF, 0, jmem(RAX, int(offset_of(Obj, rc))))
	jit_ins(j, 0, false, false, 0xC6, 0, jmem(RAX, int(offset_of(Obj, color))))
	jit_u8(j, u8(Color.Black))
	jit_land(j, immortal)
	jit_land(j, null)
	if plain >= 0 do jit_land(j, plain)
}

@(private)
nat_call_release :: proc(j: ^Jit) {
	jit_u8(j, 0xE8)
	jit_i32(j, 0)
	jit_patch32(j, len(j.code) - 4, j.nat.release)
}

// Releases the Value at m. Temporaries don't survive this.
@(private)
nat_release :: proc(j: ^Jit, m: Jit_Opnd, class: Nat_Class) {
	if class == .None do return
	plain := -1
	if class == .Any {
		jit_ins(j, 0, false, true, 0xB6, RAX, m)
		plain = nat_skip_if_plain(j, RAX)
	}
	jit_load(j, RDX, nplus(m, PAYLOAD))
	jit_op(j, 0x85, RDX, jreg(RDX))
	null := jit_skip(j, CC_E)
	nat_call_release(j)
	jit_land(j, null)
	if plain >= 0 do jit_land(j, plain)
}

// The static type and counting of entry d. A number that was put into a slot
// still has its number type, so it isn't counted.
@(private)
nat_type :: #force_inline proc(j: ^Jit, d: int) -> ^Type { return j.nat.now[j.an.f.n_locals + d] }
@(private)
nat_ent_class :: #force_inline proc(j: ^Jit, d: int) -> Nat_Class { return nat_class(nat_type(j, d)) }
@(private)
nat_at :: #force_inline proc(j: ^Jit, d: int, off := 0) -> Jit_Opnd { return nslot(j.nat.nl + d, off) }

// Where the Value of Ref entry d is. May use rax.
@(private)
nat_addr :: proc(j: ^Jit, d: int) -> Jit_Opnd {
	e := j.ents[d]
	#partial switch e.where_ {
	case .Slot, .Loan: return nat_at(j, d)
	case .Var:         return nslot(e.reg)
	case .Glob:
		jit_load(j, RAX, jctx(offset_of(Nat_Ctx, globals)))
		return jmem(RAX, e.reg * VALUE)
	case .Const:
		if e.reg < 0 do return jctx(offset_of(Nat_Ctx, null))
		jit_load(j, RAX, jctx(offset_of(Nat_Ctx, consts)))
		return jmem(RAX, e.reg * VALUE)
	}
	unreachable()
}

@(private)
nat_value_kind :: proc(k: Jit_Kind) -> int {
	#partial switch k {
	case .Int:   return int(Value_Kind.Int)
	case .UInt:  return int(Value_Kind.UInt)
	case .Float: return int(Value_Kind.Float)
	case .Bool:  return int(Value_Kind.Bool)
	}
	unreachable()
}

// Makes entry d a whole Value in its own slot that owns a reference. Uses rax, rcx, xmm0.
@(private)
nat_own :: proc(j: ^Jit, d: int) {
	e := j.ents[d]
	at := nat_at(j, d)
	if e.kind != .Ref {
		jit_to_mem(j, d, nplus(at, PAYLOAD))
		nat_mov_mem_imm(j, at, nat_value_kind(e.kind))
	} else {
		#partial switch e.where_ {
		case .Slot: return
		case .Loan: nat_retain(j, at, nat_ent_class(j, d))
		case .Const:
			nat_copy(j, at, nat_addr(j, d)) // constants aren't counted
		case:
			nat_copy(j, at, nat_addr(j, d))
			nat_retain(j, at, nat_ent_class(j, d))
		}
	}
	j.ents[d] = Jit_Ent{where_ = .Slot, kind = .Ref}
}

// Before anything that runs other code or may free something.
@(private)
nat_save :: proc(j: ^Jit) {
	for d in 0 ..< len(j.ents) {
		e := j.ents[d]
		if e.where_ == .Loan || e.where_ == .Glob do nat_own(j, d)
		else if e.where_ == .Temp do jit_spill(j, d)
	}
}

// Before a helper that only reads and allocates: borrowed values may stay so.
@(private)
nat_spill :: proc(j: ^Jit) {
	for d in 0 ..< len(j.ents) do if j.ents[d].where_ == .Temp do jit_spill(j, d)
}

// Local `slot` is about to change.
@(private)
nat_detach :: proc(j: ^Jit, slot: int) {
	for d in 0 ..< len(j.ents) {
		if e := j.ents[d]; e.where_ == .Var && e.kind == .Ref && e.reg == slot do nat_own(j, d)
	}
}

// Gives up what entry d owns; the caller removes the entry. After nat_save.
@(private)
nat_drop :: proc(j: ^Jit, d: int) {
	if e := j.ents[d]; e.kind == .Ref && e.where_ == .Slot do nat_release(j, nat_at(j, d), nat_ent_class(j, d))
}

@(private)
nat_owned :: proc(j: ^Jit, d: int) -> bool {
	e := j.ents[d]
	return e.kind == .Ref && e.where_ == .Slot && nat_ent_class(j, d) != .None
}

@(private)
nat_push_slot :: proc(j: ^Jit, where_ := Jit_Ent_Kind.Slot) {
	append(&j.ents, Jit_Ent{where_ = where_, kind = .Ref})
}

// The payload at m, of a number, in a new temporary on the stack.
@(private)
nat_push_payload :: proc(j: ^Jit, m: Jit_Opnd, k: Jit_Kind) {
	reg := jit_temp(j, k == .Float)
	#partial switch k {
	case .Float: jit_fload(j, reg, m)
	case .Bool:  jit_ins(j, 0, true, true, 0xB6, reg, m)
	case:        jit_load(j, reg, m)
	}
	jit_push_temp(j, k, reg)
}

// The same for a number in packed memory, at its declared size.
@(private)
nat_push_packed :: proc(j: ^Jit, m: Jit_Opnd, t: ^Type) {
	k := nat_kind(t)
	if k == .Float {
		x := jit_temp(j, true)
		if t.scalar == .F32 do jit_ins(j, 0xF3, false, true, 0x5A, x, m) // cvtss2sd
		else do jit_fload(j, x, m)
		jit_push_temp(j, k, x)
		return
	}
	r := jit_temp(j, false)
	size, signed := t.byte_size, k != .UInt && k != .Bool
	if t.kind == .Enum do size = 8
	switch size {
	case 1: jit_ins(j, 0, true, true, 0xBE if signed else 0xB6, r, m)
	case 2: jit_ins(j, 0, true, true, 0xBF if signed else 0xB7, r, m)
	case 4:
		if signed do jit_op(j, 0x63, r, m)
		else do jit_ins(j, 0, false, false, 0x8B, r, m)
	case: jit_load(j, r, m)
	}
	jit_push_temp(j, k, r)
}

// Number entry d to packed memory. Uses rcx and xmm0.
@(private)
nat_store_packed :: proc(j: ^Jit, m: Jit_Opnd, t: ^Type, d: int) {
	if j.ents[d].kind == .Float {
		if t.scalar == .F32 {
			jit_ins(j, 0xF2, false, true, 0x5A, 0, jit_opnd(j, d)) // cvtsd2ss
			jit_ins(j, 0xF3, false, true, 0x11, 0, m)
		} else {
			jit_to_reg(j, d, 0)
			jit_sd(j, 0x11, 0, m)
		}
		return
	}
	jit_to_reg(j, d, RCX)
	switch t.byte_size if t.kind != .Enum else 8 {
	case 1: jit_ins(j, 0, false, false, 0x88, RCX, m)
	case 2: jit_ins(j, 0x66, false, false, 0x89, RCX, m)
	case 4: jit_ins(j, 0, false, false, 0x89, RCX, m)
	case:   jit_store(j, m, RCX)
	}
}

// Entry d to the Value at m in an object or global, whose old value is released.
// m can use rax and rdx. If d is a Ref, or m can hold one, this comes after nat_save.
@(private)
nat_store_value :: proc(j: ^Jit, m: Jit_Opnd, t: ^Type, d: int) {
	e := j.ents[d]
	if e.kind != .Ref {
		if e.kind == .Float {
			jit_to_reg(j, d, 0)
			jit_sd(j, 0x11, 0, nplus(m, PAYLOAD))
		} else {
			jit_to_reg(j, d, RCX)
			jit_store(j, nplus(m, PAYLOAD), RCX)
		}
		nat_mov_mem_imm(j, m, nat_value_kind(e.kind))
		return
	}
	class := nat_class(t)
	to := jmem(8, 0)
	nat_lea(j, 8, m)
	if class != .None do jit_load(j, 9, nplus(to, PAYLOAD))
	if class == .Any do jit_ins(j, 0, false, true, 0xB6, 10, to)
	nat_copy(j, to, nat_addr(j, d))
	if e.where_ != .Slot && e.where_ != .Const do nat_retain(j, to, nat_ent_class(j, d))
	if class == .None do return
	plain := nat_skip_if_plain(j, 10) if class == .Any else -1
	jit_op(j, 0x85, 9, jreg(9))
	null := jit_skip(j, CC_E)
	jit_load(j, RDX, jreg(9))
	nat_call_release(j)
	jit_land(j, null)
	if plain >= 0 do jit_land(j, plain)
}

// --- calls out of the code, and errors ----------------------------------------------------

@(private)
nat_lives :: proc(j: ^Jit, upto: int) -> (first, count: i32) {
	n := j.nat
	first = i32(len(n.lives))
	for d in 0 ..< upto do if nat_owned_slot(j, d) do append(&n.lives, u16(n.nl + d))
	return first, i32(len(n.lives)) - first
}
@(private)
nat_owned_slot :: #force_inline proc(j: ^Jit, d: int) -> bool { return j.ents[d].kind == .Ref && j.ents[d].where_ == .Slot }

// Describes the call that was just emitted. The entries below `upto` stay the frame's.
@(private)
nat_site_here :: proc(j: ^Jit, pc: int, upto: int, delta := 0) {
	first, count := nat_lives(j, upto)
	nat_add_site(j, pc, j.nat.nl + upto, delta, first, count)
}

@(private)
nat_add_site :: proc(j: ^Jit, pc, floor, delta: int, first, count: i32) {
	f := j.an.f
	append(&j.nat.sites, Nat_Site{
		ret = i32(len(j.code)), func = i32(j.nat.index), line = f.lines[pc] if pc >= 0 && pc < len(f.lines) else 0,
		delta = i32(delta), floor = i32(floor), lives = first, count = count,
	})
}

// rdx, r8, r9 and [rsp + 32...] hold the other arguments.
@(private)
nat_call_helper :: proc(j: ^Jit, h: Nat_Helper) {
	jit_load(j, RCX, jreg(RBP))
	jit_store(j, jctx(offset_of(Nat_Ctx, last_sp)), RSP)
	jit_ins(j, 0, false, false, 0xFF, 2, jctx(offset_of(Nat_Ctx, helpers) + uintptr(h) * 8))
}

// Gives up if the helper returned 0: it has cleaned up already.
@(private)
nat_check :: proc(j: ^Jit) {
	jit_ins(j, 0, false, false, 0x85, RAX, jreg(RAX))
	jit_u8(j, 0x0F, 0x84)
	jit_i32(j, 0)
	jit_patch32(j, len(j.code) - 4, j.trap)
}

// Stops with an error on a condition (cc < 0: always). For .Index, rdx and rcx
// hold the index and the length.
@(private)
nat_trap :: proc(j: ^Jit, cc: int, pc: int, err: Nat_Error, x := 0) {
	if cc < 0 do jit_u8(j, 0xE9)
	else do jit_u8(j, 0x0F, 0x80 | u8(cc))
	first, count := nat_lives(j, len(j.ents))
	append(&j.nat.pads, Nat_Pad{len(j.code), err, x, pc, first, count})
	jit_i32(j, 0)
}

@(private)
nat_emit_pads :: proc(j: ^Jit) {
	for p in j.nat.pads {
		jit_patch32(j, p.at, len(j.code))
		if p.err == .Index {
			jit_load(j, 9, jreg(RCX))
			jit_load(j, 8, jreg(RDX))
		} else {
			jit_mov_imm(j, 8, u64(p.x))
		}
		jit_mov_imm(j, RDX, u64(p.err))
		nat_call_helper(j, .Raise)
		nat_add_site(j, p.pc, 0, 0, p.lives, p.count)
		jit_u8(j, 0xE9)
		jit_i32(j, 0)
		jit_patch32(j, len(j.code) - 4, j.trap)
	}
	clear(&j.nat.pads)
}

// --- blocks that expect other kinds ----------------------------------------------------------

@(private)
nat_differs :: proc(have, want: Jit_Kind) -> bool { return want == .Ref && have != .Ref && have != .None }

// Called when a jump's opcode has been emitted. If the target expects a Value
// where there is a number now, the jump goes through code that makes it one.
@(private)
nat_edge :: proc(j: ^Jit, target: int) -> bool {
	f := j.an.f
	st := j.an.states[target]
	differs := false
	for k, i in st[:f.n_locals] do differs |= nat_differs(j.kinds[i], k)
	assert(len(st) - f.n_locals == len(j.ents))
	for k, d in st[f.n_locals:] do differs |= nat_differs(j.ents[d].kind, k)
	if !differs do return false
	e := Nat_Edge{at = len(j.code), target = target}
	e.locals = slice.clone(j.kinds[:], context.temp_allocator)
	e.stack = make([]Jit_Kind, len(j.ents), context.temp_allocator)
	for x, d in j.ents do e.stack[d] = x.kind
	append(&j.nat.edges, e)
	jit_i32(j, 0)
	return true
}

@(private)
nat_convert :: proc(j: ^Jit, target: int, locals, stack: []Jit_Kind) {
	n_locals := j.an.f.n_locals
	put :: proc(j: ^Jit, slot: int, from: Jit_Opnd, k: Jit_Kind) {
		if from.kind == .Reg && k == .Float {
			jit_sd(j, 0x11, from.reg, nslot(slot, PAYLOAD))
		} else {
			r := from.reg
			if from.kind != .Reg {
				jit_load(j, RAX, from)
				r = RAX
			}
			jit_store(j, nslot(slot, PAYLOAD), r)
		}
		nat_mov_mem_imm(j, nslot(slot), nat_value_kind(k))
	}
	for want, i in j.an.states[target] {
		if i < n_locals {
			if nat_differs(locals[i], want) do put(j, i, jit_var_opnd(j, i, locals[i]), locals[i])
		} else if d := i - n_locals; nat_differs(stack[d], want) {
			put(j, j.nat.nl + d, jmem(RSP, j.spill_at + 8 * d), stack[d])
		}
	}
}

// --- functions ------------------------------------------------------------------------------

@(private)
nat_push_reg :: proc(j: ^Jit, r: int) {
	if r >= 8 do jit_u8(j, 0x41)
	jit_u8(j, 0x50 + u8(r & 7))
}
@(private)
nat_pop_reg :: proc(j: ^Jit, r: int) {
	if r >= 8 do jit_u8(j, 0x41)
	jit_u8(j, 0x58 + u8(r & 7))
}

// A Nat_Thunk, where failing functions end up too, and the release subroutine.
@(private)
nat_emit_thunk :: proc(j: ^Jit) {
	keep := [8]int{RBP, RBX, RSI, RDI, 12, 13, 14, 15}
	j.nat.out.thunk = len(j.code)
	for r in keep do nat_push_reg(j, r)
	jit_alu_imm(j, 5, jreg(RSP), 168 + 32)
	for i in 0 ..< 10 do jit_ins(j, 0, false, true, 0x11, 6 + i, jmem(RSP, 32 + 16 * i)) // movups
	jit_load(j, RBP, jreg(RCX))
	jit_load(j, NB, jreg(8))
	jit_store(j, jctx(offset_of(Nat_Ctx, closure)), 9)
	jit_store(j, jctx(offset_of(Nat_Ctx, saved_rsp)), RSP)
	jit_u8(j, 0xFF, 0xD2) // call rdx
	j.nat.out.thunk_ret = len(j.code)
	jit_sd(j, 0x11, 0, jctx(offset_of(Nat_Ctx, fret)))
	exit_at := len(j.code)
	for i in 0 ..< 10 do jit_ins(j, 0, false, true, 0x10, 6 + i, jmem(RSP, 32 + 16 * i))
	jit_alu_imm(j, 0, jreg(RSP), 168 + 32)
	#reverse for r in keep do nat_pop_reg(j, r)
	jit_u8(j, 0xC3)

	j.trap = len(j.code)
	jit_load(j, RSP, jctx(offset_of(Nat_Ctx, saved_rsp)))
	jit_ins(j, 0, false, false, 0xC7, 0, jctx(offset_of(Nat_Ctx, trapped)))
	jit_i32(j, 1)
	jit_u8(j, 0xE9)
	jit_i32(j, 0)
	jit_patch32(j, len(j.code) - 4, exit_at)

	// release: gives up a reference to the object in rdx, like obj_dec, which it
	// calls unless this only changes a count.
	for len(j.code) % 16 != 0 do append(&j.code, 0x90)
	j.nat.release = len(j.code)
	rc := jmem(RDX, int(offset_of(Obj, rc)))
	jit_ins(j, 0, false, false, 0x8B, RAX, rc)
	jit_ins(j, 0, false, false, 0x83, 7, jreg(RAX))
	jit_u8(j, 1)
	last := jit_skip(j, CC_E)
	counted := jit_skip(j, CC_G)
	jit_u8(j, 0xC3) // a constant
	jit_land(j, counted)
	nat_cmp_byte(j, jmem(RDX, int(offset_of(Obj, kind))), int(Obj_Kind.Str))
	plain := jit_skip(j, CC_E)
	nat_cmp_byte(j, jmem(RDX, int(offset_of(Obj, buffered))), 0)
	new_root := jit_skip(j, CC_E)
	jit_ins(j, 0, false, false, 0xC6, 0, jmem(RDX, int(offset_of(Obj, color))))
	jit_u8(j, u8(Color.Purple))
	jit_land(j, plain)
	jit_ins(j, 0, false, false, 0xFF, 1, rc)
	jit_u8(j, 0xC3)
	jit_land(j, last)
	jit_land(j, new_root)
	jit_load(j, RCX, jreg(RBP))
	jit_ins(j, 0, false, false, 0xFF, 4, jctx(offset_of(Nat_Ctx, helpers) + uintptr(Nat_Helper.Release) * 8)) // jmp
}

@(private)
nat_is_next :: proc(op: Op) -> bool { return op == .Str_Next || op == .Str_Next_Char || op == .Map_Next }

// The parameters' types, with the receiver.
@(private)
nat_params :: proc(prog: ^Program, f: ^Func) -> []^Type {
	out := make([dynamic]^Type, context.temp_allocator)
	if f.owner != nil do append(&out, tp_compute_type(prog, f.owner))
	for p in f.params do append(&out, tp_compute_type(prog, p))
	return out[:]
}

// Returns where the entry for arguments in registers is.
@(private)
nat_emit_func :: proc(j: ^Jit, f: ^Func) -> (entry: int) {
	n := j.nat
	alloc := context.temp_allocator
	count := len(f.code)
	jan := Jit_Analysis{f = f, leader = n.an.leaders, reached = n.an.reached}
	jan.states = make([][]Jit_Kind, len(n.an.states), alloc)
	for st, i in n.an.states {
		if !n.an.reached[i] do continue
		jan.states[i] = make([]Jit_Kind, len(st), alloc)
		for t, k in st do jan.states[i][k] = nat_kind(t)
	}
	j.an = &jan
	defer j.an = nil
	clear(&j.ents)
	clear(&n.edges)
	j.jumps = make([dynamic]Jit_Fix, alloc)
	j.saved = make([dynamic]int, alloc)
	j.fsaved = make([dynamic]int, alloc)
	n.nl = f.n_locals + (1 if f.n_captures > 0 else 0)
	n.class = make([]Nat_Class, n.nl, alloc)
	n.held = make([]bool, n.nl, alloc)
	params := nat_params(j.prog, f)
	nat_assign_vars(j, params)
	if f.n_captures > 0 do n.class[n.nl - 1] = .Obj

	j.fsave_at = j.frame
	j.frame += 8 * len(j.fsaved)
	if (8 + 8 * len(j.saved) + j.frame) % 16 != 0 do j.frame += 8
	out := &n.out.funcs[n.index]
	out.frame = i32(8 * len(j.saved) + j.frame)
	refs := make([dynamic]u16, alloc)
	for c, i in n.class do if c != .None do append(&refs, u16(i))
	out.refs = refs[:]
	// a bound receiver and what Map_Next pushes need room beyond the stack's depth
	n.out.max_slots = max(n.out.max_slots, n.nl + n.depth + 4)

	// --- entry for arguments in slots ---
	for t, i in params {
		k := nat_kind(t)
		if k == .Ref || i >= JIT_REG_ARGS do continue
		if k == .Float do jit_fload(j, i, nslot(i, PAYLOAD))
		else do jit_load(j, JIT_ARG_REGS[i], nslot(i, PAYLOAD))
	}

	// --- prologue ---
	entry = len(j.code)
	for r in j.saved do nat_push_reg(j, r)
	for p := 4096; p <= j.frame; p += 4096 do jit_ins(j, 0, false, false, 0x85, RAX, jmem(RSP, -p)) // touch each page
	jit_alu_imm(j, 5, jreg(RSP), j.frame)
	for x, i in j.fsaved do jit_sd(j, 0x11, x, jmem(RSP, j.fsave_at + 8 * i))
	for t, i in params {
		k := nat_kind(t)
		if k == .Ref || k == .None do continue
		to := jit_var_opnd(j, i, k)
		if k == .Float {
			x := i
			if i >= JIT_REG_ARGS {
				x = 0
				jit_sd(j, 0x10, 0, nslot(i, PAYLOAD))
			}
			if to.kind == .Reg do jit_fload(j, to.reg, jreg(x))
			else do jit_sd(j, 0x11, x, to)
		} else {
			r := RAX
			if i < JIT_REG_ARGS do r = JIT_ARG_REGS[i]
			else do jit_load(j, RAX, nslot(i, PAYLOAD))
			jit_store(j, to, r)
		}
	}
	for c, i in n.class {
		if c == .None || i < len(params) && nat_kind(params[i]) == .Ref do continue
		nat_clear(j, i)
	}
	if f.n_captures > 0 {
		jit_load(j, RAX, jctx(offset_of(Nat_Ctx, closure)))
		nat_mov_mem_imm(j, nslot(n.nl - 1), int(Value_Kind.Func))
		jit_store(j, nslot(n.nl - 1, PAYLOAD), RAX)
	}
	if n.calls {
		jit_op(j, 0x3B, RSP, jctx(offset_of(Nat_Ctx, stack_limit)))
		nat_trap(j, CC_B, 0, .Overflow)
		if !n.pure[f.index] {
			jit_op(j, 0x3B, NB, jctx(offset_of(Nat_Ctx, vm_limit)))
			nat_trap(j, CC_A, 0, .Overflow)
		}
	}

	// --- body ---
	at := make([]int, count + 1, alloc)
	live := false
	for pc := 0; pc < count; {
		if jan.leader[pc] {
			if !jan.reached[pc] {
				live = false
			} else {
				if live {
					clear(&n.now)
					append(&n.now, ..n.types[:])
					jit_flush(j, len(j.ents))
					stack := make([]Jit_Kind, len(j.ents), alloc)
					for e, d in j.ents do stack[d] = e.kind
					nat_convert(j, pc, j.kinds[:], stack)
				}
				st := jan.states[pc]
				copy(j.kinds[:], st[:f.n_locals])
				clear(&n.types)
				append(&n.types, ..n.an.states[pc])
				clear(&j.ents)
				for k in st[f.n_locals:] do append(&j.ents, Jit_Ent{where_ = .Slot if k == .Ref else .Spill, kind = k})
				live = true
			}
		}
		at[pc] = len(j.code)
		if !live {
			pc += 1
			continue
		}
		clear(&n.now)
		append(&n.now, ..n.types[:])
		if t := tp_hint_at(n.tp, n.an, n.types[:], pc); t != nil {
			top := len(n.types) - 1
			if nat_kind(t) == .Ref && j.ents[len(j.ents) - 1].kind != .Ref do nat_own(j, len(j.ents) - 1)
			n.types[top] = t
			// a number in a slot isn't counted, whatever it is now called
			n.now[top] = t
		}
		ins := f.code[pc]
		if ins.op != .Jmp_Ok && !nat_is_next(ins.op) do tp_step(n.tp, n.an, f, ins, &n.types)
		pc, live = nat_emit_ins(j, pc)
	}
	for k := 0; k < len(n.edges); k += 1 {
		e := n.edges[k]
		jit_patch32(j, e.at, len(j.code))
		nat_convert(j, e.target, e.locals, e.stack)
		jit_u8(j, 0xE9)
		append(&j.jumps, Jit_Fix{len(j.code), e.target})
		jit_i32(j, 0)
	}
	for fx in j.jumps do jit_patch32(j, fx.at, at[fx.target])
	nat_emit_pads(j)
	return entry
}

// What jit_assign_vars does, and which slots can own what.
@(private)
nat_assign_vars :: proc(j: ^Jit, params: []^Type) {
	n := j.nat
	f := j.an.f
	resize(&j.kinds, f.n_locals)
	resize(&j.vars, f.n_locals * 2)
	for &v in j.vars do v = {reg = -1}
	n.depth = 0
	n.calls = false

	nest := make([]int, len(f.code) + 1, context.temp_allocator)
	for ins, pc in f.code {
		#partial switch ins.op {
		case .Jmp, .Jmp_False, .Jmp_True, .Jmp_Ok:
			if int(ins.a) <= pc do for i in int(ins.a) ..= pc do nest[i] += 1
		case .Call, .Call_Method:
			if j.prog.funcs[ins.a].native == nil do n.calls = true
		case .Call_Iface, .Call_Value, .Call_Field:
			n.calls = true
		}
	}
	use :: proc(j: ^Jit, slot: int, t: ^Type, w: int) {
		k := nat_kind(t)
		if k == .Ref {
			// a slot used for several variables, of which some aren't counted: ask the kind
			n, c := j.nat, nat_class(t)
			if n.held[slot] && c != n.class[slot] do c = .Any
			n.class[slot] = c
			n.held[slot] = true
		} else if k != .None do jit_var(j, slot, k).weight += w
	}
	for t, i in params do use(j, i, t, 1)
	cursors := make([dynamic]int, context.temp_allocator)
	reach := false
	for ins, pc in f.code {
		if j.an.leader[pc] {
			reach = j.an.reached[pc]
			if reach {
				clear(&n.types)
				append(&n.types, ..n.an.states[pc])
				for t, i in n.types[:f.n_locals] do if nat_kind(t) == .Ref do use(j, i, t, 0)
			}
		}
		if !reach do continue
		w := 1
		for _ in 0 ..< min(nest[pc], 5) do w *= 8
		if t := tp_hint_at(n.tp, n.an, n.types[:], pc); t != nil do n.types[len(n.types) - 1] = t
		#partial switch ins.op {
		case .Load_Local, .Load_Local_Val, .Take_Local, .Inc_Local_I:
			use(j, int(ins.a), n.types[ins.a], w)
		case .Str_Next, .Str_Next_Char, .Map_Next:
			use(j, int(ins.a), n.types[ins.a], w)
			append(&cursors, int(ins.a))
			n.depth = max(n.depth, len(n.types) - f.n_locals)
			reach = false
			continue
		case .Glob_Match:
			for k in 0 ..< int((ins.b >> 16) & 0x3FFF) do use(j, int(ins.b & 0xFFFF) + k, j.prog.t_string, 0)
		case .Jmp_Ok:
			reach = false
			continue
		}
		tp_step(n.tp, n.an, f, ins, &n.types)
		n.depth = max(n.depth, len(n.types) - f.n_locals)
		#partial switch ins.op {
		case .Store_Local, .Store_Local_Val: use(j, int(ins.a), n.types[ins.a], w)
		case .Ret, .Ret_Void, .Missing_Ret, .Jmp: reach = false
		}
	}
	// the operations write a cursor to its slot as a number
	for c in cursors do if n.class[c] != .None do n.class[c] = .Any

	regs := JIT_VAR_REGS[:len(JIT_VAR_REGS) - 1] // not r15
	for class in 0 ..< 2 {
		for r in 0 ..< (len(regs) if class == 0 else 16 - JIT_FLOAT_VAR) {
			best := -1
			for s in 0 ..< f.n_locals {
				v := j.vars[s * 2 + class]
				if v.reg < 0 && v.weight > 2 && (best < 0 || v.weight > j.vars[best].weight) do best = s * 2 + class
			}
			if best < 0 do break
			if class == 0 {
				j.vars[best].reg = regs[r]
				append(&j.saved, regs[r])
			} else {
				j.vars[best].reg = JIT_FLOAT_VAR + r
				append(&j.fsaved, JIT_FLOAT_VAR + r)
			}
		}
	}
	j.frame = j.spill_at + 8 * n.depth
	for &v in j.vars {
		if v.weight > 0 && v.reg < 0 {
			v.home = j.frame
			j.frame += 8
		}
	}
}

// --- instructions ----------------------------------------------------------------------------

// How many operands vm_op takes for an instruction.
@(private)
nat_operands :: proc(prog: ^Program, ins: Instr) -> int {
	#partial switch ins.op {
	case .Zero, .Collect: return 0
	case .Field, .Copy_Struct, .Len, .To_Err, .Make_Slice, .Enum_Str, .Rune_Str, .Glob_Match, .To_Str, .To_Bin, .Type_Of,
	     .Own_Slice, .Clone, .Iface_Field, .Is, .Cast, .Slice_Pop, .Slice_Clear, .Map_Clear, .Map_Keys, .Map_Values,
	     .Queue_Recv, .Queue_Pending, .Queue_Close, .Queue_Closed, .Make_Bound, .Make_Bound_Iface:
		return 1
	case .Set_Field, .Set_Val_Field, .Index, .Str_Index, .Eq_Ref, .Ne_Ref, .Eq_Val, .Ne_Val, .Cmp_S, .Concat, .Iface_Set_Field,
	     .Slice_Push, .Slice_Remove, .Map_Get, .Map_Has, .Map_Remove, .Spawn, .Queue_Send:
		return 2
	case .Set_Index, .Set_Val_Index, .Map_Get_Or, .Map_Set: return 3
	case .Slice:            return 1 + int(ins.a & 1) + int(ins.a >> 1 & 1)
	case .Fixed_To_Slice:   return 1 + int(ins.b & 1) + int(ins.b >> 1 & 1)
	case .Make_Struct:      return len(prog.types[ins.a].fields)
	case .Make_Array, .Make_Fixed_Array, .Make_Closure: return int(ins.b)
	case .Print, .Format:   return int(ins.a)
	case .Assert, .Slice_Sort: return 2 if ins.a != 0 else 1
	case .Make_Map:         return 2 * int(ins.b)
	case .Run_Query:        return int(ins.b & 0xFFFF) + int(ins.b >> 16 & 0xFFFF)
	}
	fmt.panicf("native: no operand count for %v", ins.op)
}

// Leaves an instruction to vm_op.
@(private)
nat_generic :: proc(j: ^Jit, pc: int, ins: Instr) {
	n := j.nat
	first := len(j.ents) - nat_operands(j.prog, ins)
	#partial switch ins.op {
	case .Slice_Push, .Slice_Pop, .Slice_Clear, .Slice_Remove:
		// They look at how many references there are to change a slice in place
		for d in 0 ..< first do if j.ents[d].kind == .Ref do nat_own(j, d)
	}
	for d in first ..< len(j.ents) do nat_own(j, d)
	nat_save(j)
	nat_op_args(j, ins)
	nat_call_helper(j, .Op)
	nat_site_here(j, pc, first)
	nat_check(j)
	resize(&j.ents, first)
	for t in n.types[j.an.f.n_locals + first:] {
		if k := nat_kind(t); k == .Ref do nat_push_slot(j)
		else do nat_push_payload(j, nat_at(j, len(j.ents), PAYLOAD), k)
	}
}

@(private)
nat_op_args :: proc(j: ^Jit, ins: Instr) {
	jit_store(j, jctx(offset_of(Nat_Ctx, frame)), NB)
	nat_lea(j, RDX, nat_at(j, len(j.ents)))
	jit_mov_imm(j, 8, u64(u32(ins.a)))
	jit_mov_imm(j, 9, u64(u32(ins.b)))
	nat_mov_mem_imm(j, jmem(RSP, 32), int(ins.op))
}

@(private)
nat_emit_ins :: proc(j: ^Jit, pc: int) -> (next: int, live: bool) {
	n := j.nat
	f := j.an.f
	ins := f.code[pc]
	sp := len(j.ents)
	next, live = pc + 1, true

	#partial switch ins.op {
	case .Nop:

	case .Const, .Const_Val:
		if jit_kind_of_value(j.prog.consts[ins.a].kind) != .None do return jit_emit_ins(j, pc)
		append(&j.ents, Jit_Ent{where_ = .Const, kind = .Ref, reg = int(ins.a)})
	case .Push_Nil:
		append(&j.ents, Jit_Ent{where_ = .Const, kind = .Ref, reg = -1})

	case .Zero:
		t := j.prog.types[ins.a]
		if nat_kind(t) != .Ref do return jit_emit_ins(j, pc)
		#partial switch t.kind {
		case .String, .Binary, .Slice:
			k := Value_Kind.Str if t.kind == .String else .Bin if t.kind == .Binary else .Slice
			nat_mov_mem_imm(j, nat_at(j, sp), int(k))
			nat_mov_mem_imm(j, nat_at(j, sp, 8), 0)
			nat_mov_mem_imm(j, nat_at(j, sp, 16), 0)
			nat_push_slot(j)
		case: nat_generic(j, pc, ins)
		}

	case .Pop:
		e := j.ents[sp - 1]
		owned := nat_owned(j, sp - 1)
		pop(&j.ents)
		if owned {
			nat_save(j)
			append(&j.ents, e)
			nat_drop(j, sp - 1)
			pop(&j.ents)
		}

	case .Dup:
		k := int(ins.a)
		for _ in 0 ..< k {
			d := len(j.ents) - k
			e := j.ents[d]
			#partial switch e.where_ {
			case .Temp, .Spill:
				reg := jit_temp(j, e.kind == .Float)
				jit_to_reg(j, d, reg)
				jit_push_temp(j, e.kind, reg)
			case .Slot, .Loan:
				// The one below is there for as long as this one
				nat_copy(j, nat_at(j, len(j.ents)), nat_at(j, d))
				nat_push_slot(j, .Loan)
			case:
				append(&j.ents, e)
			}
		}

	case .Load_Local, .Load_Local_Val, .Take_Local:
		slot := int(ins.a)
		k := nat_kind(n.now[slot])
		if k != .Ref && k != .None do return jit_emit_ins(j, pc)
		if k == .None { // never set: null
			append(&j.ents, Jit_Ent{where_ = .Const, kind = .Ref, reg = -1})
			break
		}
		if ins.op != .Take_Local {
			append(&j.ents, Jit_Ent{where_ = .Var, kind = .Ref, reg = slot})
			break
		}
		nat_detach(j, slot)
		nat_copy(j, nat_at(j, sp), nslot(slot))
		if n.class[slot] != .None do nat_clear(j, slot)
		nat_push_slot(j)
		j.kinds[slot] = .None

	case .Store_Local, .Store_Local_Val:
		slot := int(ins.a)
		if j.ents[sp - 1].kind == .Ref {
			nat_store_local(j, slot)
		} else {
			nat_empty_local(j, slot)
			return jit_emit_ins(j, pc)
		}

	case .Clear_Local:
		nat_empty_local(j, int(ins.a))
		j.kinds[ins.a] = .None

	case .Load_Global:
		if nat_kind(tp_compute_type(j.prog, j.prog.globals[ins.a].type)) != .Ref do return jit_emit_ins(j, pc)
		append(&j.ents, Jit_Ent{where_ = .Glob, kind = .Ref, reg = int(ins.a)})

	case .Store_Global:
		t := tp_compute_type(j.prog, j.prog.globals[ins.a].type)
		if nat_kind(t) == .Ref {
			nat_own(j, sp - 1)
			nat_save(j)
		}
		jit_load(j, RAX, jctx(offset_of(Nat_Ctx, globals)))
		nat_store_value(j, jmem(RAX, int(ins.a) * VALUE), t, sp - 1)
		pop(&j.ents)

	case .Init_Check: // nothing has run before in this program
		jit_load(j, RAX, jctx(offset_of(Nat_Ctx, inited)))
		jit_ins(j, 0, false, false, 0xC6, 0, jmem(RAX, int(ins.a)))
		jit_u8(j, 1)

	case .Field:
		return nat_field(j, pc)
	case .Make_Struct:
		if !nat_make_packed(j, j.prog.types[ins.a]) do nat_generic(j, pc, ins)
	case .Set_Field, .Set_Val_Field:
		if !nat_set_field(j, pc, ins) do nat_generic(j, pc, ins)
	case .Index:
		return nat_index(j, pc, -1)
	case .Index_Local:
		return nat_index(j, pc, int(ins.a))
	case .Set_Index, .Set_Val_Index:
		if !nat_set_index(j, pc, -1, ins.op == .Set_Val_Index) do nat_generic(j, pc, ins)
	case .Set_Index_Local:
		nat_set_index(j, pc, int(ins.a), false)
	case .Str_Index:
		return nat_index(j, pc, -1)

	case .Len:
		t := nat_type(j, sp - 1)
		#partial switch t.kind {
		case .String, .Binary, .Slice, .Map:
			owned := nat_owned(j, sp - 1)
			if owned do nat_save(j)
			a := nat_addr(j, sp - 1)
			if t.kind == .Map {
				jit_load(j, RAX, nplus(a, PAYLOAD))
				jit_load(j, RAX, jmem(RAX, int(offset_of(Map_Obj, count))))
			} else {
				jit_op(j, 0x63, RAX, nplus(a, int(offset_of(Value, len))))
			}
			nat_scalar_result(j, sp - 1, .Int, owned)
		case: nat_generic(j, pc, ins)
		}

	case .Eq_Ref, .Ne_Ref:
		null := -1
		for d in sp - 2 ..< sp do if e := j.ents[d]; e.kind == .Ref && e.where_ == .Const && e.reg < 0 do null = d
		if null < 0 || nat_owned(j, 2 * sp - 3 - null) || j.ents[2 * sp - 3 - null].kind != .Ref {
			nat_generic(j, pc, ins)
			break
		}
		other := 2 * sp - 3 - null
		yes, no, after, branch := jit_branch_at(j, pc + 1)
		if branch do jit_flush(j, sp - 2)
		nat_cmp_byte(j, nat_addr(j, other), int(Value_Kind.Nil))
		resize(&j.ents, sp - 2)
		cc := CC_E if ins.op == .Eq_Ref else CC_NE
		if branch do return after, jit_branch(j, cc, yes, no, after)
		nat_flag_result(j, cc)

	case .Cmp_S:
		if nat_owned(j, sp - 1) || nat_owned(j, sp - 2) do nat_save(j)
		else do nat_spill(j)
		b := nat_addr(j, sp - 1)
		nat_lea(j, 8, b)
		nat_lea(j, RDX, nat_addr(j, sp - 2))
		jit_mov_imm(j, 9, u64(u32(ins.a)))
		nat_call_helper(j, .Cmp_S)
		if nat_owned(j, sp - 1) || nat_owned(j, sp - 2) {
			jit_store(j, jmem(RSP, j.spill_at + 8 * (sp - 2)), RAX)
			nat_drop(j, sp - 1)
			nat_drop(j, sp - 2)
			resize(&j.ents, sp - 2)
			append(&j.ents, Jit_Ent{where_ = .Spill, kind = .Bool})
		} else {
			resize(&j.ents, sp - 2)
			reg := jit_temp(j, false)
			jit_load(j, reg, jreg(RAX))
			jit_push_temp(j, .Bool, reg)
		}

	case .Concat:
		if nat_owned(j, sp - 1) || nat_owned(j, sp - 2) do nat_save(j)
		else do nat_spill(j)
		own := (1 if nat_owned(j, sp - 2) else 0) | (2 if nat_owned(j, sp - 1) else 0)
		nat_lea(j, 9, nat_addr(j, sp - 1))
		nat_lea(j, 8, nat_addr(j, sp - 2))
		nat_lea(j, RDX, nat_at(j, sp - 2))
		nat_mov_mem_imm(j, jmem(RSP, 32), own)
		nat_call_helper(j, .Concat)
		resize(&j.ents, sp - 2)
		nat_push_slot(j)

	case .To_Str:
		if t := nat_type(j, sp - 1); t == nil || t.kind != .String do nat_generic(j, pc, ins)

	case .Str_Next, .Str_Next_Char, .Map_Next:
		return nat_next(j, pc, ins)

	case .Glob_Match:
		for k in 0 ..< int((ins.b >> 16) & 0x3FFF) {
			slot := int(ins.b & 0xFFFF) + k
			nat_detach(j, slot)
			nat_empty_local(j, slot)
			j.kinds[slot] = .Ref
		}
		nat_generic(j, pc, ins)

	case .Jmp_Ok:
		return nat_jmp_ok(j, pc, ins)
	case .From_Err:
		nat_own(j, sp - 1)
		jit_ins(j, 0, false, false, 0xC6, 0, nat_at(j, sp - 1))
		jit_u8(j, u8(Value_Kind.Struct))

	case .Mark:
	case .Drop_To:
		to := len(n.types) - f.n_locals
		nat_save(j)
		for len(j.ents) > to {
			nat_drop(j, len(j.ents) - 1)
			pop(&j.ents)
		}

	case .Load_Capture:
		k := nat_kind(n.types[len(n.types) - 1])
		jit_load(j, RAX, nslot(n.nl - 1, PAYLOAD))
		jit_load(j, RAX, jmem(RAX, int(offset_of(Func_Obj, vals))))
		m := jmem(RAX, (1 + int(ins.a)) * VALUE)
		if k == .Ref {
			nat_copy(j, nat_at(j, sp), m)
			nat_push_slot(j, .Loan)
		} else {
			nat_push_payload(j, nplus(m, PAYLOAD), k)
		}

	case .Assert:
		if ins.a == 0 do return jit_emit_ins(j, pc)
		// Only a failing one looks at the message, so test it here
		nat_save(j)
		jit_to_reg(j, sp - 2, RAX)
		jit_op(j, 0x85, RAX, jreg(RAX))
		jit_u8(j, 0x0F, 0x85)
		good := len(j.code)
		jit_i32(j, 0)
		cond, msg := j.ents[sp - 2], j.ents[sp - 1]
		nat_generic(j, pc, ins)
		jit_patch32(j, good, len(j.code))
		append(&j.ents, cond, msg)
		nat_drop(j, sp - 1)
		resize(&j.ents, sp - 2)

	case .Call, .Call_Method:
		nat_call(j, pc, ins)
	case .Call_Iface, .Call_Value, .Call_Field:
		nat_call_dynamic(j, pc, ins)
	case .Ret, .Ret_Void:
		nat_return(j, ins.op == .Ret)
		live = false

	case .Inc_Local_I, .Add_I ..= .BNot, .Eq_I ..= .Ne_B, .I2F, .U2F, .F2I, .F2U, .B2I, .Narrow,
	     .Jmp, .Jmp_False, .Jmp_True, .Missing_Ret:
		return jit_emit_ins(j, pc)

	case:
		nat_generic(j, pc, ins)
	}
	return
}

// The number in rax (or xmm0) replaces entry d and everything above it, whose
// owned slot `d` is released if `owned`, after nat_save.
@(private)
nat_scalar_result :: proc(j: ^Jit, d: int, k: Jit_Kind, owned: bool) {
	if owned {
		at := jmem(RSP, j.spill_at + 8 * d)
		if k == .Float do jit_sd(j, 0x11, 0, at)
		else do jit_store(j, at, RAX)
		nat_drop(j, d)
		resize(&j.ents, d)
		append(&j.ents, Jit_Ent{where_ = .Spill, kind = k})
		return
	}
	resize(&j.ents, d)
	reg := jit_temp(j, k == .Float)
	if k == .Float do jit_fload(j, reg, jreg(0))
	else do jit_load(j, reg, jreg(RAX))
	jit_push_temp(j, k, reg)
}

@(private)
nat_flag_result :: proc(j: ^Jit, cc: int) {
	jit_ins(j, 0, false, true, 0x90 | u8(cc), 0, jreg(RAX))
	reg := jit_temp(j, false)
	jit_ins(j, 0, true, true, 0xB6, reg, jreg(RAX))
	jit_push_temp(j, .Bool, reg)
}

// The Ref on top to a local.
@(private)
nat_store_local :: proc(j: ^Jit, slot: int) {
	n := j.nat
	top := len(j.ents) - 1
	e := j.ents[top]
	if e.where_ == .Var && e.reg == slot {
		pop(&j.ents)
		return
	}
	class := n.class[slot]
	// A number there means that the slot is empty
	full := class != .None && (j.kinds[slot] == .None || j.kinds[slot] == .Ref)
	pop(&j.ents)
	nat_detach(j, slot)
	if full do nat_save(j)
	append(&j.ents, e)
	if full && (e.where_ == .Loan || e.where_ == .Glob) do nat_own(j, top) // the release may free it
	if full {
		nat_store_value_local(j, slot, class, top)
	} else {
		nat_copy(j, nslot(slot), nat_addr(j, top))
		if j.ents[top].where_ != .Slot && j.ents[top].where_ != .Const do nat_retain(j, nslot(slot), nat_ent_class(j, top))
	}
	pop(&j.ents)
	j.kinds[slot] = .Ref
}

@(private)
nat_store_value_local :: proc(j: ^Jit, slot: int, class: Nat_Class, d: int) {
	to := nslot(slot)
	jit_load(j, 9, nplus(to, PAYLOAD))
	if class == .Any do jit_ins(j, 0, false, true, 0xB6, 10, to)
	nat_copy(j, to, nat_addr(j, d))
	if w := j.ents[d].where_; w != .Slot && w != .Const do nat_retain(j, to, nat_ent_class(j, d))
	plain := nat_skip_if_plain(j, 10) if class == .Any else -1
	jit_op(j, 0x85, 9, jreg(9))
	null := jit_skip(j, CC_E)
	jit_load(j, RDX, jreg(9))
	nat_call_release(j)
	jit_land(j, null)
	if plain >= 0 do jit_land(j, plain)
}

// Releases what a local owns, if anything: it will hold a number, or nothing.
@(private)
nat_empty_local :: proc(j: ^Jit, slot: int) {
	class := j.nat.class[slot]
	if class == .None || (j.kinds[slot] != .None && j.kinds[slot] != .Ref) {
		if j.kinds[slot] == .Ref do nat_detach(j, slot)
		return
	}
	nat_detach(j, slot)
	nat_save(j)
	nat_release(j, nslot(slot), class)
	nat_clear(j, slot)
	j.kinds[slot] = .None
}

// From a place in packed memory, follows the field accesses that come next.
@(private)
nat_follow :: proc(j: ^Jit, t: ^Type, pc: int) -> (type: ^Type, off, next: int) {
	n := j.nat
	code := j.an.f.code[:]
	type, next = t, pc
	for next < len(code) && type.kind == .Struct && code[next].op == .Field && !j.an.leader[next] {
		fd := type.fields[code[next].a]
		off += fd.byte_off
		type = fd.type
		tp_step(n.tp, n.an, j.an.f, code[next], &n.types)
		next += 1
	}
	return
}

// Pushes what is at m in packed memory, at depth d, where the operands were.
// `obj`: r11 holds the container, to be released.
@(private)
nat_packed_result :: proc(j: ^Jit, m: Jit_Opnd, t: ^Type, d: int, obj: bool) {
	k := nat_kind(t)
	if k == .Ref {
		nat_lea(j, 8, m)
		nat_lea(j, RDX, nat_at(j, d))
		jit_mov_imm(j, 9, u64(t.index))
		nat_call_helper(j, .Unpack)
		resize(&j.ents, d)
		nat_push_slot(j)
		return
	}
	resize(&j.ents, d)
	nat_push_packed(j, m, t)
	if obj {
		jit_spill(j, d)
		jit_load(j, RDX, jreg(11))
		nat_call_release(j)
	}
}

// The same for a Value.
@(private)
nat_boxed_result :: proc(j: ^Jit, m: Jit_Opnd, t: ^Type, d: int, obj: bool) {
	k := nat_kind(t)
	resize(&j.ents, d)
	if k != .Ref {
		nat_push_payload(j, nplus(m, PAYLOAD), k)
		if obj do jit_spill(j, d)
	} else {
		at := nat_at(j, d)
		nat_copy(j, at, m)
		if obj do nat_retain(j, at, nat_class(t))
		nat_push_slot(j, .Slot if obj else .Loan)
	}
	if obj {
		jit_load(j, RDX, jreg(11))
		nat_call_release(j)
	}
}

@(private)
nat_field :: proc(j: ^Jit, pc: int) -> (next: int, live: bool) {
	d := len(j.ents) - 1
	ins := j.an.f.code[pc]
	t := nat_type(j, d)
	if t == nil || t.kind != .Struct || j.ents[d].kind != .Ref {
		nat_generic(j, pc, ins)
		return pc + 1, true
	}
	fd := t.fields[ins.a]
	owned := nat_owned(j, d)
	switch t.layout {
	case .Ref, .Heap:
		if owned do nat_save(j)
		a := nat_addr(j, d)
		if t.layout == .Ref {
			nat_cmp_byte(j, a, int(Value_Kind.Struct))
			nat_trap(j, CC_NE, pc, .Null_Read)
		}
		jit_load(j, RAX, nplus(a, PAYLOAD))
		if owned do jit_load(j, 11, jreg(RAX))
		jit_load(j, RAX, jmem(RAX, int(offset_of(Struct_Obj, fields))))
		nat_boxed_result(j, jmem(RAX, int(ins.a) * VALUE), tp_compute_type(j.prog, fd.type), d, owned)
		return pc + 1, true
	case .Inline, .Pod:
		last, more, after := nat_follow(j, fd.type, pc + 1)
		whole := nat_kind(last) == .Ref
		if whole && owned { // keep the object until its bytes are copied
			nat_save(j)
			nat_lea(j, 8, nat_packed_base(j, nat_at(j, d), t))
			nat_lea(j, 8, jmem(8, fd.byte_off + more))
			nat_lea(j, RDX, nat_at(j, d + 1))
			jit_mov_imm(j, 9, u64(last.index))
			nat_call_helper(j, .Unpack)
			nat_drop(j, d)
			nat_copy(j, nat_at(j, d), nat_at(j, d + 1))
			j.ents[d] = Jit_Ent{where_ = .Slot, kind = .Ref}
			return after, true
		}
		if owned do nat_save(j)
		else if whole do nat_spill(j)
		a := nat_addr(j, d)
		if owned do jit_load(j, 11, nplus(a, PAYLOAD))
		m := nat_packed_base(j, a, t)
		nat_packed_result(j, nplus(m, fd.byte_off + more), last, d, owned)
		return after, true
	}
	unreachable()
}

// A struct whose fields are all plain numbers.
@(private)
nat_make_packed :: proc(j: ^Jit, t: ^Type) -> bool {
	first := len(j.ents) - len(t.fields)
	if t.layout != .Inline && t.layout != .Pod do return false
	for e in j.ents[first:] do if e.kind == .Ref do return false
	for f in t.fields do if nat_kind(f.type) == .Ref || nat_kind(f.type) == .None do return false
	at := nat_at(j, first)
	if t.layout == .Inline {
		jit_ins(j, 0, false, false, 0xC7, 0, at)
		jit_i32(j, int(Value_Kind.Packed))
		jit_ins(j, 0, false, false, 0xC7, 0, nplus(at, int(offset_of(Value, off))))
		jit_i32(j, t.index)
		nat_mov_mem_imm(j, nplus(at, 8), 0)
		nat_mov_mem_imm(j, nplus(at, PAYLOAD), 0)
	} else {
		nat_spill(j)
		nat_lea(j, RDX, at)
		jit_mov_imm(j, 8, u64(t.index))
		nat_call_helper(j, .Pod)
	}
	m := nat_packed_base(j, at, t)
	for f, i in t.fields do nat_store_packed(j, nplus(m, f.byte_off), f.type, first + i)
	resize(&j.ents, first)
	nat_push_slot(j)
	return true
}

// Where the bytes of the packed struct or array at `a` are. May use rax.
@(private)
nat_packed_base :: proc(j: ^Jit, a: Jit_Opnd, t: ^Type) -> Jit_Opnd {
	if t.layout == .Inline do return nplus(a, PAYLOAD)
	jit_load(j, RAX, nplus(a, PAYLOAD))
	jit_load(j, RAX, jmem(RAX, int(offset_of(Pod_Obj, data))))
	return jmem(RAX, 0)
}

// The value struct or array in slot d is about to be written to. After nat_save.
@(private)
nat_unique :: proc(j: ^Jit, d: int) {
	if nat_ent_class(j, d) == .None do return
	jit_load(j, RAX, nat_at(j, d, PAYLOAD))
	jit_ins(j, 0, false, false, 0x83, 7, jmem(RAX, int(offset_of(Obj, rc))))
	jit_u8(j, 1)
	mine := jit_skip(j, CC_LE)
	nat_lea(j, RDX, nat_at(j, d))
	nat_call_helper(j, .Unique)
	jit_land(j, mine)
}

@(private)
nat_set_field :: proc(j: ^Jit, pc: int, ins: Instr) -> bool {
	v := len(j.ents) - 1
	s := v - 1
	t := nat_type(j, s)
	if t == nil || t.kind != .Struct || j.ents[s].kind != .Ref do return false
	fd := t.fields[ins.a]
	ft := tp_compute_type(j.prog, fd.type)
	ref := nat_kind(ft) == .Ref

	if ins.op == .Set_Val_Field {
		// `with` on a class: a fresh copy, which has its fields where a .Heap struct has them
		boxed := t.layout == .Heap || t.layout == .Ref
		if ref && !boxed do return false
		nat_own(j, s)
		if ref do nat_own(j, v)
		if ref || t.layout != .Inline do nat_save(j)
		nat_unique(j, s)
		if boxed {
			jit_load(j, RAX, nat_at(j, s, PAYLOAD))
			jit_load(j, RAX, jmem(RAX, int(offset_of(Struct_Obj, fields))))
			nat_store_value(j, jmem(RAX, int(ins.a) * VALUE), ft, v)
		} else {
			nat_store_packed(j, nplus(nat_packed_base(j, nat_at(j, s), t), fd.byte_off), fd.type, v)
		}
		pop(&j.ents)
		return true
	}

	if ref do nat_own(j, v)
	if ref || nat_owned(j, s) do nat_save(j)
	owned := nat_owned(j, s) // now: that may have made it so
	a := nat_addr(j, s)
	nat_cmp_byte(j, a, int(Value_Kind.Struct))
	nat_trap(j, CC_NE, pc, .Null_Write)
	jit_load(j, RAX, nplus(a, PAYLOAD))
	jit_load(j, RAX, jmem(RAX, int(offset_of(Struct_Obj, fields))))
	nat_store_value(j, jmem(RAX, int(ins.a) * VALUE), ft, v)
	pop(&j.ents)
	if owned do nat_drop(j, s)
	pop(&j.ents)
	return true
}

// Checks the index in entry `i` against the container at `a` and gives where
// the element is, in rax and rdx. `keep`: the container's object to r11.
@(private)
nat_element :: proc(j: ^Jit, pc: int, a: Jit_Opnd, t: ^Type, i: int, keep: bool) -> (m: Jit_Opnd, boxed: bool) {
	jit_to_reg(j, i, RDX)
	if t.kind == .Fixed_Array {
		jit_mov_imm(j, RCX, u64(t.array_len))
	} else {
		jit_ins(j, 0, false, false, 0x8B, RCX, nplus(a, int(offset_of(Value, len))))
	}
	jit_op(j, 0x3B, RDX, jreg(RCX))
	nat_trap(j, CC_AE, pc, .Index)

	stride := 1
	if t.kind == .Fixed_Array {
		if keep do jit_load(j, 11, nplus(a, PAYLOAD))
		if t.layout == .Heap || t.layout == .Ref {
			jit_load(j, RAX, nplus(a, PAYLOAD))
			jit_load(j, RAX, jmem(RAX, int(offset_of(Struct_Obj, fields))))
			boxed = true
		} else {
			nat_lea(j, RAX, nat_packed_base(j, a, t))
			stride = t.elem.byte_size
		}
	} else {
		jit_op(j, 0x63, RCX, nplus(a, int(offset_of(Value, off))))
		jit_op(j, 0x03, RDX, jreg(RCX))
		jit_load(j, RAX, nplus(a, PAYLOAD))
		if keep do jit_load(j, 11, jreg(RAX))
		if t.kind != .Slice {
			jit_load(j, RAX, jmem(RAX, int(offset_of(Str_Obj, data))))
		} else if is_packed_slice(t.elem) {
			jit_load(j, RAX, jmem(RAX, int(offset_of(Array_Obj, raw))))
			stride = t.elem.byte_size
		} else {
			jit_load(j, RAX, jmem(RAX, int(offset_of(Array_Obj, items))))
			boxed = true
		}
	}
	m = jmem(RAX, 0)
	m.index = RDX
	if boxed {
		nat_lea(j, RDX, Jit_Opnd{kind = .Mem, reg = RDX, index = RDX, scale = 2})
		m.scale = 8
	} else if stride == 1 || stride == 2 || stride == 4 || stride == 8 {
		m.scale = stride
	} else {
		jit_op(j, 0x69, RDX, jreg(RDX))
		jit_i32(j, stride)
		m.scale = 1
	}
	return
}

// Index, Index_Local (local >= 0) and Str_Index.
@(private)
nat_index :: proc(j: ^Jit, pc: int, local: int) -> (next: int, live: bool) {
	n := j.nat
	i := len(j.ents) - 1
	s := i if local >= 0 else i - 1 // also where the result goes
	t := n.now[local] if local >= 0 else nat_type(j, s)
	ins := j.an.f.code[pc]
	next, live = pc + 1, true
	owned := local < 0 && nat_owned(j, s)

	text := t.kind == .String || t.kind == .Binary
	packed := !text && (is_packed_slice(t.elem) if t.kind == .Slice else t.layout == .Inline || t.layout == .Pod)
	if !text && t.kind != .Slice && t.kind != .Fixed_Array {
		nat_generic(j, pc, ins)
		return
	}
	last := t.elem
	off := 0
	if packed {
		if owned && nat_kind(t.elem) == .Ref { // rare
			nat_generic(j, pc, ins)
			return
		}
		last, off, next = nat_follow(j, t.elem, pc + 1)
	}
	if owned do nat_save(j)
	else if packed && nat_kind(last) == .Ref do nat_spill(j)
	a := nslot(local) if local >= 0 else nat_addr(j, s)
	m, boxed := nat_element(j, pc, a, t, i, owned)
	switch {
	case text:  nat_packed_result(j, m, j.prog.t_u8, s, owned); j.ents[s].kind = .Int
	case boxed: nat_boxed_result(j, m, tp_compute_type(j.prog, t.elem), s, owned)
	case:       nat_packed_result(j, nplus(m, off), last, s, owned)
	}
	return
}

@(private)
nat_set_index :: proc(j: ^Jit, pc: int, local: int, value: bool) -> bool {
	n := j.nat
	v := len(j.ents) - 1
	i := v - 1
	s := i - 1
	t := n.now[local] if local >= 0 else nat_type(j, s)
	if t.kind != .Slice && t.kind != .Fixed_Array do return false
	et := tp_compute_type(j.prog, t.elem)
	ref := nat_kind(et) == .Ref
	packed := is_packed_slice(t.elem) if t.kind == .Slice else t.layout == .Inline || t.layout == .Pod
	if packed && ref do return false

	if value do nat_own(j, s)
	if ref do nat_own(j, v)
	if ref || value || local < 0 && nat_owned(j, s) do nat_save(j)
	owned := !value && local < 0 && nat_owned(j, s) // now: that may have made it so
	if value do nat_unique(j, s)
	a := nslot(local) if local >= 0 else nat_addr(j, s)
	m, boxed := nat_element(j, pc, a, t, i, false)
	if boxed do nat_store_value(j, m, et, v)
	else do nat_store_packed(j, m, t.elem, v)
	resize(&j.ents, i)
	if value || local >= 0 do return true
	if owned do nat_drop(j, s)
	pop(&j.ents)
	return true
}

// Str_Next, Str_Next_Char and Map_Next, with the Jmp_False that always follows.
@(private)
nat_next :: proc(j: ^Jit, pc: int, ins: Instr) -> (next: int, live: bool) {
	n := j.nat
	f := j.an.f
	slot := int(ins.a)
	first := len(j.ents) - 1
	subject := nat_type(j, first)
	nat_own(j, first)
	jit_flush(j, first)
	nat_save(j)
	cur := jit_var_opnd(j, slot, .Int)
	r := cur.reg
	if cur.kind != .Reg {
		jit_load(j, RAX, cur)
		r = RAX
	}
	jit_store(j, nslot(slot, PAYLOAD), r)
	nat_mov_mem_imm(j, nslot(slot), int(Value_Kind.Int))
	nat_op_args(j, ins)
	nat_call_helper(j, .Next)
	nat_site_here(j, pc, first)
	nat_check(j)
	pop(&j.ents)
	jit_alu_imm(j, 7, jreg(RAX), 1)
	jit_jump(j, CC_E, int(f.code[pc + 1].a))

	jit_load(j, RCX, nslot(slot, PAYLOAD))
	jit_store(j, cur, RCX)
	pop(&n.types)
	a, b := j.prog.t_int, j.prog.t_int
	#partial switch ins.op {
	case .Str_Next_Char: b = j.prog.t_string
	case .Map_Next:      a, b = tp_compute_type(j.prog, subject.key), tp_compute_type(j.prog, subject.elem)
	}
	for t in ([2]^Type{a, b}) {
		append(&n.types, t)
		if k := nat_kind(t); k == .Ref do nat_push_slot(j)
		else do nat_push_payload(j, nat_at(j, len(j.ents), PAYLOAD), k)
	}
	return pc + 2, true
}

// Jumps with the T of a T! if it isn't an error.
@(private)
nat_jmp_ok :: proc(j: ^Jit, pc: int, ins: Instr) -> (next: int, live: bool) {
	n := j.nat
	top := len(j.ents) - 1
	jit_flush(j, top + 1)
	nat_own(j, top)
	nat_cmp_byte(j, nat_at(j, top), int(Value_Kind.Err))
	jit_u8(j, 0x0F, 0x84)
	failed := len(j.code)
	jit_i32(j, 0)

	t := nat_type(j, top)
	k := Jit_Kind.Ref
	if t.kind == .Result && t.elem.kind != .Void do k = nat_kind(tp_compute_type(j.prog, t.elem))
	if k != .Ref {
		jit_load(j, RAX, nat_at(j, top, PAYLOAD))
		jit_store(j, jmem(RSP, j.spill_at + 8 * top), RAX)
		j.ents[top] = Jit_Ent{where_ = .Spill, kind = k}
	}
	jit_jump(j, -1, int(ins.a))
	jit_patch32(j, failed, len(j.code))
	j.ents[top] = Jit_Ent{where_ = .Slot, kind = .Ref}
	_ = n
	return pc + 1, true
}

// --- calls --------------------------------------------------------------------------------------

@(private)
nat_move_base :: proc(j: ^Jit, by: int) {
	if by != 0 do nat_lea(j, NB, jmem(NB, by * VALUE))
}

@(private)
nat_call :: proc(j: ^Jit, pc: int, ins: Instr) {
	n := j.nat
	g := j.prog.funcs[ins.a]
	argc := int(ins.b)
	first := len(j.ents) - argc
	if g.native != nil && jit_is_builtin(g.native) {
		jit_emit_builtin(j, g.native)
		return
	}
	if ins.op == .Call_Method {
		if t := nat_type(j, first); t == nil || !is_value_agg(t) {
			nat_cmp_byte(j, nat_addr(j, first), int(Value_Kind.Struct))
			nat_trap(j, CC_NE, pc, .Null_Call, g.index)
		}
	}
	ret := tp_compute_type(j.prog, g.ret)

	if g.native != nil {
		for d in first ..< len(j.ents) do nat_own(j, d)
		nat_save(j)
		nat_lea(j, RDX, nat_at(j, len(j.ents)))
		jit_mov_imm(j, 8, u64(g.index))
		jit_mov_imm(j, 9, u64(argc))
		nat_call_helper(j, .Native)
		nat_site_here(j, pc, first)
		nat_check(j)
		resize(&j.ents, first)
		#partial switch k := nat_kind(ret); k {
		case .None:
		case .Ref: nat_push_slot(j)
		case:      nat_push_payload(j, nat_at(j, first, PAYLOAD), k)
		}
		return
	}

	params := nat_params(j.prog, g)
	assert(len(params) == argc)
	for t, i in params do if nat_kind(t) == .Ref do nat_own(j, first + i)
	nat_save_below(j, first)
	for i in JIT_REG_ARGS ..< argc {
		if nat_kind(params[i]) != .Ref do jit_to_mem(j, first + i, nat_at(j, first + i, PAYLOAD))
	}
	nat_load_args(j, first, min(argc, JIT_REG_ARGS))
	delta := n.nl + first
	if !n.pure[g.index] do nat_move_base(j, delta)
	jit_u8(j, 0xE8)
	append(&j.call_fix, Jit_Fix{len(j.code), g.index})
	jit_i32(j, 0)
	nat_site_here(j, pc, first, delta)
	if !n.pure[g.index] do nat_move_base(j, -delta)
	resize(&j.ents, first)
	nat_push_result(j, nat_kind(ret))
}

// The result of a Loki function: a Ref is in place, a number in rax or xmm0.
@(private)
nat_push_result :: proc(j: ^Jit, k: Jit_Kind) {
	#partial switch k {
	case .None: return
	case .Ref:
		nat_push_slot(j)
		return
	}
	reg := jit_temp(j, k == .Float)
	if k == .Float do jit_fload(j, reg, jreg(0))
	else do jit_load(j, reg, jreg(RAX))
	jit_push_temp(j, k, reg)
}

// nat_save, but number arguments (from `first` on) may stay temporaries.
@(private)
nat_save_below :: proc(j: ^Jit, first: int) {
	for d in 0 ..< len(j.ents) {
		e := j.ents[d]
		if e.where_ == .Loan || e.where_ == .Glob do nat_own(j, d)
		else if e.where_ == .Temp && d < first do jit_spill(j, d)
	}
}

// Numbers to the argument registers; see jit_call.
@(private)
nat_load_args :: proc(j: ^Jit, first, count: int) {
	for float in ([2]bool{false, true}) {
		mine :: proc(e: Jit_Ent, float: bool) -> bool { return e.kind != .Ref && (e.kind == .Float) == float }
		temps, only := 0, -1
		for i in 0 ..< count {
			if e := j.ents[first + i]; e.where_ == .Temp && mine(e, float) {
				temps += 1
				only = i
			}
		}
		if temps > 1 {
			for i in 0 ..< count do if e := j.ents[first + i]; e.where_ == .Temp && mine(e, float) do jit_spill(j, first + i)
			only = -1
		}
		if only >= 0 do jit_to_reg(j, first + only, only if float else JIT_ARG_REGS[only])
		for i in 0 ..< count {
			if i == only || !mine(j.ents[first + i], float) do continue
			jit_to_reg(j, first + i, i if float else JIT_ARG_REGS[i])
		}
	}
}

// Calls through an interface, a function value or a field: a helper finds the function.
@(private)
nat_call_dynamic :: proc(j: ^Jit, pc: int, ins: Instr) {
	n := j.nat
	h := Nat_Helper.Iface
	argc := int(ins.b)
	operands := argc
	#partial switch ins.op {
	case .Call_Value:
		h = .Value
		operands = argc + 1
	case .Call_Field:
		h = .Field
		operands = int(ins.b & 0xFFFF) + 1
	}
	first := len(j.ents) - operands
	for d in first ..< len(j.ents) do nat_own(j, d)
	nat_save(j)
	nat_lea(j, RDX, nat_at(j, len(j.ents)))
	jit_mov_imm(j, 8, u64(u32(ins.a)))
	jit_mov_imm(j, 9, u64(u32(ins.b)))
	nat_call_helper(j, h)
	nat_site_here(j, pc, first)

	k := Jit_Kind.None
	if at := j.an.f.n_locals + first; len(n.types) > at do k = nat_kind(n.types[at])
	jit_alu_imm(j, 7, jreg(RAX), 1)
	jit_u8(j, 0x0F, 0x80 | CC_B)
	jit_i32(j, 0)
	jit_patch32(j, len(j.code) - 4, j.trap)
	done := jit_skip(j, CC_E)
	delta := n.nl + first
	nat_move_base(j, delta)
	jit_u8(j, 0xFF, 0xD0) // call rax
	nat_site_here(j, pc, first, delta)
	nat_move_base(j, -delta)
	if k == .None || k == .Ref {
		jit_land(j, done)
	} else {
		over := jit_skip(j, -1)
		jit_land(j, done)
		if k == .Float do jit_sd(j, 0x10, 0, nat_at(j, first, PAYLOAD))
		else do jit_load(j, RAX, nat_at(j, first, PAYLOAD))
		jit_land(j, over)
	}
	resize(&j.ents, first)
	nat_push_result(j, k)
}

@(private)
nat_return :: proc(j: ^Jit, has_value: bool) {
	n := j.nat
	f := j.an.f
	want := nat_kind(tp_compute_type(j.prog, f.ret))
	top := len(j.ents) - 1 if has_value else len(j.ents)
	moved := -1 // the local whose value is returned

	releases := 0
	for c, i in n.class do if c != .None && (i >= f.n_locals || j.kinds[i] == .None || j.kinds[i] == .Ref) do releases += 1
	for d in 0 ..< top do if nat_owned(j, d) do releases += 1

	if has_value {
		if want == .Ref {
			#partial switch j.ents[top].where_ {
			case .Var:
				if j.ents[top].kind == .Ref do moved = j.ents[top].reg
				else do nat_own(j, top)
			case .Const:
			case: nat_own(j, top)
			}
		} else if releases > 0 {
			jit_spill(j, top)
		}
	}
	for c, i in n.class {
		if c == .None || i == moved || i < f.n_locals && j.kinds[i] != .None && j.kinds[i] != .Ref do continue
		nat_release(j, nslot(i), c)
	}
	for d in 0 ..< top do nat_drop(j, d)
	if has_value {
		if want == .Ref {
			if from := nat_addr(j, top); from != nslot(0) do nat_copy(j, nslot(0), from)
		} else {
			jit_to_reg(j, top, 0) // rax or xmm0
		}
	}

	for x, i in j.fsaved do jit_sd(j, 0x10, x, jmem(RSP, j.fsave_at + 8 * i))
	jit_alu_imm(j, 0, jreg(RSP), j.frame)
	#reverse for r in j.saved do nat_pop_reg(j, r)
	jit_u8(j, 0xC3)
}
