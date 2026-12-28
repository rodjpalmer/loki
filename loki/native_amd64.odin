// The way in and out of machine code from loki-c -native: see native_run.odin.
// In a file of its own because only x86-64 has the calling convention of the code.
package loki

@(private)
Nat_Thunk :: #type proc "win64" (c: ^Nat_Ctx, entry: rawptr, base: ^Value, closure: ^Func_Obj) -> u64

@(private)
nat_context :: proc(vm: ^VM) -> ^Nat_Ctx {
	if vm.nat != nil do return vm.nat
	c := new(Nat_Ctx, vm.allocator)
	c.vm = vm
	c.helpers = {
		.Op = rawptr(nat_h_op), .Next = rawptr(nat_h_next), .Native = rawptr(nat_h_native),
		.Iface = rawptr(nat_h_iface), .Value = rawptr(nat_h_value), .Field = rawptr(nat_h_field),
		.Raise = rawptr(nat_h_raise), .Release = rawptr(nat_h_release), .Unique = rawptr(nat_h_unique),
		.Unpack = rawptr(nat_h_unpack), .Pod = rawptr(nat_h_pod), .Cmp_S = rawptr(nat_h_cmp_s), .Concat = rawptr(nat_h_concat),
	}
	vm.nat = c
	return c
}

// execute, for a function that is machine code.
@(private)
nat_execute :: proc(vm: ^VM, f: ^Func, argc: int, closure: ^Func_Obj) -> bool {
	c := nat_context(vm)
	base := vm.sp - argc
	here := u64(uintptr(&base))

	outer := Nat_Outer{c.saved_rsp, c.last_sp, c.base, c.octx, c.prev}
	first := c.prev == nil && c.saved_rsp == 0
	if first do c.stack_limit = here - min(here, NAT_STACK)
	room := len(vm.stack) - 2 * vm.prog.nat.max_slots - 256
	if base > room || here < c.stack_limit {
		vm_raise(vm, "call stack overflow (too much recursion)")
		if closure != nil do release(val_obj(.Func, &closure.hdr))
		for i in base ..< vm.sp do release(vm.stack[i])
		vm.sp = base
		return false
	}
	if !first do c.prev = &outer
	c.base = base
	c.octx = context
	c.trapped = 0
	c.globals = raw_data(vm.globals)
	c.inited = raw_data(vm.inited)
	c.consts = raw_data(vm.prog.consts)
	c.vm_limit = &vm.stack[room]
	r := (Nat_Thunk)(rawptr(&vm.prog.nat.mem[vm.prog.nat.thunk]))(c, f.nat, &vm.stack[base], closure)
	failed, x := c.trapped != 0, c.fret
	c.saved_rsp, c.last_sp, c.base, c.octx, c.prev = outer.saved_rsp, outer.last_sp, outer.base, outer.octx, outer.prev
	c.trapped = 0

	vm.sp = base
	if failed do return false
	#partial switch nat_kind(tp_compute_type(vm.prog, f.ret)) {
	case .None:  vm.stack[base] = {}
	case .Int:   vm.stack[base] = val_int(i64(r))
	case .UInt:  vm.stack[base] = val_uint(r)
	case .Float: vm.stack[base] = val_float(x)
	case .Bool:  vm.stack[base] = val_bool(r != 0)
	}
	vm.sp = base + 1
	return true
}

// --- called from the code ------------------------------------------------------------
//
// `sp` is the first free slot of the VM's stack. Those that return whether they
// worked have cleaned up everything if not.

@(private)
nat_index_of :: #force_inline proc "contextless" (vm: ^VM, p: ^Value) -> int {
	return int(uintptr(p) - uintptr(raw_data(vm.stack))) / size_of(Value)
}

@(private)
nat_h_op :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, a, b: i32, op: Op) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	if vm_op(vm, nat_index_of(vm, c.frame), Instr{op, a, b}) do return 1
	nat_unwind(c)
	return 0
}

// Str_Next, Str_Next_Char and Map_Next: 1 at the end, 2 with the next ones on the stack.
@(private)
nat_h_next :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, a, b: i32, op: Op) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	if !vm_op(vm, nat_index_of(vm, c.frame), Instr{op, a, b}) {
		nat_unwind(c)
		return 0
	}
	return 2 if vm.stack[vm.sp - 1].b else 1
}

@(private)
nat_h_native :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, f: i32, argc: i32) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	if call_native(vm, vm.prog.funcs[f], int(argc)) do return 1
	nat_unwind(c)
	return 0
}

// Finds what to call for a function value whose arguments are on the stack, as
// invoke does. Returns the code, 1 if it was a host function, which has been
// called, or 0. Takes over fv.
@(private)
nat_target :: proc(c: ^Nat_Ctx, fv: Value, argc: int) -> u64 {
	vm := c.vm
	argc := argc
	if fv.kind != .Func {
		vm_raise(vm, "call of a null function")
		return 0
	}
	fo := (^Func_Obj)(fv.obj)
	f := fo.func
	if recv, bound := func_bound(fo); bound {
		at := vm.sp - argc
		copy(vm.stack[at + 1:vm.sp + 1], vm.stack[at:vm.sp])
		retain(recv)
		vm.stack[at] = recv
		vm.sp += 1
		argc += 1
	}
	if f.nat != nil {
		if f.n_captures > 0 do c.closure = fo // the reference moves to the frame
		else do release(fv)
		return u64(uintptr(f.nat))
	}
	release(fv)
	if f.native != nil do return 1 if call_native(vm, f, argc) else 0
	vm_raise(vm, "%s() was not compiled, as nothing in the script calls it", f.name)
	return 0
}

@(private)
nat_h_iface :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, name: i32, argc: i32) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	f, fv, args := iface_target(vm, vm.prog.names[name], int(argc))
	r: u64
	switch {
	case f != nil && f.nat != nil: return u64(uintptr(f.nat))
	case f != nil && f.native != nil: r = 1 if call_native(vm, f, args) else 0
	case f != nil: vm_raise(vm, "%s() was not compiled, as nothing in the script calls it", f.name)
	case fv.kind != .Nil: r = nat_target(c, fv, args)
	}
	if r == 0 do nat_unwind(c)
	return r
}

@(private)
nat_h_value :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, _: i32, argc: i32) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	at := vm.sp - int(argc) - 1
	fv := vm.stack[at]
	drop_arg(vm, at, false)
	r := nat_target(c, fv, int(argc))
	if r == 0 do nat_unwind(c)
	return r
}

@(private)
nat_h_field :: proc "win64" (c: ^Nat_Ctx, sp: ^Value, field: i32, b: i32) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = nat_index_of(vm, sp)
	r: u64
	if fv, argc, ok := field_target(vm, int(field), b); ok do r = nat_target(c, fv, argc)
	if r == 0 do nat_unwind(c)
	return r
}

@(private)
nat_h_raise :: proc "win64" (c: ^Nat_Ctx, what: Nat_Error, x, y: i64) -> u64 {
	context = c.octx
	vm := c.vm
	vm.sp = 0 // no operands
	switch what {
	case .Div_Zero:   vm_raise(vm, "integer division by zero")
	case .Mod_Zero:   vm_raise(vm, "integer modulo by zero")
	case .Assertion:  vm_raise(vm, "assertion failed")
	case .Overflow:   vm_raise(vm, "call stack overflow (too much recursion)")
	case .Null_Read:  vm_raise(vm, "null reference (reading a field)")
	case .Null_Write: vm_raise(vm, "null reference (writing a field)")
	case .Null_Call:  vm_raise(vm, "null reference (calling %s)", vm.prog.funcs[x].name)
	case .Null_Func_Field: vm_raise(vm, "null reference (calling a function field)")
	case .Index:      vm_raise(vm, "index %d out of range (len %d)", x, y)
	case .No_Return:
		f := nat_frames(vm, false)[0]
		vm_raise(vm, "function '%s' reached its end without returning a value", vm.prog.nat.funcs[f.site.func].func.name)
	}
	nat_unwind(c)
	return 0
}

@(private)
nat_h_release :: proc "win64" (c: ^Nat_Ctx, o: ^Obj) {
	context = c.octx
	obj_dec(o)
}

// Before a value struct or array in `v` is written to: a copy if others share it.
@(private)
nat_h_unique :: proc "win64" (c: ^Nat_Ctx, v: ^Value) {
	context = c.octx
	n := clone_value(v^)
	release(v^)
	v^ = n
}

// A struct or array of plain numbers from memory.
@(private)
nat_h_unpack :: proc "win64" (c: ^Nat_Ctx, dst: ^Value, src: [^]u8, type: i32) {
	context = c.octx
	t := c.vm.prog.types[type]
	dst^ = unpack_value(t, src[:t.byte_size])
}

// A new struct of plain numbers, which the code fills in.
@(private)
nat_h_pod :: proc "win64" (c: ^Nat_Ctx, dst: ^Value, type: i32) {
	context = c.octx
	dst^ = val_obj(.Pod, &new_pod(c.vm.prog.types[type]).hdr)
}

@(private)
nat_h_cmp_s :: proc "win64" (c: ^Nat_Ctx, a, b: ^Value, op: i32) -> u64 {
	context = c.octx
	return 1 if cmp_str(str_view(a^), str_view(b^), op) else 0
}

// `own`: whether a (1) and b (2) are to be released.
@(private)
nat_h_concat :: proc "win64" (c: ^Nat_Ctx, dst, a, b: ^Value, own: i32) {
	context = c.octx
	x, y := a^, b^
	r := concat(x, y)
	if own & 1 != 0 do release(x)
	if own & 2 != 0 do release(y)
	dst^ = r
}
