// Running programs that loki-c -native compiled to machine code (native.odin).
//
// Locals and temporaries that aren't numbers or bools live in the VM's stack,
// as in the interpreter: a frame starts at `base` (r15), the locals first, then
// the expression stack. Numbers live in registers and the machine's stack.
// The code does common things itself and calls the nat_h_* procedures here for
// the rest, most of which is vm_op, the interpreter's own.
//
// Nothing is kept up to date for errors. Each place that can call out of the
// code is a Nat_Site, found by its return address, that says which slots of the
// frame own a reference and which line it is. nat_frames walks the machine's
// stack with them, for tracebacks and to release everything when a run fails.
package loki

import "base:runtime"
import "core:mem/virtual"
import "core:slice"

// How much of the machine's stack a thread may use for calls. The main thread
// of a Windows program has 1 MB, and host functions need some too.
@(private) NAT_STACK :: 512 * 1024

// Why code stops, for nat_h_raise.
@(private)
Nat_Error :: enum u8 {
	Div_Zero, Mod_Zero, Assertion, No_Return, Overflow,
	Null_Read, Null_Write, Null_Call, Null_Func_Field, Index,
}

@(private)
Nat_Helper :: enum u8 { Op, Next, Native, Iface, Value, Field, Raise, Release, Unique, Unpack, Pod, Cmp_S, Concat }

@(private)
Nat_Ctx :: struct {
	using jit: Jit_Ctx, // first: jit_emit_ins uses it
	last_sp:  u64,      // of the machine, at the last call out of the code
	vm_limit: rawptr,   // a frame that starts above this has no room
	closure:  ^Func_Obj, // for the function being entered, which takes the reference
	frame:    ^Value,   // for the operations that need the locals
	consts:   rawptr,
	inited:   rawptr,
	null:     Value,
	helpers:  [Nat_Helper]rawptr,

	vm:   ^VM,
	octx: runtime.Context,
	base: int,          // in the VM's stack, of the first frame of this run
	prev: ^Nat_Outer,   // the run that this one was called from
}

// What a nested run saves of the one around it.
@(private)
Nat_Outer :: struct {
	saved_rsp, last_sp: u64,
	base:   int,
	octx:   runtime.Context,
	prev:   ^Nat_Outer,
}

@(private)
Nat_Site :: struct {
	ret:   i32, // return address, from the start of the code
	func:  i32, // index in Nat_Program.funcs
	line:  i32,
	delta: i32, // calls of Loki functions: from this frame's base to the callee's
	floor: i32, // calls of helpers: operands start at this slot
	lives: i32, // index in Nat_Program.lives of the slots that own a reference
	count: i32,
}

@(private)
Nat_Func :: struct {
	func:  ^Func,
	entry: int,   // for arguments that are all in the VM's stack
	size:  int,
	frame: i32,   // of the machine's stack, without the return address
	refs:  []u16, // local slots that may own a reference
}

@(private)
Nat_Program :: struct {
	text:      []u8,
	sites:     []Nat_Site, // by ret
	lives:     []u16,
	funcs:     []Nat_Func,
	thunk:     int,
	thunk_ret: int, // return address of the outermost function
	max_slots: int, // most VM stack slots a frame needs
	extension: string, // that has to be on (extension.odin)
	tests:     bool,   // run the test blocks
	mem:       []byte `image:"-"`, // the code, executable
}

// The representation of a type in machine code. T is a tp_compute_type.
@(private)
nat_kind :: proc(t: ^Type) -> Jit_Kind {
	if t == nil do return .None
	#partial switch t.kind {
	case .Void: return .None
	case .Int, .Enum, .Rune, .Float, .Bool: return jit_kind_of_type(t)
	}
	return .Ref
}

// Makes the code executable. The program was just read from its image.
@(private)
nat_install :: proc(prog: ^Program) -> bool {
	n := &prog.nat
	mem, err := virtual.reserve_and_commit(uint(len(n.text)))
	if err != nil do return false
	copy(mem, n.text)
	if !virtual.protect(raw_data(mem), uint(len(mem)), {.Read, .Execute}) {
		virtual.release(raw_data(mem), uint(len(mem)))
		return false
	}
	n.mem = mem
	for &f in n.funcs do f.func.nat = &mem[f.entry]
	return true
}

@(private)
nat_destroy :: proc(prog: ^Program) {
	if len(prog.nat.mem) > 0 do virtual.release(raw_data(prog.nat.mem), uint(len(prog.nat.mem)))
	prog.nat.mem = nil
}

@(private)
nat_running :: #force_inline proc(vm: ^VM) -> bool { return vm.nat != nil && vm.nat.saved_rsp != 0 }

// --- walking the frames ------------------------------------------------------------

@(private)
Nat_Frame :: struct {
	site: ^Nat_Site,
	base: int,
}

@(private)
nat_site :: proc(n: ^Nat_Program, ret: u64) -> ^Nat_Site {
	at := i32(ret - u64(uintptr(raw_data(n.mem))))
	i, found := slice.binary_search_by(n.sites, at, proc(s: Nat_Site, at: i32) -> slice.Ordering {
		return .Less if s.ret < at else .Greater if s.ret > at else .Equal
	})
	return &n.sites[i] if found else nil
}

// The frames of the current run, the innermost first, and then of those around it.
@(private)
nat_frames :: proc(vm: ^VM, all: bool) -> []Nat_Frame {
	out := make([dynamic]Nat_Frame, context.temp_allocator)
	c := vm.nat
	if c == nil || c.saved_rsp == 0 do return nil
	n := &vm.prog.nat
	end := u64(uintptr(raw_data(n.mem))) + u64(n.thunk_ret)
	rsp, base, prev := c.last_sp, c.base, c.prev
	for {
		start := len(out)
		ret := (^u64)(uintptr(rsp - 8))^
		for ret != end {
			s := nat_site(n, ret)
			if s == nil do break
			append(&out, Nat_Frame{site = s})
			top := rsp + u64(n.funcs[s.func].frame)
			ret = (^u64)(uintptr(top))^
			rsp = top + 8
		}
		#reverse for &f in out[start:] {
			f.base = base
			base += int(f.site.delta)
		}
		if !all || prev == nil do break
		rsp, base, prev = prev.last_sp, prev.base, prev.prev
	}
	return out[:]
}

// A run failed: releases what its frames own, and the operands of the helper
// that failed, which are still on the stack.
@(private)
nat_unwind :: proc(c: ^Nat_Ctx) {
	vm := c.vm
	n := &vm.prog.nat
	for f, i in nat_frames(vm, false) {
		if i == 0 do for at in f.base + int(f.site.floor) ..< vm.sp do release(vm.stack[at])
		for s in n.lives[f.site.lives:][:f.site.count] do release(vm.stack[f.base + int(s)])
		for s in n.funcs[f.site.func].refs do release(vm.stack[f.base + int(s)])
	}
}
