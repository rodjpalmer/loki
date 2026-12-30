package loki

import "core:strings"

// ---------------------------------------------------------------------------
// Running host functions for a compiled program
// ---------------------------------------------------------------------------
//
// tools/loki-tp turns a script into Odin. What the script does itself is
// compiled, but the modules' native functions (loki:fs, loki:json, ...) work on
// Values and look types up in a Program. A program that uses them therefore
// carries its source, loads it with run_init = false, and calls the natives
// through these procedures: no bytecode ever runs.

// Calls the native function `f`. The arguments stay the caller's; the result is
// owned. ok = false: a runtime error, in host_error(vm).
host_call :: proc(vm: ^VM, f: ^Func, args: []Value) -> (result: Value, ok: bool) {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false
	if vm.is_worker && !f.native_safe {
		vm_raise(vm, "%s() can only be called from the main script, not from a spawned function", f.name)
		return {}, false
	}
	r := native_call(vm, f, args)
	if vm.failed {
		release(r)
		return {}, false
	}
	return r, true
}

// Runs a query whose source is a table of a module (loki:data).
host_query :: proc(vm: ^VM, plan: ^Query_Plan, sources, params: []Value) -> (result: Value, ok: bool) {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false
	return execute_query(vm, plan, sources, params)
}

// The last runtime error, without the "runtime error: " in front.
host_error :: proc(vm: ^VM) -> string {
	return strings.trim_prefix(vm.err, "runtime error: ")
}

// A VM for another thread that shares vm's program. Free it with vm_destroy.
host_fork :: proc(vm: ^VM) -> ^VM {
	context.allocator = vm.allocator
	w := new(VM)
	w.allocator = vm.allocator
	w.stack = make([]Value, STACK_SIZE)
	w.frames = make([]Frame, MAX_FRAMES)
	w.print_proc = vm.print_proc
	w.gc.threshold = vm.gc.threshold
	w.is_worker = true
	w.root = strings.clone(vm.root)
	w.cwd = strings.clone(vm.cwd)
	w.mounts = mounts_clone(vm)
	w.pack = pack_retain(vm.pack)
	w.bastion = bastion_retain(vm.bastion)
	program_retain(vm.prog)
	w.prog = vm.prog
	return w
}

// A fixed array (T[N]) of owned items.
host_new_fixed_array :: proc(vm: ^VM, t: ^Type, items: []Value) -> Value {
	context.allocator = vm.allocator
	enter_vm(vm)
	v := zero_value(t)
	for x, i in items {
		fixed_array_set_cow(&v, i, x, vm.prog)
	}
	return v
}

// An empty map of type `t`.
host_new_map :: proc(vm: ^VM, t: ^Type) -> Value {
	context.allocator = vm.allocator
	enter_vm(vm)
	return zero_value(t)
}

// A slice over a new array of `n` zeroed elements.
host_new_array :: proc(vm: ^VM, elem: ^Type, n: int) -> Value {
	context.allocator = vm.allocator
	return new_array(elem, n)
}

// Fills an empty array with owned items.
host_array_set :: proc(vm: ^VM, a: ^Array_Obj, items: []Value) {
	context.allocator = vm.allocator
	if !is_packed_slice(a.elem) {
		append(&a.items, ..items)
		return
	}
	stride := a.elem.byte_size
	resize(&a.raw, len(items) * stride)
	for x, i in items {
		if stride > 0 do pack_value(a.elem, a.raw[i * stride:(i + 1) * stride], x)
		release(x)
	}
}

host_array_len :: proc(a: ^Array_Obj) -> int {
	if !is_packed_slice(a.elem) do return len(a.items)
	return len(a.raw) / max(a.elem.byte_size, 1)
}

// A function value that hosts can pass on and compare, but not call.
host_new_func :: proc(vm: ^VM, f: ^Func) -> Value {
	context.allocator = vm.allocator
	return new_func_value(f, {}, nil)
}
