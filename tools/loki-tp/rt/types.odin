// Work driven by type descriptions: printing, comparing, copying.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"

//---
// The generated code knows every type when it is compiled, but some operations
// work on any value: print, a query's `distinct`, sending a message. They walk
// the value with a description of its type. _loki_types has one per type of the
// program (kind .Void: the program doesn't use it).

// In the order of loki.Type_Kind.
Loki_Kind :: enum u8 { Void, Null, Int, Float, Bool, String, Slice, Fixed_Array, Struct, Interface, Enum, Map, Func, Queue, Rune, Binary, Type, Result, Table }

Loki_Field :: struct {
	name: string,
	type: int,
	off:  uintptr,
}

Loki_Type :: struct {
	kind:     Loki_Kind,
	unsigned: bool,
	is_value: bool,       // a struct, not a class
	index:    int,
	name:     string,
	name_of:  proc(v: i64) -> string, // enums
	size:     int,        // of a variable of this type
	obj_size: int,        // classes: of the object
	elem:     int,
	key:      int,
	n:        int,        // fixed arrays: how many
	fields:   []Loki_Field,
	ops:      Loki_Map_Ops,
}

Loki_Map_Ops :: struct {
	make: proc() -> rawptr,
	put:  proc(m, k, v: rawptr),
	next: proc(m: rawptr, cur: ^int) -> (k, v: rawptr),
	clear: proc(m: rawptr),
}

// What a function value can be: found by its procedure.
Loki_Fn :: struct {
	call:  rawptr,
	name:  string,
	index: int,          // the script function, or -1 for an adapter
	type_: int,          // its type
	env:   Loki_Env_Kind,
	size:  int,          // of the captures
	type:  int,          // Receiver, Receiver_Value: its type
	caps:  []Loki_Field, // Captures
}
Loki_Env_Kind :: enum u8 { None, Captures, Receiver, Receiver_Value }

Loki_Raw_Slice :: struct {
	buf: ^runtime.Raw_Dynamic_Array,
	lo:  int,
	hi:  int,
}
Loki_Raw_Fn :: struct {
	call: rawptr,
	env:  rawptr,
}

_loki_type :: proc(tid: int) -> ^Loki_Type {
	t := &_loki_types[tid]
	if t.kind == .Void && tid != 0 {
		fmt.eprintf("runtime error: a type of the script that nothing in it uses (number %d) isn't in the compiled program\n", tid)
		_loki_exit(1)
	}
	return t
}

// Values that are a pointer themselves; see Loki_Any.
_loki_is_direct :: proc(t: ^Loki_Type) -> bool {
	return t.kind == .Struct && !t.is_value || t.kind == .Map || t.kind == .Queue || t.kind == .Type
}

// The value in an interface: its type and where it is stored.
_loki_unbox :: #force_inline proc(a: ^Loki_Any) -> (t: ^Loki_Type, p: rawptr) {
	if a.ptr == nil do return nil, nil
	t = _loki_type(a.tid)
	return t, rawptr(&a.ptr) if _loki_is_direct(t) else a.ptr
}

_loki_box_any :: proc(t: ^Loki_Type, p: rawptr) -> Loki_Any {
	if t.kind == .Interface do return (^Loki_Any)(p)^
	if _loki_is_direct(t) do return _loki_box_ref(t.index, (^rawptr)(p)^)
	if t.kind == .Func && (^Loki_Raw_Fn)(p).call == nil do return {}
	tid := t.index
	#partial switch t.kind { // numbers in an Any are always the widest
	case .Enum, .Rune:
		return _loki_box(t.index, _loki_int(t, p))
	case .Int:
		return _loki_box(LOKI_T_U64, u64(_loki_int(t, p))) if t.unsigned else _loki_box(LOKI_T_INT, _loki_int(t, p))
	case .Float:
		return _loki_box(LOKI_T_FLOAT, _loki_float(t, p))
	}
	q := _loki_new(t.size)
	mem.copy(q, p, t.size)
	return {tid, q}
}

// An int, an enum or a rune.
_loki_is_whole :: proc(tid: int) -> bool {
	#partial switch _loki_types[tid].kind {
	case .Int, .Enum, .Rune: return true
	}
	return false
}

_loki_new :: proc(size: int) -> rawptr {
	p, _ := mem.alloc(max(size, 1), 16)
	return p
}

_loki_int :: proc(t: ^Loki_Type, p: rawptr) -> i64 {
	switch t.size {
	case 1: return i64((^u8)(p)^) if t.unsigned else i64((^i8)(p)^)
	case 2: return i64((^u16)(p)^) if t.unsigned else i64((^i16)(p)^)
	case 4: return i64((^u32)(p)^) if t.unsigned else i64((^i32)(p)^)
	}
	return (^i64)(p)^
}
_loki_int_set :: proc(t: ^Loki_Type, p: rawptr, x: i64) {
	switch t.size {
	case 1: (^u8)(p)^ = u8(x)
	case 2: (^u16)(p)^ = u16(x)
	case 4: (^u32)(p)^ = u32(x)
	case:   (^i64)(p)^ = x
	}
}
_loki_float :: proc(t: ^Loki_Type, p: rawptr) -> f64 {
	return f64((^f32)(p)^) if t.size == 4 else (^f64)(p)^
}

_loki_type_of :: proc(a: Loki_Any) -> ^Loki_Type {
	if a.ptr == nil do return nil
	t := _loki_type(a.tid)
	if t.kind != .Func do return t
	// what the function takes, whatever the variable was declared as
	info := _loki_fn_inner((^Loki_Raw_Fn)(a.ptr))
	return _loki_type(info.type_) if info != nil else nil
}

// The function itself, not one that loki-tp put in front of it (see emit_adapters).
_loki_fn_inner :: proc(f: ^Loki_Raw_Fn) -> ^Loki_Fn {
	info := _loki_fn_info(f.call)
	if info != nil && info.index < 0 do return _loki_fn_inner((^Loki_Raw_Fn)(f.env))
	return info
}

_loki_fn_info :: proc(call: rawptr) -> ^Loki_Fn {
	if call == nil do return nil // the table ends with an empty entry
	for &f in _loki_fns do if f.call == call do return &f
	return nil
}

_loki_at :: #force_inline proc(p: rawptr, off: int) -> rawptr {
	return rawptr(uintptr(p) + uintptr(off))
}

// --- Printing ---

_loki_write_float :: proc(b: ^strings.Builder, f: f64) {
	s := fmt.tprintf("%.6f", f)
	if strings.contains_rune(s, 'e') || strings.contains(s, "Inf") || strings.contains(s, "NaN") {
		strings.write_string(b, s)
		return
	}
	end := len(s)
	for end > 0 && s[end - 1] == '0' do end -= 1
	if end > 0 && s[end - 1] == '.' do end += 1 // keep one zero: "1.0"
	strings.write_string(b, s[:end])
}

_loki_write :: proc(b: ^strings.Builder, t: ^Loki_Type, p: rawptr, quote := false, depth := 0) {
	if depth > 6 {
		strings.write_string(b, "...")
		return
	}
	switch t.kind {
	case .Void, .Null: strings.write_string(b, "null")
	case .Enum: strings.write_string(b, t.name_of((^i64)(p)^))
	case .Rune:
		if quote do strings.write_byte(b, '\'')
		strings.write_rune(b, rune((^i64)(p)^))
		if quote do strings.write_byte(b, '\'')
	case .Int:
		if t.unsigned do strings.write_u64(b, u64(_loki_int(t, p)))
		else do strings.write_i64(b, _loki_int(t, p))
	case .Float: _loki_write_float(b, _loki_float(t, p))
	case .Bool:  strings.write_string(b, "true" if (^bool)(p)^ else "false")
	case .String:
		if quote do strings.write_byte(b, '"')
		strings.write_string(b, (^string)(p)^)
		if quote do strings.write_byte(b, '"')
	case .Binary:
		data := (^string)(p)^
		fmt.sbprintf(b, "<binary %d:", len(data))
		for i in 0 ..< min(len(data), 16) do fmt.sbprintf(b, " %02x", data[i])
		strings.write_string(b, " ...>" if len(data) > 16 else ">")
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		e := _loki_type(t.elem)
		strings.write_byte(b, '[')
		for i in s.lo ..< s.hi {
			if i > s.lo do strings.write_string(b, ", ")
			_loki_write(b, e, _loki_at(s.buf.data, i * e.size), true, depth + 1)
		}
		strings.write_byte(b, ']')
	case .Fixed_Array:
		e := _loki_type(t.elem)
		strings.write_byte(b, '[')
		for i in 0 ..< t.n {
			if i > 0 do strings.write_string(b, ", ")
			_loki_write(b, e, _loki_at(p, i * e.size), true, depth + 1)
		}
		strings.write_byte(b, ']')
	case .Struct, .Table:
		p := p
		if !t.is_value do p = (^rawptr)(p)^
		if p == nil {
			strings.write_string(b, "null")
			return
		}
		strings.write_string(b, t.name)
		strings.write_byte(b, '{')
		for f, i in t.fields {
			if i > 0 do strings.write_string(b, ", ")
			strings.write_byte(b, '.')
			strings.write_string(b, f.name)
			strings.write_string(b, " = ")
			_loki_write(b, _loki_type(f.type), _loki_at(p, int(f.off)), true, depth + 1)
		}
		strings.write_byte(b, '}')
	case .Interface:
		et, ep := _loki_unbox((^Loki_Any)(p))
		if et == nil do strings.write_string(b, "null")
		else do _loki_write(b, et, ep, quote, depth)
	case .Map:
		m := (^rawptr)(p)^
		kt, vt := _loki_type(t.key), _loki_type(t.elem)
		strings.write_byte(b, '{')
		cur, n := 0, 0
		for m != nil {
			k, v := t.ops.next(m, &cur)
			if k == nil do break
			if n > 0 do strings.write_string(b, ", ")
			n += 1
			_loki_write(b, kt, k, true, depth + 1)
			strings.write_string(b, ": ")
			_loki_write(b, vt, v, true, depth + 1)
		}
		strings.write_byte(b, '}')
	case .Func:
		f := _loki_fn_inner((^Loki_Raw_Fn)(p))
		if f == nil do strings.write_string(b, "null")
		else do fmt.sbprintf(b, "<function %s>", f.name)
	case .Queue:
		strings.write_string(b, "<MessageQueue>" if (^rawptr)(p)^ != nil else "null")
	case .Type:
		x := (^^Loki_Type)(p)^
		strings.write_string(b, x.name if x != nil else "null")
	case .Result:
		strings.write_string(b, "error")
	}
}

_loki_print :: proc(args: ..Loki_Any) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	b := strings.builder_make(context.temp_allocator)
	for a, i in args {
		if i > 0 do strings.write_byte(&b, ' ')
		_loki_write(&b, &_loki_types[a.tid], a.ptr)
	}
	strings.write_byte(&b, '\n')
	fmt.print(strings.to_string(b))
}

_loki_to_str :: proc(tid: int, p: rawptr) -> string {
	b := strings.builder_make()
	_loki_write(&b, &_loki_types[tid], p)
	return strings.to_string(b)
}

_loki_any_to_str :: proc(at: int, a: Loki_Any) -> string {
	a := a
	t, p := _loki_unbox(&a)
	if t == nil do return "null"
	if t.kind == .Binary do return _loki_bin_to_str(at, (^Loki_Bin)(p)^)
	return _loki_to_str(t.index, p)
}

// How to write one value: [<|^|>|-|+|0]* [width] [.digits] [d|x|X|f|%|s|v]
_Loki_Format_Spec :: struct {
	align:      u8,   // '<', '^', '>', or 0: text to the left, numbers to the right
	zero, plus: bool,
	width:      int,  // in characters
	prec:       int,  // -1: not given
	kind:       u8,
}

_loki_parse_format_spec :: proc(spec: string) -> (f: _Loki_Format_Spec, ok: bool) {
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
_loki_write_padded :: proc(b: ^strings.Builder, text: string, f: _Loki_Format_Spec, number: bool) {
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

// format(): `{}`, `{:.2f}`, `{:03d}`, `{:<8}` and `%s`, `%d`, `%.2f`, `%x`, `%v`.
_loki_format :: proc(tmpl: string, args: ..Loki_Any) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	b := strings.builder_make()
	write_spec :: proc(b: ^strings.Builder, a: Loki_Any, spec: string) {
		a := a
		t, p := &_loki_types[a.tid], a.ptr
		if t.kind == .Interface do t, p = _loki_unbox((^Loki_Any)(p))
		f, ok := _loki_parse_format_spec(spec)
		if t == nil {
			strings.write_string(b, "null")
			return
		}
		if spec == "" || !ok {
			_loki_write(b, t, p)
			return
		}
		text := strings.builder_make(context.temp_allocator)
		is_float := t.kind == .Float
		number := is_float || t.kind == .Int || (t.kind == .Enum || t.kind == .Rune) && f.kind != 0 && f.kind != 's' && f.kind != 'v'
		if number {
			whole := i64(_loki_float(t, p)) if is_float else _loki_int(t, p)
			real := _loki_float(t, p) if is_float else f64(u64(whole)) if t.unsigned else f64(whole)
			switch f.kind {
			case 'x', 'X', 'd':
				verb := "%x" if f.kind == 'x' else "%X" if f.kind == 'X' else "%d"
				if t.unsigned do fmt.sbprintf(&text, verb, u64(whole))
				else do fmt.sbprintf(&text, verb, whole)
			case 'f':
				if f.prec >= 0 do fmt.sbprintf(&text, "%.*f", f.prec, real)
				else do fmt.sbprintf(&text, "%f", real)
			case '%':
				fmt.sbprintf(&text, "%.*f", max(f.prec, 0), real * 100)
				strings.write_byte(&text, '%')
			case:
				if f.prec >= 0 && is_float do fmt.sbprintf(&text, "%.*f", f.prec, real)
				else do _loki_write(&text, t, p)
			}
		} else {
			_loki_write(&text, t, p)
		}
		_loki_write_padded(b, strings.to_string(text), f, number)
	}
	ai, i, n := 0, 0, len(tmpl)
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
				if ai < len(args) {
					write_spec(&b, args[ai], tmpl[i + 1 : k + 1])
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

// --- Comparing ---

// deep: classes by what is in them (queries); otherwise by identity.
_loki_eq :: proc(t: ^Loki_Type, a, b: rawptr, deep := false) -> bool {
	switch t.kind {
	case .Void, .Null: return true
	case .Int, .Enum, .Rune: return _loki_int(t, a) == _loki_int(t, b)
	case .Float:
		x, y := _loki_float(t, a), _loki_float(t, b)
		return x == y || deep && x != x && y != y
	case .Bool: return (^bool)(a)^ == (^bool)(b)^
	case .String, .Binary: return (^string)(a)^ == (^string)(b)^
	case .Slice: return (^Loki_Raw_Slice)(a)^ == (^Loki_Raw_Slice)(b)^
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do if !_loki_eq(e, _loki_at(a, i * e.size), _loki_at(b, i * e.size), deep) do return false
		return true
	case .Struct, .Table:
		a, b := a, b
		if !t.is_value {
			a, b = (^rawptr)(a)^, (^rawptr)(b)^
			if a == b do return true
			if !deep || a == nil || b == nil do return false
		}
		for f in t.fields do if !_loki_eq(_loki_type(f.type), _loki_at(a, int(f.off)), _loki_at(b, int(f.off)), deep) do return false
		return true
	case .Interface: return _loki_any_eq((^Loki_Any)(a)^, (^Loki_Any)(b)^, deep)
	case .Func: return (^Loki_Raw_Fn)(a)^ == (^Loki_Raw_Fn)(b)^
	case .Map, .Queue, .Type, .Result: return (^rawptr)(a)^ == (^rawptr)(b)^
	}
	return false
}

_loki_any_eq :: proc(a, b: Loki_Any, deep := false) -> bool {
	a, b := a, b
	if a.ptr == nil || b.ptr == nil do return a.ptr == b.ptr
	if a.tid != b.tid do return false
	if a.ptr == b.ptr do return true
	t, p := _loki_unbox(&a)
	_, q := _loki_unbox(&b)
	return _loki_eq(t, p, q, deep)
}

_loki_hash :: proc(t: ^Loki_Type, p: rawptr) -> u64 {
	mix :: proc(x: u64) -> u64 {
		x := x
		x = (x ~ x >> 30) * 0xbf58476d1ce4e5b9
		x = (x ~ x >> 27) * 0x94d049bb133111eb
		return x ~ x >> 31
	}
	both :: proc(h, x: u64) -> u64 { return h ~ (x + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2)) }
	switch t.kind {
	case .Void, .Null: return 1
	case .Int, .Enum, .Rune: return mix(u64(_loki_int(t, p)))
	case .Float:
		f := _loki_float(t, p)
		if f == 0 do f = 0 // -0.0
		if f != f do return 2
		return mix(transmute(u64)f)
	case .Bool: return mix(u64((^bool)(p)^))
	case .String, .Binary:
		h: u64 = 0xcbf29ce484222325
		for c in transmute([]u8)(^string)(p)^ do h = (h ~ u64(c)) * 0x100000001b3
		return h
	case .Fixed_Array:
		h: u64 = 3
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do h = both(h, _loki_hash(e, _loki_at(p, i * e.size)))
		return h
	case .Struct, .Table:
		p := p
		if !t.is_value do p = (^rawptr)(p)^
		if p == nil do return 4
		h: u64 = 5
		for f in t.fields do h = both(h, _loki_hash(_loki_type(f.type), _loki_at(p, int(f.off))))
		return h
	case .Interface:
		et, ep := _loki_unbox((^Loki_Any)(p))
		return _loki_hash(et, ep) if et != nil else 6
	case .Slice: return mix(u64(uintptr((^Loki_Raw_Slice)(p).buf)))
	case .Map, .Func, .Queue, .Type, .Result: return mix(u64(uintptr((^rawptr)(p)^)))
	}
	return 0
}

// For `order`: null first; what has no order is equal.
_loki_cmp :: proc(t: ^Loki_Type, a, b: rawptr) -> int {
	#partial switch t.kind {
	case .Int, .Enum, .Rune:
		x, y := _loki_int(t, a), _loki_int(t, b)
		if t.unsigned do return int(u64(x) > u64(y)) - int(u64(x) < u64(y))
		return int(x > y) - int(x < y)
	case .Float:
		x, y := _loki_float(t, a), _loki_float(t, b)
		return int(x > y) - int(x < y)
	case .Bool: return int((^bool)(a)^) - int((^bool)(b)^)
	case .String, .Binary: return strings.compare((^string)(a)^, (^string)(b)^)
	case .Interface:
		x, y := (^Loki_Any)(a), (^Loki_Any)(b)
		if x.ptr == nil || y.ptr == nil do return int(x.ptr != nil) - int(y.ptr != nil)
		if x.tid != y.tid do return 0
		et, p := _loki_unbox(x)
		_, q := _loki_unbox(y)
		return _loki_cmp(et, p, q)
	case .Struct:
		if !t.is_value do return int((^rawptr)(a)^ != nil) - int((^rawptr)(b)^ != nil)
	}
	return 0
}

// clone() of an interface value: a copy one level deep.
_loki_clone_any :: proc(a: Loki_Any) -> Loki_Any {
	a := a
	t, p := _loki_unbox(&a)
	if t == nil do return a
	#partial switch t.kind {
	case .Struct:
		if t.is_value do return a
		obj := _loki_new(t.obj_size)
		mem.copy(obj, a.ptr, t.obj_size)
		return {a.tid, obj}
	case .Map:
		m := t.ops.make()
		cur := 0
		for {
			k, v := t.ops.next(a.ptr, &cur)
			if k == nil do break
			t.ops.put(m, k, v)
		}
		return {a.tid, m}
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		n, size := s.hi - s.lo, _loki_type(t.elem).size
		if n == 0 do return a
		buf := new(runtime.Raw_Dynamic_Array)
		buf^ = {_loki_new(n * size), n, n, context.allocator}
		mem.copy(buf.data, _loki_at(s.buf.data, s.lo * size), n * size)
		return _loki_box(a.tid, Loki_Raw_Slice{buf, 0, n})
	}
	return a
}

// Stable order of n rows by cmp(data, a, b).
_loki_order :: proc(n: int, data: rawptr, cmp: proc(data: rawptr, a, b: int) -> int) -> []int {
	arr, tmp := make([]int, n), make([]int, n)
	for &x, i in arr do x = i
	for width := 1; width < n; width *= 2 {
		for left := 0; left < n; left += 2 * width {
			mid := min(left + width, n)
			right := min(left + 2 * width, n)
			i, j := left, mid
			for k in left ..< right {
				if j >= right || i < mid && cmp(data, arr[j], arr[i]) >= 0 {
					tmp[k] = arr[i]; i += 1
				} else {
					tmp[k] = arr[j]; j += 1
				}
			}
		}
		arr, tmp = tmp, arr
	}
	return arr
}

// The rows of a query stage by their key, for group, distinct and set operations.
Loki_Key_Set :: struct($K: typeid) {
	keys:  [dynamic]K,
	index: map[u64][dynamic]int,
}
_loki_key_find :: proc(s: ^Loki_Key_Set($K), t: ^Loki_Type, k: K) -> (at: int, h: u64) {
	k := k
	h = _loki_hash(t, &k)
	for i in s.index[h] do if _loki_eq(t, &s.keys[i], &k, true) do return i, h
	return -1, h
}
_loki_key_add :: proc(s: ^Loki_Key_Set($K), t: ^Loki_Type, k: K) -> (at: int, added: bool) {
	i, h := _loki_key_find(s, t, k)
	if i >= 0 do return i, false
	append(&s.keys, k)
	l := s.index[h]
	append(&l, len(s.keys) - 1)
	s.index[h] = l
	return len(s.keys) - 1, true
}

_loki_map_ops :: proc "contextless" ($K, $V: typeid) -> Loki_Map_Ops {
	return {
		make = proc() -> rawptr { return _loki_map_new(K, V) },
		put = proc(m, k, v: rawptr) { _loki_map_set(0, (^Loki_Map(K, V))(m), (^K)(k)^, (^V)(v)^) },
		next = proc(m: rawptr, cur: ^int) -> (k, v: rawptr) {
			m := (^Loki_Map(K, V))(m)
			for cur^ < len(m.entries) {
				e := &m.entries[cur^]
				cur^ += 1
				if e.alive do return &e.key, &e.val
			}
			return nil, nil
		},
		clear = proc(m: rawptr) { _loki_map_clear((^Loki_Map(K, V))(m)) },
	}
}
