package loki

import "core:strings"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// Characters
// ---------------------------------------------------------------------------
//
// A "character" in Loki is what a reader sees as one character: an extended
// grapheme cluster (Unicode UAX #29), as decoded by Odin's
// utf8.decode_grapheme_iterate. That keeps these in one piece:
//
//   é written as e + U+0301      2 runes, 1 character
//   👍🏽 thumb + skin tone          2 runes, 1 character
//   👨‍👩‍👧 joined with ZWJ            5 runes, 1 character
//   🇯🇵 two regional indicators    2 runes, 1 character
//   Hindi क्षि, Korean 한          several runes, 1 character
//
// Byte offsets that fall between characters are "character boundaries";
// slicing a string anywhere else is a runtime error, so a string can never
// be cut in the middle of a character.

// Byte offset just past the character that starts at s[at:].
next_char_end :: proc(s: string, at: int) -> int {
	if at >= len(s) do return len(s)
	it := utf8.decode_grapheme_iterator_make(s[at:])
	text, _, ok := utf8.decode_grapheme_iterate(&it)
	if !ok || len(text) == 0 {
		_, w := utf8.decode_rune_in_string(s[at:])
		return at + max(w, 1)
	}
	return at + len(text)
}

is_char_boundary :: proc(s: string, offset: int) -> bool {
	if offset == 0 || offset == len(s) do return true
	if offset < 0 || offset > len(s) do return false
	if s[offset] & 0xC0 == 0x80 do return false
	// Only the text near by counts: from the last place before it that is a boundary for sure
	p := offset
	for p > 0 && !surely_boundary(s, p) do p -= 1
	for p < offset do p = next_char_end(s, p)
	return p == offset
}

// Between two letters of the common alphabets, before and after control characters. A false
// says nothing. 0 < p < len(s).
@(private="file")
surely_boundary :: proc(s: string, p: int) -> bool {
	b, c := s[p - 1], s[p]
	if c & 0xC0 == 0x80 do return false
	if b < 0x7F && c < 0x7F do return !(b == '\r' && c == '\n')
	if c < 0x20 || b < 0x20 && !(b == '\n' && p > 1 && s[p - 2] == '\r') do return true // the decoder joins marks to \r\n
	before, _ := utf8.decode_last_rune_in_string(s[:p])
	after, _ := utf8.decode_rune_in_string(s[p:])
	return stands_alone(before) && stands_alone(after)
}

// Doesn't join with another of these: no marks, emoji, joiners or parts of syllables.
@(private="file")
stands_alone :: proc(r: rune) -> bool {
	switch r {
	case 0 ..= 0x7E, 0xC0 ..= 0x2FF: return true  // Latin, and after a control character
	case 0x370 ..= 0x482, 0x48A ..= 0x52F: return true  // Greek, Cyrillic
	case 0x2010 ..= 0x2027: return true  // dashes, quotes
	case 0x3001 ..= 0x3002, 0x3041 ..= 0x3096, 0x30A1 ..= 0x30FA, 0x3400 ..= 0x4DBF, 0x4E00 ..= 0x9FFF: return true  // Japanese, Chinese
	case 0xAC00 ..= 0xD7A3: return true  // Korean syllables
	}
	return false
}

// [start, end) byte ranges of each character.
char_spans :: proc(s: string, allocator := context.temp_allocator) -> [dynamic][2]int {
	spans := make([dynamic][2]int, allocator)
	it := utf8.decode_grapheme_iterator_make(s)
	for {
		_, g, ok := utf8.decode_grapheme_iterate(&it)
		if !ok do break
		append(&spans, [2]int{g.byte_index, g.byte_index + len(g.text)})
	}
	return spans
}

char_count :: proc(s: string) -> int {
	n, _, _ := utf8.grapheme_count(s)
	return n
}

// Width in monospace cells (wide East Asian characters and emoji take 2).
text_width :: proc(s: string) -> int {
	_, _, w := utf8.grapheme_count(s)
	return w
}

// A view of characters [first, first + count) of v (clamped), sharing its memory.
// Owned result.
@(private)
char_view :: proc(v: Value, first, count: int) -> Value {
	s := str_view(v)
	spans := char_spans(s)
	n := len(spans)
	a := clamp(first, 0, n)
	b := clamp(first + max(count, 0), a, n)
	out := v
	if a == b {
		out.obj = nil
		out.off = 0
		out.len = 0
		return out
	}
	out.off = v.off + i32(spans[a][0])
	out.len = i32(spans[b - 1][1] - spans[a][0])
	retain(out)
	return out
}

// Compares two short strings rune by rune, folding case when ci is set.
@(private)
text_equal :: proc(a, b: string, ci: bool) -> bool {
	if a == b do return true
	if !ci do return false
	ia, ib := 0, 0
	for ia < len(a) && ib < len(b) {
		ra, wa := utf8.decode_rune_in_string(a[ia:])
		rb, wb := utf8.decode_rune_in_string(b[ib:])
		if ra != rb && fold(ra) != fold(rb) do return false
		ia += wa
		ib += wb
	}
	return ia == len(a) && ib == len(b)
}

// ---------------------------------------------------------------------------
// Natives (part of the standard prelude)
// ---------------------------------------------------------------------------

TEXT_PRELUDE :: `
extern int char_count(string s);                       // characters (what a reader sees)
extern string[] chars(string s);
extern string char_at(string s, int n);                 // the nth character
extern string substr(string s, int first, int count);   // in characters, clamped
extern string truncate(string s, int n);                // the first n characters
extern string reverse(string s);                        // by character: emoji stay intact
extern int text_width(string s);                        // monospace cells
extern bool is_char_boundary(string s, int byte_offset);
`

@(private)
register_text :: proc(vm: ^VM) {
	vm_bind(vm, "char_count", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(char_count(str_view(a[0]))))
	})
	vm_bind(vm, "text_width", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(text_width(str_view(a[0]))))
	})
	vm_bind(vm, "is_char_boundary", proc(vm: ^VM, a: []Value) -> Value {
		return val_bool(is_char_boundary(str_view(a[0]), int(a[1].i)))
	})
	vm_bind(vm, "chars", proc(vm: ^VM, a: []Value) -> Value {
		st := vm.prog.slice_types[vm.prog.t_string] // string[] exists: the prelude uses it
		out := new_array(st.elem, 0)
		arr := (^Array_Obj)(out.obj)
		for sp in char_spans(str_view(a[0])) {
			cv := a[0]
			cv.off = a[0].off + i32(sp[0])
			cv.len = i32(sp[1] - sp[0])
			retain(cv) // a view: no copying
			append(&arr.items, cv)
		}
		out.len = i32(len(arr.items))
		return out
	})
	vm_bind(vm, "char_at", proc(vm: ^VM, a: []Value) -> Value {
		n := int(a[1].i)
		spans := char_spans(str_view(a[0]))
		if n < 0 || n >= len(spans) {
			vm_raise(vm, "char_at(%d) out of range (%d characters)", n, len(spans))
			return {}
		}
		return char_view(a[0], n, 1)
	})
	vm_bind(vm, "substr", proc(vm: ^VM, a: []Value) -> Value {
		return char_view(a[0], int(a[1].i), int(a[2].i))
	})
	vm_bind(vm, "truncate", proc(vm: ^VM, a: []Value) -> Value {
		return char_view(a[0], 0, int(a[1].i))
	})
	vm_bind(vm, "reverse", proc(vm: ^VM, a: []Value) -> Value {
		s := str_view(a[0])
		spans := char_spans(s)
		b := strings.builder_make(context.temp_allocator)
		for i := len(spans) - 1; i >= 0; i -= 1 do strings.write_string(&b, s[spans[i][0]:spans[i][1]])
		return make_string(strings.to_string(b))
	})
}
