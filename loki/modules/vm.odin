// loki:vm - Loki scripts that run Loki scripts, each in a VM of its own.
package loki_modules

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"
import loki ".."
import loki_bastion "../bastion"
import loki_markdown "../markdown"
import loki_time "../time"
import loki_ui "../ui"

VM_MODULE :: `
// loki:vm - run Loki inside Loki: scripts made or read while the program runs,
// plugins, mods, or a script that must not bring the program down with it.
//
//     import "loki:vm";
//     print(try vm.exec("int main() { return 6 * 7; }"));      // 42
//
//     vm.VM m = try vm.create(vm.Options{ .isolated = true });
//     defer m.close();
//     try m.load("int score = 0;  int add(int n) { score += n; return score; }");
//     print(try m.call("add", [5]));                           // 5

struct Options {
    string name;       // the script's name in messages, and imports are relative to it ("script")
    bool   isolated;   // only modules that can't reach files, the network or the system
    string root;       // a folder it can't leave: "/" in its paths, app.state.path("mods/a"). Then it can do nothing else either
    string policy;     // what it may do, as JSON (doc/API/bastion.md). Default: all that we may
    bool   capture;    // keep what it prints for output(), instead of printing it
}

// A VM with its own globals and types. What passes in and out is copied.
class VM {
    int id;

    // Compiles source and runs its global initialisers. Again: replaces the
    // program and keeps the globals. After an error the old program stays.
    void!  load(string source)              { return vm_load(this.id, source); }
    // Assembles .lasm VM bytecode (trusted code only; denied if isolated or under bastion).
    void!  load_asm(string source)          { return vm_load_asm(this.id, source); }
    // Disassembles the loaded program (or one function) into valid .lasm source.
    string disassemble_asm(string name = "") { return vm_dis_asm(this.id, name); }
    // Calls a function of the program.
    Any!   call(string name, Any[] args)    { return vm_call(this.id, name, args); }
    bool   has(string name)                 { return vm_has(this.id, name); }
    Any!   get(string name)                 { return vm_get(this.id, name); }
    void!  set(string name, Any value)      { return vm_set(this.id, name, value); }
    // What it printed since the last time, with Options.capture.
    string output()                         { return vm_output(this.id); }
    void   close()                          { vm_close(this.id); }
}

VM! create(Options options = Options{}) {
    return VM{ .id = try vm_create(options.name == "" ? "script" : options.name, options.isolated, options.capture, options.root, options.policy) };
}

// Runs a whole script: loads it, and gives what its main() returns (null if it
// has none, or returns nothing).
Any! exec(string source, Options options = Options{}) {
    VM v = try create(options);
    defer v.close();
    try v.load(source);
    if (!v.has("main")) return null;
    Any[] none;
    return try v.call("main", none);
}

// Assembles and runs a .lasm program (trusted code only).
Any! exec_asm(string source, Options options = Options{}) {
    VM v = try create(options);
    defer v.close();
    try v.load_asm(source);
    if (!v.has("main")) return null;
    Any[] none;
    return try v.call("main", none);
}

extern int!   vm_create(string name, bool isolated, bool capture, string root, string policy);
extern void!  vm_load(int id, string source);
extern void!  vm_load_asm(int id, string source);
extern string vm_dis_asm(int id, string name);
extern Any!   vm_call(int id, string name, Any[] args);
extern bool   vm_has(int id, string name);
extern Any!   vm_get(int id, string name);
extern void!  vm_set(int id, string name, Any value);
extern string vm_output(int id);
extern void   vm_close(int id);
`

@(private)
Guest :: struct {
	vm:       ^loki.VM,
	outer:    ^loki.VM,       // who is using it now
	name:     string,
	out_lock: sync.Mutex,     // its spawned functions print too
	out:      strings.Builder,
	capture:  bool,
	isolated: bool,
	busy:     bool,           // guests_lock
}

@(private) guests_lock: sync.Mutex
@(private) guests:      map[i64]^Guest
@(private) last_guest:  i64

// A VM in a VM in a VM... shares one native stack
@(private, thread_local) guest_depth: int
@(private) MAX_GUEST_DEPTH :: 8

register_vm :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:vm", VM_MODULE)
	loki.vm_bind(vm, "vm.vm_create", guest_create)
	loki.vm_bind(vm, "vm.vm_load", guest_load)
	loki.vm_bind(vm, "vm.vm_load_asm", guest_load_asm)
	loki.vm_bind(vm, "vm.vm_dis_asm", guest_dis_asm)
	loki.vm_bind(vm, "vm.vm_call", guest_call)
	loki.vm_bind(vm, "vm.vm_has", guest_has)
	loki.vm_bind(vm, "vm.vm_get", guest_get)
	loki.vm_bind(vm, "vm.vm_set", guest_set)
	loki.vm_bind(vm, "vm.vm_output", guest_output)
	loki.vm_bind(vm, "vm.vm_close", guest_close)
}

// Closes the VMs that scripts left open.
shutdown_vm :: proc() {
	for {
		sync.mutex_lock(&guests_lock)
		g: ^Guest
		for id, x in guests {
			if x.busy do continue // another thread's: it is still running
			g = x
			delete_key(&guests, id)
			break
		}
		if len(guests) == 0 {
			delete(guests)
			guests = nil
		}
		sync.mutex_unlock(&guests_lock)
		if g == nil do return
		guest_free(g)
	}
}

@(private)
guest_free :: proc(g: ^Guest) {
	context.allocator = runtime.heap_allocator()
	g.outer = nil
	loki.vm_destroy(g.vm)
	delete(g.name)
	strings.builder_destroy(&g.out)
	free(g)
}

// Takes the guest for a call. Raises an error and gives nil if it can't be used.
@(private)
guest_enter :: proc(vm: ^loki.VM, id: loki.Value) -> ^Guest {
	sync.mutex_lock(&guests_lock)
	g := guests[id.i]
	if g != nil && !loki.vm_may_use(vm, {g.vm.root, g.vm.bastion}) do g = nil
	busy := g != nil && g.busy
	if g != nil && !busy do g.busy = true
	sync.mutex_unlock(&guests_lock)
	if g == nil {
		loki.vm_raise(vm, "this VM is closed")
		return nil
	}
	if busy {
		loki.vm_raise(vm, "this VM is in use by another call")
		return nil
	}
	g.outer = vm
	guest_depth += 1
	return g
}

@(private)
guest_leave :: proc(g: ^Guest) {
	guest_depth -= 1
	sync.mutex_lock(&guests_lock)
	g.busy = false
	sync.mutex_unlock(&guests_lock)
}

@(private)
guest_create :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if guest_depth >= MAX_GUEST_DEPTH do return loki.vm_fail(vm, .Failed, "too many VMs inside each other (%d)", MAX_GUEST_DEPTH)
	// Rules of its own come on top of ours, and paths in them are ours too.
	rules: ^loki_bastion.Profile
	given_root, given_policy := loki.as_string(a[3]), loki.as_string(a[4])
	if given_root != "" || given_policy != "" {
		rules = loki_bastion.make_profile()
		rules.exit = false // it would end us
		if given_policy != "" {
			if err := loki_bastion.read(rules, given_policy); err != "" {
				loki_bastion.destroy_profile(rules)
				return loki.vm_fail(vm, .Invalid, "%s", err)
			}
		}
		if given_root != "" do rules.root = given_root
		if rules.root != "" {
			// Our rules still count for everything in it
			real: string
			ok: bool
			mount, _, mounted := loki.mount_of(rules.root)
			if mounted && mount == .Assets { // packed there is no folder, and it could write in there
				fail := loki.vm_fail(vm, .Invalid, "%s: a script can't have a root in assets. Copy it to state first, or put it in assets/skeleton", rules.root)
				loki_bastion.destroy_profile(rules)
				return fail
			}
			if mounted { // makes the state if it isn't there yet
				real, ok = loki.vm_path(vm, rules.root, .Fs_Open)
				rules.root_in_state = true
			} else if vm.root == "" {
				// Not even whether it is there, if we may not know
				if real, ok = loki.vm_path(vm, rules.root, .Fs_Stat); !ok {
					fail := loki.vm_path_denied(vm, rules.root)
					loki_bastion.destroy_profile(rules)
					return fail
				}
			} else do real, ok = loki.vm_real_path(vm, rules.root)
			if !ok || !os.is_directory(real) {
				fail := loki.vm_fail(vm, .NotFound, "%s: not a folder", rules.root)
				loki_bastion.destroy_profile(rules)
				return fail
			}
			rules.root = real // apply() is done with it before this goes away
		}
	}
	context.allocator = runtime.heap_allocator()
	g := new(Guest)
	g.name = strings.clone(loki.as_string(a[0]))
	g.capture = loki.as_bool(a[2])
	g.isolated = loki.as_bool(a[1])
	g.out = strings.builder_make()
	g.vm = loki.vm_create()
	g.vm.use_jit = g.vm.use_jit && vm.use_jit
	g.vm.is_worker = vm.is_worker // what only the main script may do
	g.vm.user_data = g
	g.vm.print_proc = guest_print
	if loki.as_bool(a[1]) {
		loki_markdown.register(g.vm)
		loki_time.register(g.vm)
		loki_ui.register(g.vm)
		add_std(g.vm)
		g.vm.read_file = proc(path: string, allocator: runtime.Allocator) -> (string, bool) { return "", false }
	} else {
		register(g.vm)
		for name, dir in vm.collections {
			if name == "std" && !os.is_directory(dir) do add_std(g.vm)
			else do loki.vm_add_collection(g.vm, name, dir)
		}
	}
	// Ours first, then its own
	if vm.root != "" && (!loki.vm_set_root(g.vm, vm.root) || !loki.vm_set_cwd(g.vm, vm.cwd)) {
		guest_free(g)
		loki_bastion.destroy_profile(rules)
		return loki.vm_fail(vm, .NotFound, "the root folder is gone")
	}
	g.vm.bastion = loki.bastion_retain(vm.bastion)
	if rules != nil {
		if err := loki_bastion.apply(g.vm, rules); err != "" {
			guest_free(g)
			return loki.vm_fail(vm, .Invalid, "%s", err)
		}
	}
	sync.mutex_lock(&guests_lock)
	defer sync.mutex_unlock(&guests_lock)
	last_guest += 1
	guests[last_guest] = g
	return loki.int_value(last_guest)
}

// std, for VMs that can't read its folder: isolated ones, and those in a bundle
// or an executable made by loki-tp. #load_directory takes one folder without
// those in it, so a new folder of std needs a row here. bench/tests/vm.loki has
// a test that none is missing.
@(private)
Std_Folder :: struct {
	name:  string,
	files: []runtime.Load_Directory_File,
}
@(private)
STD_FOLDERS := [?]Std_Folder{
	{"",       #load_directory("../../std")},
	{"2d/",    #load_directory("../../std/2d")},
	{"3d/",    #load_directory("../../std/3d")},
	{"audio/", #load_directory("../../std/audio")},
	{"life/",  #load_directory("../../std/life")},
	{"demo/",  #load_directory("../../std/demo")},
	{"prefab/", #load_directory("../../std/prefab")},
	{"prefab/fauna/", #load_directory("../../std/prefab/fauna")},
	{"art/",   #load_directory("../../std/art")},
	{"game/",  #load_directory("../../std/game")},
	{"earth/", #load_directory("../../std/earth")},
	{"ui/",    #load_directory("../../std/ui")},
	{"otel/",  #load_directory("../../std/otel")},
}

add_std :: proc(vm: ^loki.VM) {
	for folder in STD_FOLDERS do for f in folder.files {
		if !strings.has_suffix(f.name, ".loki") do continue
		path := strings.concatenate({"std:", folder.name, strings.trim_suffix(f.name, ".loki")}, context.temp_allocator)
		loki.vm_add_module(vm, path, string(f.data))
	}
}

@(private)
guest_print :: proc(vm: ^loki.VM, s: string) {
	g := (^Guest)(vm.user_data)
	if g.capture {
		sync.mutex_lock(&g.out_lock)
		strings.write_string(&g.out, s)
		strings.write_byte(&g.out, '\n')
		sync.mutex_unlock(&g.out_lock)
	} else if g.outer != nil {
		g.outer.print_proc(g.outer, s)
	}
}

// Its last error as a result of ours, without a script's mistake stopping us.
@(private)
guest_failed :: proc(vm: ^loki.VM, g: ^Guest, kind: loki.Error_Kind) -> loki.Value {
	return loki.vm_fail(vm, kind, "%s", loki.vm_error(g.vm))
}

// Copies a value out of the guest. Its errors become ours.
@(private)
guest_result :: proc(vm: ^loki.VM, g: ^Guest, v: loki.Value) -> loki.Value {
	r, ok := loki.vm_copy_value(g.vm, vm, v)
	if !ok do return loki.vm_fail(vm, .Invalid, "can't pass a '%s' out of the VM: this program has no such type", loki.vm_type_name(g.vm, v))
	return r
}

@(private)
guest_load :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return {}
	defer guest_leave(g)
	before := g.vm.prog
	if !loki.vm_load(g.vm, loki.as_string(a[1]), g.name) {
		return guest_failed(vm, g, .Invalid if g.vm.prog == before else .Failed)
	}
	return {}
}

@(private)
guest_load_asm :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return {}
	defer guest_leave(g)
	if vm.bastion != nil || g.vm.bastion != nil || g.isolated {
		return loki.vm_fail(vm, .Denied, "load_asm is for trusted code only and cannot run in an isolated or bastion VM")
	}
	before := g.vm.prog
	if !loki.vm_load_asm(g.vm, loki.as_string(a[1]), g.name) {
		return guest_failed(vm, g, .Invalid if g.vm.prog == before else .Failed)
	}
	return {}
}

@(private)
guest_dis_asm :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return loki.vm_string(vm, "")
	defer guest_leave(g)
	return loki.vm_string(vm, loki.vm_disassemble_asm(g.vm, loki.as_string(a[1])))
}

@(private)
guest_call :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return {}
	defer guest_leave(g)
	name := loki.as_string(a[1])
	if !loki.vm_has_function(g.vm, name) do return loki.vm_fail(vm, .NotFound, "no function '%s'", name)

	args := make([dynamic]loki.Value, context.temp_allocator)
	defer for x in args do loki.vm_release(g.vm, x)
	for x, i in loki.as_slice(a[2]) {
		y, ok := loki.vm_copy_value(vm, g.vm, x)
		if !ok do return loki.vm_fail(vm, .Invalid, "can't pass argument %d, a '%s', into the VM: its program has no such type", i + 1, loki.vm_type_name(vm, x))
		append(&args, y)
	}
	r, ok := loki.vm_call(g.vm, name, ..args[:])
	if !ok do return guest_failed(vm, g, .Failed)
	defer loki.vm_release(g.vm, r)
	return guest_result(vm, g, r)
}

@(private)
guest_has :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return loki.bool_value(false)
	defer guest_leave(g)
	return loki.bool_value(loki.vm_has_function(g.vm, loki.as_string(a[1])))
}

@(private)
guest_get :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return {}
	defer guest_leave(g)
	v, ok := loki.vm_get_global(g.vm, loki.as_string(a[1]))
	if !ok do return loki.vm_fail(vm, .NotFound, "no global '%s'", loki.as_string(a[1]))
	return guest_result(vm, g, v)
}

@(private)
guest_set :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return {}
	defer guest_leave(g)
	name := loki.as_string(a[1])
	v, copied := loki.vm_copy_value(vm, g.vm, a[2])
	if !copied do return loki.vm_fail(vm, .Invalid, "can't pass a '%s' into the VM: its program has no such type", loki.vm_type_name(vm, a[2]))
	defer loki.vm_release(g.vm, v)
	if _, found := loki.vm_get_global(g.vm, name); !found do return loki.vm_fail(vm, .NotFound, "no global '%s'", name)
	if !loki.vm_set_global(g.vm, name, v) do return loki.vm_fail(vm, .Invalid, "global '%s' can't hold a '%s'", name, loki.vm_type_name(vm, a[2]))
	return {}
}

@(private)
guest_output :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	g := guest_enter(vm, a[0])
	if g == nil do return loki.vm_string(vm, "")
	defer guest_leave(g)
	sync.mutex_lock(&g.out_lock)
	defer sync.mutex_unlock(&g.out_lock)
	s := loki.vm_string(vm, strings.to_string(g.out))
	strings.builder_reset(&g.out)
	return s
}

@(private)
guest_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&guests_lock)
	g := guests[a[0].i]
	if g != nil && !loki.vm_may_use(vm, {g.vm.root, g.vm.bastion}) do g = nil
	busy := g != nil && g.busy
	if g != nil && !busy do delete_key(&guests, a[0].i)
	sync.mutex_unlock(&guests_lock)
	if busy {
		loki.vm_raise(vm, "this VM is in use by another call")
	} else if g != nil {
		guest_free(g)
	}
	return {}
}
