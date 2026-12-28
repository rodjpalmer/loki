// Glob matching for like / ilike is loki/match.odin; this is what it needs.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:unicode/utf8"

//---
next_char_end :: proc(s: string, at: int) -> int { return _loki_next_char_end(s, at) }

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

_loki_glob :: proc(pat, s: string, caps: []string, ci: bool) -> bool {
	spans: [16][2]int
	if !glob_match(pat, s, spans[:len(caps)], ci) do return false
	for &c, i in caps do c = s[spans[i][0]:spans[i][1]]
	return true
}
