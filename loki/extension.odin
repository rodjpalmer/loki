// Extensions: declarations a program gets only when it needs them.
//
// A host adds one with vm_add_extension. vm_load first compiles the script
// without any. Only if that fails, or the script defines the function the
// extension is for, does it try again with one switched on. So a script that
// doesn't use a big library neither pays for it nor has its names taken.
package loki

import "core:mem/virtual"
import "core:strings"

Extension :: struct {
	name: string,
	// Adds the preludes, modules and natives. May be called more than once.
	add: proc(vm: ^VM),
	// A script that defines this function needs the extension ("": none does)
	function: string,
	// Called before a program that uses the extension runs for the first time,
	// not when it is only compiled. Returns "" or why it can't run here.
	ready: proc(vm: ^VM) -> string,
}

// The extensions of a VM. At most one is on at a time; one that builds on
// another adds the other's declarations itself.
@(private)
Extensions :: struct {
	list:          [dynamic]Extension,
	active:        int, // index in list plus one; 0: none
	base_preludes: int, // how many preludes there are without one
	modules:       [dynamic]string, // paths of the active one's modules
	adding:        bool,
	ready:         bool, // the active one's ready() has been called
}

// Extensions are tried in the order they were added.
vm_add_extension :: proc(vm: ^VM, e: Extension) {
	context.allocator = vm.allocator
	append(&vm.ext.list, e)
}

// The extension the loaded program uses, or "".
vm_extension :: proc(vm: ^VM) -> string {
	return vm.ext.list[vm.ext.active - 1].name if vm.ext.active > 0 else ""
}

@(private)
ext_activate :: proc(vm: ^VM, which: int) {
	context.allocator = vm.allocator
	x := &vm.ext
	if x.active == which do return
	if x.active > 0 {
		for p in x.modules {
			key, src := delete_key(&vm.modules, p)
			delete(key)
			delete(src)
		}
		clear(&x.modules)
		for len(vm.preludes) > x.base_preludes {
			p := pop(&vm.preludes)
			delete(p.name)
			delete(p.source)
		}
	}
	x.active = which
	x.ready = false
	if which > 0 {
		x.base_preludes = len(vm.preludes)
		x.adding = true
		x.list[which - 1].add(vm)
		x.adding = false
	}
}

@(private)
ext_destroy :: proc(vm: ^VM) {
	delete(vm.ext.list)
	delete(vm.ext.modules) // the paths belong to vm.modules
}

// Builds the program, switching extensions on or off as it needs.
@(private)
build_extended :: proc(vm: ^VM, source, file: string) -> (prog: ^Program, err: string) {
	first := vm.ext.active
	prog, err = build_new_program(vm, source, file)
	if err == "" && !ext_missing(vm, prog) do return
	compiled := err == "" // but it needs an extension for one of its functions

	for i in 0 ..= len(vm.ext.list) {
		if i == first do continue
		if compiled && (i == 0 || !ext_wanted(vm.ext.list[i - 1], prog)) do continue
		ext_activate(vm, i)
		p, e := build_new_program(vm, source, file)
		if e == "" && !ext_missing(vm, p) {
			discard_program(prog)
			return p, ""
		}
		discard_program(p)
		// It fails either way. The error to show is the one from the extension
		// the script was written for: that gets past what stopped it without.
		if e != "" && e != err && (compiled || !strings.contains(e, "already declared") || ext_declares(vm, err)) {
			err = e
		}
	}
	ext_activate(vm, first)
	discard_program(prog)
	return nil, err
}

@(private = "file")
ext_wanted :: proc(e: Extension, prog: ^Program) -> bool {
	return e.function != "" && e.function in prog.func_by_name
}

// Does the program define a function that an extension is for, without having it?
@(private = "file")
ext_missing :: proc(vm: ^VM, prog: ^Program) -> bool {
	for e, i in vm.ext.list {
		if ext_wanted(e, prog) do return vm.ext.active != i + 1
	}
	return false
}

// Does the active extension have the name that an error is about: a function, or
// the collection of an import?
@(private = "file")
ext_declares :: proc(vm: ^VM, err: string) -> bool {
	a := strings.index_byte(err, '\'')
	if a < 0 do return false
	n := strings.index_byte(err[a + 1:], '\'')
	if n <= 0 do return false
	collection := strings.concatenate({err[a + 1:][:n], ":"}, context.temp_allocator)
	for name in vm.modules do if strings.has_prefix(name, collection) do return true
	call := strings.concatenate({" ", err[a + 1:][:n], "("}, context.temp_allocator)
	for p in vm.preludes[vm.ext.base_preludes:] do if strings.contains(p.source, call) do return true
	return false
}

@(private = "file")
build_new_program :: proc(vm: ^VM, source, file: string) -> (^Program, string) {
	prog := new(Program)
	prog.refs = 1
	prog.allocator = vm.allocator
	if virtual.arena_init_growing(&prog.arena) != .None {
		free(prog)
		return nil, "out of memory"
	}
	if err := build_program_in_arena(vm, prog, source, file); err != "" {
		kept := strings.clone(err, context.temp_allocator) // it is in the arena
		discard_program(prog)
		return nil, kept
	}
	return prog, ""
}

@(private = "file")
discard_program :: proc(prog: ^Program) {
	if prog == nil do return
	program_destroy(prog)
	free(prog)
}
