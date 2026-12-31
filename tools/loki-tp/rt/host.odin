// Calling the native functions of Loki's modules.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import loki "../../../loki"

//---
// Those functions are written for the VM: they take and return loki.Values, and
// look types up in a loki.Program. The program carries its source for that and
// compiles it when it starts, but no bytecode runs. A call copies the arguments
// to Values (with everything they refer to), and afterwards copies back what the
// function changed. An object that goes in and comes out again is the same one.

_loki_main_vm: ^loki.VM
@(thread_local) _loki_vm: ^loki.VM

Loki_Bridge :: struct {
	vm:  ^loki.VM,
	out: map[rawptr]loki.Value, // our object -> its Value (owned)
	ins: map[^loki.Obj]rawptr,  // and back
	sent: [dynamic]Loki_Sent,
}
Loki_Sent :: struct {
	t:   ^Loki_Type,
	p:   rawptr,
	obj: ^loki.Obj,
}

_loki_host_vm :: proc() -> ^loki.VM {
	if _loki_vm == nil {
		context.allocator = runtime.heap_allocator()
		_loki_vm = loki.host_fork(_loki_main_vm)
	}
	return _loki_vm
}

// Loads the script like loki-tp did: the same types and functions get the same
// numbers.
_loki_host_start :: proc() {
	context.allocator = runtime.heap_allocator()
	vm := loki.vm_create()
	vm.use_jit = false
	_loki_host_register(vm)
	_loki_host_files(vm)
	b := loki.Bundle{entry = _loki_entry}
	for f in _loki_files do b.files[f[0]] = f[1]
	for c in _loki_collections do b.collections[c[0]] = c[1]
	if !loki.vm_load_bundle(vm, &b, run_init = false) {
		fmt.eprintln(loki.vm_error(vm))
		_loki_exit(1)
	}
	delete(b.files)
	delete(b.collections)
	if len(vm.prog.funcs) != _loki_n_funcs {
		fmt.eprintln("loki-tp: the program doesn't match the Loki library it was built with")
		_loki_exit(1)
	}
	_loki_main_vm = vm
	_loki_vm = vm
}

// Its assets are in the program. The state is next to it, if there is such a folder, or else in
// the one that the system has for this user.
_loki_host_files :: proc(vm: ^loki.VM) {
	dir, err := os.get_executable_directory(context.temp_allocator)
	if err != nil do dir = "."
	state := fmt.tprintf("%s/state", dir)
	if _loki_id != "" && !os.is_directory(state) { // "": a program of tests leaves nothing there
		if folder := loki.program_folder(_loki_id); folder != "" do state = fmt.tprintf("%s/state", folder)
	}
	if len(_loki_assets) == 0 {
		loki.vm_set_app(vm, fmt.tprintf("%s/assets", dir), state)
		return
	}
	pack, perr := loki.pack_open_bytes(_loki_assets)
	if perr != nil {
		fmt.eprintln("the assets in this program are damaged")
		_loki_exit(1)
	}
	loki.vm_set_app_pack(vm, pack, state)
	loki.pack_close(pack) // the VM keeps it
}

_loki_restore_console :: proc() { loki.restore_console() }
_loki_host_stop :: proc() {
	if _loki_main_vm == nil do return
	context.allocator = runtime.heap_allocator()
	_loki_host_shutdown()
}
_loki_host_thread_stop :: proc() {
	if _loki_vm == nil do return
	context.allocator = runtime.heap_allocator()
	loki.vm_destroy(_loki_vm)
	_loki_vm = nil
}

// args and ret: a type and where the value is.
_loki_host_call :: proc(at: int, fn: int, args: []Loki_Any, ret: Loki_Any, changes: bool) {
	vm := _loki_host_vm()
	loki.enter_vm(vm)
	f := vm.prog.funcs[fn]
	b: Loki_Bridge
	b.vm = vm
	vals: [16]loki.Value
	for a, i in args do vals[i] = _loki_to_value(&b, _loki_type(a.tid), a.ptr)
	res, ok := loki.host_call(vm, f, vals[:len(args)])
	_loki_host_end(at, &b, vals[:len(args)], res, ok, ret, changes)
}

_loki_host_query :: proc(at: int, plan: int, sources, params: []Loki_Any, ret: Loki_Any) {
	vm := _loki_host_vm()
	loki.enter_vm(vm)
	b: Loki_Bridge
	b.vm = vm
	vals: [64]loki.Value
	n := 0
	for a in sources {
		vals[n] = _loki_to_value(&b, _loki_type(a.tid), a.ptr)
		n += 1
	}
	for a in params {
		vals[n] = _loki_to_value(&b, _loki_type(a.tid), a.ptr)
		n += 1
	}
	res, ok := loki.host_query(vm, vm.prog.queries[plan], vals[:len(sources)], vals[len(sources):n])
	_loki_host_end(at, &b, vals[:n], res, ok, ret, false)
}

_loki_host_end :: proc(at: int, b: ^Loki_Bridge, args: []loki.Value, res: loki.Value, ok: bool, ret: Loki_Any, changes: bool) {
	if !ok do _loki_panic(at, "%s", loki.host_error(b.vm))
	if changes {
		for s in b.sent do _loki_update(b, s)
	}
	if ret.ptr != nil do _loki_from_value(b, _loki_type(ret.tid), res, ret.ptr)
	context.allocator = b.vm.allocator
	loki.release(res)
	for v in args do loki.release(v)
	for _, v in b.out do loki.release(v)
	context.allocator = b.out.allocator if b.out != nil else context.allocator
	delete(b.out)
	delete(b.ins)
	delete(b.sent)
}

// Reading a member can make a new Value, which has to come from the VM's
// allocator: the VM frees it.
_loki_item :: proc(b: ^Loki_Bridge, v: loki.Value, i: int) -> loki.Value {
	context.allocator = b.vm.allocator
	return loki.slice_get(v, i)
}
_loki_member :: proc(b: ^Loki_Bridge, v: loki.Value, i: int) -> loki.Value {
	context.allocator = b.vm.allocator
	return loki.struct_get_index(v, i)
}
_loki_fixed_item :: proc(b: ^Loki_Bridge, v: loki.Value, i: int) -> loki.Value {
	context.allocator = b.vm.allocator
	return loki.fixed_array_get(v, i, b.vm.prog)
}

// Are items of a packed VM array stored like ours?
_loki_same_layout :: proc(e: ^Loki_Type, l: ^loki.Type) -> bool {
	return e.kind != .Struct && e.kind != .Fixed_Array && e.size == l.byte_size
}

// An owned Value with a copy of what is at p.
_loki_to_value :: proc(b: ^Loki_Bridge, t: ^Loki_Type, p: rawptr) -> loki.Value {
	vm := b.vm
	lt := vm.prog.types[t.index] if t.index < len(vm.prog.types) else nil // function types may be ours only
	known :: proc(b: ^Loki_Bridge, p: rawptr) -> (loki.Value, bool) {
		v, ok := b.out[p]
		if ok do loki.retain(v)
		return v, ok
	}
	remember :: proc(b: ^Loki_Bridge, t: ^Loki_Type, p: rawptr, v: loki.Value) {
		loki.retain(v)
		b.out[p] = v
		b.ins[v.obj] = p
		append(&b.sent, Loki_Sent{t, p, v.obj})
	}
	switch t.kind {
	case .Void, .Null, .Queue, .Result: return {}
	case .Int, .Enum, .Rune:
		x := _loki_int(t, p)
		if t.kind != .Int do return loki.box_typed(loki.val_int(x), lt)
		return loki.val_uint(u64(x)) if t.unsigned else loki.val_int(x)
	case .Float:  return loki.val_float(_loki_float(t, p))
	case .Bool:   return loki.val_bool((^bool)(p)^)
	case .String: return loki.vm_string(vm, (^string)(p)^)
	case .Binary: return loki.vm_binary(vm, transmute([]u8)(^string)(p)^)
	case .Type:
		x := (^^Loki_Type)(p)^
		return loki.type_value(vm.prog.types[x.index]) if x != nil else {}
	case .Interface:
		et, ep := _loki_unbox((^Loki_Any)(p))
		return _loki_to_value(b, et, ep) if et != nil else {}
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		if s.buf == nil do return loki.vm_new_slice_type(vm, lt.elem, nil)
		v, ok := known(b, s.buf)
		if !ok {
			e := _loki_type(t.elem)
			if loki.is_packed_slice(lt.elem) && _loki_same_layout(e, lt.elem) {
				v = loki.host_new_array(vm, lt.elem, s.buf.len) // plain numbers have the same layout
				raw, _ := loki.slice_raw_bytes(v)
				mem.copy(raw_data(raw), s.buf.data, len(raw))
				remember(b, t, s.buf, v)
			} else {
				v = loki.host_new_array(vm, lt.elem, 0)
				remember(b, t, s.buf, v) // before its items: they may refer to it
				a := (^loki.Array_Obj)(v.obj)
				items := make([]loki.Value, s.buf.len, runtime.heap_allocator())
				defer delete(items, runtime.heap_allocator())
				for i in 0 ..< s.buf.len do items[i] = _loki_to_value(b, e, _loki_at(s.buf.data, i * e.size))
				loki.host_array_set(vm, a, items)
			}
		}
		v.off = i32(s.lo)
		v.len = i32(s.hi - s.lo)
		return v
	case .Fixed_Array:
		e := _loki_type(t.elem)
		items := make([]loki.Value, t.n, runtime.heap_allocator())
		defer delete(items, runtime.heap_allocator())
		for i in 0 ..< t.n do items[i] = _loki_to_value(b, e, _loki_at(p, i * e.size))
		return loki.host_new_fixed_array(vm, lt, items)
	case .Struct, .Table:
		if t.is_value {
			fields := make([]loki.Value, len(t.fields), runtime.heap_allocator())
			defer delete(fields, runtime.heap_allocator())
			for f, i in t.fields do fields[i] = _loki_to_value(b, _loki_type(f.type), _loki_at(p, int(f.off)))
			return loki.vm_make_struct_values(vm, lt, fields)
		}
		obj := (^rawptr)(p)^
		if obj == nil do return {}
		v, ok := known(b, obj)
		if ok do return v
		v = loki.vm_new_struct_type(vm, lt)
		remember(b, t, obj, v)
		for f, i in t.fields {
			x := _loki_to_value(b, _loki_type(f.type), _loki_at(obj, int(f.off)))
			context.allocator = vm.allocator
			loki.struct_set_index(v, i, x)
		}
		return v
	case .Map:
		m := (^rawptr)(p)^
		if m == nil do return loki.host_new_map(vm, lt)
		v, ok := known(b, m)
		if ok do return v
		v = loki.host_new_map(vm, lt)
		remember(b, t, m, v)
		kt, vt := _loki_type(t.key), _loki_type(t.elem)
		cur := 0
		for {
			k, x := t.ops.next(m, &cur)
			if k == nil do break
			loki.map_set(vm, v, _loki_to_value(b, kt, k), _loki_to_value(b, vt, x))
		}
		return v
	case .Func:
		f := (^Loki_Raw_Fn)(p)
		info := _loki_fn_inner(f)
		if info == nil do return {}
		// Hosts can only hold on to it and give it back.
		key := new(Loki_Raw_Fn)
		key^ = f^
		v := loki.host_new_func(vm, vm.prog.funcs[info.index])
		b.ins[v.obj] = key
		return v
	}
	return {}
}

// The object behind `s` may have been changed: copies it back.
_loki_update :: proc(b: ^Loki_Bridge, s: Loki_Sent) {
	#partial switch s.t.kind {
	case .Slice:
		e := _loki_type(s.t.elem)
		a := (^loki.Array_Obj)(s.obj)
		n := loki.host_array_len(a)
		buf := (^runtime.Raw_Dynamic_Array)(s.p)
		if n > buf.len {
			data := _loki_new(n * e.size)
			mem.copy(data, buf.data, buf.len * e.size)
			buf^ = {data, n, n, context.allocator}
		}
		buf.len = n
		v := loki.val_obj(.Slice, s.obj)
		v.len = i32(n)
		_loki_items_from(b, e, v, buf.data)
	case .Map:
		s.t.ops.clear(s.p)
		_loki_map_from(b, s.t, loki.val_obj(.Map, s.obj), s.p)
	case:
		v := loki.val_obj(.Struct, s.obj)
		for f, i in s.t.fields {
			x := _loki_member(b, v, i)
			_loki_from_value(b, _loki_type(f.type), x, _loki_at(s.p, int(f.off)))
			loki.vm_release(b.vm, x)
		}
	}
}

_loki_items_from :: proc(b: ^Loki_Bridge, e: ^Loki_Type, v: loki.Value, data: rawptr) {
	n := loki.slice_len(v)
	if raw, ok := loki.slice_raw_bytes(v); ok && _loki_same_layout(e, (^loki.Array_Obj)(v.obj).elem) {
		mem.copy(data, raw_data(raw), len(raw))
		return
	}
	for i in 0 ..< n {
		x := _loki_item(b, v, i)
		_loki_from_value(b, e, x, _loki_at(data, i * e.size))
		loki.vm_release(b.vm, x)
	}
}

_loki_map_from :: proc(b: ^Loki_Bridge, t: ^Loki_Type, v: loki.Value, m: rawptr) {
	kt, vt := _loki_type(t.key), _loki_type(t.elem)
	cur := 0
	for k, x in loki.map_iterate(v, &cur) {
		kp, vp := _loki_new(kt.size), _loki_new(vt.size)
		_loki_from_value(b, kt, k, kp)
		_loki_from_value(b, vt, x, vp)
		t.ops.put(m, kp, vp)
	}
}

// Stores a (borrowed) Value at `p` as a `t`.
_loki_from_value :: proc(b: ^Loki_Bridge, t: ^Loki_Type, v: loki.Value, p: rawptr) {
	switch t.kind {
	case .Void, .Null, .Queue:
	case .Result:
		r := t.fields // val, err, is_err
		if loki.is_error(v) {
			slot := (^^Loki_Error)(_loki_at(p, int(r[1].off)))
			e := v
			for i := 0; i < 64 && loki.is_error(e); i += 1 {
				err := new(Loki_Error)
				err.f_kind = i64(loki.error_kind(e))
				err.f_message = strings.clone(loki.error_message(e))
				slot^ = err
				slot = &err.f_instigator
				e = loki.error_instigator(e)
			}
			(^bool)(_loki_at(p, int(r[2].off)))^ = true
			return
		}
		(^bool)(_loki_at(p, int(r[2].off)))^ = false
		if r[0].type != 0 do _loki_from_value(b, _loki_type(r[0].type), v, _loki_at(p, int(r[0].off)))
	case .Int, .Enum, .Rune: _loki_int_set(t, p, loki.as_int(v))
	case .Float:
		f := loki.as_float(v)
		if t.size == 4 do (^f32)(p)^ = f32(f)
		else do (^f64)(p)^ = f
	case .Bool: (^bool)(p)^ = loki.as_bool(v)
	case .String, .Binary: (^string)(p)^ = strings.clone(string(loki.as_bytes(v))) if v.kind == .Bin else strings.clone(loki.as_string(v))
	case .Type:
		lt := loki.as_type(v)
		(^^Loki_Type)(p)^ = _loki_type(lt.index) if lt != nil else nil
	case .Interface:
		a := (^Loki_Any)(p)
		lt := loki.type_of_value(b.vm.prog, v)
		if v.kind == .Func {
			if q, ok := b.ins[v.obj]; ok {
				a^ = {_loki_fn_info((^Loki_Raw_Fn)(q).call).type_, q}
				return
			}
		}
		if lt == nil {
			a^ = {}
			return
		}
		et := _loki_type(lt.index)
		a^ = {}
		if _loki_is_direct(et) {
			_loki_from_value(b, et, v, &a.ptr)
			if a.ptr != nil do a.tid = et.index
		} else {
			q := _loki_new(et.size)
			_loki_from_value(b, et, v, q)
			a^ = {et.index, q}
		}
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		if v.kind != .Slice || v.obj == nil {
			s^ = {}
			return
		}
		old, ok := b.ins[v.obj]
		if !ok {
			e := _loki_type(t.elem)
			n := loki.host_array_len((^loki.Array_Obj)(v.obj))
			buf := new(runtime.Raw_Dynamic_Array)
			buf^ = {_loki_new(n * e.size), n, n, context.allocator}
			b.ins[v.obj] = buf
			all := v
			all.off, all.len = 0, i32(n)
			_loki_items_from(b, e, all, buf.data)
			old = buf
		}
		s^ = {(^runtime.Raw_Dynamic_Array)(old), int(v.off), int(v.off + v.len)}
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n {
			x := _loki_fixed_item(b, v, i)
			_loki_from_value(b, e, x, _loki_at(p, i * e.size))
			loki.vm_release(b.vm, x)
		}
	case .Struct, .Table:
		p := p
		if !t.is_value {
			if v.kind != .Struct {
				(^rawptr)(p)^ = nil
				return
			}
			if old, ok := b.ins[v.obj]; ok {
				(^rawptr)(p)^ = old
				return
			}
			obj := _loki_new(t.obj_size)
			b.ins[v.obj] = obj
			(^rawptr)(p)^ = obj
			p = obj
		}
		for f, i in t.fields {
			x := _loki_member(b, v, i)
			_loki_from_value(b, _loki_type(f.type), x, _loki_at(p, int(f.off)))
			loki.vm_release(b.vm, x)
		}
	case .Map:
		if old, ok := b.ins[v.obj]; ok && v.kind == .Map {
			(^rawptr)(p)^ = old
			return
		}
		m := t.ops.make()
		(^rawptr)(p)^ = m
		if v.kind != .Map do return
		b.ins[v.obj] = m
		_loki_map_from(b, t, v, m)
	case .Func:
		f := (^Loki_Raw_Fn)(p)
		f^ = {}
		if v.kind != .Func do return
		if q, ok := b.ins[v.obj]; ok do f^ = (^Loki_Raw_Fn)(q)^
	}
}
