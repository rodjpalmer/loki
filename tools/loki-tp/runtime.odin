// Self-contained Odin runtime helpers emitted into transpiled .odin files.
// Uses only Odin `core:` packages so generated .odin files compile standalone
// with `odin build out.odin -file -o:speed` and zero dependency on `loki/`.
package main

import "core:strings"

emit_runtime_prelude :: proc(sb: ^strings.Builder, tp: ^TP_Program) {
	strings.write_string(sb, "package main\n\n")
	strings.write_string(sb, "import \"core:fmt\"\n")
	strings.write_string(sb, "import \"core:math\"\n")
	if tp.used_rand {
		strings.write_string(sb, "import \"core:math/rand\"\n")
	}
	strings.write_string(sb, "import \"core:os\"\n")
	if tp.used_sort {
		strings.write_string(sb, "import \"core:slice\"\n")
	}
	strings.write_string(sb, "import \"core:strconv\"\n")
	strings.write_string(sb, "import \"core:strings\"\n")
	if tp.used_time {
		strings.write_string(sb, "import \"core:time\"\n")
	}
	strings.write_string(sb, "import \"core:unicode/utf8\"\n")
	strings.write_string(sb, "\n")

	strings.write_string(sb, RT_CORE)
	if tp.used_glob {
		strings.write_string(sb, RT_GLOB)
	}
	if tp.used_format {
		strings.write_string(sb, RT_FORMAT)
	}
	if tp.used_time {
		strings.write_string(sb, RT_TIME)
	}
	if tp.used_rand {
		strings.write_string(sb, RT_RAND)
	}
	if tp.used_io {
		strings.write_string(sb, RT_IO)
	}
	if tp.used_sys {
		strings.write_string(sb, RT_SYS)
	}
}

@(private="file")
RT_CORE :: `// --- Loki transpiled runtime helpers ---

_loki_panic :: proc(msg: string) -> ! {
	fmt.eprintln("runtime error:", msg)
	os.exit(1)
}

_loki_assert :: #force_inline proc(cond: bool, msg := "assertion failed") {
	if !cond do _loki_panic(msg)
}

// Exact Loki integer division & modulo (rounds towards zero; MIN_I64 / -1 wraps).
_loki_div_i :: #force_inline proc(a, b: i64) -> i64 {
	if b == 0 do _loki_panic("integer division by zero")
	if a == min(i64) && b == -1 do return min(i64)
	return a / b
}
_loki_mod_i :: #force_inline proc(a, b: i64) -> i64 {
	if b == 0 do _loki_panic("integer modulo by zero")
	if a == min(i64) && b == -1 do return 0
	return a % b
}
_loki_div_u :: #force_inline proc(a, b: u64) -> u64 {
	if b == 0 do _loki_panic("integer division by zero")
	return a / b
}
_loki_mod_u :: #force_inline proc(a, b: u64) -> u64 {
	if b == 0 do _loki_panic("integer modulo by zero")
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

// Generic result wrapper for Loki T!
Loki_Res :: struct($T: typeid) {
	val:    T,
	err:    rawptr, // ^Loki Error class instance when is_err
	is_err: bool,
}

// Dynamic interface / Any box
Loki_Any :: struct {
	tid: i32,
	ptr: rawptr,
}

_loki_box :: proc(tid: i32, v: $T) -> Loki_Any {
	p := new(T)
	p^ = v
	return Loki_Any{tid = tid, ptr = p}
}

// Loki slice view over shared dynamic storage
Loki_Slice :: struct($T: typeid) {
	buf: ^[dynamic]T,
	lo:  int,
	hi:  int,
}

_loki_slice_len :: #force_inline proc(s: Loki_Slice($T)) -> i64 {
	return i64(s.hi - s.lo)
}

_loki_slice_make :: proc($T: typeid, n: i64) -> Loki_Slice(T) {
	if n < 0 do _loki_panic("negative slice length")
	if n == 0 do return {}
	b := new([dynamic]T)
	resize(b, int(n))
	return Loki_Slice(T){buf = b, lo = 0, hi = int(n)}
}

_loki_slice_from :: proc(items: ..$T) -> Loki_Slice(T) {
	if len(items) == 0 do return {}
	b := new([dynamic]T)
	append(b, ..items)
	return Loki_Slice(T){buf = b, lo = 0, hi = len(items)}
}

_loki_slice_get :: #force_inline proc(s: Loki_Slice($T), idx: i64) -> T {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_panic("slice index out of range")
	return s.buf[s.lo + int(idx)]
}

_loki_slice_set :: #force_inline proc(s: Loki_Slice($T), idx: i64, v: T) {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_panic("slice index out of range")
	s.buf[s.lo + int(idx)] = v
}

_loki_slice_sub :: proc(s: Loki_Slice($T), lo, hi: i64) -> Loki_Slice(T) {
	n := i64(s.hi - s.lo)
	if lo < 0 || hi < lo || hi > n do _loki_panic("slice bounds out of range")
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

_loki_slice_pop :: proc(s: Loki_Slice($T)) -> (Loki_Slice(T), T) {
	if s.hi <= s.lo do _loki_panic("pop() from an empty slice")
	val := s.buf[s.hi - 1]
	return Loki_Slice(T){buf = s.buf, lo = s.lo, hi = s.hi - 1}, val
}

_loki_slice_remove :: proc(s: Loki_Slice($T), idx: i64) -> Loki_Slice(T) {
	n := s.hi - s.lo
	if idx < 0 || int(idx) >= n do _loki_panic("remove() index out of range")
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

// Insertion-ordered Loki map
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

_loki_map_set :: proc(m: ^Loki_Map($K, $V), k: K, v: V) {
	if m == nil do _loki_panic("null map")
	if idx, ok := m.index[k]; ok {
		m.entries[idx].val = v
		return
	}
	m.index[k] = len(m.entries)
	append(&m.entries, Loki_Map_Entry(K, V){key = k, val = v, alive = true})
	m.count += 1
}

_loki_map_get :: proc(m: ^Loki_Map($K, $V), k: K) -> (v: V) {
	if m == nil do return
	if idx, ok := m.index[k]; ok do return m.entries[idx].val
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
	m.entries[idx].alive = false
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
	b := new([dynamic]K)
	reserve(b, m.count)
	for e in m.entries do if e.alive do append(b, e.key)
	return Loki_Slice(K){buf = b, lo = 0, hi = len(b^)}
}

_loki_map_values :: proc(m: ^Loki_Map($K, $V)) -> Loki_Slice(V) {
	if m == nil || m.count == 0 do return {}
	b := new([dynamic]V)
	reserve(b, m.count)
	for e in m.entries do if e.alive do append(b, e.val)
	return Loki_Slice(V){buf = b, lo = 0, hi = len(b^)}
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
	for e in m.entries do if e.alive do _loki_map_set(out, e.key, e.val)
	return out
}

// Strings, UTF-8, graphemes, binary
_loki_str_index :: #force_inline proc(s: string, i: i64) -> i64 {
	if i < 0 || int(i) >= len(s) do _loki_panic("string index out of range")
	return i64(s[i])
}

_loki_bin_index :: #force_inline proc(b: []u8, i: i64) -> i64 {
	if i < 0 || int(i) >= len(b) do _loki_panic("binary index out of range")
	return i64(b[i])
}

_loki_bin_slice :: proc(b: []u8, lo, hi: i64) -> []u8 {
	if lo < 0 || hi < lo || int(hi) > len(b) do _loki_panic("binary slice bounds out of range")
	return b[lo:hi]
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

_loki_str_slice :: proc(s: string, lo, hi: i64) -> string {
	if lo < 0 || hi < lo || int(hi) > len(s) do _loki_panic("string slice bounds out of range")
	if !_loki_is_char_boundary(s, int(lo)) || !_loki_is_char_boundary(s, int(hi)) {
		_loki_panic("string slice cuts inside a character")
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
	b := new([dynamic]string)
	it := utf8.decode_grapheme_iterator_make(s)
	for {
		text, _, ok := utf8.decode_grapheme_iterate(&it)
		if !ok do break
		append(b, text)
	}
	return Loki_Slice(string){buf = b, lo = 0, hi = len(b^)}
}

_loki_char_at :: proc(s: string, idx: i64) -> string {
	if idx < 0 do return ""
	it := utf8.decode_grapheme_iterator_make(s)
	i: i64 = 0
	for {
		text, _, ok := utf8.decode_grapheme_iterate(&it)
		if !ok do return ""
		if i == idx do return text
		i += 1
	}
}

_loki_substr :: proc(s: string, first, count: i64) -> string {
	if count <= 0 do return ""
	spans := make([dynamic][2]int, context.temp_allocator)
	it := utf8.decode_grapheme_iterator_make(s)
	for {
		_, g, ok := utf8.decode_grapheme_iterate(&it)
		if !ok do break
		append(&spans, [2]int{g.byte_index, g.byte_index + len(g.text)})
	}
	n := len(spans)
	a := clamp(int(first), 0, n)
	b := clamp(int(first) + int(count), a, n)
	if a == b do return ""
	return s[spans[a][0]:spans[b - 1][1]]
}

_loki_truncate :: proc(s: string, max_chars: i64, suffix := "...") -> string {
	if _loki_char_count(s) <= max_chars do return s
	keep := max(max_chars - _loki_char_count(suffix), 0)
	return strings.concatenate({_loki_substr(s, 0, keep), suffix})
}

_loki_reverse :: proc(s: string) -> string {
	cs := _loki_chars(s)
	if cs.buf == nil do return ""
	sb := strings.builder_make()
	for i := len(cs.buf^) - 1; i >= 0; i -= 1 {
		strings.write_string(&sb, cs.buf[i])
	}
	return strings.to_string(sb)
}

_loki_runes :: proc(s: string) -> Loki_Slice(i64) {
	b := new([dynamic]i64)
	for r in s do append(b, i64(r))
	return Loki_Slice(i64){buf = b, lo = 0, hi = len(b^)}
}

_loki_runes_to_string :: proc(rs: Loki_Slice(i64)) -> string {
	if rs.buf == nil || rs.hi <= rs.lo do return ""
	sb := strings.builder_make()
	for r in rs.buf[rs.lo:rs.hi] do strings.write_rune(&sb, rune(r))
	return strings.to_string(sb)
}

_loki_rune_at :: proc(s: string, byte_index: i64) -> i64 {
	if byte_index < 0 || int(byte_index) >= len(s) do _loki_panic("rune_at index out of range")
	r, _ := utf8.decode_rune_in_string(s[byte_index:])
	return i64(r)
}

_loki_to_str :: proc(v: any) -> string {
	switch x in v {
	case string: return x
	case []u8:
		if !utf8.valid_string(string(x)) do _loki_panic("binary is not valid UTF-8")
		return string(x)
	case f64:
		if math.is_nan(x) do return "NaN"
		if math.is_inf(x, 1) do return "Inf"
		if math.is_inf(x, -1) do return "-Inf"
		if math.trunc(x) == x && abs(x) < 1e15 do return fmt.aprintf("%.1f", x)
		return fmt.aprintf("%v", x)
	case bool:   return "true" if x else "false"
	case i64:    return fmt.aprintf("%d", x)
	case u64:    return fmt.aprintf("%d", x)
	case:        return fmt.aprintf("%v", v)
	}
}

_loki_print :: proc(args: ..any) {
	for a, i in args {
		if i > 0 do fmt.print(" ")
		fmt.print(_loki_to_str(a))
	}
	fmt.println()
}

`

@(private="file")
RT_GLOB :: `// Glob matcher for Loki like / ilike
_loki_glob_match :: proc(pat, s: string, caps: []string, ci: bool) -> bool {
	p := strings.to_lower(pat, context.temp_allocator) if ci else pat
	t := strings.to_lower(s, context.temp_allocator) if ci else s
	rec :: proc(p, t, orig: string, pi, ti: int, caps: []string, cap_i: int) -> bool {
		if pi == len(p) do return ti == len(t)
		c := p[pi]
		if c == '*' {
			for k := ti; k <= len(t); k += 1 {
				if cap_i < len(caps) do caps[cap_i] = orig[ti:k]
				if rec(p, t, orig, pi + 1, k, caps, cap_i + 1) do return true
			}
			return false
		}
		if ti >= len(t) do return false
		if c == '?' {
			end := _loki_next_char_end(t, ti)
			if cap_i < len(caps) do caps[cap_i] = orig[ti:end]
			return rec(p, t, orig, pi + 1, end, caps, cap_i + 1)
		}
		if c == t[ti] do return rec(p, t, orig, pi + 1, ti + 1, caps, cap_i)
		return false
	}
	return rec(p, t, s, 0, 0, caps, 0)
}

`

@(private="file")
RT_FORMAT :: `// String formatter for Loki format(tmpl, ...)
_loki_format :: proc(tmpl: string, args: ..any) -> string {
	sb := strings.builder_make()
	ai := 0
	for i := 0; i < len(tmpl); {
		if tmpl[i] == '{' {
			if i + 1 < len(tmpl) && tmpl[i + 1] == '{' {
				strings.write_byte(&sb, '{'); i += 2; continue
			}
			end := strings.index_byte(tmpl[i:], '}')
			if end >= 0 {
				spec := tmpl[i + 1 : i + end]
				if ai < len(args) {
					if strings.has_prefix(spec, ":") {
						fmt.sbprintf(&sb, fmt.tprintf("%%%s", spec[1:]), args[ai])
					} else {
						strings.write_string(&sb, _loki_to_str(args[ai]))
					}
					ai += 1
				}
				i += end + 1
				continue
			}
		} else if tmpl[i] == '}' && i + 1 < len(tmpl) && tmpl[i + 1] == '}' {
			strings.write_byte(&sb, '}'); i += 2; continue
		} else if tmpl[i] == '%' && i + 1 < len(tmpl) {
			if tmpl[i + 1] == '%' {
				strings.write_byte(&sb, '%'); i += 2; continue
			}
			j := i + 1
			for j < len(tmpl) && (tmpl[j] == '-' || tmpl[j] == '+' || tmpl[j] == ' ' || tmpl[j] == '0' || tmpl[j] == '.' || (tmpl[j] >= '0' && tmpl[j] <= '9')) do j += 1
			if j < len(tmpl) {
				if ai < len(args) {
					if tmpl[j] == 's' && j == i + 1 {
						strings.write_string(&sb, _loki_to_str(args[ai]))
					} else {
						fmt.sbprintf(&sb, tmpl[i : j + 1], args[ai])
					}
					ai += 1
				}
				i = j + 1
				continue
			}
		}
		strings.write_byte(&sb, tmpl[i])
		i += 1
	}
	return strings.to_string(sb)
}

`

@(private="file")
RT_TIME :: `_loki_start_tick: time.Tick
_loki_time_inited: bool

_loki_time :: proc() -> f64 {
	if !_loki_time_inited {
		_loki_start_tick = time.tick_now()
		_loki_time_inited = true
	}
	return time.duration_seconds(time.tick_since(_loki_start_tick))
}

_loki_sleep :: proc(ms: i64) {
	if ms > 0 do time.sleep(time.Duration(ms) * time.Millisecond)
}

`

@(private="file")
RT_RAND :: `_loki_rand :: proc() -> f64 { return rand.float64() }
_loki_rand_int :: proc(lo, hi: i64) -> i64 {
	if hi < lo do _loki_panic("rand_int: hi < lo")
	return lo + rand.int63_max(hi - lo + 1)
}
_loki_rand_seed :: proc(seed: i64) { rand.reset(u64(seed)) }

`

@(private="file")
RT_IO :: `_loki_io_join :: proc(parts: Loki_Slice([]u8)) -> []u8 {
	if parts.buf == nil || parts.hi <= parts.lo do return nil
	total := 0
	for p in parts.buf[parts.lo:parts.hi] do total += len(p)
	out := make([]u8, total)
	off := 0
	for p in parts.buf[parts.lo:parts.hi] {
		copy(out[off:], p)
		off += len(p)
	}
	return out
}

_loki_io_find_byte :: proc(b: []u8, target: i64, start: i64) -> i64 {
	if start < 0 || int(start) >= len(b) do return -1
	for i := int(start); i < len(b); i += 1 {
		if i64(b[i]) == target do return i64(i)
	}
	return -1
}

`

@(private="file")
RT_SYS :: `_loki_sys_args :: proc() -> Loki_Slice(string) {
	b := new([dynamic]string)
	for a in os.args[1:] do append(b, a)
	return Loki_Slice(string){buf = b, lo = 0, hi = len(b^)}
}

_loki_sys_env :: proc(k: string) -> string {
	v, _ := os.lookup_env(k, context.allocator)
	return v
}

_loki_sys_has_env :: proc(k: string) -> bool {
	_, ok := os.lookup_env(k, context.temp_allocator)
	return ok
}

_loki_sys_set_env :: proc(k, v: string) {
	os.set_env(k, v)
}

_loki_sys_cwd :: proc() -> string {
	d, _ := os.get_working_directory(context.allocator)
	return d
}

`
