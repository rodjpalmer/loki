package loki

import "core:strings"
import "core:fmt"

// ---------------------------------------------------------------------------
// Static types (owned by a Program's arena)
// ---------------------------------------------------------------------------

Type_Kind :: enum u8 { Void, Null, Int, Float, Bool, String, Slice, Struct, Interface, Enum, Map, Func, Queue, Rune, Binary, Type, Result, Table }

Type :: struct {
	kind:     Type_Kind,
	is_value: bool,            // true for `struct` (value type), false for `class` (reference type)
	name:     string,
	elem:    ^Type,           // slices; map values; results: the T of T!
	key:     ^Type,           // map keys
	params:  []^Type,         // function types
	ret:     ^Type,           // function types
	fields:  [dynamic]Field,  // struct fields, or fields an interface requires
	methods: [dynamic]Method, // struct methods, or methods an interface requires
	index:   int,             // index into Program.types (used by bytecode operands)

	// enums: members in declaration order. Values are plain ints at runtime.
	enum_names: [dynamic]string,
	enum_vals:  [dynamic]i64,
	enum_strs:  [dynamic]Value, // immortal name strings, for print/string()
}

enum_value :: proc(t: ^Type, name: string) -> (i64, bool) {
	for n, i in t.enum_names {
		if n == name do return t.enum_vals[i], true
	}
	return 0, false
}

Field_Tag :: struct {
	name:  string,
	value: string,
}

Field :: struct {
	name: string,
	type: ^Type,
	tags: []Field_Tag,
}

field_tag :: proc(f: Field, name: string) -> (string, bool) {
	for t in f.tags {
		if t.name == name do return t.value, true
	}
	return "", false
}

Method :: struct {
	name:     string,
	func:     ^Func, // nil for interface requirements
	params:   []^Type,
	defaults: []^Node,
	ret:      ^Type,
}

// Types whose values are references (and may be null).
is_ref_type :: #force_inline proc(t: ^Type) -> bool {
	return (t.kind == .Struct && !t.is_value) || t.kind == .Interface || t.kind == .Null || t.kind == .Func || t.kind == .Queue || t.kind == .Type || t.kind == .Table
}

is_value_struct :: #force_inline proc(t: ^Type) -> bool {
	return t != nil && t.kind == .Struct && t.is_value
}

// ---------------------------------------------------------------------------
// Runtime values
// ---------------------------------------------------------------------------
//
// Everything that is not an int, float or bool is a reference to a refcounted
// heap object. Copying a value copies the reference and bumps the count; the
// object is freed the moment its last reference goes away. Reference cycles
// are reclaimed by the cycle collector at the bottom of this file.
//
//   string  -> immutable bytes; the value is a view (obj, off, len)
//   binary  -> immutable bytes, any values; shares the string's object, so the
//              two convert without copying
//   T[]     -> array object;    the value is a view (obj, off, len)
//   struct  -> struct object, shared by assignment (use clone() to copy)
//   map     -> map object, shared by assignment (never null)
//   fn(..)  -> function object: a function plus an optional bound receiver
//              and captured values (null when unset)
//   Type    -> points at a type of the program; not refcounted (reflect.odin)
//   null    -> kind .Nil
//   T!      -> the T's own value, or kind .Err holding an Error struct. Only
//              function results are ever one: the compiler makes the caller
//              take it apart at once, so no variable, field or message has it.

Value_Kind :: enum u8 { Nil, Int, Float, Bool, Str, Slice, Struct, Map, Func, Queue, Bin, Type, Err }

Value :: struct {
	kind: Value_Kind,
	off:  i32, // view offset (Str, Bin, Slice)
	len:  i32, // view length (Str, Bin, Slice)
	using u: struct #raw_union {
		i:   i64,
		f:   f64,
		b:   bool,
		obj: ^Obj,
		type: ^Type,
	},
}

Obj_Kind :: enum u8 { Str, Array, Struct, Map, Func, Queue }

// Colours for the synchronous cycle collector (Bacon & Rajan, 2001).
Color :: enum u8 {
	Black,  // in use or free
	Gray,   // possible member of a cycle
	White,  // member of a garbage cycle
	Purple, // possible root of a cycle
}

// rc < 0 means immortal (string constants owned by a Program).
Obj :: struct {
	rc:       i32,
	kind:     Obj_Kind,
	color:    Color,
	buffered: bool, // in the collector's root buffer
}

Str_Obj :: struct {
	using hdr: Obj,
	data: []u8,
}

Array_Obj :: struct {
	using hdr: Obj,
	elem:  ^Type,
	items: [dynamic]Value,
}

Struct_Obj :: struct {
	using hdr: Obj,
	type:   ^Type,
	fields: []Value,
}

// A function value. vals[0] is the bound receiver (null if none) and
// vals[1:] are captured values, so refcounting and the cycle collector see
// them like any other container. Plain function references are immortal
// objects owned by the program (one per function, no allocation).
Func_Obj :: struct {
	using hdr: Obj,
	func: ^Func,
	vals: []Value,
}

func_bound :: #force_inline proc(fo: ^Func_Obj) -> (Value, bool) {
	if len(fo.vals) > 0 && fo.vals[0].kind != .Nil do return fo.vals[0], true
	return {}, false
}

val_int   :: #force_inline proc(i: i64) -> (v: Value) { v.kind = .Int; v.i = i; return }
val_float :: #force_inline proc(f: f64) -> (v: Value) { v.kind = .Float; v.f = f; return }
val_bool  :: #force_inline proc(b: bool) -> (v: Value) { v.kind = .Bool; v.b = b; return }

val_obj :: #force_inline proc(kind: Value_Kind, o: ^Obj) -> (v: Value) {
	v.kind = kind
	v.obj = o
	return
}

is_ref :: #force_inline proc(k: Value_Kind) -> bool {
	return k == .Str || k == .Bin || k == .Slice || k == .Struct || k == .Map || k == .Func || k == .Queue || k == .Err
}

// Live (non-null, non-immortal) object behind a value, or nil.
@(private)
counted_obj :: #force_inline proc(v: Value) -> ^Obj {
	if is_ref(v.kind) && v.obj != nil && v.obj.rc >= 0 do return v.obj
	return nil
}

retain :: #force_inline proc(v: Value) {
	if o := counted_obj(v); o != nil {
		o.rc += 1
		o.color = .Black
	}
}

release :: #force_inline proc(v: Value) {
	if o := counted_obj(v); o != nil && o.rc > 0 do obj_dec(o)
}

// True for inline types that never hold a heap reference (no retain/release needed).
is_prim_val :: #force_inline proc(t: ^Type) -> bool {
	if t == nil do return false
	#partial switch t.kind {
	case .Int, .Float, .Bool, .Enum, .Rune, .Type: return true
	}
	return false
}

@(private)
obj_dec :: proc(o: ^Obj) {
	o.rc -= 1
	if o.rc == 0 {
		obj_release_children(o)
		o.color = .Black
		// If the collector holds a pointer to it, it frees it later.
		if !o.buffered do obj_dealloc(o)
	} else if o.kind != .Str && !(o.kind == .Array && is_prim_val((^Array_Obj)(o).elem)) {
		possible_root(o)
	}
}

@(private)
obj_children :: #force_inline proc(o: ^Obj) -> []Value {
	switch o.kind {
	case .Array:  return (^Array_Obj)(o).items[:]
	case .Struct: return (^Struct_Obj)(o).fields
	case .Map:    return (^Map_Obj)(o).kv[:]
	case .Func:   return (^Func_Obj)(o).vals
	case .Str, .Queue: return nil
	}
	return nil
}

@(private)
obj_release_children :: proc(o: ^Obj) {
	for v in obj_children(o) do release(v)
}

// Frees an object's memory without touching its children.
// Uses context.allocator, which the VM sets to its own allocator.
@(private)
obj_dealloc :: proc(o: ^Obj) {
	switch o.kind {
	case .Str:
		s := (^Str_Obj)(o)
		delete(s.data)
		free(s)
	case .Array:
		a := (^Array_Obj)(o)
		delete(a.items)
		free(a)
	case .Struct:
		so := (^Struct_Obj)(o)
		delete(so.fields)
		free(so)
	case .Map:
		m := (^Map_Obj)(o)
		delete(m.kv)
		delete(m.hashes)
		delete(m.index)
		free(m)
	case .Func:
		fo := (^Func_Obj)(o)
		delete(fo.vals)
		free(fo)
	case .Queue:
		q := (^Queue_Obj)(o)
		channel_unref(q.ch, q.side)
		free(q)
	}
}

// Owned function value: f with a bound receiver and/or captures (taken over).
new_func_value :: proc(f: ^Func, bound: Value, captures: []Value) -> Value {
	fo := new(Func_Obj)
	fo.rc = 1
	fo.kind = .Func
	fo.func = f
	fo.vals = make([]Value, 1 + len(captures))
	fo.vals[0] = bound
	copy(fo.vals[1:], captures)
	return val_obj(.Func, &fo.hdr)
}

// ---------------------------------------------------------------------------
// Cycle collector
// ---------------------------------------------------------------------------
//
// Refcounting frees everything except cycles (a parent that points at a child
// that points back at it). Whenever a count drops but doesn't reach zero, the
// object might now be the only way into a garbage cycle, so it's remembered
// as a possible root. gc_collect then does trial deletion: subtract every
// reference that comes from inside the candidate subgraph; whatever ends up at
// zero is only kept alive by itself and is freed.

Collector :: struct {
	roots:     [dynamic]^Obj,
	threshold: int, // collect automatically after a call once roots exceed this
	freed:     int, // total objects freed by cycle collection
}

// The collector of the VM that is currently running (set by every API entry).
@(thread_local) current_gc: ^Collector

@(private)
possible_root :: proc(o: ^Obj) {
	if o.color == .Purple do return
	o.color = .Purple
	if o.buffered || current_gc == nil do return
	o.buffered = true
	append(&current_gc.roots, o)
}

gc_collect :: proc(gc: ^Collector) -> int {
	// Mark: trial-delete internal references below each root.
	j := 0
	for o in gc.roots {
		if o.color == .Purple && o.rc > 0 {
			gc_mark_gray(o)
			gc.roots[j] = o
			j += 1
		} else {
			o.buffered = false
			if o.color == .Black && o.rc == 0 do obj_dealloc(o)
		}
	}
	resize(&gc.roots, j)

	// Scan: anything still referenced from outside is restored.
	for o in gc.roots do gc_scan(o)

	// Collect whatever stayed white.
	white := make([dynamic]^Obj, 0, 64, context.temp_allocator)
	for o in gc.roots {
		o.buffered = false
		gc_collect_white(o, &white)
	}
	clear(&gc.roots)
	// White objects only point at other white objects or at live objects whose
	// counts already exclude these edges, so free them without releasing children.
	for o in white do obj_dealloc(o)
	gc.freed += len(white)
	return len(white)
}

@(private)
gc_mark_gray :: proc(o: ^Obj) {
	if o.color == .Gray do return
	o.color = .Gray
	for v in obj_children(o) {
		if c := counted_obj(v); c != nil {
			c.rc -= 1
			gc_mark_gray(c)
		}
	}
}

@(private)
gc_scan :: proc(o: ^Obj) {
	if o.color != .Gray do return
	if o.rc > 0 {
		gc_scan_black(o)
		return
	}
	o.color = .White
	for v in obj_children(o) {
		if c := counted_obj(v); c != nil do gc_scan(c)
	}
}

@(private)
gc_scan_black :: proc(o: ^Obj) {
	o.color = .Black
	for v in obj_children(o) {
		if c := counted_obj(v); c != nil {
			c.rc += 1
			if c.color != .Black do gc_scan_black(c)
		}
	}
}

@(private)
gc_collect_white :: proc(o: ^Obj, out: ^[dynamic]^Obj) {
	if o.color != .White || o.buffered do return
	o.color = .Black
	for v in obj_children(o) {
		if c := counted_obj(v); c != nil do gc_collect_white(c, out)
	}
	append(out, o)
}

// --- strings -----------------------------------------------------------------

make_string :: proc(s: string) -> (v: Value) {
	v.kind = .Str
	if len(s) == 0 do return
	so := new(Str_Obj)
	so.rc = 1
	so.kind = .Str
	so.data = make([]u8, len(s))
	copy(so.data, s)
	v.obj = &so.hdr
	v.len = i32(len(s))
	return
}

// A binary holding a copy of `data`.
make_binary :: proc(data: []u8) -> Value {
	v := make_string(string(data))
	v.kind = .Bin
	return v
}

// Immortal string owned by a program arena (string constants).
make_const_string :: proc(s: string) -> (v: Value) {
	v.kind = .Str
	if len(s) == 0 do return
	so := new(Str_Obj)
	so.rc = -1
	so.kind = .Str
	so.data = transmute([]u8)s
	v.obj = &so.hdr
	v.len = i32(len(s))
	return
}

// Borrowed view of a string or binary value's bytes. Valid while the value is alive.
str_view :: #force_inline proc(v: Value) -> string {
	if v.obj == nil do return ""
	so := (^Str_Obj)(v.obj)
	return string(so.data[v.off:v.off + v.len])
}

// Two strings or two binaries.
concat :: proc(x, y: Value) -> Value {
	a, b := str_view(x), str_view(y)
	if len(b) == 0 { retain(x); return x }
	if len(a) == 0 { retain(y); return y }
	so := new(Str_Obj)
	so.rc = 1
	so.kind = .Str
	so.data = make([]u8, len(a) + len(b))
	copy(so.data, a)
	copy(so.data[len(a):], b)
	v := val_obj(x.kind, &so.hdr)
	v.len = i32(len(so.data))
	return v
}

// --- arrays / slices -----------------------------------------------------------

new_array :: proc(elem: ^Type, n: int) -> Value {
	a := new(Array_Obj)
	a.rc = 1
	a.kind = .Array
	a.elem = elem
	a.items = make([dynamic]Value, n, max(n, 4))
	for i in 0 ..< n do a.items[i] = zero_value(elem)
	v := val_obj(.Slice, &a.hdr)
	v.len = i32(n)
	return v
}

slice_items :: #force_inline proc(v: Value) -> []Value {
	if v.obj == nil do return nil
	a := (^Array_Obj)(v.obj)
	return a.items[v.off:v.off + v.len]
}

// The slice operations below take an owned slice header, update it, and
// leave the updated (still owned) header in `s`. The compiler stores it back
// into the variable, field or element the slice came from, so while one runs
// the backing array has two known references: that location and `s` itself.
// A count of two or less therefore means no other slice can see the array.
@(private)
slice_exclusive :: #force_inline proc(a: ^Array_Obj) -> bool { return a.rc <= 2 }

// Make sure `s` is the tail of its backing array so it can grow in place;
// otherwise copy its elements into a fresh backing array first. This keeps a
// push from overwriting elements that another, longer view can see.
@(private)
slice_own_tail :: proc(s: ^Value, elem: ^Type) -> ^Array_Obj {
	if s.obj == nil {
		s^ = new_array(elem, 0)
		return (^Array_Obj)(s.obj)
	}
	a := (^Array_Obj)(s.obj)
	if int(s.off) + int(s.len) == len(a.items) do return a

	nv := new_array(elem, 0)
	na := (^Array_Obj)(nv.obj)
	for item in a.items[s.off:s.off + s.len] {
		retain(item)
		append(&na.items, item)
	}
	nv.len = s.len
	old := s^
	s^ = nv
	release(old)
	return na
}

// Takes ownership of `v`.
slice_push :: proc(s: ^Value, v: Value, elem: ^Type) {
	a := slice_own_tail(s, elem)
	append(&a.items, v)
	s.len += 1
}

// Returns an owned element. Caller checks len > 0.
slice_pop :: proc(s: ^Value) -> Value {
	a := (^Array_Obj)(s.obj)
	last := int(s.off) + int(s.len) - 1
	v := a.items[last]
	if last == len(a.items) - 1 && slice_exclusive(a) {
		pop(&a.items) // nobody else can see it: ownership moves to the result
	} else {
		retain(v)
	}
	s.len -= 1
	return v
}

slice_clear :: proc(s: ^Value) {
	if s.obj == nil do return
	a := (^Array_Obj)(s.obj)
	if slice_exclusive(a) && int(s.off) + int(s.len) == len(a.items) {
		for item in a.items[s.off:] do release(item)
		resize(&a.items, int(s.off))
	}
	s.len = 0
}

slice_remove :: proc(s: ^Value, idx: int, elem: ^Type) {
	a := slice_own_tail(s, elem)
	i := int(s.off) + idx
	release(a.items[i])
	ordered_remove(&a.items, i)
	s.len -= 1
}

// --- structs --------------------------------------------------------------------

new_struct :: proc(t: ^Type) -> ^Struct_Obj {
	so := new(Struct_Obj)
	so.rc = 1
	so.kind = .Struct
	so.type = t
	so.fields = make([]Value, len(t.fields))
	return so
}

// Shallow copy: a new struct or array whose fields/elements reference the same
// objects. Strings are immutable, so they are returned as they are. Owned result.
clone_value :: proc(v: Value) -> Value {
	#partial switch v.kind {
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		ns := new_struct(so.type)
		for f, i in so.fields {
			retain(f)
			ns.fields[i] = f
		}
		return val_obj(.Struct, &ns.hdr)
	case .Slice:
		if v.obj == nil do return v
		a := (^Array_Obj)(v.obj)
		nv := new_array(a.elem, 0)
		na := (^Array_Obj)(nv.obj)
		for item in slice_items(v) {
			retain(item)
			append(&na.items, item)
		}
		nv.len = v.len
		return nv
	case .Map:
		return map_clone((^Map_Obj)(v.obj))
	}
	retain(v)
	return v
}

// Ints are 0, strings and slices are empty, maps are new and empty,
// value structs are zero-initialized instances, classes and interfaces are null.
zero_value :: proc(t: ^Type) -> (v: Value) {
	#partial switch t.kind {
	case .Map:    v = new_map(t)
	case .Int, .Enum, .Rune: v.kind = .Int
	case .Float:  v.kind = .Float
	case .Bool:   v.kind = .Bool
	case .String: v.kind = .Str
	case .Binary: v.kind = .Bin
	case .Slice:  v.kind = .Slice
	case .Struct:
		if t.is_value {
			so := new_struct(t)
			for f, i in t.fields do so.fields[i] = zero_value(f.type)
			v = val_obj(.Struct, &so.hdr)
		}
	}
	return
}

// Structural value equality (for value structs, maps, and boxed values).
val_equal :: proc(a, b: Value) -> bool {
	if a.kind != b.kind do return false
	switch a.kind {
	case .Nil:       return true
	case .Int:       return a.i == b.i
	case .Float:     return a.f == b.f
	case .Bool:      return a.b == b.b
	case .Str, .Bin: return str_view(a) == str_view(b)
	case .Type:      return a.type == b.type
	case .Struct:
		if a.obj == b.obj do return true
		sa := (^Struct_Obj)(a.obj)
		sb := (^Struct_Obj)(b.obj)
		if sa.type != sb.type || !sa.type.is_value do return false
		for i in 0 ..< len(sa.fields) {
			if !val_equal(sa.fields[i], sb.fields[i]) do return false
		}
		return true
	case .Slice:
		return a.obj == b.obj && a.off == b.off && a.len == b.len
	case .Map, .Func, .Queue, .Err:
		return a.obj == b.obj
	}
	return false
}

// --- formatting ------------------------------------------------------------------

format_value :: proc(b: ^strings.Builder, v: Value, quote_strings := false, depth := 0) {
	if depth > 6 {
		strings.write_string(b, "...")
		return
	}
	switch v.kind {
	case .Nil:   strings.write_string(b, "null")
	case .Int:   fmt.sbprintf(b, "%d", v.i)
	case .Bool:  strings.write_string(b, "true" if v.b else "false")
	case .Float: format_float(b, v.f)
	case .Str:
		if quote_strings do strings.write_byte(b, '"')
		strings.write_string(b, str_view(v))
		if quote_strings do strings.write_byte(b, '"')
	case .Bin:
		data := transmute([]u8)str_view(v)
		fmt.sbprintf(b, "<binary %d:", len(data))
		for x in data[:min(len(data), 16)] do fmt.sbprintf(b, " %02x", x)
		strings.write_string(b, " ...>" if len(data) > 16 else ">")
	case .Slice:
		strings.write_byte(b, '[')
		for item, i in slice_items(v) {
			if i > 0 do strings.write_string(b, ", ")
			format_value(b, item, true, depth + 1)
		}
		strings.write_byte(b, ']')
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		strings.write_string(b, so.type.name)
		strings.write_byte(b, '{')
		for f, i in so.fields {
			if i > 0 do strings.write_string(b, ", ")
			fmt.sbprintf(b, ".%s = ", so.type.fields[i].name)
			format_value(b, f, true, depth + 1)
		}
		strings.write_byte(b, '}')
	case .Map:
		m := (^Map_Obj)(v.obj)
		strings.write_byte(b, '{')
		first := true
		for e in 0 ..< len(m.hashes) {
			if m.kv[2 * e].kind == .Nil do continue
			if !first do strings.write_string(b, ", ")
			first = false
			format_value(b, m.kv[2 * e], true, depth + 1)
			strings.write_string(b, ": ")
			format_value(b, m.kv[2 * e + 1], true, depth + 1)
		}
		strings.write_byte(b, '}')
	case .Func:
		fo := (^Func_Obj)(v.obj)
		fmt.sbprintf(b, "<fn %s>", fo.func.name)
	case .Queue:
		strings.write_string(b, "<MessageQueue>")
	case .Type:
		strings.write_string(b, type_name(v.type))
	case .Err:
		fmt.sbprintf(b, "error: %s", error_message(v))
	}
}

// Prints floats the way people expect: 1.0, 0.25, 3.14159
format_float :: proc(b: ^strings.Builder, f: f64) {
	s := fmt.tprintf("%.6f", f)
	if strings.contains_rune(s, 'e') || strings.contains(s, "Inf") || strings.contains(s, "NaN") {
		strings.write_string(b, s)
		return
	}
	end := len(s)
	for end > 0 && s[end-1] == '0' do end -= 1
	if end > 0 && s[end-1] == '.' do end += 1 // keep one zero: "1.0"
	strings.write_string(b, s[:end])
}

value_to_string :: proc(v: Value) -> Value {
	b := strings.builder_make(context.temp_allocator)
	format_value(&b, v)
	return make_string(strings.to_string(b))
}

// --- dynamic type checks (interfaces) ------------------------------------------------

// Does the runtime value `v` have static type `t`, or satisfy interface `t`?
dyn_is :: proc(v: Value, t: ^Type) -> bool {
	#partial switch t.kind {
	case .Int, .Enum, .Rune: return v.kind == .Int
	case .Float:  return v.kind == .Float
	case .Bool:   return v.kind == .Bool
	case .String: return v.kind == .Str
	case .Binary: return v.kind == .Bin
	case .Slice:
		if v.kind != .Slice do return false
		if v.obj == nil do return true
		return type_sig_equal((^Array_Obj)(v.obj).elem, t.elem)
	case .Struct:
		return v.kind == .Struct && (^Struct_Obj)(v.obj).type == t
	case .Table:
		return v.kind == .Struct && (^Struct_Obj)(v.obj).type == t.key
	case .Func:
		return v.kind == .Func
	case .Queue:
		return v.kind == .Queue
	case .Type:
		return v.kind == .Type
	case .Map:
		if v.kind != .Map do return false
		m := (^Map_Obj)(v.obj)
		return type_sig_equal(m.key_type, t.key) && type_sig_equal(m.val_type, t.elem)
	case .Interface:
		if v.kind == .Nil do return false
		if v.kind == .Struct do return satisfies((^Struct_Obj)(v.obj).type, t)
		return satisfies(nil, t, v)
	}
	return false
}

// Structural (duck typed) interface check.
//  - a struct satisfies an interface if it has every required field (same
//    name and type) and every required method (same name and signature)
//  - strings, binaries and slices satisfy a required `int len;` field
//  - anything satisfies an empty interface
// `rv` is used when `t` is nil (primitive / string / slice runtime values).
satisfies :: proc(t: ^Type, iface: ^Type, rv: Value = {}) -> bool {
	t := t
	kind: Type_Kind
	if t != nil {
		if t.kind == .Table do t = t.key
		kind = t.kind
	} else {
		#partial switch rv.kind {
		case .Int:   kind = .Int
		case .Float: kind = .Float
		case .Bool:  kind = .Bool
		case .Str:   kind = .String
		case .Bin:   kind = .Binary
		case .Slice: kind = .Slice
		case .Map:   kind = .Map
		case .Func:  kind = .Func
		case .Queue: kind = .Queue
		case .Type:  kind = .Type
		case:        return false
		}
	}
	if kind == .Void || kind == .Null do return false

	for f in iface.fields {
		ok := false
		if kind == .Struct || kind == .Interface {
			for g in t.fields {
				if g.name == f.name && type_sig_equal(g.type, f.type) {
					ok = true
					break
				}
			}
		} else if (kind == .String || kind == .Binary || kind == .Slice || kind == .Map) && f.name == "len" && f.type.kind == .Int {
			ok = true
		}
		if !ok do return false
	}
	for m in iface.methods {
		if kind != .Struct && kind != .Interface do return false
		ok := false
		for n in t.methods {
			if n.name == m.name && method_sig_equal(n, m) {
				ok = true
				break
			}
		}
		// A function-typed field can stand in for a method (code reuse
		// without wrapper methods). See fn_field_mode.
		if !ok && kind == .Struct {
			for f in t.fields {
				if f.name == m.name && fn_field_mode(t, f.type, m.params, m.ret) != .No {
					ok = true
					break
				}
			}
		}
		if !ok do return false
	}
	return true
}

Fn_Field_Mode :: enum u8 { No, Plain, Self }

// How a function stored in a field of struct `owner` can be called with
// `params` and give `ret`:
//   Plain: the function takes exactly those parameters
//   Self:  it takes the struct first, then those parameters, so calling
//          obj.field(args) passes obj automatically
fn_field_mode :: proc(owner: ^Type, ft: ^Type, params: []^Type, ret: ^Type) -> Fn_Field_Mode {
	if ft.kind != .Func || !type_sig_equal(ft.ret, ret) do return .No
	same :: proc(a, b: []^Type) -> bool {
		if len(a) != len(b) do return false
		for p, i in a {
			if !type_sig_equal(p, b[i]) do return false
		}
		return true
	}
	if same(ft.params, params) do return .Plain
	if len(ft.params) == len(params) + 1 && same(ft.params[1:], params) {
		if type_sig_equal(ft.params[0], owner) do return .Self
	}
	return .No
}

func_type_name :: proc(params: []^Type, ret: ^Type, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "fn(")
	for p, i in params {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, type_name(p))
	}
	strings.write_byte(&b, ')')
	if ret != nil && ret.kind != .Void {
		strings.write_string(&b, " -> ")
		strings.write_string(&b, type_name(ret))
	}
	return strings.to_string(b)
}

method_sig_equal :: proc(a, b: Method) -> bool {
	if len(a.params) != len(b.params) do return false
	if !type_sig_equal(a.ret, b.ret) do return false
	for p, i in a.params {
		if !type_sig_equal(p, b.params[i]) do return false
	}
	return true
}

// Structural equality by name; works across programs (hot reload).
type_sig_equal :: proc(a, b: ^Type) -> bool {
	if a == b do return true
	if a == nil || b == nil do return false
	if a.kind != b.kind do return false
	#partial switch a.kind {
	case .Slice, .Result: return type_sig_equal(a.elem, b.elem)
	case .Map, .Table: return type_sig_equal(a.key, b.key) && type_sig_equal(a.elem, b.elem)
	case .Func:
		if len(a.params) != len(b.params) || !type_sig_equal(a.ret, b.ret) do return false
		for p, i in a.params {
			if !type_sig_equal(p, b.params[i]) do return false
		}
		return true
	case .Struct: return a.name == b.name && a.is_value == b.is_value
	case .Interface, .Enum: return a.name == b.name
	}
	return true
}

type_name :: proc(t: ^Type) -> string {
	if t == nil do return "?"
	if t.kind == .Slice do return fmt.tprintf("%s[]", type_name(t.elem))
	if t.kind == .Result do return fmt.tprintf("%s!", type_name(t.elem))
	if t.kind == .Map do return fmt.tprintf("map[%s]%s", type_name(t.key), type_name(t.elem))
	if t.kind == .Table do return fmt.tprintf("%s<%s>", type_name(t.key), type_name(t.elem))
	if t.kind == .Func do return func_type_name(t.params, t.ret, context.temp_allocator)
	return t.name
}
