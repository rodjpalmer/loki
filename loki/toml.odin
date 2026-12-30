package loki

import "core:fmt"
import "core:math"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// loki:toml - settings files for people (TOML 1.0, toml.io)
// ---------------------------------------------------------------------------
//
// Another format for serial.odin: the text becomes the same Data_Nodes, so types,
// tags and messages work as in loki:json. Writing goes through MessagePack, whose
// nodes say more than JSON's (NaN, bytes).

TOML_MODULE :: `
// loki:toml - settings files for people to write (toml.io), and back.
//
//     import "loki:toml";
//     Settings s = Settings(try toml.decode(text, type_of(Settings)));
//     string text = toml.encode(s);
//
// The whole is always a table: a class, a struct or a map. TOML has no null: a
// field that is null is left out. Dates and times are strings, as they are written.
import "io";

alias Object = map[string]Any;
alias Array = Any[];

extern string encode(Any v);
extern Any! decode(string text, Type t);       // t null: whatever is there

void! write(io.BinaryIO to, Any v) { return to.write(binary(encode(v))); }

Any! read(io.BinaryIO from, Type t) {
    binary all = try io.read_all(from);
    if (!is_utf8(all)) return error(.Invalid, "not UTF-8 text");
    return decode(string(all), t);
}
`

// How a table came to be, in Data_Node.i, which decides what may still be added to it
@(private="file") IMPLICIT :: 0 // only named on the way to another: [a.b] makes a
@(private="file") HEADER   :: 1 // by its own [a]; an array: by [[a]]
@(private="file") DOTTED   :: 2 // by a.b = 1
@(private="file") CLOSED   :: 3 // { ... }

@(private)
toml_node :: proc(d: ^Decoder) -> (root: Data_Node, ok: bool) {
	root = new_table(d, 0, HEADER)
	cur := &root // stays where it is: what holds it only grows at a header
	for {
		toml_blank(d) or_return
		if d.i >= len(d.s) do return root, true
		at := d.i
		if d.s[d.i] == '[' {
			many := strings.has_prefix(d.s[d.i:], "[[")
			d.i += 2 if many else 1
			keys := toml_keys(d) or_return
			if !strings.has_prefix(d.s[d.i:], "]]" if many else "]") {
				return root, dec_fail(d, d.i, "expected '%s'", "]]" if many else "]")
			}
			d.i += 2 if many else 1
			cur = toml_open(d, &root, keys[:], many, at) or_return
		} else {
			toml_pair(d, cur) or_return
		}
		toml_line_end(d) or_return
	}
}

@(private="file")
new_table :: proc(d: ^Decoder, at: int, how: i64) -> Data_Node {
	return Data_Node{type = .Map, at = at, i = how, items = make([dynamic]Data_Node, d.al)}
}

@(private)
find_key :: proc(t: ^Data_Node, key: string) -> ^Data_Node {
	for i := 0; i < len(t.items); i += 2 {
		if t.items[i].s == key do return &t.items[i + 1]
	}
	return nil
}

@(private="file")
add_key :: proc(t: ^Data_Node, key, value: Data_Node) -> ^Data_Node {
	append(&t.items, key, value)
	return &t.items[len(t.items) - 1]
}

// The table of [a.b.c], or a new one in the list [[a.b.c]].
@(private="file")
toml_open :: proc(d: ^Decoder, root: ^Data_Node, keys: []Data_Node, many: bool, at: int) -> (t: ^Data_Node, ok: bool) {
	t = root
	if len(keys) >= MAX_DATA_DEPTH do return nil, dec_fail(d, at, "nested more than %d deep", MAX_DATA_DEPTH)
	for key in keys[:len(keys) - 1] {
		next := find_key(t, key.s)
		switch {
		case next == nil: next = add_key(t, key, new_table(d, key.at, IMPLICIT))
		case next.type == .Array && next.i == HEADER: next = &next.items[len(next.items) - 1]
		case next.type != .Map || next.i == CLOSED:
			return nil, dec_fail(d, key.at, "'%s' already has a value", key.s)
		}
		t = next
	}
	last := keys[len(keys) - 1]
	old := find_key(t, last.s)
	if many {
		if old == nil do old = add_key(t, last, Data_Node{type = .Array, at = at, i = HEADER, items = make([dynamic]Data_Node, d.al)})
		if old.type != .Array || old.i != HEADER do return nil, dec_fail(d, last.at, "'%s' already has a value", last.s)
		append(&old.items, new_table(d, at, HEADER))
		return &old.items[len(old.items) - 1], true
	}
	if old == nil do return add_key(t, last, new_table(d, at, HEADER)), true
	if old.type != .Map || old.i != IMPLICIT do return nil, dec_fail(d, last.at, "'%s' is there twice", last.s)
	old.i = HEADER
	return old, true
}

// a.b = value
@(private="file")
toml_pair :: proc(d: ^Decoder, table: ^Data_Node) -> (ok: bool) {
	keys := toml_keys(d) or_return
	if d.i >= len(d.s) || d.s[d.i] != '=' do return dec_fail(d, d.i, "expected '='")
	d.i += 1
	value := toml_value(d) or_return
	if d.depth + len(keys) >= MAX_DATA_DEPTH do return dec_fail(d, keys[0].at, "nested more than %d deep", MAX_DATA_DEPTH)
	t := table
	for key in keys[:len(keys) - 1] {
		next := find_key(t, key.s)
		if next == nil do next = add_key(t, key, new_table(d, key.at, DOTTED))
		if next.type != .Map || next.i != DOTTED do return dec_fail(d, key.at, "'%s' already has a value", key.s)
		t = next
	}
	last := keys[len(keys) - 1]
	if find_key(t, last.s) != nil do return dec_fail(d, last.at, "'%s' is there twice", last.s)
	add_key(t, last, value)
	return true
}

@(private="file")
toml_space :: proc(d: ^Decoder) {
	for d.i < len(d.s) && (d.s[d.i] == ' ' || d.s[d.i] == '\t') do d.i += 1
}

// A line break here, if there is one
@(private="file")
toml_break :: proc(d: ^Decoder) -> bool {
	n := 1 if strings.has_prefix(d.s[d.i:], "\n") else 2 if strings.has_prefix(d.s[d.i:], "\r\n") else 0
	d.i += n
	return n > 0
}

@(private="file")
toml_comment :: proc(d: ^Decoder) -> bool {
	if d.i >= len(d.s) || d.s[d.i] != '#' do return true
	for d.i < len(d.s) && d.s[d.i] != '\n' && !strings.has_prefix(d.s[d.i:], "\r\n") {
		if is_control(d.s[d.i]) do return dec_fail(d, d.i, "a control character in a comment")
		d.i += 1
	}
	return true
}

// Everything up to the next thing that counts
@(private="file")
toml_blank :: proc(d: ^Decoder) -> bool {
	for {
		toml_space(d)
		toml_comment(d) or_return
		if !toml_break(d) do return true
	}
}

@(private="file")
toml_line_end :: proc(d: ^Decoder) -> bool {
	toml_space(d)
	toml_comment(d) or_return
	if d.i >= len(d.s) || toml_break(d) do return true
	return dec_fail(d, d.i, "expected the end of the line")
}

@(private="file")
is_control :: proc(c: u8) -> bool { return c < 0x20 && c != '\t' || c == 0x7f }

@(private="file")
is_bare :: proc(c: u8) -> bool { return is_alpha(c) || is_digit(c) || c == '-' }

// a."b c".d with the space around it
@(private="file")
toml_keys :: proc(d: ^Decoder) -> (keys: [dynamic]Data_Node, ok: bool) {
	keys = make([dynamic]Data_Node, d.al)
	for {
		toml_space(d)
		key := Data_Node{type = .Str, at = d.i}
		if d.i < len(d.s) && (d.s[d.i] == '"' || d.s[d.i] == '\'') {
			key.s = toml_string(d, false) or_return
		} else {
			for d.i < len(d.s) && is_bare(d.s[d.i]) do d.i += 1
			key.s = d.s[key.at:d.i]
			if key.s == "" do return keys, dec_fail(d, d.i, "expected a name")
		}
		append(&keys, key)
		toml_space(d)
		if d.i >= len(d.s) || d.s[d.i] != '.' do return keys, true
		d.i += 1
	}
}

@(private="file")
toml_value :: proc(d: ^Decoder) -> (n: Data_Node, ok: bool) {
	if d.depth >= MAX_DATA_DEPTH do return n, dec_fail(d, d.i, "nested more than %d deep", MAX_DATA_DEPTH)
	d.depth += 1
	defer d.depth -= 1

	toml_space(d)
	n.at = d.i
	if d.i >= len(d.s) do return n, dec_fail(d, d.i, "expected a value")
	switch d.s[d.i] {
	case '"', '\'':
		n.type = .Str
		n.s = toml_string(d, true) or_return
		return n, true
	case '[':
		n.type = .Array
		n.items = make([dynamic]Data_Node, d.al)
		d.i += 1
		for {
			toml_blank(d) or_return
			if d.i < len(d.s) && d.s[d.i] == ']' do break
			append(&n.items, toml_value(d) or_return)
			toml_blank(d) or_return
			if d.i < len(d.s) && d.s[d.i] == ',' {
				d.i += 1
				continue
			}
			if d.i >= len(d.s) || d.s[d.i] != ']' do return n, dec_fail(d, d.i, "expected ',' or ']'")
			break
		}
		d.i += 1
		return n, true
	case '{':
		n = new_table(d, d.i, CLOSED)
		d.i += 1
		toml_space(d)
		if d.i < len(d.s) && d.s[d.i] == '}' {
			d.i += 1
			return n, true
		}
		for {
			toml_pair(d, &n) or_return
			toml_space(d)
			if d.i < len(d.s) && d.s[d.i] == ',' {
				d.i += 1
				continue
			}
			if d.i >= len(d.s) || d.s[d.i] != '}' do return n, dec_fail(d, d.i, "expected ',' or '}'")
			d.i += 1
			return n, true
		}
	}

	if size := toml_date(d.s[d.i:]); size > 0 {
		n.type = .Str
		n.s = d.s[d.i:d.i + size]
		d.i += size
		return n, true
	}
	end := d.i
	for end < len(d.s) && (is_bare(d.s[end]) || d.s[end] == '+' || d.s[end] == '.') do end += 1
	word := d.s[d.i:end]
	switch word {
	case "":              return n, dec_fail(d, n.at, "expected a value")
	case "true", "false": n.type, n.i = .Bool, i64(word == "true")
	case "inf", "+inf":   n.type, n.f = .Float, math.inf_f64(1)
	case "-inf":          n.type, n.f = .Float, math.inf_f64(-1)
	case "nan", "+nan", "-nan": n.type, n.f = .Float, math.nan_f64()
	case:                 n = toml_number(d, word) or_return
	}
	d.i = end
	return n, true
}

@(private="file")
toml_number :: proc(d: ^Decoder, word: string) -> (n: Data_Node, ok: bool) {
	n.at = d.i
	base := 10
	if len(word) > 2 && word[0] == '0' {
		switch word[1] {
		case 'x': base = 16
		case 'o': base = 8
		case 'b': base = 2
		}
	}
	first := word[0] == '+' || word[0] == '-'
	if !is_digit(word[1 if first && len(word) > 1 else 0]) {
		return n, dec_fail(d, n.at, "expected a value: text goes in quotes")
	}
	b := strings.builder_make(d.al)
	for c, i in transmute([]u8)word {
		if c != '_' {
			if i > 0 || c != '+' do strings.write_byte(&b, c)
			continue
		}
		good :: proc(c: u8, base: int) -> bool { return is_digit(c) || base == 16 && is_hex(c) }
		if i == 0 || i == len(word) - 1 || !good(word[i - 1], base) || !good(word[i + 1], base) || base != 10 && i < 3 {
			return n, dec_fail(d, n.at, "bad number")
		}
	}
	text := strings.to_string(b)
	if base != 10 {
		n.type = .Int
		x: u64
		for c in transmute([]u8)text[2:] {
			v := int(c - '0') if is_digit(c) else int(c | 0x20 - 'a') + 10 if is_hex(c) else 99
			if v >= base do return n, dec_fail(d, n.at, "bad number")
			if x > (max(u64) - u64(v)) / u64(base) do return n, dec_fail(d, n.at, "the number is out of range")
			x = x * u64(base) + u64(v)
		}
		if x > u64(max(i64)) do n.type, n.u = .UInt, x
		else do n.i = i64(x)
		return n, true
	}
	sub := Decoder{al = d.al, s = text} // the rest is as in JSON
	n, ok = json_number(&sub)
	n.at = d.i
	if !ok do return n, dec_fail(d, n.at, "%s", sub.err)
	if sub.i != len(text) do return n, dec_fail(d, n.at, "bad number")
	if n.big do return n, dec_fail(d, n.at, "the number is out of range")
	return n, true
}

// How long the date, the time or both are that s starts with; 0 if it doesn't.
@(private="file")
toml_date :: proc(s: string) -> int {
	num :: proc(s: string, at, count, lo, hi: int) -> bool {
		if at + count > len(s) do return false
		x := 0
		for c in transmute([]u8)s[at:at + count] {
			if !is_digit(c) do return false
			x = x * 10 + int(c - '0')
		}
		return x >= lo && x <= hi
	}
	clock :: proc(s: string, at: int) -> int { // the end, or 0
		if !num(s, at, 2, 0, 23) || at + 8 > len(s) || s[at + 2] != ':' || !num(s, at + 3, 2, 0, 59) || s[at + 5] != ':' || !num(s, at + 6, 2, 0, 60) do return 0
		end := at + 8
		if end + 1 < len(s) && s[end] == '.' && is_digit(s[end + 1]) {
			end += 2
			for end < len(s) && is_digit(s[end]) do end += 1
		}
		return end
	}
	end := 0
	if len(s) >= 10 && s[4] == '-' && s[7] == '-' && num(s, 0, 4, 0, 9999) && num(s, 5, 2, 1, 12) {
		year, _ := strconv.parse_int(s[:4], 10)
		month, _ := strconv.parse_int(s[5:7], 10)
		days := [12]int{31, 29 if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
		if !num(s, 8, 2, 1, days[month - 1]) do return 0
		end = 10
		if len(s) > 10 && (s[10] == 'T' || s[10] == 't' || s[10] == ' ') {
			if time := clock(s, 11); time > 0 {
				end = time
				if end < len(s) && (s[end] == 'Z' || s[end] == 'z') {
					end += 1
				} else if end + 6 <= len(s) && (s[end] == '+' || s[end] == '-') && num(s, end + 1, 2, 0, 23) && s[end + 3] == ':' && num(s, end + 4, 2, 0, 59) {
					end += 6
				}
			}
		}
	} else {
		end = clock(s, 0)
	}
	if end < len(s) && (is_bare(s[end]) || s[end] == ':' || s[end] == '.' || s[end] == '+') do return 0
	return end
}

@(private="file")
toml_string :: proc(d: ^Decoder, lines: bool) -> (s: string, ok: bool) {
	start := d.i
	quote := d.s[d.i]
	three := `"""` if quote == '"' else "'''"
	long := strings.has_prefix(d.s[d.i:], three)
	if long && !lines {
		return "", dec_fail(d, start, "a name can't be a text of several lines")
	}
	d.i += 3 if long else 1
	if long do toml_break(d)
	b := strings.builder_make(d.al)
	for d.i < len(d.s) {
		c := d.s[d.i]
		switch {
		case c == quote && !long:
			d.i += 1
			return strings.to_string(b), true
		case c == quote && strings.has_prefix(d.s[d.i:], three):
			d.i += 3
			for _ in 0 ..< 2 { // up to two quotes of the text itself can come before
				if d.i >= len(d.s) || d.s[d.i] != quote do break
				strings.write_byte(&b, quote)
				d.i += 1
			}
			return strings.to_string(b), true
		case c == '\\' && quote == '"':
			d.i += 1
			if long {
				k := d.i
				toml_space(d)
				if toml_break(d) { // the text goes on at the next thing that isn't space
					for {
						toml_space(d)
						if !toml_break(d) do break
					}
					continue
				}
				d.i = k
			}
			if d.i >= len(d.s) do return "", dec_fail(d, start, "the text has no end")
			e := d.s[d.i]
			d.i += 1
			switch e {
			case 'b': strings.write_byte(&b, '\b')
			case 't': strings.write_byte(&b, '\t')
			case 'n': strings.write_byte(&b, '\n')
			case 'f': strings.write_byte(&b, '\f')
			case 'r': strings.write_byte(&b, '\r')
			case '"', '\\': strings.write_byte(&b, e)
			case 'u', 'U':
				size := 4 if e == 'u' else 8
				x: u64
				for i in d.i ..< d.i + size {
					if i >= len(d.s) || !is_hex(d.s[i]) do return "", dec_fail(d, d.i - 2, "expected %d hex digits", size)
					h := d.s[i]
					x = x << 4 | u64(h - '0' if is_digit(h) else h | 0x20 - 'a' + 10)
				}
				if x > utf8.MAX_RUNE || x >= 0xD800 && x <= 0xDFFF do return "", dec_fail(d, d.i - 2, "not a character")
				strings.write_rune(&b, rune(x))
				d.i += size
			case:
				return "", dec_fail(d, d.i - 2, "unknown escape: a \\ is written \\\\, or put the text in '...'")
			}
		case c == '\n' || c == '\r':
			at := d.i
			if !toml_break(d) do return "", dec_fail(d, at, "a control character in a text")
			if !long do return "", dec_fail(d, start, "the text has no end")
			strings.write_byte(&b, '\n') // the same on every system
		case is_control(c):
			return "", dec_fail(d, d.i, "a control character in a text")
		case:
			strings.write_byte(&b, c)
			d.i += 1
		}
	}
	return "", dec_fail(d, start, "the text has no end")
}

// ---------------------------------------------------------------------------
// Writing
// ---------------------------------------------------------------------------

// The nodes of a value as TOML. `err` is what TOML can't say.
@(private)
toml_write :: proc(b: ^strings.Builder, n: ^Data_Node) -> (err: string) {
	if n.type != .Map do return fmt.tprintf("a TOML file is a table (a class, a struct or a map), not %s", node_name(n))
	return write_table(b, n, "")
}

@(private="file")
is_table_list :: proc(n: ^Data_Node) -> bool {
	if n.type != .Array || len(n.items) == 0 do return false
	for x in n.items {
		if x.type != .Map do return false
	}
	return true
}

@(private="file")
write_table :: proc(b: ^strings.Builder, n: ^Data_Node, path: string) -> (err: string) {
	// What is after a header belongs to it, so plain values come first
	for i := 0; i < len(n.items); i += 2 {
		v := &n.items[i + 1]
		if v.type == .Null || v.type == .Map || is_table_list(v) do continue
		write_key(b, &n.items[i])
		strings.write_string(b, " = ")
		if err = write_inline(b, v); err != "" do return fmt.tprintf("%s: %s", key_string(&n.items[i]), err)
		strings.write_byte(b, '\n')
	}
	for i := 0; i < len(n.items); i += 2 {
		v := &n.items[i + 1]
		if v.type != .Map && !is_table_list(v) do continue
		kb := strings.builder_make(context.temp_allocator)
		strings.write_string(&kb, path)
		if path != "" do strings.write_byte(&kb, '.')
		write_key(&kb, &n.items[i])
		name := strings.to_string(kb)
		if v.type == .Map {
			tables, others := 0, 0
			for k := 1; k < len(v.items); k += 2 {
				if v.items[k].type == .Map || is_table_list(&v.items[k]) do tables += 1
				else if v.items[k].type != .Null do others += 1
			}
			if others > 0 || tables == 0 { // else the headers of what is in it say enough
				if strings.builder_len(b^) > 0 do strings.write_byte(b, '\n')
				fmt.sbprintf(b, "[%s]\n", name)
			}
			if err = write_table(b, v, name); err != "" do return
			continue
		}
		for &x in v.items {
			if strings.builder_len(b^) > 0 do strings.write_byte(b, '\n')
			fmt.sbprintf(b, "[[%s]]\n", name)
			if err = write_table(b, &x, name); err != "" do return
		}
	}
	return ""
}

@(private="file")
key_string :: proc(k: ^Data_Node) -> string {
	#partial switch k.type {
	case .Str:  return k.s
	case .Int:  return fmt.tprint(k.i)
	case .UInt: return fmt.tprint(k.u)
	case .Bool: return "true" if k.i != 0 else "false"
	case .Float: return fmt.tprint(k.f)
	}
	return "?"
}

@(private="file")
write_key :: proc(b: ^strings.Builder, k: ^Data_Node) {
	s := key_string(k)
	bare := s != ""
	for c in transmute([]u8)s do bare &&= is_bare(c)
	if bare do strings.write_string(b, s)
	else do write_text(b, s)
}

@(private="file")
write_text :: proc(b: ^strings.Builder, s: string) {
	e := Encoder{format = .Json, b = strings.builder_make(context.temp_allocator)}
	enc_str(&e, s) // JSON's escapes are TOML's too, which also wants one for DEL
	text, _ := strings.replace_all(strings.to_string(e.b), "\x7f", "\\u007f", context.temp_allocator)
	strings.write_string(b, text)
}

@(private="file")
write_inline :: proc(b: ^strings.Builder, n: ^Data_Node) -> (err: string) {
	switch n.type {
	case .Null: return "TOML has no null, so a list can't hold one"
	case .Bool: strings.write_string(b, "true" if n.i != 0 else "false")
	case .Int:  strings.write_i64(b, n.i)
	case .UInt: strings.write_u64(b, n.u)
	case .Float:
		switch {
		case math.is_nan(n.f): strings.write_string(b, "nan")
		case math.is_inf(n.f): strings.write_string(b, "inf" if n.f > 0 else "-inf")
		case:
			e := Encoder{format = .Json, b = strings.builder_make(context.temp_allocator)}
			enc_float(&e, n.f)
			strings.write_string(b, strings.to_string(e.b))
		}
	case .Str: write_text(b, n.s)
	case .Bin:
		e := Encoder{format = .Json, b = strings.builder_make(context.temp_allocator)}
		enc_bin(&e, transmute([]u8)n.s)
		strings.write_string(b, strings.to_string(e.b))
	case .Array:
		strings.write_byte(b, '[')
		for &x, i in n.items {
			if i > 0 do strings.write_string(b, ", ")
			if err = write_inline(b, &x); err != "" do return
		}
		strings.write_byte(b, ']')
	case .Map:
		strings.write_byte(b, '{')
		first := true
		for i := 0; i < len(n.items); i += 2 {
			if n.items[i + 1].type == .Null do continue
			strings.write_string(b, " " if first else ", ")
			first = false
			write_key(b, &n.items[i])
			strings.write_string(b, " = ")
			if err = write_inline(b, &n.items[i + 1]); err != "" do return
		}
		strings.write_string(b, "}" if first else " }")
	}
	return ""
}

@(private)
toml_encode_native :: proc(vm: ^VM, v: Value) -> Value {
	packed := encode_native(vm, v, .Pack, false)
	if packed.kind != .Bin do return {} // it has raised
	defer release(packed)
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		vm_raise(vm, "can't encode this value: out of memory")
		return {}
	}
	defer virtual.arena_destroy(&arena)
	d := Decoder{prog = vm.prog, format = .Pack, al = virtual.arena_allocator(&arena), s = str_view(packed)}
	n, _ := pack_node(&d)
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if err := toml_write(&b, &n); err != "" {
		vm_raise(vm, "can't encode this value: %s", err)
		return {}
	}
	return make_string(strings.to_string(b))
}

// ---------------------------------------------------------------------------
// meta.toml - what a folder with a program says about itself
// ---------------------------------------------------------------------------

META_FILE :: "meta.toml"

// The script that a folder stands for, when loki or loki-tp are given one: `main` in
// its meta.toml, or else the script with the name of the folder. The path starts with `dir`
// and `name` is the folder's own name. `real` is where the folder is on the disk, if `dir`
// is a path inside a bastion's root. In the temp allocator.
folder_script :: proc(dir: string, real := "") -> (script, name, err: string) {
	disk := real if real != "" else dir
	full, ferr := os.get_absolute_path(disk, context.temp_allocator)
	if ferr != nil do full = disk
	full, _ = strings.replace_all(full, "\\", "/", context.temp_allocator)
	full = strings.trim_right(full, "/")
	name = full[strings.last_index_byte(full, '/') + 1:]

	join :: proc(dir, file: string) -> string {
		if dir == "." do return file
		if strings.has_suffix(dir, "/") || strings.has_suffix(dir, "\\") do return strings.concatenate({dir, file}, context.temp_allocator)
		return strings.concatenate({dir, "/", file}, context.temp_allocator)
	}
	meta := join(disk, META_FILE)
	if os.exists(meta) {
		data, rerr := os.read_entire_file(meta, context.temp_allocator)
		if rerr != nil do return "", name, fmt.tprintf("can't read %s", join(dir, META_FILE))
		about, merr := meta_read(string(data))
		if merr != "" do return "", name, fmt.tprintf("%s: %s", join(dir, META_FILE), merr)
		if main := about.main; main != "" {
			if !os.is_file(join(disk, main)) do return "", name, fmt.tprintf("%s: main is '%s', but there is no such file", join(dir, META_FILE), main)
			return join(dir, main), name, ""
		}
	}
	file := strings.concatenate({name, ".loki"}, context.temp_allocator)
	if os.is_file(join(disk, file)) do return join(dir, file), name, ""
	return "", name, fmt.tprintf("the folder '%s' has neither %s nor a %s with main = \"script.loki\"", dir, file, META_FILE)
}

// The text of a meta.toml, as far as Loki reads it. Not set: "".
Meta :: struct {
	main: string, // a script in the folder
	id:   string, // names the folder for the state of its bundle
}

meta_read :: proc(text: string) -> (meta: Meta, err: string) {
	root, terr := toml_table(text)
	if terr != "" do return {}, terr
	if n := find_key(&root, "main"); n != nil {
		if n.type != .Str || n.s == "" do return {}, "main should be the name of a script"
		path, _ := strings.replace_all(n.s, "\\", "/", context.temp_allocator)
		outside := path[0] == '/' || strings.index_byte(path, ':') >= 0
		for part in strings.split(path, "/", context.temp_allocator) do outside ||= part == ".."
		if outside do return {}, "main should be a script in this folder"
		meta.main = path
	}
	if n := find_key(&root, "id"); n != nil {
		if n.type != .Str || n.s == "" do return {}, "id should be a name like \"rod.critter\""
		for c in transmute([]u8)n.s do switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '.', '-', '_':
		case: return {}, "id should be a name like \"rod.critter\": letters, digits, '.', '-' and '_'"
		}
		meta.id = n.s
	}
	return meta, ""
}

// What an executable says about itself (loki-tp). Not set: "".
Meta_About :: struct {
	name, version, author: string,
	icon: string, // a picture in the folder
}

meta_about :: proc(text: string) -> (about: Meta_About, err: string) {
	root, terr := toml_table(text)
	if terr != "" do return {}, terr
	keys := [?]string{"name", "version", "author", "icon"}
	for to, i in ([]^string{&about.name, &about.version, &about.author, &about.icon}) {
		n := find_key(&root, keys[i])
		if n == nil do continue
		if n.type != .Str do return {}, fmt.tprintf("%s should be text, in quotes", keys[i])
		to^ = n.s
	}
	if about.icon != "" {
		shown, ok := jail_clean("/", about.icon)
		if !ok || shown[1:] != about.icon do return {}, "icon should be a file in this folder, such as \"icon.png\""
	}
	return
}

// One thing that a program asks for in [bastion], named like the rule of the bastion.
Ask :: struct {
	name: string, // net, listen, clipboard, desktop, system
	host: string, // net and listen: which
}

Asks :: struct {
	list: []Ask,
	why:  string, // the author's words
}

ASKS_MAX    :: 16  // a user has to read them
ASK_HOST_MAX :: 100 // characters

// What the [bastion] of a meta.toml asks the user for. Hosts are plain ASCII, so that none can
// look like another; whether they make sense is for loki_bastion.add.
meta_asks :: proc(text: string, allocator := context.allocator) -> (asks: Asks, err: string) {
	root, terr := toml_table(text)
	if terr != "" do return {}, terr
	table := find_key(&root, "bastion")
	if table == nil do return
	if table.type != .Map do return {}, "bastion should be a table: [bastion]"
	list := make([dynamic]Ask, context.temp_allocator)
	why := ""
	for i := 0; i < len(table.items); i += 2 {
		name, v := table.items[i].s, &table.items[i + 1]
		switch name {
		case "why":
			if v.type != .Str do return {}, "[bastion] why should be a text"
			why = v.s
		case "net", "listen":
			if v.type != .Array do return {}, fmt.tprintf("[bastion] %s should be a list, like [\"api.example.com:443\"]", name)
			for &host in v.items {
				if host.type != .Str || host.s == "" do return {}, fmt.tprintf("[bastion] %s should be a list of hosts, like [\"api.example.com:443\"]", name)
				if len(host.s) > ASK_HOST_MAX do return {}, fmt.tprintf("[bastion] %s: a host can have %d characters", name, ASK_HOST_MAX)
				for c, at in transmute([]u8)host.s do switch c {
				case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '.', '-', '_', ':', '/', '*', ']':
				case '[': if at != 0 do return {}, fmt.tprintf("[bastion] %s: %q is not a host", name, host.s)
				case: return {}, fmt.tprintf("[bastion] %s: %q is not a host", name, host.s)
				}
				append(&list, Ask{name, host.s})
			}
		case "clipboard", "desktop", "system":
			if v.type != .Bool do return {}, fmt.tprintf("[bastion] %s should be true or false", name)
			if v.i != 0 do append(&list, Ask{name, ""})
		case:
			return {}, fmt.tprintf("[bastion] there is no %q: a program can ask for net, listen, clipboard, desktop and system, and say why", name)
		}
	}
	if len(list) > ASKS_MAX do return {}, fmt.tprintf("[bastion] asks for %d things, and more than %d is too much to ask", len(list), ASKS_MAX)
	asks.list = make([]Ask, len(list), allocator)
	for a, i in list do asks.list[i] = {strings.clone(a.name, allocator), strings.clone(a.host, allocator)}
	asks.why = strings.clone(why, allocator)
	return
}

// In the temp allocator.
@(private)
toml_table :: proc(text: string) -> (root: Data_Node, err: string) {
	if !utf8.valid_string(text) do return {}, "not UTF-8 text"
	d := Decoder{format = .Toml, al = context.temp_allocator, s = text}
	if strings.has_prefix(text, "\uFEFF") do d.i = 3
	ok: bool
	root, ok = toml_node(&d)
	if !ok do return {}, fmt.tprintf("%s (line %d)", d.err, 1 + strings.count(text[:min(d.err_at, len(text))], "\n"))
	return root, ""
}
