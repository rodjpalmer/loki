// Numbers, slices, maps, text and errors.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:c/libc"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

//---
// --- Errors ---

// Where a runtime error can happen: `at` indexes _loki_sites.
Loki_Site :: struct {
	file: string,
	line: int,
	fn:   string,
}

_loki_panic :: #force_no_inline proc(at: int, format: string, args: ..any) -> ! {
	s := _loki_sites[at]
	msg := fmt.tprintf("%s:%d: in %s(): runtime error: %s", s.file, s.line, s.fn, fmt.tprintf(format, ..args))
	when LOKI_THREADS {
		if _loki_is_worker {
			fmt.eprintln("[loki] spawned function failed:", msg)
			_loki_worker_stop()
		}
	}
	when LOKI_TESTS {
		if _loki_in_test {
			_loki_test_error = strings.clone(msg)
			libc.longjmp(&_loki_test_jump, 1)
		}
	}
	_loki_restore_console()
	_loki_fail(msg)
}

// The last words of a program. One without a console says them in a message box.
_loki_show: proc(msg: string)
_loki_fail :: proc(msg: string) -> ! {
	fmt.eprintln(msg)
	if _loki_show != nil do _loki_show(msg)
	_loki_exit(1)
}

// A failing test ends where it was started (test.odin).
_loki_in_test: bool
_loki_test_error: string
_loki_test_jump: libc.jmp_buf

// Every normal or failing end of the program comes through here.
_loki_exit :: proc(code: int) -> ! {
	_loki_restore_console()
	when LOKI_THREADS do _loki_join_workers()
	_loki_host_stop()
	os.exit(code)
}

// sys.exit: at once, without waiting for threads. Not `-> !`, as Odin refuses statements after such a call.
_loki_sys_exit :: proc(code: int) {
	_loki_restore_console()
	os.exit(code)
}

_loki_assert :: #force_inline proc(at: int, cond: bool) {
	if !cond do _loki_panic(at, "assertion failed")
}
_loki_assert_msg :: #force_inline proc(at: int, cond: bool, msg: string) {
	if !cond do _loki_panic(at, "assertion failed: %s", msg)
}

_loki_bad_index :: #force_no_inline proc(at: int, idx: i64, n: int) -> ! {
	_loki_panic(at, "index %d out of range (len %d)", idx, n)
}
_loki_bad_bounds :: #force_no_inline proc(at: int, lo, hi: i64, n: int) -> ! {
	_loki_panic(at, "slice bounds [%d:%d] out of range (len %d)", lo, hi, n)
}
_loki_check_index :: #force_inline proc(at: int, idx: i64, n: int) {
	if idx < 0 || int(idx) >= n do _loki_bad_index(at, idx, n)
}

// class Error, as the prelude declares it.
_loki_make_err :: proc(kind: i64, msg: string) -> rawptr {
	err := new(Loki_Error)
	err.f_kind = kind
	err.f_message = strings.clone(msg)
	return err
}

// What loki.error_story gives: the message and those of the errors that led to it.
_loki_error_story :: proc(err: rawptr) -> string {
	e := (^Loki_Error)(err)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, e.f_message)
	e = e.f_instigator
	for i := 0; i < 64 && e != nil; i += 1 {
		strings.write_string(&b, "\n  caused by: ")
		strings.write_string(&b, e.f_message)
		e = e.f_instigator
	}
	return strings.to_string(b)
}

// --- Numbers ---

// Exact Loki integer division and modulo (towards zero; MIN / -1 wraps).
_loki_div_i :: #force_inline proc(at: int, a, b: i64) -> i64 {
	if b == 0 do _loki_panic(at, "integer division by zero")
	if a == min(i64) && b == -1 do return min(i64)
	return a / b
}
_loki_mod_i :: #force_inline proc(at: int, a, b: i64) -> i64 {
	if b == 0 do _loki_panic(at, "integer modulo by zero")
	if a == min(i64) && b == -1 do return 0
	return a % b
}
_loki_div_u :: #force_inline proc(at: int, a, b: u64) -> u64 {
	if b == 0 do _loki_panic(at, "integer division by zero")
	return a / b
}
_loki_mod_u :: #force_inline proc(at: int, a, b: u64) -> u64 {
	if b == 0 do _loki_panic(at, "integer modulo by zero")
	return a % b
}

_loki_sign :: #force_inline proc(x: f64) -> f64 {
	if x > 0 do return 1
	if x < 0 do return -1
	return 0
}
_loki_lerp :: #force_inline proc(a, b, t: f64) -> f64 { return a + (b - a) * t }
_loki_move_toward :: #force_inline proc(cur, target, delta: f64) -> f64 {
	d := abs(delta)
	diff := target - cur
	if abs(diff) <= d do return target
	return cur + (d if diff > 0 else -d)
}
_loki_remap :: #force_inline proc(x, in_lo, in_hi, out_lo, out_hi: f64) -> f64 {
	if in_hi == in_lo do return out_lo
	return out_lo + (out_hi - out_lo) * ((x - in_lo) / (in_hi - in_lo))
}
_loki_wrap :: #force_inline proc(x, lo, hi: f64) -> f64 {
	span := hi - lo
	if span <= 0 do return lo
	return x - span * math.floor((x - lo) / span)
}

_loki_parse_int :: proc(s: string) -> (r: Loki_Res(i64)) {
	t := strings.trim_space(s)
	v, ok := strconv.parse_i64(t)
	if !ok do return {err = _loki_make_err(4, fmt.tprintf("'%s' is not a whole number", t)), is_err = true}
	r.val = v
	return
}
_loki_parse_float :: proc(s: string) -> (r: Loki_Res(f64)) {
	t := strings.trim_space(s)
	v, ok := strconv.parse_f64(t)
	if !ok do return {err = _loki_make_err(4, fmt.tprintf("'%s' is not a number", t)), is_err = true}
	r.val = v
	return
}

// --- Values ---

// T!
Loki_Res :: struct($T: typeid) {
	val:    T,
	err:    rawptr, // an Error object when is_err
	is_err: bool,
}

// binary: bytes that needn't be text
Loki_Bin :: distinct string

// An interface value or Any: a type of the program and a pointer to the value.
// Classes, maps, queues and Types are pointers already: those are stored
// directly. ptr = nil is null.
Loki_Any :: struct {
	tid: int,
	ptr: rawptr,
}

_loki_box :: proc(tid: int, v: $T) -> Loki_Any {
	p := new(T)
	p^ = v
	return Loki_Any{tid, p}
}
_loki_box_ref :: #force_inline proc(tid: int, p: rawptr) -> Loki_Any {
	return Loki_Any{tid, p} if p != nil else Loki_Any{}
}
_loki_box_fn :: proc(tid: int, f: $T) -> Loki_Any {
	if f.call == nil do return {}
	return _loki_box(tid, f)
}

// --- Slices: a view into shared storage ---

Loki_Slice :: struct($T: typeid) {
	buf: ^[dynamic]T,
	lo:  int,
	hi:  int,
}

_loki_slice_len :: #force_inline proc(s: Loki_Slice($T)) -> i64 {
	return i64(s.hi - s.lo)
}

_loki_items :: #force_inline proc(s: Loki_Slice($T)) -> []T {
	return s.buf[s.lo:s.hi] if s.buf != nil else nil
}

_loki_slice_make :: proc(at: int, $T: typeid, n: i64) -> Loki_Slice(T) {
	if n < 0 do _loki_panic(at, "make(): bad length %d", n)
	if n == 0 do return {}
	b := new([dynamic]T)
	b^ = make([dynamic]T, int(n))
	return Loki_Slice(T){buf = b, lo = 0, hi = int(n)}
}

_loki_slice_get :: #force_inline proc(at: int, s: Loki_Slice($T), idx: i64) -> T {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_bad_index(at, idx, n)
	return s.buf[s.lo + int(idx)]
}

_loki_slice_set :: #force_inline proc(at: int, s: Loki_Slice($T), idx: i64, v: T) {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_bad_index(at, idx, n)
	s.buf[s.lo + int(idx)] = v
}

_loki_slice_sub :: proc(at: int, s: Loki_Slice($T), lo, hi: i64) -> Loki_Slice(T) {
	n := i64(s.hi - s.lo)
	if lo < 0 || hi < lo || hi > n do _loki_bad_bounds(at, lo, hi, int(n))
	if lo == hi do return {}
	return Loki_Slice(T){buf = s.buf, lo = s.lo + int(lo), hi = s.lo + int(hi)}
}

_loki_slice_push :: proc(s: Loki_Slice($T), v: T) -> Loki_Slice(T) {
	if s.buf == nil {
		b := new([dynamic]T)
		append(b, v)
		return Loki_Slice(T){buf = b, lo = 0, hi = 1}
	}
	if s.hi == len(s.buf^) {
		append(s.buf, v)
		return Loki_Slice(T){buf = s.buf, lo = s.lo, hi = s.hi + 1}
	}
	b := new([dynamic]T)
	reserve(b, (s.hi - s.lo) + 1)
	append(b, ..s.buf[s.lo:s.hi])
	append(b, v)
	return Loki_Slice(T){buf = b, lo = 0, hi = len(b^)}
}

_loki_slice_pop :: proc(at: int, s: Loki_Slice($T)) -> (Loki_Slice(T), T) {
	if s.hi <= s.lo do _loki_panic(at, "pop() from an empty slice")
	val := s.buf[s.hi - 1]
	return Loki_Slice(T){buf = s.buf, lo = s.lo, hi = s.hi - 1}, val
}

_loki_slice_remove :: proc(at: int, s: Loki_Slice($T), idx: i64) -> Loki_Slice(T) {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_panic(at, "remove(%d) out of range (len %d)", idx, n)
	if idx == 0 {
		if n == 1 do return {}
		return Loki_Slice(T){buf = s.buf, lo = s.lo + 1, hi = s.hi}
	}
	if int(idx) == n - 1 {
		return Loki_Slice(T){buf = s.buf, lo = s.lo, hi = s.hi - 1}
	}
	b := new([dynamic]T)
	reserve(b, n - 1)
	append(b, ..s.buf[s.lo : s.lo + int(idx)])
	append(b, ..s.buf[s.lo + int(idx) + 1 : s.hi])
	return Loki_Slice(T){buf = b, lo = 0, hi = len(b^)}
}

_loki_slice_clone :: proc(s: Loki_Slice($T)) -> Loki_Slice(T) {
	n := s.hi - s.lo
	if n <= 0 do return {}
	b := new([dynamic]T)
	reserve(b, n)
	append(b, ..s.buf[s.lo:s.hi])
	return Loki_Slice(T){buf = b, lo = 0, hi = n}
}

// Takes over the storage of `b`.
_loki_slice_own :: proc(b: [dynamic]$T) -> Loki_Slice(T) {
	if len(b) == 0 do return {}
	p := new([dynamic]T)
	p^ = b
	return Loki_Slice(T){buf = p, lo = 0, hi = len(b)}
}

// --- Maps: they keep the order of insertion ---

Loki_Map_Entry :: struct($K, $V: typeid) {
	key:   K,
	val:   V,
	alive: bool,
}

Loki_Map :: struct($K, $V: typeid) {
	entries: [dynamic]Loki_Map_Entry(K, V),
	index:   map[K]int,
	count:   int,
}

_loki_map_new :: proc($K, $V: typeid) -> ^Loki_Map(K, V) {
	return new(Loki_Map(K, V))
}

_loki_map_set :: proc(at: int, m: ^Loki_Map($K, $V), k: K, v: V) {
	if m == nil do _loki_panic(at, "null map")
	if idx, ok := m.index[k]; ok {
		m.entries[idx].val = v
		return
	}
	if len(m.entries) > 32 && len(m.entries) == cap(m.entries) && m.count * 2 < len(m.entries) {
		// more removed than live entries: squeeze them out instead of growing
		n := 0
		for e in m.entries {
			if !e.alive do continue
			m.entries[n] = e
			m.index[e.key] = n
			n += 1
		}
		resize(&m.entries, n)
	}
	m.index[k] = len(m.entries)
	append(&m.entries, Loki_Map_Entry(K, V){key = k, val = v, alive = true})
	m.count += 1
}

_loki_map_get :: proc(m: ^Loki_Map($K, $V), k: K) -> (v: V, found: bool) {
	if m == nil do return
	if idx, ok := m.index[k]; ok do return m.entries[idx].val, true
	return
}

_loki_map_get_or :: proc(m: ^Loki_Map($K, $V), k: K, def: V) -> V {
	if m == nil do return def
	if idx, ok := m.index[k]; ok do return m.entries[idx].val
	return def
}

_loki_map_has :: proc(m: ^Loki_Map($K, $V), k: K) -> bool {
	if m == nil do return false
	_, ok := m.index[k]
	return ok
}

_loki_map_remove :: proc(m: ^Loki_Map($K, $V), k: K) -> bool {
	if m == nil do return false
	idx, ok := m.index[k]
	if !ok do return false
	m.entries[idx] = {}
	delete_key(&m.index, k)
	m.count -= 1
	return true
}

_loki_map_clear :: proc(m: ^Loki_Map($K, $V)) {
	if m == nil do return
	clear(&m.entries)
	clear(&m.index)
	m.count = 0
}

_loki_map_len :: #force_inline proc(m: ^Loki_Map($K, $V)) -> i64 {
	return 0 if m == nil else i64(m.count)
}

_loki_map_keys :: proc(m: ^Loki_Map($K, $V)) -> Loki_Slice(K) {
	if m == nil || m.count == 0 do return {}
	b := make([dynamic]K, 0, m.count)
	for e in m.entries do if e.alive do append(&b, e.key)
	return _loki_slice_own(b)
}

_loki_map_values :: proc(m: ^Loki_Map($K, $V)) -> Loki_Slice(V) {
	if m == nil || m.count == 0 do return {}
	b := make([dynamic]V, 0, m.count)
	for e in m.entries do if e.alive do append(&b, e.val)
	return _loki_slice_own(b)
}

_loki_map_next :: proc(m: ^Loki_Map($K, $V), cur: ^i64) -> (k: K, v: V, ok: bool) {
	if m == nil do return {}, {}, false
	for i := int(cur^); i < len(m.entries); i += 1 {
		if m.entries[i].alive {
			cur^ = i64(i + 1)
			return m.entries[i].key, m.entries[i].val, true
		}
	}
	return {}, {}, false
}

_loki_map_clone :: proc(m: ^Loki_Map($K, $V)) -> ^Loki_Map(K, V) {
	out := new(Loki_Map(K, V))
	if m == nil do return out
	for e in m.entries do if e.alive do _loki_map_set(0, out, e.key, e.val)
	return out
}

// --- Text: UTF-8, characters (grapheme clusters), binary ---

_loki_str_index :: #force_inline proc(at: int, s: string, i: i64) -> i64 {
	if i < 0 || int(i) >= len(s) do _loki_bad_index(at, i, len(s))
	return i64(s[i])
}

_loki_bin_index :: #force_inline proc(at: int, b: Loki_Bin, i: i64) -> i64 {
	if i < 0 || int(i) >= len(b) do _loki_bad_index(at, i, len(b))
	return i64(b[i])
}

_loki_bin_slice :: proc(at: int, b: Loki_Bin, lo, hi: i64) -> Loki_Bin {
	if lo < 0 || hi < lo || int(hi) > len(b) do _loki_bad_bounds(at, lo, hi, len(b))
	return Loki_Bin(string(b)[lo:hi])
}

_loki_concat :: proc(a, b: $T) -> T {
	if len(a) == 0 do return b
	if len(b) == 0 do return a
	return T(strings.concatenate({string(a), string(b)}))
}

_loki_next_char_end :: proc(s: string, at: int) -> int {
	if at >= len(s) do return len(s)
	it := utf8.decode_grapheme_iterator_make(s[at:])
	text, _, ok := utf8.decode_grapheme_iterate(&it)
	if !ok || len(text) == 0 {
		_, w := utf8.decode_rune_in_string(s[at:])
		return at + max(w, 1)
	}
	return at + len(text)
}

_loki_is_char_boundary :: proc(s: string, offset: int) -> bool {
	if offset == 0 || offset == len(s) do return true
	if offset < 0 || offset > len(s) do return false
	if s[offset] & 0xC0 == 0x80 do return false
	// Only the text near by counts: from the last place before it that is a boundary for sure
	p := offset
	for p > 0 && !_loki_surely_boundary(s, p) do p -= 1
	for p < offset do p = _loki_next_char_end(s, p)
	return p == offset
}

// Between two letters of the common alphabets, before and after control characters. A false
// says nothing. 0 < p < len(s).
@(private="file")
_loki_surely_boundary :: proc(s: string, p: int) -> bool {
	b, c := s[p - 1], s[p]
	if c & 0xC0 == 0x80 do return false
	if b < 0x7F && c < 0x7F do return !(b == '\r' && c == '\n')
	if c < 0x20 || b < 0x20 && !(b == '\n' && p > 1 && s[p - 2] == '\r') do return true // the decoder joins marks to \r\n
	before, _ := utf8.decode_last_rune_in_string(s[:p])
	after, _ := utf8.decode_rune_in_string(s[p:])
	return _loki_stands_alone(before) && _loki_stands_alone(after)
}

// Doesn't join with another of these: no marks, emoji, joiners or parts of syllables.
@(private="file")
_loki_stands_alone :: proc(r: rune) -> bool {
	switch r {
	case 0 ..= 0x7E, 0xC0 ..= 0x2FF: return true  // Latin, and after a control character
	case 0x370 ..= 0x482, 0x48A ..= 0x52F: return true  // Greek, Cyrillic
	case 0x2010 ..= 0x2027: return true  // dashes, quotes
	case 0x3001 ..= 0x3002, 0x3041 ..= 0x3096, 0x30A1 ..= 0x30FA, 0x3400 ..= 0x4DBF, 0x4E00 ..= 0x9FFF: return true  // Japanese, Chinese
	case 0xAC00 ..= 0xD7A3: return true  // Korean syllables
	}
	return false
}

_loki_str_slice :: proc(at: int, s: string, lo, hi: i64) -> string {
	if lo < 0 || hi < lo || int(hi) > len(s) do _loki_bad_bounds(at, lo, hi, len(s))
	if !_loki_is_char_boundary(s, int(lo)) || !_loki_is_char_boundary(s, int(hi)) {
		_loki_panic(at, "slice [%d:%d] would cut a character in half (byte offsets must fall between characters; see substr())", lo, hi)
	}
	return s[lo:hi]
}

_loki_str_next :: proc(s: string, cur: ^i64) -> (i64, i64, bool) {
	at := int(cur^)
	if at >= len(s) do return 0, 0, false
	r, w := utf8.decode_rune_in_string(s[at:])
	cur^ = i64(at + max(w, 1))
	return i64(at), i64(r), true
}

_loki_str_next_char :: proc(s: string, cur: ^i64) -> (i64, string, bool) {
	at := int(cur^)
	if at >= len(s) do return 0, "", false
	end := _loki_next_char_end(s, at)
	cur^ = i64(end)
	return i64(at), s[at:end], true
}

_loki_rune_str :: proc(r: i64) -> string {
	buf, w := utf8.encode_rune(rune(r))
	return strings.clone(string(buf[:w]))
}

_loki_str_find :: proc(s, sub: string) -> i64 {
	return i64(strings.index(s, sub))
}

_loki_char_count :: proc(s: string) -> i64 {
	n, _, _ := utf8.grapheme_count(s)
	return i64(n)
}

_loki_text_width :: proc(s: string) -> i64 {
	_, _, w := utf8.grapheme_count(s)
	return i64(w)
}

_loki_chars :: proc(s: string) -> Loki_Slice(string) {
	b := make([dynamic]string)
	it := utf8.decode_grapheme_iterator_make(s)
	for {
		text, _, ok := utf8.decode_grapheme_iterate(&it)
		if !ok do break
		append(&b, text)
	}
	return _loki_slice_own(b)
}

_loki_char_at :: proc(s: string, idx: i64) -> string {
	return _loki_substr(s, idx, 1) if idx >= 0 else ""
}

_loki_substr :: proc(s: string, first, count: i64) -> string {
	first := max(int(first), 0)
	last := first + max(int(count), 0)
	lo, at := len(s), 0
	for i := 0; at < len(s) && i < last; i += 1 {
		if i == first do lo = at
		at = _loki_next_char_end(s, at)
	}
	return s[lo:at] if lo < at else ""
}

_loki_reverse :: proc(s: string) -> string {
	sb := strings.builder_make(0, len(s))
	#reverse for c in _loki_items(_loki_chars(s)) do strings.write_string(&sb, c)
	return strings.to_string(sb)
}

_loki_runes :: proc(s: string) -> Loki_Slice(i64) {
	b := make([dynamic]i64)
	for r in s do append(&b, i64(r))
	return _loki_slice_own(b)
}

_loki_runes_to_string :: proc(rs: Loki_Slice(i64)) -> string {
	sb := strings.builder_make()
	for r in _loki_items(rs) do strings.write_rune(&sb, rune(r))
	return strings.to_string(sb)
}

_loki_rune_at :: proc(at: int, s: string, byte_index: i64) -> i64 {
	if byte_index < 0 || int(byte_index) >= len(s) {
		_loki_panic(at, "rune_at(%d) out of range (len %d)", byte_index, len(s))
	}
	r, _ := utf8.decode_rune_in_string(s[byte_index:])
	return i64(r)
}

_loki_bin_to_str :: proc(at: int, b: Loki_Bin) -> string {
	if !utf8.valid_string(string(b)) {
		_loki_panic(at, "the binary is not valid UTF-8 (check with is_utf8(), or use decode_utf8())")
	}
	return string(b)
}

// binary(an int[]): every item is a byte.
_loki_ints_to_bin :: proc(at: int, s: Loki_Slice(i64)) -> Loki_Bin {
	items := _loki_items(s)
	out := make([]u8, len(items))
	for x, i in items {
		if x < 0 || x > 255 do _loki_panic(at, "%d at index %d is not a byte (0 to 255)", x, i)
		out[i] = u8(x)
	}
	return Loki_Bin(out)
}
// The bytes of a slice or array of plain data (f32[], a struct with only numbers).
_loki_raw_to_bin :: proc(s: []$T) -> Loki_Bin {
	n := len(s) * size_of(T)
	if n == 0 do return ""
	out := make([]u8, n)
	copy(out, ([^]u8)(raw_data(s))[:n])
	return Loki_Bin(out)
}
