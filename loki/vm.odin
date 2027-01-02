package loki

import "core:fmt"
import "core:math"
import "core:mem"
import "core:strings"
import "core:thread"
import "core:unicode/utf8"

STACK_SIZE :: 64 * 1024
MAX_FRAMES :: 1024

Native_Entry :: struct {
	p:           Native_Proc,
	thread_safe: bool, // may be called from spawned functions (worker threads)
	guard:       Guard, // what to ask the bastion (bastion.odin)
}

Query_Backend_Entry :: struct {
	p:           Query_Backend_Proc,
	thread_safe: bool,
}

Prelude_Source :: struct {
	name:   string,
	source: string,
}

Frame :: struct {
	func:    ^Func,
	ip:      int,
	base:    int,
	closure: ^Func_Obj, // the lambda being run (holds a reference), for Load_Capture
}

VM :: struct {
	allocator: mem.Allocator,

	stack:  []Value,
	sp:     int,
	frames: []Frame,
	fc:     int,

	prog:    ^Program,
	globals: [dynamic]Value,
	inited:  [dynamic]bool, // false until a global's initialiser has run

	gc: Collector,

	is_worker: bool,              // running a spawned function on its own thread
	workers:   [dynamic]^thread.Thread, // threads this VM spawned

	natives:        map[string]Native_Entry,
	query_backends: map[string]Query_Backend_Entry,
	preludes: [dynamic]Prelude_Source, // declarations libraries add (vm_add_prelude)
	collections: map[string]string,   // import "name:..." -> folder (vm_add_collection)
	modules:     map[string]string,   // in-memory modules: "sdl:gpu" -> source
	module_keys: map[string]string,   // optional internal key override (e.g. "loki:audio" -> "loki_audio") (vm_add_module)
	ext:         Extensions,          // declarations added when needed (vm_add_extension)
	read_file:   Read_File_Proc,      // loads imported modules; default reads from disk
	root:     string,                 // the folder scripts can't leave, or "" (root.odin)
	cwd:      string,                 // with a root: where relative paths start
	mounts:   [Mount]string,          // the real folders of assets and state, or "" (mount.odin)
	pack:     ^Pack,                  // or the assets are in here (pack.odin)
	bastion:  ^Bastion,               // decides what scripts may do to the system. nil: everything (bastion.odin)
	err:      string,
	failed:  bool,

	// Run functions that only compute with numbers as native code (jit.odin).
	// On by default. vm_load compiles only while this is on, so set it before
	// loading; turning it off (and on again) later works at any time.
	use_jit:       bool,
	jit_suspended: bool, // interpreting a call that native code gave up on
	jit_initing:   bool, // globals may not have their values yet

	// Where print() output goes. Defaults to stdout.
	print_proc: proc(vm: ^VM, s: string),
	user_data:  rawptr,
}

// Raises a runtime error from inside a native procedure, including a full
// call-stack traceback across all active script frames.
vm_raise :: proc(vm: ^VM, format: string, args: ..any) {
	if vm.failed do return
	vm.failed = true
	b := strings.builder_make(context.temp_allocator)

	// Where every function that is running is, the innermost first
	Place :: struct { func: ^Func, line: int }
	places := make([dynamic]Place, context.temp_allocator)
	#reverse for fr in vm.frames[:vm.fc] {
		ip := max(fr.ip - 1, 0)
		append(&places, Place{fr.func, int(fr.func.lines[ip]) if ip < len(fr.func.lines) else 0})
	}
	file :: proc(f: ^Func) -> string { return f.file if f.file != "" else "script" }

	top := 0
	for top < len(places) - 1 && places[top].func.file == "prelude" do top += 1
	if top < len(places) {
		at := places[top]
		fmt.sbprintf(&b, "%s:%d: in %s(): ", file(at.func), at.line, at.func.name)
	}
	fmt.sbprintf(&b, "runtime error: ")
	fmt.sbprintf(&b, format, ..args)
	// Append caller frames for full traceback.
	MAX_TRACE :: 16
	shown := 0
	for at, i in places[min(top + 1, len(places)):] {
		if at.func.file == "prelude" do continue
		if shown >= MAX_TRACE {
			fmt.sbprintf(&b, "\n  ... (%d more frame(s))", len(places) - top - 1 - i)
			break
		}
		fmt.sbprintf(&b, "\n  called from %s:%d in %s()", file(at.func), at.line, at.func.name)
		shown += 1
	}
	delete(vm.err, vm.allocator)
	vm.err = strings.clone(strings.to_string(b), vm.allocator)
}

@(private)
pop_v :: #force_inline proc(vm: ^VM) -> Value {
	vm.sp -= 1
	return vm.stack[vm.sp]
}

@(private)
push_frame :: #force_inline proc(vm: ^VM, f: ^Func, argc: int) -> bool {
	if vm.fc >= len(vm.frames) {
		vm_raise(vm, "call stack overflow (too much recursion)")
		return false
	}
	base := vm.sp - argc
	// 256 slots of headroom for expression temporaries.
	if base + f.n_locals + 256 >= len(vm.stack) {
		vm_raise(vm, "stack overflow")
		return false
	}
	#no_bounds_check {
		target := base + f.n_locals
		for sp := vm.sp; sp < target; sp += 1 {
			vm.stack[sp] = {}
		}
		vm.sp = target
		vm.frames[vm.fc] = Frame{func = f, ip = 0, base = base}
		vm.fc += 1
	}
	return true
}

@(private)
call_native :: proc(vm: ^VM, f: ^Func, argc: int) -> bool {
	if vm.is_worker && !f.native_safe {
		vm_raise(vm, "%s() can only be called from the main script, not from a spawned function", f.name)
		return false
	}
	args := vm.stack[vm.sp - argc:vm.sp]
	r := native_call(vm, f, args)
	for a in args do release(a)
	vm.sp -= argc
	if vm.failed {
		release(r)
		return false
	}
	if f.ret.kind != .Void {
		vm.stack[vm.sp] = r
		vm.sp += 1
	}
	return true
}

@(private)
find_method_func :: proc(t: ^Type, name: string) -> ^Func {
	for m in t.methods {
		if m.name == name do return m.func
	}
	return nil
}

@(private)
cmp_str :: proc(a, b: string, op: i32) -> bool {
	switch op {
	case 0: return a == b
	case 1: return a != b
	case 2: return a < b
	case 3: return a <= b
	case 4: return a > b
	case 5: return a >= b
	}
	return false
}

// Removes stack[at] (releasing it unless `release_it` is false) and shifts
// everything above it down by one.
@(private)
drop_arg :: proc(vm: ^VM, at: int, release_it := true) {
	if release_it do release(vm.stack[at])
	copy(vm.stack[at:vm.sp - 1], vm.stack[at + 1:vm.sp])
	vm.sp -= 1
}

// Calls the function value `fv` (an owned reference) with the top `argc`
// stack values as arguments. A bound receiver is inserted as argument 0.
// Returns pushed = true if a script frame was pushed (natives run inline).
@(private)
invoke :: proc(vm: ^VM, fv: Value, argc: int) -> (pushed: bool, ok: bool) {
	if fv.kind != .Func {
		release(fv)
		vm_raise(vm, "call of a null function")
		return false, false
	}
	fo := (^Func_Obj)(fv.obj)
	f := fo.func
	argc := argc
	if recv, bound := func_bound(fo); bound {
		if vm.sp + 1 >= len(vm.stack) {
			release(fv)
			vm_raise(vm, "stack overflow")
			return false, false
		}
		base := vm.sp - argc
		copy(vm.stack[base + 1:vm.sp + 1], vm.stack[base:vm.sp])
		retain(recv)
		vm.stack[base] = recv
		vm.sp += 1
		argc += 1
	}
	// A lambda's frame keeps the function object (and so its captures) alive.
	closure: ^Func_Obj
	if f.n_captures > 0 {
		closure = fo // fv's reference moves to the frame
	} else {
		release(fv)
	}
	if f.native != nil {
		return false, call_native(vm, f, argc)
	}
	if jit_ready(vm, f) do return false, jit_run(vm, f, argc)
	if !push_frame(vm, f, argc) {
		if closure != nil do release(val_obj(.Func, &closure.hdr))
		return false, false
	}
	vm.frames[vm.fc - 1].closure = closure
	return true, true
}

// What `name` calls on the receiver below the other argc - 1 arguments on the
// stack: a method, or the function in a field of that name. If that function
// doesn't take the receiver, it is removed. Neither if it raised an error.
@(private)
iface_target :: proc(vm: ^VM, name: string, argc: int) -> (f: ^Func, fv: Value, args: int) {
	at := vm.sp - argc
	recv := vm.stack[at]
	rt: ^Type
	#partial switch recv.kind {
	case .Struct: rt = (^Struct_Obj)(recv.obj).type
	case .Packed: rt = vm.prog.types[recv.off]
	case .Pod:    rt = (^Pod_Obj)(recv.obj).type
	case:
		vm_raise(vm, "method '%s' called on a null interface", name)
		return
	}
	f = find_method_func(rt, name)
	if f != nil do return f, {}, argc
	if recv.kind != .Struct {
		vm_raise(vm, "value has no method '%s'", name)
		return
	}
	so := (^Struct_Obj)(recv.obj)
	fi := field_index(so.type, name)
	if fi < 0 || so.fields[fi].kind != .Func {
		vm_raise(vm, "value has no method '%s' (or the function field is null)", name)
		return
	}
	fv = so.fields[fi]
	retain(fv)
	if len(so.type.fields[fi].type.params) == argc do return nil, fv, argc
	drop_arg(vm, at)
	return nil, fv, argc - 1
}

// The same for Call_Field, whose operand b is given.
@(private)
field_target :: proc(vm: ^VM, field: int, b: i32) -> (fv: Value, argc: int, ok: bool) {
	argc = int(b & 0xFFFF)
	at := vm.sp - argc - 1
	obj := vm.stack[at]
	if obj.kind != .Struct {
		vm_raise(vm, "null reference (calling a function field)")
		return
	}
	fv = (^Struct_Obj)(obj.obj).fields[field]
	retain(fv)
	if b >> 16 != 0 do return fv, argc + 1, true // obj stays as the first argument
	drop_arg(vm, at)
	return fv, argc, true
}

@(private)
same_ref :: #force_inline proc(x, y: Value) -> bool {
	if x.kind == .Nil || y.kind == .Nil do return x.kind == y.kind
	if x.kind == .Packed || y.kind == .Packed || x.kind == .Pod || y.kind == .Pod {
		return val_equal(x, y)
	}
	if x.kind == .Struct && y.kind == .Struct && (^Struct_Obj)(x.obj).type.is_value {
		return val_equal(x, y)
	}
	return val_equal(x, y) // of an Any: a number, a string, a list, ...
}

// Runs `entry` with `argc` arguments already on the stack. On success the
// return value (or null for void) is left on top of the stack.
// `closure` (if any) is a reference the frame takes over.
execute :: proc(vm: ^VM, entry: ^Func, argc: int, closure: ^Func_Obj = nil) -> bool {
	base_sp := vm.sp - argc
	start_fc := vm.fc

	if entry.native != nil {
		if !call_native(vm, entry, argc) do return unwind(vm, base_sp, start_fc)
		if entry.ret.kind == .Void {
			vm.stack[vm.sp] = {}
			vm.sp += 1
		}
		return true
	}
	if jit_ready(vm, entry) {
		if !jit_run(vm, entry, argc) do return unwind(vm, base_sp, start_fc)
		if entry.ret.kind == .Void {
			vm.stack[vm.sp] = {}
			vm.sp += 1
		}
		return true
	}
	if !push_frame(vm, entry, argc) {
		if closure != nil do release(val_obj(.Func, &closure.hdr))
		return unwind(vm, base_sp, start_fc)
	}
	vm.frames[vm.fc - 1].closure = closure

	prog := vm.prog
	fr := &vm.frames[vm.fc - 1]
	code := fr.func.code[:]
	stack := vm.stack

	#no_bounds_check for {
		ins := code[fr.ip]
		fr.ip += 1
		sp := vm.sp

		switch ins.op {
		case .Nop:

		case .Const:
			v := prog.consts[ins.a]
			retain(v)
			stack[sp] = v
			vm.sp = sp + 1

		case .Const_Val:
			stack[sp] = prog.consts[ins.a]
			vm.sp = sp + 1

		case .Push_Nil:
			stack[sp] = {}
			vm.sp = sp + 1

		case .Pop:
			vm.sp = sp - 1
			release(stack[sp - 1])

		case .Dup:
			n := int(ins.a)
			for i in 0 ..< n {
				v := stack[sp - n + i]
				retain(v)
				stack[sp + i] = v
			}
			vm.sp = sp + n

		case .Load_Local:
			v := stack[fr.base + int(ins.a)]
			retain(v)
			stack[sp] = v
			vm.sp = sp + 1

		case .Load_Local_Val:
			stack[sp] = stack[fr.base + int(ins.a)]
			vm.sp = sp + 1

		case .Store_Local:
			vm.sp = sp - 1
			slot := &stack[fr.base + int(ins.a)]
			old := slot^
			slot^ = stack[sp - 1]
			release(old)

		case .Store_Local_Val:
			vm.sp = sp - 1
			stack[fr.base + int(ins.a)] = stack[sp - 1]

		case .Inc_Local_I:
			stack[fr.base + int(ins.a)].i += i64(ins.b)

		case .Take_Local:
			slot := &stack[fr.base + int(ins.a)]
			stack[sp] = slot^
			slot^ = {}
			vm.sp += 1

		case .Clear_Local:
			slot := &stack[fr.base + int(ins.a)]
			old := slot^
			slot^ = {}
			release(old)

		case .Load_Global:
			v := vm.globals[ins.a]
			retain(v)
			stack[sp] = v
			vm.sp += 1

		case .Store_Global:
			vm.sp -= 1
			slot := &vm.globals[ins.a]
			old := slot^
			slot^ = stack[vm.sp]
			release(old)

		case .Field:
			if !op_field(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Set_Field:
			if !op_set_field(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Set_Val_Field:
			if !op_set_val_field(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Index:
			if !op_index(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Set_Index:
			if !op_set_index(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Set_Val_Index:
			if !op_set_val_index(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Index_Local:
			s := stack[fr.base + int(ins.a)]
			idx := stack[sp - 1].i
			if idx < 0 || idx >= i64(s.len) {
				vm_raise(vm, "index %d out of range (len %d)", idx, s.len)
				return unwind(vm, base_sp, start_fc)
			}
			v := (^Array_Obj)(s.obj).items[int(s.off) + int(idx)]
			if ins.b == 0 do retain(v)
			stack[sp - 1] = v

		case .Set_Index_Local:
			s := stack[fr.base + int(ins.a)]
			idx := stack[sp - 2].i
			if idx < 0 || idx >= i64(s.len) {
				vm_raise(vm, "index %d out of range (len %d)", idx, s.len)
				return unwind(vm, base_sp, start_fc)
			}
			slot := &(^Array_Obj)(s.obj).items[int(s.off) + int(idx)]
			if ins.b == 0 {
				old := slot^
				slot^ = stack[sp - 1]
				vm.sp = sp - 2
				release(old)
			} else {
				slot^ = stack[sp - 1]
				vm.sp = sp - 2
			}

		case .Str_Index:
			if !op_str_index(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Len:
			if !op_len(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Add_I: stack[sp-2].i += stack[sp-1].i; vm.sp -= 1
		case .Sub_I: stack[sp-2].i -= stack[sp-1].i; vm.sp -= 1
		case .Mul_I: stack[sp-2].i *= stack[sp-1].i; vm.sp -= 1
		case .Div_I:
			if stack[sp-1].i == 0 {
				vm_raise(vm, "integer division by zero")
				return unwind(vm, base_sp, start_fc)
			}
			stack[sp-2].i /= stack[sp-1].i; vm.sp -= 1
		case .Mod_I:
			if stack[sp-1].i == 0 {
				vm_raise(vm, "integer modulo by zero")
				return unwind(vm, base_sp, start_fc)
			}
			stack[sp-2].i %= stack[sp-1].i; vm.sp -= 1
		case .And_I: stack[sp-2].i &= stack[sp-1].i; vm.sp -= 1
		case .Or_I:  stack[sp-2].i |= stack[sp-1].i; vm.sp -= 1
		case .Xor_I: stack[sp-2].i ~= stack[sp-1].i; vm.sp -= 1
		case .Shl_I: stack[sp-2].i <<= u64(stack[sp-1].i & 63); vm.sp -= 1
		case .Shr_I: stack[sp-2].i >>= u64(stack[sp-1].i & 63); vm.sp -= 1
		case .Div_U:
			if stack[sp-1].uv == 0 {
				vm_raise(vm, "integer division by zero")
				return unwind(vm, base_sp, start_fc)
			}
			stack[sp-2].uv /= stack[sp-1].uv; vm.sp -= 1
		case .Mod_U:
			if stack[sp-1].uv == 0 {
				vm_raise(vm, "integer modulo by zero")
				return unwind(vm, base_sp, start_fc)
			}
			stack[sp-2].uv %= stack[sp-1].uv; vm.sp -= 1
		case .Shr_U: stack[sp-2].uv >>= u64(stack[sp-1].i & 63); vm.sp -= 1
		case .Add_F: stack[sp-2].f += stack[sp-1].f; vm.sp -= 1
		case .Sub_F: stack[sp-2].f -= stack[sp-1].f; vm.sp -= 1
		case .Mul_F: stack[sp-2].f *= stack[sp-1].f; vm.sp -= 1
		case .Div_F: stack[sp-2].f /= stack[sp-1].f; vm.sp -= 1
		case .Mod_F: stack[sp-2].f = math.mod(stack[sp-2].f, stack[sp-1].f); vm.sp -= 1
		case .Neg_I: stack[sp-1].i = -stack[sp-1].i
		case .Neg_F: stack[sp-1].f = -stack[sp-1].f
		case .Not:   stack[sp-1].b = !stack[sp-1].b
		case .BNot:  stack[sp-1].i = ~stack[sp-1].i

		case .Eq_I: stack[sp-2] = val_bool(stack[sp-2].i == stack[sp-1].i); vm.sp -= 1
		case .Ne_I: stack[sp-2] = val_bool(stack[sp-2].i != stack[sp-1].i); vm.sp -= 1
		case .Lt_I: stack[sp-2] = val_bool(stack[sp-2].i <  stack[sp-1].i); vm.sp -= 1
		case .Le_I: stack[sp-2] = val_bool(stack[sp-2].i <= stack[sp-1].i); vm.sp -= 1
		case .Gt_I: stack[sp-2] = val_bool(stack[sp-2].i >  stack[sp-1].i); vm.sp -= 1
		case .Ge_I: stack[sp-2] = val_bool(stack[sp-2].i >= stack[sp-1].i); vm.sp -= 1
		case .Lt_U: stack[sp-2] = val_bool(stack[sp-2].uv <  stack[sp-1].uv); vm.sp -= 1
		case .Le_U: stack[sp-2] = val_bool(stack[sp-2].uv <= stack[sp-1].uv); vm.sp -= 1
		case .Gt_U: stack[sp-2] = val_bool(stack[sp-2].uv >  stack[sp-1].uv); vm.sp -= 1
		case .Ge_U: stack[sp-2] = val_bool(stack[sp-2].uv >= stack[sp-1].uv); vm.sp -= 1
		case .Eq_F: stack[sp-2] = val_bool(stack[sp-2].f == stack[sp-1].f); vm.sp -= 1
		case .Ne_F: stack[sp-2] = val_bool(stack[sp-2].f != stack[sp-1].f); vm.sp -= 1
		case .Lt_F: stack[sp-2] = val_bool(stack[sp-2].f <  stack[sp-1].f); vm.sp -= 1
		case .Le_F: stack[sp-2] = val_bool(stack[sp-2].f <= stack[sp-1].f); vm.sp -= 1
		case .Gt_F: stack[sp-2] = val_bool(stack[sp-2].f >  stack[sp-1].f); vm.sp -= 1
		case .Ge_F: stack[sp-2] = val_bool(stack[sp-2].f >= stack[sp-1].f); vm.sp -= 1
		case .Eq_B: stack[sp-2] = val_bool(stack[sp-2].b == stack[sp-1].b); vm.sp -= 1
		case .Ne_B: stack[sp-2] = val_bool(stack[sp-2].b != stack[sp-1].b); vm.sp -= 1

		case .Eq_Ref, .Ne_Ref:
			if !op_eq_ref(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Eq_Val, .Ne_Val:
			if !op_eq_val(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Cmp_S:
			if !op_cmp_s(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Concat:
			if !op_concat(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .I2F:
			i := sp - 1 - int(ins.a)
			stack[i] = val_float(f64(stack[i].i))
		case .U2F:
			i := sp - 1 - int(ins.a)
			stack[i] = val_float(f64(stack[i].uv))
		case .F2I:
			stack[sp-1] = val_int(i64(stack[sp-1].f))
		case .F2U:
			stack[sp-1] = val_uint(u64(stack[sp-1].f))
		case .B2I:
			stack[sp-1] = val_int(1 if stack[sp-1].b else 0)
		case .Narrow:
			stack[sp-1] = narrow_value(stack[sp-1], Scalar_Kind(ins.a))

		case .Jmp:
			fr.ip = int(ins.a)
		case .Jmp_False:
			vm.sp -= 1
			if !stack[vm.sp].b do fr.ip = int(ins.a)
		case .Jmp_True:
			vm.sp -= 1
			if stack[vm.sp].b do fr.ip = int(ins.a)

		case .Call, .Call_Method, .Call_Iface:
			argc := int(ins.b)
			f: ^Func
			#partial switch ins.op {
			case .Call:
				f = prog.funcs[ins.a]
			case .Call_Method:
				f = prog.funcs[ins.a]
				rk := stack[sp - argc].kind
				if rk != .Struct && rk != .Packed && rk != .Pod {
					vm_raise(vm, "null reference (calling %s)", f.name)
					return unwind(vm, base_sp, start_fc)
				}
			case .Call_Iface:
				fv: Value
				f, fv, argc = iface_target(vm, prog.names[ins.a], argc)
				if f == nil {
					if fv.kind == .Nil do return unwind(vm, base_sp, start_fc)
					pushed, ok := invoke(vm, fv, argc)
					if !ok do return unwind(vm, base_sp, start_fc)
					if pushed {
						fr = &vm.frames[vm.fc - 1]
						code = fr.func.code[:]
					}
					continue
				}
			}
			if f.native != nil {
				if !call_native(vm, f, argc) do return unwind(vm, base_sp, start_fc)
				continue
			}
			if jit_ready(vm, f) {
				if !jit_run(vm, f, argc) do return unwind(vm, base_sp, start_fc)
				continue
			}
			if !push_frame(vm, f, argc) do return unwind(vm, base_sp, start_fc)
			fr = &vm.frames[vm.fc - 1]
			code = f.code[:]

		case .Call_Value:
			argc := int(ins.b)
			fv := stack[sp - argc - 1]
			drop_arg(vm, sp - argc - 1, false) // fv's reference moves to invoke
			pushed, ok := invoke(vm, fv, argc)
			if !ok do return unwind(vm, base_sp, start_fc)
			if pushed {
				fr = &vm.frames[vm.fc - 1]
				code = fr.func.code[:]
			}

		case .Call_Field:
			fv, argc, found := field_target(vm, int(ins.a), ins.b)
			if !found do return unwind(vm, base_sp, start_fc)
			pushed, ok := invoke(vm, fv, argc)
			if !ok do return unwind(vm, base_sp, start_fc)
			if pushed {
				fr = &vm.frames[vm.fc - 1]
				code = fr.func.code[:]
			}

		case .Load_Capture:
			v := fr.closure.vals[1 + int(ins.a)]
			retain(v)
			stack[sp] = v
			vm.sp += 1

		case .Ret, .Ret_Void:
			result: Value
			has_value := ins.op == .Ret
			end_sp := sp
			if has_value {
				end_sp = sp - 1
				result = stack[end_sp]
			}
			if fr.func.has_ref_locals || end_sp != fr.base + fr.func.n_locals {
				for i in fr.base ..< end_sp do release(stack[i])
			}
			if fr.closure != nil {
				release(val_obj(.Func, &fr.closure.hdr))
				fr.closure = nil
			}
			vm.sp = fr.base
			vm.fc -= 1
			if vm.fc == start_fc {
				stack[vm.sp] = result
				vm.sp += 1
				return true
			}
			if has_value {
				stack[vm.sp] = result
				vm.sp += 1
			}
			fr = &vm.frames[vm.fc - 1]
			code = fr.func.code[:]

		case .Jmp_Ok:
			if stack[sp - 1].kind != .Err do fr.ip = int(ins.a)

		case .From_Err:
			stack[sp - 1].kind = .Struct

		case .Mark:
			stack[fr.base + int(ins.a)] = val_int(i64(sp - fr.base))

		case .Drop_To:
			level := fr.func.n_locals if ins.a < 0 else int(stack[fr.base + int(ins.a)].i)
			for i in fr.base + level ..< sp do release(stack[i])
			vm.sp = fr.base + level

		case .Missing_Ret:
			vm_raise(vm, "function '%s' reached its end without returning a value", fr.func.name)
			return unwind(vm, base_sp, start_fc)

		case .Make_Struct:
			if !op_make_struct(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Make_Union, .Union_Is, .Union_Payload:
			if !vm_op(vm, fr.base, ins) do return unwind(vm, base_sp, start_fc)

		case .Init_Check:
			if vm.inited[ins.a] {
				fr.ip = int(ins.b)
			} else {
				vm.inited[ins.a] = true
			}

		case .Slice_Push:
			if !op_slice_push(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Map_Get:
			if !op_map_get(vm, prog, stack, sp, ins) do return unwind(vm, base_sp, start_fc)

		case .Copy_Struct, .Slice, .Make_Bound, .Make_Bound_Iface, .Make_Closure, .Spawn, .Queue_Send,
		     .Queue_Recv, .Queue_Pending, .Queue_Close, .Queue_Closed, .To_Err, .Make_Array, .Make_Fixed_Array,
		     .Fixed_To_Slice, .Make_Slice, .Zero, .Enum_Str, .Rune_Str, .Str_Next, .Str_Next_Char, .Glob_Match,
		     .Print, .Format, .Assert, .To_Str, .To_Bin, .Type_Of, .Own_Slice, .Box, .Clone, .Collect, .Iface_Field,
		     .Iface_Set_Field, .Is, .Cast, .Slice_Pop, .Slice_Clear, .Make_Map, .Map_Get_Or, .Map_Set,
		     .Map_Has, .Map_Remove, .Map_Clear, .Map_Keys, .Map_Values, .Map_Next, .Slice_Remove, .Slice_Sort,
		     .Run_Query:
			if !vm_op(vm, fr.base, ins) do return unwind(vm, base_sp, start_fc)
		}
	}
}

// The larger operations of the interpreter, out of its loop. They take their operands from the stack and leave the result there; false
// means a runtime error was raised, and what is left of the operands is still
// on the stack. The first ones are often used, so the interpreter has them
// inline; vm_op has all of them.
@(private)
op_field :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 1]
		#partial switch s.kind {
		case .Struct:
			v := (^Struct_Obj)(s.obj).fields[ins.a]
			retain(v)
			stack[sp - 1] = v
			release(s)
		case .Packed:
			t := prog.types[s.off]
			f := t.fields[ins.a]
			buf: [8]u8
			raw := s.uv
			if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
			stack[sp - 1] = unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size])
		case .Pod:
			po := (^Pod_Obj)(s.obj)
			f := po.type.fields[ins.a]
			stack[sp - 1] = unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size])
			release(s)
		case:
			vm_raise(vm, "null reference (reading a field)")
			return false
		}
	}
	return true
}

@(private)
op_set_field :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 2]
		if s.kind != .Struct {
			vm_raise(vm, "null reference (writing a field)")
			return false
		}
		slot := &(^Struct_Obj)(s.obj).fields[ins.a]
		old := slot^
		slot^ = stack[sp - 1]
		vm.sp -= 2
		release(old)
		release(s)
	}
	return true
}

@(private)
op_set_val_field :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 2]
		val := stack[sp - 1]
		#partial switch s.kind {
		case .Packed:
			t := prog.types[s.off]
			f := t.fields[ins.a]
			buf: [8]u8
			raw := s.uv
			if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
			pack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size], val)
			release(val)
			raw = 0
			if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
			s.uv = raw
			stack[sp - 2] = s
			vm.sp -= 1
		case .Pod:
			po := (^Pod_Obj)(s.obj)
			if po.rc > 1 {
				np := new_pod(po.type)
				copy(np.data, po.data)
				release(s)
				po = np
				s = val_obj(.Pod, &np.hdr)
			}
			f := po.type.fields[ins.a]
			pack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size], val)
			release(val)
			stack[sp - 2] = s
			vm.sp -= 1
		case .Struct:
			so := (^Struct_Obj)(s.obj)
			if so.rc > 1 {
				ns := new_struct(so.type)
				for f, i in so.fields {
					retain(f)
					ns.fields[i] = f
				}
				release(s)
				so = ns
				s = val_obj(.Struct, &ns.hdr)
			}
			old := so.fields[ins.a]
			so.fields[ins.a] = val
			release(old)
			stack[sp - 2] = s
			vm.sp -= 1
		}
	}
	return true
}

@(private)
op_index :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		idx := stack[sp - 1].i
		s := stack[sp - 2]
		if s.kind == .Slice {
			if idx < 0 || idx >= i64(s.len) {
				vm_raise(vm, "index %d out of range (len %d)", idx, s.len)
				return false
			}
			v := slice_get(s, int(idx))
			stack[sp - 2] = v
			vm.sp -= 1
			release(s)
		} else {
			flen := fixed_array_len(s, prog)
			if idx < 0 || idx >= i64(flen) {
				vm_raise(vm, "index %d out of range (len %d)", idx, flen)
				return false
			}
			v := fixed_array_get(s, int(idx), prog)
			stack[sp - 2] = v
			vm.sp -= 1
			release(s)
		}
	}
	return true
}

@(private)
op_set_index :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 3]
		idx := stack[sp - 2].i
		if idx < 0 || idx >= i64(s.len) {
			vm_raise(vm, "index %d out of range (len %d)", idx, s.len)
			return false
		}
		slice_set(s, int(idx), stack[sp - 1])
		vm.sp = sp - 3
		release(s)
	}
	return true
}

@(private)
op_set_val_index :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 3]
		idx := stack[sp - 2].i
		val := stack[sp - 1]
		flen := fixed_array_len(s, prog)
		if idx < 0 || idx >= i64(flen) {
			vm_raise(vm, "index %d out of range (len %d)", idx, flen)
			return false
		}
		fixed_array_set_cow(&s, int(idx), val, prog)
		stack[sp - 3] = s
		vm.sp = sp - 2
	}
	return true
}

@(private)
op_str_index :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		idx := stack[sp - 1].i
		s := stack[sp - 2]
		if idx < 0 || idx >= i64(s.len) {
			vm_raise(vm, "index %d out of range (len %d)", idx, s.len)
			return false
		}
		b := (^Str_Obj)(s.obj).data[int(s.off) + int(idx)]
		stack[sp - 2] = val_int(i64(b))
		vm.sp -= 1
		release(s)
	}
	return true
}

@(private)
op_len :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		s := stack[sp - 1]
		n := i64(s.len)
		if s.kind == .Map {
			n = i64((^Map_Obj)(s.obj).count)
		} else if flen := fixed_array_len(s, prog); flen >= 0 {
			n = i64(flen)
		}
		stack[sp - 1] = val_int(n)
		release(s)

	// --- arithmetic (operand types are guaranteed by the compiler) ---
	}
	return true
}

@(private)
op_eq_ref :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		x, y := stack[sp-2], stack[sp-1]
		r := same_ref(x, y)
		if ins.op == .Ne_Ref do r = !r
		release(x)
		release(y)
		stack[sp-2] = val_bool(r)
		vm.sp -= 1
	}
	return true
}

@(private)
op_eq_val :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		x, y := stack[sp-2], stack[sp-1]
		r := val_equal(x, y)
		if ins.op == .Ne_Val do r = !r
		release(x)
		release(y)
		stack[sp-2] = val_bool(r)
		vm.sp -= 1
	}
	return true
}

@(private)
op_cmp_s :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		x, y := stack[sp-2], stack[sp-1]
		r := cmp_str(str_view(x), str_view(y), ins.a)
		release(x)
		release(y)
		stack[sp-2] = val_bool(r)
		vm.sp -= 1
	}
	return true
}

@(private)
op_concat :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		x, y := stack[sp-2], stack[sp-1]
		r := concat(x, y)
		release(x)
		release(y)
		stack[sp-2] = r
		vm.sp -= 1
	}
	return true
}

@(private)
op_make_struct :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		t := prog.types[ins.a]
		n := len(t.fields)
		base := sp - n
		switch t.layout {
		case .Inline:
			buf: [8]u8
			for f, i in t.fields {
				fv := stack[base + i]
				pack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size], fv)
				release(fv)
			}
			raw: u64 = 0
			if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
			vm.sp = base
			stack[vm.sp] = val_packed(t, raw)
			vm.sp += 1
		case .Pod:
			po := new_pod(t)
			for f, i in t.fields {
				fv := stack[base + i]
				pack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size], fv)
				release(fv)
			}
			vm.sp = base
			stack[vm.sp] = val_obj(.Pod, &po.hdr)
			vm.sp += 1
		case .Heap, .Ref:
			so := new_struct(t)
			copy(so.fields, stack[base:sp]) // ownership moves into the struct
			vm.sp = base
			stack[vm.sp] = val_obj(.Struct, &so.hdr)
			vm.sp += 1
		}
	}
	return true
}

@(private)
op_slice_push :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		hdr := stack[sp - 2]
		slice_push(&hdr, stack[sp - 1], prog.types[ins.a].elem)
		stack[sp - 2] = hdr
		vm.sp -= 1
	}
	return true
}

@(private)
op_map_get :: #force_inline proc(vm: ^VM, prog: ^Program, stack: []Value, sp: int, ins: Instr) -> bool {
	#no_bounds_check {
		mv, k := stack[sp - 2], stack[sp - 1]
		m := (^Map_Obj)(mv.obj)
		v, found := map_lookup(m, k)
		if found {
			retain(v)
		} else {
			v = zero_value(m.val_type)
		}
		release(k)
		release(mv)
		stack[sp - 2] = v
		vm.sp -= 1
	}
	return true
}

// `frame` is where the locals of the running function start.
@(private)
vm_op :: proc(vm: ^VM, frame: int, ins: Instr) -> bool #no_bounds_check {
	prog := vm.prog
	stack := vm.stack
	sp := vm.sp

	#partial switch ins.op {
	case .Field:
		return op_field(vm, prog, stack, sp, ins)
	case .Set_Field:
		return op_set_field(vm, prog, stack, sp, ins)
	case .Set_Val_Field:
		return op_set_val_field(vm, prog, stack, sp, ins)
	case .Index:
		return op_index(vm, prog, stack, sp, ins)
	case .Set_Index:
		return op_set_index(vm, prog, stack, sp, ins)
	case .Set_Val_Index:
		return op_set_val_index(vm, prog, stack, sp, ins)
	case .Str_Index:
		return op_str_index(vm, prog, stack, sp, ins)
	case .Len:
		return op_len(vm, prog, stack, sp, ins)
	case .Eq_Ref, .Ne_Ref:
		return op_eq_ref(vm, prog, stack, sp, ins)
	case .Eq_Val, .Ne_Val:
		return op_eq_val(vm, prog, stack, sp, ins)
	case .Cmp_S:
		return op_cmp_s(vm, prog, stack, sp, ins)
	case .Concat:
		return op_concat(vm, prog, stack, sp, ins)
	case .Make_Struct:
		return op_make_struct(vm, prog, stack, sp, ins)
	case .Make_Union:
		u := prog.types[ins.a]
		payload := stack[sp - 1]
		so := new_struct(u)
		so.fields[0] = val_int(i64(ins.b))
		so.fields[1] = payload
		stack[sp - 1] = val_obj(.Struct, &so.hdr)
	case .Union_Is:
		v := stack[sp - 1]
		stack[sp - 1] = val_bool(v.kind == .Struct && (^Struct_Obj)(v.obj).type.kind == .Union && (^Struct_Obj)(v.obj).fields[0].i == i64(ins.a))
		release(v)
	case .Union_Payload:
		v := stack[sp - 1]
		if v.kind != .Struct || (^Struct_Obj)(v.obj).type.kind != .Union || (^Struct_Obj)(v.obj).fields[0].i != i64(ins.a) {
			vm_raise(vm, "union payload binding does not match the active variant")
			return false
		}
		payload := (^Struct_Obj)(v.obj).fields[1]
		retain(payload)
		stack[sp - 1] = payload
		release(v)
	case .Slice_Push:
		return op_slice_push(vm, prog, stack, sp, ins)
	case .Map_Get:
		return op_map_get(vm, prog, stack, sp, ins)

	case .Copy_Struct:
		s := stack[sp - 1]
		#partial switch s.kind {
		case .Packed:
			// Already an inline value on the stack: zero-alloc copy!
		case .Pod, .Struct:
			stack[sp - 1] = clone_value(s)
			release(s)
		case:
			vm_raise(vm, "null reference (copying struct/class)")
			return false
		}

	case .Slice:
		n := 0
		hi_v, lo_v: i64 = -1, 0
		if ins.a & 2 != 0 { hi_v = stack[sp - 1 - n].i; n += 1 }
		if ins.a & 1 != 0 { lo_v = stack[sp - 1 - n].i; n += 1 }
		si := sp - 1 - n
		s := stack[si]
		if hi_v < 0 do hi_v = i64(s.len)
		if lo_v < 0 || lo_v > hi_v || hi_v > i64(s.len) {
			vm_raise(vm, "slice bounds [%d:%d] out of range (len %d)", lo_v, hi_v, s.len)
			return false
		}
		if s.kind == .Str {
			text := str_view(s)
			if !is_char_boundary(text, int(lo_v)) || !is_char_boundary(text, int(hi_v)) {
				vm_raise(vm, "slice [%d:%d] would cut a character in half (byte offsets must fall between characters; see substr())", lo_v, hi_v)
				return false
			}
		}
		s.off += i32(lo_v)
		s.len = i32(hi_v - lo_v)
		stack[si] = s // the reference moves into the new view
		vm.sp = si + 1

	case .Make_Bound:
		recv := stack[sp - 1]
		if recv.kind != .Struct && recv.kind != .Packed && recv.kind != .Pod {
			vm_raise(vm, "null reference (taking method %s)", prog.funcs[ins.a].name)
			return false
		}
		stack[sp - 1] = new_func_value(prog.funcs[ins.a], recv, nil) // recv's reference moves in

	case .Make_Bound_Iface:
		recv := stack[sp - 1]
		name := prog.names[ins.a]
		rt: ^Type
		#partial switch recv.kind {
		case .Struct: rt = (^Struct_Obj)(recv.obj).type
		case .Packed: rt = prog.types[recv.off]
		case .Pod:    rt = (^Pod_Obj)(recv.obj).type
		case:
			vm_raise(vm, "null reference (taking method '%s')", name)
			return false
		}
		if f := find_method_func(rt, name); f != nil {
			stack[sp - 1] = new_func_value(f, recv, nil)
		} else {
			if recv.kind != .Struct {
				vm_raise(vm, "value has no method '%s'", name)
				return false
			}
			so := (^Struct_Obj)(recv.obj)
			fi := field_index(so.type, name)
			if fi < 0 || so.fields[fi].kind != .Func {
				vm_raise(vm, "value has no method '%s'", name)
				return false
			}
			fv := so.fields[fi]
			fo := (^Func_Obj)(fv.obj)
			ft := so.type.fields[fi].type
			if len(ft.params) == int(ins.b) + 1 {
				// self-style field: bind the receiver, keep any captures
				caps: []Value
				if len(fo.vals) > 1 do caps = fo.vals[1:]
				for cv in caps do retain(cv)
				stack[sp - 1] = new_func_value(fo.func, recv, caps) // recv's reference moves in
			} else {
				retain(fv)
				stack[sp - 1] = fv
				release(recv)
			}
		}

	case .Make_Closure:
		n := int(ins.b)
		v := new_func_value(prog.funcs[ins.a], {}, stack[sp - n:sp]) // captures move in
		vm.sp -= n
		stack[vm.sp] = v
		vm.sp += 1

	case .Spawn:
		fv, st := stack[sp - 2], stack[sp - 1]
		q, ok := vm_spawn(vm, fv, st)
		if !ok do return false
		release(fv)
		release(st)
		stack[sp - 2] = q
		vm.sp -= 1

	case .Queue_Send:
		q, v := stack[sp - 2], stack[sp - 1]
		if q.kind != .Queue {
			vm_raise(vm, "send() on a null MessageQueue")
			return false
		}
		qo := (^Queue_Obj)(q.obj)
		sent := channel_send(qo.ch, qo.side, encode_for(prog, v))
		release(q)
		release(v)
		stack[sp - 2] = val_bool(sent)
		vm.sp -= 1

	case .Queue_Recv:
		q := stack[sp - 1]
		if q.kind != .Queue {
			vm_raise(vm, "recv() on a null MessageQueue")
			return false
		}
		qo := (^Queue_Obj)(q.obj)
		block := ins.a == 0
		// Only formatting scratch lives in the temp allocator, so a worker
		// can reset it whenever it waits.
		if block && vm.is_worker do free_all(context.temp_allocator)
		result: Value
		if msg, got := channel_recv(qo.ch, qo.side, block); got {
			vals, ok := decode_and_free(msg, qo.ch.allocator, prog)
			if !ok {
				vm_raise(vm, "received a message from a different version of the script (restart workers after a hot reload)")
				return false
			}
			if len(vals) > 0 do result = vals[0]
		}
		release(q)
		stack[sp - 1] = result

	case .Queue_Pending:
		q := stack[sp - 1]
		if q.kind != .Queue {
			vm_raise(vm, "pending() on a null MessageQueue")
			return false
		}
		qo := (^Queue_Obj)(q.obj)
		n := channel_pending(qo.ch, qo.side)
		release(q)
		stack[sp - 1] = val_int(i64(n))

	case .Queue_Close:
		q := stack[sp - 1]
		if q.kind == .Queue {
			qo := (^Queue_Obj)(q.obj)
			channel_close(qo.ch, qo.side)
		}
		release(q)
		vm.sp -= 1

	case .Queue_Closed:
		q := stack[sp - 1]
		closed := true
		if q.kind == .Queue {
			qo := (^Queue_Obj)(q.obj)
			closed = channel_is_closed(qo.ch, qo.side)
		}
		release(q)
		stack[sp - 1] = val_bool(closed)

	case .To_Err:
		if stack[sp - 1].kind != .Struct {
			vm_raise(vm, "returned a null Error")
			return false
		}
		stack[sp - 1].kind = .Err // the same object

	case .Make_Array:
		t := prog.types[ins.a]
		n := int(ins.b)
		base := sp - n
		if is_packed_slice(t.elem) {
			v := new_array(t.elem, n)
			a := (^Array_Obj)(v.obj)
			stride := t.elem.byte_size
			for i in 0 ..< n {
				ev := stack[base + i]
				if stride > 0 do pack_value(t.elem, a.raw[i * stride : (i + 1) * stride], ev)
				release(ev)
			}
			vm.sp = base
			stack[vm.sp] = v
			vm.sp += 1
		} else {
			v := new_array(t.elem, 0)
			a := (^Array_Obj)(v.obj)
			append(&a.items, ..stack[base:sp])
			v.len = i32(n)
			vm.sp = base
			stack[vm.sp] = v
			vm.sp += 1
		}

	case .Make_Fixed_Array:
		t := prog.types[ins.a]
		n := int(ins.b)
		base := sp - n
		switch t.layout {
		case .Inline:
			buf: [8]u8
			stride := t.elem.byte_size
			for i in 0 ..< n {
				ev := stack[base + i]
				if stride > 0 do pack_value(t.elem, buf[i * stride : (i + 1) * stride], ev)
				release(ev)
			}
			raw: u64 = 0
			if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
			vm.sp = base
			stack[vm.sp] = val_packed(t, raw)
			vm.sp += 1
		case .Pod:
			po := new_pod(t)
			stride := t.elem.byte_size
			for i in 0 ..< n {
				ev := stack[base + i]
				if stride > 0 do pack_value(t.elem, po.data[i * stride : (i + 1) * stride], ev)
				release(ev)
			}
			vm.sp = base
			stack[vm.sp] = val_obj(.Pod, &po.hdr)
			vm.sp += 1
		case .Heap, .Ref:
			so := new_struct(t)
			for i in 0 ..< n do so.fields[i] = stack[base + i]
			for i in n ..< t.array_len do so.fields[i] = zero_value(t.elem)
			vm.sp = base
			stack[vm.sp] = val_obj(.Struct, &so.hdr)
			vm.sp += 1
		}

	case .Fixed_To_Slice:
		st := prog.types[ins.a]
		flags := ins.b
		n := 0
		hi_v, lo_v: i64 = -1, 0
		if flags & 2 != 0 { hi_v = stack[sp - 1 - n].i; n += 1 }
		if flags & 1 != 0 { lo_v = stack[sp - 1 - n].i; n += 1 }
		si := sp - 1 - n
		s := stack[si]
		flen := fixed_array_len(s, prog)
		if hi_v < 0 do hi_v = i64(flen)
		if lo_v < 0 || lo_v > hi_v || hi_v > i64(flen) {
			vm_raise(vm, "slice bounds [%d:%d] out of range (len %d)", lo_v, hi_v, flen)
			return false
		}
		cnt := int(hi_v - lo_v)
		out := new_array(st.elem, cnt)
		if is_packed_slice(st.elem) && (s.kind == .Packed || s.kind == .Pod) {
			stride := st.elem.byte_size
			if stride > 0 && cnt > 0 {
				scratch: [8]u8
				raw, _ := val_raw_bytes(s, &scratch, prog)
				a := (^Array_Obj)(out.obj)
				copy(a.raw[:], raw[int(lo_v) * stride : int(hi_v) * stride])
			}
		} else {
			for i in 0 ..< cnt {
				slice_set(out, i, fixed_array_get(s, int(lo_v) + i, prog))
			}
		}
		release(s)
		stack[si] = out
		vm.sp = si + 1

	case .Make_Slice:
		t := prog.types[ins.a]
		n := stack[sp - 1].i
		if n < 0 || n > 1 << 28 {
			vm_raise(vm, "make(): bad length %d", n)
			return false
		}
		stack[sp - 1] = new_array(t.elem, int(n))

	case .Zero:
		stack[sp] = zero_value(prog.types[ins.a])
		vm.sp += 1

	case .Enum_Str:
		t := prog.types[ins.a]
		v := stack[sp - 1].i
		stack[sp - 1] = enum_text(t, v, ins.b != 0)

	case .Rune_Str:
		buf, w := utf8.encode_rune(rune(stack[sp - 1].i))
		stack[sp - 1] = make_string(string(buf[:w]))

	case .Str_Next:
		s := stack[sp - 1]
		cur := &stack[frame + int(ins.a)]
		text := str_view(s)
		at := int(cur.i)
		if at >= len(text) {
			release(s)
			stack[sp - 1] = val_bool(false)
		} else {
			r, w := utf8.decode_rune_in_string(text[at:]) // invalid bytes give U+FFFD, width 1
			cur.i = i64(at + w)
			release(s) // the loop's hidden local still holds the string
			stack[sp - 1] = val_int(i64(at))
			stack[sp] = val_int(i64(r))
			stack[sp + 1] = val_bool(true)
			vm.sp += 2
		}

	case .Str_Next_Char:
		s := stack[sp - 1]
		cur := &stack[frame + int(ins.a)]
		text := str_view(s)
		at := int(cur.i)
		if at >= len(text) {
			release(s)
			stack[sp - 1] = val_bool(false)
		} else {
			end := next_char_end(text, at)
			cur.i = i64(end)
			ch := s // a view of the character: no copying
			ch.off = s.off + i32(at)
			ch.len = i32(end - at)
			stack[sp - 1] = val_int(i64(at)) // s's reference moves into ch
			stack[sp] = ch
			stack[sp + 1] = val_bool(true)
			vm.sp += 2
		}

	case .Glob_Match:
		s := stack[sp - 1]
		pattern := str_view(prog.consts[ins.a])
		slot := int(ins.b & 0xFFFF)
		ncaps := int((ins.b >> 16) & 0x3FFF)
		ci := (ins.b >> 30) & 1 != 0
		caps: [MAX_CAPTURES][2]int
		matched := glob_match(pattern, str_view(s), caps[:ncaps], ci)
		if matched {
			// Captures are views into the subject: no copying.
			for k in 0 ..< ncaps {
				cv := s
				cv.off = s.off + i32(caps[k][0])
				cv.len = i32(caps[k][1] - caps[k][0])
				if cv.len == 0 do cv.obj = nil
				retain(cv)
				dst := &stack[frame + slot + k]
				old := dst^
				dst^ = cv
				release(old)
			}
		}
		stack[sp - 1] = val_bool(matched)
		release(s)

	case .Print:
		n := int(ins.a)
		b := strings.builder_make(context.temp_allocator)
		for i in 0 ..< n {
			if i > 0 do strings.write_byte(&b, ' ')
			format_value(&b, stack[sp - n + i])
			release(stack[sp - n + i])
		}
		vm.sp -= n
		vm.print_proc(vm, strings.to_string(b))

	case .Format:
		n := int(ins.a)
		base := sp - n
		tmpl := str_view(stack[base])
		out := format_template(tmpl, stack[base + 1 : sp])
		for i in 0 ..< n do release(stack[base + i])
		vm.sp = base
		stack[vm.sp] = make_string(out)
		vm.sp += 1

	case .Assert:
		has_msg := ins.a != 0
		msg_v: Value
		if has_msg {
			msg_v = stack[sp - 1]
			vm.sp -= 1
		}
		cond := stack[vm.sp - 1].b
		vm.sp -= 1
		if !cond {
			if has_msg {
				msg := strings.clone(str_view(msg_v), context.temp_allocator)
				release(msg_v)
				vm_raise(vm, "assertion failed: %s", msg)
			} else {
				vm_raise(vm, "assertion failed")
			}
			return false
		}
		if has_msg do release(msg_v)

	case .To_Str:
		v := stack[sp - 1]
		if v.kind == .Bin {
			if !utf8.valid_string(str_view(v)) {
				vm_raise(vm, "the binary is not valid UTF-8 (check with is_utf8(), or use decode_utf8())")
				return false
			}
			stack[sp - 1].kind = .Str // same bytes, same object
		} else if v.kind != .Str {
			stack[sp - 1] = value_to_string(v)
			release(v)
		}

	case .To_Bin:
		v := stack[sp - 1]
		if v.kind == .Str {
			stack[sp - 1].kind = .Bin // same bytes, same object
		} else if raw_scratch: [8]u8; true {
			if raw, ok := val_raw_bytes(v, &raw_scratch, prog); ok {
				stack[sp - 1] = make_binary(raw)
				release(v)
			} else {
				items := slice_items(v)
				data := make([]u8, len(items))
				defer delete(data)
				for item, i in items {
					if item.i < 0 || item.i > 255 {
						vm_raise(vm, "%d at index %d is not a byte (0 to 255)", item.i, i)
						return false
					}
					data[i] = u8(item.i)
				}
				stack[sp - 1] = make_binary(data)
				release(v)
			}
		}

	case .Type_Of:
		v := stack[sp - 1]
		stack[sp - 1] = val_type(type_of_value(prog, v))
		release(v)

	case .Box:
		stack[sp - 1] = box_typed(stack[sp - 1], prog.types[ins.a])

	case .Own_Slice:
		if stack[sp - 1].obj == nil do stack[sp - 1] = new_array(prog.types[ins.a].elem, 0)

	case .Clone:
		v := stack[sp - 1]
		stack[sp - 1] = clone_value(v)
		release(v)

	case .Collect:
		stack[sp] = val_int(i64(gc_collect(&vm.gc)))
		vm.sp += 1

	case .Iface_Field:
		v := stack[sp - 1]
		name := prog.names[ins.a]
		if name == "len" {
			if flen := fixed_array_len(v, prog); flen >= 0 {
				stack[sp - 1] = val_int(i64(flen))
				release(v)
				return true
			}
		}
		#partial switch v.kind {
		case .Struct:
			so := (^Struct_Obj)(v.obj)
			fi := field_index(so.type, name)
			if fi < 0 {
				vm_raise(vm, "value has no field '%s'", name)
				return false
			}
			f := so.fields[fi]
			retain(f)
			stack[sp - 1] = f
			release(v)
		case .Packed:
			t := prog.types[v.off]
			fi := field_index(t, name)
			if fi < 0 {
				vm_raise(vm, "value has no field '%s'", name)
				return false
			}
			f := t.fields[fi]
			buf: [8]u8
			raw := v.uv
			if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
			stack[sp - 1] = unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size])
		case .Pod:
			po := (^Pod_Obj)(v.obj)
			fi := field_index(po.type, name)
			if fi < 0 {
				vm_raise(vm, "value has no field '%s'", name)
				return false
			}
			f := po.type.fields[fi]
			stack[sp - 1] = unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size])
			release(v)
		case .Str, .Bin, .Slice:
			stack[sp - 1] = val_int(i64(v.len))
			release(v)
		case .Map:
			stack[sp - 1] = val_int(i64((^Map_Obj)(v.obj).count))
			release(v)
		case:
			vm_raise(vm, "null reference (reading field '%s')", name)
			return false
		}

	case .Iface_Set_Field:
		s := stack[sp - 2]
		name := prog.names[ins.a]
		if s.kind == .Packed || s.kind == .Pod {
			tn := prog.types[s.off].name if s.kind == .Packed else (^Pod_Obj)(s.obj).type.name
			vm_raise(vm, "cannot mutate field '%s' of value struct '%s' through an interface", name, tn)
			return false
		}
		if s.kind != .Struct {
			if s.kind == .Nil {
				vm_raise(vm, "null reference (writing field '%s')", name)
			} else {
				vm_raise(vm, "'%s' is read-only on strings and slices", name)
			}
			return false
		}
		so := (^Struct_Obj)(s.obj)
		if so.type.is_value {
			vm_raise(vm, "cannot mutate field '%s' of value struct '%s' through an interface", name, so.type.name)
			return false
		}
		fi := field_index(so.type, name)
		if fi < 0 {
			vm_raise(vm, "value has no field '%s'", name)
			return false
		}
		old := so.fields[fi]
		so.fields[fi] = stack[sp - 1]
		vm.sp -= 2
		release(old)
		release(s)

	case .Is:
		v := stack[sp - 1]
		stack[sp - 1] = val_bool(dyn_is_exact(v, prog.types[ins.a]))
		release(v)

	case .Cast:
		t := prog.types[ins.a]
		v := stack[sp - 1]
		if !dyn_casts(v, t) && !(v.kind == .Nil && is_ref_type(t)) {
			vm_raise(vm, "interface value is not a '%s'", type_name(t))
			return false
		}
		if v.kind == .Int && t.kind != .Interface do stack[sp - 1].off = 0 // see box_typed

	case .Slice_Pop:
		hdr := stack[sp - 1]
		if hdr.len == 0 {
			vm_raise(vm, "pop() from an empty slice")
			return false
		}
		v := slice_pop(&hdr)
		stack[sp - 1] = hdr
		stack[sp] = v
		vm.sp += 1

	case .Slice_Clear:
		hdr := stack[sp - 1]
		slice_clear(&hdr)
		stack[sp - 1] = hdr

	case .Make_Map:
		n := int(ins.b)
		mv := new_map(prog.types[ins.a])
		m := (^Map_Obj)(mv.obj)
		for i in 0 ..< n {
			map_put(m, stack[sp - 2 * n + 2 * i], stack[sp - 2 * n + 2 * i + 1]) // takes ownership
		}
		vm.sp -= 2 * n
		stack[vm.sp] = mv
		vm.sp += 1

	case .Map_Get_Or:
		mv, k, d := stack[sp - 3], stack[sp - 2], stack[sp - 1]
		v, found := map_lookup((^Map_Obj)(mv.obj), k)
		if found {
			retain(v)
			release(d)
		} else {
			v = d // the default's reference moves into the result
		}
		release(k)
		release(mv)
		stack[sp - 3] = v
		vm.sp -= 2

	case .Map_Set:
		mv := stack[sp - 3]
		map_put((^Map_Obj)(mv.obj), stack[sp - 2], stack[sp - 1]) // takes key and value
		vm.sp -= 3
		release(mv)

	case .Map_Has:
		mv, k := stack[sp - 2], stack[sp - 1]
		_, found := map_lookup((^Map_Obj)(mv.obj), k)
		release(k)
		release(mv)
		stack[sp - 2] = val_bool(found)
		vm.sp -= 1

	case .Map_Remove:
		mv, k := stack[sp - 2], stack[sp - 1]
		removed := map_delete((^Map_Obj)(mv.obj), k)
		release(k)
		release(mv)
		stack[sp - 2] = val_bool(removed)
		vm.sp -= 1

	case .Map_Clear:
		mv := stack[sp - 1]
		map_clear((^Map_Obj)(mv.obj))
		vm.sp -= 1
		release(mv)

	case .Map_Keys, .Map_Values:
		mv := stack[sp - 1]
		stack[sp - 1] = map_column((^Map_Obj)(mv.obj), prog.types[ins.a], ins.op == .Map_Values)
		release(mv)

	case .Map_Next:
		mv := stack[sp - 1]
		m := (^Map_Obj)(mv.obj)
		cur := &stack[frame + int(ins.a)]
		e := map_next(m, int(cur.i))
		if e < 0 {
			stack[sp - 1] = val_bool(false)
		} else {
			cur.i = i64(e + 1)
			k, v := m.kv[2 * e], m.kv[2 * e + 1]
			retain(k)
			retain(v)
			stack[sp - 1] = k
			stack[sp] = v
			stack[sp + 1] = val_bool(true)
			vm.sp += 2
		}
		release(mv)

	case .Slice_Remove:
		hdr := stack[sp - 2]
		idx := stack[sp - 1].i
		if idx < 0 || idx >= i64(hdr.len) {
			vm_raise(vm, "remove(%d) out of range (len %d)", idx, hdr.len)
			return false
		}
		slice_remove(&hdr, int(idx), prog.types[ins.a].elem)
		stack[sp - 2] = hdr
		vm.sp -= 1

	case .Slice_Sort:
		has_cmp := ins.a != 0
		cmp_v: Value
		if has_cmp {
			cmp_v = stack[sp - 1]
			vm.sp -= 1
		}
		sv := stack[vm.sp - 1]
		vm.sp -= 1
		ok := slice_sort_in_place(vm, sv, has_cmp, cmp_v)
		if has_cmp do release(cmp_v)
		release(sv)
		if !ok do return false

	case .Run_Query:
		plan := prog.queries[ins.a]
		n_src := int(ins.b & 0xFFFF)
		n_prm := int((ins.b >> 16) & 0xFFFF)
		total := n_src + n_prm
		base := sp - total
		// Copy slices out of the stack before calling closures/backends, since
		// in-memory query closures execute on this same VM stack.
		sources := make([]Value, n_src, vm.allocator)
		params  := make([]Value, n_prm, vm.allocator)
		for i in 0 ..< n_src do sources[i] = stack[base + i]
		for i in 0 ..< n_prm do params[i]  = stack[base + n_src + i]
		vm.sp = base
		res, ok := execute_query(vm, plan, sources, params)
		for v in sources do release(v)
		for v in params do release(v)
		delete(sources, vm.allocator)
		delete(params, vm.allocator)
		if !ok {
			release(res)
			return false
		}
		stack[vm.sp] = res
		vm.sp += 1
	case:
		unreachable()
	}
	return true
}

// Releases everything this execution pushed and reports failure.
@(private)
unwind :: proc(vm: ^VM, base_sp, start_fc: int) -> bool {
	for i := vm.fc - 1; i >= start_fc; i -= 1 {
		if cl := vm.frames[i].closure; cl != nil {
			vm.frames[i].closure = nil
			release(val_obj(.Func, &cl.hdr))
		}
	}
	for i in base_sp ..< vm.sp do release(vm.stack[i])
	vm.sp = base_sp
	vm.fc = start_fc
	return false
}

// How to write one value: [<|^|>|-|+|0]* [width] [.digits] [d|x|X|f|%|s|v]
Format_Spec :: struct {
	align:      u8,   // '<', '^', '>', or 0: text to the left, numbers to the right
	zero, plus: bool,
	width:      int,  // in characters
	prec:       int,  // -1: not given
	kind:       u8,
}

@(private)
parse_format_spec :: proc(spec: string) -> (f: Format_Spec, ok: bool) {
	number :: proc(s: string, i: ^int) -> (n: int) {
		for i^ < len(s) && s[i^] >= '0' && s[i^] <= '9' {
			n = min(n * 10 + int(s[i^] - '0'), 1000)
			i^ += 1
		}
		return
	}
	i := 0
	flags: for i < len(spec) {
		switch spec[i] {
		case '<', '^', '>': f.align = spec[i]
		case '-': f.align = '<'
		case '+': f.plus = true
		case '0': f.zero = true
		case: break flags
		}
		i += 1
	}
	f.width = number(spec, &i)
	f.prec = -1
	if i < len(spec) && spec[i] == '.' {
		i += 1
		f.prec = number(spec, &i)
	}
	if i < len(spec) {
		switch spec[i] {
		case 'd', 'x', 'X', 'f', '%', 's', 'v': f.kind = spec[i]
		case: return {}, false
		}
		i += 1
	}
	return f, i == len(spec)
}

// Writes `text`, and what is missing to the width
@(private)
write_padded :: proc(b: ^strings.Builder, text: string, f: Format_Spec, number: bool) {
	text := text
	sign := ""
	if number {
		if strings.has_prefix(text, "-") do sign, text = "-", text[1:]
		else if f.plus do sign = "+"
	}
	missing := max(f.width - len(sign) - strings.rune_count(text), 0)
	left, zeros := 0, 0
	switch {
	case number && f.zero && f.align == 0: zeros = missing
	case f.align == '^':                   left = missing / 2
	case f.align == '>', f.align == 0 && number: left = missing
	}
	for _ in 0 ..< left do strings.write_byte(b, ' ')
	strings.write_string(b, sign)
	for _ in 0 ..< zeros do strings.write_byte(b, '0')
	strings.write_string(b, text)
	for _ in 0 ..< missing - left - zeros do strings.write_byte(b, ' ')
}

// Formats a template string supporting both `{}` / `{:.2f}` / `{:03d}` / `{:<8}` and
// C-style `%s`, `%d`, `%f`, `%.2f`, `%x`, `%X`, `%v` (plus `%%`, `{{`, `}}`).
@(private)
format_template :: proc(tmpl: string, args: []Value) -> string {
	b := strings.builder_make(context.temp_allocator)
	ai := 0
	n := len(tmpl)
	i := 0
	write_spec :: proc(b: ^strings.Builder, v: Value, spec: string) {
		if spec == "" {
			format_value(b, v)
			return
		}
		f, ok := parse_format_spec(spec)
		if !ok {
			format_value(b, v)
			return
		}
		text := strings.builder_make(context.temp_allocator)
		number := v.kind == .Int || v.kind == .UInt || v.kind == .Float
		if v.kind == .Int && v.off != 0 && (f.kind == 0 || f.kind == 's' || f.kind == 'v') do number = false // the name of an enum
		if number {
			real := v.f if v.kind == .Float else (f64(v.uv) if v.kind == .UInt else f64(v.i))
			switch f.kind {
			case 'x', 'X', 'd':
				verb := "%x" if f.kind == 'x' else "%X" if f.kind == 'X' else "%d"
				if v.kind == .UInt do fmt.sbprintf(&text, verb, v.uv)
				else do fmt.sbprintf(&text, verb, v.i if v.kind == .Int else i64(v.f))
			case 'f':
				if f.prec >= 0 do fmt.sbprintf(&text, "%.*f", f.prec, real)
				else do fmt.sbprintf(&text, "%f", real)
			case '%':
				fmt.sbprintf(&text, "%.*f", max(f.prec, 0), real * 100)
				strings.write_byte(&text, '%')
			case:
				if f.prec >= 0 && v.kind == .Float do fmt.sbprintf(&text, "%.*f", f.prec, real)
				else do format_value(&text, v)
			}
		} else {
			format_value(&text, v)
		}
		write_padded(b, strings.to_string(text), f, number)
	}
	for i < n {
		c := tmpl[i]
		if c == '{' {
			if i + 1 < n && tmpl[i + 1] == '{' {
				strings.write_byte(&b, '{')
				i += 2
				continue
			}
			end := i + 1
			for end < n && tmpl[end] != '}' do end += 1
			if end < n {
				spec := tmpl[i + 1 : end]
				if len(spec) > 0 && spec[0] == ':' do spec = spec[1:]
				if ai < len(args) {
					write_spec(&b, args[ai], spec)
					ai += 1
				} else {
					strings.write_string(&b, tmpl[i : end + 1])
				}
				i = end + 1
				continue
			}
		} else if c == '}' && i + 1 < n && tmpl[i + 1] == '}' {
			strings.write_byte(&b, '}')
			i += 2
			continue
		} else if c == '%' && i + 1 < n {
			if tmpl[i + 1] == '%' {
				strings.write_byte(&b, '%')
				i += 2
				continue
			}
			k := i + 1
			for k < n && ((tmpl[k] >= '0' && tmpl[k] <= '9') || tmpl[k] == '.' || tmpl[k] == '-' || tmpl[k] == '+') do k += 1
			if k < n && (tmpl[k] == 's' || tmpl[k] == 'd' || tmpl[k] == 'f' || tmpl[k] == 'x' || tmpl[k] == 'X' || tmpl[k] == 'v') {
				spec := tmpl[i + 1 : k + 1]
				if ai < len(args) {
					write_spec(&b, args[ai], spec)
					ai += 1
				} else {
					strings.write_string(&b, tmpl[i : k + 1])
				}
				i = k + 1
				continue
			}
		}
		strings.write_byte(&b, c)
		i += 1
	}
	return strings.to_string(b)
}

// Stable in-place merge sort over a slice's view [off : off + len].
// Safely handles runtime errors raised inside a user comparator.
@(private)
slice_sort_in_place :: proc(vm: ^VM, sv: Value, has_cmp: bool, cmp_v: Value) -> bool {
	if sv.kind != .Slice || sv.obj == nil || sv.len <= 1 do return true
	n := slice_len(sv)
	if n <= 1 do return true
	a := (^Array_Obj)(sv.obj)
	packed := is_packed_slice(a.elem)

	// Snapshot into a working buffer.
	buf := make([]Value, n, vm.allocator)
	tmp := make([]Value, n, vm.allocator)
	defer {
		if packed {
			for v in buf do release(v)
		}
		delete(buf, vm.allocator)
		delete(tmp, vm.allocator)
	}
	if packed {
		for i in 0 ..< n do buf[i] = slice_get(sv, i)
	} else {
		copy(buf, slice_items(sv))
	}

	less :: proc(vm: ^VM, a, b: Value, has_cmp: bool, cmp_v: Value) -> (bool, bool) {
		if !has_cmp do return q_cmp_value(a, b) < 0, true
		args := [2]Value{a, b}
		res, ok := call_qfn(vm, cmp_v, args[:])
		if !ok do return false, false
		r := res.kind == .Bool && res.b
		release(res)
		return r, true
	}

	// Bottom-up stable merge sort
	for width := 1; width < n; width *= 2 {
		for lo := 0; lo < n; lo += 2 * width {
			mid := min(lo + width, n)
			hi  := min(lo + 2 * width, n)
			i, j, k := lo, mid, lo
			for i < mid && j < hi {
				// Use !(buf[j] < buf[i]) to preserve stability when equal.
				j_lt_i, ok := less(vm, buf[j], buf[i], has_cmp, cmp_v)
				if !ok do return false
				if j_lt_i {
					tmp[k] = buf[j]
					j += 1
				} else {
					tmp[k] = buf[i]
					i += 1
				}
				k += 1
			}
			for i < mid { tmp[k] = buf[i]; i += 1; k += 1 }
			for j < hi  { tmp[k] = buf[j]; j += 1; k += 1 }
			copy(buf[lo:hi], tmp[lo:hi])
		}
	}
	if packed {
		stride := a.elem.byte_size
		if stride > 0 {
			for i in 0 ..< n {
				pos := int(sv.off) + i
				pack_value(a.elem, a.raw[pos * stride : (pos + 1) * stride], buf[i])
			}
		}
	} else {
		copy(slice_items(sv), buf)
	}
	return true
}
