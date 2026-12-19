package loki

import "core:unicode"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// Glob matching for `like` / `ilike` (switch cases and expressions)
// ---------------------------------------------------------------------------
//
// Patterns and subjects are UTF-8; a "character" is a grapheme cluster
// (see text.odin), so ? matches 👍🏽 or é however they're encoded.
//
//   *        any run of characters (each * is a capture, in order)
//   ?        exactly one character
//   [abc]    one character from the set; ranges like [a-z]; [^...] or [!...] negates
//   \x       the character x literally (\*, \?, \[, \\)
//
// ilike compares case-insensitively for all of Unicode (unicode.to_lower).
//
// Stars match lazily (shortest first) with backtracking, so in
// "give * to *" the first capture stops at the first " to ".

MAX_CAPTURES :: 16

@(private)
fold :: #force_inline proc(r: rune) -> rune { return unicode.to_lower(r) }

// Counts the capturing stars in a pattern and checks that it is well formed.
glob_stars :: proc(p: string) -> (stars: int, ok: bool) {
	i := 0
	for i < len(p) {
		switch p[i] {
		case '\\':
			if i + 1 >= len(p) do return 0, false
			i += 2
		case '[':
			end := glob_class_end(p, i)
			if end < 0 do return 0, false
			i = end
		case '*':
			stars += 1
			i += 1
		case:
			i += 1
		}
	}
	return stars, true
}

// Index just past the closing ']' of the class starting at p[i] == '[', or -1.
@(private)
glob_class_end :: proc(p: string, i: int) -> int {
	j := i + 1
	if j < len(p) && (p[j] == '^' || p[j] == '!') do j += 1
	if j < len(p) && p[j] == ']' do j += 1 // a leading ] is literal
	for j < len(p) {
		if p[j] == '\\' {
			j += 2
			continue
		}
		if p[j] == ']' do return j + 1
		j += 1
	}
	return -1
}

// Is rune `r` in the class text between '[' and ']' (negation marker removed)?
@(private)
glob_class_has :: proc(class: string, r: rune, ci: bool) -> bool {
	k := 0
	next :: proc(class: string, k: ^int) -> rune {
		if class[k^] == '\\' && k^ + 1 < len(class) do k^ += 1
		c, w := utf8.decode_rune_in_string(class[k^:])
		k^ += w
		return c
	}
	for k < len(class) {
		lo := next(class, &k)
		hi := lo
		if k + 1 < len(class) && class[k] == '-' {
			k += 1
			hi = next(class, &k)
		}
		if r >= lo && r <= hi do return true
		if ci {
			fr := fold(r)
			if fr >= fold(lo) && fr <= fold(hi) do return true
		}
	}
	return false
}

// Matches the whole of `s` against `p`, a character at a time.
// Star spans are written into `caps` as [start, end) byte offsets into s,
// always on character boundaries, for as many stars as `caps` holds.
glob_match :: proc(p, s: string, caps: [][2]int, ci: bool) -> bool {
	return glob_rec(p, s, 0, 0, 0, caps, ci)
}

@(private)
glob_rec :: proc(p, s: string, pi_, si_, star: int, caps: [][2]int, ci: bool) -> bool {
	pi, si := pi_, si_
	for pi < len(p) {
		switch p[pi] {
		case '*':
			if pi + 1 == len(p) {
				if star < len(caps) do caps[star] = {si, len(s)}
				return true
			}
			k := si
			for {
				if star < len(caps) do caps[star] = {si, k}
				if glob_rec(p, s, pi + 1, k, star + 1, caps, ci) do return true
				if k >= len(s) do return false
				k = next_char_end(s, k) // grow by whole characters
			}
		case '?':
			if si >= len(s) do return false
			si = next_char_end(s, si) // one whole character, e.g. 👍🏽
			pi += 1
		case '[':
			if si >= len(s) do return false
			end := glob_class_end(p, pi)
			if end < 0 do return false
			body := p[pi + 1:end - 1]
			negate := len(body) > 0 && (body[0] == '^' || body[0] == '!')
			if negate do body = body[1:]
			// a class tests a character by its first (base) code point
			r, _ := utf8.decode_rune_in_string(s[si:])
			if glob_class_has(body, r, ci) == negate do return false
			pi = end
			si = next_char_end(s, si)
		case:
			if p[pi] == '\\' && pi + 1 < len(p) do pi += 1
			if si >= len(s) do return false
			// compare whole characters, so "e" doesn't match the start of "é" (e + accent)
			pend := next_char_end(p, pi)
			send := next_char_end(s, si)
			if !text_equal(p[pi:pend], s[si:send], ci) do return false
			pi = pend
			si = send
		}
	}
	return si == len(s)
}
