// The bastion: one gate that everything a script can do to the system goes
// through. vm.bastion decides; nil is the raw system, with nothing in between.
//
// A native procedure that reaches the system says what it does, next to where it
// is bound, and is then only called if the bastion agrees:
//
//   - vm_guard_path: these arguments are paths. It gets real ones (root.odin).
//   - vm_guard: calling it at all is the thing to ask about.
//   - What only the procedure knows (an address behind a name, the path in a
//     struct) it asks about itself, with vm_path or vm_allows.
//
// A new native that opens files, sockets or programs needs one of these.
//
// Bastions only get narrower. One set on a VM that has one already is asked as
// well as the old one, and spawned functions and the VMs that scripts make start
// with the one of the VM they come from. What a bastion doesn't know, it denies.
//
// loki/bastion has the policies: rules from a profile, or nothing at all.
package loki

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"

Access :: enum u8 {
	Fs_Stat,     // is it there, how big is it, what is in the folder
	Fs_Open,     // read a file
	Fs_Mutate,   // write, make, rename or delete
	Import,      // compile a file that isn't from a collection
	Net_Connect,
	Net_Listen,
	Proc_Exec,
	Env_Read,
	Env_Write,
	Sys_Chdir,   // of the whole process. With a root it is only the VM's
	Sys_Exit,
	Jit_Asm,     // run machine code of the script's own
	Clipboard,
	Desktop,     // opening web pages
	Pick,        // show a dialog where the user picks files
	Spawn,
}

Request :: struct {
	op:      Access,
	what:    string, // the path as scripts see it, host, program, variable or web page
	// Net_Connect asks twice: first without an address, before looking the name
	// up, then for each address it stands for.
	address: string,
	port:    int,
}

Bastion :: struct {
	// Called from every thread that runs scripts.
	check:   proc(b: ^Bastion, r: Request) -> bool,
	destroy: proc(b: ^Bastion), // frees data. May be nil
	data:    rawptr,

	// The user may give the script files, by naming or picking them: vm_give. Then dialogs to
	// pick them in are fine too.
	takes_files: bool,
	given:       [dynamic]Given,
	given_lock:  sync.Mutex,

	// The root of this VM is a folder in the program's own state (mount.odin), which the bastions
	// around it have no say in: so they aren't asked about files in there.
	root_in_state: bool,

	outer:   ^Bastion, // is asked too
	root:    string,   // of the VM it was set on: Request.what is a path in there
	refs:    int,      // atomic
}

@(private)
Given :: struct {
	path:   string, // real and absolute, with '/'
	folder: bool,
}

@(private) PATH_OPS :: bit_set[Access]{.Fs_Stat, .Fs_Open, .Fs_Mutate, .Import, .Sys_Chdir}
@(private) FILE_OPS :: bit_set[Access]{.Fs_Stat, .Fs_Open, .Fs_Mutate, .Import}
// These could do anything, also outside of the root
@(private) ROOTLESS_OPS :: bit_set[Access]{.Proc_Exec, .Env_Write, .Jit_Asm}

// From now on every request must also pass this one. After vm_set_root, if that
// is used too. The VM takes over `data`.
vm_set_bastion :: proc(vm: ^VM, bastion: Bastion) {
	context.allocator = runtime.heap_allocator() // shared by threads and VMs
	b := new(Bastion)
	b^ = bastion
	b.outer = vm.bastion // its reference moves here
	b.root = strings.clone(vm.root)
	b.refs = 1
	no_libraries_from_cwd()
	vm.bastion = b
}

bastion_retain :: proc(b: ^Bastion) -> ^Bastion {
	if b != nil do sync.atomic_add(&b.refs, 1)
	return b
}

bastion_release :: proc(b: ^Bastion) {
	b := b
	for b != nil && sync.atomic_sub(&b.refs, 1) == 1 {
		outer := b.outer
		if b.destroy != nil do b.destroy(b)
		delete(b.root, runtime.heap_allocator())
		for g in b.given do delete(g.path, runtime.heap_allocator())
		delete(b.given)
		free(b, runtime.heap_allocator())
		b = outer
	}
}

// May the script do this? A path must be a real one: see vm_path.
vm_allows :: proc(vm: ^VM, r: Request) -> bool {
	if vm.root != "" && r.op in ROOTLESS_OPS do return false
	return bastion_allows(vm.bastion, r)
}

bastion_allows :: proc(b: ^Bastion, r: Request) -> bool {
	for x := b; x != nil; x = x.outer {
		if x.takes_files && (r.op == .Pick || is_given(x, r)) do continue
		q := r
		if r.op in PATH_OPS && x.root != "" {
			q.what = root_shown(x.root, r.what)
			if q.what == "" do return false
		}
		if x.check == nil || !x.check(x, q) do return false
		if x.root_in_state && r.op in FILE_OPS do return true
	}
	return true
}

// The user named this file or folder, or picked it in a dialog. From now on the script may read
// and write the file, also if it doesn't exist yet, or read everything in the folder. Only for
// bastions that take files; one around the VM or inside of it still says no by itself.
vm_give :: proc(vm: ^VM, path: string) {
	if vm.bastion == nil || path == "" do return
	abs, ok := absolute_path(path)
	if !ok do return
	abs = slashed(abs)
	folder := os.is_directory(abs)
	if len(abs) > 1 && strings.has_suffix(abs, "/") do abs = abs[:len(abs) - 1]
	context.allocator = runtime.heap_allocator()
	for x := vm.bastion; x != nil; x = x.outer {
		if !x.takes_files do continue
		sync.mutex_guard(&x.given_lock)
		found := false
		for g in x.given do found ||= g.path == abs && g.folder == folder
		if !found do append(&x.given, Given{strings.clone(abs), folder})
	}
}

@(private)
is_given :: proc(b: ^Bastion, r: Request) -> bool {
	#partial switch r.op {
	case .Fs_Stat, .Fs_Open, .Fs_Mutate:
	case: return false
	}
	path := slashed(r.what)
	if len(path) > 1 && strings.has_suffix(path, "/") do path = path[:len(path) - 1]
	same :: proc(a, b: string) -> bool { return a == b || (ODIN_OS == .Windows && strings.equal_fold(a, b)) }
	sync.mutex_guard(&b.given_lock)
	for g in b.given {
		if g.folder {
			if r.op == .Fs_Mutate do continue
			if same(path, g.path) do return true
			dir := g.path if g.path != "/" else ""
			if len(path) <= len(dir) || path[len(dir)] != '/' || !same(path[:len(dir)], dir) do continue
			// No link out of it, and none of the names that Windows takes for something else
			shown, ok := jail_clean("/", path[len(dir):])
			if ok && same(shown, path[len(dir):]) && no_links(dir, shown) do return true
			continue
		}
		if same(path, g.path) do return true
		// What SQLite writes next to a database
		for end in ([]string{"-journal", "-wal", "-shm"}) do if strings.has_suffix(path, end) && same(path[:len(path) - len(end)], g.path) do return true
	}
	return false
}

// Says that calling these natives is `op`. `what` is the number of the argument
// that Request.what comes from (of a slice, its first item), or -1.
vm_guard :: proc(vm: ^VM, op: Access, what: int, names: ..string) {
	for name in names {
		e := &vm.natives[name]
		assert(e != nil, "vm_guard: no such native")
		e.guard.op = op
		e.guard.asks = true
		e.guard.what = what
	}
}

// Says which arguments of a native are paths, and what it does with them.
vm_guard_path :: proc(vm: ^VM, name: string, op: Access, args: ..int) {
	e := &vm.natives[name]
	assert(e != nil, "vm_guard_path: no such native")
	for arg in args {
		e.guard.paths[e.guard.count] = {arg, op}
		e.guard.count += 1
	}
}

// The error for a path that vm_path refuses.
vm_path_denied :: proc(vm: ^VM, path: string) -> Value {
	kind, text := path_refusal(vm, path)
	return vm_fail(vm, kind, "%s", text)
}

// --- handles ------------------------------------------------------------------

// Whose a database, a connection or a VM is. A handle is only a number, so a
// script could make up one of the VM around it, which may do more.
Owner :: struct {
	root:    string,
	bastion: ^Bastion,
}

owner_make :: proc(vm: ^VM) -> Owner {
	return {strings.clone(vm.root, runtime.heap_allocator()), bastion_retain(vm.bastion)}
}

owner_free :: proc(o: Owner) {
	delete(o.root, runtime.heap_allocator())
	bastion_release(o.bastion)
}

// Its own things, and those of the VMs it made.
vm_may_use :: proc(vm: ^VM, o: Owner) -> bool {
	if vm.root != "" && (o.root == "" || root_shown(vm.root, o.root) == "") do return false
	if vm.bastion == nil do return true
	for b := o.bastion; b != nil; b = b.outer do if b == vm.bastion do return true
	return false
}

// --- calling ------------------------------------------------------------------

@(private)
Guard :: struct {
	op:    Access,
	asks:  bool, // about op
	what:  int,
	count: int,
	paths: [2]struct{arg: int, op: Access},
	itself: bit_set[Access], // what it asks about in its own code: vm_guards_itself
}

// Calls a native if the script may.
@(private)
native_call :: proc(vm: ^VM, f: ^Func, given: []Value) -> Value {
	g := &f.native_guard
	if !g.asks && g.count == 0 do return f.native(vm, given)
	if vm.root == "" && vm.bastion == nil { // then only paths in assets and state are special
		special := false
		for p in g.paths[:g.count] {
			_, _, is := mount_of(str_view(given[p.arg]))
			special ||= is
		}
		if !special do return f.native(vm, given)
	}

	// An error if it can return one, else what it gives when there is nothing.
	refuse :: proc(vm: ^VM, f: ^Func, format: string, what: string) -> Value {
		#partial switch f.ret.kind {
		case .Result: return vm_fail(vm, .Denied, format, what)
		case .Void:
			vm_raise(vm, format, what)
			return {}
		}
		return zero_value(f.ret)
	}
	if g.asks {
		r := Request{op = g.op}
		if g.what >= 0 {
			v := given[g.what]
			if v.kind == .Slice {
				items := as_slice(v)
				v = items[0] if len(items) > 0 else {}
			}
			if v.kind == .Str do r.what = str_view(v)
		}
		if !vm_allows(vm, r) do return refuse(vm, f, "%s(): this script may not do that", f.name)
	}
	if g.count == 0 do return f.native(vm, given)

	own: [8]Value
	args := own[:len(given)] if len(given) <= len(own) else make([]Value, len(given), context.temp_allocator)
	copy(args, given)
	paths := g.paths[:g.count]
	defer for p in paths do if args[p.arg].obj != given[p.arg].obj do release(args[p.arg])
	for p in paths {
		path := str_view(given[p.arg])
		real, ok := vm_path(vm, path, p.op)
		if !ok {
			if f.ret.kind == .Result do return vm_path_denied(vm, path)
			_, text := path_refusal(vm, path)
			return refuse(vm, f, "%s", text)
		}
		args[p.arg] = make_string(real)
	}
	r := f.native(vm, args)
	if r.kind == .Err { // it may name the real path
		msg := error_message(r)
		for p in paths do msg, _ = strings.replace_all(msg, str_view(args[p.arg]), str_view(given[p.arg]), context.temp_allocator)
		struct_set(Value{kind = .Struct, obj = r.obj}, "message", make_string(msg))
	}
	return r
}
