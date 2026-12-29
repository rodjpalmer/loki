// Written by loki-tp.
// Build with -collection:lokisrc=<the directory that has Loki's loki/ directory>
package main

import "base:intrinsics"
import "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "core:unicode/utf8"
import loki "lokisrc:loki"
import loki_audio "lokisrc:loki/audio"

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
	fmt.eprintln(msg)
	_loki_exit(1)
}

// A failing test ends where it was started (test.odin).
_loki_in_test: bool
_loki_test_error: string
_loki_test_jump: libc.jmp_buf

// Every normal or failing end of the program comes through here.
_loki_exit :: proc(code: int) -> ! {
	when LOKI_THREADS do _loki_join_workers()
	_loki_host_stop()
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
	p := 0
	for p < offset do p = _loki_next_char_end(s, p)
	return p == offset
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

// Everything a program makes comes from this allocator. It is conservative: any
// word on the stack, in a global or in a live block that could point into a block
// keeps that block alive. So nothing in the generated code has to say what it
// uses, and what nobody can reach is reclaimed, cycles too.

LOKI_PAGE :: 64 << 10
LOKI_SMALL_MAX :: 2048

Loki_Page_Kind :: enum u8 { Free, Small, Large, Tail }

Loki_Page :: struct {
	kind:   Loki_Page_Kind,
	class:  u8,
	size:   int,     // Small: of a block. Large: in bytes
	pages:  int,     // Large: how many. Tail: how far back the first one is
	count:  int,     // Small: blocks in the page
	used:   [64]u64, // Small: a bit per block. Large: only the first bit
	marked: [64]u64,
}

Loki_Run :: struct { // free blocks next to each other, ready to hand out
	at, end: uintptr,
	clean:   bool, // still zero
}

Loki_Heap :: struct {
	base:      uintptr,
	reserved:  uint,
	committed: uint,
	pages:     []Loki_Page, // reserved for the whole heap, committed as it grows
	mem:       []u8,
	pages_mem: []u8,
	top:       int, // pages in use or free below this one
	runs:      [len(LOKI_CLASSES)]Loki_Run,
	partial:   [len(LOKI_CLASSES)][dynamic]int, // pages with free blocks
	spans:     [dynamic][2]int, // free pages: first, how many
	stack:     [dynamic][2]uintptr, // marking: blocks still to scan
	stack_hi:  uintptr,
	allocated: int, // bytes since the last collection
	live:      int, // bytes after it
}

LOKI_CLASSES :: [?]int{
	16, 32, 48, 64, 80, 96, 112, 128, 160, 192, 256, 320, 384, 448, 512, 640, 768, 1024, 1280, 1536, 2048,
}
@(rodata) _loki_classes := LOKI_CLASSES
_loki_class_of: [LOKI_SMALL_MAX / 16 + 1]u8

LOKI_GC_MIN :: 64 << 20 // never collects by itself before this many new bytes

_loki_heap_init :: proc(h: ^Loki_Heap, reserve: uint, stack_hi: rawptr) {
	c := 0
	for i in 0 ..= LOKI_SMALL_MAX / 16 {
		if i * 16 > _loki_classes[c] do c += 1
		_loki_class_of[i] = u8(c)
	}
	h.stack_hi = uintptr(stack_hi)
	// Ask for less when the system is short of address space.
	for size := reserve; size >= 1 << 28; size /= 2 {
		mem_, err := virtual.reserve(size + LOKI_PAGE)
		if err != nil do continue
		h.pages_mem, err = virtual.reserve((size / LOKI_PAGE) * size_of(Loki_Page))
		if err != nil {
			virtual.release(raw_data(mem_), len(mem_))
			continue
		}
		h.mem = mem_
		h.base = (uintptr(raw_data(mem_)) + LOKI_PAGE - 1) &~ (LOKI_PAGE - 1)
		h.reserved = size
		h.pages = ([^]Loki_Page)(raw_data(h.pages_mem))[:size / LOKI_PAGE]
		break
	}
	if h.reserved == 0 do _loki_out_of_memory()
	heap := runtime.heap_allocator()
	h.spans = make([dynamic][2]int, heap)
	h.stack = make([dynamic][2]uintptr, heap)
	for &p in h.partial do p = make([dynamic]int, heap)
}

_loki_heap_destroy :: proc(h: ^Loki_Heap) {
	virtual.release(raw_data(h.mem), len(h.mem))
	virtual.release(raw_data(h.pages_mem), len(h.pages_mem))
	delete(h.spans)
	delete(h.stack)
	for p in h.partial do delete(p)
}

_loki_out_of_memory :: proc() -> ! {
	runtime.print_string("runtime error: out of memory\n")
	intrinsics.trap()
}

// `n` pages next to each other. clean: they are zero.
_loki_pages_take :: proc(h: ^Loki_Heap, n: int) -> (first: int, clean: bool) {
	for &s, i in h.spans {
		if s[1] < n do continue
		first = s[0]
		s[0] += n
		s[1] -= n
		if s[1] == 0 do unordered_remove(&h.spans, i)
		return first, false
	}
	first = h.top
	need := uint(first + n) * LOKI_PAGE
	if need > h.reserved do _loki_out_of_memory()
	if need > h.committed {
		grow := max(need - h.committed, min(max(h.committed / 4, 1 << 20), 64 << 20))
		grow = min((grow + LOKI_PAGE - 1) &~ (LOKI_PAGE - 1), h.reserved - h.committed)
		if virtual.commit(rawptr(h.base + uintptr(h.committed)), grow) != nil do _loki_out_of_memory()
		h.committed += grow
		meta := (h.committed / LOKI_PAGE) * size_of(Loki_Page)
		if virtual.commit(raw_data(h.pages_mem), meta) != nil do _loki_out_of_memory()
	}
	h.top += n
	return first, true
}

_loki_pages_give :: proc(h: ^Loki_Heap, first, n: int) {
	for i in first ..< first + n do h.pages[i].kind = .Free
	// Join it to a free neighbour, so big blocks find room again.
	for &s in h.spans {
		if s[0] + s[1] == first {
			s[1] += n
			return
		}
		if first + n == s[0] {
			s[0] = first
			s[1] += n
			return
		}
	}
	append(&h.spans, [2]int{first, n})
}

// Finds the next free blocks of a class.
_loki_refill :: #force_no_inline proc(h: ^Loki_Heap, c: int) {
	if h.allocated > max(LOKI_GC_MIN, h.live) do _loki_collect(h)
	size := _loki_classes[c]
	r := &h.runs[c]
	for len(h.partial[c]) > 0 {
		pi := h.partial[c][len(h.partial[c]) - 1]
		pg := &h.pages[pi]
		i := pg.count
		for w := 0; w * 64 < pg.count; w += 1 {
			if pg.used[w] == max(u64) do continue
			i = w * 64 + int(intrinsics.count_trailing_zeros(~pg.used[w]))
			break
		}
		if i >= pg.count {
			pop(&h.partial[c]) // full
			continue
		}
		n := 0
		for i + n < pg.count && pg.used[(i + n) / 64] & (1 << uint((i + n) % 64)) == 0 {
			pg.used[(i + n) / 64] |= 1 << uint((i + n) % 64)
			n += 1
		}
		start := h.base + uintptr(pi) * LOKI_PAGE + uintptr(i * size)
		r^ = {start, start + uintptr(n * size), false}
		h.allocated += n * size
		return
	}
	pi, clean := _loki_pages_take(h, 1)
	pg := &h.pages[pi]
	pg^ = {kind = .Small, class = u8(c), size = size, count = LOKI_PAGE / size}
	for i in 0 ..< pg.count do pg.used[i / 64] |= 1 << uint(i % 64)
	start := h.base + uintptr(pi) * LOKI_PAGE
	r^ = {start, start + uintptr(pg.count * size), clean}
	h.allocated += LOKI_PAGE
}

_loki_alloc :: #force_inline proc(h: ^Loki_Heap, size, align: int, zero: bool) -> rawptr {
	if size > LOKI_SMALL_MAX || align > 64 do return _loki_alloc_large(h, size)
	c := int(_loki_class_of[(size + 15) >> 4])
	if align > 16 {
		for c < len(_loki_classes) && _loki_classes[c] % align != 0 do c += 1
	}
	r := &h.runs[c]
	if r.at >= r.end do _loki_refill(h, c)
	p := r.at
	r.at += uintptr(_loki_classes[c])
	if zero && !r.clean do mem.zero(rawptr(p), size)
	return rawptr(p)
}

_loki_alloc_large :: proc(h: ^Loki_Heap, size: int) -> rawptr {
	if h.allocated > max(LOKI_GC_MIN, h.live) do _loki_collect(h)
	n := (size + LOKI_PAGE - 1) / LOKI_PAGE
	pi, clean := _loki_pages_take(h, n)
	h.pages[pi].kind = .Large
	h.pages[pi].size = size
	h.pages[pi].pages = n
	h.pages[pi].used[0] = 1
	h.pages[pi].marked[0] = 0
	for i in 1 ..< n {
		h.pages[pi + i].kind = .Tail
		h.pages[pi + i].pages = i
	}
	h.allocated += size
	p := rawptr(h.base + uintptr(pi) * LOKI_PAGE)
	if !clean do mem.zero(p, size)
	return p
}

// The block that `p` points into.
_loki_find :: #force_inline proc(h: ^Loki_Heap, p: uintptr) -> (pg: ^Loki_Page, i: int, start: uintptr, size: int) {
	if p < h.base do return
	pi := int((p - h.base) / LOKI_PAGE)
	if pi >= h.top do return
	pg = &h.pages[pi]
	switch pg.kind {
	case .Free:
		return nil, 0, 0, 0
	case .Small:
		page := h.base + uintptr(pi) * LOKI_PAGE
		i = int(p - page) / pg.size
		if i >= pg.count || pg.used[i / 64] & (1 << uint(i % 64)) == 0 do return nil, 0, 0, 0
		return pg, i, page + uintptr(i * pg.size), pg.size
	case .Tail:
		pi -= pg.pages
		pg = &h.pages[pi]
		fallthrough
	case .Large:
		return pg, 0, h.base + uintptr(pi) * LOKI_PAGE, pg.size
	}
	return
}

_loki_free :: proc(h: ^Loki_Heap, p: rawptr) {
	pg, i, start, _ := _loki_find(h, uintptr(p))
	if pg == nil || start != uintptr(p) do return
	if pg.kind == .Large {
		_loki_pages_give(h, int((start - h.base) / LOKI_PAGE), pg.pages)
		return
	}
	pg.used[i / 64] &~= 1 << uint(i % 64) // the next collection hands it out again
}

_loki_heap_proc :: proc(
	data: rawptr, mode: mem.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location,
) -> ([]u8, mem.Allocator_Error) {
	h := (^Loki_Heap)(data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		return ([^]u8)(_loki_alloc(h, size, align, mode == .Alloc))[:size], nil
	case .Free:
		if old != nil do _loki_free(h, old)
		return nil, nil
	case .Resize, .Resize_Non_Zeroed:
		if old == nil do return ([^]u8)(_loki_alloc(h, size, align, mode == .Resize))[:size], nil
		if size == 0 {
			_loki_free(h, old)
			return nil, nil
		}
		pg, _, start, _ := _loki_find(h, uintptr(old))
		if pg != nil && start == uintptr(old) {
			room := pg.size if pg.kind == .Small else pg.pages * LOKI_PAGE
			if size <= room {
				if pg.kind == .Large do pg.size = size
				if mode == .Resize && size > old_size do mem.zero(rawptr(uintptr(old) + uintptr(old_size)), size - old_size)
				return ([^]u8)(old)[:size], nil
			}
		}
		p := _loki_alloc(h, size, align, mode == .Resize)
		mem.copy_non_overlapping(p, old, min(size, old_size))
		_loki_free(h, old)
		return ([^]u8)(p)[:size], nil
	case .Query_Features:
		if set := (^mem.Allocator_Mode_Set)(old); set != nil {
			set^ = {.Alloc, .Alloc_Non_Zeroed, .Free, .Resize, .Resize_Non_Zeroed, .Query_Features}
		}
		return nil, nil
	case .Free_All, .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	return nil, .Mode_Not_Implemented
}

_loki_mark :: #force_inline proc(h: ^Loki_Heap, p: uintptr) {
	pg, i, start, size := _loki_find(h, p)
	if pg == nil do return
	bit := u64(1) << uint(i % 64)
	if pg.marked[i / 64] & bit != 0 do return
	pg.marked[i / 64] |= bit
	append(&h.stack, [2]uintptr{start, start + uintptr(size)})
}

// Marks everything reachable from the words in [lo, hi).
_loki_scan :: proc(h: ^Loki_Heap, lo, hi: uintptr) {
	for at := (lo + 7) &~ 7; at + 8 <= hi; at += 8 do _loki_mark(h, (^uintptr)(at)^)
	for len(h.stack) > 0 {
		b := pop(&h.stack)
		for at := b[0]; at + 8 <= b[1]; at += 8 do _loki_mark(h, (^uintptr)(at)^)
	}
}

// Frees every block nothing points to. Returns how many.
_loki_collect :: #force_inline proc(h: ^Loki_Heap) -> int {
	// Calls that returned left pointers behind where the mark phase will keep its
	// own variables: wipe that part of the stack.
	_loki_wipe_stack()
	return _loki_collect_from_here(h)
}
// Only the stack above this small frame is searched, not the collector's own.
_loki_collect_from_here :: #force_no_inline proc(h: ^Loki_Heap) -> int {
	here: uintptr
	return _loki_mark_and_sweep(h, uintptr(&here))
}
_loki_wipe_stack :: #force_no_inline proc "contextless" () {
	old: [4096]u8 = ---
	intrinsics.mem_zero_volatile(&old, size_of(old))
}
_loki_mark_and_sweep :: #force_no_inline proc(h: ^Loki_Heap, stack_lo: uintptr) -> (freed: int) {
	regs: libc.jmp_buf // the registers too: a pointer may be nowhere else
	libc.setjmp(&regs)
	// What was handed out in runs but not used yet isn't in use.
	for &r in h.runs {
		if r.at >= r.end do continue
		pi := int((r.at - h.base) / LOKI_PAGE)
		pg := &h.pages[pi]
		page := h.base + uintptr(pi) * LOKI_PAGE
		for i in int(r.at - page) / pg.size ..< int(r.end - page) / pg.size {
			pg.used[i / 64] &~= 1 << uint(i % 64)
		}
		r = {}
	}
	for &pg in h.pages[:h.top] do pg.marked = {}
	_loki_scan(h, uintptr(&regs), uintptr(&regs) + size_of(regs))
	_loki_scan(h, stack_lo, h.stack_hi)
	_loki_scan_globals(h)
	when LOKI_THREADS do _loki_drop_queues(h)

	h.live = 0
	for &p in h.partial do clear(&p)
	for pi := 0; pi < h.top; pi += 1 {
		pg := &h.pages[pi]
		#partial switch pg.kind {
		case .Small:
			left := 0
			for &w, i in pg.used {
				freed += int(intrinsics.count_ones(w &~ pg.marked[i]))
				w &= pg.marked[i]
				left += int(intrinsics.count_ones(w))
			}
			h.live += left * pg.size
			if left == 0 {
				_loki_pages_give(h, pi, 1)
			} else if left < pg.count {
				append(&h.partial[pg.class], pi)
			}
		case .Large:
			if pg.marked[0] == 0 {
				freed += 1
				n := pg.pages
				_loki_pages_give(h, pi, n)
				pi += n - 1
			} else {
				h.live += pg.size
			}
		}
	}
	h.allocated = 0
	return
}

_loki_is_marked :: proc(h: ^Loki_Heap, p: rawptr) -> bool {
	pg, i, _, _ := _loki_find(h, uintptr(p))
	return pg != nil && pg.marked[i / 64] & (1 << uint(i % 64)) != 0
}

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
	index: int,          // the script function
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
	case .Int, .Enum, .Rune:
		return _loki_box(LOKI_T_U64, u64(_loki_int(t, p))) if t.unsigned else _loki_box(LOKI_T_INT, _loki_int(t, p))
	case .Float:
		return _loki_box(LOKI_T_FLOAT, _loki_float(t, p))
	}
	q := _loki_new(t.size)
	mem.copy(q, p, t.size)
	return {tid, q}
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

_loki_fn_info :: proc(call: rawptr) -> ^Loki_Fn {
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
	case .Int, .Enum, .Rune:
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
		f := _loki_fn_info((^Loki_Raw_Fn)(p).call)
		if f == nil do strings.write_string(b, "null")
		else do fmt.sbprintf(b, "<fn %s>", f.name)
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

// format(): `{}`, `{:.2f}`, `{:x}` and `%s`, `%d`, `%.2f`, `%x`, `%v`.
_loki_format :: proc(tmpl: string, args: ..Loki_Any) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	b := strings.builder_make()
	write_spec :: proc(b: ^strings.Builder, a: Loki_Any, spec: string) {
		a := a
		t, p := &_loki_types[a.tid], a.ptr
		if t.kind == .Interface do t, p = _loki_unbox((^Loki_Any)(p))
		last := spec[len(spec) - 1] if spec != "" else 0
		if t == nil || last != 'x' && last != 'X' && last != 'd' && last != 'f' {
			if t == nil do strings.write_string(b, "null")
			else do _loki_write(b, t, p)
			return
		}
		is_float := t.kind == .Float
		is_int := t.kind == .Int || t.kind == .Enum || t.kind == .Rune
		if last == 'f' {
			f := _loki_float(t, p) if is_float else 0
			if is_int do f = f64(u64(_loki_int(t, p))) if t.unsigned else f64(_loki_int(t, p))
			if dot := strings.index_byte(spec, '.'); dot >= 0 {
				prec := 0
				for c in transmute([]u8)spec[dot + 1:] do if c >= '0' && c <= '9' do prec = prec * 10 + int(c - '0')
				fmt.sbprintf(b, "%.*f", prec, f)
			} else {
				fmt.sbprintf(b, "%f", f)
			}
			return
		}
		x := _loki_int(t, p) if is_int else i64(_loki_float(t, p) if is_float else 0)
		if t.unsigned {
			switch last {
			case 'x': fmt.sbprintf(b, "%x", u64(x))
			case 'X': fmt.sbprintf(b, "%X", u64(x))
			case:     fmt.sbprintf(b, "%d", u64(x))
			}
			return
		}
		switch last {
		case 'x': fmt.sbprintf(b, "%x", x)
		case 'X': fmt.sbprintf(b, "%X", x)
		case:     fmt.sbprintf(b, "%d", x)
		}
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

// As in the VM (loki/spawn.odin): a spawned function runs on a thread with its
// own heap and its own copy of the globals. Messages are copied through a buffer
// that belongs to neither side.

Loki_Channel :: struct {
	mutex:  sync.Mutex,
	cond:   sync.Cond,
	inbox:  [2][dynamic][]u8, // [s]: waiting to be received by side s
	head:   [2]int,
	refs:   [2]int, // queue values of each end, on any thread or in a message
	closed: [2]bool,
}

Loki_Queue :: struct {
	ch:   ^Loki_Channel,
	side: int,
}

@(thread_local) _loki_is_worker: bool
@(thread_local) _loki_my_queues: [dynamic]^Loki_Queue // hidden from the collector
@(thread_local) _loki_my_start: ^Loki_Start
@(thread_local) _loki_workers: [dynamic]^Loki_Start // started by this thread

_loki_queue_new :: proc(ch: ^Loki_Channel, side: int) -> ^Loki_Queue {
	q := new(Loki_Queue)
	q^ = {ch, side}
	if _loki_my_queues == nil do _loki_my_queues = make([dynamic]^Loki_Queue, runtime.heap_allocator())
	append(&_loki_my_queues, q)
	return q
}

_loki_channel_unref :: proc(ch: ^Loki_Channel, side: int) {
	sync.lock(&ch.mutex)
	ch.refs[side] -= 1
	gone := ch.refs[0] <= 0 && ch.refs[1] <= 0
	sync.cond_broadcast(&ch.cond)
	sync.unlock(&ch.mutex)
	if !gone do return
	context.allocator = runtime.heap_allocator()
	for s in 0 ..< 2 {
		for m in ch.inbox[s][ch.head[s]:] do _loki_message_drop(m)
		delete(ch.inbox[s])
	}
	free(ch)
}

// During a collection: queue values that nothing refers to are let go, so the
// other side learns that nobody is there.
_loki_drop_queues :: proc(h: ^Loki_Heap) {
	for i := 0; i < len(_loki_my_queues); {
		q := _loki_my_queues[i]
		if _loki_is_marked(h, q) {
			i += 1
			continue
		}
		unordered_remove(&_loki_my_queues, i)
		_loki_channel_unref(q.ch, q.side)
	}
}

_loki_queue_send :: proc(at: int, q: ^Loki_Queue, v: Loki_Any) -> bool {
	if q == nil do _loki_panic(at, "send() on a null MessageQueue")
	v := v
	w := _loki_encode_start()
	_loki_encode(&w, &_loki_types[LOKI_T_ANY], &v)
	delete(w.ids)
	ch := q.ch
	sync.lock(&ch.mutex)
	if ch.closed[q.side] || ch.refs[1 - q.side] <= 0 {
		sync.unlock(&ch.mutex)
		_loki_message_drop(w.buf[:])
		return false
	}
	append(&ch.inbox[1 - q.side], w.buf[:])
	sync.cond_broadcast(&ch.cond)
	sync.unlock(&ch.mutex)
	return true
}

_loki_queue_recv :: proc(at: int, q: ^Loki_Queue, block: bool) -> (v: Loki_Any) {
	if q == nil do _loki_panic(at, "recv() on a null MessageQueue")
	ch, side := q.ch, q.side
	msg: []u8
	looked := false
	sync.lock(&ch.mutex)
	for {
		in_ := &ch.inbox[side]
		if ch.head[side] < len(in_) {
			msg = in_[ch.head[side]]
			in_[ch.head[side]] = nil
			ch.head[side] += 1
			if ch.head[side] == len(in_) {
				clear(in_)
				ch.head[side] = 0
			}
			break
		}
		if !block || ch.closed[1 - side] || ch.refs[1 - side] <= 0 do break
		// The other side may itself be waiting for an end this thread lost.
		if !looked && !sync.cond_wait_with_timeout(&ch.cond, &ch.mutex, 50 * time.Millisecond) {
			looked = true
			sync.unlock(&ch.mutex)
			_loki_collect((^Loki_Heap)(context.allocator.data))
			sync.lock(&ch.mutex)
		} else if looked {
			sync.cond_wait(&ch.cond, &ch.mutex)
		}
	}
	sync.unlock(&ch.mutex)
	if msg == nil do return {}
	r := _loki_decode_start(msg)
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &v)
	_loki_decode_end(&r)
	return v
}

_loki_queue_pending :: proc(at: int, q: ^Loki_Queue) -> i64 {
	if q == nil do _loki_panic(at, "pending() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	return i64(len(q.ch.inbox[q.side]) - q.ch.head[q.side])
}

_loki_queue_close :: proc(at: int, q: ^Loki_Queue) {
	if q == nil do _loki_panic(at, "close() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	q.ch.closed[q.side] = true
	sync.cond_broadcast(&q.ch.cond)
}

_loki_queue_closed :: proc(at: int, q: ^Loki_Queue) -> bool {
	if q == nil do _loki_panic(at, "closed() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	s := q.side
	return (q.ch.closed[1 - s] || q.ch.refs[1 - s] <= 0) && q.ch.head[s] >= len(q.ch.inbox[s])
}

// --- Threads ---

Loki_Start :: struct {
	thread: ^thread.Thread,
	msg:    []u8, // globals, function, state
	ch:     ^Loki_Channel,
	fn_type: int,
	failed: bool, // stopped by a runtime error: its thread never ends
	done:   sync.Sema,
}

_loki_spawn :: proc(at: int, fn_type: int, f: $F, state: Loki_Any) -> ^Loki_Queue {
	f, state := f, state
	if f.call == nil do _loki_panic(at, "spawn of a null function")
	w := _loki_encode_start()
	for i in 0 ..< _loki_global_count {
		tid, p := _loki_global(i)
		_loki_encode(&w, &_loki_types[tid], p)
	}
	_loki_encode(&w, &_loki_types[fn_type], &f)
	_loki_encode(&w, &_loki_types[LOKI_T_ANY], &state)
	delete(w.ids)

	heap := runtime.heap_allocator()
	ch := new(Loki_Channel, heap)
	ch.inbox[0] = make([dynamic][]u8, heap)
	ch.inbox[1] = make([dynamic][]u8, heap)
	ch.refs = {1, 1}
	ws := new(Loki_Start, heap)
	ws.msg, ws.ch, ws.fn_type = w.buf[:], ch, fn_type
	{
		context.allocator = heap
		ws.thread = thread.create(_loki_worker)
	}
	if ws.thread == nil do _loki_panic(at, "spawn: could not create a thread")
	ws.thread.data = ws
	if _loki_workers == nil do _loki_workers = make([dynamic]^Loki_Start, heap)
	append(&_loki_workers, ws)
	thread.start(ws.thread)
	return _loki_queue_new(ch, 0)
}

_loki_worker :: proc(t: ^thread.Thread) {
	ws := (^Loki_Start)(t.data)
	heap := new(Loki_Heap)
	defer free(heap)
	_loki_heap_init(heap, 16 << 30, &ws)
	defer _loki_heap_destroy(heap)
	_loki_is_worker = true
	_loki_my_start = ws
	context.allocator = {_loki_heap_proc, heap}
	_loki_worker_run(ws)
	_loki_worker_end()
}

_loki_worker_run :: #force_no_inline proc(ws: ^Loki_Start) {
	r := _loki_decode_start(ws.msg)
	for i in 0 ..< _loki_global_count {
		tid, p := _loki_global(i)
		_loki_decode(&r, &_loki_types[tid], p)
	}
	f: Loki_Raw_Fn
	state: Loki_Any
	_loki_decode(&r, &_loki_types[ws.fn_type], &f)
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &state)
	_loki_decode_end(&r)
	q := _loki_queue_new(ws.ch, 1)
	(transmute(proc(env: rawptr, q: ^Loki_Queue, state: Loki_Any))f.call)(f.env, q, state)
}

_loki_worker_end :: proc() {
	_loki_join_workers()
	_loki_host_thread_stop()
	sync.post(&_loki_my_start.done)
}

// A runtime error ends only this thread's work. The thread itself stays asleep:
// its stack can't be unwound from here.
_loki_worker_stop :: proc() -> ! {
	_loki_my_start.failed = true
	_loki_worker_end()
	forever: sync.Sema
	for do sync.wait(&forever)
}

// Lets go of this thread's queues, so its workers finish, and waits for them.
_loki_join_workers :: proc() {
	for q in _loki_my_queues do _loki_channel_unref(q.ch, q.side)
	clear(&_loki_my_queues)
	for ws in _loki_workers {
		sync.wait(&ws.done)
		if !ws.failed do thread.join(ws.thread)
	}
	clear(&_loki_workers)
}

// --- Messages: a value and all it refers to, as bytes ---

Loki_Encoder :: struct {
	buf: [dynamic]u8,
	ids: map[rawptr]int, // objects written before: shared and cyclic references
	queues: int,
}

_loki_encode_start :: proc() -> (w: Loki_Encoder) {
	w.buf = make([dynamic]u8, runtime.heap_allocator())
	w.ids = make(map[rawptr]int, runtime.heap_allocator())
	return
}
_loki_put :: proc(w: ^Loki_Encoder, x: $T) {
	x := x
	append(&w.buf, ..mem.ptr_to_bytes(&x))
}
// Writes an object's number; true if its content has to follow.
_loki_put_obj :: proc(w: ^Loki_Encoder, p: rawptr) -> bool {
	id, seen := w.ids[p]
	if !seen {
		id = len(w.ids)
		w.ids[p] = id
	}
	_loki_put(w, id)
	return !seen
}

_loki_encode :: proc(w: ^Loki_Encoder, t: ^Loki_Type, p: rawptr) {
	switch t.kind {
	case .Void, .Null, .Result:
	case .Int, .Float, .Bool, .Enum, .Rune:
		append(&w.buf, ..([^]u8)(p)[:t.size])
	case .Type:
		x := (^^Loki_Type)(p)^
		_loki_put(w, x.index if x != nil else -1)
	case .String, .Binary:
		s := (^string)(p)^
		_loki_put(w, len(s))
		append(&w.buf, s)
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		if s.buf == nil {
			_loki_put(w, -1)
			return
		}
		if _loki_put_obj(w, s.buf) {
			e := _loki_type(t.elem)
			_loki_put(w, s.buf.len)
			for i in 0 ..< s.buf.len do _loki_encode(w, e, _loki_at(s.buf.data, i * e.size))
		}
		_loki_put(w, s.lo)
		_loki_put(w, s.hi)
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do _loki_encode(w, e, _loki_at(p, i * e.size))
	case .Struct, .Table:
		p := p
		if !t.is_value {
			p = (^rawptr)(p)^
			if p == nil {
				_loki_put(w, -1)
				return
			}
			if !_loki_put_obj(w, p) do return
		}
		for f in t.fields do _loki_encode(w, _loki_type(f.type), _loki_at(p, int(f.off)))
	case .Interface:
		a := (^Loki_Any)(p)
		et, ep := _loki_unbox(a)
		_loki_put(w, et.index if et != nil else -1)
		if et != nil do _loki_encode(w, et, ep)
	case .Map:
		m := (^rawptr)(p)^
		if m == nil {
			_loki_put(w, -1)
			return
		}
		if !_loki_put_obj(w, m) do return
		cur := 0
		for {
			k, v := t.ops.next(m, &cur)
			_loki_put(w, k != nil)
			if k == nil do break
			_loki_encode(w, _loki_type(t.key), k)
			_loki_encode(w, _loki_type(t.elem), v)
		}
	case .Func:
		f := (^Loki_Raw_Fn)(p)
		info := _loki_fn_info(f.call)
		_loki_put(w, info)
		if info == nil do return
		#partial switch info.env {
		case .Captures:
			if _loki_put_obj(w, f.env) {
				for c in info.caps do _loki_encode(w, _loki_type(c.type), _loki_at(f.env, int(c.off)))
			}
		case .Receiver:
			_loki_encode(w, _loki_type(info.type), &f.env)
		case .Receiver_Value:
			_loki_encode(w, _loki_type(info.type), f.env)
		}
	case .Queue:
		q := (^^Loki_Queue)(p)^
		if q == nil {
			_loki_put(w, uintptr(0))
			return
		}
		sync.lock(&q.ch.mutex)
		q.ch.refs[q.side] += 1 // the message holds this end
		sync.unlock(&q.ch.mutex)
		_loki_put(w, uintptr(q.ch))
		_loki_put(w, q.side)
	}
}

Loki_Decoder :: struct {
	buf:  []u8,
	at:   int,
	objs: [dynamic]rawptr,
	drop: bool, // only lets go of the queue ends in it
}

_loki_decode_start :: proc(msg: []u8) -> (r: Loki_Decoder) {
	r.buf = msg
	r.objs = make([dynamic]rawptr) // in this thread's heap: the collector sees them
	return
}
_loki_decode_end :: proc(r: ^Loki_Decoder) {
	delete(r.buf, runtime.heap_allocator())
	delete(r.objs)
}
_loki_get :: proc(r: ^Loki_Decoder, $T: typeid) -> (x: T) {
	mem.copy(&x, &r.buf[r.at], size_of(T))
	r.at += size_of(T)
	return
}

_loki_message_drop :: proc(msg: []u8) {
	// Rebuilt in the normal way, just to find the queue ends in it.
	heap := runtime.heap_allocator()
	arena: runtime.Arena
	context.allocator = runtime.arena_allocator(&arena)
	r := Loki_Decoder{buf = msg, objs = make([dynamic]rawptr), drop = true}
	v: Loki_Any
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &v)
	delete(msg, heap)
	runtime.arena_destroy(&arena)
}

_loki_decode :: proc(r: ^Loki_Decoder, t: ^Loki_Type, p: rawptr) {
	switch t.kind {
	case .Void, .Null, .Result:
	case .Int, .Float, .Bool, .Enum, .Rune:
		mem.copy(p, &r.buf[r.at], t.size)
		r.at += t.size
	case .Type:
		i := _loki_get(r, int)
		if i >= 0 do (^^Loki_Type)(p)^ = _loki_type(i)
	case .String, .Binary:
		n := _loki_get(r, int)
		b := make([]u8, n)
		copy(b, r.buf[r.at:])
		r.at += n
		(^string)(p)^ = string(b)
	case .Slice:
		id := _loki_get(r, int)
		s := (^Loki_Raw_Slice)(p)
		if id < 0 {
			s^ = {}
			return
		}
		if id == len(r.objs) {
			s.buf = new(runtime.Raw_Dynamic_Array)
			append(&r.objs, s.buf)
			e := _loki_type(t.elem)
			n := _loki_get(r, int)
			s.buf^ = {_loki_new(n * e.size), n, n, context.allocator}
			for i in 0 ..< n do _loki_decode(r, e, _loki_at(s.buf.data, i * e.size))
		}
		s.buf = (^runtime.Raw_Dynamic_Array)(r.objs[id])
		s.lo = _loki_get(r, int)
		s.hi = _loki_get(r, int)
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do _loki_decode(r, e, _loki_at(p, i * e.size))
	case .Struct, .Table:
		p := p
		if !t.is_value {
			id := _loki_get(r, int)
			if id < 0 {
				(^rawptr)(p)^ = nil
				return
			}
			if id < len(r.objs) {
				(^rawptr)(p)^ = r.objs[id]
				return
			}
			obj := _loki_new(t.obj_size)
			append(&r.objs, obj)
			(^rawptr)(p)^ = obj
			p = obj
		}
		for f in t.fields do _loki_decode(r, _loki_type(f.type), _loki_at(p, int(f.off)))
	case .Interface:
		a := (^Loki_Any)(p)
		a^ = {}
		tid := _loki_get(r, int)
		if tid < 0 do return
		et := _loki_type(tid)
		if _loki_is_direct(et) {
			_loki_decode(r, et, &a.ptr)
		} else {
			a.ptr = _loki_new(et.size)
			_loki_decode(r, et, a.ptr)
		}
		a.tid = tid
	case .Map:
		id := _loki_get(r, int)
		if id < 0 {
			(^rawptr)(p)^ = nil
			return
		}
		if id < len(r.objs) {
			(^rawptr)(p)^ = r.objs[id]
			return
		}
		m := t.ops.make()
		append(&r.objs, m)
		(^rawptr)(p)^ = m
		kt, vt := _loki_type(t.key), _loki_type(t.elem)
		for _loki_get(r, bool) {
			k, v := _loki_new(kt.size), _loki_new(vt.size)
			_loki_decode(r, kt, k)
			_loki_decode(r, vt, v)
			t.ops.put(m, k, v)
		}
	case .Func:
		info := _loki_get(r, ^Loki_Fn)
		f := (^Loki_Raw_Fn)(p)
		f^ = {}
		if info == nil do return
		f.call = info.call
		#partial switch info.env {
		case .Captures:
			id := _loki_get(r, int)
			if id == len(r.objs) {
				append(&r.objs, _loki_new(info.size))
				for c in info.caps do _loki_decode(r, _loki_type(c.type), _loki_at(r.objs[id], int(c.off)))
			}
			f.env = r.objs[id]
		case .Receiver:
			_loki_decode(r, _loki_type(info.type), &f.env)
		case .Receiver_Value:
			f.env = _loki_new(_loki_type(info.type).size)
			_loki_decode(r, _loki_type(info.type), f.env)
		}
	case .Queue:
		(^rawptr)(p)^ = nil
		ch := (^Loki_Channel)(_loki_get(r, uintptr))
		if ch == nil do return
		side := _loki_get(r, int)
		if r.drop do _loki_channel_unref(ch, side)
		else do (^^Loki_Queue)(p)^ = _loki_queue_new(ch, side) // takes over the message's end
	}
}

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
		info := _loki_fn_info(f.call)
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

_loki_entry :: "@app/lv.loki"
_loki_n_funcs :: 354
_loki_files := [?][2]string{
	{"@app/lv.loki", "import \"loki:audio\"; import \"sound\";\nvoid main() { audio.set_offline(true); sound.init(); audio.channel_volume(0,0); audio.channel_volume(1,0); float[] top; for (int t = 0; t < 15; t++) top.push(0); float s = 0; int c = 0; float p = 0;\n for (int i = 0; i < 650; i++) { for (float x : audio.render_offline(1920)) { s += x*x; c += 1; p = max(p, abs(x)); } for (int t = 0; t < audio.track_count() && t < 15; t++) top[t] = max(top[t], audio.level(t)); }\n print(format(\"rms {:.3f} peak {:.6f}\", sqrt(s/float(c)), p), top); }\n"},
	{"@app/race.loki", "// examples/speed/race.loki\n// The race without a picture or a sound: ships, pilots, weapons and laps.\n// speed.loki calls step() and draws what is here; `loki -test` runs whole races.\n//\n// Ships fly in the track's own directions. `yaw` is the way the nose points\n// against the way the track goes, in radians, right positive; `ahead` and\n// `across` are the speed along the track and to the right.\n\nimport \"loki:math\";\nimport \"std:vec3\";\nimport \"std:spline\";\nimport \"track\";\n\nconst int SHIPS = 6;\nconst int LAPS = 3;\n\nconst float THRUST = 58;            // units per second, per second\nconst float TOP_SPEED = 124;\nconst float GRAVITY = 34;\nconst float HOVER = 1.7;            // the height ships float at\nconst float LENGTH = 7.4;           // of a ship\nconst float WIDTH = 4.2;\nconst float MARGIN = 2.2;           // between its middle and a wall\n\nconst float BOLT_SPEED = 330;\nconst float MISSILE_SPEED = 215;\nconst float MINE_ARMED = 0.7;       // seconds\n\nenum Phase { Menu, Countdown, Racing, Results }\nenum Weapon { None, Bolts, Missile, Mines, Shield, Turbo }\nenum What { Bolt, Missile, Mine }\n\n// What a frame of the race looks and sounds like.\nenum Happening { Hit, Explosion, Wall, Bump, Fire, Pickup, SpeedPad, ShieldUp, Turbo, Lap, Finish, Respawn, Count, Go, Land }\n\nstruct Event {\n    Happening what;\n    int ship;               // whose, or -1\n    vec3.Vec3 pos;\n    float force;\n}\n\nstruct Controls {\n    float steer;            // -1 left to 1 right\n    float left, right;      // air brakes, 0 to 1\n    float thrust;\n    bool boost;\n    bool fire;\n}\n\nclass Ship {\n    int id;\n    string name;\n    bool is_player;\n    float skill;            // 1: as fast as the ship can\n\n    float distance;         // along the track\n    float side;\n    float height;\n    float ahead, across, climb;\n    float yaw;\n    float steer;            // the stick, evened out\n    float roll;             // how it looks: leaning into turns, in radians\n    float pitch;\n\n    float energy;           // 0 to 1\n    float boost;            // 0 to 1\n    bool boosting;\n    float turbo_time;       // of a pad or a pickup\n    float shield_time;\n    float spin_time;        // after a hit\n    float dead_time;\n    float grind;            // touching a wall, 0 to 1\n    bool charging;\n\n    Weapon weapon;\n    int ammo;\n    float fire_wait;\n    float pad_wait;\n\n    int lap;                // 0 before the line\n    int place;\n    float lap_time, last_lap, best_lap;\n    bool finished;\n    float finish_time;\n\n    Controls input;\n    float want_side;        // pilots: where to be next to the quick line\n    float think_wait;\n\n    // how far since the start line, over all laps\n    float progress() { return float(lap - 1) * track.path.length + distance; }\n    bool alive() { return dead_time <= 0; }\n}\n\nstruct Shot {\n    What what;\n    int owner;\n    int target;             // a missile's, or -1\n    float distance;\n    float side;\n    float height;\n    float ahead, across;\n    float age;\n    float life;\n}\n\nPhase phase = Phase.Menu;\nShip[] ships;\nShot[] shots;\nEvent[] events;             // since the last frame: speed.loki reads and clears them\nfloat[] pad_rest;           // weapon pads: seconds until each gives again\nfloat clock = 0;            // of the race\nfloat countdown = 0;\nfloat results_time = 0;\nmath.Rng dice;\n\nShip player() { return ships[0]; }\n\nvoid prepare(int seed) {\n    if (track.path == null) track.build();\n    dice = math.rng(seed);\n    string[] who = [\"YOU\", \"HALCYON\", \"VANTA\", \"ORBITAL\", \"KESTREL\", \"NOVA-9\"];\n    ships.clear();\n    shots.clear();\n    pad_rest = make(float[], track.pads.len);\n    clock = 0;\n    results_time = 0;\n    for (int i = 0; i < SHIPS; i++) {\n        // the player starts at the back, on the right\n        int row = i == 0 ? SHIPS - 1 : i - 1;\n        ships.push(Ship{\n            .id = i, .name = who[i], .is_player = i == 0,\n            .skill = 0.985 - float(i) * 0.013,\n            .distance = track.path.length - 16 - float(row) * 11,\n            .side = row % 2 == 0 ? -4.5 : 4.5,\n            .height = HOVER, .energy = 1, .boost = 1, .place = row + 1,\n        });\n    }\n}\n\nvoid start(int seed) {\n    prepare(seed);\n    phase = Phase.Countdown;\n    countdown = 3.999;\n    emit(.Count, -1, vec3.zero(), 3);\n}\n\n// The race goes by itself behind the menu.\nvoid demo(int seed) {\n    prepare(seed);\n    phase = Phase.Menu;\n}\n\nvoid emit(Happening what, int ship, vec3.Vec3 pos, float force = 1) {\n    if (events.len < 200) events.push(Event{.what = what, .ship = ship, .pos = pos, .force = force});\n}\n\nspline.Frame frame_of(Ship s) { return track.path.at(s.distance); }\nvec3.Vec3 position(Ship s) { return frame_of(s).offset(s.side, s.height); }\n\n// ---------------------------------------------------------------------------\n// One step\n// ---------------------------------------------------------------------------\n\nvoid step(float dt) {\n    if (phase == Phase.Countdown) {\n        int before = int(countdown);\n        countdown -= dt;\n        if (int(countdown) != before && countdown >= 1) emit(.Count, -1, vec3.zero(), float(int(countdown)));\n        for (Ship s : ships) hover(s, track.climb_at(s.distance), dt);\n        if (countdown >= 1) return;\n        phase = Phase.Racing;\n        emit(.Go, -1, vec3.zero());\n    }\n    clock += dt;\n    if (phase == Phase.Results) results_time += dt;\n\n    for (Ship s : ships) {\n        if (!s.is_player || s.finished || phase == Phase.Menu) think(s, dt);\n        fly(s, dt);\n    }\n    for (int i = 0; i < ships.len; i++) {\n        for (int j = i + 1; j < ships.len; j++) touch(ships[i], ships[j]);\n    }\n    for (int i = 0; i < pad_rest.len; i++) pad_rest[i] = max(pad_rest[i] - dt, 0);\n    for (Ship s : ships) use_pads(s);\n    for (Ship s : ships) if (s.input.fire) fire(s);\n    move_shots(dt);\n    rank();\n}\n\n// The cushion of air under a ship, in the track's own upward direction.\nvoid hover(Ship s, float dip, float dt) {\n    float lift = -GRAVITY - dip * s.ahead * s.ahead;\n    // it pushes hard and hardly pulls, so a ship can leave the track over a crest\n    if (s.height < HOVER) lift += GRAVITY + (HOVER - s.height) * 70 - s.climb * 9;\n    else if (s.height < HOVER * 2) lift += GRAVITY * (1 - (s.height - HOVER) / HOVER) - s.climb * 2.5;\n    s.climb += lift * dt;\n    s.height += s.climb * dt;\n    if (s.height < 0.6) {\n        if (s.climb < -8) emit(.Land, s.id, position(s), clamp(-s.climb / 30, 0, 1));\n        s.height = 0.6;\n        s.climb = max(s.climb * -0.3, 0);\n    }\n}\n\nvoid fly(Ship s, float dt) {\n    s.fire_wait = max(s.fire_wait - dt, 0);\n    s.pad_wait = max(s.pad_wait - dt, 0);\n    s.turbo_time = max(s.turbo_time - dt, 0);\n    s.shield_time = max(s.shield_time - dt, 0);\n    s.spin_time = max(s.spin_time - dt, 0);\n    if (!s.finished) s.lap_time += dt;\n    if (!s.alive()) {\n        s.dead_time -= dt;\n        if (s.alive()) respawn(s);\n        return;\n    }\n\n    Controls in = s.input;\n    float turn = track.turn_at(s.distance);\n    float air = in.right - in.left;                     // the brakes turn, too\n    float brakes = in.right + in.left;\n    float speed = sqrt(s.ahead * s.ahead + s.across * s.across);\n    bool flying = s.height > HOVER * 2.4;\n    float hold = flying ? 0.45 : 1.0;\n\n    // the nose\n    s.steer = math.damp(s.steer, clamp(in.steer, -1, 1), 9, dt);\n    float rate = s.steer * 1.25 + air * 0.85 * clamp(speed / 60, 0, 1);\n    if (s.spin_time > 0) rate += sin(s.spin_time * 22) * 1.6;\n    s.yaw += rate * hold * dt;\n    // hands off the stick, the ship slowly follows the track by itself\n    if (abs(in.steer) < 0.1 && air == 0) s.yaw = math.damp(s.yaw, 0, 1.4 * hold, dt);\n\n    // the speed, along the nose and sideways of it\n    float c = cos(s.yaw);\n    float n = sin(s.yaw);\n    float along = s.ahead * c + s.across * n;\n    float slip = s.across * c - s.ahead * n;\n\n    s.boosting = in.boost && s.boost > 0 && in.thrust > 0;\n    if (s.boosting) s.boost = max(s.boost - 0.34 * dt, 0);\n    else s.boost = min(s.boost + 0.035 * dt, 1);\n    float power = in.thrust;\n    if (s.boosting) power += 0.55;\n    if (s.turbo_time > 0) power += 0.9;\n    if (s.spin_time > 0) power *= 0.4;\n    float top = TOP_SPEED * (s.is_player ? 1.0 : s.skill);\n    float drag = along * abs(along) / (top * top) + brakes * 0.32 * clamp(along / 40, 0, 1);\n    along += (power - drag) * THRUST * dt;\n    if (in.thrust == 0) along -= clamp(along, -1, 1) * 9 * dt;\n    slip *= exp(-(brakes > 0 ? 2.1 : 3.4) * hold * dt);\n\n    s.ahead = along * c - slip * n;\n    s.across = along * n + slip * c;\n\n    // on the inside of a turn, the same distance takes you further\n    float gone = s.ahead * dt / max(1 - turn * s.side, 0.4);\n    float old_distance = s.distance;\n    s.distance += gone;\n    s.side += s.across * dt;\n\n    // the track turns away under it\n    float bend = turn * gone;\n    s.yaw = clamp(math.wrap_angle(s.yaw - bend), -1.9, 1.9);\n    float ahead = s.ahead;\n    s.ahead += s.across * bend;\n    s.across -= ahead * bend;\n\n    hover(s, track.climb_at(s.distance), dt);\n    walls(s, dt);\n    lap(s, old_distance);\n\n    // the pit lane\n    s.charging = track.in_pit(s.distance, s.side) && s.energy < 1;\n    if (s.charging) s.energy = min(s.energy + 0.30 * dt, 1);\n\n    s.roll = math.damp(s.roll, clamp(s.steer * 0.55 + air * 0.4, -0.95, 0.95), 7, dt);\n    s.pitch = math.damp(s.pitch, clamp(s.climb * 0.02 + brakes * 0.04 - (s.boosting ? 0.05 : 0.0), -0.3, 0.3), 6, dt);\n}\n\nvoid walls(Ship s, float dt) {\n    float limit = track.HALF_WIDTH - MARGIN;\n    if (abs(s.side) <= limit) {\n        s.grind = max(s.grind - dt * 6, 0);\n        return;\n    }\n    float way = sign(s.side);\n    float impact = s.across * way;\n    s.side = limit * way;\n    if (impact > 0) {\n        s.across = -s.across * 0.3;\n        if (impact > 6 && s.grind < 0.5) {\n            s.ahead *= 1 - clamp(impact * 0.006, 0, 0.3);\n            hurt(s, clamp(impact * 0.0022, 0, 0.12), -1);\n            emit(.Wall, s.id, frame_of(s).offset(s.side + MARGIN * way, s.height), clamp(impact / 40, 0.2, 1));\n        }\n    }\n    // the wall turns the nose back along the track\n    if (s.yaw * way > 0) s.yaw = math.damp(s.yaw, 0, 6, dt);\n    s.ahead -= clamp(s.ahead, -1, 1) * 16 * dt;\n    s.grind = 1;\n}\n\nvoid lap(Ship s, float old_distance) {\n    float len = track.path.length;\n    if (s.distance >= len) {\n        s.distance -= len;\n        s.lap++;\n        if (s.finished) return;\n        if (s.lap > 1) {\n            s.last_lap = s.lap_time;\n            if (s.best_lap == 0 || s.lap_time < s.best_lap) s.best_lap = s.lap_time;\n        }\n        s.lap_time = 0;\n        if (s.lap > LAPS && phase != Phase.Menu) {\n            s.finished = true;\n            s.finish_time = clock;\n            emit(.Finish, s.id, position(s));\n            if (s.is_player) { phase = Phase.Results; results_time = 0; }\n        } else if (s.lap > 1) {\n            emit(.Lap, s.id, position(s));\n        }\n    } else if (s.distance < 0) {        // backwards over the line\n        s.distance += len;\n        s.lap--;\n    }\n}\n\nvoid hurt(Ship s, float amount, int by) {\n    if (s.shield_time > 0 || !s.alive() || s.finished) return;\n    s.energy -= amount;\n    if (s.energy > 0) return;\n    s.energy = 0;\n    s.dead_time = 2.4;\n    s.weapon = Weapon.None;\n    s.ammo = 0;\n    emit(.Explosion, s.id, position(s), 1.5);\n}\n\nvoid respawn(Ship s) {\n    s.dead_time = 0;\n    s.energy = 0.65;\n    s.boost = max(s.boost, 0.4);\n    s.shield_time = 2.5;\n    s.side = 0; s.height = 5; s.climb = 0;\n    s.ahead = 45; s.across = 0; s.yaw = 0; s.steer = 0; s.spin_time = 0; s.turbo_time = 0;\n    emit(.Respawn, s.id, position(s));\n}\n\n// Two ships side by side push each other away; one behind the other trade speed.\nvoid touch(Ship a, Ship b) {\n    if (!a.alive() || !b.alive()) return;\n    float along = track.path.gap(a.distance, b.distance);\n    if (abs(along) > LENGTH) return;\n    float beside = b.side - a.side;\n    if (abs(beside) > WIDTH || abs(a.height - b.height) > 3) return;\n    float by_side = (WIDTH - abs(beside)) / WIDTH;\n    float by_length = (LENGTH - abs(along)) / LENGTH;\n    float hit;\n    if (by_side < by_length) {\n        float way = beside >= 0 ? 1.0 : -1.0;\n        float push = (WIDTH - abs(beside)) * 0.5;\n        a.side -= push * way;\n        b.side += push * way;\n        hit = max((a.across - b.across) * way, 0);\n        a.across -= hit * 0.75 * way;\n        b.across += hit * 0.75 * way;\n    } else {\n        float way = along >= 0 ? 1.0 : -1.0;\n        float push = (LENGTH - abs(along)) * 0.5;\n        a.distance = max(a.distance - push * way, 0);\n        b.distance = max(b.distance + push * way, 0);\n        hit = max((a.ahead - b.ahead) * way, 0);\n        a.ahead -= hit * 0.6 * way;\n        b.ahead += hit * 0.6 * way;\n    }\n    if (hit > 5) {\n        hurt(a, clamp(hit * 0.0015, 0, 0.06), b.id);\n        hurt(b, clamp(hit * 0.0015, 0, 0.06), a.id);\n        emit(.Bump, a.id, vec3.lerp(position(a), position(b), 0.5), clamp(hit / 30, 0.2, 1));\n    }\n}\n\nvoid rank() {\n    for (Ship s : ships) {\n        int place = 1;\n        for (Ship o : ships) {\n            if (o.id == s.id) continue;\n            bool before = s.finished && o.finished ? o.finish_time < s.finish_time\n                        : s.finished != o.finished ? o.finished\n                        : o.progress() > s.progress();\n            if (before) place++;\n        }\n        s.place = place;\n    }\n}\n\n// the ships, first to last\nShip[] standings() {\n    Ship[] r = [s for s in ships];\n    sort(r, fn(Ship a, Ship b) -> bool { return a.place < b.place; });\n    return r;\n}\n\n// ---------------------------------------------------------------------------\n// Pads and weapons\n// ---------------------------------------------------------------------------\n\nvoid use_pads(Ship s) {\n    if (!s.alive() || s.height > HOVER * 2.4) return;\n    for (int i = 0; i < track.pads.len; i++) {\n        track.Pad p = track.pads[i];\n        if (abs(s.side - p.side) > track.PAD_HALF + 1.2 || abs(track.path.gap(p.distance, s.distance)) > track.PAD_LENGTH / 2) continue;\n        if (p.kind == track.PadKind.Speed) {\n            if (s.turbo_time < 0.5) emit(.SpeedPad, s.id, position(s));\n            s.turbo_time = max(s.turbo_time, 0.8);\n            s.boost = min(s.boost + 0.004, 1);\n        } else if (pad_rest[i] <= 0 && s.weapon == Weapon.None && !s.finished) {\n            pad_rest[i] = 4;\n            give(s);\n        }\n    }\n}\n\nvoid give(Ship s) {\n    Weapon[] bag = [Weapon.Bolts, Weapon.Bolts, Weapon.Missile, Weapon.Mines, Weapon.Mines, Weapon.Shield, Weapon.Turbo];\n    // nobody ahead: nothing to shoot at\n    if (s.place == 1) bag = [Weapon.Mines, Weapon.Mines, Weapon.Shield, Weapon.Turbo];\n    s.weapon = bag[dice.next_int(0, bag.len - 1)];\n    s.ammo = s.weapon == Weapon.Bolts ? 6 : s.weapon == Weapon.Mines ? 4 : 1;\n    s.fire_wait = 0.25;\n    emit(.Pickup, s.id, position(s));\n}\n\nvoid fire(Ship s) {\n    if (s.weapon == Weapon.None || s.fire_wait > 0 || !s.alive()) return;\n    s.ammo--;\n    switch (s.weapon) {\n        case .Bolts:\n            s.fire_wait = 0.16;\n            float wing = s.ammo % 2 == 0 ? 1.5 : -1.5;\n            shots.push(Shot{\n                .what = .Bolt, .owner = s.id, .target = -1,\n                .distance = s.distance + 4, .side = s.side + wing, .height = s.height,\n                .ahead = s.ahead * 0.4 + BOLT_SPEED * cos(s.yaw), .across = BOLT_SPEED * sin(s.yaw) * 0.6, .life = 1.1,\n            });\n            emit(.Fire, s.id, position(s), 0.5);\n        case .Missile:\n            shots.push(Shot{\n                .what = .Missile, .owner = s.id, .target = ship_ahead(s),\n                .distance = s.distance + 4, .side = s.side, .height = s.height,\n                .ahead = max(MISSILE_SPEED, s.ahead + 60), .life = 4,\n            });\n            emit(.Fire, s.id, position(s), 1);\n        case .Mines:\n            s.fire_wait = 0.22;\n            shots.push(Shot{\n                .what = .Mine, .owner = s.id, .target = -1,\n                .distance = track.path.place(s.distance - 5), .side = s.side + dice.next_range(-1.5, 1.5), .height = 1.2, .life = 25,\n            });\n            emit(.Fire, s.id, position(s), 0.3);\n        case .Shield:\n            s.shield_time = 6;\n            emit(.ShieldUp, s.id, position(s));\n        case .Turbo:\n            s.turbo_time = 2.2;\n            emit(.Turbo, s.id, position(s));\n    }\n    if (s.ammo <= 0) {\n        s.weapon = Weapon.None;\n        s.fire_wait = 0.5;\n    }\n}\n\n// the nearest one within reach of a missile, or -1\nint ship_ahead(Ship s) {\n    int best = -1;\n    float nearest = 420;\n    for (Ship o : ships) {\n        if (o.id == s.id || !o.alive() || o.finished) continue;\n        float gap = track.path.gap(s.distance, o.distance);\n        if (gap > 0 && gap < nearest) { nearest = gap; best = o.id; }\n    }\n    return best;\n}\n\nvoid move_shots(float dt) {\n    int i = 0;\n    while (i < shots.len) {\n        Shot b = shots[i];\n        b.age += dt;\n        float turn = track.turn_at(b.distance);\n        if (b.what == What.Missile) {\n            float want = track.lane_at(b.distance);\n            if (b.target >= 0 && ships[b.target].alive()) {\n                Ship t = ships[b.target];\n                if (abs(track.path.gap(b.distance, t.distance)) < 160) want = t.side;\n            }\n            b.across = clamp((want - b.side) * 5, -45, 45);\n        } else if (b.what == What.Bolt) {\n            b.across -= b.ahead * turn * b.ahead * dt * 0.8;     // nearly straight on, where the track turns\n        }\n        b.distance = track.path.place(b.distance + b.ahead * dt);\n        b.side += b.across * dt;\n        bool gone = b.age > b.life;\n        if (abs(b.side) > track.HALF_WIDTH) {\n            gone = true;\n            emit(.Hit, -1, shot_position(b), 0.3);\n        }\n        for (Ship s : ships) {\n            if (gone || !s.alive()) continue;\n            if (s.id == b.owner && (b.what != What.Mine || b.age < MINE_ARMED * 2)) continue;\n            if (b.what == What.Mine && b.age < MINE_ARMED) continue;\n            float reach = 3.0 + b.ahead * dt;\n            if (abs(track.path.gap(b.distance, s.distance)) > reach || abs(s.side - b.side) > 2.7 || abs(s.height - b.height) > 4) continue;\n            gone = true;\n            strike(s, b);\n        }\n        if (gone) {\n            shots.remove(i);\n        } else {\n            shots[i] = b;\n            i++;\n        }\n    }\n}\n\nvec3.Vec3 shot_position(Shot b) { return track.path.at(b.distance).offset(b.side, b.height); }\n\nvoid strike(Ship s, Shot b) {\n    vec3.Vec3 pos = shot_position(b);\n    emit(b.what == What.Bolt ? Happening.Hit : Happening.Explosion, s.id, pos, b.what == What.Bolt ? 0.6 : 1.0);\n    if (s.shield_time > 0) return;\n    float slow = b.what == What.Bolt ? 0.88 : 0.5;\n    s.ahead *= slow;\n    s.spin_time = b.what == What.Bolt ? 0.25 : 0.9;\n    s.climb += b.what == What.Bolt ? 1 : 9;\n    s.turbo_time = 0;\n    hurt(s, b.what == What.Bolt ? 0.07 : b.what == What.Mine ? 0.18 : 0.26, b.owner);\n}\n\n// ---------------------------------------------------------------------------\n// The pilots\n// ---------------------------------------------------------------------------\n\nvoid think(Ship s, float dt) {\n    Controls c = Controls{.thrust = 1};\n    if (!s.alive()) { s.input = c; return; }\n\n    s.think_wait -= dt;\n    if (s.think_wait <= 0) {\n        s.think_wait = dice.next_range(1.0, 2.4);\n        s.want_side = dice.next_range(-3.5, 3.5);\n    }\n    float limit = track.HALF_WIDTH - 3.5;\n    float want = track.lane_at(s.distance + 10) + s.want_side;\n    if (s.weapon == Weapon.None) want = lerp(want, pad_side(s, want), 0.8);\n    if (s.energy < 0.45 && track.path.gap(s.distance, track.pit_from) < 160 && track.path.gap(s.distance, track.pit_to) > 0) {\n        want = (track.PIT_INNER - track.HALF_WIDTH) / 2;\n    }\n    // round ships and mines\n    for (Ship o : ships) {\n        if (o.id == s.id || !o.alive()) continue;\n        float gap = track.path.gap(s.distance, o.distance);\n        if (gap > 0 && gap < 34 && o.ahead < s.ahead + 4 && abs(o.side - want) < 4.6) {\n            want = o.side + (want >= o.side ? 5.2 : -5.2);\n            if (abs(want) > limit) want = o.side - sign(want) * 5.2;\n        }\n    }\n    for (Shot b : shots) {\n        if (b.what != What.Mine) continue;\n        float gap = track.path.gap(s.distance, b.distance);\n        if (gap > 0 && gap < 70 && abs(b.side - want) < 4) want = b.side + (b.side > 0 ? -5.0 : 5.0);\n    }\n    want = clamp(want, -limit, limit);\n\n    float look = 16 + s.ahead * 0.32;\n    float turn = track.turn_at(s.distance + s.ahead * 0.22);\n    float aim = atan2(want - s.side, look) - s.across * 0.004;\n    // what the ship has to turn to stay on the track, and the error on top\n    float need = turn * s.ahead + (aim - s.yaw) * 4.5;\n    c.steer = clamp(need / 1.25, -1, 1);\n    if (need > 1.35)  c.right = clamp((need - 1.35) * 1.6, 0, 1);\n    if (need < -1.35) c.left  = clamp((-1.35 - need) * 1.6, 0, 1);\n\n    // leaders ease off a little and stragglers push: a race stays a race\n    if (!s.finished && phase == Phase.Racing) {\n        float lead = s.progress() - player().progress();\n        if (lead > 90) c.thrust = 1 - clamp((lead - 90) / 900, 0, 0.2);\n        c.boost = lead < -60 && abs(turn) < 0.003 && s.boost > 0.2;\n    }\n    if (s.finished) c.thrust = 0.6;\n\n    c.fire = s.fire_wait <= 0 && wants_to_fire(s, turn);\n    s.input = c;\n}\n\n// the side of a pad coming up near the way it wants to go\nfloat pad_side(Ship s, float want) {\n    float r = want;\n    float nearest = 110;\n    for (int i = 0; i < track.pads.len; i++) {\n        track.Pad p = track.pads[i];\n        float gap = track.path.gap(s.distance, p.distance);\n        if (gap < 0 || gap > nearest || abs(p.side - s.side) > 8 || pad_rest[i] > 1) continue;\n        nearest = gap;\n        r = p.side;\n    }\n    return r;\n}\n\nbool wants_to_fire(Ship s, float turn) {\n    if (s.weapon == Weapon.None || s.finished || clock < 4) return false;\n    if (s.weapon == Weapon.Turbo) return abs(turn) < 0.0025;\n    if (s.weapon == Weapon.Shield) {\n        for (Shot b : shots) {\n            if (b.owner == s.id) continue;\n            float gap = track.path.gap(b.distance, s.distance);\n            if (abs(gap) < 60 && abs(b.side - s.side) < 5) return true;\n        }\n        return s.energy < 0.4;\n    }\n    for (Ship o : ships) {\n        if (o.id == s.id || !o.alive() || o.finished) continue;\n        float gap = track.path.gap(s.distance, o.distance);\n        if (s.weapon == Weapon.Mines && gap < -8 && gap > -70 && abs(o.side - s.side) < 5) return true;\n        if (s.weapon == Weapon.Missile && gap > 25 && gap < 260) return dice.next_float() < 0.02;\n        if (s.weapon == Weapon.Bolts && gap > 6 && gap < 110 && abs(o.side - s.side) < 2.4 && abs(turn) < 0.004) return true;\n    }\n    return false;\n}\n\n// ---------------------------------------------------------------------------\n// loki -test examples/speed/race.loki\n// ---------------------------------------------------------------------------\n\n// Six pilots race; the player's ship is flown by one, too.\nvoid run_race(int seed, float longest) {\n    start(seed);\n    ships[0].is_player = false;\n    while (clock < longest && [s for s in ships if !s.finished].len > 0) {\n        step(1.0 / 120.0);\n        events.clear();\n        for (Ship s : ships) {\n            assert(!is_nan(s.distance + s.side + s.height + s.ahead + s.yaw), \"a ship is nowhere\");\n            assert(s.distance >= 0 && s.distance <= track.path.length && abs(s.side) <= track.HALF_WIDTH && s.height > 0, s.name + \" left the track\");\n        }\n    }\n}\n\ntest \"every pilot finishes the race\" {\n    run_race(7, 240);\n    bool[] seen = make(bool[], SHIPS + 1);\n    for (Ship s : ships) {\n        assert(s.finished && s.lap > LAPS && s.best_lap > 20 && s.best_lap < 70, s.name + \" \" + string(s.lap) + \" laps, best \" + string(s.best_lap));\n        assert(!seen[s.place]);\n        seen[s.place] = true;\n    }\n    Ship[] order = standings();\n    for (int i = 1; i < order.len; i++) assert(order[i - 1].finish_time <= order[i].finish_time);\n}\n\ntest \"a ship without a pilot stays on the track\" {\n    start(3);\n    while (phase == Phase.Countdown) step(0.01);\n    ships[0].input = Controls{.thrust = 1, .steer = 1, .boost = true};\n    for (int i = 0; i < 2000; i++) step(0.01);\n    assert(abs(player().side) <= track.HALF_WIDTH && player().place == SHIPS);\n}\n"},
	{"@app/sound.loki", "// examples/speed/sound.loki\n// Engine, weapons and music, all made by the synthesizer in loki:audio.\n\nimport \"loki:audio\";\nimport \"race\";\n\n// tracks of the synthesizer\nconst int ENGINE = 0;\nconst int WIND = 1;\nconst int SHOT = 2;\nconst int BOOM = 3;\nconst int CHIME = 4;\nconst int SCRAPE = 5;\nconst int BEEP = 6;\nconst int METAL = 7;        // struck hulls\nconst int MUSIC = 8;        // and up: kick, snare, hat, bass, lead, crash, open hat\n\nbool music_on = true;\nint song = -1;\naudio.MidiClip tune;\nint engine_note = 0;\n\naudio.Instrument voice(audio.Wave wave, float attack, float decay, float sustain, float release, float cutoff, float volume) {\n    audio.Instrument i = audio.instrument(wave);\n    i.attack = attack; i.decay = decay; i.sustain = sustain; i.release = release;\n    i.cutoff = cutoff; i.volume = volume;\n    return i;\n}\n\n// one of the band: how loud, and how far away\naudio.Instrument player(audio.Instrument i, float volume, float reverb) {\n    i.volume = volume;\n    i.reverb = reverb;\n    return i;\n}\n\nvoid init() {\n    audio.Instrument engine = voice(.Saw, 0.3, 0.1, 1, 0.3, 500, 0.16);\n    engine.osc2 = audio.osc(.Saw, 0.8, 0, 14);\n    engine.osc3 = audio.osc(.Square, 0.5, -12, -6);\n    engine.resonance = 0.3;\n    engine.mono = true;\n    audio.set_instrument(ENGINE, engine);\n\n    audio.Instrument wind = voice(.Noise, 0.4, 0.2, 1, 0.5, 600, 0.10);\n    wind.filter_mode = .BandPass;\n    audio.set_instrument(WIND, wind);\n\n    audio.Instrument shot = voice(.Square, 0.001, 0.12, 0, 0.05, 3200, 0.22);\n    shot.filter_env = 2600;\n    shot.reverb = 0.25;\n    audio.set_instrument(SHOT, shot);\n\n    audio.Instrument boom = voice(.Noise, 0.002, 0.7, 0, 0.5, 700, 0.55);\n    boom.osc2 = audio.osc(.Sine, 1, -24);\n    boom.drive = 0.5;\n    boom.reverb = 0.4;\n    audio.set_instrument(BOOM, boom);\n\n    audio.Instrument chime = audio.fm_bell();\n    chime.volume = 0.24;\n    chime.reverb = 0.4;\n    audio.set_instrument(CHIME, chime);\n\n    audio.Instrument scrape = voice(.Noise, 0.002, 0.12, 0, 0.05, 2600, 0.2);\n    scrape.filter_mode = .BandPass;\n    audio.set_instrument(SCRAPE, scrape);\n\n    audio.Instrument metal = audio.modal_instrument(.Plate, 0.55, 1.0, 0.25);\n    metal.modal_inharmonicity = 0.45;\n    metal.modal_strike_pos = 0.12;\n    metal.drive = 0.15;\n    metal.volume = 0.32;\n    metal.reverb = 0.3;\n    audio.set_instrument(METAL, metal);\n\n    audio.Instrument beep = voice(.Square, 0.002, 0.22, 0, 0.1, 2400, 0.2);\n    audio.set_instrument(BEEP, beep);\n\n    // the band\n    audio.set_instrument(MUSIC, player(audio.modal_kick(), 0.62, 0.05));\n    audio.set_instrument(MUSIC + 1, player(audio.modal_snare(), 0.17, 0.2));\n    audio.set_instrument(MUSIC + 2, player(audio.cymbal_hihat_closed(), 0.10, 0.1));\n    audio.set_instrument(MUSIC + 3, player(audio.fm_bass(), 0.16, 0.05));\n    audio.Instrument lead = audio.fm_instrument(4);     // two pairs: a hollow one, and a bright one beside it\n    lead.op1 = audio.fm_op(1, 0.9, 0.003, 0.3, 0.2, 0.2, -5);\n    lead.op2 = audio.fm_op(2, 0.5, 0.001, 0.14, 0.15, 0.15);\n    lead.op3 = audio.fm_op(1, 0.7, 0.003, 0.25, 0.15, 0.2, 5);\n    lead.op4 = audio.fm_op(3, 0.4, 0.001, 0.1, 0.1, 0.1, 0, 0.3);\n    audio.set_instrument(MUSIC + 4, player(lead, 0.075, 0.5));\n    audio.set_instrument(MUSIC + 5, player(audio.cymbal_crash(), 0.14, 0.35));\n    audio.set_instrument(MUSIC + 6, player(audio.cymbal_hihat_open(), 0.08, 0.15));\n    audio.reverb(0.6, 0.4, 0.25);\n\n    tune = compose();\n    engine_note = 33;\n    audio.note(ENGINE, engine_note, 0.8);\n    audio.note(WIND, 60, 0.7);\n    start_music();\n}\n\n// Sixteen bars that go round: Am F C G in the bass, and an arpeggio on top.\naudio.MidiClip compose() {\n    audio.MidiClip c = audio.midi_new(480, 148);\n    int[] roots = [33, 33, 29, 29, 36, 36, 31, 31];\n    int[][] chords = [[57, 60, 64, 69], [53, 57, 60, 65], [60, 64, 67, 72], [55, 59, 62, 67]];\n    int[] order = [0, 2, 1, 3, 2, 1, 3, 2, 0, 3, 1, 2, 3, 2, 1, 0];\n    for (int bar = 0; bar < 16; bar++) {\n        float at = float(bar * 4);\n        int root = roots[bar % 8];\n        int[] chord = chords[bar % 8 / 2];\n        for (int beat = 0; beat < 4; beat++) {\n            float b = at + float(beat);\n            audio.midi_add_note(c, 0, 36, b, 0.2, 1.0);\n            if (beat % 2 == 1) audio.midi_add_note(c, 1, 52, b, 0.2, 0.9);\n            audio.midi_add_note(c, bar >= 8 ? 6 : 2, 66, b + 0.5, 0.22, 0.9);\n            if (bar >= 4) for (float off : [0.0, 0.25, 0.75]) audio.midi_add_note(c, 2, 66, b + off, 0.22, off == 0 ? 0.6 : 0.4);\n            for (int s = 1; s < 4; s++) audio.midi_add_note(c, 3, root + (s == 3 ? 12 : 0), b + float(s) * 0.25, 0.2, 0.8);\n        }\n        if (bar % 4 == 0) audio.midi_add_note(c, 5, 60, at, 4, bar % 8 == 0 ? 0.9 : 0.6);\n        if (bar % 4 == 3) for (int s = 1; s < 4; s++) audio.midi_add_note(c, 1, 52 + s, at + 3 + float(s) * 0.25, 0.2, 0.4 + float(s) * 0.12);\n        if (bar < 2) continue;\n        for (int s = 0; s < 16; s++) {\n            if (bar < 8 && s % 2 == 1) continue;\n            audio.midi_add_note(c, 4, chord[order[s]] + (bar >= 12 ? 12 : 0), at + float(s) * 0.25, 0.2, s % 4 == 0 ? 0.9 : 0.6);\n        }\n    }\n    audio.midi_set_length(c, 64);\n    return c;\n}\n\nvoid start_music() {\n    if (music_on && song < 0) song = audio.play_midi(tune, MUSIC, true, 0, 1, 0.5);\n}\n\nvoid toggle_music() {\n    music_on = !music_on;\n    if (music_on) {\n        start_music();\n    } else {\n        audio.stop_midi(song, 0.4);\n        song = -1;\n    }\n}\n\nvoid update(race.Ship s, bool quiet) {\n    float speed = clamp(abs(s.ahead) / race.TOP_SPEED, 0, 1.5);\n    float push = s.boosting || s.turbo_time > 0 ? 1.0 : 0.0;\n    int note = 31 + int(speed * 17 + push * 4);\n    if (note != engine_note) {\n        engine_note = note;\n        audio.slide(ENGINE, note, 0.12);\n    }\n    float loud = quiet || !s.alive() ? 0.25 : 1.0;\n    audio.track_filter(ENGINE, 260 + speed * 900 + push * 1400, 0.3);\n    audio.channel_volume(ENGINE, loud * (0.45 + s.input.thrust * 0.4 + push * 0.15));\n    audio.track_filter(WIND, 300 + speed * 1500, 0.2);\n    audio.channel_volume(WIND, loud * speed * speed * 0.7);\n}\n\n// What the player hears of the race: quieter the further away it is.\nvoid happened(race.Event e, bool own, float away) {\n    float loud = own ? 1.0 : clamp(1 - away / 180, 0, 1) * 0.7;\n    if (e.what == race.Happening.Count) { audio.note(BEEP, 64, 0.9); return; }\n    if (e.what == race.Happening.Go) { audio.note(BEEP, 76, 1); audio.note(BEEP, 83, 0.8); return; }\n    if (loud < 0.05) return;\n    switch (e.what) {\n        case .Fire:      audio.note(SHOT, e.force > 0.8 ? 50 : 74, loud);\n        case .Hit:       audio.note(BOOM, 58, loud * 0.5); audio.note(METAL, 62, loud * 0.6);\n        case .Explosion: audio.note(BOOM, 40, loud); audio.note(METAL, 41, loud * 0.8);\n        case .Wall: {\n            float hard = loud * clamp(0.4 + e.force, 0, 1);\n            audio.note(SCRAPE, 62, hard);\n            audio.note(METAL, 57, hard * hard * 0.7);\n        }\n        case .Bump:      audio.note(SCRAPE, 50, loud); audio.note(METAL, 48, loud);\n        case .Land:      audio.note(BOOM, 46, loud * 0.35);\n        case .Pickup:    if (own) { audio.note(CHIME, 72, 0.8); audio.note(CHIME, 79, 0.7); }\n        case .SpeedPad:  if (own) { audio.note(CHIME, 67, 0.7); audio.note(SHOT, 86, 0.4); }\n        case .ShieldUp:  if (own) { audio.note(CHIME, 64, 0.8); audio.note(CHIME, 71, 0.7); }\n        case .Turbo:     if (own) audio.note(BOOM, 64, 0.6);\n        case .Lap:       if (own) { audio.note(CHIME, 76, 0.9); audio.note(CHIME, 88, 0.7); }\n        case .Finish:    if (own) for (int n : [69, 73, 76, 81]) audio.note(CHIME, n, 0.8);\n        case .Respawn:   if (own) audio.note(CHIME, 60, 0.7);\n    }\n}\n\nvoid shutdown() {\n    if (song >= 0) audio.stop_midi(song, 0);\n    for (int t = 0; t <= MUSIC + 6; t++) audio.release(t);\n}\n\ntest \"the band plays, and stops\" {\n    audio.set_offline(true);\n    init();\n    audio.channel_volume(ENGINE, 0);\n    audio.channel_volume(WIND, 0);\n    float[] peaks;\n    for (int t = 0; t < 7; t++) peaks.push(0);\n    for (int i = 0; i < 260; i++) {                     // 26 seconds: the whole tune\n        for (float x : audio.render_offline(4800)) assert(abs(x) < 0.95, \"too loud\");\n        for (int t = 0; t < 7; t++) peaks[t] = max(peaks[t], audio.level(MUSIC + t));\n    }\n    for (int t = 0; t < 7; t++) assert(peaks[t] > 0.01, format(\"track {} is silent: {}\", t, peaks));\n    toggle_music();\n    assert(!music_on && song < 0);\n    audio.stop_all();\n}\ntest \"a crash is louder nearby than far off\" {\n    audio.set_offline(true);\n    race.Event e = race.Event{ .what = race.Happening.Explosion, .force = 1 };\n    float[] loud;\n    for (float away : [0.0, 120.0]) {\n        audio.stop_all();\n        for (int i = 0; i < 6; i++) audio.render_offline(48000);\n        happened(e, false, away);\n        float sum = 0;\n        for (float x : audio.render_offline(9600)) sum += abs(x);\n        loud.push(sum);\n    }\n    assert(loud[0] > loud[1] * 2 && loud[1] > 0, format(\"{}\", loud));\n    audio.stop_all();\n}\n"},
	{"@app/track.loki", "// examples/speed/track.loki\n// The circuit: a closed spline, banked into its turns, with what lies on it.\n//\n// Everything in the race has its place on the track rather than in the world:\n// a distance along it, and how far to the right of the middle it is.\n\nimport \"std:vec3\";\nimport \"std:spline\";\n\nconst int STEPS = 640;\nconst float HALF_WIDTH = 15;\n\nconst float PAD_LENGTH = 11;\nconst float PAD_HALF = 2.6;\n\nenum PadKind { Speed, Weapon }\n\nstruct Pad {\n    PadKind kind;\n    float distance;\n    float side;\n}\n\nspline.Path path;\nfloat[] turns;          // how sharply it turns at each frame, evened out\nfloat[] climbs;\nfloat[] lane;           // the quick way round: how far to the right\nPad[] pads;\n\n// The strip along the left of the start straight where ships recharge.\nfloat pit_from;\nfloat pit_to;\nconst float PIT_INNER = -8;\n\nvoid build() {\n    vec3.Vec3[] points = [\n        vec3.of(0, 22, 0),\n        vec3.of(250, 22, 8),\n        vec3.of(390, 38, 14),          // the hump: too fast, and you fly\n        vec3.of(530, 26, 14),\n        vec3.of(780, 58, -70),\n        vec3.of(900, 98, -300),\n        vec3.of(780, 92, -520),\n        vec3.of(560, 54, -560),\n        vec3.of(420, 34, -720),\n        vec3.of(500, 46, -930),\n        vec3.of(330, 92, -1090),\n        vec3.of(80, 128, -1040),\n        vec3.of(-90, 112, -860),\n        vec3.of(-60, 54, -640),\n        vec3.of(-210, 26, -470),\n        vec3.of(-430, 52, -390),\n        vec3.of(-500, 74, -170),\n        vec3.of(-340, 34, 10),\n    ];\n    path = spline.path(spline.closed(points), STEPS);\n    path.bank(48, 0.62, 40);\n\n    float[] raw_turns = make(float[], STEPS);\n    float[] raw_climbs = make(float[], STEPS);\n    for (int i = 0; i < STEPS; i++) {\n        raw_turns[i] = path.turn(i);\n        raw_climbs[i] = path.climb(i);\n    }\n    turns = smooth(raw_turns, 5);\n    climbs = smooth(raw_climbs, 5);\n    // on the inside of the turn that is coming\n    float[] want = make(float[], STEPS);\n    for (int i = 0; i < STEPS; i++) {\n        want[i] = clamp(turns[(i + 7) % STEPS] * 1100, -HALF_WIDTH * 0.62, HALF_WIDTH * 0.62);\n    }\n    lane = smooth(want, 9);\n\n    pit_from = path.length * 0.012;\n    pit_to = path.length * 0.062;\n\n    pads.clear();\n    float[] speed_at   = [0.085, 0.10, 0.30, 0.315, 0.47, 0.62, 0.76, 0.90];\n    float[] speed_side = [6.0,   6.0,  -5.0, -5.0,  5.0,  -4.0, 0.0,  4.0];\n    for (int i = 0; i < speed_at.len; i++) {\n        pads.push(Pad{.kind = .Speed, .distance = speed_at[i] * path.length, .side = speed_side[i]});\n    }\n    // weapons come in rows of three\n    for (float at : [0.14, 0.26, 0.41, 0.55, 0.69, 0.84]) {\n        for (float side : [-9.0, 0.0, 9.0]) {\n            pads.push(Pad{.kind = .Weapon, .distance = at * path.length, .side = side});\n        }\n    }\n}\n\n// the average of `reach` frames on both sides\nfloat[] smooth(float[] v, int reach) {\n    int n = v.len;\n    float[] r = make(float[], n);\n    for (int i = 0; i < n; i++) {\n        float sum = 0;\n        for (int k = -reach; k <= reach; k++) sum += v[(i + k + n) % n];\n        r[i] = sum / float(2 * reach + 1);\n    }\n    return r;\n}\n\n// a value of a frame list at a distance, blended between frames\nfloat value(float[] v, float distance) {\n    float s = path.place(distance) / path.spacing;\n    int i = imin(int(s), v.len - 1);\n    return lerp(v[i], v[(i + 1) % v.len], s - float(i));\n}\n\nfloat turn_at(float distance)  { return value(turns, distance); }\nfloat climb_at(float distance) { return value(climbs, distance); }\nfloat lane_at(float distance)  { return value(lane, distance); }\n\nbool in_pit(float distance, float side) {\n    return side < PIT_INNER && distance > pit_from && distance < pit_to;\n}\n"},
	{"@col/std/spline.loki", "// std:spline - smooth curves through points: tracks, camera moves, patrols.\n//\n//     import \"std:vec3\";\n//     import \"std:spline\";\n//     spline.Curve loop = spline.closed([vec3.of(0, 0, 0), vec3.of(50, 5, 0), vec3.of(50, 0, 50)]);\n//     vec3.Vec3 p = loop.at(0.25);               // a quarter of the way through the points\n//\n// Along a Curve, equal steps of t aren't equal distances. A Path measures the\n// curve, so that things move along it at a steady speed, and knows which way\n// is right and up at each place:\n//\n//     spline.Path road = spline.path(loop, 400);\n//     spline.Frame f = road.at(distance);        // f.pos, f.forward, f.right, f.up\n//     spline.Near n = road.nearest(car_pos);     // n.distance, n.side, n.height\n\nimport \"vec3\";\n\n// A Catmull-Rom curve. It goes through every point.\nclass Curve {\n    vec3.Vec3[] points;\n    bool is_closed;             // comes back to the first point\n\n    // the pieces between points\n    int segments() {\n        if (is_closed) return points.len;\n        return points.len - 1;\n    }\n\n    // Past the ends of an open curve, the points go on in a straight line.\n    vec3.Vec3 point(int i) {\n        int n = points.len;\n        if (is_closed) return points[((i % n) + n) % n];\n        if (i < 0) return points[0].scale(2).sub(points[imin(1, n - 1)]);\n        if (i >= n) return points[n - 1].scale(2).sub(points[imax(n - 2, 0)]);\n        return points[i];\n    }\n\n    // where it is at t, 0 to 1 from the first point to the end\n    vec3.Vec3 at(float t) {\n        if (points.len < 2) return points[0];\n        float s = place(t);\n        int i = imin(int(floor(s)), segments() - 1);\n        float u = s - float(i);\n        vec3.Vec3 a = point(i - 1);\n        vec3.Vec3 b = point(i);\n        vec3.Vec3 c = point(i + 1);\n        vec3.Vec3 d = point(i + 2);\n        float u2 = u * u;\n        float u3 = u2 * u;\n        float ka = (2 * u2 - u - u3) * 0.5;\n        float kb = (2 - 5 * u2 + 3 * u3) * 0.5;\n        float kc = (u + 4 * u2 - 3 * u3) * 0.5;\n        float kd = (u3 - u2) * 0.5;\n        return vec3.Vec3{\n            .x = a.x * ka + b.x * kb + c.x * kc + d.x * kd,\n            .y = a.y * ka + b.y * kb + c.y * kc + d.y * kd,\n            .z = a.z * ka + b.z * kb + c.z * kc + d.z * kd,\n        };\n    }\n\n    // the direction it goes at t, length 1\n    vec3.Vec3 tangent(float t) {\n        if (points.len < 2) return vec3.zero();\n        float s = place(t);\n        int i = imin(int(floor(s)), segments() - 1);\n        float u = s - float(i);\n        vec3.Vec3 a = point(i - 1);\n        vec3.Vec3 b = point(i);\n        vec3.Vec3 c = point(i + 1);\n        vec3.Vec3 d = point(i + 2);\n        float ka = (4 * u - 1 - 3 * u * u) * 0.5;\n        float kb = (9 * u * u - 10 * u) * 0.5;\n        float kc = (1 + 8 * u - 9 * u * u) * 0.5;\n        float kd = (3 * u * u - 2 * u) * 0.5;\n        return a.scale(ka).along(b, kb).along(c, kc).along(d, kd).normalized();\n    }\n\n    // t in segments: a closed curve goes round again, an open one stops\n    float place(float t) {\n        float n = float(segments());\n        if (is_closed) return wrap(t, 0, 1) * n;\n        return clamp(t, 0, 1) * n;\n    }\n}\n\nCurve closed(vec3.Vec3[] points) { return make_curve(points, true); }\nCurve open(vec3.Vec3[] points)   { return make_curve(points, false); }\n\nCurve make_curve(vec3.Vec3[] points, bool is_closed) {\n    assert(points.len > 0, \"spline: a curve needs a point\");\n    return Curve{.points = [p for p in points], .is_closed = is_closed};\n}\n\n// A place on a path, and which way things point there. All of length 1.\nstruct Frame {\n    vec3.Vec3 pos;\n    vec3.Vec3 forward;\n    vec3.Vec3 right;\n    vec3.Vec3 up;\n\n    // from the path's own directions to the world: `side` to the right, `height` upwards\n    vec3.Vec3 offset(float side, float height) { return pos.along(right, side).along(up, height); }\n}\n\n// What Path.nearest found.\nstruct Near {\n    float distance;         // along the path\n    float side;             // to the right of it (left: negative)\n    float height;           // above it, along the frame's up\n    int index;              // the frame before it: the `hint` for the next search\n}\n\nenum Up {\n    World,                  // up stays as near to y as it can: roads\n    Carried,                // turns only as much as the path does: loops, rollercoasters, tubes\n}\n\n// A curve cut into equal steps.\nclass Path {\n    Frame[] frames;         // `spacing` apart. A closed path's last one is a step before the first\n    float length;\n    float spacing;\n    bool is_closed;\n\n    // the distance on the path: a closed one goes round again, an open one stops\n    float place(float distance) {\n        if (is_closed) return wrap(distance, 0, length);\n        return clamp(distance, 0, length);\n    }\n\n    // the frame before a distance\n    int index(float distance) {\n        int last = frames.len - 1;\n        if (!is_closed) last = imax(frames.len - 2, 0);\n        return imin(int(place(distance) / spacing), last);\n    }\n\n    Frame at(float distance) {\n        int i = index(distance);\n        Frame a = frames[i];\n        Frame b = frames[after(i)];\n        float t = place(distance) / spacing - float(i);\n        vec3.Vec3 forward = vec3.lerp(a.forward, b.forward, t).normalized();\n        vec3.Vec3 right = vec3.lerp(a.right, b.right, t).reject(forward).normalized();\n        return Frame{\n            .pos = vec3.lerp(a.pos, b.pos, t),\n            .forward = forward, .right = right, .up = right.cross(forward),\n        };\n    }\n\n    // The place on the path nearest to a point. Without a hint it looks at all\n    // of the path. With one, the `index` found last time, only around there:\n    // quicker, and it stays on the right part where a path crosses itself.\n    Near nearest(vec3.Vec3 p, int hint = -1) {\n        int n = frames.len;\n        int best = 0;\n        if (hint < 0) {\n            float best_d = vec3.distance2(p, frames[0].pos);\n            for (int i = 1; i < n; i++) {\n                float d = vec3.distance2(p, frames[i].pos);\n                if (d < best_d) { best = i; best_d = d; }\n            }\n        } else {\n            best = imin(hint, n - 1);\n            float best_d = vec3.distance2(p, frames[best].pos);\n            for (int way = 0; way < 2; way++) {\n                for (int steps = 0; steps < n; steps++) {\n                    int next = way == 0 ? after(best) : before(best);\n                    float d = vec3.distance2(p, frames[next].pos);\n                    if (next == best || d >= best_d) break;\n                    best = next;\n                    best_d = d;\n                }\n            }\n        }\n        // between that frame and one of its neighbours\n        float along = p.sub(frames[best].pos).dot(frames[best].forward);\n        float distance = place(float(best) * spacing + clamp(along, -spacing, spacing));\n        Frame f = at(distance);\n        vec3.Vec3 d = p.sub(f.pos);\n        return Near{.distance = distance, .side = d.dot(f.right), .height = d.dot(f.up), .index = index(distance)};\n    }\n\n    // from one distance to another, the short way round: negative is backwards\n    float gap(float from_distance, float to_distance) {\n        float d = to_distance - from_distance;\n        if (!is_closed) return d;\n        return wrap(d + length / 2, 0, length) - length / 2;\n    }\n\n    // How sharply it turns at a frame, in radians per unit of length: right is\n    // positive, left negative. 1 / turn is the radius.\n    float turn(int i) {\n        Frame a = frames[before(i)];\n        Frame b = frames[after(i)];\n        return b.forward.sub(a.forward).dot(frames[i].right) / (spacing * steps_around(i));\n    }\n    // The same upwards: positive in a dip, negative over a crest.\n    float climb(int i) {\n        Frame a = frames[before(i)];\n        Frame b = frames[after(i)];\n        return b.forward.sub(a.forward).dot(frames[i].up) / (spacing * steps_around(i));\n    }\n\n    // Leans one frame over to the right by some radians.\n    void lean(int i, float radians) {\n        Frame f = frames[i];\n        f.right = f.right.rotated(f.forward, radians);\n        f.up = f.right.cross(f.forward);\n        frames[i] = f;\n    }\n\n    // Leans the path into its turns, as roads and race tracks are built:\n    // `strength` radians for a turn of 1, at most `most`, evened out over\n    // `smooth` units of length on both sides.\n    void bank(float strength, float most, float smooth) {\n        int n = frames.len;\n        int reach = imin(int(smooth / spacing), n / 2);\n        float[] turns = make(float[], n);\n        for (int i = 0; i < n; i++) turns[i] = turn(i);\n        for (int i = 0; i < n; i++) {\n            float sum = 0;\n            for (int k = -reach; k <= reach; k++) {\n                int j = i + k;\n                if (is_closed) j = ((j % n) + n) % n;\n                else j = imin(imax(j, 0), n - 1);\n                sum += turns[j];\n            }\n            lean(i, clamp(sum / float(2 * reach + 1) * strength, -most, most));\n        }\n    }\n\n    int after(int i) {\n        if (i + 1 < frames.len) return i + 1;\n        return is_closed ? 0 : i;\n    }\n    int before(int i) {\n        if (i > 0) return i - 1;\n        return is_closed ? frames.len - 1 : 0;\n    }\n    float steps_around(int i) {\n        if (is_closed || (i > 0 && i + 1 < frames.len)) return 2;\n        return 1;\n    }\n}\n\n// Measures a curve and cuts it into `steps` equal steps.\nPath path(Curve c, int steps, Up up = .World) {\n    assert(c.points.len > 1 && steps > 1, \"spline: a path needs two points and two steps\");\n\n    // the length so far at many places of the curve\n    int fine = imax(steps, c.segments()) * 8;\n    float[] sums = make(float[], fine + 1);\n    vec3.Vec3 last = c.at(0);\n    float total = 0;\n    for (int i = 1; i <= fine; i++) {\n        // the end of a closed curve is its start\n        vec3.Vec3 p = c.at(float(i) / float(fine));\n        total += vec3.distance(last, p);\n        sums[i] = total;\n        last = p;\n    }\n    assert(total > 0, \"spline: the points of a path are all the same\");\n\n    int count = c.is_closed ? steps : steps + 1;\n    Path r = Path{.length = total, .spacing = total / float(steps), .is_closed = c.is_closed};\n    int k = 0;\n    for (int i = 0; i < count; i++) {\n        float want = float(i) * r.spacing;\n        while (k < fine - 1 && sums[k + 1] < want) k++;\n        float span = sums[k + 1] - sums[k];\n        float t = (float(k) + (span > 0 ? clamp((want - sums[k]) / span, 0, 1) : 0)) / float(fine);\n        r.frames.push(Frame{.pos = c.at(t), .forward = c.tangent(t)});\n    }\n\n    // the first has the world's up; an upright start takes any\n    vec3.Vec3 above = vec3.up().reject(r.frames[0].forward);\n    if (above.length() < 0.001) above = vec3.right().reject(r.frames[0].forward);\n    above = above.normalized();\n    for (int i = 0; i < count; i++) {\n        Frame f = r.frames[i];\n        vec3.Vec3 level = vec3.up().reject(f.forward);\n        if (up == Up.World && level.length() > 0.001) above = level.normalized();\n        else if (i > 0) above = above.reject(f.forward).normalized();\n        f.up = above;\n        f.right = f.forward.cross(above);\n        r.frames[i] = f;\n    }\n\n    // Carried once round, up rarely ends where it began: share out the difference.\n    if (up == Up.Carried && c.is_closed) {\n        Frame f = r.frames[0];\n        vec3.Vec3 end = above.reject(f.forward).normalized();\n        float off = atan2(end.dot(f.right), end.dot(f.up));\n        for (int i = 1; i < count; i++) r.lean(i, -off * float(i) / float(count));\n    }\n    return r;\n}\n"},
	{"@col/std/vec3.loki", "// std:vec3 - 3D vectors for positions, directions and velocities.\n//\n//     import \"std:vec3\";\n//     vec3.Vec3 pos = vec3.of(0, 2, 5);\n//     pos = pos.add(vel.scale(dt));          // methods return a new vector\n//     vec3.Vec3 side = forward.cross(vec3.up()).normalized();\n//\n// Vec3 is a value struct, like std:vec2's Vec2: assignments and arguments copy,\n// `==` compares x, y and z, and `v with { y = 0 }` returns an updated copy.\n// Right-handed with y up, as in sdl:g3d. Angles are in radians.\n\nstruct Vec3 {\n    float x, y, z;\n\n    Vec3 add(Vec3 o)     { return Vec3{x + o.x, y + o.y, z + o.z}; }\n    Vec3 sub(Vec3 o)     { return Vec3{x - o.x, y - o.y, z - o.z}; }\n    Vec3 mul(Vec3 o)     { return Vec3{x * o.x, y * o.y, z * o.z}; }  // by component\n    Vec3 scale(float k)  { return Vec3{x * k, y * k, z * k}; }\n    Vec3 negated()       { return Vec3{-x, -y, -z}; }\n    // this + dir * k: a step along a direction\n    Vec3 along(Vec3 dir, float k) { return Vec3{x + dir.x * k, y + dir.y * k, z + dir.z * k}; }\n\n    float dot(Vec3 o)    { return x * o.x + y * o.y + z * o.z; }\n    Vec3 cross(Vec3 o) {\n        return Vec3{y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x};\n    }\n    float length()       { return sqrt(x * x + y * y + z * z); }\n    float length2()      { return x * x + y * y + z * z; }     // squared: cheaper to compare\n\n    // length 1; the zero vector stays zero\n    Vec3 normalized() {\n        float len = length();\n        if (len == 0) return Vec3{0, 0, 0};\n        return Vec3{x / len, y / len, z / len};\n    }\n    // no longer than `longest`\n    Vec3 limited(float longest) {\n        float len = length();\n        if (len <= longest) return Vec3{x, y, z};\n        return scale(longest / len);\n    }\n    // the part of this that points along `o`; zero if `o` is\n    Vec3 project(Vec3 o) {\n        float d = o.length2();\n        if (d == 0) return Vec3{0, 0, 0};\n        return o.scale(dot(o) / d);\n    }\n    // the rest of it: this, flattened onto the plane with that normal\n    Vec3 reject(Vec3 normal) { return sub(project(normal)); }\n    // bounced off a surface; the normal has length 1\n    Vec3 reflect(Vec3 normal) { return along(normal, -2 * dot(normal)); }\n    // turned around an axis of length 1: counter-clockwise as seen from its tip\n    Vec3 rotated(Vec3 axis, float radians) {\n        Vec3 me = Vec3{x, y, z};\n        float c = cos(radians);\n        return me.scale(c).along(axis.cross(me), sin(radians)).along(axis, axis.dot(me) * (1 - c));\n    }\n    // between the two directions, 0 to PI\n    float angle_to(Vec3 o) {\n        return atan2(cross(o).length(), dot(o));\n    }\n\n    string str() { return \"(\" + string(x) + \", \" + string(y) + \", \" + string(z) + \")\"; }\n}\n\nVec3 of(float x, float y, float z) { return Vec3{x, y, z}; }\nVec3 zero()  { return Vec3{0, 0, 0}; }\nVec3 one()   { return Vec3{1, 1, 1}; }\nVec3 up()    { return Vec3{0, 1, 0}; }\nVec3 right() { return Vec3{1, 0, 0}; }\nVec3 forward() { return Vec3{0, 0, -1}; }     // where an unturned camera and g3d.Transform face\n\n// length 1, from the yaw and pitch of a g3d.Transform, but in radians\nVec3 from_angles(float yaw, float pitch) {\n    return Vec3{-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)};\n}\n\nfloat distance(Vec3 a, Vec3 b)  { return a.sub(b).length(); }\nfloat distance2(Vec3 a, Vec3 b) { return a.sub(b).length2(); }\n\nVec3 lerp(Vec3 a, Vec3 b, float t) {\n    return Vec3{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t};\n}\n\n// from `cur` towards `target` by at most `max_delta`, without passing it\nVec3 move_toward(Vec3 cur, Vec3 target, float max_delta) {\n    Vec3 d = target.sub(cur);\n    float len = d.length();\n    if (len <= max_delta) return target;\n    return cur.along(d, max_delta / len);\n}\n"},
}
_loki_collections := [?][2]string{
	{"std", "@col/std"},
}
_loki_host_register :: proc(vm: ^loki.VM) {
	nop := proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return {} }
	loki.vm_add_prelude(vm, "loki_tp_time", "extern float time();\nextern void sleep(int ms);\n")
	loki.vm_bind(vm, "time", nop)
	loki.vm_bind(vm, "sleep", nop)
	loki_audio.register(vm)
}
_loki_host_shutdown :: proc() {
	loki_audio.shutdown()
}

// --- Globals ---
g_0: f64 // PI
g_1: f64 // TAU
g_2: i64 // track.STEPS
g_3: f64 // track.HALF_WIDTH
g_4: f64 // track.PAD_LENGTH
g_5: f64 // track.PAD_HALF
g_6: ^T_32 // track.path
g_7: Loki_Slice(f64) // track.turns
g_8: Loki_Slice(f64) // track.climbs
g_9: Loki_Slice(f64) // track.lane
g_10: Loki_Slice(T_33) // track.pads
g_11: f64 // track.pit_from
g_12: f64 // track.pit_to
g_13: f64 // track.PIT_INNER
g_14: i64 // race.SHIPS
g_15: i64 // race.LAPS
g_16: f64 // race.THRUST
g_17: f64 // race.TOP_SPEED
g_18: f64 // race.GRAVITY
g_19: f64 // race.HOVER
g_20: f64 // race.LENGTH
g_21: f64 // race.WIDTH
g_22: f64 // race.MARGIN
g_23: f64 // race.BOLT_SPEED
g_24: f64 // race.MISSILE_SPEED
g_25: f64 // race.MINE_ARMED
g_26: i64 // race.phase
g_27: Loki_Slice(^T_36) // race.ships
g_28: Loki_Slice(T_37) // race.shots
g_29: Loki_Slice(T_34) // race.events
g_30: Loki_Slice(f64) // race.pad_rest
g_31: f64 // race.clock
g_32: f64 // race.countdown
g_33: f64 // race.results_time
g_34: ^T_27 // race.dice
g_35: i64 // sound.ENGINE
g_36: i64 // sound.WIND
g_37: i64 // sound.SHOT
g_38: i64 // sound.BOOM
g_39: i64 // sound.CHIME
g_40: i64 // sound.SCRAPE
g_41: i64 // sound.BEEP
g_42: i64 // sound.METAL
g_43: i64 // sound.MUSIC
g_44: bool // sound.music_on
g_45: i64 // sound.song
g_46: ^T_25 // sound.tune
g_47: i64 // sound.engine_note

// func __init
fn_348 :: proc() {
	_s0_2: i64
	_s0_10: f64
	_s0_12: bool
	_s0_25: ^T_25
	_s0_27: ^T_27
	_s0_32: ^T_32
	_s0_57: Loki_Slice(f64)
	_s0_72: Loki_Slice(^T_36)
	_s0_73: Loki_Slice(T_33)
	_s0_74: Loki_Slice(T_37)
	_s0_75: Loki_Slice(T_34)
	_s0_10 = 3.1415926535897931
	g_0 = _s0_10
	_s0_10 = 6.2831853071795862
	g_1 = _s0_10
	_s0_2 = 640
	g_2 = _s0_2
	_s0_10 = 15
	g_3 = _s0_10
	_s0_10 = 11
	g_4 = _s0_10
	_s0_10 = 2.6000000000000001
	g_5 = _s0_10
	_s0_32 = {}
	g_6 = _s0_32
	_s0_57 = {}
	g_7 = _s0_57
	_s0_57 = {}
	g_8 = _s0_57
	_s0_57 = {}
	g_9 = _s0_57
	_s0_73 = {}
	g_10 = _s0_73
	_s0_10 = {}
	g_11 = _s0_10
	_s0_10 = {}
	g_12 = _s0_10
	_s0_10 = -8
	g_13 = _s0_10
	_s0_2 = 6
	g_14 = _s0_2
	_s0_2 = 3
	g_15 = _s0_2
	_s0_10 = 58
	g_16 = _s0_10
	_s0_10 = 124
	g_17 = _s0_10
	_s0_10 = 34
	g_18 = _s0_10
	_s0_10 = 1.7
	g_19 = _s0_10
	_s0_10 = 7.4000000000000004
	g_20 = _s0_10
	_s0_10 = 4.2000000000000002
	g_21 = _s0_10
	_s0_10 = 2.2000000000000002
	g_22 = _s0_10
	_s0_10 = 330
	g_23 = _s0_10
	_s0_10 = 215
	g_24 = _s0_10
	_s0_10 = 0.69999999999999996
	g_25 = _s0_10
	_s0_2 = 0
	g_26 = _s0_2
	_s0_72 = {}
	g_27 = _s0_72
	_s0_74 = {}
	g_28 = _s0_74
	_s0_75 = {}
	g_29 = _s0_75
	_s0_57 = {}
	g_30 = _s0_57
	_s0_10 = 0
	g_31 = _s0_10
	_s0_10 = 0
	g_32 = _s0_10
	_s0_10 = 0
	g_33 = _s0_10
	_s0_27 = {}
	g_34 = _s0_27
	_s0_2 = 0
	g_35 = _s0_2
	_s0_2 = 1
	g_36 = _s0_2
	_s0_2 = 2
	g_37 = _s0_2
	_s0_2 = 3
	g_38 = _s0_2
	_s0_2 = 4
	g_39 = _s0_2
	_s0_2 = 5
	g_40 = _s0_2
	_s0_2 = 6
	g_41 = _s0_2
	_s0_2 = 7
	g_42 = _s0_2
	_s0_2 = 8
	g_43 = _s0_2
	_s0_12 = true
	g_44 = _s0_12
	_s0_2 = -1
	g_45 = _s0_2
	_s0_25 = {}
	g_46 = _s0_25
	_s0_2 = 0
	g_47 = _s0_2
	return
}

// func main
fn_347 :: proc() {
	_l0_57: Loki_Slice(f64)
	_l1_2: i64
	_l1_10: f64
	_l2_2: i64
	_l3_10: f64
	_l4_2: i64
	_l5_2: i64
	_l5_57: Loki_Slice(f64)
	_l6_2: i64
	_l7_10: f64
	_s0_2: i64
	_s0_10: f64
	_s0_12: bool
	_s0_13: string
	_s0_57: Loki_Slice(f64)
	_s1_2: i64
	_s1_10: f64
	_s1_57: Loki_Slice(f64)
	_s2_2: i64
	_s2_10: f64
	_s0_12 = true
	{
		_a0: bool = _s0_12
		_loki_host_call(0, 238, {{12, &_a0}, }, {}, true)
	}
	fn_338()
	_s0_2 = 0
	_s1_10 = 0
	{
		_a0: i64 = _s0_2
		_a1: f64 = _s1_10
		_loki_host_call(0, 185, {{2, &_a0}, {10, &_a1}, }, {}, true)
	}
	_s0_2 = 1
	_s1_10 = 0
	{
		_a0: i64 = _s0_2
		_a1: f64 = _s1_10
		_loki_host_call(0, 185, {{2, &_a0}, {10, &_a1}, }, {}, true)
	}
	_s0_57 = {}
	_l0_57 = _s0_57
	_s0_2 = 0
	_l1_2 = _s0_2
	_L1: for {
		_s0_2 = _l1_2
		_s1_2 = 15
		_s0_12 = _s0_2 < _s1_2
		if !_s0_12 {
			break _L1
		}
		_s0_57 = _l0_57
		_s1_10 = 0
		_s0_57 = _loki_slice_push(_s0_57, _s1_10)
		_l0_57 = _s0_57
		_l1_2 += 1
		continue _L1
	}
	_s0_10 = 0
	_l1_10 = _s0_10
	_s0_2 = 0
	_l2_2 = _s0_2
	_s0_10 = 0
	_l3_10 = _s0_10
	_s0_2 = 0
	_l4_2 = _s0_2
	_L4: for {
		_s0_2 = _l4_2
		_s1_2 = 650
		_s0_12 = _s0_2 < _s1_2
		if !_s0_12 {
			break _L4
		}
		_s0_2 = 1920
		{
			_a0: i64 = _s0_2
			_r: Loki_Slice(f64)
			_loki_host_call(1, 239, {{2, &_a0}, }, {57, &_r}, true)
			_s0_57 = _r
		}
		_l5_57 = _s0_57
		_s0_2 = 0
		_l6_2 = _s0_2
		_L6: for {
			_s0_2 = _l6_2
			_s1_57 = _l5_57
			_s1_2 = _loki_slice_len(_s1_57)
			_s0_12 = _s0_2 < _s1_2
			if !_s0_12 {
				break _L6
			}
			_s0_57 = _l5_57
			_s1_2 = _l6_2
			_s0_10 = _loki_slice_get(1, _s0_57, _s1_2)
			_l7_10 = _s0_10
			_s0_10 = _l1_10
			_s1_10 = _l7_10
			_s2_10 = _l7_10
			_s1_10 = _s1_10 * _s2_10
			_s0_10 = _s0_10 + _s1_10
			_l1_10 = _s0_10
			_s0_2 = _l2_2
			_s1_2 = 1
			_s0_2 = _s0_2 + _s1_2
			_l2_2 = _s0_2
			_s0_10 = _l3_10
			_s1_10 = _l7_10
			_s1_10 = abs(_s1_10)
			_s0_10 = max(_s0_10, _s1_10)
			_l3_10 = _s0_10
			_s0_2 = _l6_2
			_s1_2 = 1
			_s0_2 = _s0_2 + _s1_2
			_l6_2 = _s0_2
			continue _L6
		}
		_s0_2 = 0
		_l5_2 = _s0_2
		_L9: for {
			_B12: {
				_B11: {
					_s0_2 = _l5_2
					{
						_r: i64
						_loki_host_call(1, 173, {}, {2, &_r}, true)
						_s1_2 = _r
					}
					_s0_12 = _s0_2 < _s1_2
					if !_s0_12 {
						break _B11
					}
					_s0_2 = _l5_2
					_s1_2 = 15
					_s0_12 = _s0_2 < _s1_2
					break _B12
				}
				_s0_12 = false
			}
			if !_s0_12 {
				break _L9
			}
			_s0_2 = _l5_2
			_s1_2 = _l5_2
			_s1_10 = _loki_slice_get(1, _l0_57, _s1_2)
			_s2_2 = _l5_2
			{
				_a0: i64 = _s2_2
				_r: f64
				_loki_host_call(1, 190, {{2, &_a0}, }, {10, &_r}, true)
				_s2_10 = _r
			}
			_s1_10 = max(_s1_10, _s2_10)
			_loki_slice_set(1, _l0_57, _s0_2, _s1_10)
			_l5_2 += 1
			continue _L9
		}
		_l4_2 += 1
		continue _L4
	}
	_s0_13 = "rms {:.3f} peak {:.6f}"
	_s1_10 = _l1_10
	_s2_2 = _l2_2
	_s2_10 = f64(_s2_2)
	_s1_10 = _s1_10 / _s2_10
	_s1_10 = math.sqrt(_s1_10)
	_s2_10 = _l3_10
	{
		_a0 := _s1_10
		_a1 := _s2_10
		_s0_13 = _loki_format(_s0_13, {10, &_a0}, {10, &_a1})
	}
	_s1_57 = _l0_57
	{
		_a0 := _s0_13
		_a1 := _s1_57
		_loki_print({13, &_a0}, {57, &_a1}, )
	}
	return
}

// func sound.init
fn_338 :: proc() {
	_l0_23: ^T_23
	_l1_23: ^T_23
	_l2_23: ^T_23
	_l3_23: ^T_23
	_l4_23: ^T_23
	_l5_23: ^T_23
	_l6_23: ^T_23
	_l7_23: ^T_23
	_l8_23: ^T_23
	_s0_2: i64
	_s0_10: f64
	_s0_23: ^T_23
	_s0_25: ^T_25
	_s1_2: i64
	_s1_10: f64
	_s1_12: bool
	_s1_21: ^T_21
	_s1_22: ^T_22
	_s1_23: ^T_23
	_s2_10: f64
	_s3_2: i64
	_s3_10: f64
	_s4_10: f64
	_s5_10: f64
	_s6_10: f64
	_s7_10: f64
	_s8_10: f64
	_s0_2 = 1
	_s1_10 = 0.29999999999999999
	_s2_10 = 0.10000000000000001
	_s3_10 = 1
	_s4_10 = 0.29999999999999999
	_s5_10 = 500
	_s6_10 = 0.16
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l0_23 = _s0_23
	_s0_23 = _l0_23
	_s1_2 = 1
	_s2_10 = 0.80000000000000004
	_s3_2 = 0
	_s4_10 = 14
	_s5_10 = 0.5
	{
		_a0: i64 = _s1_2
		_a1: f64 = _s2_10
		_a2: i64 = _s3_2
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_r: ^T_21
		_loki_host_call(2, 130, {{2, &_a0}, {10, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, }, {21, &_r}, true)
		_s1_21 = _r
	}
	if _s0_23 == nil do _loki_panic(2, "null reference (writing a field)")
	_s0_23.f_osc2 = _s1_21
	_s0_23 = _l0_23
	_s1_2 = 0
	_s2_10 = 0.5
	_s3_2 = -12
	_s4_10 = -6
	_s5_10 = 0.5
	{
		_a0: i64 = _s1_2
		_a1: f64 = _s2_10
		_a2: i64 = _s3_2
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_r: ^T_21
		_loki_host_call(2, 130, {{2, &_a0}, {10, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, }, {21, &_r}, true)
		_s1_21 = _r
	}
	if _s0_23 == nil do _loki_panic(2, "null reference (writing a field)")
	_s0_23.f_osc3 = _s1_21
	_s0_23 = _l0_23
	_s1_10 = 0.29999999999999999
	if _s0_23 == nil do _loki_panic(3, "null reference (writing a field)")
	_s0_23.f_resonance = _s1_10
	_s0_23 = _l0_23
	_s1_12 = true
	if _s0_23 == nil do _loki_panic(4, "null reference (writing a field)")
	_s0_23.f_mono = _s1_12
	_s0_2 = g_35
	_s1_23 = _l0_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(5, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 4
	_s1_10 = 0.40000000000000002
	_s2_10 = 0.20000000000000001
	_s3_10 = 1
	_s4_10 = 0.5
	_s5_10 = 600
	_s6_10 = 0.10000000000000001
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l1_23 = _s0_23
	_s0_23 = _l1_23
	_s1_2 = 2
	if _s0_23 == nil do _loki_panic(6, "null reference (writing a field)")
	_s0_23.f_filter_mode = _s1_2
	_s0_2 = g_36
	_s1_23 = _l1_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(7, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 0
	_s1_10 = 0.001
	_s2_10 = 0.12
	_s3_10 = 0
	_s4_10 = 0.050000000000000003
	_s5_10 = 3200
	_s6_10 = 0.22
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l2_23 = _s0_23
	_s0_23 = _l2_23
	_s1_10 = 2600
	if _s0_23 == nil do _loki_panic(8, "null reference (writing a field)")
	_s0_23.f_filter_env = _s1_10
	_s0_23 = _l2_23
	_s1_10 = 0.25
	if _s0_23 == nil do _loki_panic(9, "null reference (writing a field)")
	_s0_23.f_reverb = _s1_10
	_s0_2 = g_37
	_s1_23 = _l2_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(10, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 4
	_s1_10 = 0.002
	_s2_10 = 0.69999999999999996
	_s3_10 = 0
	_s4_10 = 0.5
	_s5_10 = 700
	_s6_10 = 0.55000000000000004
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l3_23 = _s0_23
	_s0_23 = _l3_23
	_s1_2 = 3
	_s2_10 = 1
	_s3_2 = -24
	_s4_10 = 0
	_s5_10 = 0.5
	{
		_a0: i64 = _s1_2
		_a1: f64 = _s2_10
		_a2: i64 = _s3_2
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_r: ^T_21
		_loki_host_call(2, 130, {{2, &_a0}, {10, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, }, {21, &_r}, true)
		_s1_21 = _r
	}
	if _s0_23 == nil do _loki_panic(2, "null reference (writing a field)")
	_s0_23.f_osc2 = _s1_21
	_s0_23 = _l3_23
	_s1_10 = 0.5
	if _s0_23 == nil do _loki_panic(11, "null reference (writing a field)")
	_s0_23.f_drive = _s1_10
	_s0_23 = _l3_23
	_s1_10 = 0.40000000000000002
	if _s0_23 == nil do _loki_panic(12, "null reference (writing a field)")
	_s0_23.f_reverb = _s1_10
	_s0_2 = g_38
	_s1_23 = _l3_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(13, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	{
		_r: ^T_23
		_loki_host_call(14, 137, {}, {23, &_r}, true)
		_s0_23 = _r
	}
	_l4_23 = _s0_23
	_s0_23 = _l4_23
	_s1_10 = 0.23999999999999999
	if _s0_23 == nil do _loki_panic(15, "null reference (writing a field)")
	_s0_23.f_volume = _s1_10
	_s0_23 = _l4_23
	_s1_10 = 0.40000000000000002
	if _s0_23 == nil do _loki_panic(16, "null reference (writing a field)")
	_s0_23.f_reverb = _s1_10
	_s0_2 = g_39
	_s1_23 = _l4_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(17, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 4
	_s1_10 = 0.002
	_s2_10 = 0.12
	_s3_10 = 0
	_s4_10 = 0.050000000000000003
	_s5_10 = 2600
	_s6_10 = 0.20000000000000001
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l5_23 = _s0_23
	_s0_23 = _l5_23
	_s1_2 = 2
	if _s0_23 == nil do _loki_panic(18, "null reference (writing a field)")
	_s0_23.f_filter_mode = _s1_2
	_s0_2 = g_40
	_s1_23 = _l5_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(19, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 2
	_s1_10 = 0.55000000000000004
	_s2_10 = 1
	_s3_10 = 0.25
	{
		_a0: i64 = _s0_2
		_a1: f64 = _s1_10
		_a2: f64 = _s2_10
		_a3: f64 = _s3_10
		_r: ^T_23
		_loki_host_call(20, 147, {{2, &_a0}, {10, &_a1}, {10, &_a2}, {10, &_a3}, }, {23, &_r}, true)
		_s0_23 = _r
	}
	_l6_23 = _s0_23
	_s0_23 = _l6_23
	_s1_10 = 0.45000000000000001
	if _s0_23 == nil do _loki_panic(21, "null reference (writing a field)")
	_s0_23.f_modal_inharmonicity = _s1_10
	_s0_23 = _l6_23
	_s1_10 = 0.12
	if _s0_23 == nil do _loki_panic(22, "null reference (writing a field)")
	_s0_23.f_modal_strike_pos = _s1_10
	_s0_23 = _l6_23
	_s1_10 = 0.14999999999999999
	if _s0_23 == nil do _loki_panic(23, "null reference (writing a field)")
	_s0_23.f_drive = _s1_10
	_s0_23 = _l6_23
	_s1_10 = 0.32000000000000001
	if _s0_23 == nil do _loki_panic(24, "null reference (writing a field)")
	_s0_23.f_volume = _s1_10
	_s0_23 = _l6_23
	_s1_10 = 0.29999999999999999
	if _s0_23 == nil do _loki_panic(25, "null reference (writing a field)")
	_s0_23.f_reverb = _s1_10
	_s0_2 = g_42
	_s1_23 = _l6_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(26, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 0
	_s1_10 = 0.002
	_s2_10 = 0.22
	_s3_10 = 0
	_s4_10 = 0.10000000000000001
	_s5_10 = 2400
	_s6_10 = 0.20000000000000001
	_s0_23 = fn_336(_s0_2, _s1_10, _s2_10, _s3_10, _s4_10, _s5_10, _s6_10)
	_l7_23 = _s0_23
	_s0_2 = g_41
	_s1_23 = _l7_23
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(27, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	{
		_r: ^T_23
		_loki_host_call(28, 148, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.62
	_s3_10 = 0.050000000000000003
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(28, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	_s1_2 = 1
	_s0_2 = _s0_2 + _s1_2
	{
		_r: ^T_23
		_loki_host_call(29, 149, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.17000000000000001
	_s3_10 = 0.20000000000000001
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(29, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	_s1_2 = 2
	_s0_2 = _s0_2 + _s1_2
	{
		_r: ^T_23
		_loki_host_call(30, 165, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.10000000000000001
	_s3_10 = 0.10000000000000001
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(30, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	_s1_2 = 3
	_s0_2 = _s0_2 + _s1_2
	{
		_r: ^T_23
		_loki_host_call(31, 136, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.16
	_s3_10 = 0.050000000000000003
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(31, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = 4
	{
		_a0: i64 = _s0_2
		_r: ^T_23
		_loki_host_call(32, 134, {{2, &_a0}, }, {23, &_r}, true)
		_s0_23 = _r
	}
	_l8_23 = _s0_23
	_s0_23 = _l8_23
	_s1_10 = 1
	_s2_10 = 0.90000000000000002
	_s3_10 = 0.0030000000000000001
	_s4_10 = 0.29999999999999999
	_s5_10 = 0.20000000000000001
	_s6_10 = 0.20000000000000001
	_s7_10 = -5
	_s8_10 = 0
	{
		_a0: f64 = _s1_10
		_a1: f64 = _s2_10
		_a2: f64 = _s3_10
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_a5: f64 = _s6_10
		_a6: f64 = _s7_10
		_a7: f64 = _s8_10
		_r: ^T_22
		_loki_host_call(33, 133, {{10, &_a0}, {10, &_a1}, {10, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, {10, &_a6}, {10, &_a7}, }, {22, &_r}, true)
		_s1_22 = _r
	}
	if _s0_23 == nil do _loki_panic(33, "null reference (writing a field)")
	_s0_23.f_op1 = _s1_22
	_s0_23 = _l8_23
	_s1_10 = 2
	_s2_10 = 0.5
	_s3_10 = 0.001
	_s4_10 = 0.14000000000000001
	_s5_10 = 0.14999999999999999
	_s6_10 = 0.14999999999999999
	_s7_10 = 0
	_s8_10 = 0
	{
		_a0: f64 = _s1_10
		_a1: f64 = _s2_10
		_a2: f64 = _s3_10
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_a5: f64 = _s6_10
		_a6: f64 = _s7_10
		_a7: f64 = _s8_10
		_r: ^T_22
		_loki_host_call(33, 133, {{10, &_a0}, {10, &_a1}, {10, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, {10, &_a6}, {10, &_a7}, }, {22, &_r}, true)
		_s1_22 = _r
	}
	if _s0_23 == nil do _loki_panic(33, "null reference (writing a field)")
	_s0_23.f_op2 = _s1_22
	_s0_23 = _l8_23
	_s1_10 = 1
	_s2_10 = 0.69999999999999996
	_s3_10 = 0.0030000000000000001
	_s4_10 = 0.25
	_s5_10 = 0.14999999999999999
	_s6_10 = 0.20000000000000001
	_s7_10 = 5
	_s8_10 = 0
	{
		_a0: f64 = _s1_10
		_a1: f64 = _s2_10
		_a2: f64 = _s3_10
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_a5: f64 = _s6_10
		_a6: f64 = _s7_10
		_a7: f64 = _s8_10
		_r: ^T_22
		_loki_host_call(33, 133, {{10, &_a0}, {10, &_a1}, {10, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, {10, &_a6}, {10, &_a7}, }, {22, &_r}, true)
		_s1_22 = _r
	}
	if _s0_23 == nil do _loki_panic(33, "null reference (writing a field)")
	_s0_23.f_op3 = _s1_22
	_s0_23 = _l8_23
	_s1_10 = 3
	_s2_10 = 0.40000000000000002
	_s3_10 = 0.001
	_s4_10 = 0.10000000000000001
	_s5_10 = 0.10000000000000001
	_s6_10 = 0.10000000000000001
	_s7_10 = 0
	_s8_10 = 0.29999999999999999
	{
		_a0: f64 = _s1_10
		_a1: f64 = _s2_10
		_a2: f64 = _s3_10
		_a3: f64 = _s4_10
		_a4: f64 = _s5_10
		_a5: f64 = _s6_10
		_a6: f64 = _s7_10
		_a7: f64 = _s8_10
		_r: ^T_22
		_loki_host_call(34, 133, {{10, &_a0}, {10, &_a1}, {10, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, {10, &_a6}, {10, &_a7}, }, {22, &_r}, true)
		_s1_22 = _r
	}
	if _s0_23 == nil do _loki_panic(34, "null reference (writing a field)")
	_s0_23.f_op4 = _s1_22
	_s0_2 = g_43
	_s1_2 = 4
	_s0_2 = _s0_2 + _s1_2
	_s1_23 = _l8_23
	_s2_10 = 0.074999999999999997
	_s3_10 = 0.5
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(35, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	_s1_2 = 5
	_s0_2 = _s0_2 + _s1_2
	{
		_r: ^T_23
		_loki_host_call(36, 168, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.14000000000000001
	_s3_10 = 0.34999999999999998
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(36, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_2 = g_43
	_s1_2 = 6
	_s0_2 = _s0_2 + _s1_2
	{
		_r: ^T_23
		_loki_host_call(37, 166, {}, {23, &_r}, true)
		_s1_23 = _r
	}
	_s2_10 = 0.080000000000000002
	_s3_10 = 0.14999999999999999
	_s1_23 = fn_337(_s1_23, _s2_10, _s3_10)
	{
		_a0: i64 = _s0_2
		_a1: ^T_23 = _s1_23
		_loki_host_call(37, 169, {{2, &_a0}, {23, &_a1}, }, {}, true)
	}
	_s0_10 = 0.59999999999999998
	_s1_10 = 0.40000000000000002
	_s2_10 = 0.25
	{
		_a0: f64 = _s0_10
		_a1: f64 = _s1_10
		_a2: f64 = _s2_10
		_loki_host_call(38, 233, {{10, &_a0}, {10, &_a1}, {10, &_a2}, }, {}, true)
	}
	_s0_25 = fn_339()
	g_46 = _s0_25
	_s0_2 = 33
	g_47 = _s0_2
	_s0_2 = g_35
	_s1_2 = g_47
	_s2_10 = 0.80000000000000004
	{
		_a0: i64 = _s0_2
		_a1: i64 = _s1_2
		_a2: f64 = _s2_10
		_loki_host_call(39, 174, {{2, &_a0}, {2, &_a1}, {10, &_a2}, }, {}, true)
	}
	_s0_2 = g_36
	_s1_2 = 60
	_s2_10 = 0.69999999999999996
	{
		_a0: i64 = _s0_2
		_a1: i64 = _s1_2
		_a2: f64 = _s2_10
		_loki_host_call(40, 174, {{2, &_a0}, {2, &_a1}, {10, &_a2}, }, {}, true)
	}
	fn_340()
	return
}

// func sound.voice
fn_336 :: proc(_p0: i64, _p1: f64, _p2: f64, _p3: f64, _p4: f64, _p5: f64, _p6: f64) -> ^T_23 {
	_l0_2: i64
	_l1_10: f64
	_l2_10: f64
	_l3_10: f64
	_l4_10: f64
	_l5_10: f64
	_l6_10: f64
	_l7_23: ^T_23
	_s0_2: i64
	_s0_23: ^T_23
	_s1_10: f64
	_l0_2 = _p0
	_l1_10 = _p1
	_l2_10 = _p2
	_l3_10 = _p3
	_l4_10 = _p4
	_l5_10 = _p5
	_l6_10 = _p6
	_s0_2 = _l0_2
	{
		_a0: i64 = _s0_2
		_r: ^T_23
		_loki_host_call(41, 131, {{2, &_a0}, }, {23, &_r}, true)
		_s0_23 = _r
	}
	_l7_23 = _s0_23
	_s0_23 = _l7_23
	_s1_10 = _l1_10
	if _s0_23 == nil do _loki_panic(42, "null reference (writing a field)")
	_s0_23.f_attack = _s1_10
	_s0_23 = _l7_23
	_s1_10 = _l2_10
	if _s0_23 == nil do _loki_panic(42, "null reference (writing a field)")
	_s0_23.f_decay = _s1_10
	_s0_23 = _l7_23
	_s1_10 = _l3_10
	if _s0_23 == nil do _loki_panic(42, "null reference (writing a field)")
	_s0_23.f_sustain = _s1_10
	_s0_23 = _l7_23
	_s1_10 = _l4_10
	if _s0_23 == nil do _loki_panic(42, "null reference (writing a field)")
	_s0_23.f_release = _s1_10
	_s0_23 = _l7_23
	_s1_10 = _l5_10
	if _s0_23 == nil do _loki_panic(43, "null reference (writing a field)")
	_s0_23.f_cutoff = _s1_10
	_s0_23 = _l7_23
	_s1_10 = _l6_10
	if _s0_23 == nil do _loki_panic(43, "null reference (writing a field)")
	_s0_23.f_volume = _s1_10
	_s0_23 = _l7_23
	return _s0_23
}

// func sound.player
fn_337 :: proc(_p0: ^T_23, _p1: f64, _p2: f64) -> ^T_23 {
	_l0_23: ^T_23
	_l1_10: f64
	_l2_10: f64
	_s0_23: ^T_23
	_s1_10: f64
	_l0_23 = _p0
	_l1_10 = _p1
	_l2_10 = _p2
	_s0_23 = _l0_23
	_s1_10 = _l1_10
	if _s0_23 == nil do _loki_panic(44, "null reference (writing a field)")
	_s0_23.f_volume = _s1_10
	_s0_23 = _l0_23
	_s1_10 = _l2_10
	if _s0_23 == nil do _loki_panic(45, "null reference (writing a field)")
	_s0_23.f_reverb = _s1_10
	_s0_23 = _l0_23
	return _s0_23
}

// func sound.compose
fn_339 :: proc() -> ^T_25 {
	_l0_25: ^T_25
	_l1_67: Loki_Slice(i64)
	_l2_79: Loki_Slice(Loki_Slice(i64))
	_l3_67: Loki_Slice(i64)
	_l4_2: i64
	_l5_10: f64
	_l6_2: i64
	_l7_67: Loki_Slice(i64)
	_l8_2: i64
	_l9_10: f64
	_l10_2: i64
	_l10_57: Loki_Slice(f64)
	_l11_2: i64
	_l12_10: f64
	_s0_2: i64
	_s0_10: f64
	_s0_12: bool
	_s0_25: ^T_25
	_s0_57: Loki_Slice(f64)
	_s0_67: Loki_Slice(i64)
	_s0_79: Loki_Slice(Loki_Slice(i64))
	_s1_2: i64
	_s1_10: f64
	_s1_12: bool
	_s1_57: Loki_Slice(f64)
	_s1_67: Loki_Slice(i64)
	_s2_2: i64
	_s2_10: f64
	_s2_67: Loki_Slice(i64)
	_s3_2: i64
	_s3_10: f64
	_s3_12: bool
	_s3_67: Loki_Slice(i64)
	_s4_2: i64
	_s4_10: f64
	_s5_2: i64
	_s5_10: f64
	_s5_12: bool
	_s6_2: i64
	_s6_10: f64
	_s7_2: i64
	_s7_10: f64
	_s8_2: i64
	_s9_2: i64
	_s10_2: i64
	_s11_2: i64
	_s12_2: i64
	_s13_2: i64
	_s14_2: i64
	_s15_2: i64
	_s0_2 = 480
	_s1_10 = 148
	{
		_a0: i64 = _s0_2
		_a1: f64 = _s1_10
		_r: ^T_25
		_loki_host_call(46, 206, {{2, &_a0}, {10, &_a1}, }, {25, &_r}, true)
		_s0_25 = _r
	}
	_l0_25 = _s0_25
	_s0_2 = 33
	_s1_2 = 33
	_s2_2 = 29
	_s3_2 = 29
	_s4_2 = 36
	_s5_2 = 36
	_s6_2 = 31
	_s7_2 = 31
	_a1 := new([dynamic]i64); append(_a1, _s0_2, _s1_2, _s2_2, _s3_2, _s4_2, _s5_2, _s6_2, _s7_2); _s0_67 = Loki_Slice(i64){buf = _a1, lo = 0, hi = 8}
	_l1_67 = _s0_67
	_s0_2 = 57
	_s1_2 = 60
	_s2_2 = 64
	_s3_2 = 69
	_a2 := new([dynamic]i64); append(_a2, _s0_2, _s1_2, _s2_2, _s3_2); _s0_67 = Loki_Slice(i64){buf = _a2, lo = 0, hi = 4}
	_s1_2 = 53
	_s2_2 = 57
	_s3_2 = 60
	_s4_2 = 65
	_a3 := new([dynamic]i64); append(_a3, _s1_2, _s2_2, _s3_2, _s4_2); _s1_67 = Loki_Slice(i64){buf = _a3, lo = 0, hi = 4}
	_s2_2 = 60
	_s3_2 = 64
	_s4_2 = 67
	_s5_2 = 72
	_a4 := new([dynamic]i64); append(_a4, _s2_2, _s3_2, _s4_2, _s5_2); _s2_67 = Loki_Slice(i64){buf = _a4, lo = 0, hi = 4}
	_s3_2 = 55
	_s4_2 = 59
	_s5_2 = 62
	_s6_2 = 67
	_a5 := new([dynamic]i64); append(_a5, _s3_2, _s4_2, _s5_2, _s6_2); _s3_67 = Loki_Slice(i64){buf = _a5, lo = 0, hi = 4}
	_a6 := new([dynamic]Loki_Slice(i64)); append(_a6, _s0_67, _s1_67, _s2_67, _s3_67); _s0_79 = Loki_Slice(Loki_Slice(i64)){buf = _a6, lo = 0, hi = 4}
	_l2_79 = _s0_79
	_s0_2 = 0
	_s1_2 = 2
	_s2_2 = 1
	_s3_2 = 3
	_s4_2 = 2
	_s5_2 = 1
	_s6_2 = 3
	_s7_2 = 2
	_s8_2 = 0
	_s9_2 = 3
	_s10_2 = 1
	_s11_2 = 2
	_s12_2 = 3
	_s13_2 = 2
	_s14_2 = 1
	_s15_2 = 0
	_a7 := new([dynamic]i64); append(_a7, _s0_2, _s1_2, _s2_2, _s3_2, _s4_2, _s5_2, _s6_2, _s7_2, _s8_2, _s9_2, _s10_2, _s11_2, _s12_2, _s13_2, _s14_2, _s15_2); _s0_67 = Loki_Slice(i64){buf = _a7, lo = 0, hi = 16}
	_l3_67 = _s0_67
	_s0_2 = 0
	_l4_2 = _s0_2
	_L1: for {
		_s0_2 = _l4_2
		_s1_2 = 16
		_s0_12 = _s0_2 < _s1_2
		if !_s0_12 {
			break _L1
		}
		_s0_2 = _l4_2
		_s1_2 = 4
		_s0_2 = _s0_2 * _s1_2
		_s0_10 = f64(_s0_2)
		_l5_10 = _s0_10
		_s0_2 = _l4_2
		_s1_2 = 8
		_s0_2 = _loki_mod_i(47, _s0_2, _s1_2)
		_s0_2 = _loki_slice_get(47, _l1_67, _s0_2)
		_l6_2 = _s0_2
		_s0_2 = _l4_2
		_s1_2 = 8
		_s0_2 = _loki_mod_i(48, _s0_2, _s1_2)
		_s1_2 = 2
		_s0_2 = _loki_div_i(48, _s0_2, _s1_2)
		_s0_67 = _loki_slice_get(48, _l2_79, _s0_2)
		_l7_67 = _s0_67
		_s0_2 = 0
		_l8_2 = _s0_2
		_L3: for {
			_s0_2 = _l8_2
			_s1_2 = 4
			_s0_12 = _s0_2 < _s1_2
			if !_s0_12 {
				break _L3
			}
			_B6: {
				_s0_10 = _l5_10
				_s1_2 = _l8_2
				_s1_10 = f64(_s1_2)
				_s0_10 = _s0_10 + _s1_10
				_l9_10 = _s0_10
				_s0_25 = _l0_25
				_s1_2 = 0
				_s2_2 = 36
				_s3_10 = _l9_10
				_s4_10 = 0.20000000000000001
				_s5_10 = 1
				{
					_a0: ^T_25 = _s0_25
					_a1: i64 = _s1_2
					_a2: i64 = _s2_2
					_a3: f64 = _s3_10
					_a4: f64 = _s4_10
					_a5: f64 = _s5_10
					_loki_host_call(49, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
				}
				_s0_2 = _l8_2
				_s1_2 = 2
				_s0_2 = _loki_mod_i(50, _s0_2, _s1_2)
				_s1_2 = 1
				_s0_12 = _s0_2 == _s1_2
				if !_s0_12 {
					break _B6
				}
				_s0_25 = _l0_25
				_s1_2 = 1
				_s2_2 = 52
				_s3_10 = _l9_10
				_s4_10 = 0.20000000000000001
				_s5_10 = 0.90000000000000002
				{
					_a0: ^T_25 = _s0_25
					_a1: i64 = _s1_2
					_a2: i64 = _s2_2
					_a3: f64 = _s3_10
					_a4: f64 = _s4_10
					_a5: f64 = _s5_10
					_loki_host_call(50, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
				}
			}
			_B9: {
				_B8: {
					_s0_25 = _l0_25
					_s1_2 = _l4_2
					_s2_2 = 8
					_s1_12 = _s1_2 >= _s2_2
					if !_s1_12 {
						break _B8
					}
					_s1_2 = 6
					break _B9
				}
				_s1_2 = 2
			}
			_B17: {
				_s2_2 = 66
				_s3_10 = _l9_10
				_s4_10 = 0.5
				_s3_10 = _s3_10 + _s4_10
				_s4_10 = 0.22
				_s5_10 = 0.90000000000000002
				{
					_a0: ^T_25 = _s0_25
					_a1: i64 = _s1_2
					_a2: i64 = _s2_2
					_a3: f64 = _s3_10
					_a4: f64 = _s4_10
					_a5: f64 = _s5_10
					_loki_host_call(51, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
				}
				_s0_2 = _l4_2
				_s1_2 = 4
				_s0_12 = _s0_2 >= _s1_2
				if !_s0_12 {
					break _B17
				}
				_s0_10 = 0
				_s1_10 = 0.25
				_s2_10 = 0.75
				_a8 := new([dynamic]f64); append(_a8, _s0_10, _s1_10, _s2_10); _s0_57 = Loki_Slice(f64){buf = _a8, lo = 0, hi = 3}
				_l10_57 = _s0_57
				_s0_2 = 0
				_l11_2 = _s0_2
				_L11: for {
					_s0_2 = _l11_2
					_s1_57 = _l10_57
					_s1_2 = _loki_slice_len(_s1_57)
					_s0_12 = _s0_2 < _s1_2
					if !_s0_12 {
						break _L11
					}
					_B15: {
						_B14: {
							_s0_57 = _l10_57
							_s1_2 = _l11_2
							_s0_10 = _loki_slice_get(52, _s0_57, _s1_2)
							_l12_10 = _s0_10
							_s0_25 = _l0_25
							_s1_2 = 2
							_s2_2 = 66
							_s3_10 = _l9_10
							_s4_10 = _l12_10
							_s3_10 = _s3_10 + _s4_10
							_s4_10 = 0.22
							_s5_10 = _l12_10
							_s6_10 = 0
							_s5_12 = _s5_10 == _s6_10
							if !_s5_12 {
								break _B14
							}
							_s5_10 = 0.59999999999999998
							break _B15
						}
						_s5_10 = 0.40000000000000002
					}
					{
						_a0: ^T_25 = _s0_25
						_a1: i64 = _s1_2
						_a2: i64 = _s2_2
						_a3: f64 = _s3_10
						_a4: f64 = _s4_10
						_a5: f64 = _s5_10
						_loki_host_call(52, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
					}
					_s0_2 = _l11_2
					_s1_2 = 1
					_s0_2 = _s0_2 + _s1_2
					_l11_2 = _s0_2
					continue _L11
				}
			}
			_s0_2 = 1
			_l10_2 = _s0_2
			_L18: for {
				_s0_2 = _l10_2
				_s1_2 = 4
				_s0_12 = _s0_2 < _s1_2
				if !_s0_12 {
					break _L18
				}
				_B22: {
					_B21: {
						_s0_25 = _l0_25
						_s1_2 = 3
						_s2_2 = _l6_2
						_s3_2 = _l10_2
						_s4_2 = 3
						_s3_12 = _s3_2 == _s4_2
						if !_s3_12 {
							break _B21
						}
						_s3_2 = 12
						break _B22
					}
					_s3_2 = 0
				}
				_s2_2 = _s2_2 + _s3_2
				_s3_10 = _l9_10
				_s4_2 = _l10_2
				_s4_10 = f64(_s4_2)
				_s5_10 = 0.25
				_s4_10 = _s4_10 * _s5_10
				_s3_10 = _s3_10 + _s4_10
				_s4_10 = 0.20000000000000001
				_s5_10 = 0.80000000000000004
				{
					_a0: ^T_25 = _s0_25
					_a1: i64 = _s1_2
					_a2: i64 = _s2_2
					_a3: f64 = _s3_10
					_a4: f64 = _s4_10
					_a5: f64 = _s5_10
					_loki_host_call(53, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
				}
				_l10_2 += 1
				continue _L18
			}
			_l8_2 += 1
			continue _L3
		}
		_B29: {
			_s0_2 = _l4_2
			_s1_2 = 4
			_s0_2 = _loki_mod_i(54, _s0_2, _s1_2)
			_s1_2 = 0
			_s0_12 = _s0_2 == _s1_2
			if !_s0_12 {
				break _B29
			}
			_B28: {
				_B27: {
					_s0_25 = _l0_25
					_s1_2 = 5
					_s2_2 = 60
					_s3_10 = _l5_10
					_s4_10 = 4
					_s5_2 = _l4_2
					_s6_2 = 8
					_s5_2 = _loki_mod_i(54, _s5_2, _s6_2)
					_s6_2 = 0
					_s5_12 = _s5_2 == _s6_2
					if !_s5_12 {
						break _B27
					}
					_s5_10 = 0.90000000000000002
					break _B28
				}
				_s5_10 = 0.59999999999999998
			}
			{
				_a0: ^T_25 = _s0_25
				_a1: i64 = _s1_2
				_a2: i64 = _s2_2
				_a3: f64 = _s3_10
				_a4: f64 = _s4_10
				_a5: f64 = _s5_10
				_loki_host_call(54, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
			}
		}
		_B33: {
			_s0_2 = _l4_2
			_s1_2 = 4
			_s0_2 = _loki_mod_i(55, _s0_2, _s1_2)
			_s1_2 = 3
			_s0_12 = _s0_2 == _s1_2
			if !_s0_12 {
				break _B33
			}
			_s0_2 = 1
			_l8_2 = _s0_2
			_L31: for {
				_s0_2 = _l8_2
				_s1_2 = 4
				_s0_12 = _s0_2 < _s1_2
				if !_s0_12 {
					break _L31
				}
				_s0_25 = _l0_25
				_s1_2 = 1
				_s2_2 = 52
				_s3_2 = _l8_2
				_s2_2 = _s2_2 + _s3_2
				_s3_10 = _l5_10
				_s4_10 = 3
				_s3_10 = _s3_10 + _s4_10
				_s4_2 = _l8_2
				_s4_10 = f64(_s4_2)
				_s5_10 = 0.25
				_s4_10 = _s4_10 * _s5_10
				_s3_10 = _s3_10 + _s4_10
				_s4_10 = 0.20000000000000001
				_s5_10 = 0.40000000000000002
				_s6_2 = _l8_2
				_s6_10 = f64(_s6_2)
				_s7_10 = 0.12
				_s6_10 = _s6_10 * _s7_10
				_s5_10 = _s5_10 + _s6_10
				{
					_a0: ^T_25 = _s0_25
					_a1: i64 = _s1_2
					_a2: i64 = _s2_2
					_a3: f64 = _s3_10
					_a4: f64 = _s4_10
					_a5: f64 = _s5_10
					_loki_host_call(55, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
				}
				_l8_2 += 1
				continue _L31
			}
		}
		_B51: {
			_B35: {
				_s0_2 = _l4_2
				_s1_2 = 2
				_s0_12 = _s0_2 < _s1_2
				if !_s0_12 {
					break _B35
				}
				break _B51
			}
			_s0_2 = 0
			_l8_2 = _s0_2
			_L36: for {
				_s0_2 = _l8_2
				_s1_2 = 16
				_s0_12 = _s0_2 < _s1_2
				if !_s0_12 {
					break _L36
				}
				_B40: {
					_B39: {
						_s0_2 = _l4_2
						_s1_2 = 8
						_s0_12 = _s0_2 < _s1_2
						if !_s0_12 {
							break _B39
						}
						_s0_2 = _l8_2
						_s1_2 = 2
						_s0_2 = _loki_mod_i(56, _s0_2, _s1_2)
						_s1_2 = 1
						_s0_12 = _s0_2 == _s1_2
						break _B40
					}
					_s0_12 = false
				}
				_B49: {
					_B42: {
						if !_s0_12 {
							break _B42
						}
						break _B49
					}
					_B45: {
						_B44: {
							_s0_25 = _l0_25
							_s1_2 = 4
							_s2_2 = _l8_2
							_s2_2 = _loki_slice_get(57, _l3_67, _s2_2)
							_s2_2 = _loki_slice_get(57, _l7_67, _s2_2)
							_s3_2 = _l4_2
							_s4_2 = 12
							_s3_12 = _s3_2 >= _s4_2
							if !_s3_12 {
								break _B44
							}
							_s3_2 = 12
							break _B45
						}
						_s3_2 = 0
					}
					_B48: {
						_B47: {
							_s2_2 = _s2_2 + _s3_2
							_s3_10 = _l5_10
							_s4_2 = _l8_2
							_s4_10 = f64(_s4_2)
							_s5_10 = 0.25
							_s4_10 = _s4_10 * _s5_10
							_s3_10 = _s3_10 + _s4_10
							_s4_10 = 0.20000000000000001
							_s5_2 = _l8_2
							_s6_2 = 4
							_s5_2 = _loki_mod_i(57, _s5_2, _s6_2)
							_s6_2 = 0
							_s5_12 = _s5_2 == _s6_2
							if !_s5_12 {
								break _B47
							}
							_s5_10 = 0.90000000000000002
							break _B48
						}
						_s5_10 = 0.59999999999999998
					}
					{
						_a0: ^T_25 = _s0_25
						_a1: i64 = _s1_2
						_a2: i64 = _s2_2
						_a3: f64 = _s3_10
						_a4: f64 = _s4_10
						_a5: f64 = _s5_10
						_loki_host_call(57, 207, {{25, &_a0}, {2, &_a1}, {2, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {}, true)
					}
				}
				_l8_2 += 1
				continue _L36
			}
		}
		_l4_2 += 1
		continue _L1
	}
	_s0_25 = _l0_25
	_s1_10 = 64
	{
		_a0: ^T_25 = _s0_25
		_a1: f64 = _s1_10
		_loki_host_call(58, 209, {{25, &_a0}, {10, &_a1}, }, {}, true)
	}
	_s0_25 = _l0_25
	return _s0_25
}

// func sound.start_music
fn_340 :: proc() {
	_s0_2: i64
	_s0_12: bool
	_s0_25: ^T_25
	_s1_2: i64
	_s2_12: bool
	_s3_10: f64
	_s4_10: f64
	_s5_10: f64
	_B3: {
		_B2: {
			_s0_12 = g_44
			if !_s0_12 {
				break _B2
			}
			_s0_2 = g_45
			_s1_2 = 0
			_s0_12 = _s0_2 < _s1_2
			break _B3
		}
		_s0_12 = false
	}
	_B5: {
		if !_s0_12 {
			break _B5
		}
		_s0_25 = g_46
		_s1_2 = g_43
		_s2_12 = true
		_s3_10 = 0
		_s4_10 = 1
		_s5_10 = 0.5
		{
			_a0: ^T_25 = _s0_25
			_a1: i64 = _s1_2
			_a2: bool = _s2_12
			_a3: f64 = _s3_10
			_a4: f64 = _s4_10
			_a5: f64 = _s5_10
			_r: i64
			_loki_host_call(59, 211, {{25, &_a0}, {2, &_a1}, {12, &_a2}, {10, &_a3}, {10, &_a4}, {10, &_a5}, }, {2, &_r}, true)
			_s0_2 = _r
		}
		g_45 = _s0_2
	}
	return
}

main :: proc() {
	heap := new(Loki_Heap)
	_loki_heap_init(heap, 64 << 30, &heap)
	context.allocator = {_loki_heap_proc, heap}
	_loki_wipe_stack()
	_loki_run()
}

// Not inlined: the collector looks at the stack below main's frame.
_loki_run :: #force_no_inline proc() {
	_loki_host_start()
	fn_348()
	fn_347()
	_loki_exit(0)
}

// class Error
T_19 :: struct {
	f_kind: i64,
	f_message: string,
	f_instigator: ^T_19,
}

// class loki_audio.Osc
T_21 :: struct {
	f_wave: i64,
	f_level: f64,
	f_semi: i64,
	f_detune: f64,
	f_duty: f64,
	f_table: Loki_Slice(f64),
}

// class loki_audio.FmOp
T_22 :: struct {
	f_wave: i64,
	f_ratio: f64,
	f_detune: f64,
	f_level: f64,
	f_attack: f64,
	f_decay: f64,
	f_sustain: f64,
	f_release: f64,
	f_feedback: f64,
	f_velocity_sens: f64,
}

// class loki_audio.Instrument
T_23 :: struct {
	f_mode: i64,
	f_wave: i64,
	f_duty: f64,
	f_table: Loki_Slice(f64),
	f_osc1: ^T_21,
	f_osc2: ^T_21,
	f_osc3: ^T_21,
	f_fm_algorithm: i64,
	f_op1: ^T_22,
	f_op2: ^T_22,
	f_op3: ^T_22,
	f_op4: ^T_22,
	f_ks_decay: f64,
	f_ks_damping: f64,
	f_ks_brightness: f64,
	f_ks_pick_pos: f64,
	f_ks_release_damp: f64,
	f_ks_sustain_drive: f64,
	f_ks_drum_blend: f64,
	f_modal_body: i64,
	f_modal_decay: f64,
	f_modal_hardness: f64,
	f_modal_damping: f64,
	f_modal_strike_pos: f64,
	f_modal_inharmonicity: f64,
	f_modal_pitch_drop: f64,
	f_modal_pitch_time: f64,
	f_modal_snare: f64,
	f_modal_release_damp: f64,
	f_particle_kind: i64,
	f_particle_decay: f64,
	f_particle_density: f64,
	f_particle_resonance: f64,
	f_particle_brightness: f64,
	f_cymbal_decay: f64,
	f_cymbal_tone: f64,
	f_cymbal_shimmer: f64,
	f_cymbal_choke: f64,
	f_attack: f64,
	f_decay: f64,
	f_sustain: f64,
	f_release: f64,
	f_filter_mode: i64,
	f_cutoff: f64,
	f_resonance: f64,
	f_filter_env: f64,
	f_filter_attack: f64,
	f_filter_decay: f64,
	f_filter_sustain: f64,
	f_filter_release: f64,
	f_key_track: f64,
	f_volume: f64,
	f_pan: f64,
	f_vibrato_rate: f64,
	f_vibrato_depth: f64,
	f_drive: f64,
	f_reverb: f64,
	f_mono: bool,
}

// class loki_audio.MidiClip
T_25 :: struct {
	f_id: i64,
	f_length_beats: f64,
	f_length_seconds: f64,
	f_bpm: f64,
	f_tracks: i64,
	f_events: i64,
}

// class math.Rng
T_27 :: struct {
	f_state: i64,
}

// struct vec3.Vec3
T_28 :: struct {
	f_x: f64,
	f_y: f64,
	f_z: f64,
}

// struct spline.Frame
T_30 :: struct {
	f_pos: T_28,
	f_forward: T_28,
	f_right: T_28,
	f_up: T_28,
}

// struct spline.Near
T_31 :: struct {
	f_distance: f64,
	f_side: f64,
	f_height: f64,
	f_index: i64,
}

// class spline.Path
T_32 :: struct {
	f_frames: Loki_Slice(T_30),
	f_length: f64,
	f_spacing: f64,
	f_is_closed: bool,
}

// struct track.Pad
T_33 :: struct {
	f_kind: i64,
	f_distance: f64,
	f_side: f64,
}

// struct race.Event
T_34 :: struct {
	f_what: i64,
	f_ship: i64,
	f_pos: T_28,
	f_force: f64,
}

// struct race.Controls
T_35 :: struct {
	f_steer: f64,
	f_left: f64,
	f_right: f64,
	f_thrust: f64,
	f_boost: bool,
	f_fire: bool,
}

// class race.Ship
T_36 :: struct {
	f_id: i64,
	f_name: string,
	f_is_player: bool,
	f_skill: f64,
	f_distance: f64,
	f_side: f64,
	f_height: f64,
	f_ahead: f64,
	f_across: f64,
	f_climb: f64,
	f_yaw: f64,
	f_steer: f64,
	f_roll: f64,
	f_pitch: f64,
	f_energy: f64,
	f_boost: f64,
	f_boosting: bool,
	f_turbo_time: f64,
	f_shield_time: f64,
	f_spin_time: f64,
	f_dead_time: f64,
	f_grind: f64,
	f_charging: bool,
	f_weapon: i64,
	f_ammo: i64,
	f_fire_wait: f64,
	f_pad_wait: f64,
	f_lap: i64,
	f_place: i64,
	f_lap_time: f64,
	f_last_lap: f64,
	f_best_lap: f64,
	f_finished: bool,
	f_finish_time: f64,
	f_input: T_35,
	f_want_side: f64,
	f_think_wait: f64,
}

// struct race.Shot
T_37 :: struct {
	f_what: i64,
	f_owner: i64,
	f_target: i64,
	f_distance: f64,
	f_side: f64,
	f_height: f64,
	f_ahead: f64,
	f_across: f64,
	f_age: f64,
	f_life: f64,
}

_enum_str_38 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Failed"
	case 1: return "NotFound"
	case 2: return "Exists"
	case 3: return "Denied"
	case 4: return "Invalid"
	case 5: return "Closed"
	case 6: return "Timeout"
	case 7: return "Unreachable"
	case 8: return "End"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_40 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Square"
	case 1: return "Saw"
	case 2: return "Triangle"
	case 3: return "Sine"
	case 4: return "Noise"
	case 5: return "Table"
	case 6: return "Off"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_41 :: proc(v: i64) -> string {
	switch v {
	case 0: return "LowPass24"
	case 1: return "LowPass12"
	case 2: return "BandPass"
	case 3: return "HighPass"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_43 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Analog"
	case 1: return "FM"
	case 2: return "String"
	case 3: return "Modal"
	case 4: return "Particle"
	case 5: return "Cymbal"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_44 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Membrane"
	case 1: return "Bar"
	case 2: return "Plate"
	case 3: return "Bell"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_45 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Shaker"
	case 1: return "Tambourine"
	case 2: return "Cabasa"
	case 3: return "Chimes"
	case 4: return "Rainstick"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_51 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Speed"
	case 1: return "Weapon"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_52 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Menu"
	case 1: return "Countdown"
	case 2: return "Racing"
	case 3: return "Results"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_53 :: proc(v: i64) -> string {
	switch v {
	case 0: return "None"
	case 1: return "Bolts"
	case 2: return "Missile"
	case 3: return "Mines"
	case 4: return "Shield"
	case 5: return "Turbo"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_54 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Bolt"
	case 1: return "Missile"
	case 2: return "Mine"
	}
	return fmt.aprintf("%d", v)
}

_enum_str_55 :: proc(v: i64) -> string {
	switch v {
	case 0: return "Hit"
	case 1: return "Explosion"
	case 2: return "Wall"
	case 3: return "Bump"
	case 4: return "Fire"
	case 5: return "Pickup"
	case 6: return "SpeedPad"
	case 7: return "ShieldUp"
	case 8: return "Turbo"
	case 9: return "Lap"
	case 10: return "Finish"
	case 11: return "Respawn"
	case 12: return "Count"
	case 13: return "Go"
	case 14: return "Land"
	}
	return fmt.aprintf("%d", v)
}

_loki_is_iface_18 :: proc(a: Loki_Any) -> bool {
	if a.ptr == nil do return false
	return true
}

Loki_Error :: T_19
LOKI_THREADS :: false
LOKI_TESTS :: false
LOKI_T_INT :: 2
LOKI_T_U64 :: 9
LOKI_T_FLOAT :: 10
LOKI_T_ANY :: 18

_loki_types := [80]Loki_Type{
	2 = {kind = .Int, index = 2, name = "int", size = size_of(i64)},
	9 = {kind = .Int, index = 9, name = "u64", size = size_of(u64), unsigned = true},
	10 = {kind = .Float, index = 10, name = "float", size = size_of(f64)},
	12 = {kind = .Bool, index = 12, name = "bool", size = size_of(bool)},
	13 = {kind = .String, index = 13, name = "string", size = size_of(string)},
	15 = {kind = .Binary, index = 15, name = "binary", size = size_of(Loki_Bin)},
	18 = {kind = .Interface, index = 18, name = "Any", size = size_of(Loki_Any)},
	19 = {kind = .Struct, index = 19, name = "Error", size = size_of(^T_19), is_value = false, obj_size = size_of(T_19), fields = {{"kind", 38, offset_of(T_19, f_kind)}, {"message", 13, offset_of(T_19, f_message)}, {"instigator", 19, offset_of(T_19, f_instigator)}, }},
	21 = {kind = .Struct, index = 21, name = "loki_audio.Osc", size = size_of(^T_21), is_value = false, obj_size = size_of(T_21), fields = {{"wave", 40, offset_of(T_21, f_wave)}, {"level", 10, offset_of(T_21, f_level)}, {"semi", 2, offset_of(T_21, f_semi)}, {"detune", 10, offset_of(T_21, f_detune)}, {"duty", 10, offset_of(T_21, f_duty)}, {"table", 57, offset_of(T_21, f_table)}, }},
	22 = {kind = .Struct, index = 22, name = "loki_audio.FmOp", size = size_of(^T_22), is_value = false, obj_size = size_of(T_22), fields = {{"wave", 40, offset_of(T_22, f_wave)}, {"ratio", 10, offset_of(T_22, f_ratio)}, {"detune", 10, offset_of(T_22, f_detune)}, {"level", 10, offset_of(T_22, f_level)}, {"attack", 10, offset_of(T_22, f_attack)}, {"decay", 10, offset_of(T_22, f_decay)}, {"sustain", 10, offset_of(T_22, f_sustain)}, {"release", 10, offset_of(T_22, f_release)}, {"feedback", 10, offset_of(T_22, f_feedback)}, {"velocity_sens", 10, offset_of(T_22, f_velocity_sens)}, }},
	23 = {kind = .Struct, index = 23, name = "loki_audio.Instrument", size = size_of(^T_23), is_value = false, obj_size = size_of(T_23), fields = {{"mode", 43, offset_of(T_23, f_mode)}, {"wave", 40, offset_of(T_23, f_wave)}, {"duty", 10, offset_of(T_23, f_duty)}, {"table", 57, offset_of(T_23, f_table)}, {"osc1", 21, offset_of(T_23, f_osc1)}, {"osc2", 21, offset_of(T_23, f_osc2)}, {"osc3", 21, offset_of(T_23, f_osc3)}, {"fm_algorithm", 2, offset_of(T_23, f_fm_algorithm)}, {"op1", 22, offset_of(T_23, f_op1)}, {"op2", 22, offset_of(T_23, f_op2)}, {"op3", 22, offset_of(T_23, f_op3)}, {"op4", 22, offset_of(T_23, f_op4)}, {"ks_decay", 10, offset_of(T_23, f_ks_decay)}, {"ks_damping", 10, offset_of(T_23, f_ks_damping)}, {"ks_brightness", 10, offset_of(T_23, f_ks_brightness)}, {"ks_pick_pos", 10, offset_of(T_23, f_ks_pick_pos)}, {"ks_release_damp", 10, offset_of(T_23, f_ks_release_damp)}, {"ks_sustain_drive", 10, offset_of(T_23, f_ks_sustain_drive)}, {"ks_drum_blend", 10, offset_of(T_23, f_ks_drum_blend)}, {"modal_body", 44, offset_of(T_23, f_modal_body)}, {"modal_decay", 10, offset_of(T_23, f_modal_decay)}, {"modal_hardness", 10, offset_of(T_23, f_modal_hardness)}, {"modal_damping", 10, offset_of(T_23, f_modal_damping)}, {"modal_strike_pos", 10, offset_of(T_23, f_modal_strike_pos)}, {"modal_inharmonicity", 10, offset_of(T_23, f_modal_inharmonicity)}, {"modal_pitch_drop", 10, offset_of(T_23, f_modal_pitch_drop)}, {"modal_pitch_time", 10, offset_of(T_23, f_modal_pitch_time)}, {"modal_snare", 10, offset_of(T_23, f_modal_snare)}, {"modal_release_damp", 10, offset_of(T_23, f_modal_release_damp)}, {"particle_kind", 45, offset_of(T_23, f_particle_kind)}, {"particle_decay", 10, offset_of(T_23, f_particle_decay)}, {"particle_density", 10, offset_of(T_23, f_particle_density)}, {"particle_resonance", 10, offset_of(T_23, f_particle_resonance)}, {"particle_brightness", 10, offset_of(T_23, f_particle_brightness)}, {"cymbal_decay", 10, offset_of(T_23, f_cymbal_decay)}, {"cymbal_tone", 10, offset_of(T_23, f_cymbal_tone)}, {"cymbal_shimmer", 10, offset_of(T_23, f_cymbal_shimmer)}, {"cymbal_choke", 10, offset_of(T_23, f_cymbal_choke)}, {"attack", 10, offset_of(T_23, f_attack)}, {"decay", 10, offset_of(T_23, f_decay)}, {"sustain", 10, offset_of(T_23, f_sustain)}, {"release", 10, offset_of(T_23, f_release)}, {"filter_mode", 41, offset_of(T_23, f_filter_mode)}, {"cutoff", 10, offset_of(T_23, f_cutoff)}, {"resonance", 10, offset_of(T_23, f_resonance)}, {"filter_env", 10, offset_of(T_23, f_filter_env)}, {"filter_attack", 10, offset_of(T_23, f_filter_attack)}, {"filter_decay", 10, offset_of(T_23, f_filter_decay)}, {"filter_sustain", 10, offset_of(T_23, f_filter_sustain)}, {"filter_release", 10, offset_of(T_23, f_filter_release)}, {"key_track", 10, offset_of(T_23, f_key_track)}, {"volume", 10, offset_of(T_23, f_volume)}, {"pan", 10, offset_of(T_23, f_pan)}, {"vibrato_rate", 10, offset_of(T_23, f_vibrato_rate)}, {"vibrato_depth", 10, offset_of(T_23, f_vibrato_depth)}, {"drive", 10, offset_of(T_23, f_drive)}, {"reverb", 10, offset_of(T_23, f_reverb)}, {"mono", 12, offset_of(T_23, f_mono)}, }},
	25 = {kind = .Struct, index = 25, name = "loki_audio.MidiClip", size = size_of(^T_25), is_value = false, obj_size = size_of(T_25), fields = {{"id", 2, offset_of(T_25, f_id)}, {"length_beats", 10, offset_of(T_25, f_length_beats)}, {"length_seconds", 10, offset_of(T_25, f_length_seconds)}, {"bpm", 10, offset_of(T_25, f_bpm)}, {"tracks", 2, offset_of(T_25, f_tracks)}, {"events", 2, offset_of(T_25, f_events)}, }},
	27 = {kind = .Struct, index = 27, name = "math.Rng", size = size_of(^T_27), is_value = false, obj_size = size_of(T_27), fields = {{"state", 2, offset_of(T_27, f_state)}, }},
	28 = {kind = .Struct, index = 28, name = "vec3.Vec3", size = size_of(T_28), is_value = true, obj_size = size_of(T_28), fields = {{"x", 10, offset_of(T_28, f_x)}, {"y", 10, offset_of(T_28, f_y)}, {"z", 10, offset_of(T_28, f_z)}, }},
	30 = {kind = .Struct, index = 30, name = "spline.Frame", size = size_of(T_30), is_value = true, obj_size = size_of(T_30), fields = {{"pos", 28, offset_of(T_30, f_pos)}, {"forward", 28, offset_of(T_30, f_forward)}, {"right", 28, offset_of(T_30, f_right)}, {"up", 28, offset_of(T_30, f_up)}, }},
	31 = {kind = .Struct, index = 31, name = "spline.Near", size = size_of(T_31), is_value = true, obj_size = size_of(T_31), fields = {{"distance", 10, offset_of(T_31, f_distance)}, {"side", 10, offset_of(T_31, f_side)}, {"height", 10, offset_of(T_31, f_height)}, {"index", 2, offset_of(T_31, f_index)}, }},
	32 = {kind = .Struct, index = 32, name = "spline.Path", size = size_of(^T_32), is_value = false, obj_size = size_of(T_32), fields = {{"frames", 59, offset_of(T_32, f_frames)}, {"length", 10, offset_of(T_32, f_length)}, {"spacing", 10, offset_of(T_32, f_spacing)}, {"is_closed", 12, offset_of(T_32, f_is_closed)}, }},
	33 = {kind = .Struct, index = 33, name = "track.Pad", size = size_of(T_33), is_value = true, obj_size = size_of(T_33), fields = {{"kind", 51, offset_of(T_33, f_kind)}, {"distance", 10, offset_of(T_33, f_distance)}, {"side", 10, offset_of(T_33, f_side)}, }},
	34 = {kind = .Struct, index = 34, name = "race.Event", size = size_of(T_34), is_value = true, obj_size = size_of(T_34), fields = {{"what", 55, offset_of(T_34, f_what)}, {"ship", 2, offset_of(T_34, f_ship)}, {"pos", 28, offset_of(T_34, f_pos)}, {"force", 10, offset_of(T_34, f_force)}, }},
	35 = {kind = .Struct, index = 35, name = "race.Controls", size = size_of(T_35), is_value = true, obj_size = size_of(T_35), fields = {{"steer", 10, offset_of(T_35, f_steer)}, {"left", 10, offset_of(T_35, f_left)}, {"right", 10, offset_of(T_35, f_right)}, {"thrust", 10, offset_of(T_35, f_thrust)}, {"boost", 12, offset_of(T_35, f_boost)}, {"fire", 12, offset_of(T_35, f_fire)}, }},
	36 = {kind = .Struct, index = 36, name = "race.Ship", size = size_of(^T_36), is_value = false, obj_size = size_of(T_36), fields = {{"id", 2, offset_of(T_36, f_id)}, {"name", 13, offset_of(T_36, f_name)}, {"is_player", 12, offset_of(T_36, f_is_player)}, {"skill", 10, offset_of(T_36, f_skill)}, {"distance", 10, offset_of(T_36, f_distance)}, {"side", 10, offset_of(T_36, f_side)}, {"height", 10, offset_of(T_36, f_height)}, {"ahead", 10, offset_of(T_36, f_ahead)}, {"across", 10, offset_of(T_36, f_across)}, {"climb", 10, offset_of(T_36, f_climb)}, {"yaw", 10, offset_of(T_36, f_yaw)}, {"steer", 10, offset_of(T_36, f_steer)}, {"roll", 10, offset_of(T_36, f_roll)}, {"pitch", 10, offset_of(T_36, f_pitch)}, {"energy", 10, offset_of(T_36, f_energy)}, {"boost", 10, offset_of(T_36, f_boost)}, {"boosting", 12, offset_of(T_36, f_boosting)}, {"turbo_time", 10, offset_of(T_36, f_turbo_time)}, {"shield_time", 10, offset_of(T_36, f_shield_time)}, {"spin_time", 10, offset_of(T_36, f_spin_time)}, {"dead_time", 10, offset_of(T_36, f_dead_time)}, {"grind", 10, offset_of(T_36, f_grind)}, {"charging", 12, offset_of(T_36, f_charging)}, {"weapon", 53, offset_of(T_36, f_weapon)}, {"ammo", 2, offset_of(T_36, f_ammo)}, {"fire_wait", 10, offset_of(T_36, f_fire_wait)}, {"pad_wait", 10, offset_of(T_36, f_pad_wait)}, {"lap", 2, offset_of(T_36, f_lap)}, {"place", 2, offset_of(T_36, f_place)}, {"lap_time", 10, offset_of(T_36, f_lap_time)}, {"last_lap", 10, offset_of(T_36, f_last_lap)}, {"best_lap", 10, offset_of(T_36, f_best_lap)}, {"finished", 12, offset_of(T_36, f_finished)}, {"finish_time", 10, offset_of(T_36, f_finish_time)}, {"input", 35, offset_of(T_36, f_input)}, {"want_side", 10, offset_of(T_36, f_want_side)}, {"think_wait", 10, offset_of(T_36, f_think_wait)}, }},
	37 = {kind = .Struct, index = 37, name = "race.Shot", size = size_of(T_37), is_value = true, obj_size = size_of(T_37), fields = {{"what", 54, offset_of(T_37, f_what)}, {"owner", 2, offset_of(T_37, f_owner)}, {"target", 2, offset_of(T_37, f_target)}, {"distance", 10, offset_of(T_37, f_distance)}, {"side", 10, offset_of(T_37, f_side)}, {"height", 10, offset_of(T_37, f_height)}, {"ahead", 10, offset_of(T_37, f_ahead)}, {"across", 10, offset_of(T_37, f_across)}, {"age", 10, offset_of(T_37, f_age)}, {"life", 10, offset_of(T_37, f_life)}, }},
	38 = {kind = .Enum, index = 38, name = "ErrorKind", size = size_of(i64)},
	40 = {kind = .Enum, index = 40, name = "loki_audio.Wave", size = size_of(i64)},
	41 = {kind = .Enum, index = 41, name = "loki_audio.FilterMode", size = size_of(i64)},
	43 = {kind = .Enum, index = 43, name = "loki_audio.SynthMode", size = size_of(i64)},
	44 = {kind = .Enum, index = 44, name = "loki_audio.ModalBody", size = size_of(i64)},
	45 = {kind = .Enum, index = 45, name = "loki_audio.ParticleKind", size = size_of(i64)},
	51 = {kind = .Enum, index = 51, name = "track.PadKind", size = size_of(i64)},
	52 = {kind = .Enum, index = 52, name = "race.Phase", size = size_of(i64)},
	53 = {kind = .Enum, index = 53, name = "race.Weapon", size = size_of(i64)},
	54 = {kind = .Enum, index = 54, name = "race.What", size = size_of(i64)},
	55 = {kind = .Enum, index = 55, name = "race.Happening", size = size_of(i64)},
	57 = {kind = .Slice, index = 57, name = "float[]", size = size_of(Loki_Slice(f64)), elem = 10},
	59 = {kind = .Slice, index = 59, name = "spline.Frame[]", size = size_of(Loki_Slice(T_30)), elem = 30},
	67 = {kind = .Slice, index = 67, name = "int[]", size = size_of(Loki_Slice(i64)), elem = 2},
	72 = {kind = .Slice, index = 72, name = "race.Ship[]", size = size_of(Loki_Slice(^T_36)), elem = 36},
	73 = {kind = .Slice, index = 73, name = "track.Pad[]", size = size_of(Loki_Slice(T_33)), elem = 33},
	74 = {kind = .Slice, index = 74, name = "race.Shot[]", size = size_of(Loki_Slice(T_37)), elem = 37},
	75 = {kind = .Slice, index = 75, name = "race.Event[]", size = size_of(Loki_Slice(T_34)), elem = 34},
	79 = {kind = .Slice, index = 79, name = "int[][]", size = size_of(Loki_Slice(Loki_Slice(i64))), elem = 67},
}

_loki_fns := [?]Loki_Fn{
	{},
}

_loki_sites := [?]Loki_Site{
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/lv.loki", 2, "main"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/lv.loki", 3, "main"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 143, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 41, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 42, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 43, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 46, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 47, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 50, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 51, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 52, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 56, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 57, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 58, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 60, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 61, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 62, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 63, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 66, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 67, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 69, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 70, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 71, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 72, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 73, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 74, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 75, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 78, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 81, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 82, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 83, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 84, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 85, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 148, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 89, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 90, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 91, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 92, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 93, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 97, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 98, "sound.init"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 24, "sound.voice"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 25, "sound.voice"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 26, "sound.voice"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 32, "sound.player"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 33, "sound.player"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 104, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 110, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 111, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 114, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 115, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 116, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 117, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 118, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 120, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 121, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 124, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 125, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 128, "sound.compose"},
	{"C:/Users/bwarf/AppData/Local/Temp/claude/s/841328335909/scratchpad/au/sn/sound.loki", 133, "sound.start_music"},
	{},
}

_loki_scan_globals :: proc(h: ^Loki_Heap) {
	_loki_scan(h, uintptr(&g_0), uintptr(&g_0) + size_of(g_0))
	_loki_scan(h, uintptr(&g_1), uintptr(&g_1) + size_of(g_1))
	_loki_scan(h, uintptr(&g_2), uintptr(&g_2) + size_of(g_2))
	_loki_scan(h, uintptr(&g_3), uintptr(&g_3) + size_of(g_3))
	_loki_scan(h, uintptr(&g_4), uintptr(&g_4) + size_of(g_4))
	_loki_scan(h, uintptr(&g_5), uintptr(&g_5) + size_of(g_5))
	_loki_scan(h, uintptr(&g_6), uintptr(&g_6) + size_of(g_6))
	_loki_scan(h, uintptr(&g_7), uintptr(&g_7) + size_of(g_7))
	_loki_scan(h, uintptr(&g_8), uintptr(&g_8) + size_of(g_8))
	_loki_scan(h, uintptr(&g_9), uintptr(&g_9) + size_of(g_9))
	_loki_scan(h, uintptr(&g_10), uintptr(&g_10) + size_of(g_10))
	_loki_scan(h, uintptr(&g_11), uintptr(&g_11) + size_of(g_11))
	_loki_scan(h, uintptr(&g_12), uintptr(&g_12) + size_of(g_12))
	_loki_scan(h, uintptr(&g_13), uintptr(&g_13) + size_of(g_13))
	_loki_scan(h, uintptr(&g_14), uintptr(&g_14) + size_of(g_14))
	_loki_scan(h, uintptr(&g_15), uintptr(&g_15) + size_of(g_15))
	_loki_scan(h, uintptr(&g_16), uintptr(&g_16) + size_of(g_16))
	_loki_scan(h, uintptr(&g_17), uintptr(&g_17) + size_of(g_17))
	_loki_scan(h, uintptr(&g_18), uintptr(&g_18) + size_of(g_18))
	_loki_scan(h, uintptr(&g_19), uintptr(&g_19) + size_of(g_19))
	_loki_scan(h, uintptr(&g_20), uintptr(&g_20) + size_of(g_20))
	_loki_scan(h, uintptr(&g_21), uintptr(&g_21) + size_of(g_21))
	_loki_scan(h, uintptr(&g_22), uintptr(&g_22) + size_of(g_22))
	_loki_scan(h, uintptr(&g_23), uintptr(&g_23) + size_of(g_23))
	_loki_scan(h, uintptr(&g_24), uintptr(&g_24) + size_of(g_24))
	_loki_scan(h, uintptr(&g_25), uintptr(&g_25) + size_of(g_25))
	_loki_scan(h, uintptr(&g_26), uintptr(&g_26) + size_of(g_26))
	_loki_scan(h, uintptr(&g_27), uintptr(&g_27) + size_of(g_27))
	_loki_scan(h, uintptr(&g_28), uintptr(&g_28) + size_of(g_28))
	_loki_scan(h, uintptr(&g_29), uintptr(&g_29) + size_of(g_29))
	_loki_scan(h, uintptr(&g_30), uintptr(&g_30) + size_of(g_30))
	_loki_scan(h, uintptr(&g_31), uintptr(&g_31) + size_of(g_31))
	_loki_scan(h, uintptr(&g_32), uintptr(&g_32) + size_of(g_32))
	_loki_scan(h, uintptr(&g_33), uintptr(&g_33) + size_of(g_33))
	_loki_scan(h, uintptr(&g_34), uintptr(&g_34) + size_of(g_34))
	_loki_scan(h, uintptr(&g_35), uintptr(&g_35) + size_of(g_35))
	_loki_scan(h, uintptr(&g_36), uintptr(&g_36) + size_of(g_36))
	_loki_scan(h, uintptr(&g_37), uintptr(&g_37) + size_of(g_37))
	_loki_scan(h, uintptr(&g_38), uintptr(&g_38) + size_of(g_38))
	_loki_scan(h, uintptr(&g_39), uintptr(&g_39) + size_of(g_39))
	_loki_scan(h, uintptr(&g_40), uintptr(&g_40) + size_of(g_40))
	_loki_scan(h, uintptr(&g_41), uintptr(&g_41) + size_of(g_41))
	_loki_scan(h, uintptr(&g_42), uintptr(&g_42) + size_of(g_42))
	_loki_scan(h, uintptr(&g_43), uintptr(&g_43) + size_of(g_43))
	_loki_scan(h, uintptr(&g_44), uintptr(&g_44) + size_of(g_44))
	_loki_scan(h, uintptr(&g_45), uintptr(&g_45) + size_of(g_45))
	_loki_scan(h, uintptr(&g_46), uintptr(&g_46) + size_of(g_46))
	_loki_scan(h, uintptr(&g_47), uintptr(&g_47) + size_of(g_47))
}

_loki_global_count := 48
_loki_global :: proc(i: int) -> (tid: int, p: rawptr) {
	switch i {
	case 0: return 10, &g_0
	case 1: return 10, &g_1
	case 2: return 2, &g_2
	case 3: return 10, &g_3
	case 4: return 10, &g_4
	case 5: return 10, &g_5
	case 6: return 32, &g_6
	case 7: return 57, &g_7
	case 8: return 57, &g_8
	case 9: return 57, &g_9
	case 10: return 73, &g_10
	case 11: return 10, &g_11
	case 12: return 10, &g_12
	case 13: return 10, &g_13
	case 14: return 2, &g_14
	case 15: return 2, &g_15
	case 16: return 10, &g_16
	case 17: return 10, &g_17
	case 18: return 10, &g_18
	case 19: return 10, &g_19
	case 20: return 10, &g_20
	case 21: return 10, &g_21
	case 22: return 10, &g_22
	case 23: return 10, &g_23
	case 24: return 10, &g_24
	case 25: return 10, &g_25
	case 26: return 2, &g_26
	case 27: return 72, &g_27
	case 28: return 74, &g_28
	case 29: return 75, &g_29
	case 30: return 57, &g_30
	case 31: return 10, &g_31
	case 32: return 10, &g_32
	case 33: return 10, &g_33
	case 34: return 27, &g_34
	case 35: return 2, &g_35
	case 36: return 2, &g_36
	case 37: return 2, &g_37
	case 38: return 2, &g_38
	case 39: return 2, &g_39
	case 40: return 2, &g_40
	case 41: return 2, &g_41
	case 42: return 2, &g_42
	case 43: return 2, &g_43
	case 44: return 12, &g_44
	case 45: return 2, &g_45
	case 46: return 25, &g_46
	case 47: return 2, &g_47
	}
	return
}
