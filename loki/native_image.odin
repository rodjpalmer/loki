// The program inside an executable made by loki-c -native: a Program as bytes.
//
// One procedure, image_walk, both writes and reads, by following the types'
// run-time information. Fields tagged `image:"-"` are left out: bytecode, line
// tables, syntax trees and what belongs to a running process. Every object that
// is pointed at is stored once, in the order it is first met. Host functions
// are stored by name and looked up again when the program is loaded.
//
// loki-c and the runner in front of the image must have the same types. A
// fingerprint of them comes first, so that a runner of another version is
// refused instead of misunderstanding the rest.
package loki

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:reflect"
import "core:strings"

@(private)
Image :: struct {
	reading: bool,
	bytes:   [dynamic]u8, // written so far, or everything there is to read
	at:      int,         // reading
	bad:     bool,
	ids:     map[rawptr]int, // writing: 1 is the first object
	objects: [dynamic]any,   // all so far; those from `done` on still have to be walked
	done:    int,
}

@(private)
image_u64 :: proc(im: ^Image, v: ^u64) {
	if !im.reading {
		x := v^
		for x >= 0x80 {
			append(&im.bytes, u8(x) | 0x80)
			x >>= 7
		}
		append(&im.bytes, u8(x))
		return
	}
	x: u64
	for shift := uint(0); shift < 64; shift += 7 {
		if im.at >= len(im.bytes) {
			im.bad = true
			break
		}
		b := im.bytes[im.at]
		im.at += 1
		x |= u64(b & 0x7F) << shift
		if b < 0x80 do break
	}
	v^ = x
}

// A length. One that can't be true makes the image bad, and is 0.
@(private)
image_len :: proc(im: ^Image, n: ^int) {
	x := u64(n^)
	image_u64(im, &x)
	if im.reading && x > u64(len(im.bytes)) {
		im.bad = true
		x = 0
	}
	n^ = int(x)
}

@(private)
image_raw :: proc(im: ^Image, p: rawptr, size: int) {
	bytes := ([^]u8)(p)[:size]
	if !im.reading {
		append(&im.bytes, ..bytes)
	} else if im.at + size > len(im.bytes) {
		im.bad = true
	} else {
		copy(bytes, im.bytes[im.at:][:size])
		im.at += size
	}
}

@(private)
image_pointer :: proc(im: ^Image, p: ^rawptr, elem: ^runtime.Type_Info) {
	id: u64
	if !im.reading && p^ != nil {
		known, ok := im.ids[p^]
		if !ok {
			append(&im.objects, any{p^, elem.id})
			known = len(im.objects)
			im.ids[p^] = known
		}
		id = u64(known)
	}
	image_u64(im, &id)
	if !im.reading do return
	switch {
	case id == 0: p^ = nil
	case id <= u64(len(im.objects)):
		o := im.objects[id - 1]
		if o.id != elem.id do im.bad = true
		else do p^ = o.data
	case id == u64(len(im.objects)) + 1:
		p^, _ = mem.alloc(elem.size, elem.align)
		append(&im.objects, any{p^, elem.id})
	case: im.bad = true
	}
}

// A Value in the program: a number, text, a function or a type.
@(private)
image_value :: proc(im: ^Image, v: ^Value) {
	image_raw(im, &v.kind, size_of(v.kind))
	pointer: typeid
	#partial switch v.kind {
	case .Nil: return
	case .Str, .Bin:
		image_raw(im, &v.off, size_of(v.off))
		image_raw(im, &v.len, size_of(v.len))
		pointer = Str_Obj
	case .Func: pointer = Func_Obj
	case .Type: pointer = Type
	case .Int, .UInt, .Float, .Bool, .Packed:
		image_raw(im, &v.off, size_of(v.off))
		image_raw(im, &v.uv, size_of(v.uv))
		return
	case:
		fmt.assertf(im.reading, "native: a constant can't be a %v", v.kind)
		im.bad = true
		return
	}
	image_pointer(im, (^rawptr)(&v.uv), type_info_of(pointer))
}

@(private)
image_skips :: proc(info: ^runtime.Type_Info_Struct, i: int) -> bool {
	return reflect.struct_tag_get(reflect.Struct_Tag(info.tags[i]), "image") == "-"
}

@(private)
image_walk :: proc(im: ^Image, p: rawptr, type: ^runtime.Type_Info) {
	if im.bad do return
	if type.id == Value {
		image_value(im, (^Value)(p))
		return
	}
	at :: proc(p: rawptr, off: int) -> rawptr { return rawptr(uintptr(p) + uintptr(off)) }

	ti := runtime.type_info_base(type)
	#partial switch info in ti.variant {
	case ^runtime.Type_Info_Integer, ^runtime.Type_Info_Enum, ^runtime.Type_Info_Boolean, ^runtime.Type_Info_Rune:
		if ti.size != 8 {
			image_raw(im, p, ti.size)
		} else { // small numbers, and -1
			x := (^i64)(p)
			z := u64(x^) << 1 ~ u64(x^ >> 63)
			image_u64(im, &z)
			if im.reading do x^ = i64(z >> 1) ~ -i64(z & 1)
		}
	case ^runtime.Type_Info_Float, ^runtime.Type_Info_Bit_Set:
		image_raw(im, p, ti.size)
	case ^runtime.Type_Info_String:
		s := (^string)(p)
		n := len(s^)
		image_len(im, &n)
		if im.reading {
			buf := make([]u8, n)
			image_raw(im, raw_data(buf), n)
			s^ = string(buf)
		} else {
			image_raw(im, raw_data(s^), n)
		}
	case ^runtime.Type_Info_Pointer:
		image_pointer(im, (^rawptr)(p), info.elem)
	case ^runtime.Type_Info_Array:
		for i in 0 ..< info.count do image_walk(im, at(p, i * info.elem_size), info.elem)
	case ^runtime.Type_Info_Slice:
		s := (^mem.Raw_Slice)(p)
		image_len(im, &s.len)
		if im.reading && s.len > 0 do s.data, _ = mem.alloc(s.len * info.elem_size, info.elem.align)
		image_items(im, s.data, s.len, info.elem, info.elem_size)
	case ^runtime.Type_Info_Dynamic_Array:
		s := (^runtime.Raw_Dynamic_Array)(p)
		image_len(im, &s.len)
		if im.reading {
			s.allocator = context.allocator
			s.cap = s.len
			if s.len > 0 do s.data, _ = mem.alloc(s.len * info.elem_size, info.elem.align)
		}
		image_items(im, s.data, s.len, info.elem, info.elem_size)
	case ^runtime.Type_Info_Map:
		m := (^runtime.Raw_Map)(p)
		n := int(m.len)
		image_len(im, &n)
		if im.reading {
			m.allocator = context.allocator
			for _ in 0 ..< n {
				k, _ := mem.alloc(info.key.size, info.key.align, context.temp_allocator)
				v, _ := mem.alloc(max(info.value.size, 1), max(info.value.align, 1), context.temp_allocator)
				image_walk(im, k, info.key)
				image_walk(im, v, info.value)
				if im.bad do return
				runtime.__dynamic_map_set_without_hash(m, info.map_info, k, v)
			}
		} else {
			it := 0
			for k, v in reflect.iterate_map(any{p, type.id}, &it) {
				image_walk(im, k.data, info.key)
				image_walk(im, v.data, info.value)
			}
		}
	case ^runtime.Type_Info_Struct:
		assert(.raw_union not_in info.flags)
		for i in 0 ..< int(info.field_count) {
			if !image_skips(info, i) do image_walk(im, at(p, int(info.offsets[i])), info.types[i])
		}
	case:
		fmt.panicf("native: can't store a %v", type.id)
	}
}

@(private)
image_items :: proc(im: ^Image, data: rawptr, n: int, elem: ^runtime.Type_Info, stride: int) {
	if elem.id == u8 {
		image_raw(im, data, n)
		return
	}
	for i in 0 ..< n do image_walk(im, rawptr(uintptr(data) + uintptr(i * stride)), elem)
}

@(private)
image_objects :: proc(im: ^Image) {
	for ; im.done < len(im.objects) && !im.bad; im.done += 1 {
		o := im.objects[im.done]
		image_walk(im, o.data, type_info_of(o.id))
	}
}

// Of the layout of everything in an image, and what machine code relies on.
@(private)
image_fingerprint :: proc() -> u64 {
	seen := make(map[typeid]bool, 64, context.temp_allocator)
	h := u64(14695981039346656037)
	add :: proc(h: ^u64, s: string) { for c in transmute([]u8)s do h^ = (h^ ~ u64(c)) * 1099511628211 }
	walk :: proc(h: ^u64, seen: ^map[typeid]bool, t: ^runtime.Type_Info) {
		if t == nil || seen[t.id] do return
		seen[t.id] = true
		ti := runtime.type_info_base(t)
		add(h, fmt.tprint(t.id, ti.size))
		#partial switch info in ti.variant {
		case ^runtime.Type_Info_Pointer:       walk(h, seen, info.elem)
		case ^runtime.Type_Info_Array:         walk(h, seen, info.elem)
		case ^runtime.Type_Info_Slice:         walk(h, seen, info.elem)
		case ^runtime.Type_Info_Dynamic_Array: walk(h, seen, info.elem)
		case ^runtime.Type_Info_Map:
			walk(h, seen, info.key)
			walk(h, seen, info.value)
		case ^runtime.Type_Info_Enum: for n in info.names do add(h, n)
		case ^runtime.Type_Info_Struct:
			for i in 0 ..< int(info.field_count) {
				add(h, fmt.tprint(info.names[i], info.offsets[i]))
				if !image_skips(info, i) do walk(h, seen, info.types[i])
			}
		}
	}
	for id in ([]typeid{Program, Value, Str_Obj, Array_Obj, Struct_Obj, Pod_Obj, Func_Obj, Map_Obj, Op, Nat_Helper, Nat_Error}) {
		walk(&h, &seen, type_info_of(id))
	}
	// not its other types: they have what differs between systems
	add(&h, fmt.tprint(offset_of(Nat_Ctx, closure), offset_of(Nat_Ctx, helpers), offset_of(Nat_Ctx, null), offset_of(Nat_Ctx, last_sp)))
	return h
}

// --- for loki-c and the runner -------------------------------------------------------------

// Compiles the program that is loaded (with run_init = false and use_jit off)
// to machine code, as an image for vm_load_native. `tests`: to run its test blocks.
vm_native_image :: proc(vm: ^VM, tests := false, allocator := context.allocator) -> (image: []u8, info: Native_Info, err: string) {
	prog := vm.prog
	nat, cerr := nat_compile(prog, tests)
	if cerr != "" do return nil, {}, cerr
	nat.extension = vm_extension(vm)
	prog.nat = nat
	defer prog.nat = {}

	// Files of a collection (std) by its name: where it is on this computer is nobody's business
	for name, dir in vm.collections {
		inside := path_join(dir, "x") // as import makes them
		inside = inside[:len(inside) - 1]
		for f in prog.funcs do if strings.has_prefix(f.file, inside) {
			f.file = fmt.aprintf("%s/%s", name, f.file[len(inside):], allocator = virtual.arena_allocator(&prog.arena))
		}
	}

	im := Image{bytes = make([dynamic]u8, 0, 256 * 1024, allocator)}
	im.ids.allocator = context.temp_allocator
	im.objects.allocator = context.temp_allocator
	print := image_fingerprint()
	image_raw(&im, &print, size_of(print))
	image_walk(&im, &nat.extension, type_info_of(string))
	image_walk(&im, prog, type_info_of(Program))
	image_objects(&im)

	info.text = nat.text
	info.funcs = make([]Native_Func_Info, len(nat.funcs), context.temp_allocator)
	for f, i in nat.funcs do info.funcs[i] = {f.func.name, f.entry, f.size}
	return im.bytes[:], info, ""
}

Native_Info :: struct {
	text:  []u8,
	funcs: []Native_Func_Info,
}
Native_Func_Info :: struct {
	name:         string,
	offset, size: int,
}

// Like vm_load, for an image. The same modules must have been registered.
vm_load_native :: proc(vm: ^VM, image: []u8, run_init := true) -> bool {
	context.allocator = vm.allocator
	enter_vm(vm)
	vm.failed = false
	im := Image{reading = true}
	im.objects.allocator = context.temp_allocator
	raw := transmute(mem.Raw_Slice)image
	im.bytes = transmute([dynamic]u8)runtime.Raw_Dynamic_Array{raw.data, raw.len, raw.len, mem.nil_allocator()}

	print: u64
	image_raw(&im, &print, size_of(print))
	if print != image_fingerprint() {
		set_error(vm, "this program was compiled for another version of the runner: build it again")
		return false
	}
	prog := new(Program)
	if virtual.arena_init_growing(&prog.arena) != .None {
		free(prog)
		set_error(vm, "out of memory")
		return false
	}
	if err := image_load(vm, &im, prog); err != "" {
		set_error(vm, err)
		program_destroy(prog)
		free(prog)
		return false
	}
	vm.globals = make([dynamic]Value, len(prog.globals))
	vm.inited = make([dynamic]bool, len(prog.globals))
	vm.prog = prog
	current_prog = prog
	if !run_init do return true
	if prog.init.nat != nil {
		if !execute(vm, prog.init, 0) do return false
		release(pop_v(vm))
	}
	return true
}

@(private)
image_load :: proc(vm: ^VM, im: ^Image, prog: ^Program) -> string {
	BAD :: "the program in this file is damaged"
	{
		context.allocator = virtual.arena_allocator(&prog.arena)
		image_walk(im, &prog.nat.extension, type_info_of(string))
		if im.bad do return BAD
	}
	if want := strings.clone(prog.nat.extension, context.temp_allocator); want != "" {
		for e, i in vm.ext.list do if e.name == want do ext_activate(vm, i + 1)
		if vm_extension(vm) != want do return fmt.tprintf("this runner has no '%s'", want)
		if ready := vm.ext.list[vm.ext.active - 1].ready; ready != nil {
			if err := ready(vm); err != "" do return err
		}
		vm.ext.ready = true
	}
	context.allocator = virtual.arena_allocator(&prog.arena)
	image_walk(im, prog, type_info_of(Program))
	image_objects(im)
	if im.bad || im.at != len(im.bytes) do return BAD
	prog.refs = 1
	prog.allocator = vm.allocator

	for f in prog.funcs {
		if f.bound_as == "" do continue
		e, ok := vm.natives[f.bound_as]
		if !ok do return fmt.tprintf("this runner has no function '%s'", f.bound_as)
		f.native, f.native_safe, f.native_guard = e.p, e.thread_safe, e.guard
	}
	for q in prog.queries {
		if !q.is_backend do continue
		b, ok := vm.query_backends[q.backend_name]
		if !ok do return fmt.tprintf("this runner can't query a '%s'", q.backend_name)
		q.backend, q.backend_safe = b.p, b.thread_safe
	}
	return "" if nat_install(prog) else "can't make memory executable"
}

// Whether the loaded program is there to run its test blocks.
vm_native_tests :: proc(vm: ^VM) -> bool { return vm.prog != nil && vm.prog.nat.tests }
