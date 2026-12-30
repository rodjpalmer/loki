// What a program may ask of the system, found in its compiled code without running it, so
// that its author can put it in the [bastion] of meta.toml: see tools/loki/needs.odin.
package loki

Need :: struct {
	op:     Access,
	called: string, // the function that needs it, as the program calls it: "http.get"
	file:   string, // where the program does that
	line:   int,
}

// Says that these natives ask vm_allows about `op` themselves. Nothing checks it: it is only
// for program_needs.
vm_guards_itself :: proc(vm: ^VM, op: Access, names: ..string) {
	for name in names {
		e := &vm.natives[name]
		assert(e != nil, "vm_guards_itself: no such native")
		e.guard.itself += {op}
	}
}

// One for each kind of access, with a place in a file that `own` is true for, if there is one.
// Only code that main() or frame() can reach counts, but as nobody runs it, some of that may
// never be called. `opens`: it calls one of these natives. `without`: files of modules that
// go on without what they are refused. In the temp allocator.
program_needs :: proc(vm: ^VM, data: rawptr, own: proc(data: rawptr, file: string) -> bool, opens: []string = nil, without: []string = nil) -> (needs: []Need, found, ok: bool) {
	context.allocator = context.temp_allocator
	prog := vm.prog
	tp, err := tp_analyze_program(prog, false)
	if err != "" do return nil, false, false

	Site :: struct { caller: int, line: int }
	calls := make(map[int][dynamic]Site)          // function index -> who calls it
	by_name := make(map[string][dynamic]Site)     // method name -> who calls it through an interface
	natives := make([dynamic]int)                 // that are called, each once
	add_call :: proc(calls: ^map[int][dynamic]Site, natives: ^[dynamic]int, prog: ^Program, to: int, at: Site) {
		if to not_in calls {
			calls[to] = make([dynamic]Site)
			if prog.funcs[to].native != nil do append(natives, to)
		}
		append(&calls[to], at)
	}
	for idx in tp.order {
		f := prog.funcs[idx]
		careful := false
		for file in without do careful ||= f.file == file
		for ins, pc in f.code {
			at := Site{idx, int(f.lines[pc]) if pc < len(f.lines) else 0}
			#partial switch ins.op {
			case .Call, .Call_Method, .Make_Bound, .Make_Closure:
				if careful && prog.funcs[ins.a].native != nil do continue
				add_call(&calls, &natives, prog, int(ins.a), at)
			case .Const, .Const_Val:
				v := prog.consts[ins.a]
				if v.kind != .Func || v.obj == nil do continue
				if to := (^Func_Obj)(v.obj).func; to != nil do add_call(&calls, &natives, prog, to.index, at)
			case .Call_Iface, .Make_Bound_Iface:
				name := prog.names[ins.a]
				if name not_in by_name do by_name[name] = make([dynamic]Site)
				append(&by_name[name], at)
			}
		}
	}

	out := make([dynamic]Need)
	seen_ops: bit_set[Access]
	for native in natives {
		f := prog.funcs[native]
		for name in opens do found ||= f.name == name
		ops := f.native_guard.itself
		if f.native_guard.asks do ops += {f.native_guard.op}
		if ops <= seen_ops do continue

		// Up from the native, to the nearest place in the program's own files
		need := Need{called = f.name}
		seen := make(map[int]bool)
		queue := make([dynamic]int)
		append(&queue, native)
		seen[native] = true
		search: for qi := 0; qi < len(queue); qi += 1 {
			to := prog.funcs[queue[qi]]
			direct := calls[to.index]
			through: [dynamic]Site
			if to.owner != nil do through = by_name[method_plain_name(to)]
			for sites in ([][]Site{direct[:], through[:]}) do for s in sites {
				caller := prog.funcs[s.caller]
				if own(data, caller.file) {
					need.called, need.file, need.line = to.name, caller.file, s.line
					break search
				}
				if !seen[s.caller] {
					seen[s.caller] = true
					append(&queue, s.caller)
				}
			}
		}
		for op in ops - seen_ops {
			need.op = op
			append(&out, need)
		}
		seen_ops += ops
	}
	return out[:], found, true
}

@(private="file")
method_plain_name :: proc(f: ^Func) -> string {
	for m in f.owner.methods do if m.func == f do return m.name
	return f.name
}

