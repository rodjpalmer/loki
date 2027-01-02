package loki

import "core:mem"
import "core:strings"
import "core:fmt"

// ---------------------------------------------------------------------------
// Static types (owned by a Program's arena)
// ---------------------------------------------------------------------------

Type_Kind :: enum u8 { Void, Null, Int, Float, Bool, String, Slice, Fixed_Array, Struct, Interface, Enum, Union, Map, Func, Queue, Rune, Binary, Type, Result, Table }

Scalar_Kind :: enum u8 {
	None,
	I8, I16, I32, I64,
	U8, U16, U32, U64,
	F32, F64,
	Bool,
}

Struct_Layout :: enum u8 {
	Ref,    // `class` (reference type): heap Struct_Obj with []Value
	Heap,   // `struct` with ref fields (string, slice, class, ...): CoW Struct_Obj with []Value
	Inline, // Pure-POD `struct` <= 8 bytes: stored 100% inline in Value (zero heap alloc!)
	Pod,    // Pure-POD `struct` > 8 bytes: flat CoW Pod_Obj with []u8
}

Union_Variant :: struct {
	name:    string,
	payload: ^Type,
	line:    int,
}

Type :: struct {
	kind:       Type_Kind,
	is_value:   bool,            // true for `struct` (value type), false for `class` (reference type)
	scalar:     Scalar_Kind,     // width/signedness for Int/Float/Bool
	layout:     Struct_Layout,   // memory layout for .Struct types
	has_float:  bool,            // true if POD struct contains any f32/f64 field (for -0.0/NaN equality)
	byte_size:  int,             // packed C/Odin byte size (0 for non-POD / void)
	byte_align: int,             // natural byte alignment (1, 2, 4, or 8)
	array_len:  int,             // element count for .Fixed_Array (T[N])
	name:       string,
	file:       string,
	line:       int,
	elem:       ^Type,           // slices; map values; results: the T of T!
	key:        ^Type,           // map keys
	params:     []^Type,         // function types
	has_this:   bool,            // function types: the first of params is the receiver
	ret:        ^Type,           // function types
	fields:     [dynamic]Field,  // struct fields, or fields an interface requires
	methods:    [dynamic]Method, // struct methods, or methods an interface requires
	index:      int,             // index into Program.types (used by bytecode operands)
	union_variants: [dynamic]Union_Variant,
	union_owner: ^Type,          // generated payload struct for a union variant
	union_variant: int,

	// generics (monomorphized instantiations & generic methods)
	origin_decl:     ^Struct_Decl,       // template Struct_Decl for instantiated generic struct/class
	origin_iface:    ^Iface_Decl,        // template Iface_Decl for instantiated generic interface
	origin_args:     []^Type,            // concrete type arguments used to instantiate this type
	type_env:        map[string]^Type,   // type-param bindings for this instantiation (e.g. "T" -> int)
	generic_methods: [dynamic]^Func_Decl,// methods with their own <U, ...> type parameters

	// enums: members in declaration order. Values are plain ints at runtime.
	enum_names: [dynamic]string,
	enum_vals:  [dynamic]i64,
	enum_strs:  [dynamic]Value, // immortal name strings, for print/string()
	enum_texts: [dynamic]Value, // and descriptions
}

enum_add :: proc(t: ^Type, name: string, value: i64, has_text: bool, text: string) {
	append(&t.enum_names, name)
	append(&t.enum_vals, value)
	append(&t.enum_strs, make_const_string(name))
	// a copy: a window frees temporary memory with every frame
	append(&t.enum_texts, make_const_string(strings.clone(text if has_text else enum_words(name))))
}

// The description of a member without one: "NeonCity" is "Neon City", "CRTScreen"
// is "CRT Screen" and "leaf_litter" is "leaf litter".
enum_words :: proc(name: string) -> string {
	upper :: proc(c: u8) -> bool { return c >= 'A' && c <= 'Z' }
	b := strings.builder_make(context.temp_allocator)
	for i in 0 ..< len(name) {
		c := name[i]
		if c == '_' {
			if i > 0 && i + 1 < len(name) do strings.write_byte(&b, ' ')
			continue
		}
		if i > 0 && upper(c) && name[i - 1] != '_' {
			if !upper(name[i - 1]) || i + 1 < len(name) && name[i + 1] >= 'a' && name[i + 1] <= 'z' do strings.write_byte(&b, ' ')
		}
		strings.write_byte(&b, c)
	}
	return strings.to_string(b)
}

// Of an enum value: its name or description, immortal; the type and number if it is no member.
enum_text :: proc(t: ^Type, v: i64, description := false) -> Value {
	for ev, i in t.enum_vals {
		if ev == v do return t.enum_texts[i] if description else t.enum_strs[i]
	}
	return make_string(fmt.tprintf("%s(%d)", t.name, v))
}

// An enum or rune in an Any has its type in `off`, where strings have their
// offset; an int has 0 there. Everywhere else `off` is 0 too: the type is
// known then (.Box puts it in, .Cast takes it out).
box_typed :: #force_inline proc(v: Value, t: ^Type) -> Value {
	v := v
	if v.kind == .Int do v.off = i32(t.index) if t.kind == .Enum || t.kind == .Rune else 0
	return v
}

// The enum or rune type of a value in an Any, or nil.
boxed_type :: #force_inline proc(v: Value, prog: ^Program = nil) -> ^Type {
	return packed_type(v, prog) if v.kind == .Int && v.off != 0 else nil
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
	name:     string,
	type:     ^Type,
	tags:     []Field_Tag,
	byte_off: int, // byte offset inside Inline / Pod struct layout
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
	module:   ^Module, // of an interface requirement: where its default values are read
	ret:      ^Type,
}

// Types whose values are references (and may be null).
is_ref_type :: #force_inline proc(t: ^Type) -> bool {
	return (t.kind == .Struct && !t.is_value) || t.kind == .Interface || t.kind == .Null || t.kind == .Func || t.kind == .Queue || t.kind == .Type || t.kind == .Table
}

is_value_struct :: #force_inline proc(t: ^Type) -> bool {
	return t != nil && t.kind == .Struct && t.is_value
}

is_value_agg :: #force_inline proc(t: ^Type) -> bool {
	return t != nil && ((t.kind == .Struct && t.is_value) || t.kind == .Union || t.kind == .Fixed_Array)
}

is_unsigned_scalar :: #force_inline proc(s: Scalar_Kind) -> bool {
	return s == .U8 || s == .U16 || s == .U32 || s == .U64
}

is_narrow_scalar :: #force_inline proc(s: Scalar_Kind) -> bool {
	return s == .I8 || s == .I16 || s == .I32 || s == .U8 || s == .U16 || s == .U32 || s == .F32
}

is_pod_type :: #force_inline proc(t: ^Type) -> bool {
	if t == nil do return false
	#partial switch t.kind {
	case .Int, .Float, .Bool, .Enum, .Rune: return true
	case .Struct:      return t.is_value && (t.layout == .Inline || t.layout == .Pod)
	case .Fixed_Array: return t.layout == .Inline || t.layout == .Pod
	}
	return false
}

// Slices of POD structs/fixed arrays (Color8[], Vertex[], f32[4][]) and narrow/unsigned
// scalars (u8[], u16[], u32[], u64[], i8[], i16[], i32[], f32[]) are stored as
// contiguous raw bytes in Array_Obj.raw (byte_size bytes per element).
is_packed_slice :: #force_inline proc(elem: ^Type) -> bool {
	if elem == nil do return false
	#partial switch elem.kind {
	case .Struct:      return elem.is_value && (elem.layout == .Inline || elem.layout == .Pod)
	case .Fixed_Array: return elem.layout == .Inline || elem.layout == .Pod
	case .Int:         return elem.scalar != .None && elem.scalar != .I64
	case .Float:       return elem.scalar == .F32
	}
	return false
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
//   Ret(..) -> function object: a function plus an optional bound receiver
//              and captured values (null when unset)
//   Type    -> points at a type of the program; not refcounted (reflect.odin)
//   null    -> kind .Nil
//   T!      -> the T's own value, or kind .Err holding an Error struct. Only
//              function results are ever one: the compiler makes the caller
//              take it apart at once, so no variable, field or message has it.

Value_Kind :: enum u8 { Nil, Int, UInt, Float, Bool, Str, Slice, Struct, Packed, Pod, Map, Func, Queue, Bin, Type, Err }

Value :: struct {
	kind: Value_Kind,
	off:  i32, // view offset (Str, Bin, Slice) or Type index (Packed)
	len:  i32, // view length (Str, Bin, Slice)
	using u: struct #raw_union {
		i:    i64,
		uv:   u64,
		f:    f64,
		b:    bool,
		obj:  ^Obj,
		type: ^Type,
	},
}

Obj_Kind :: enum u8 { Str, Array, Struct, Pod, Map, Func, Queue }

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
	raw:   [dynamic]u8, // contiguous packed element bytes when is_packed_slice(elem)
}

Struct_Obj :: struct {
	using hdr: Obj,
	type:   ^Type,
	fields: []Value,
}

Pod_Obj :: struct {
	using hdr: Obj,
	type: ^Type,
	data: []u8, // exact length = type.byte_size (zero-initialized padding)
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

val_int    :: #force_inline proc(i: i64) -> (v: Value) { v.kind = .Int; v.i = i; return }
val_uint   :: #force_inline proc(x: u64) -> (v: Value) { v.kind = .UInt; v.uv = x; return }
val_float  :: #force_inline proc(f: f64) -> (v: Value) { v.kind = .Float; v.f = f; return }
val_bool   :: #force_inline proc(b: bool) -> (v: Value) { v.kind = .Bool; v.b = b; return }
val_packed :: #force_inline proc(t: ^Type, raw: u64) -> (v: Value) {
	v.kind = .Packed
	v.off = i32(t.index)
	v.uv = raw
	return
}

val_obj :: #force_inline proc(kind: Value_Kind, o: ^Obj) -> (v: Value) {
	v.kind = kind
	v.obj = o
	return
}

is_ref :: #force_inline proc(k: Value_Kind) -> bool {
	return k == .Str || k == .Bin || k == .Slice || k == .Struct || k == .Pod || k == .Map || k == .Func || k == .Queue || k == .Err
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
	case .Struct:      return t.is_value && t.layout == .Inline
	case .Fixed_Array: return t.layout == .Inline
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
	} else if o.kind != .Str && o.kind != .Pod && !(o.kind == .Array && is_prim_val((^Array_Obj)(o).elem)) && !(o.kind == .Array && is_packed_slice((^Array_Obj)(o).elem)) {
		possible_root(o)
	}
}

@(private)
obj_children :: #force_inline proc(o: ^Obj) -> []Value {
	switch o.kind {
	case .Array:
		a := (^Array_Obj)(o)
		if is_packed_slice(a.elem) do return nil
		return a.items[:]
	case .Struct: return (^Struct_Obj)(o).fields
	case .Map:    return (^Map_Obj)(o).kv[:]
	case .Func:   return (^Func_Obj)(o).vals
	case .Str, .Pod, .Queue: return nil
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
	case .Str, .Struct, .Pod:
		free(o) // what is in it is in the same block
	case .Array:
		a := (^Array_Obj)(o)
		delete(a.items)
		delete(a.raw)
		free(a)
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

// The collector & program of the VM that is currently running (set by every API entry).
@(thread_local) current_gc:   ^Collector
@(thread_local) current_prog: ^Program

packed_type :: #force_inline proc(v: Value, prog: ^Program = nil) -> ^Type {
	p := prog if prog != nil else current_prog
	if p == nil || v.off < 0 || int(v.off) >= len(p.types) do return nil
	return p.types[v.off]
}

// Narrow / mask / sign-extend a scalar value to target width and set .Int / .UInt / .Float.
narrow_value :: #force_inline proc(v: Value, s: Scalar_Kind) -> Value {
	switch s {
	case .None, .Bool: return v
	case .I8:  return val_int(i64(i8(v.i)))
	case .I16: return val_int(i64(i16(v.i)))
	case .I32: return val_int(i64(i32(v.i)))
	case .I64: return val_int(v.i)
	case .U8:  return val_uint(u64(u8(v.uv)))
	case .U16: return val_uint(u64(u16(v.uv)))
	case .U32: return val_uint(u64(u32(v.uv)))
	case .U64: return val_uint(v.uv)
	case .F32: return val_float(f64(f32(v.f)))
	case .F64: return val_float(v.f)
	}
	return v
}

// Writes `v` into packed little-endian bytes `dst[:t.byte_size]`.
pack_value :: proc(t: ^Type, dst: []u8, v: Value) {
	if t.byte_size == 0 do return
	#partial switch t.kind {
	case .Int:
		switch t.scalar {
		case .I8:  dst[0] = u8(i8(v.i))
		case .I16: x := i16(v.i); mem.copy(&dst[0], &x, 2)
		case .I32: x := i32(v.i); mem.copy(&dst[0], &x, 4)
		case .I64, .None: x := v.i; mem.copy(&dst[0], &x, 8)
		case .U8:  dst[0] = u8(v.uv)
		case .U16: x := u16(v.uv); mem.copy(&dst[0], &x, 2)
		case .U32: x := u32(v.uv); mem.copy(&dst[0], &x, 4)
		case .U64: x := v.uv; mem.copy(&dst[0], &x, 8)
		case .F32, .F64, .Bool:
		}
	case .Enum:
		x := v.i
		mem.copy(&dst[0], &x, 8)
	case .Rune:
		x := i32(v.i)
		mem.copy(&dst[0], &x, 4)
	case .Float:
		if t.scalar == .F32 {
			x := f32(v.f)
			mem.copy(&dst[0], &x, 4)
		} else {
			x := v.f
			mem.copy(&dst[0], &x, 8)
		}
	case .Bool:
		dst[0] = 1 if v.b else 0
	case .Struct, .Fixed_Array:
		if t.layout == .Inline {
			raw := v.uv
			mem.copy(&dst[0], &raw, t.byte_size)
		} else if t.layout == .Pod {
			po := (^Pod_Obj)(v.obj)
			copy(dst[:t.byte_size], po.data[:t.byte_size])
		}
	}
}

// Reads an owned Value of POD type `t` from packed little-endian bytes `src[:t.byte_size]`.
unpack_value :: proc(t: ^Type, src: []u8) -> Value {
	#partial switch t.kind {
	case .Int:
		switch t.scalar {
		case .I8:  return val_int(i64(i8(src[0])))
		case .I16: x: i16; mem.copy(&x, &src[0], 2); return val_int(i64(x))
		case .I32: x: i32; mem.copy(&x, &src[0], 4); return val_int(i64(x))
		case .I64, .None: x: i64; mem.copy(&x, &src[0], 8); return val_int(x)
		case .U8:  return val_uint(u64(src[0]))
		case .U16: x: u16; mem.copy(&x, &src[0], 2); return val_uint(u64(x))
		case .U32: x: u32; mem.copy(&x, &src[0], 4); return val_uint(u64(x))
		case .U64: x: u64; mem.copy(&x, &src[0], 8); return val_uint(x)
		case .F32, .F64, .Bool:
		}
	case .Enum:
		x: i64
		mem.copy(&x, &src[0], 8)
		return val_int(x)
	case .Rune:
		x: i32
		mem.copy(&x, &src[0], 4)
		return val_int(i64(x))
	case .Float:
		if t.scalar == .F32 {
			x: f32
			mem.copy(&x, &src[0], 4)
			return val_float(f64(x))
		}
		x: f64
		mem.copy(&x, &src[0], 8)
		return val_float(x)
	case .Bool:
		return val_bool(src[0] != 0)
	case .Struct, .Fixed_Array:
		if t.layout == .Inline {
			raw: u64 = 0
			if t.byte_size > 0 do mem.copy(&raw, &src[0], t.byte_size)
			return val_packed(t, raw)
		} else if t.layout == .Pod {
			po := new_pod(t)
			copy(po.data, src[:t.byte_size])
			return val_obj(.Pod, &po.hdr)
		}
	}
	return {}
}

// Element count of a fixed-size array value (or -1 if not a fixed array).
fixed_array_len :: proc(v: Value, prog: ^Program = nil) -> int {
	#partial switch v.kind {
	case .Packed:
		t := packed_type(v, prog)
		if t != nil && t.kind == .Fixed_Array do return t.array_len
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		if po.type.kind == .Fixed_Array do return po.type.array_len
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		if so.type.kind == .Fixed_Array do return so.type.array_len
	}
	return -1
}

// Returns an OWNED element at index `idx` of a fixed-size array value.
fixed_array_get :: proc(v: Value, idx: int, prog: ^Program = nil) -> Value {
	#partial switch v.kind {
	case .Packed:
		t := packed_type(v, prog)
		stride := t.elem.byte_size
		buf: [8]u8
		raw := v.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		return unpack_value(t.elem, buf[idx * stride : (idx + 1) * stride] if stride > 0 else nil)
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		stride := po.type.elem.byte_size
		return unpack_value(po.type.elem, po.data[idx * stride : (idx + 1) * stride] if stride > 0 else nil)
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		out := so.fields[idx]
		retain(out)
		return out
	}
	return {}
}

// Copy-on-Write element write into a fixed-size array value (takes ownership of `val`).
fixed_array_set_cow :: proc(v: ^Value, idx: int, val: Value, prog: ^Program = nil) {
	#partial switch v.kind {
	case .Packed:
		t := packed_type(v^, prog)
		stride := t.elem.byte_size
		buf: [8]u8
		raw := v.uv
		if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
		if stride > 0 do pack_value(t.elem, buf[idx * stride : (idx + 1) * stride], val)
		release(val)
		raw = 0
		if t.byte_size > 0 do mem.copy(&raw, &buf[0], t.byte_size)
		v.uv = raw
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		if po.rc > 1 {
			np := new_pod(po.type)
			copy(np.data, po.data)
			release(v^)
			po = np
			v^ = val_obj(.Pod, &np.hdr)
		}
		stride := po.type.elem.byte_size
		if stride > 0 do pack_value(po.type.elem, po.data[idx * stride : (idx + 1) * stride], val)
		release(val)
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		if so.rc > 1 {
			ns := new_struct(so.type)
			for f, i in so.fields {
				retain(f)
				ns.fields[i] = f
			}
			release(v^)
			so = ns
			v^ = val_obj(.Struct, &ns.hdr)
		}
		old := so.fields[idx]
		so.fields[idx] = val
		release(old)
	}
}

// Returns raw little-endian bytes for an inline packed struct, POD struct, or packed slice.
val_raw_bytes :: proc(v: Value, scratch: ^[8]u8, prog: ^Program = nil) -> ([]u8, bool) {
	#partial switch v.kind {
	case .Packed:
		t := packed_type(v, prog)
		if t == nil do return nil, false
		raw := v.uv
		mem.copy(&scratch[0], &raw, t.byte_size)
		return scratch[:t.byte_size], true
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		return po.data, true
	case .Slice:
		if v.obj == nil do return nil, false
		a := (^Array_Obj)(v.obj)
		if !is_packed_slice(a.elem) do return nil, false
		stride := a.elem.byte_size
		if stride == 0 || v.len == 0 do return nil, true
		return a.raw[int(v.off) * stride : (int(v.off) + int(v.len)) * stride], true
	}
	return nil, false
}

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

@(private)
new_str :: proc(n: int) -> ^Str_Obj {
	so := (^Str_Obj)(new_with_tail(size_of(Str_Obj), n))
	so.rc = 1
	so.kind = .Str
	so.data = ([^]u8)(&([^]Str_Obj)(so)[1])[:n]
	return so
}

make_string :: proc(s: string) -> (v: Value) {
	v.kind = .Str
	if len(s) == 0 do return
	so := new_str(len(s))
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
	so := new_str(len(a) + len(b))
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
	if is_packed_slice(elem) {
		stride := elem.byte_size
		a.raw = make([dynamic]u8, n * stride, max(n, 4) * stride)
		// Odin zero-initializes newly allocated memory, which matches zero_value for all POD types!
	} else {
		a.items = make([dynamic]Value, n, max(n, 4))
		for i in 0 ..< n do a.items[i] = zero_value(elem)
	}
	v := val_obj(.Slice, &a.hdr)
	v.len = i32(n)
	return v
}

slice_items :: #force_inline proc(v: Value) -> []Value {
	if v.obj == nil do return nil
	a := (^Array_Obj)(v.obj)
	return a.items[v.off:v.off + v.len]
}

// Element count of any slice (packed or boxed).
slice_len :: #force_inline proc(v: Value) -> int {
	return int(v.len)
}

// Returns an OWNED element at index `idx` of any slice (packed or boxed).
slice_get :: proc(v: Value, idx: int) -> Value {
	a := (^Array_Obj)(v.obj)
	pos := int(v.off) + idx
	if is_packed_slice(a.elem) {
		stride := a.elem.byte_size
		if stride == 0 do return unpack_value(a.elem, nil)
		return unpack_value(a.elem, a.raw[pos * stride : (pos + 1) * stride])
	}
	out := a.items[pos]
	retain(out)
	return out
}

// Writes `val` (taking ownership) into index `idx` of any slice (packed or boxed).
slice_set :: proc(v: Value, idx: int, val: Value) {
	a := (^Array_Obj)(v.obj)
	pos := int(v.off) + idx
	if is_packed_slice(a.elem) {
		stride := a.elem.byte_size
		if stride > 0 do pack_value(a.elem, a.raw[pos * stride : (pos + 1) * stride], val)
		release(val)
		return
	}
	old := a.items[pos]
	a.items[pos] = val
	release(old)
}

// Contiguous raw bytes of a packed slice view (zero-copy).
slice_raw_bytes :: proc(v: Value) -> ([]u8, bool) {
	if v.kind != .Slice || v.obj == nil do return nil, false
	a := (^Array_Obj)(v.obj)
	if !is_packed_slice(a.elem) do return nil, false
	stride := a.elem.byte_size
	if stride == 0 || v.len == 0 do return nil, true
	return a.raw[int(v.off) * stride : (int(v.off) + int(v.len)) * stride], true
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
// push from overwriting elements that another, longer view can see. With
// `exclusive` it also copies if any other slice shares the array: for changes
// to elements that are already there.
@(private)
slice_own_tail :: proc(s: ^Value, elem: ^Type, exclusive := false) -> ^Array_Obj {
	if s.obj == nil {
		s^ = new_array(elem, 0)
		return (^Array_Obj)(s.obj)
	}
	a := (^Array_Obj)(s.obj)
	in_place := !exclusive || slice_exclusive(a)
	if is_packed_slice(elem) {
		stride := elem.byte_size
		total_elems := len(a.raw) / stride if stride > 0 else int(s.off) + int(s.len)
		if in_place && int(s.off) + int(s.len) == total_elems do return a
		nv := new_array(elem, int(s.len))
		na := (^Array_Obj)(nv.obj)
		if stride > 0 && s.len > 0 {
			copy(na.raw[:], a.raw[int(s.off) * stride : (int(s.off) + int(s.len)) * stride])
		}
		old := s^
		s^ = nv
		release(old)
		return na
	}
	if in_place && int(s.off) + int(s.len) == len(a.items) do return a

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
	if is_packed_slice(elem) {
		stride := elem.byte_size
		if stride > 0 {
			off := len(a.raw)
			resize(&a.raw, off + stride)
			pack_value(elem, a.raw[off : off + stride], v)
		}
		release(v)
		s.len += 1
		return
	}
	append(&a.items, v)
	s.len += 1
}

// Returns an owned element. Caller checks len > 0.
slice_pop :: proc(s: ^Value) -> Value {
	a := (^Array_Obj)(s.obj)
	last := int(s.off) + int(s.len) - 1
	if is_packed_slice(a.elem) {
		stride := a.elem.byte_size
		v := unpack_value(a.elem, a.raw[last * stride : (last + 1) * stride] if stride > 0 else nil)
		total_elems := len(a.raw) / stride if stride > 0 else last + 1
		if last == total_elems - 1 && slice_exclusive(a) && stride > 0 {
			resize(&a.raw, last * stride)
		}
		s.len -= 1
		return v
	}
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
	if is_packed_slice(a.elem) {
		stride := a.elem.byte_size
		total_elems := len(a.raw) / stride if stride > 0 else int(s.off) + int(s.len)
		if slice_exclusive(a) && int(s.off) + int(s.len) == total_elems && stride > 0 {
			resize(&a.raw, int(s.off) * stride)
		}
		s.len = 0
		return
	}
	if slice_exclusive(a) && int(s.off) + int(s.len) == len(a.items) {
		for item in a.items[s.off:] do release(item)
		resize(&a.items, int(s.off))
	}
	s.len = 0
}

slice_remove :: proc(s: ^Value, idx: int, elem: ^Type) {
	a := slice_own_tail(s, elem, exclusive = true)
	i := int(s.off) + idx
	if is_packed_slice(elem) {
		stride := elem.byte_size
		if stride > 0 {
			dst_off := i * stride
			src_off := (i + 1) * stride
			if src_off < len(a.raw) {
				copy(a.raw[dst_off:], a.raw[src_off:])
			}
			resize(&a.raw, len(a.raw) - stride)
		}
		s.len -= 1
		return
	}
	release(a.items[i])
	ordered_remove(&a.items, i)
	s.len -= 1
}

// --- structs / PODs -------------------------------------------------------------

// An object with `tail` more bytes behind it, all zero: one allocation, not two.
@(private)
new_with_tail :: proc(size, tail: int) -> rawptr {
	p, err := mem.alloc(size + tail, align_of(Value))
	assert(err == nil, "out of memory")
	return p
}

new_struct :: proc(t: ^Type) -> ^Struct_Obj {
	n := t.array_len if t.kind == .Fixed_Array else len(t.fields)
	so := (^Struct_Obj)(new_with_tail(size_of(Struct_Obj), n * size_of(Value)))
	so.rc = 1
	so.kind = .Struct
	so.type = t
	so.fields = ([^]Value)(&([^]Struct_Obj)(so)[1])[:n]
	return so
}

new_pod :: proc(t: ^Type) -> ^Pod_Obj {
	po := (^Pod_Obj)(new_with_tail(size_of(Pod_Obj), t.byte_size))
	po.rc = 1
	po.kind = .Pod
	po.type = t
	po.data = ([^]u8)(&([^]Pod_Obj)(po)[1])[:t.byte_size]
	return po
}

// Shallow copy: a new struct, POD or array whose fields/elements reference the same
// objects. Strings and inline packed structs are returned as they are. Owned result.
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
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		np := new_pod(po.type)
		copy(np.data, po.data)
		return val_obj(.Pod, &np.hdr)
	case .Slice:
		if v.obj == nil do return v
		a := (^Array_Obj)(v.obj)
		if is_packed_slice(a.elem) {
			nv := new_array(a.elem, int(v.len))
			na := (^Array_Obj)(nv.obj)
			stride := a.elem.byte_size
			if stride > 0 && v.len > 0 {
				copy(na.raw[:], a.raw[int(v.off) * stride : (int(v.off) + int(v.len)) * stride])
			}
			return nv
		}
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
	case .Int:
		if is_unsigned_scalar(t.scalar) do v.kind = .UInt
		else do v.kind = .Int
	case .Enum, .Rune: v.kind = .Int
	case .Float:  v.kind = .Float
	case .Bool:   v.kind = .Bool
	case .String: v.kind = .Str
	case .Binary: v.kind = .Bin
	case .Slice:  v.kind = .Slice
	case .Fixed_Array:
		switch t.layout {
		case .Inline:
			v = val_packed(t, 0)
		case .Pod:
			po := new_pod(t)
			v = val_obj(.Pod, &po.hdr)
		case .Heap, .Ref:
			so := new_struct(t)
			for i in 0 ..< t.array_len do so.fields[i] = zero_value(t.elem)
			v = val_obj(.Struct, &so.hdr)
		}
	case .Struct:
		if t.is_value {
			switch t.layout {
			case .Inline:
				v = val_packed(t, 0)
			case .Pod:
				po := new_pod(t)
				v = val_obj(.Pod, &po.hdr)
			case .Heap, .Ref:
				so := new_struct(t)
				for f, i in t.fields do so.fields[i] = zero_value(f.type)
				v = val_obj(.Struct, &so.hdr)
			}
		}
	case .Union:
		if len(t.union_variants) > 0 {
			so := new_struct(t)
			so.fields[0] = val_int(0)
			so.fields[1] = zero_value(t.union_variants[0].payload)
			v = val_obj(.Struct, &so.hdr)
		}
	}
	return
}

// Structural value equality (for value structs, PODs, maps, and boxed values).
// `nan_equal` makes NaN equal to NaN, as queries group them.
val_equal :: proc(a, b: Value, nan_equal := false) -> bool {
	if a.kind != b.kind do return false
	switch a.kind {
	case .Nil:       return true
	case .Int:       return a.i == b.i && a.off == b.off
	case .UInt:      return a.uv == b.uv
	case .Float:     return a.f == b.f || (nan_equal && a.f != a.f && b.f != b.f)
	case .Bool:      return a.b == b.b
	case .Str, .Bin: return str_view(a) == str_view(b)
	case .Type:      return a.type == b.type
	case .Packed:
		if a.off != b.off do return false
		t := packed_type(a)
		if t == nil || !t.has_float do return a.uv == b.uv
		ab, bb: [8]u8
		au, bu := a.uv, b.uv
		mem.copy(&ab[0], &au, t.byte_size)
		mem.copy(&bb[0], &bu, t.byte_size)
		if t.kind == .Fixed_Array {
			stride := t.elem.byte_size
			for i in 0 ..< t.array_len {
				fa := unpack_value(t.elem, ab[i * stride : (i + 1) * stride])
				fb := unpack_value(t.elem, bb[i * stride : (i + 1) * stride])
				if !val_equal(fa, fb, nan_equal) do return false
			}
			return true
		}
		for f in t.fields {
			fa := unpack_value(f.type, ab[f.byte_off : f.byte_off + f.type.byte_size])
			fb := unpack_value(f.type, bb[f.byte_off : f.byte_off + f.type.byte_size])
			if !val_equal(fa, fb, nan_equal) do return false
		}
		return true
	case .Pod:
		if a.obj == b.obj do return true
		pa := (^Pod_Obj)(a.obj)
		pb := (^Pod_Obj)(b.obj)
		if pa.type != pb.type do return false
		if !pa.type.has_float do return mem.compare(pa.data, pb.data) == 0
		if pa.type.kind == .Fixed_Array {
			stride := pa.type.elem.byte_size
			for i in 0 ..< pa.type.array_len {
				fa := unpack_value(pa.type.elem, pa.data[i * stride : (i + 1) * stride])
				fb := unpack_value(pa.type.elem, pb.data[i * stride : (i + 1) * stride])
				eq := val_equal(fa, fb, nan_equal)
				release(fa)
				release(fb)
				if !eq do return false
			}
			return true
		}
		for f in pa.type.fields {
			fa := unpack_value(f.type, pa.data[f.byte_off : f.byte_off + f.type.byte_size])
			fb := unpack_value(f.type, pb.data[f.byte_off : f.byte_off + f.type.byte_size])
			eq := val_equal(fa, fb, nan_equal)
			release(fa)
			release(fb)
			if !eq do return false
		}
		return true
	case .Struct:
		if a.obj == b.obj do return true
		sa := (^Struct_Obj)(a.obj)
		sb := (^Struct_Obj)(b.obj)
		if sa.type != sb.type || !sa.type.is_value do return false
		for i in 0 ..< len(sa.fields) {
			if !val_equal(sa.fields[i], sb.fields[i], nan_equal) do return false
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
	typed :: proc(v: Value, t: ^Type) -> Value {
		return v if t.kind == .Interface else box_typed(v, t)
	}
	switch v.kind {
	case .Nil:   strings.write_string(b, "null")
	case .Int:
		t := boxed_type(v)
		if t == nil {
			fmt.sbprintf(b, "%d", v.i)
		} else if t.kind == .Enum {
			name := enum_text(t, v.i)
			strings.write_string(b, str_view(name))
			release(name)
		} else {
			if quote_strings do strings.write_byte(b, '\'')
			strings.write_rune(b, rune(v.i))
			if quote_strings do strings.write_byte(b, '\'')
		}
	case .UInt:  fmt.sbprintf(b, "%d", v.uv)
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
		n := slice_len(v)
		for i in 0 ..< n {
			if i > 0 do strings.write_string(b, ", ")
			item := slice_get(v, i)
			format_value(b, typed(item, (^Array_Obj)(v.obj).elem), true, depth + 1)
			release(item)
		}
		strings.write_byte(b, ']')
	case .Packed:
		t := packed_type(v)
		if t == nil {
			fmt.sbprintf(b, "<packed 0x%x>", v.uv)
		} else if t.kind == .Fixed_Array {
			strings.write_byte(b, '[')
			for i in 0 ..< t.array_len {
				if i > 0 do strings.write_string(b, ", ")
				ev := fixed_array_get(v, i)
				format_value(b, typed(ev, t.elem), true, depth + 1)
				release(ev)
			}
			strings.write_byte(b, ']')
		} else {
			buf: [8]u8
			raw := v.uv
			if t.byte_size > 0 do mem.copy(&buf[0], &raw, t.byte_size)
			strings.write_string(b, t.name)
			strings.write_byte(b, '{')
			for f, i in t.fields {
				if i > 0 do strings.write_string(b, ", ")
				fmt.sbprintf(b, ".%s = ", f.name)
				fv := unpack_value(f.type, buf[f.byte_off : f.byte_off + f.type.byte_size])
				format_value(b, typed(fv, f.type), true, depth + 1)
				release(fv)
			}
			strings.write_byte(b, '}')
		}
	case .Pod:
		po := (^Pod_Obj)(v.obj)
		if po.type.kind == .Fixed_Array {
			strings.write_byte(b, '[')
			for i in 0 ..< po.type.array_len {
				if i > 0 do strings.write_string(b, ", ")
				ev := fixed_array_get(v, i)
				format_value(b, typed(ev, po.type.elem), true, depth + 1)
				release(ev)
			}
			strings.write_byte(b, ']')
		} else {
			strings.write_string(b, po.type.name)
			strings.write_byte(b, '{')
			for f, i in po.type.fields {
				if i > 0 do strings.write_string(b, ", ")
				fmt.sbprintf(b, ".%s = ", f.name)
				fv := unpack_value(f.type, po.data[f.byte_off : f.byte_off + f.type.byte_size])
				format_value(b, typed(fv, f.type), true, depth + 1)
				release(fv)
			}
			strings.write_byte(b, '}')
		}
	case .Struct:
		so := (^Struct_Obj)(v.obj)
		if so.type.kind == .Union {
			vi := int(so.fields[0].i)
			if vi < 0 || vi >= len(so.type.union_variants) {
				strings.write_string(b, "<invalid union>")
			} else {
				payload := so.fields[1]
				format_value(b, payload, true, depth + 1)
			}
		} else if so.type.kind == .Fixed_Array {
			strings.write_byte(b, '[')
			for f, i in so.fields {
				if i > 0 do strings.write_string(b, ", ")
				format_value(b, typed(f, so.type.elem), true, depth + 1)
			}
			strings.write_byte(b, ']')
		} else {
			strings.write_string(b, so.type.name)
			strings.write_byte(b, '{')
			for f, i in so.fields {
				if i > 0 do strings.write_string(b, ", ")
				fmt.sbprintf(b, ".%s = ", so.type.fields[i].name)
				format_value(b, typed(f, so.type.fields[i].type), true, depth + 1)
			}
			strings.write_byte(b, '}')
		}
	case .Map:
		m := (^Map_Obj)(v.obj)
		strings.write_byte(b, '{')
		first := true
		for e in 0 ..< len(m.hashes) {
			if m.kv[2 * e].kind == .Nil do continue
			if !first do strings.write_string(b, ", ")
			first = false
			format_value(b, typed(m.kv[2 * e], m.key_type), true, depth + 1)
			strings.write_string(b, ": ")
			format_value(b, typed(m.kv[2 * e + 1], m.val_type), true, depth + 1)
		}
		strings.write_byte(b, '}')
	case .Func:
		fo := (^Func_Obj)(v.obj)
		fmt.sbprintf(b, "<function %s>", fo.func.name)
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
	case .Int:
		if is_unsigned_scalar(t.scalar) do return v.kind == .UInt || v.kind == .Int
		return v.kind == .Int || v.kind == .UInt
	case .Enum, .Rune: return v.kind == .Int
	case .Float:  return v.kind == .Float
	case .Bool:   return v.kind == .Bool
	case .String: return v.kind == .Str
	case .Binary: return v.kind == .Bin
	case .Slice:
		if v.kind != .Slice do return false
		if v.obj == nil do return true
		return type_sig_equal((^Array_Obj)(v.obj).elem, t.elem)
	case .Struct, .Fixed_Array:
		if v.kind == .Struct do return (^Struct_Obj)(v.obj).type == t
		if v.kind == .Packed do return packed_type(v) == t
		if v.kind == .Pod    do return (^Pod_Obj)(v.obj).type == t
		return false
	case .Union:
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
		if v.kind == .Packed do return satisfies(packed_type(v), t)
		if v.kind == .Pod    do return satisfies((^Pod_Obj)(v.obj).type, t)
		return satisfies(nil, t, v)
	}
	return false
}

// The type of a value in an interface, exactly: a Color is no int there, nor an int a Color.
dyn_is_exact :: proc(v: Value, t: ^Type) -> bool {
	#partial switch t.kind {
	case .Int:         if v.kind == .Int && v.off != 0 do return false
	case .Enum, .Rune: return v.kind == .Int && int(v.off) == t.index
	}
	return dyn_is(v, t)
}

// Can the value of an interface be made into a `t`? A number can be made into an
// enum or a rune and back, as outside of an interface; one enum not into another.
dyn_casts :: proc(v: Value, t: ^Type) -> bool {
	if (t.kind == .Enum || t.kind == .Rune) && v.kind == .Int && v.off != 0 do return int(v.off) == t.index
	return dyn_is(v, t)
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
		case .Int, .UInt: kind = .Int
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
		} else if (kind == .String || kind == .Binary || kind == .Slice || kind == .Fixed_Array || kind == .Map) && f.name == "len" && f.type.kind == .Int {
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
//   Self:  it takes the struct first (`Walker this`), then those parameters, so
//          calling obj.field(args) passes obj automatically
fn_field_mode :: proc(owner: ^Type, ft: ^Type, params: []^Type, ret: ^Type) -> Fn_Field_Mode {
	if ft.kind != .Func || !type_sig_equal(ft.ret, ret) do return .No
	same :: proc(a, b: []^Type) -> bool {
		if len(a) != len(b) do return false
		for p, i in a {
			if !type_sig_equal(p, b[i]) do return false
		}
		return true
	}
	fits := len(ft.params) == len(params) + 1 && same(ft.params[1:], params)
	if ft.has_this do return .Self if fits && this_fits(owner, ft.params[0]) else .No
	if same(ft.params, params) do return .Plain
	if fits && type_sig_equal(ft.params[0], owner) do return .Self
	return .No
}

// Can a `have` be passed as the receiver of a function with `want this`?
this_fits :: proc(have, want: ^Type) -> bool {
	if type_sig_equal(have, want) do return true
	if want.kind != .Interface do return false
	// A Walker is an Entity because of its field for `void update(Entity this)`,
	// which needs a Walker to be an Entity: assume so while checking the rest.
	@(thread_local) checking: [16][2]^Type
	@(thread_local) n: int
	for c in checking[:n] do if c == {have, want} do return true
	if n == len(checking) do return false
	checking[n] = {have, want}
	n += 1
	defer n -= 1
	return satisfies(have, want)
}

// Can a function of type `have` be used where a `want` is? The types are the same,
// or the receiver is an interface that the wanted one satisfies: a function for any
// Entity is good for a Walker. Whether the first parameter is called `this` only
// matters for the field it is in.
func_fits :: proc(have, want: ^Type) -> bool {
	if have.kind != .Func || want.kind != .Func || len(have.params) != len(want.params) do return false
	if !type_sig_equal(have.ret, want.ret) do return false
	for p, i in have.params {
		if type_sig_equal(p, want.params[i]) do continue
		w := want.params[i]
		if i > 0 || !have.has_this || !want.has_this || w.kind != .Struct || !this_fits(w, p) do return false
	}
	return true
}

// Ret(Params), as it is written in a script.
func_type_name :: proc(params: []^Type, ret: ^Type, has_this := false, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, inner_type_name(ret) if ret != nil else "void")
	write_param_types(&b, params, has_this)
	return strings.to_string(b)
}

write_param_types :: proc(b: ^strings.Builder, params: []^Type, has_this := false) {
	strings.write_byte(b, '(')
	for p, i in params {
		if i > 0 do strings.write_string(b, ", ")
		strings.write_string(b, type_name(p))
		if i == 0 && has_this do strings.write_string(b, " this")
	}
	strings.write_byte(b, ')')
}

// The name of a type with something behind it: map[string]int(int) is a map of
// functions, and a function that returns a map is (map[string]int)(int). A script
// needs an alias for that, but the names have to differ: types are found by them.
@(private="file")
inner_type_name :: proc(t: ^Type) -> string {
	is_map := t.kind == .Map || t.kind == .Result && t.elem.kind == .Map
	return fmt.tprintf("(%s)", type_name(t)) if is_map else type_name(t)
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
	case .Fixed_Array:    return a.array_len == b.array_len && type_sig_equal(a.elem, b.elem)
	case .Map, .Table: return type_sig_equal(a.key, b.key) && type_sig_equal(a.elem, b.elem)
	case .Func:
		if a.has_this != b.has_this || len(a.params) != len(b.params) || !type_sig_equal(a.ret, b.ret) do return false
		for p, i in a.params {
			if !type_sig_equal(p, b.params[i]) do return false
		}
		return true
	case .Int, .Float: return a.scalar == b.scalar
	case .Struct: return a.name == b.name && a.is_value == b.is_value && a.layout == b.layout && a.byte_size == b.byte_size
	case .Interface, .Enum, .Union: return a.name == b.name
	}
	return true
}

type_name :: proc(t: ^Type) -> string {
	if t == nil do return "?"
	if t.kind == .Slice do return fmt.tprintf("%s[]", inner_type_name(t.elem))
	if t.kind == .Fixed_Array do return fmt.tprintf("%s[%d]", inner_type_name(t.elem), t.array_len)
	if t.kind == .Result do return fmt.tprintf("%s!", type_name(t.elem))
	if t.kind == .Map do return fmt.tprintf("map[%s]%s", type_name(t.key), type_name(t.elem))
	if t.kind == .Table do return fmt.tprintf("%s<%s>", type_name(t.key), type_name(t.elem))
	if t.kind == .Func do return func_type_name(t.params, t.ret, t.has_this, context.temp_allocator)
	return t.name
}
