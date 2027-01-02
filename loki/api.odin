package loki

import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:mem"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// Host API
// ---------------------------------------------------------------------------

vm_create :: proc(allocator := context.allocator) -> ^VM {
	context.allocator = allocator
	vm := new(VM)
	vm.allocator = allocator
	vm.stack = make([]Value, STACK_SIZE)
	vm.frames = make([]Frame, MAX_FRAMES)
	vm.print_proc = default_print
	vm.read_file = default_read_file
	vm.gc.threshold = 10_000
	vm.use_jit = JIT_SUPPORTED
	register_stdlib(vm)
	register_text(vm)
	register_io(vm)
	register_reflect(vm)
	register_serial(vm)
	register_uuid(vm)
	register_tokens(vm)
	register_math(vm)
	register_texture(vm)
	register_vector(vm)
	register_stats(vm)
	register_compress(vm)
	register_encode(vm)
	register_regex(vm)
	register_argparse(vm)
	return vm
}

VM_Thread_State :: struct {
	gc:   ^Collector,
	prog: ^Program,
}

VM_Stats :: struct {
	gc_roots:   int,
	gc_freed:   int,
	workers:    int,
	global_count: int,
}

vm_stats :: proc(vm: ^VM) -> VM_Stats {
	return VM_Stats{
		gc_roots = len(vm.gc.roots),
		gc_freed = vm.gc.freed,
		workers = len(vm.workers),
		global_count = len(vm.globals),
	}
}

// Makes `vm` the one whose collector and program are active on this thread.
// Every entry point that can drop references or inspect packed values calls this.
@(deferred_out = leave_vm)
enter_vm :: proc(vm: ^VM) -> VM_Thread_State {
	prev := VM_Thread_State{gc = current_gc, prog = current_prog}
	current_gc = &vm.gc
	current_prog = vm.prog
	return prev
}

leave_vm :: proc(prev: VM_Thread_State) {
	current_gc = prev.gc
	current_prog = prev.prog
}

// While a script has the whole terminal (loki:term's full_screen), what gives it
// back. Whoever shows an error or ends the program calls restore_console first:
// `defer` doesn't run after a runtime error, and the message would be lost with
// the screen.
console_restore: proc()
restore_console :: proc() {
	if console_restore != nil do console_restore()
}

vm_destroy :: proc(vm: ^VM) {
	context.allocator = vm.allocator
	enter_vm(vm)
	for i in 0 ..< vm.sp do release(vm.stack[i])
	vm.sp = 0
	for v in vm.globals do release(v)
	clear(&vm.globals)
	gc_collect(&vm.gc) // whatever is left is cyclic garbage (this closes queues too)
	// Workers see their queues close and return; wait for them.
	join_workers(vm)
	gc_collect(&vm.gc)
	delete(vm.gc.roots)
	delete(vm.globals)
	delete(vm.inited)
	if vm.prog != nil do program_release(vm.prog)
	delete(vm.stack)
	delete(vm.frames)
	delete(vm.natives)
	delete(vm.query_backends)
	for p in vm.preludes {
		delete(p.name)
		delete(p.source)
	}
	delete(vm.preludes)
	ext_destroy(vm)
	for k, v in vm.collections {
		delete(k)
		delete(v)
	}
	delete(vm.collections)
	for k, v in vm.modules {
		delete(k)
		delete(v)
	}
	delete(vm.modules)
	for k, v in vm.module_keys {
		delete(k)
		delete(v)
	}
	delete(vm.module_keys)
	delete(vm.root)
	delete(vm.cwd)
	mounts_free(vm.mounts)
	pack_close(vm.pack)
	bastion_release(vm.bastion)
	delete(vm.err)
	free(vm)
}

// Make a host procedure callable from scripts. The script declares it with
// `extern <ret> name(<params>);`. Bind before vm_load.
// Natives are thread_safe by default, meaning spawned functions may call them
// from their own threads (each with its own VM). Bind anything that touches
// shared host state (rendering, a window, game objects) with
// thread_safe = false: spawned functions then get a runtime error instead.
vm_bind :: proc(vm: ^VM, name: string, p: Native_Proc, thread_safe := true) {
	context.allocator = vm.allocator
	vm.natives[name] = Native_Entry{p = p, thread_safe = thread_safe}
}

// Register a query backend for a typed table struct (e.g. "data.Table",
// "data.ColumnTable", "data.Batch"). Queries (`from ... |> ...`) whose source
// is `base_type<T>` dispatch directly to `p` at runtime.
vm_register_query_backend :: proc(vm: ^VM, base_type: string, p: Query_Backend_Proc, thread_safe := true) {
	context.allocator = vm.allocator
	vm.query_backends[base_type] = Query_Backend_Entry{p = p, thread_safe = thread_safe}
}

vm_error :: proc(vm: ^VM) -> string { return vm.err }

// Non-fatal compile warnings emitted during the last successful vm_load.
vm_warnings :: proc(vm: ^VM) -> []string {
	if vm.prog == nil do return nil
	return vm.prog.warnings[:]
}

// Adds declarations (structs, enums, interfaces, externs, functions) that
// every script loaded afterwards can use, as if they were written at the top
// of the script. This is how libraries such as loki/sdl3 expose their API:
// vm_bind the natives, then vm_add_prelude their `extern` declarations.
vm_add_prelude :: proc(vm: ^VM, name: string, source: string) {
	context.allocator = vm.allocator
	append(&vm.preludes, Prelude_Source{name = strings.clone(name), source = strings.clone(source)})
}

// Compile and load a script. Calling it again with new source hot-reloads.
// With keep_globals, every global whose name and type are unchanged keeps its
// value (struct layouts must match; methods and code may change freely) and
// skips its initialiser. On a compile error the previous program stays active.
// With run_init = false the program is only compiled: globals keep their zero
// values and no script code runs. That is for tools that inspect vm.prog.
vm_load :: proc(vm: ^VM, source: string, file := "script", keep_globals := true, run_init := true) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false

	prog, err := build_extended(vm, source, file)
	if err == "" && run_init && vm.ext.active > 0 && !vm.ext.ready {
		if ready := vm.ext.list[vm.ext.active - 1].ready; ready != nil do err = ready(vm)
		vm.ext.ready = err == ""
	}
	if err != "" {
		set_error(vm, err)
		if prog != nil {
			program_destroy(prog)
			free(prog)
		}
		return false
	}

	return vm_install_program(vm, prog, keep_globals, run_init)
}

// Assemble and load a .lasm bytecode program. Unstable and for trusted code only:
// the VM trusts its bytecode invariants (verify = true runs verify_program first).
vm_load_asm :: proc(vm: ^VM, source: string, file := "script.lasm", keep_globals := true, run_init := true, verify := true) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false

	prog, err := assemble_program(vm, source, file)
	if err == "" && verify {
		err = verify_program(prog)
	}
	if err != "" {
		set_error(vm, err)
		if prog != nil {
			program_destroy(prog)
			free(prog)
		}
		return false
	}

	return vm_install_program(vm, prog, keep_globals, run_init)
}

@(private)
vm_install_program :: proc(vm: ^VM, prog: ^Program, keep_globals, run_init: bool) -> bool {
	// Carry global state across from the previous program.
	new_globals := make([dynamic]Value, len(prog.globals))
	new_inited := make([dynamic]bool, len(prog.globals))
	if old := vm.prog; old != nil {
		visited := make(map[^Obj]bool, allocator = context.temp_allocator)
		for gi, i in prog.globals {
			if !keep_globals do break
			if gi.is_const do continue
			oi, found := old.global_by_name[gi.name]
			if !found || !vm.inited[oi] do continue
			if !type_sig_equal(old.globals[oi].type, gi.type) do continue
			if remap_type(old.globals[oi].type, prog) == nil do continue
			v := vm.globals[oi]
			if !migrate_value(&v, prog, &visited) do continue
			new_globals[i] = v
			new_inited[i] = true
			vm.globals[oi] = {} // moved
		}
		for v in vm.globals do release(v)
		delete(vm.globals)
		delete(vm.inited)
		program_release(old) // workers still running the old code keep it alive
	}
	vm.globals = new_globals
	vm.inited = new_inited
	vm.prog = prog
	current_prog = prog

	if !run_init do return true

	// Initialise any globals that were not carried over.
	vm.jit_initing = true
	ok := execute(vm, prog.init, 0)
	vm.jit_initing = false
	if !ok do return false
	release(pop_v(vm))
	return true
}

// Call a script function by name. The returned value is owned by the caller:
// pass it to vm_release when done (ints/floats/bools need no release).
vm_call :: proc(vm: ^VM, name: string, args: ..Value) -> (result: Value, ok: bool) {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false
	if vm.prog == nil {
		set_error(vm, "no program loaded")
		return {}, false
	}
	f, found := vm.prog.func_by_name[name]
	if !found {
		set_error(vm, fmt.tprintf("no function named '%s'", name))
		return {}, false
	}
	if len(args) != len(f.params) {
		set_error(vm, fmt.tprintf("'%s' expects %d argument(s), got %d", name, len(f.params), len(args)))
		return {}, false
	}
	if vm.sp + len(args) + 256 >= len(vm.stack) {
		set_error(vm, "stack overflow")
		return {}, false
	}
	for a, i in args {
		a := a
		pt := f.params[i]
		if pt.kind == .Float && a.kind == .Int do a = val_float(f64(a.i))
		if !dyn_is(a, pt) && !(a.kind == .Nil && is_ref_type(pt)) {
			set_error(vm, fmt.tprintf("argument %d of '%s' must be a '%s'", i + 1, name, type_name(pt)))
			for j in 0 ..< i do release(pop_v(vm))
			return {}, false
		}
		retain(a)
		vm.stack[vm.sp] = a
		vm.sp += 1
	}
	if !execute(vm, f, len(args)) do return {}, false
	result = pop_v(vm)
	// Between top-level calls is a good moment to look for garbage cycles.
	if vm.fc == 0 && len(vm.gc.roots) > vm.gc.threshold do gc_collect(&vm.gc)
	return result, true
}

// Number of `test "..." { ... }` blocks declared in the loaded program.
vm_test_count :: proc(vm: ^VM) -> int {
	if vm.prog == nil do return 0
	return len(vm.prog.tests)
}

// Runs the i-th `test "..." { ... }` block. Returns the test's name, an error
// message if it failed (owned by the VM until the next call), and whether it
// passed.
vm_run_test :: proc(vm: ^VM, index: int) -> (name: string, err: string, ok: bool) {
	if vm.prog == nil || index < 0 || index >= len(vm.prog.tests) {
		set_error(vm, "test index out of range")
		return "", vm_error(vm), false
	}
	t := vm.prog.tests[index]
	res, call_ok := vm_call(vm, t.func.name)
	if !call_ok do return t.name, vm_error(vm), false
	if is_error(res) {
		msg := error_story(res)
		vm_release(vm, res)
		set_error(vm, msg)
		return t.name, vm_error(vm), false
	}
	vm_release(vm, res)
	return t.name, "", true
}

// Formats any runtime Value as Loki text (for REPLs, debuggers, and hosts).
vm_format_value :: proc(v: Value, quote_strings := false, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	format_value(&b, v, quote_strings)
	return strings.to_string(b)
}

Global_Summary :: struct {
	name:      string,
	type_name: string,
	value_str: string,
	is_const:  bool,
}

// Lists top-level user globals (excluding prelude and module-qualified names).
vm_list_globals :: proc(vm: ^VM, allocator := context.temp_allocator) -> []Global_Summary {
	if vm.prog == nil do return nil
	out := make([dynamic]Global_Summary, 0, len(vm.prog.globals), allocator)
	for gi, i in vm.prog.globals {
		if strings.index_byte(gi.name, '.') >= 0 do continue
		if gi.name == "PI" || gi.name == "TAU" do continue
		val_s := vm_format_value(vm.globals[i], true, allocator) if i < len(vm.globals) else "null"
		append(&out, Global_Summary{
			name      = gi.name,
			type_name = type_name(gi.type),
			value_str = val_s,
			is_const  = gi.is_const,
		})
	}
	return out[:]
}

Func_Summary :: struct {
	name:      string,
	signature: string,
}

// Lists top-level user functions (excluding prelude, externs, methods, and internal helpers).
vm_list_functions :: proc(vm: ^VM, allocator := context.temp_allocator) -> []Func_Summary {
	if vm.prog == nil do return nil
	out := make([dynamic]Func_Summary, 0, 16, allocator)
	for f in vm.prog.funcs {
		if f.native != nil || f.is_lambda || f.owner != nil do continue
		if strings.has_prefix(f.name, "__") || strings.index_byte(f.name, '.') >= 0 do continue
		if f.decl != nil && f.decl.module != nil && (f.decl.module.is_prelude || f.decl.module.key != "") do continue
		b := strings.builder_make(allocator)
		fmt.sbprintf(&b, "%s %s(", type_name(f.ret), f.name)
		for p, pi in f.params {
			if pi > 0 do strings.write_string(&b, ", ")
			strings.write_string(&b, type_name(p))
		}
		strings.write_byte(&b, ')')
		append(&out, Func_Summary{name = f.name, signature = strings.to_string(b)})
	}
	return out[:]
}

// Lists top-level user types (structs, interfaces, enums; excluding prelude and modules).
vm_list_types :: proc(vm: ^VM, allocator := context.temp_allocator) -> []string {
	if vm.prog == nil do return nil
	out := make([dynamic]string, 0, 16, allocator)
	for t in vm.prog.types {
		if t.kind != .Struct && t.kind != .Interface && t.kind != .Enum do continue
		if t.name == "Any" || strings.index_byte(t.name, '.') >= 0 do continue
		if t.name in vm.prog.prelude_names do continue
		kind_s := "struct" if t.is_value else "class"
		if t.kind == .Interface do kind_s = "interface"
		if t.kind == .Enum do kind_s = "enum"
		append(&out, fmt.aprintf("%s %s", kind_s, t.name, allocator = allocator))
	}
	return out[:]
}

// Reclaims unreachable reference cycles now. Returns the number of objects freed.
// (Also runs automatically after vm_call once enough candidates pile up, and
// scripts can call collect().)
vm_collect :: proc(vm: ^VM) -> int {
	context.allocator = vm.allocator
	enter_vm(vm)
	return gc_collect(&vm.gc)
}

// Calls a function value the script handed over (a callback). Bound
// receivers and captures work as in the script. The result is owned.
vm_call_value :: proc(vm: ^VM, fv: Value, args: ..Value) -> (result: Value, ok: bool) {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false
	if fv.kind != .Func {
		set_error(vm, "vm_call_value: not a function (null?)")
		return {}, false
	}
	fo := (^Func_Obj)(fv.obj)
	f := fo.func
	recv, bound := func_bound(fo)
	expect := len(f.params) + (1 if f.owner != nil else 0)
	if len(args) + (1 if bound else 0) != expect {
		set_error(vm, fmt.tprintf("'%s' expects %d argument(s), got %d", f.name, expect - (1 if bound else 0), len(args)))
		return {}, false
	}
	if vm.sp + len(args) + 257 >= len(vm.stack) {
		set_error(vm, "stack overflow")
		return {}, false
	}
	argc := 0
	if bound {
		retain(recv)
		vm.stack[vm.sp] = recv
		vm.sp += 1
		argc += 1
	}
	for a in args {
		retain(a)
		vm.stack[vm.sp] = a
		vm.sp += 1
		argc += 1
	}
	closure: ^Func_Obj
	if f.n_captures > 0 {
		retain(fv)
		closure = fo
	}
	if !execute(vm, f, argc, closure) do return {}, false
	result = pop_v(vm)
	if vm.fc == 0 && len(vm.gc.roots) > vm.gc.threshold do gc_collect(&vm.gc)
	return result, true
}

// --- message queues from the host ---

// Sends a value through a MessageQueue the script gave you (for example the
// result of a spawn() stored in a global). The value is copied.
queue_send :: proc(vm: ^VM, q: Value, v: Value) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	if q.kind != .Queue || vm.prog == nil do return false
	qo := (^Queue_Obj)(q.obj)
	return channel_send(qo.ch, qo.side, encode_for(vm.prog, v))
}

// Takes the next message without waiting. The value is owned.
queue_try_recv :: proc(vm: ^VM, q: Value) -> (Value, bool) {
	context.allocator = vm.allocator
	enter_vm(vm)
	if q.kind != .Queue || vm.prog == nil do return {}, false
	qo := (^Queue_Obj)(q.obj)
	msg, got := channel_recv(qo.ch, qo.side, false)
	if !got do return {}, false
	vals, ok := decode_and_free(msg, qo.ch.allocator, vm.prog)
	if !ok || len(vals) == 0 do return {}, false
	return vals[0], true
}

vm_has_function :: proc(vm: ^VM, name: string) -> bool {
	if vm.prog == nil do return false
	_, ok := vm.prog.func_by_name[name]
	return ok
}

vm_release :: proc(vm: ^VM, v: Value) {
	context.allocator = vm.allocator
	enter_vm(vm)
	release(v)
}

// Takes an extra reference (for hosts that store a value they were lent).
vm_retain :: proc(vm: ^VM, v: Value) {
	retain(v)
}

// Borrowed view of a global (no release needed; valid until it changes).
vm_get_global :: proc(vm: ^VM, name: string) -> (Value, bool) {
	if vm.prog == nil do return {}, false
	i, ok := vm.prog.global_by_name[name]
	if !ok do return {}, false
	return vm.globals[i], true
}

// Sets a global. `v` is retained, so the caller still owns its copy.
vm_set_global :: proc(vm: ^VM, name: string, v: Value) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	if vm.prog == nil do return false
	i, ok := vm.prog.global_by_name[name]
	if !ok do return false
	v := v
	t := vm.prog.globals[i].type
	if t.kind == .Float && v.kind == .Int do v = val_float(f64(v.i))
	if !dyn_is(v, t) && !(v.kind == .Nil && is_ref_type(t)) do return false
	retain(v)
	release(vm.globals[i])
	vm.globals[i] = v
	vm.inited[i] = true
	return true
}

// --- value helpers for hosts and natives -----------------------------------------------

vm_string :: proc(vm: ^VM, s: string) -> Value {
	context.allocator = vm.allocator
	return make_string(s)
}

// A binary value holding a copy of `data`. Owned.
vm_binary :: proc(vm: ^VM, data: []u8) -> Value {
	context.allocator = vm.allocator
	return make_binary(data)
}

as_int :: proc(v: Value) -> i64 {
	#partial switch v.kind {
	case .Int:   return v.i
	case .UInt:  return i64(v.uv)
	case .Float: return i64(v.f)
	case .Bool:  return 1 if v.b else 0
	}
	return 0
}

as_uint :: proc(v: Value) -> u64 {
	#partial switch v.kind {
	case .UInt:  return v.uv
	case .Int:   return u64(v.i)
	case .Float: return u64(v.f)
	case .Bool:  return 1 if v.b else 0
	}
	return 0
}

as_float :: proc(v: Value) -> f64 {
	#partial switch v.kind {
	case .Float: return v.f
	case .Int:   return f64(v.i)
	case .UInt:  return f64(v.uv)
	}
	return 0
}

as_bool :: proc(v: Value) -> bool { return v.kind == .Bool && v.b }

is_int    :: proc(v: Value) -> bool { return v.kind == .Int || v.kind == .UInt }
is_float  :: proc(v: Value) -> bool { return v.kind == .Float }
is_bool   :: proc(v: Value) -> bool { return v.kind == .Bool }
is_string :: proc(v: Value) -> bool { return v.kind == .Str }
is_binary :: proc(v: Value) -> bool { return v.kind == .Bin }
is_null   :: proc(v: Value) -> bool { return v.kind == .Nil }

as_type    :: proc(v: Value) -> ^Type { return v.type if v.kind == .Type else nil }
type_value :: proc(t: ^Type) -> Value { return val_type(t) }

glob_match_text :: proc(pattern, text: string, ci := false) -> bool {
	return glob_match(pattern, text, nil, ci)
}

// Borrowed; copy it if you keep it past the value's lifetime.
as_string :: proc(v: Value) -> string {
	if v.kind != .Str do return ""
	return str_view(v)
}

// The bytes of a binary (or string). Borrowed, and read-only.
as_bytes :: proc(v: Value) -> []u8 {
	if v.kind != .Bin && v.kind != .Str do return nil
	return transmute([]u8)str_view(v)
}

// Copies a value of `from`'s program into `to`, which runs another program.
// Types are matched by name and layout. ok = false: `to`'s program has no such
// type, or it is a function or a queue, which belong to one program. Owned.
vm_copy_value :: proc(from, to: ^VM, v: Value) -> (copied: Value, ok: bool) {
	if from.prog == nil || to.prog == nil do return {}, false
	v := v
	failed := v.kind == .Err // the same object as an Error
	if failed do v.kind = .Struct
	context.allocator = to.allocator
	msg: Message
	{
		enter_vm(from)
		msg = encode_for(from.prog, v)
	}
	enter_vm(to)
	values, _ := decode_and_free(msg, to.allocator, from.prog)
	copied = values[0]
	visited := make(map[^Obj]bool, allocator = context.temp_allocator)
	if !migrate_value(&copied, to.prog, &visited, across = true) {
		release(copied)
		return {}, false
	}
	if failed do copied.kind = .Err
	return copied, true
}

// The type a value has at runtime, for messages.
vm_type_name :: proc(vm: ^VM, v: Value) -> string {
	#partial switch v.kind {
	case .Func:  return "function"
	case .Queue: return "MessageQueue"
	case .Slice: if v.obj == nil do return "slice"
	}
	t := type_of_value(vm.prog, v)
	return type_name(t) if t != nil else "null"
}

// --- errors as results ---

// In the order of the script's ErrorKind.
Error_Kind :: enum i64 { Failed, NotFound, Exists, Denied, Invalid, Closed, Timeout, Unreachable, End }

// What a native declared `extern T! name(...)` returns when it fails. The
// script has to deal with it, unlike vm_raise, which stops the script and is
// for mistakes in it. For success, return the plain T (for void!: {}).
vm_fail :: proc(vm: ^VM, kind: Error_Kind, format: string, args: ..any) -> Value {
	v := vm_new_struct(vm, "Error")
	struct_set(v, "kind", val_int(i64(kind)))
	struct_set(v, "message", vm_string(vm, fmt.tprintf(format, ..args)))
	v.kind = .Err
	return v
}

// Did a script function that returns T! (say, through vm_call) return an error?
is_error :: proc(v: Value) -> bool { return v.kind == .Err }

// Borrowed; "" if it isn't an error.
error_message :: proc(v: Value) -> string {
	if v.kind != .Err do return ""
	return str_view((^Struct_Obj)(v.obj).fields[1])
}

// The error that led to v, or {} if there is none. Borrowed, and an error like v.
error_instigator :: proc(v: Value) -> Value {
	if v.kind != .Err do return {}
	by := (^Struct_Obj)(v.obj).fields[2]
	if by.kind == .Struct do by.kind = .Err
	return by
}

// The message and those of the errors that led to it, a line each, to show to
// a person when nobody handled the error.
error_story :: proc(v: Value, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, error_message(v))
	by := error_instigator(v)
	for i := 0; i < 64 && by.kind == .Err; i += 1 {
		strings.write_string(&b, "\n  caused by: ")
		strings.write_string(&b, error_message(by))
		by = error_instigator(by)
	}
	return strings.to_string(b)
}

error_kind :: proc(v: Value) -> Error_Kind {
	if v.kind != .Err do return .Failed
	return Error_Kind((^Struct_Obj)(v.obj).fields[0].i)
}

// Elements of a slice value (borrowed).
as_slice :: proc(v: Value) -> []Value {
	if v.kind != .Slice do return nil
	return slice_items(v)
}

// Creates a struct of the named script type with every field at its zero
// value (for natives that return structs). Owned. Returns null if the loaded
// program has no struct with that name.
vm_new_struct :: proc(vm: ^VM, type_name: string) -> Value {
	context.allocator = vm.allocator
	if vm.prog == nil do return {}
	t, ok := vm.prog.type_by_name[type_name]
	if !ok || t.kind != .Struct do return {}
	return vm_new_struct_type(vm, t)
}

// Creates a zero-initialized struct of `t` (owned).
vm_new_struct_type :: proc(vm: ^VM, t: ^Type) -> Value {
	context.allocator = vm.allocator
	if t == nil || t.kind != .Struct do return {}
	if t.is_value do return zero_value(t)
	so := new_struct(t)
	for f, i in t.fields do so.fields[i] = zero_value(f.type)
	return val_obj(.Struct, &so.hdr)
}

// Creates a struct/class/POD/inline value of type `t` from owned field values `fields`.
vm_make_struct_values :: proc(vm: ^VM, t: ^Type, fields: []Value) -> Value {
	context.allocator = vm.allocator
	if t == nil || t.kind != .Struct {
		for x in fields do release(x)
		return {}
	}
	switch t.layout {
	case .Inline:
		buf: [8]u8
		for f, i in t.fields {
			if i < len(fields) {
				pack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size], fields[i])
				release(fields[i])
			}
		}
		raw: u64 = 0
		if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
		return val_packed(t, raw)
	case .Pod:
		po := new_pod(t)
		for f, i in t.fields {
			if i < len(fields) {
				pack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size], fields[i])
				release(fields[i])
			}
		}
		return val_obj(.Pod, &po.hdr)
	case .Heap, .Ref:
		so := new_struct(t)
		for f, i in t.fields {
			if i < len(fields) {
				so.fields[i] = fields[i]
			} else {
				so.fields[i] = zero_value(f.type)
			}
		}
		return val_obj(.Struct, &so.hdr)
	}
	return {}
}

// Creates a slice with element type `elem`, taking ownership of `items`.
vm_new_slice_type :: proc(vm: ^VM, elem: ^Type, items: []Value) -> Value {
	context.allocator = vm.allocator
	if elem == nil {
		for x in items do release(x)
		return {}
	}
	if is_packed_slice(elem) {
		v := new_array(elem, len(items))
		a := (^Array_Obj)(v.obj)
		stride := elem.byte_size
		for item, i in items {
			if stride > 0 do pack_value(elem, a.raw[i * stride : (i + 1) * stride], item)
			release(item)
		}
		return v
	}
	v := new_array(elem, 0)
	a := (^Array_Obj)(v.obj)
	append(&a.items, ..items)
	v.len = i32(len(items))
	return v
}

// Sets field `i` of a struct/POD value directly, taking ownership of `x`.
struct_set_index :: proc(v: Value, i: int, x: Value) -> bool {
	if v.kind == .Pod {
		po := (^Pod_Obj)(v.obj)
		if i < 0 || i >= len(po.type.fields) {
			release(x)
			return false
		}
		f := po.type.fields[i]
		pack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size], x)
		release(x)
		return true
	}
	if v.kind != .Struct {
		release(x)
		return false
	}
	so := (^Struct_Obj)(v.obj)
	if i < 0 || i >= len(so.fields) {
		release(x)
		return false
	}
	old := so.fields[i]
	so.fields[i] = x
	release(old)
	return true
}

// Sets a field by name on a struct, POD, or inline packed struct pointer, taking ownership of `x`.
struct_set_ptr :: proc(v: ^Value, name: string, x: Value) -> bool {
	if v.kind == .Packed {
		t := packed_type(v^)
		if t == nil { release(x); return false }
		i := field_index(t, name)
		if i < 0 { release(x); return false }
		f := t.fields[i]
		buf: [8]u8
		raw := v.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		pack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size], x)
		release(x)
		raw = 0
		if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
		v.uv = raw
		return true
	}
	return struct_set(v^, name, x)
}

// Reads an OWNED field value by index from any struct, POD, or inline packed struct.
struct_get_index :: proc(v: Value, i: int) -> Value {
	#partial switch v.kind {
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		if i < 0 || i >= len(so.fields) do return {}
		out := so.fields[i]
		retain(out)
		return out
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		if i < 0 || i >= len(po.type.fields) do return {}
		f := po.type.fields[i]
		return unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size])
	case .Packed:
		t := packed_type(v)
		if t == nil || i < 0 || i >= len(t.fields) do return {}
		f := t.fields[i]
		buf: [8]u8
		raw := v.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		return unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size])
	}
	return {}
}

// Number of fields on a struct/POD/inline value (0 if not a struct/class).
struct_field_count :: proc(v: Value) -> int {
	#partial switch v.kind {
	case .Struct: return len((^Struct_Obj)(v.obj).fields)
	case .Pod:    return len((^Pod_Obj)(v.obj).type.fields)
	case .Packed:
		t := packed_type(v)
		return len(t.fields) if t != nil else 0
	}
	return 0
}

// Borrowed slice of a struct value's fields (only for heap Struct_Obj).
struct_fields :: proc(v: Value) -> []Value {
	if v.kind != .Struct do return nil
	return (^Struct_Obj)(v.obj).fields
}

// Sets a struct/POD field by name, taking ownership of `x` and releasing the old
// value. The caller must pass a value of the field's type (ints for enums).
// For inline packed structs (<= 8 bytes), use struct_set_ptr(&v, name, x).
struct_set :: proc(v: Value, name: string, x: Value) -> bool {
	if v.kind == .Pod {
		po := (^Pod_Obj)(v.obj)
		i := field_index(po.type, name)
		if i < 0 {
			release(x)
			return false
		}
		f := po.type.fields[i]
		pack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size], x)
		release(x)
		return true
	}
	if v.kind != .Struct {
		release(x)
		return false
	}
	so := (^Struct_Obj)(v.obj)
	i := field_index(so.type, name)
	if i < 0 {
		release(x)
		return false
	}
	old := so.fields[i]
	so.fields[i] = x
	release(old)
	return true
}

// A new slice of the named element type ("float", "int", "string",
// "vec2.Vec2", ...), taking ownership of `items`, which must be values of
// that type. Owned. Null if the program has no such slice type: one exists
// whenever a script or prelude mentions it (e.g. a `float[]` parameter).
vm_new_slice :: proc(vm: ^VM, elem: string, items: []Value) -> Value {
	context.allocator = vm.allocator
	if vm.prog == nil do return {}
	et, ok := vm.prog.type_by_name[elem]
	if !ok do return {}
	st, has := vm.prog.slice_types[et]
	if !has {
		for x in items do release(x)
		return {}
	}
	return vm_new_slice_type(vm, st.elem, items)
}

// Field of a struct/POD/inline value by name.
struct_field :: proc(v: Value, name: string) -> (Value, bool) {
	#partial switch v.kind {
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		i := field_index(so.type, name)
		if i < 0 do return {}, false
		return so.fields[i], true
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		i := field_index(po.type, name)
		if i < 0 do return {}, false
		f := po.type.fields[i]
		return unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size]), true
	case .Packed:
		t := packed_type(v)
		if t == nil do return {}, false
		i := field_index(t, name)
		if i < 0 do return {}, false
		f := t.fields[i]
		buf: [8]u8
		raw := v.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		return unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size]), true
	}
	return {}, false
}

// --- maps (for hosts and natives) ---

// Value stored under `key` (borrowed).
map_get :: proc(m: Value, key: Value) -> (Value, bool) {
	if m.kind != .Map do return {}, false
	return map_lookup((^Map_Obj)(m.obj), key)
}

// Stores `val` under `key`, taking ownership of both. Keys must be the map's
// key type (ints for enums); use vm_string for string keys.
map_set :: proc(vm: ^VM, m: Value, key, val: Value) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	if m.kind != .Map {
		release(key)
		release(val)
		return false
	}
	map_put((^Map_Obj)(m.obj), key, val)
	return true
}

map_count :: proc(m: Value) -> int {
	if m.kind != .Map do return 0
	return (^Map_Obj)(m.obj).count
}

// Iterates in insertion order (borrowed keys and values):
//     cursor := 0
//     for k, v in loki.map_iterate(m, &cursor) { ... }
map_iterate :: proc(m: Value, cursor: ^int) -> (key: Value, val: Value, ok: bool) {
	if m.kind != .Map do return
	mo := (^Map_Obj)(m.obj)
	e := map_next(mo, cursor^)
	if e < 0 do return
	cursor^ = e + 1
	return mo.kv[2 * e], mo.kv[2 * e + 1], true
}

// Creates an empty map for a script type name such as "map[string]int"
// (the type must appear somewhere in the loaded program). Owned.
vm_new_map :: proc(vm: ^VM, type_name_: string) -> Value {
	context.allocator = vm.allocator
	if vm.prog == nil do return {}
	for t in vm.prog.types {
		if t.kind == .Map && type_name(t) == type_name_ do return new_map(t)
	}
	return {}
}

// Formats any value, e.g. for logging from the host. Temp-allocated.
value_format :: proc(v: Value) -> string {
	b := strings.builder_make(context.temp_allocator)
	format_value(&b, v, true)
	return strings.to_string(b)
}

int_value   :: val_int
float_value :: val_float
bool_value  :: val_bool

// ---------------------------------------------------------------------------
// internals
// ---------------------------------------------------------------------------

@(private)
set_error :: proc(vm: ^VM, msg: string) {
	delete(vm.err, vm.allocator)
	vm.err = strings.clone(msg, vm.allocator)
	vm.failed = true
}

@(private)
default_print :: proc(vm: ^VM, s: string) {
	fmt.println(s)
}

@(private)
build_program_in_arena :: proc(vm: ^VM, prog: ^Program, source: string, file: string) -> string {
	context.allocator = virtual.arena_allocator(&prog.arena)
	// Names in the program point into the source text, so the program keeps
	// its own copy: the host may free its buffer as soon as vm_load returns.
	err := build_program(vm, prog, strings.clone(source), strings.clone(file))
	if err == "" && vm.use_jit do jit_compile_program(prog)
	return err
}

@(private)
build_program :: proc(vm: ^VM, prog: ^Program, source: string, file: string) -> string {
	program_init_builtins(prog)
	ast: File_AST
	type_names: map[string]bool    // every declared type by full name
	prelude_types: map[string]bool // prelude types, visible from every module

	// preludes: the standard library and host libraries, shared by every module
	preludes: [dynamic]^Module
	add_prelude :: proc(list: ^[dynamic]^Module, text, name: string) {
		m := new(Module)
		m.path = name
		m.source = text
		m.is_prelude = true
		append(list, m)
	}
	add_prelude(&preludes, PRELUDE, "prelude")
	add_prelude(&preludes, TEXT_PRELUDE, "prelude")
	add_prelude(&preludes, REFLECT_PRELUDE, "prelude")
	for lib in vm.preludes do add_prelude(&preludes, lib.source, lib.name)
	for m in preludes {
		toks, err := tokenize(m.source, m.path)
		if err != "" do return err
		m.toks = toks
		collect_type_names(m, &type_names, &prelude_types)
	}

	// the script and everything it imports, dependencies first
	modules, lerr := load_modules(vm, source, file)
	if lerr != "" do return lerr
	for m in modules {
		collect_type_names(m, &type_names, &prelude_types)
		append(&prog.modules, Module_Info{key = m.key, path = m.path, virtual = m.virtual})
		if m.key == "" {
			for alias, target in m.aliases do prog.root_aliases[alias] = target
		}
		if m.virtual {
			prog.library_keys[m.key] = true
		} else {
			append(&prog.files, m.path)
		}
	}

	for m in preludes {
		if err := parse_module(&ast, m, &type_names, &prelude_types); err != "" do return err
	}
	for m in modules {
		if err := parse_module(&ast, m, &type_names, &prelude_types); err != "" do return err
	}
	for name in prelude_types do prog.prelude_names[name] = true
	return compile_program(vm, prog, &ast, file)
}

// Finds the equivalent of an old program's type in a new program.
// Struct layouts must match exactly; methods may differ.
@(private)
remap_type :: proc(t: ^Type, np: ^Program, known := false) -> ^Type {
	context.allocator = virtual.arena_allocator(&np.arena)
	if t.kind == .Slice {
		e := remap_type(t.elem, np, known)
		if e == nil do return nil
		if known do return np.slice_types[e]
		return slice_of(np, e)
	}
	if t.kind == .Fixed_Array {
		e := remap_type(t.elem, np, known)
		if e == nil do return nil
		if known do return np.fixed_types[Fixed_Key{e, t.array_len}]
		return fixed_array_of(np, e, t.array_len)
	}
	if t.kind == .Result {
		e := remap_type(t.elem, np, known)
		if e == nil do return nil
		if known do return np.result_types[e]
		return result_of(np, e)
	}
	if t.kind == .Map {
		k := remap_type(t.key, np, known)
		v := remap_type(t.elem, np, known)
		if k == nil || v == nil do return nil
		if known do return np.map_types[[2]^Type{k, v}]
		return map_of(np, k, v)
	}
	if t.kind == .Table {
		b := remap_type(t.key, np, known)
		r := remap_type(t.elem, np, known)
		if b == nil || r == nil do return nil
		if known do return np.table_types[[2]^Type{b, r}]
		return table_of(np, b, r)
	}
	if t.kind == .Func {
		params := make([]^Type, len(t.params), context.temp_allocator)
		for p, i in t.params {
			params[i] = remap_type(p, np, known)
			if params[i] == nil do return nil
		}
		ret := remap_type(t.ret, np, known)
		if ret == nil do return nil
		if known do return np.func_types[func_type_name(params, ret, t.has_this)]
		return func_type_of(np, params, ret, t.has_this)
	}
	nt, ok := np.type_by_name[t.name]
	if !ok || nt.kind != t.kind do return nil
	if t.kind == .Struct {
		if t.is_value != nt.is_value || t.layout != nt.layout || t.byte_size != nt.byte_size || len(t.fields) != len(nt.fields) do return nil
		for f, i in t.fields {
			if f.name != nt.fields[i].name || !type_sig_equal(f.type, nt.fields[i].type) do return nil
		}
	}
	return nt
}

// Re-points a value's runtime type info at the new program and detaches it
// from the old program's immortal string constants.
@(private)
migrate_value :: proc(v: ^Value, np: ^Program, visited: ^map[^Obj]bool, across := false) -> bool {
	#partial switch v.kind {
	case .Type:
		// By name: unlike a value, a type may change its fields.
		nt, ok := np.type_by_name[v.type.name]
		if !ok || nt.kind != v.type.kind do nt = remap_type(v.type, np, across)
		if nt == nil do return false
		v.type = nt
		return true
	case .Str, .Bin:
		if v.obj != nil && v.obj.rc < 0 {
			kind := v.kind
			v^ = make_string(str_view(v^))
			v.kind = kind
		}
		return true
	case .Slice:
		if v.obj == nil do return true
		if r, seen := visited[v.obj]; seen do return r
		visited[v.obj] = true
		a := (^Array_Obj)(v.obj)
		ne := remap_type(a.elem, np, across)
		if ne == nil { visited[v.obj] = false; return false }
		a.elem = ne
		if !is_packed_slice(ne) {
			for &item in a.items {
				if !migrate_value(&item, np, visited, across) { visited[v.obj] = false; return false }
			}
		}
		return true
	case .Map:
		if r, seen := visited[v.obj]; seen do return r
		visited[v.obj] = true
		m := (^Map_Obj)(v.obj)
		nk := remap_type(m.key_type, np, across)
		nv := remap_type(m.val_type, np, across)
		if nk == nil || nv == nil { visited[v.obj] = false; return false }
		m.key_type = nk
		m.val_type = nv
		// Keys' bytes don't change (constant strings are copied, not altered),
		// so the stored hashes stay valid.
		for &item in m.kv {
			if !migrate_value(&item, np, visited, across) { visited[v.obj] = false; return false }
		}
		return true
	case .Queue:
		return !across
	case .Func:
		if across do return false
		fo := (^Func_Obj)(v.obj)
		nf := find_func_named(np, fo.func.name)
		// Same name, same shape (lambdas are named by position, so check).
		if nf == nil || len(nf.params) != len(fo.func.params) || nf.n_captures != fo.func.n_captures ||
		   (nf.owner == nil) != (fo.func.owner == nil) {
			return false
		}
		if fo.rc < 0 {
			v^ = func_ref_in(np, nf) // plain reference: the new program's immortal one
			return true
		}
		if r, seen := visited[v.obj]; seen do return r
		visited[v.obj] = true
		fo.func = nf
		for &item in fo.vals {
			if !migrate_value(&item, np, visited, across) { visited[v.obj] = false; return false }
		}
		return true
	case .Int:
		if ot := boxed_type(v^); ot != nil {
			nt := remap_type(ot, np, across)
			if nt == nil do return false
			v.off = i32(nt.index)
		}
		return true
	case .Packed:
		ot := packed_type(v^)
		if ot == nil do return false
		nt := remap_type(ot, np, across)
		if nt == nil do return false
		v.off = i32(nt.index)
		return true
	case .Pod:
		if r, seen := visited[v.obj]; seen do return r
		visited[v.obj] = true
		po := (^Pod_Obj)(v.obj)
		nt := remap_type(po.type, np, across)
		if nt == nil { visited[v.obj] = false; return false }
		po.type = nt
		return true
	case .Struct:
		if r, seen := visited[v.obj]; seen do return r
		visited[v.obj] = true
		so := (^Struct_Obj)(v.obj)
		nt := remap_type(so.type, np, across)
		if nt == nil { visited[v.obj] = false; return false }
		so.type = nt
		for &f in so.fields {
			if !migrate_value(&f, np, visited, across) { visited[v.obj] = false; return false }
		}
		return true
	}
	return true
}

@(private)
find_func_named :: proc(prog: ^Program, name: string) -> ^Func {
	for f in prog.funcs {
		if f.name == name do return f
	}
	return nil
}

@(private)
func_ref_in :: proc(np: ^Program, f: ^Func) -> Value {
	context.allocator = virtual.arena_allocator(&np.arena)
	return func_ref(f)
}

// ---------------------------------------------------------------------------
// Standard library (declared in the prelude, implemented here)
// ---------------------------------------------------------------------------

PRELUDE :: `
// Why something failed. A function that returns T! gives a T or an Error.
enum ErrorKind { Failed, NotFound, Exists, Denied, Invalid, Closed, Timeout, Unreachable, End }

class Error {
    ErrorKind kind;      // to test
    string message;      // to show
    Error instigator;    // the error that led to this one, or null

    // The error that started it all; this one if nothing led to it.
    Error root() {
        Error e = this;
        for (int i : 0..64) {              // in case a script made a circle
            if (e.instigator == null) return e;
            e = e.instigator;
        }
        return e;
    }
    // Is this error, or one that led to it, of that kind?
    bool has(ErrorKind kind) {
        Error e = this;
        for (int i : 0..64) {
            if (e == null) return false;
            if (e.kind == kind) return true;
            e = e.instigator;
        }
        return false;
    }
    // The messages of this error and of those that led to it, a line each.
    string story() {
        string s = this.message;
        Error e = this.instigator;
        for (int i : 0..64) {
            if (e == null) return s;
            s = s + "\n  caused by: " + e.message;
            e = e.instigator;
        }
        return s;
    }
}

Error __error_from(string message, Error instigator) {
    return Error{ instigator == null ? ErrorKind.Failed : instigator.kind, message, instigator };
}

// What a function with yield returns, and all that a loop can go through:
// next() goes to the next value and says whether there is one, close() ends it.
interface Iter<T>    { T value; bool next();  void close(); }
interface TryIter<T> { T value; bool! next(); void close(); }

T[]  __all<T>(Iter<T> it)        { T[] all = []; for (T x : it) all.push(x); return all; }
T[]! __try_all<T>(TryIter<T> it) { T[] all = []; for (T x : try it) all.push(x); return all; }

// Color.from_name("Red") and Color.from_value(2)
E! __enum_from_name<E>(string name) {
    for (E e : E.values) if (e.name == name) return e;
    return Error{ .NotFound, format("{} has no '{}'", type_of(E).name, name), null };
}
E! __enum_from_value<E>(int value) {
    for (E e : E.values) if (e.value == value) return e;
    return Error{ .NotFound, format("{} has no member that is {}", type_of(E).name, value), null };
}

const float PI  = 3.14159265358979323846;
const float TAU = 6.28318530717958647692;

extern float sqrt(float x);
extern float sin(float x);
extern float cos(float x);
extern float tan(float x);
extern float asin(float x);
extern float acos(float x);
extern float atan2(float y, float x);
extern float log(float x);
extern float log2(float x);
extern float log10(float x);
extern float exp(float x);
extern float abs(float x);
extern float sign(float x);
extern float floor(float x);
extern float ceil(float x);
extern float round(float x);
extern float pow(float x, float y);
extern float min(float a, float b);
extern float max(float a, float b);
extern float clamp(float x, float lo, float hi);
extern float lerp(float a, float b, float t);
extern float move_toward(float current, float target, float max_delta);
extern float remap(float x, float in_lo, float in_hi, float out_lo, float out_hi);
extern float wrap(float x, float lo, float hi);
extern bool  is_nan(float x);
extern bool  is_inf(float x);
extern int imin(int a, int b);
extern int imax(int a, int b);
extern int iabs(int x);
extern float rand();
extern int rand_int(int lo, int hi);
extern void rand_seed(int seed);
extern int str_find(string s, string sub);
extern int! parse_int(string s);
extern float! parse_float(string s);
extern string char(rune r);
extern int rune_count(string s);
extern rune[] runes(string s);
extern string runes_to_string(rune[] rs);
extern rune rune_at(string s, int byte_index);
extern int rune_size(rune r);
extern bool utf8_valid(string s);
extern bool is_utf8(binary b);
extern string decode_utf8(binary b);
extern string upper(string s);
extern string lower(string s);
`

@(private)
register_stdlib :: proc(vm: ^VM) {
	vm_bind(vm, "sqrt",  native_sqrt)
	vm_bind(vm, "sin",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.sin(a[0].f)) })
	vm_bind(vm, "cos",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.cos(a[0].f)) })
	vm_bind(vm, "tan",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.tan(a[0].f)) })
	vm_bind(vm, "asin",  proc(vm: ^VM, a: []Value) -> Value { return val_float(math.asin(a[0].f)) })
	vm_bind(vm, "acos",  proc(vm: ^VM, a: []Value) -> Value { return val_float(math.acos(a[0].f)) })
	vm_bind(vm, "atan2", proc(vm: ^VM, a: []Value) -> Value { return val_float(math.atan2(a[0].f, a[1].f)) })
	vm_bind(vm, "log",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.ln(a[0].f)) })
	vm_bind(vm, "log2",  proc(vm: ^VM, a: []Value) -> Value { return val_float(math.log2(a[0].f)) })
	vm_bind(vm, "log10", proc(vm: ^VM, a: []Value) -> Value { return val_float(math.log10(a[0].f)) })
	vm_bind(vm, "exp",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.exp(a[0].f)) })
	vm_bind(vm, "abs",   native_abs)
	vm_bind(vm, "sign",  native_sign)
	vm_bind(vm, "floor", proc(vm: ^VM, a: []Value) -> Value { return val_float(math.floor(a[0].f)) })
	vm_bind(vm, "ceil",  proc(vm: ^VM, a: []Value) -> Value { return val_float(math.ceil(a[0].f)) })
	vm_bind(vm, "round", proc(vm: ^VM, a: []Value) -> Value { return val_float(math.round(a[0].f)) })
	vm_bind(vm, "pow",   proc(vm: ^VM, a: []Value) -> Value { return val_float(math.pow(a[0].f, a[1].f)) })
	vm_bind(vm, "min",   native_min)
	vm_bind(vm, "max",   native_max)
	vm_bind(vm, "clamp", native_clamp)
	vm_bind(vm, "lerp",  proc(vm: ^VM, a: []Value) -> Value { return val_float(a[0].f + (a[1].f - a[0].f) * a[2].f) })
	vm_bind(vm, "move_toward", proc(vm: ^VM, a: []Value) -> Value {
		cur, target, delta := a[0].f, a[1].f, abs(a[2].f)
		diff := target - cur
		if abs(diff) <= delta do return val_float(target)
		return val_float(cur + (delta if diff > 0 else -delta))
	})
	vm_bind(vm, "remap", proc(vm: ^VM, a: []Value) -> Value {
		x, in_lo, in_hi, out_lo, out_hi := a[0].f, a[1].f, a[2].f, a[3].f, a[4].f
		if in_hi == in_lo do return val_float(out_lo)
		t := (x - in_lo) / (in_hi - in_lo)
		return val_float(out_lo + (out_hi - out_lo) * t)
	})
	vm_bind(vm, "wrap", proc(vm: ^VM, a: []Value) -> Value {
		x, lo, hi := a[0].f, a[1].f, a[2].f
		span := hi - lo
		if span <= 0 do return val_float(lo)
		return val_float(x - span * math.floor((x - lo) / span))
	})
	vm_bind(vm, "is_nan", proc(vm: ^VM, a: []Value) -> Value { return val_bool(math.is_nan(a[0].f)) })
	vm_bind(vm, "is_inf", proc(vm: ^VM, a: []Value) -> Value { return val_bool(math.is_inf(a[0].f)) })
	vm_bind(vm, "imin",  native_imin)
	vm_bind(vm, "imax",  native_imax)
	vm_bind(vm, "iabs",  native_iabs)
	vm_bind(vm, "rand",  proc(vm: ^VM, a: []Value) -> Value { return val_float(rand.float64()) })
	vm_bind(vm, "rand_int", proc(vm: ^VM, a: []Value) -> Value {
		lo, hi := a[0].i, a[1].i
		if hi < lo {
			vm_raise(vm, "rand_int(%d, %d): hi < lo", lo, hi)
			return {}
		}
		return val_int(lo + rand.int63_max(hi - lo + 1))
	})
	vm_bind(vm, "rand_seed", proc(vm: ^VM, a: []Value) -> Value {
		rand.reset(u64(a[0].i))
		return {}
	})
	vm_bind(vm, "str_find", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(strings.index(str_view(a[0]), str_view(a[1]))))
	})
	vm_bind(vm, "parse_int", proc(vm: ^VM, a: []Value) -> Value {
		s := strings.trim_space(str_view(a[0]))
		v, ok := strconv.parse_i64(s)
		if !ok do return vm_fail(vm, .Invalid, "'%s' is not a whole number", s)
		return val_int(v)
	})
	vm_bind(vm, "parse_float", proc(vm: ^VM, a: []Value) -> Value {
		s := strings.trim_space(str_view(a[0]))
		v, ok := strconv.parse_f64(s)
		if !ok do return vm_fail(vm, .Invalid, "'%s' is not a number", s)
		return val_float(v)
	})
	vm_bind(vm, "char", proc(vm: ^VM, a: []Value) -> Value {
		buf, w := utf8.encode_rune(rune(a[0].i))
		return make_string(string(buf[:w]))
	})
	vm_bind(vm, "rune_count", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(utf8.rune_count_in_string(str_view(a[0]))))
	})
	vm_bind(vm, "runes", proc(vm: ^VM, a: []Value) -> Value {
		st := vm.prog.slice_types[vm.prog.t_rune] // rune[] exists: the prelude uses it
		out := new_array(st.elem, 0)
		arr := (^Array_Obj)(out.obj)
		for r in str_view(a[0]) do append(&arr.items, val_int(i64(r)))
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "runes_to_string", proc(vm: ^VM, a: []Value) -> Value {
		b := strings.builder_make(context.temp_allocator)
		for v in slice_items(a[0]) do strings.write_rune(&b, rune(v.i))
		return make_string(strings.to_string(b))
	})
	vm_bind(vm, "rune_at", proc(vm: ^VM, a: []Value) -> Value {
		s := str_view(a[0])
		i := a[1].i
		if i < 0 || i >= i64(len(s)) {
			vm_raise(vm, "rune_at(%d) out of range (len %d)", i, len(s))
			return {}
		}
		r, _ := utf8.decode_rune_in_string(s[i:])
		return val_int(i64(r))
	})
	vm_bind(vm, "rune_size", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(utf8.rune_size(rune(a[0].i))))
	})
	vm_bind(vm, "utf8_valid", proc(vm: ^VM, a: []Value) -> Value {
		return val_bool(utf8.valid_string(str_view(a[0])))
	})
	vm_bind(vm, "is_utf8", proc(vm: ^VM, a: []Value) -> Value {
		return val_bool(utf8.valid_string(str_view(a[0])))
	})
	vm_bind(vm, "decode_utf8", proc(vm: ^VM, a: []Value) -> Value {
		// bytes that aren't UTF-8 become U+FFFD
		return make_string(strings.to_valid_utf8(str_view(a[0]), "\uFFFD", context.temp_allocator))
	})
	vm_bind(vm, "upper", proc(vm: ^VM, a: []Value) -> Value {
		return make_string(strings.to_upper(str_view(a[0]), context.temp_allocator))
	})
	vm_bind(vm, "lower", proc(vm: ^VM, a: []Value) -> Value {
		return make_string(strings.to_lower(str_view(a[0]), context.temp_allocator))
	})
}

// Human-readable bytecode listing for a function ("update", "Player.update",
// or "__init"). Temp-allocated.
vm_disassemble :: proc(vm: ^VM, name: string) -> string {
	if vm.prog == nil do return ""
	f: ^Func
	for g in vm.prog.funcs {
		if g.name == name {
			f = g
			break
		}
	}
	if f == nil do return fmt.tprintf("no function '%s'", name)
	if f.native != nil do return fmt.tprintf("%s: native", name)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%s  (locals: %d)\n", f.name, f.n_locals)
	for ins, i in f.code {
		fmt.sbprintf(&b, "%4d  line %-4d %-13v %d %d", i, f.lines[i], ins.op, ins.a, ins.b)
		#partial switch ins.op {
		case .Const, .Const_Val:
			strings.write_string(&b, "    ; ")
			format_value(&b, vm.prog.consts[ins.a], true)
		case .Call, .Call_Method, .Make_Bound, .Make_Closure:
			fmt.sbprintf(&b, "    ; %s", vm.prog.funcs[ins.a].name)
		case .Call_Iface, .Iface_Field, .Iface_Set_Field, .Make_Bound_Iface:
			fmt.sbprintf(&b, "    ; .%s", vm.prog.names[ins.a])
		}
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}
