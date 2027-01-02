package loki

import "core:fmt"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// loki:json and loki:pack - saving any value, guided by its type
// ---------------------------------------------------------------------------
//
// Both write the same model in two formats: JSON text, and MessagePack
// (msgpack.org). The bytes are the same on every platform: numbers are put
// together with shifts, so the machine's byte order never shows; floats are
// exact in both; and fields and enum members go by name, not by position.
//
// Encoding walks a Value along its static type. Decoding first reads the
// format into a tree of Data_Nodes, then builds the wanted type from it, so
// the rules and the error messages exist once.

JSON_MODULE :: `
// loki:json - any value as JSON text, and back.
//
//     import "loki:json";
//     string text = json.encode(player);
//     Any v = json.decode(text, type_of(Player)) catch (e) {
//         print(e.message);                    // "bag[1].weight: expected ..."
//         return;
//     };
//     player = Player(v);
//
// What can't be saved at all (a function, an object that contains itself) is
// a mistake in the script, so encode stops it with a runtime error. Bad input
// is not: decode and read return it as the error .Invalid.
import "io";

// For reading JSON without a struct for it: decode(text, null) gives these,
// and int, float, string, bool or null.
alias Object = map[string]Any;
alias Array = Any[];

extern string encode(Any v);                   // on one line
extern string encode_pretty(Any v);            // indented, for people
extern Any! decode(string text, Type t);       // t null: whatever is there

// One value as the rest of a stream. To send several, send lines instead:
// encode() never contains a line break.
void! write(io.BinaryIO to, Any v) { return to.write(binary(encode(v))); }

Any! read(io.BinaryIO from, Type t) {
    binary all = try io.read_all(from);
    if (!is_utf8(all)) return error(.Invalid, "not UTF-8 text");
    return decode(string(all), t);
}
`

PACK_MODULE :: `
// loki:pack - any value as compact binary (MessagePack), and back.
//
//     import "loki:pack";
//     try pack.write(file, player);             // any io.BinaryIO
//     player = Player(try pack.read(file, type_of(Player)));
//
// write() puts the length in front (4 bytes, highest first), so any number of
// values can follow each other in a file or over a socket. encode() is plain
// MessagePack, as other languages read and write it.
import "io";

alias Object = map[string]Any;
alias Array = Any[];

int max_size = 268435456;    // read() refuses anything longer

extern binary encode(Any v);
extern Any! decode(binary data, Type t);       // t null: whatever is there

void! write(io.BinaryIO to, Any v) {
    binary body = encode(v);
    int n = body.len;
    return to.write(binary([(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255]) + body);
}

// The next value. The error .End if the stream ended and there is none.
Any! read(io.BinaryIO from, Type t) {
    binary head = try take(from, 4);
    if (head.len == 0) return error(.End, "there are no more values");
    if (head.len < 4) return error(.Invalid, "cut off");
    int size = (head[0] << 24) | (head[1] << 16) | (head[2] << 8) | head[3];
    if (size > max_size) return error(.Invalid, "too large: " + string(size) + " bytes");
    binary body = try take(from, size);
    if (body.len < size) return error(.Invalid, "cut off");
    return decode(body, t);
}

// Exactly count bytes, however they arrive; fewer if the stream ends.
binary! take(io.BinaryIO from, int count) {
    binary[] parts;
    while (count > 0) {
        binary part = try from.read(count);
        if (part.len == 0) break;
        parts.push(part);
        count -= part.len;
    }
    return io.join(parts);
}
`

@(private) MAX_DATA_DEPTH :: 256 // also what stops an object that contains itself

@(private) Data_Format :: enum { Json, Pack, Toml }

// Is it declared by a library module ("fs.LocalFile")? Such structs often
// stand for something outside the script, so data may not create them by name.
@(private)
is_library_type :: proc(prog: ^Program, t: ^Type) -> bool {
	dot := strings.index_byte(t.name, '.')
	return dot > 0 && prog.library_keys[t.name[:dot]]
}

// Fields that hold code or channels are left out, and keep their default on loading.
@(private)
is_saved_field :: proc(t: ^Type) -> bool { return t.kind != .Func && t.kind != .Queue }

// ---------------------------------------------------------------------------
// Encoding
// ---------------------------------------------------------------------------

@(private)
Encoder :: struct {
	prog:   ^Program,
	format: Data_Format,
	pretty: bool,
	b:      strings.Builder,
	depth:  int,
	err:    string,
	path:   string, // where err is, built on the way out
}

@(private)
enc_fail :: proc(e: ^Encoder, format: string, args: ..any) -> bool {
	e.err = fmt.tprintf(format, ..args)
	return false
}

// `t` is the static type; it tells enums and runes from ints.
@(private)
enc_value :: proc(e: ^Encoder, v: Value, t: ^Type) -> bool {
	if e.depth >= MAX_DATA_DEPTH do return enc_fail(e, "nested more than %d deep (does it contain itself?)", MAX_DATA_DEPTH)
	e.depth += 1
	defer e.depth -= 1

	t := t
	tagged := false
	if v.kind == .Nil {
		enc_null(e)
		return true
	}
	if t.kind == .Interface {
		// Only the value knows its type: a struct says its name.
		t = type_of_value(e.prog, v)
		if t == nil do return enc_fail(e, "a function can't be saved")
		if t.kind == .Struct || t.kind == .Union {
			tagged = true
			if is_library_type(e.prog, t) do return enc_fail(e, "a '%s' belongs to a library and can't be saved through an interface", t.name)
		}
	}

	switch t.kind {
	case .Int:
		if v.kind == .UInt do enc_uint(e, v.uv)
		else do enc_int(e, v.i)
	case .Float:  enc_float(e, v.f)
	case .Bool:   enc_bool(e, v.b)
	case .String: enc_str(e, str_view(v))
	case .Binary: enc_bin(e, as_bytes(v))
	case .Type:   enc_str(e, type_name(v.type))
	case .Rune:
		buf, w := utf8.encode_rune(rune(v.i))
		enc_str(e, string(buf[:w]))
	case .Enum:
		if name, ok := enum_name(t, v.i); ok {
			enc_str(e, name)
		} else {
			enc_int(e, v.i)
		}
	case .Union:
		so := (^Struct_Obj)(v.obj)
		vi := int(so.fields[0].i)
		if vi < 0 || vi >= len(t.union_variants) do return enc_fail(e, "invalid active variant for union '%s'", t.name)
		variant := t.union_variants[vi]
		n := 2 + (1 if tagged else 0)
		enc_open(e, n, true)
		i := 0
		if tagged {
			enc_item(e, i)
			i += 1
			enc_key(e, "$type")
			enc_str(e, t.name)
		}
		enc_item(e, i)
		enc_key(e, "$variant")
		enc_str(e, variant.name)
		i += 1
		enc_item(e, i)
		enc_key(e, "$payload")
		payload := so.fields[1]
		retain(payload)
		ok := enc_value(e, payload, variant.payload)
		release(payload)
		if !ok {
			e.path = fmt.tprintf(".%s%s", variant.name, e.path)
			return false
		}
		enc_close(e, n, true)
	case .Fixed_Array:
		n := t.array_len
		enc_open(e, n, false)
		for i in 0 ..< n {
			enc_item(e, i)
			item := fixed_array_get(v, i, e.prog)
			ok := enc_value(e, item, t.elem)
			release(item)
			if !ok {
				e.path = fmt.tprintf("[%d]%s", i, e.path)
				return false
			}
		}
		enc_close(e, n, false)
	case .Slice:
		n := slice_len(v)
		enc_open(e, n, false)
		for i in 0 ..< n {
			enc_item(e, i)
			item := slice_get(v, i)
			ok := enc_value(e, item, t.elem)
			release(item)
			if !ok {
				e.path = fmt.tprintf("[%d]%s", i, e.path)
				return false
			}
		}
		enc_close(e, n, false)
	case .Map:
		n := map_count(v)
		enc_open(e, n, true)
		cursor, i := 0, 0
		for k, x in map_iterate(v, &cursor) {
			enc_item(e, i)
			i += 1
			enc_map_key(e, k, t.key)
			if !enc_value(e, x, t.elem) {
				buf: [32]u8
				e.path = fmt.tprintf("[%s]%s", key_text(k, t.key, buf[:]), e.path)
				return false
			}
		}
		enc_close(e, n, true)
	case .Struct:
		n := 1 if tagged else 0
		for f in t.fields do if is_saved_field(f.type) && !field_skipped(f) do n += 1
		enc_open(e, n, true)
		i := 0
		if tagged {
			enc_item(e, i)
			i += 1
			enc_key(e, "$type")
			enc_str(e, t.name)
		}
		for f, fi in t.fields {
			if !is_saved_field(f.type) || field_skipped(f) do continue
			enc_item(e, i)
			i += 1
			enc_key(e, field_wire_name(f))
			fv := struct_get_index(v, fi)
			ok := enc_value(e, fv, f.type)
			release(fv)
			if !ok {
				e.path = fmt.tprintf(".%s%s", f.name, e.path)
				return false
			}
		}
		enc_close(e, n, true)
	case .Func:
		return enc_fail(e, "a function can't be saved")
	case .Queue:
		return enc_fail(e, "a MessageQueue can't be saved")
	case .Void, .Null, .Interface, .Result, .Table:
		return enc_fail(e, "'%s' can't be saved", type_name(t))
	}
	return true
}

@(private)
enum_name :: proc(t: ^Type, v: i64) -> (string, bool) {
	for x, i in t.enum_vals {
		if x == v do return t.enum_names[i], true
	}
	return "", false
}

// A map key as text; `buf` (32 bytes) may back the result.
@(private)
key_text :: proc(k: Value, t: ^Type, buf: []u8) -> string {
	#partial switch t.kind {
	case .String: return str_view(k)
	case .Bool:   return "true" if k.b else "false"
	case .Rune:
		r, w := utf8.encode_rune(rune(k.i))
		copy(buf, r[:w])
		return string(buf[:w])
	case .Enum:
		if name, ok := enum_name(t, k.i); ok do return name
	}
	if k.kind == .UInt do return strconv.write_uint(buf, k.uv, 10)
	return strconv.write_int(buf, k.i, 10)
}

// MessagePack maps can have int and bool keys; JSON keys are always text.
@(private)
enc_map_key :: proc(e: ^Encoder, k: Value, t: ^Type) {
	if e.format == .Pack {
		#partial switch t.kind {
		case .Int:
			if k.kind == .UInt do enc_uint(e, k.uv)
			else do enc_int(e, k.i)
			return
		case .Bool:
			enc_bool(e, k.b)
			return
		}
	}
	buf: [32]u8
	enc_key(e, key_text(k, t, buf[:]))
}

@(private)
enc_key :: proc(e: ^Encoder, name: string) {
	enc_str(e, name)
	if e.format == .Json do strings.write_string(&e.b, ": " if e.pretty else ":")
}

@(private)
enc_line :: proc(e: ^Encoder, level: int) {
	strings.write_byte(&e.b, '\n')
	for _ in 0 ..< level do strings.write_string(&e.b, "  ")
}

// Before item i of an array or map.
@(private)
enc_item :: proc(e: ^Encoder, i: int) {
	if e.format != .Json do return
	if i > 0 do strings.write_byte(&e.b, ',')
	if e.pretty do enc_line(e, e.depth)
}

@(private)
enc_open :: proc(e: ^Encoder, n: int, is_map: bool) {
	switch e.format {
	case .Json, .Toml:
		strings.write_byte(&e.b, '{' if is_map else '[')
	case .Pack:
		switch {
		case n < 16:     put_be(e, 0x80 if is_map else 0x90, u64(n), 0)
		case n < 1 << 16: put_be(e, 0xde if is_map else 0xdc, u64(n), 2)
		case:            put_be(e, 0xdf if is_map else 0xdd, u64(n), 4)
		}
	}
}

@(private)
enc_close :: proc(e: ^Encoder, n: int, is_map: bool) {
	if e.format != .Json do return
	if e.pretty && n > 0 do enc_line(e, e.depth - 1)
	strings.write_byte(&e.b, '}' if is_map else ']')
}

// A tag byte, then x in `size` bytes, highest first. With size 0, x is part
// of the tag.
@(private)
put_be :: proc(e: ^Encoder, tag: u8, x: u64, size: uint) {
	if size == 0 {
		strings.write_byte(&e.b, tag | u8(x))
		return
	}
	strings.write_byte(&e.b, tag)
	for i := size; i > 0; i -= 1 do strings.write_byte(&e.b, u8(x >> ((i - 1) * 8)))
}

@(private)
enc_null :: proc(e: ^Encoder) {
	if e.format == .Json {
		strings.write_string(&e.b, "null")
	} else {
		strings.write_byte(&e.b, 0xc0)
	}
}

@(private)
enc_bool :: proc(e: ^Encoder, x: bool) {
	if e.format == .Json {
		strings.write_string(&e.b, "true" if x else "false")
	} else {
		strings.write_byte(&e.b, 0xc3 if x else 0xc2)
	}
}

@(private)
enc_uint :: proc(e: ^Encoder, u: u64) {
	if e.format == .Json {
		buf: [32]u8
		strings.write_string(&e.b, strconv.write_uint(buf[:], u, 10))
		return
	}
	switch {
	case u < 128:     put_be(e, 0x00, u, 0)
	case u < 1 << 8:  put_be(e, 0xcc, u, 1)
	case u < 1 << 16: put_be(e, 0xcd, u, 2)
	case u < 1 << 32: put_be(e, 0xce, u, 4)
	case:             put_be(e, 0xcf, u, 8)
	}
}

@(private)
enc_int :: proc(e: ^Encoder, x: i64) {
	if e.format == .Json {
		buf: [32]u8
		strings.write_string(&e.b, strconv.write_int(buf[:], x, 10))
		return
	}
	u := u64(x)
	switch {
	case x >= 0 && x < 128:       put_be(e, 0x00, u, 0)
	case x >= 0 && x < 1 << 8:    put_be(e, 0xcc, u, 1)
	case x >= 0 && x < 1 << 16:   put_be(e, 0xcd, u, 2)
	case x >= 0 && x < 1 << 32:   put_be(e, 0xce, u, 4)
	case x >= 0:                  put_be(e, 0xcf, u, 8)
	case x >= -32:                strings.write_byte(&e.b, u8(u))
	case x >= -(1 << 7):          put_be(e, 0xd0, u, 1)
	case x >= -(1 << 15):         put_be(e, 0xd1, u, 2)
	case x >= -(1 << 31):         put_be(e, 0xd2, u, 4)
	case:                         put_be(e, 0xd3, u, 8)
	}
}

@(private)
enc_float :: proc(e: ^Encoder, x: f64) {
	if e.format == .Pack {
		bits := transmute(u64)x
		if math.is_nan(x) do bits = 0x7ff8_0000_0000_0000 // one NaN everywhere
		put_be(e, 0xcb, bits, 8)
		return
	}
	// JSON has no numbers for these
	switch {
	case math.is_nan(x):
		strings.write_string(&e.b, `"NaN"`)
		return
	case math.is_inf(x):
		strings.write_string(&e.b, `"Infinity"` if x > 0 else `"-Infinity"`)
		return
	}
	// The shortest digits that read back as exactly x.
	buf: [64]u8
	a := abs(x)
	plain := a == 0 || (a >= 1e-5 && a < 1e15)
	s := strconv.write_float(buf[:], x, 'f' if plain else 'e', -1, 64, {})
	strings.write_string(&e.b, s)
	if strings.index_any(s, ".e") < 0 do strings.write_string(&e.b, ".0") // still a float when read as Any
}

@(private)
enc_str :: proc(e: ^Encoder, s: string) {
	s := s
	fixed := ""
	if !utf8.valid_string(s) { // "\xff" can make these; both formats want UTF-8
		fixed = strings.to_valid_utf8(s, "\uFFFD")
		s = fixed
	}
	defer delete(fixed)

	if e.format == .Pack {
		n := u64(len(s))
		switch {
		case n < 32:      put_be(e, 0xa0, n, 0)
		case n < 1 << 8:  put_be(e, 0xd9, n, 1)
		case n < 1 << 16: put_be(e, 0xda, n, 2)
		case:             put_be(e, 0xdb, n, 4)
		}
		strings.write_string(&e.b, s)
		return
	}
	HEX := "0123456789abcdef"
	strings.write_byte(&e.b, '"')
	start := 0
	for i in 0 ..< len(s) {
		c := s[i]
		if c >= 0x20 && c != '"' && c != '\\' do continue
		strings.write_string(&e.b, s[start:i])
		start = i + 1
		strings.write_byte(&e.b, '\\')
		switch c {
		case '"', '\\': strings.write_byte(&e.b, c)
		case '\n':      strings.write_byte(&e.b, 'n')
		case '\r':      strings.write_byte(&e.b, 'r')
		case '\t':      strings.write_byte(&e.b, 't')
		case:
			strings.write_string(&e.b, "u00")
			strings.write_byte(&e.b, HEX[c >> 4])
			strings.write_byte(&e.b, HEX[c & 15])
		}
	}
	strings.write_string(&e.b, s[start:])
	strings.write_byte(&e.b, '"')
}

@(private) BASE64 :: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

@(private)
enc_bin :: proc(e: ^Encoder, data: []u8) {
	if e.format == .Pack {
		n := u64(len(data))
		switch {
		case n < 1 << 8:  put_be(e, 0xc4, n, 1)
		case n < 1 << 16: put_be(e, 0xc5, n, 2)
		case:             put_be(e, 0xc6, n, 4)
		}
		strings.write_bytes(&e.b, data)
		return
	}
	table := BASE64
	strings.write_byte(&e.b, '"')
	for i := 0; i < len(data); i += 3 {
		n := min(len(data) - i, 3)
		x := u32(data[i]) << 16
		if n > 1 do x |= u32(data[i + 1]) << 8
		if n > 2 do x |= u32(data[i + 2])
		strings.write_byte(&e.b, table[x >> 18])
		strings.write_byte(&e.b, table[(x >> 12) & 63])
		strings.write_byte(&e.b, table[(x >> 6) & 63] if n > 1 else '=')
		strings.write_byte(&e.b, table[x & 63] if n > 2 else '=')
	}
	strings.write_byte(&e.b, '"')
}

@(private)
base64_decode :: proc(s: string, allocator: mem.Allocator) -> ([]u8, bool) {
	s := strings.trim_right(s, "=")
	if len(s) % 4 == 1 do return nil, false
	out := make([dynamic]u8, 0, len(s) / 4 * 3 + 3, allocator)
	acc: u32
	bits: uint
	for c in transmute([]u8)s {
		x: u32
		switch c {
		case 'A' ..= 'Z': x = u32(c - 'A')
		case 'a' ..= 'z': x = u32(c - 'a') + 26
		case '0' ..= '9': x = u32(c - '0') + 52
		case '+', '-':    x = 62 // - and _ are the URL-safe spelling
		case '/', '_':    x = 63
		case:             return nil, false
		}
		acc = acc << 6 | x
		bits += 6
		if bits >= 8 {
			bits -= 8
			append(&out, u8(acc >> bits))
			acc &= 1 << bits - 1
		}
	}
	return out[:], true
}

// ---------------------------------------------------------------------------
// Reading the formats
// ---------------------------------------------------------------------------

@(private)
Node_Type :: enum u8 { Null, Bool, Int, UInt, Float, Str, Bin, Array, Map }

@(private)
Data_Node :: struct {
	type:  Node_Type,
	at:    int, // offset in the input, for error messages
	i:     i64, // Int, Bool
	u:     u64, // UInt: a whole number above max(i64)
	f:     f64,
	big:   bool, // Float: written as a whole number, but too big for 64 bits
	s:     string, // Str, Bin
	items: [dynamic]Data_Node, // Array; Map: key, value, key, value, ...
}

// Everything it allocates goes in an arena that lives for one decode.
@(private)
Decoder :: struct {
	prog:   ^Program,
	format: Data_Format,
	al:     mem.Allocator,
	s:      string,
	i:      int,
	depth:  int,
	err:    string,
	err_at: int,
	path:   string,
}

@(private)
dec_fail :: proc(d: ^Decoder, at: int, format: string, args: ..any) -> bool {
	d.err = fmt.tprintf(format, ..args)
	d.err_at = at
	return false
}

@(private)
json_space :: proc(d: ^Decoder) {
	for d.i < len(d.s) {
		switch d.s[d.i] {
		case ' ', '\t', '\r', '\n': d.i += 1
		case: return
		}
	}
}

@(private)
json_node :: proc(d: ^Decoder) -> (n: Data_Node, ok: bool) {
	if d.depth >= MAX_DATA_DEPTH {
		dec_fail(d, d.i, "nested more than %d deep", MAX_DATA_DEPTH)
		return
	}
	d.depth += 1
	defer d.depth -= 1

	json_space(d)
	n.at = d.i
	if d.i >= len(d.s) {
		dec_fail(d, d.i, "the text ends too early")
		return
	}
	switch c := d.s[d.i]; c {
	case '{', '[':
		close: u8 = '}' if c == '{' else ']'
		n.type = .Map if c == '{' else .Array
		n.items = make([dynamic]Data_Node, d.al)
		d.i += 1
		json_space(d)
		if d.i < len(d.s) && d.s[d.i] == close {
			d.i += 1
			return n, true
		}
		for {
			if c == '{' {
				json_space(d)
				key := Data_Node{type = .Str, at = d.i}
				if d.i >= len(d.s) || d.s[d.i] != '"' {
					dec_fail(d, d.i, "expected a name in quotes")
					return
				}
				key.s = json_string(d) or_return
				append(&n.items, key)
				json_space(d)
				if d.i >= len(d.s) || d.s[d.i] != ':' {
					dec_fail(d, d.i, "expected ':'")
					return
				}
				d.i += 1
			}
			append(&n.items, json_node(d) or_return)
			json_space(d)
			if d.i < len(d.s) && d.s[d.i] == ',' {
				d.i += 1
				continue
			}
			if d.i < len(d.s) && d.s[d.i] == close {
				d.i += 1
				return n, true
			}
			dec_fail(d, d.i, "expected ',' or '%c'", rune(close))
			return
		}
	case '"':
		n.type = .Str
		n.s = json_string(d) or_return
		return n, true
	case '-', '0' ..= '9':
		return json_number(d)
	}
	for word, k in ([3]string{"null", "true", "false"}) {
		if strings.has_prefix(d.s[d.i:], word) {
			d.i += len(word)
			if k > 0 do n.type = .Bool
			n.i = 1 if k == 1 else 0
			return n, true
		}
	}
	dec_fail(d, d.i, "expected a value")
	return
}

@(private)
json_number :: proc(d: ^Decoder) -> (n: Data_Node, ok: bool) {
	digits :: proc(d: ^Decoder) -> int {
		start := d.i
		for d.i < len(d.s) && d.s[d.i] >= '0' && d.s[d.i] <= '9' do d.i += 1
		return d.i - start
	}
	start := d.i
	n.at = start
	neg := d.s[d.i] == '-'
	if neg do d.i += 1
	first := d.i
	count := digits(d)
	if count == 0 || (count > 1 && d.s[first] == '0') {
		dec_fail(d, start, "bad number")
		return
	}
	whole := d.s[first:d.i]
	is_int := true
	if d.i < len(d.s) && d.s[d.i] == '.' {
		is_int = false
		d.i += 1
		if digits(d) == 0 {
			dec_fail(d, start, "bad number")
			return
		}
	}
	if d.i < len(d.s) && (d.s[d.i] == 'e' || d.s[d.i] == 'E') {
		is_int = false
		d.i += 1
		if d.i < len(d.s) && (d.s[d.i] == '+' || d.s[d.i] == '-') do d.i += 1
		if digits(d) == 0 {
			dec_fail(d, start, "bad number")
			return
		}
	}
	if is_int {
		x: u64
		fits := true
		limit := u64(1 << 63) if neg else max(u64)
		for c in transmute([]u8)whole {
			digit := u64(c - '0')
			if x > (limit - digit) / 10 {
				fits = false
				break
			}
			x = x * 10 + digit
		}
		if fits && !neg && x > u64(max(i64)) {
			n.type = .UInt
			n.u = x
			return n, true
		}
		if fits {
			n.type = .Int
			n.i = i64(0 - x) if neg else i64(x)
			return n, true
		}
	}
	f, parsed := strconv.parse_f64(d.s[start:d.i])
	if !parsed || math.is_inf(f) {
		dec_fail(d, start, "the number is out of range")
		return
	}
	n.type = .Float
	n.f = f
	n.big = is_int
	return n, true
}

@(private)
json_string :: proc(d: ^Decoder) -> (s: string, ok: bool) {
	hex4 :: proc(d: ^Decoder, at: int) -> (x: rune, ok: bool) {
		if at + 4 > len(d.s) do return
		for c in transmute([]u8)d.s[at:at + 4] {
			x <<= 4
			switch c {
			case '0' ..= '9': x |= rune(c - '0')
			case 'a' ..= 'f': x |= rune(c - 'a' + 10)
			case 'A' ..= 'F': x |= rune(c - 'A' + 10)
			case: return 0, false
			}
		}
		return x, true
	}

	open := d.i
	d.i += 1
	start := d.i
	b: strings.Builder
	escaped := false
	for d.i < len(d.s) {
		c := d.s[d.i]
		switch {
		case c == '"':
			s = d.s[start:d.i]
			d.i += 1
			if !escaped do return s, true // a view of the input
			strings.write_string(&b, s)
			return strings.to_string(b), true
		case c < 0x20:
			dec_fail(d, d.i, "a line break or control character inside a string")
			return
		case c != '\\':
			d.i += 1
			continue
		}
		if !escaped {
			escaped = true
			b = strings.builder_make(d.al)
		}
		strings.write_string(&b, d.s[start:d.i])
		if d.i + 1 >= len(d.s) do break
		esc := d.s[d.i + 1]
		d.i += 2
		switch esc {
		case '"', '\\', '/': strings.write_byte(&b, esc)
		case 'n': strings.write_byte(&b, '\n')
		case 'r': strings.write_byte(&b, '\r')
		case 't': strings.write_byte(&b, '\t')
		case 'b': strings.write_byte(&b, '\b')
		case 'f': strings.write_byte(&b, '\f')
		case 'u':
			r, good := hex4(d, d.i)
			if !good {
				dec_fail(d, d.i - 2, "bad \\u escape")
				return
			}
			d.i += 4
			if r >= 0xD800 && r < 0xDC00 && strings.has_prefix(d.s[d.i:], "\\u") {
				// the first half of a pair: emoji are written as two escapes
				if low, has := hex4(d, d.i + 2); has && low >= 0xDC00 && low < 0xE000 {
					r = 0x10000 + (r - 0xD800) << 10 + (low - 0xDC00)
					d.i += 6
				}
			}
			if r >= 0xD800 && r < 0xE000 do r = utf8.RUNE_ERROR // half a pair
			strings.write_rune(&b, r)
		case:
			dec_fail(d, d.i - 2, "unknown escape")
			return
		}
		start = d.i
	}
	dec_fail(d, open, "the string has no end")
	return
}

// The next n bytes as a number, highest byte first.
@(private)
pack_be :: proc(d: ^Decoder, n: int) -> (x: u64, ok: bool) {
	if len(d.s) - d.i < n do return 0, dec_fail(d, d.i, "the data ends too early")
	for k in 0 ..< n do x = x << 8 | u64(d.s[d.i + k])
	d.i += n
	return x, true
}

@(private)
pack_node :: proc(d: ^Decoder) -> (n: Data_Node, ok: bool) {
	if d.depth >= MAX_DATA_DEPTH {
		dec_fail(d, d.i, "nested more than %d deep", MAX_DATA_DEPTH)
		return
	}
	d.depth += 1
	defer d.depth -= 1

	n.at = d.i
	tag := u8(pack_be(d, 1) or_return)
	count: u64
	switch tag {
	case 0x00 ..= 0x7f: n.type = .Int; n.i = i64(tag);     return n, true
	case 0xe0 ..= 0xff: n.type = .Int; n.i = i64(i8(tag)); return n, true
	case 0xc0:          return n, true
	case 0xc2, 0xc3:    n.type = .Bool; n.i = i64(tag & 1); return n, true
	case 0xca:
		n.type = .Float
		n.f = f64(transmute(f32)u32(pack_be(d, 4) or_return))
		return n, true
	case 0xcb:
		n.type = .Float
		n.f = transmute(f64)(pack_be(d, 8) or_return)
		return n, true
	case 0xcc ..= 0xcf:
		x := pack_be(d, 1 << (tag - 0xcc)) or_return
		if x > u64(max(i64)) { // doesn't fit an int
			n.type = .UInt
			n.u = x
		} else {
			n.type = .Int
			n.i = i64(x)
		}
		return n, true
	case 0xd0 ..= 0xd3:
		size := 1 << (tag - 0xd0)
		x := pack_be(d, size) or_return
		shift := uint(64 - size * 8)
		n.type = .Int
		n.i = i64(x << shift) >> shift // sign
		return n, true

	case 0xa0 ..= 0xbf: n.type = .Str;   count = u64(tag & 31)
	case 0xd9 ..= 0xdb: n.type = .Str;   count = pack_be(d, 1 << (tag - 0xd9)) or_return
	case 0xc4 ..= 0xc6: n.type = .Bin;   count = pack_be(d, 1 << (tag - 0xc4)) or_return
	case 0x90 ..= 0x9f: n.type = .Array; count = u64(tag & 15)
	case 0xdc, 0xdd:    n.type = .Array; count = pack_be(d, 2 << (tag - 0xdc)) or_return
	case 0x80 ..= 0x8f: n.type = .Map;   count = 2 * u64(tag & 15)
	case 0xde, 0xdf:    n.type = .Map;   count = 2 * (pack_be(d, 2 << (tag - 0xde)) or_return)
	case:
		dec_fail(d, n.at, "unsupported MessagePack type 0x%02x", tag)
		return
	}
	// Every item takes a byte or more, so a wrong count can't reserve much.
	if count > u64(len(d.s) - d.i) {
		dec_fail(d, n.at, "the data ends too early")
		return
	}
	if n.type == .Str || n.type == .Bin {
		n.s = d.s[d.i:d.i + int(count)]
		d.i += int(count)
		if n.type == .Str && !utf8.valid_string(n.s) {
			dec_fail(d, n.at, "a string is not UTF-8")
			return
		}
		return n, true
	}
	n.items = make([dynamic]Data_Node, d.al)
	for _ in 0 ..< count do append(&n.items, pack_node(d) or_return)
	return n, true
}

// ---------------------------------------------------------------------------
// Building values
// ---------------------------------------------------------------------------

@(private)
node_name :: proc(n: ^Data_Node) -> string {
	switch n.type {
	case .Null:  return "null"
	case .Bool:  return "true or false"
	case .Int, .UInt: return "a whole number"
	case .Float: return "a number"
	case .Str:   return "text"
	case .Bin:   return "bytes"
	case .Array: return "a list"
	case .Map:   return "an object"
	}
	return "?"
}

// A number for an int type, or an error if the type can't hold it.
@(private)
dec_int :: proc(d: ^Decoder, n: ^Data_Node, t: ^Type) -> (out: Value, ok: bool) {
	lo, hi := min(i64), u64(max(i64))
	switch t.scalar {
	case .I8:  lo, hi = i64(min(i8)), u64(max(i8))
	case .I16: lo, hi = i64(min(i16)), u64(max(i16))
	case .I32: lo, hi = i64(min(i32)), u64(max(i32))
	case .U8:  lo, hi = 0, u64(max(u8))
	case .U16: lo, hi = 0, u64(max(u16))
	case .U32: lo, hi = 0, u64(max(u32))
	case .U64: lo, hi = 0, max(u64)
	case .None, .Bool, .I64, .F32, .F64:
	}

	neg: i64 // the number, if it's below zero
	pos: u64 // and if it isn't
	fits := true
	#partial switch n.type {
	case .Int:  if n.i < 0 do neg = n.i
	            else do pos = u64(n.i)
	case .UInt: pos = n.u
	case .Float: // 1e3 and 2.0 are whole numbers too
		LIMIT :: 9223372036854775808.0 // 2^63
		switch {
		case n.big:                    fits = false
		case n.f != math.trunc(n.f):   return {}, dec_fail(d, n.at, "expected a '%s', got a number", type_name(t))
		case n.f < -LIMIT || n.f >= 2 * LIMIT: fits = false
		case n.f < 0:                  neg = i64(n.f)
		case:                          pos = u64(n.f)
		}
	case: return {}, dec_fail(d, n.at, "expected a '%s', got %s", type_name(t), node_name(n))
	}
	if !fits || neg < lo || pos > hi do return {}, dec_fail(d, n.at, "the number is out of range for '%s'", type_name(t))
	v := val_int(neg if neg < 0 else i64(pos)) // the same bits, which a u64 reads back
	return narrow_value(v, t.scalar), true
}

@(private)
dec_float :: proc(d: ^Decoder, n: ^Data_Node, f: f64, t: ^Type) -> (out: Value, ok: bool) {
	v := narrow_value(val_float(f), t.scalar)
	if math.is_inf(v.f) && !math.is_inf(f) do return {}, dec_fail(d, n.at, "the number is out of range for '%s'", type_name(t))
	return v, true
}

// An owned value of type `t`, or false with nothing to release.
@(private)
dec_value :: proc(d: ^Decoder, n: ^Data_Node, t: ^Type) -> (out: Value, ok: bool) {
	if t.kind == .Interface do return dec_any(d, n, t)
	if n.type == .Null {
		// some languages write empty lists and maps as null
		if t.kind == .Slice || t.kind == .Map do return zero_value(t), true
		if is_ref_type(t) do return {}, true
	}

	#partial switch t.kind {
	case .Int: return dec_int(d, n, t)
	case .Float:
		#partial switch n.type {
		case .Float: return dec_float(d, n, n.f, t)
		case .Int:   return dec_float(d, n, f64(n.i), t)
		case .UInt:  return dec_float(d, n, f64(n.u), t)
		case .Str:
			switch n.s {
			case "NaN":       return narrow_value(val_float(math.nan_f64()), t.scalar), true
			case "Infinity":  return narrow_value(val_float(math.inf_f64(1)), t.scalar), true
			case "-Infinity": return narrow_value(val_float(math.inf_f64(-1)), t.scalar), true
			}
		}
	case .Bool:
		if n.type == .Bool do return val_bool(n.i != 0), true
	case .String:
		if n.type == .Str do return make_string(n.s), true
	case .Binary:
		if n.type == .Bin do return make_binary(transmute([]u8)n.s), true
		if n.type == .Str {
			if d.format == .Pack do return make_binary(transmute([]u8)n.s), true
			data, good := base64_decode(n.s, d.al)
			if !good do return {}, dec_fail(d, n.at, "not base64")
			return make_binary(data), true
		}
	case .Rune:
		if n.type == .Int do return val_int(n.i), true
		if n.type == .Str {
			r, w := utf8.decode_rune_in_string(n.s)
			if w > 0 && w == len(n.s) do return val_int(i64(r)), true
		}
	case .Enum:
		if n.type == .Int do return val_int(n.i), true
		if n.type == .Str {
			if x, found := enum_value(t, n.s); found do return val_int(x), true
			return {}, dec_fail(d, n.at, "'%s' has no member '%s'", t.name, n.s)
		}
	case .Union:
		if n.type == .Map {
			variant_name := ""
			payload_node: ^Data_Node
			for i := 0; i + 1 < len(n.items); i += 2 {
				key := &n.items[i]
				if key.type != .Str do continue
				if key.s == "$variant" && n.items[i + 1].type == .Str do variant_name = n.items[i + 1].s
				if key.s == "$payload" do payload_node = &n.items[i + 1]
			}
			vi := -1
			for variant, i in t.union_variants {
				if variant.name == variant_name {
					vi = i
					break
				}
			}
			if vi < 0 do return {}, dec_fail(d, n.at, "union '%s' has no variant '%s'", t.name, variant_name)
			if payload_node == nil do return {}, dec_fail(d, n.at, "union '%s.%s' is missing its payload", t.name, variant_name)
			payload, good := dec_value(d, payload_node, t.union_variants[vi].payload)
			if !good {
				d.path = fmt.tprintf(".%s%s", variant_name, d.path)
				return {}, false
			}
			so := new_struct(t)
			so.fields[0] = val_int(i64(vi))
			so.fields[1] = payload
			return val_obj(.Struct, &so.hdr), true
		}
	case .Type:
		if n.type == .Str {
			if x := find_type_named(d.prog, n.s); x != nil do return val_type(x), true
			return {}, dec_fail(d, n.at, "there is no type '%s'", n.s)
		}
	case .Fixed_Array:
		if n.type == .Array {
			if len(n.items) != t.array_len {
				return {}, dec_fail(d, n.at, "expected %d items for '%s', got %d", t.array_len, type_name(t), len(n.items))
			}
			out = zero_value(t)
			for &item, i in n.items {
				x, good := dec_value(d, &item, t.elem)
				if !good {
					d.path = fmt.tprintf("[%d]%s", i, d.path)
					release(out)
					return {}, false
				}
				fixed_array_set_cow(&out, i, x, d.prog)
			}
			return out, true
		}
	case .Slice:
		if n.type == .Array {
			out = new_array(t.elem, 0)
			for &item, i in n.items {
				x, good := dec_value(d, &item, t.elem)
				if !good {
					d.path = fmt.tprintf("[%d]%s", i, d.path)
					release(out)
					return {}, false
				}
				slice_push(&out, x, t.elem)
			}
			return out, true
		}
	case .Map:
		if n.type == .Map {
			out = new_map(t)
			for i := 0; i < len(n.items); i += 2 {
				k, k_ok := dec_key(d, &n.items[i], t.key)
				if !k_ok {
					release(out)
					return {}, false
				}
				x, good := dec_value(d, &n.items[i + 1], t.elem)
				if !good {
					buf: [32]u8
					d.path = fmt.tprintf("[%s]%s", key_text(k, t.key, buf[:]), d.path)
					release(k)
					release(out)
					return {}, false
				}
				map_put((^Map_Obj)(out.obj), k, x)
			}
			return out, true
		}
	case .Struct:
		if n.type == .Map {
			if t.layout == .Inline || t.layout == .Pod {
				out = zero_value(t)
				for i := 0; i < len(n.items); i += 2 {
					key := &n.items[i]
					if key.type != .Str do continue
					fi := field_index_wire(t, key.s)
					if fi < 0 do continue
					x, good := dec_value(d, &n.items[i + 1], t.fields[fi].type)
					if !good {
						d.path = fmt.tprintf(".%s%s", key.s, d.path)
						release(out)
						return {}, false
					}
					struct_set_ptr(&out, t.fields[fi].name, x)
				}
				return out, true
			}
			so := new_struct(t)
			out = val_obj(.Struct, &so.hdr)
			for f, i in t.fields do so.fields[i] = zero_value(f.type)
			for i := 0; i < len(n.items); i += 2 {
				key := &n.items[i]
				if key.type != .Str do continue
				fi := field_index_wire(t, key.s)
				if fi < 0 do continue // from another version or @skip
				x, good := dec_value(d, &n.items[i + 1], t.fields[fi].type)
				if !good {
					d.path = fmt.tprintf(".%s%s", key.s, d.path)
					release(out)
					return {}, false
				}
				old := so.fields[fi]
				so.fields[fi] = x
				release(old)
			}
			return out, true
		}
	}
	return {}, dec_fail(d, n.at, "expected a '%s', got %s", type_name(t), node_name(n))
}

@(private)
field_skipped :: proc(f: Field) -> bool {
	_, ok := field_tag(f, "skip")
	return ok
}

@(private)
field_wire_name :: proc(f: Field) -> string {
	if v, ok := field_tag(f, "rename"); ok && v != "" do return v
	return f.name
}

@(private)
field_index_wire :: proc(t: ^Type, wire: string) -> int {
	for f, i in t.fields {
		if !is_saved_field(f.type) || field_skipped(f) do continue
		if field_wire_name(f) == wire do return i
	}
	return -1
}

@(private)
dec_key :: proc(d: ^Decoder, n: ^Data_Node, t: ^Type) -> (out: Value, ok: bool) {
	if n.type == .Str {
		#partial switch t.kind {
		case .Int:
			num := Decoder{format = .Json, s = n.s}
			if n.s != "" && (n.s[0] == '-' || (n.s[0] >= '0' && n.s[0] <= '9')) {
				if x, good := json_number(&num); good && num.i == len(n.s) && (x.type == .Int || x.type == .UInt || x.big) {
					x.at = n.at
					return dec_int(d, &x, t)
				}
			}
			return {}, dec_fail(d, n.at, "'%s' is not a whole number", n.s)
		case .Bool:
			if n.s == "true" || n.s == "false" do return val_bool(n.s == "true"), true
		case .Enum:
			// a value without a name was written as a number
			if _, found := enum_value(t, n.s); !found {
				if x, good := strconv.parse_i64_of_base(n.s, 10); good do return val_int(x), true
			}
		}
	}
	if n.type == .Null do return {}, dec_fail(d, n.at, "a key can't be null")
	return dec_value(d, n, t)
}

// Where the script says Any or another interface, the data decides. A struct
// was written with its name in "$type".
@(private)
dec_any :: proc(d: ^Decoder, n: ^Data_Node, t: ^Type) -> (out: Value, ok: bool) {
	prog := d.prog
	is_any := len(t.fields) == 0 && len(t.methods) == 0
	if n.type == .Null do return {}, true
	if n.type == .Map {
		for i := 0; i < len(n.items); i += 2 {
			if n.items[i].type != .Str || n.items[i].s != "$type" do continue
			tag := &n.items[i + 1]
			st: ^Type
			if tag.type == .Str do st = prog.type_by_name[tag.s]
			if st != nil && st.kind == .Struct && !is_library_type(prog, st) && satisfies(st, t) {
				return dec_value(d, n, st)
			}
			if !is_any do return {}, dec_fail(d, tag.at, "'%s' is not a '%s'", tag.s, t.name)
			break // someone else's "$type": plain data
		}
	}
	if is_any {
		switch n.type {
		case .Null:  return {}, true
		case .Bool:  return val_bool(n.i != 0), true
		case .Int:   return val_int(n.i), true
		case .UInt:  return val_float(f64(n.u)), true // doesn't fit an int
		case .Float: return val_float(n.f), true
		case .Str:   return make_string(n.s), true
		case .Bin:   return make_binary(transmute([]u8)n.s), true
		case .Array: return dec_value(d, n, prog.slice_types[prog.t_any])
		case .Map:
			mt := prog.map_types[{prog.t_string, prog.t_any}] // the modules declare Object
			out = new_map(mt)
			for i := 0; i < len(n.items); i += 2 {
				key := &n.items[i]
				k: Value
				buf: [32]u8
				#partial switch key.type {
				case .Str:  k = make_string(key.s)
				case .Int:  k = make_string(strconv.write_int(buf[:], key.i, 10))
				case .UInt: k = make_string(strconv.write_uint(buf[:], key.u, 10))
				case .Bool: k = make_string("true" if key.i != 0 else "false")
				case:
					release(out)
					return {}, dec_fail(d, key.at, "%s can't be a key", node_name(key))
				}
				x, good := dec_value(d, &n.items[i + 1], prog.t_any)
				if !good {
					d.path = fmt.tprintf("[%s]%s", str_view(k), d.path)
					release(k)
					release(out)
					return {}, false
				}
				map_put((^Map_Obj)(out.obj), k, x)
			}
			return out, true
		}
	}
	return {}, dec_fail(d, n.at, "expected a '%s' with its \"$type\", got %s", t.name, node_name(n))
}

// ---------------------------------------------------------------------------
// Natives
// ---------------------------------------------------------------------------

// "items[1].name" from ".items[1].name", cut if it's very long.
@(private)
short_path :: proc(path: string) -> string {
	p := strings.trim_prefix(path, ".")
	if len(p) <= 120 do return p
	end := 100
	for end > 0 && p[end] & 0xC0 == 0x80 do end -= 1 // not inside a character
	return fmt.tprintf("%s...", p[:end])
}

@(private)
encode_native :: proc(vm: ^VM, v: Value, format: Data_Format, pretty: bool) -> Value {
	e := Encoder{prog = vm.prog, format = format, pretty = pretty}
	e.b = strings.builder_make()
	defer strings.builder_destroy(&e.b)

	// The outermost value's type is for decode() to say: no "$type".
	t := type_of_value(vm.prog, v)
	if t == nil do t = vm.prog.t_any
	if !enc_value(&e, v, t) {
		path := short_path(e.path)
		vm_raise(vm, "can't encode this value: %s%s%s", path, ": " if path != "" else "", e.err)
		return {}
	}
	if strings.builder_len(e.b) > int(max(i32)) {
		vm_raise(vm, "can't encode this value: it takes more than 2 GB")
		return {}
	}
	if format == .Pack do return make_binary(e.b.buf[:])
	return make_string(strings.to_string(e.b))
}

@(private)
decode_native :: proc(vm: ^VM, input: string, tv: Value, format: Data_Format) -> Value {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return vm_fail(vm, .Failed, "out of memory")
	}
	defer virtual.arena_destroy(&arena)

	d := Decoder{prog = vm.prog, format = format, al = virtual.arena_allocator(&arena), s = input}
	want := tv.type if tv.kind == .Type else vm.prog.t_any
	root: Data_Node
	ok := false
	switch format {
	case .Json, .Toml:
		if strings.has_prefix(input, "\uFEFF") do d.i = 3 // Windows editors add one
		if !utf8.valid_string(input) {
			dec_fail(&d, 0, "not UTF-8 text")
			break
		}
		if format == .Toml {
			root, ok = toml_node(&d)
			break
		}
		root, ok = json_node(&d)
		if ok do json_space(&d)
	case .Pack:
		root, ok = pack_node(&d)
	}
	if ok && d.i < len(input) do ok = dec_fail(&d, d.i, "there is more after the value")
	if ok {
		v: Value
		v, ok = dec_value(&d, &root, want)
		if ok do return v
	}
	path := short_path(d.path)
	where_ := fmt.tprintf("byte %d", d.err_at)
	if format != .Pack do where_ = fmt.tprintf("line %d", 1 + strings.count(input[:min(d.err_at, len(input))], "\n"))
	return vm_fail(vm, .Invalid, "%s%s%s (%s)", path, ": " if path != "" else "", d.err, where_)
}

@(private)
register_serial :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:json", JSON_MODULE)
	vm_add_module(vm, "loki:pack", PACK_MODULE)
	vm_add_module(vm, "loki:toml", TOML_MODULE)

	vm_bind(vm, "json.encode", proc(vm: ^VM, a: []Value) -> Value {
		return encode_native(vm, a[0], .Json, false)
	})
	vm_bind(vm, "json.encode_pretty", proc(vm: ^VM, a: []Value) -> Value {
		return encode_native(vm, a[0], .Json, true)
	})
	vm_bind(vm, "json.decode", proc(vm: ^VM, a: []Value) -> Value {
		return decode_native(vm, str_view(a[0]), a[1], .Json)
	})
	vm_bind(vm, "toml.encode", proc(vm: ^VM, a: []Value) -> Value {
		return toml_encode_native(vm, a[0])
	})
	vm_bind(vm, "toml.decode", proc(vm: ^VM, a: []Value) -> Value {
		return decode_native(vm, str_view(a[0]), a[1], .Toml)
	})
	vm_bind(vm, "pack.encode", proc(vm: ^VM, a: []Value) -> Value {
		return encode_native(vm, a[0], .Pack, false)
	})
	vm_bind(vm, "pack.decode", proc(vm: ^VM, a: []Value) -> Value {
		return decode_native(vm, str_view(a[0]), a[1], .Pack)
	})
}
