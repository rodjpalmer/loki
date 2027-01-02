package loki

import "core:mem"

// ---------------------------------------------------------------------------
// Types as values: type_of(x), Type and TypeField
// ---------------------------------------------------------------------------
//
// A Type value points at the program's own ^Type, so it costs nothing and
// == is identity (types are unique within a program). Hot reload re-points it
// by name; messages carry its index, since both sides share the program.
//
// The compiler turns t.name into __type_name(t) and t.field("x") into
// __type_field(t, "x") for the natives declared here: those that take only
// the Type are read like fields, the others (and create) are called.

REFLECT_PRELUDE :: `
enum TypeKind { Int, Float, Bool, String, Binary, Rune, Enum, Union, Slice, Map, Class, Struct, Interface, Function, Queue, Type, Array }

class TypeField {
    string name;
    Type type;
    map[string]string tags;
    Any get(Any obj) { return __field_get(obj, name); }
    void set(Any obj, Any value) { __field_set(obj, name, value); }
    Any replaced(Any obj, Any value) { return __field_replaced(obj, name, value); }     // a copy; also of a struct
    bool has_tag(string key) { return tags.has(key); }
    string tag(string key, string fallback = "") { return tags.get(key, fallback); }
}

class TypeVariant {
    string name;
    Type payload;
}

extern Type  find_type(string name);    // "Player", "enemies.Orc", "int[]"; null if there is none
extern Any[] items_of(Any v);           // a slice's elements, or a map's values
extern Any[] keys_of(Any map_value);    // in the same order as items_of
extern Any!  from_bytes(Type t, binary data); // unpack POD struct or packed slice from raw bytes

extern string      __type_name(Type t);
extern TypeKind    __type_kind(Type t);
extern int         __type_size(Type t);                // packed byte size for POD types; 0 otherwise
extern int         __type_len(Type t);                 // fixed array length for T[N]; 0 otherwise
extern TypeField[] __type_fields(Type t);              // structs/classes, and what interfaces require
extern TypeField   __type_field(Type t, string name);  // null if there is none
extern TypeVariant[] __type_variants(Type t);          // tagged-union cases and payload types
extern string[]    __type_methods(Type t);
extern Type        __type_elem(Type t);                // slices and map values; else null
extern Type        __type_key(Type t);                 // maps; else null
extern string[]    __type_members(Type t);             // enums
extern int[]       __type_values(Type t);              // enums
extern string[]    __type_descriptions(Type t);        // enums
extern bool        __type_accepts(Type t, Any v);
extern Any         __type_create(Type t);
extern Any         __type_from_items(Type t, Any[] items);
extern Any         __type_from_entries(Type t, Any[] keys, Any[] values);
extern Any!        __type_from_bytes(Type t, binary data);
extern Any         __field_get(Any obj, string name);
extern void        __field_set(Any obj, string name, Any value);
extern Any         __field_replaced(Any obj, string name, Any value);
`

// In the order of the script's TypeKind.
@(private)
Script_Kind :: enum i64 { Int, Float, Bool, String, Binary, Rune, Enum, Union, Slice, Map, Class, Struct, Interface, Function, Queue, Type, Array }

val_type :: proc(t: ^Type) -> (v: Value) {
	if t == nil do return
	v.kind = .Type
	v.type = t
	return
}

// The type of a value in an interface; nil for null.
type_of_value :: proc(prog: ^Program, v: Value) -> ^Type {
	switch v.kind {
	case .Nil, .Err: return nil
	case .Int:
		if t := boxed_type(v, prog); t != nil do return t
		return prog.t_int
	case .UInt:   return prog.t_u64
	case .Float:  return prog.t_float
	case .Bool:   return prog.t_bool
	case .Str:    return prog.t_string
	case .Bin:    return prog.t_binary
	case .Queue:  return prog.t_queue
	case .Type:   return prog.t_type
	case .Struct: return (^Struct_Obj)(v.obj).type
	case .Packed: return packed_type(v, prog)
	case .Pod:    return (^Pod_Obj)(v.obj).type
	case .Slice:
		if v.obj == nil do return nil // boxed slices always have an array (Own_Slice)
		return prog.slice_types[(^Array_Obj)(v.obj).elem]
	case .Map:
		m := (^Map_Obj)(v.obj)
		return prog.map_types[{m.key_type, m.val_type}]
	case .Func:
		params, ret, has_this := func_value_sig(v)
		return prog.func_types[func_type_name(params, ret, has_this, context.temp_allocator)]
	}
	return nil
}

// The type written as `name` ("Player", "int[]"), or nil.
@(private)
find_type_named :: proc(prog: ^Program, name: string) -> ^Type {
	t, ok := prog.type_by_name[name]
	if !ok { // slices, maps and functions have no entry of their own
		for u in prog.types {
			if type_name(u) == name {
				t = u
				break
			}
		}
	}
	if t == nil || t.kind == .Void || t.kind == .Null || t.kind == .Result do return nil
	return t
}

// What a function value takes when called (a bound receiver is already in).
@(private)
func_value_sig :: proc(v: Value) -> (args: []^Type, ret: ^Type, has_this: bool) {
	fo := (^Func_Obj)(v.obj)
	f := fo.func
	_, bound := func_bound(fo)
	if f.owner == nil && !bound do return f.params[:], f.ret, f.has_this
	if f.owner == nil do return f.params[1:], f.ret, false
	if bound do return f.params[:], f.ret, false
	params := make([]^Type, len(f.params) + 1, context.temp_allocator)
	params[0] = f.owner
	copy(params[1:], f.params[:])
	return params, f.ret, true
}

// `v` as an owned value that can be stored where a `t` belongs.
@(private)
value_for_type :: proc(v: Value, t: ^Type) -> (Value, bool) {
	if v.kind == .Nil do return v, is_ref_type(t)
	if t.kind == .Float && v.kind == .Int  do return narrow_value(val_float(f64(v.i)), t.scalar), true
	if t.kind == .Float && v.kind == .UInt do return narrow_value(val_float(f64(v.uv)), t.scalar), true
	if t.kind == .Float && v.kind == .Float do return narrow_value(v, t.scalar), true
	if t.kind == .Int && (v.kind == .Int || v.kind == .UInt) do return narrow_value(box_typed(v, t), t.scalar), true
	if t.kind == .Enum || t.kind == .Rune do return val_int(v.i), dyn_casts(v, t)
	if t.kind == .Func {
		if v.kind != .Func do return {}, false
		params, ret, _ := func_value_sig(v)
		if len(params) != len(t.params) || !type_sig_equal(ret, t.ret) do return {}, false
		for p, i in params {
			if !type_sig_equal(p, t.params[i]) do return {}, false
		}
	} else if !dyn_is(v, t) {
		return {}, false
	}
	retain(v)
	return v, true
}

// A stored value of static type `t` as an owned Any.
@(private)
box_value :: proc(v: Value, t: ^Type) -> Value {
	if v.kind == .Slice && v.obj == nil do return new_array(t.elem, 0)
	retain(v)
	return v if t.kind == .Interface else box_typed(v, t)
}

@(private)
any_slice :: proc(vm: ^VM) -> (Value, ^Array_Obj) {
	out := new_array(vm.prog.t_any, 0) // Any[] exists: the prelude uses it
	return out, (^Array_Obj)(out.obj)
}

@(private)
string_slice :: proc(vm: ^VM) -> (Value, ^Array_Obj) {
	out := new_array(vm.prog.t_string, 0)
	return out, (^Array_Obj)(out.obj)
}

@(private)
type_arg :: proc(vm: ^VM, v: Value) -> (^Type, bool) {
	if v.kind != .Type {
		vm_raise(vm, "null reference (using a Type)")
		return nil, false
	}
	return v.type, true
}

@(private)
new_type_field :: proc(vm: ^VM, f: Field) -> Value {
	v := vm_new_struct(vm, "TypeField")
	struct_set(v, "name", make_string(f.name))
	struct_set(v, "type", val_type(f.type))
	if len(f.tags) > 0 && v.kind == .Struct {
		so := (^Struct_Obj)(v.obj)
		if fi := field_index(so.type, "tags"); fi >= 0 && so.fields[fi].kind == .Map {
			m := (^Map_Obj)(so.fields[fi].obj)
			for t in f.tags {
				map_put(m, make_string(t.name), make_string(t.value))
			}
		}
	}
	return v
}

// Slot of obj.name, or nil with an error raised.
@(private)
field_slot :: proc(vm: ^VM, obj, name: Value) -> (^Value, ^Type) {
	if obj.kind != .Struct {
		if obj.kind == .Nil {
			vm_raise(vm, "null reference (field '%s')", str_view(name))
		} else {
			vm_raise(vm, "only structs have fields (field '%s')", str_view(name))
		}
		return nil, nil
	}
	so := (^Struct_Obj)(obj.obj)
	i := field_index(so.type, str_view(name))
	if i < 0 {
		vm_raise(vm, "'%s' has no field '%s'", so.type.name, str_view(name))
		return nil, nil
	}
	return &so.fields[i], so.type.fields[i].type
}

// Changes a field of obj, after a check that the value fits it. Gives obj, which
// is another value for a struct that is packed into it.
@(private)
field_store :: proc(vm: ^VM, obj, name, value: Value) -> Value {
	slot: ^Value
	t, owner: ^Type
	at := 0
	#partial switch obj.kind {
	case .Pod, .Packed:
		owner = packed_type(obj, vm.prog) if obj.kind == .Packed else (^Pod_Obj)(obj.obj).type
		i := field_index(owner, str_view(name)) if owner != nil else -1
		if i < 0 {
			vm_raise(vm, "'%s' has no field '%s'", owner.name if owner != nil else "?", str_view(name))
			return obj
		}
		t = owner.fields[i].type
		at = owner.fields[i].byte_off
	case:
		slot, t = field_slot(vm, obj, name)
		if slot == nil do return obj
	}
	v, ok := value_for_type(value, t)
	if !ok {
		have := "null"
		if ht := type_of_value(vm.prog, value); ht != nil do have = type_name(ht)
		vm_raise(vm, "field '%s' is a '%s', not a '%s'", str_view(name), type_name(t), have)
		return obj
	}
	#partial switch obj.kind {
	case .Pod:
		pack_value(t, (^Pod_Obj)(obj.obj).data[at:at + t.byte_size], v)
		release(v)
	case .Packed:
		out := obj
		buf: [8]u8
		mem.copy(&buf[0], &out.uv, owner.byte_size)
		pack_value(t, buf[at:at + t.byte_size], v)
		out.uv = 0
		mem.copy(&out.uv, &buf[0], owner.byte_size)
		release(v)
		return out
	case:
		old := slot^
		slot^ = v
		release(old)
	}
	return obj
}

@(private)
register_reflect :: proc(vm: ^VM) {
	vm_bind(vm, "find_type", proc(vm: ^VM, a: []Value) -> Value {
		return val_type(find_type_named(vm.prog, str_view(a[0])))
	})
	vm_bind(vm, "items_of", proc(vm: ^VM, a: []Value) -> Value {
		#partial switch a[0].kind {
		case .Slice:
			out, arr := any_slice(vm)
			if a[0].obj != nil {
				elem := (^Array_Obj)(a[0].obj).elem
				n := slice_len(a[0])
				for i in 0 ..< n {
					item := slice_get(a[0], i)
					append(&arr.items, box_value(item, elem))
					release(item)
				}
			}
			out.len = i32(len(arr.items))
			return out
		case .Map:
			out, arr := any_slice(vm)
			vt := (^Map_Obj)(a[0].obj).val_type
			cursor := 0
			for _, x in map_iterate(a[0], &cursor) do append(&arr.items, box_value(x, vt))
			out.len = i32(len(arr.items))
			return out
		case .Packed, .Pod, .Struct:
			if flen := fixed_array_len(a[0], vm.prog); flen >= 0 {
				t := type_of_value(vm.prog, a[0])
				out, arr := any_slice(vm)
				for i in 0 ..< flen {
					item := fixed_array_get(a[0], i, vm.prog)
					append(&arr.items, box_value(item, t.elem))
					release(item)
				}
				out.len = i32(len(arr.items))
				return out
			}
		}
		vm_raise(vm, "items_of() needs a slice or a map")
		return {}
	})
	vm_bind(vm, "keys_of", proc(vm: ^VM, a: []Value) -> Value {
		if a[0].kind != .Map {
			vm_raise(vm, "keys_of() needs a map")
			return {}
		}
		out, arr := any_slice(vm)
		cursor := 0
		for k, _ in map_iterate(a[0], &cursor) {
			retain(k)
			append(&arr.items, k)
		}
		out.len = i32(len(arr.items))
		return out
	})

	vm_bind(vm, "__type_name", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		return make_string(type_name(t))
	})
	vm_bind(vm, "__type_kind", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		k: Script_Kind
		switch t.kind {
		case .Int:       k = .Int
		case .Float:     k = .Float
		case .Bool:      k = .Bool
		case .String:    k = .String
		case .Binary:    k = .Binary
		case .Rune:      k = .Rune
		case .Enum:      k = .Enum
		case .Union:     k = .Union
		case .Slice:     k = .Slice
		case .Fixed_Array: k = .Array
		case .Map:       k = .Map
		case .Struct:    k = .Struct if t.is_value else .Class
		case .Table:     k = .Class
		case .Interface: k = .Interface
		case .Func:      k = .Function
		case .Queue:     k = .Queue
		case .Type:      k = .Type
		case .Void, .Null, .Result: // never a Type value
		}
		return val_int(i64(k))
	})
	vm_bind(vm, "__type_size", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		return val_int(i64(t.byte_size))
	})
	vm_bind(vm, "__type_len", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		return val_int(i64(t.array_len))
	})
	vm_bind(vm, "__type_fields", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out := new_array(vm.prog.type_by_name["TypeField"], 0)
		arr := (^Array_Obj)(out.obj)
		if t.kind != .Union {
			for f in t.fields do append(&arr.items, new_type_field(vm, f))
		}
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "__type_variants", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out := new_array(vm.prog.type_by_name["TypeVariant"], 0)
		arr := (^Array_Obj)(out.obj)
		if t.kind == .Union {
			for variant in t.union_variants {
				v := vm_new_struct(vm, "TypeVariant")
				struct_set(v, "name", make_string(variant.name))
				struct_set(v, "payload", val_type(variant.payload))
				append(&arr.items, v)
			}
		}
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "__type_field", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		i := field_index(t, str_view(a[1]))
		if i < 0 do return {}
		return new_type_field(vm, t.fields[i])
	})
	vm_bind(vm, "__type_methods", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out, arr := string_slice(vm)
		for m in t.methods do append(&arr.items, make_string(m.name))
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "__type_elem", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		return val_type(t.elem)
	})
	vm_bind(vm, "__type_key", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		return val_type(t.key)
	})
	vm_bind(vm, "__type_members", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out, arr := string_slice(vm)
		for n in t.enum_names do append(&arr.items, make_string(n))
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "__type_descriptions", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out, arr := string_slice(vm)
		append(&arr.items, ..t.enum_texts[:]) // immortal
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "__type_values", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		out := new_array(vm.prog.t_int, 0)
		arr := (^Array_Obj)(out.obj)
		for x in t.enum_vals do append(&arr.items, val_int(x))
		out.len = i32(len(arr.items))
		return out
	})

	// Could `v` be stored in a field or slice of this type?
	vm_bind(vm, "__type_accepts", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		v, ok := value_for_type(a[1], t)
		release(v)
		return val_bool(ok)
	})
	// What `T x;` holds, except that a class is a new one and not null.
	vm_bind(vm, "__type_create", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		#partial switch t.kind {
		case .Struct:
			if t.is_value do return zero_value(t)
			so := new_struct(t)
			for f, i in t.fields do so.fields[i] = zero_value(f.type)
			return val_obj(.Struct, &so.hdr)
		case .Slice:
			return new_array(t.elem, 0)
		}
		return zero_value(t)
	})
	vm_bind(vm, "__type_from_items", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		if t.kind == .Fixed_Array {
			items := slice_items(a[1])
			if len(items) != t.array_len {
				vm_raise(vm, "from_items(%s) expects %d items, got %d", type_name(t), t.array_len, len(items))
				return {}
			}
			out := zero_value(t)
			for item, i in items {
				v, ok := value_for_type(item, t.elem)
				if !ok {
					vm_raise(vm, "item %d is not a '%s'", i, type_name(t.elem))
					return out
				}
				fixed_array_set_cow(&out, i, v, vm.prog)
			}
			return out
		}
		if t.kind != .Slice {
			vm_raise(vm, "from_items() makes slices, not '%s'", type_name(t))
			return {}
		}
		out := new_array(t.elem, 0)
		for item, i in slice_items(a[1]) {
			v, ok := value_for_type(item, t.elem)
			if !ok {
				vm_raise(vm, "item %d is not a '%s'", i, type_name(t.elem))
				return out // released by the caller, as the call failed
			}
			slice_push(&out, v, t.elem)
		}
		return out
	})
	from_bytes_impl :: proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		raw := as_bytes(a[1])
		if is_pod_type(t) {
			if len(raw) != t.byte_size {
				return vm_fail(vm, .Invalid, "from_bytes(%s): expected %d bytes, got %d", type_name(t), t.byte_size, len(raw))
			}
			return unpack_value(t, raw)
		}
		if t.kind == .Slice && is_packed_slice(t.elem) {
			stride := t.elem.byte_size
			if stride == 0 {
				if len(raw) != 0 do return vm_fail(vm, .Invalid, "from_bytes(%s): zero-sized element cannot consume %d bytes", type_name(t), len(raw))
				return new_array(t.elem, 0)
			}
			if len(raw) % stride != 0 {
				return vm_fail(vm, .Invalid, "from_bytes(%s): %d bytes is not a multiple of element size %d", type_name(t), len(raw), stride)
			}
			n := len(raw) / stride
			out := new_array(t.elem, n)
			arr := (^Array_Obj)(out.obj)
			copy(arr.raw[:], raw)
			return out
		}
		return vm_fail(vm, .Invalid, "from_bytes(): '%s' is not a POD type or packed slice", type_name(t))
	}
	vm_bind(vm, "from_bytes", from_bytes_impl)
	vm_bind(vm, "__type_from_bytes", from_bytes_impl)
	vm_bind(vm, "__type_from_entries", proc(vm: ^VM, a: []Value) -> Value {
		t := type_arg(vm, a[0]) or_else nil
		if t == nil do return {}
		if t.kind != .Map {
			vm_raise(vm, "from_entries() makes maps, not '%s'", type_name(t))
			return {}
		}
		keys, vals := slice_items(a[1]), slice_items(a[2])
		if len(keys) != len(vals) {
			vm_raise(vm, "%d keys but %d values", len(keys), len(vals))
			return {}
		}
		out := new_map(t)
		for key, i in keys {
			k, k_ok := value_for_type(key, t.key)
			if !k_ok {
				vm_raise(vm, "key %d is not a '%s'", i, type_name(t.key))
				return out
			}
			v, v_ok := value_for_type(vals[i], t.elem)
			if !v_ok {
				release(k)
				vm_raise(vm, "value %d is not a '%s'", i, type_name(t.elem))
				return out
			}
			map_put((^Map_Obj)(out.obj), k, v)
		}
		return out
	})

	vm_bind(vm, "__field_get", proc(vm: ^VM, a: []Value) -> Value {
		if a[0].kind == .Packed || a[0].kind == .Pod {
			name := str_view(a[1])
			v, found := struct_field(a[0], name)
			if !found {
				t := packed_type(a[0], vm.prog) if a[0].kind == .Packed else (^Pod_Obj)(a[0].obj).type
				vm_raise(vm, "'%s' has no field '%s'", t.name if t != nil else "?", name)
				return {}
			}
			return v
		}
		slot, t := field_slot(vm, a[0], a[1])
		if slot == nil do return {}
		return box_value(slot^, t)
	})
	vm_bind(vm, "__field_set", proc(vm: ^VM, a: []Value) -> Value {
		if a[0].kind == .Packed {
			t := packed_type(a[0], vm.prog)
			vm_raise(vm, "cannot mutate inline packed struct '%s' in place via TypeField.set(); replaced() gives a changed copy", t.name if t != nil else "?")
			return {}
		}
		field_store(vm, a[0], a[1], a[2])
		return {}
	})
	vm_bind(vm, "__field_replaced", proc(vm: ^VM, a: []Value) -> Value {
		out := clone_value(a[0])
		return field_store(vm, out, a[1], a[2])
	})
}
