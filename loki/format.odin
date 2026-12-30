package loki

import "core:fmt"
import "core:slice"
import "core:strings"

// ---------------------------------------------------------------------------
// loki -format: one layout for all scripts
// ---------------------------------------------------------------------------
//
// It only changes the space between tokens, and which line a { or an else is on; what stands
// on a line of its own stays there. Where the space is a matter of taste (a[i+1:], x ? a : b)
// it is left as it is, but never more than one, unless it lines something up with the line above
// or below. Before a result is given out, the compiler's lexer reads both versions:
// they must be the same tokens and the same comments, or the file is left alone.

@(private="file") INDENT :: 4

@(private="file")
LAYOUT_RULES :: Token_Rules{
	line_comments  = {"//"},
	block_comments = {"/*", "*/"},
	quotes         = "\"'",
	raw_quotes     = "`",
	comments       = true,
	keywords       = {
		"class", "struct", "interface", "null", "extern", "if", "else", "catch", "while", "for", "return", "break",
		"continue", "true", "false", "auto", "this", "is", "make", "enum", "map", "fn", "typedef", "spawn", "import",
		"try", "const", "defer", "yield", "switch", "case", "default",
	},
	symbols        = {
		"==", "!=", "<=", ">=", "<<", ">>", "&&", "||", "+=", "-=", "*=", "/=", "%=", "++", "--", "->", "=>", "|>",
		"..", "?.", "??", "(", ")", "{", "}", "[", "]", ",", ";", ":", ".", "?", "@", "+", "-", "*", "/", "%", "&",
		"|", "^", "~", "!", "=", "<", ">",
	},
}

// Words that only mean something in some places, as in a query: what follows them isn't an argument
@(private="file")
SOFT_WORDS := []string{
	"in", "where", "from", "select", "join", "left", "on", "group", "by", "order", "having", "take", "skip", "limit",
	"as", "and", "or", "not", "with", "derive", "filter", "sort", "aggregate", "like", "ilike", "asc", "desc", "union",
}

@(private="file") Role :: enum u8 {Plain, Binary, Prefix, Postfix, Open_Angle, Close_Angle, Label_Colon}

@(private="file")
Piece :: struct {
	using token: Plain_Token,
	role:    Role,
	match:   int,  // of a bracket: the other one
	block:   bool, // a { with statements in it
	first:   bool, // on its line
	blank:   bool, // an empty line goes before it
	gap:     int,  // columns of space before it on its line, as it is
	col:     int,  // where it starts, in columns of space and characters
	lined:   bool, // the gap lines it up with a neighbour
	space:   int,  // what goes before it now
}

// Gives the text back in the standard layout. An error names a line and says why it can't.
format_source :: proc(source: string, allocator := context.allocator) -> (out: string, err: string) {
	context.allocator = context.temp_allocator
	crlf := strings.contains(source, "\r\n")
	text, _ := strings.replace_all(source, "\r\n", "\n")
	head := "" // a byte order mark and a #! line
	if strings.has_prefix(text, "\uFEFF") do head = text[:3]
	if strings.has_prefix(text[len(head):], "#!") {
		end := strings.index_byte(text, '\n')
		head = text if end < 0 else text[:end + 1]
	}
	body := text[len(head):]

	// Lining things up can depend on what the last round moved
	now := body
	for _ in 0 ..< 4 {
		next, lerr := layout(now)
		if lerr != "" do return "", strings.clone(lerr, allocator)
		same := next == now
		now = next
		if same do break
	}
	if what := differs(body, now); what != "" do return "", fmt.aprintf("%s (left as it is; please report this)", what, allocator = allocator)

	now = strings.concatenate({head, now})
	if crlf do now, _ = strings.replace_all(now, "\n", "\r\n")
	return strings.clone(now, allocator), ""
}

@(private="file")
layout :: proc(src: string) -> (out: string, err: string) {
	plain, serr := scan_tokens(src, LAYOUT_RULES)
	if serr != "" do return "", serr
	toks := make([]Piece, len(plain) - 1) // without the end
	for &t, i in toks do t.token = plain[i]
	if len(toks) == 0 do return "", ""
	measure(src, toks)
	if err = match_brackets(toks); err != "" do return "", err
	find_roles(toks)
	join_lines(toks)
	find_lined(toks)
	for &t, i in toks do if !t.first do t.space = space_before(toks, i)
	return write_lines(toks), ""
}

@(private="file")
measure :: proc(src: string, toks: []Piece) {
	line_at, col, at := 0, 0, 0
	for &t, i in toks {
		t.first = i == 0
		newlines := 0
		gap := 0
		for ; at < t.start; at += 1 {
			switch src[at] {
			case '\n':
				newlines += 1
				col, gap = 0, 0
			case '\t':
				step := INDENT - col % INDENT
				col += step
				gap += step
			case ' ':
				col += 1
				gap += 1
			}
		}
		if newlines > 0 do t.first = true
		t.blank = newlines > 1 && i > 0
		t.col, t.gap = col, gap
		for r in t.text do col = 0 if r == '\n' else col + 1
		at = t.end
		line_at += newlines
	}
}

@(private="file")
is_sign :: proc(t: ^Piece, text: string) -> bool { return t.kind == .Symbol && t.text == text }
@(private="file")
is_key :: proc(t: ^Piece, text: string) -> bool { return t.kind == .Keyword && t.text == text }

@(private="file")
match_brackets :: proc(toks: []Piece) -> (err: string) {
	open: [dynamic]int
	for &t, i in toks {
		if t.kind != .Symbol do continue
		switch t.text {
		case "(", "[", "{":
			append(&open, i)
			if p := before(toks, i); t.text == "{" && p != nil do t.block = is_sign(p, ")") || is_key(p, "else")
		case ")", "]", "}":
			if len(open) == 0 do return fmt.aprintf("%d:%d: '%s' closes nothing", t.line, t.column, t.text)
			from := pop(&open)
			o := &toks[from]
			want := ")" if o.text == "(" else "]" if o.text == "[" else "}"
			if t.text != want do return fmt.aprintf("%d:%d: '%s' where the '%s' of line %d ends", t.line, t.column, t.text, o.text, o.line)
			t.match, o.match = from, i
		case ";":
			// A for (;;) isn't in braces
			if len(open) > 0 && toks[open[len(open) - 1]].text == "{" do toks[open[len(open) - 1]].block = true
		}
	}
	if len(open) > 0 {
		o := &toks[open[len(open) - 1]]
		return fmt.aprintf("%d:%d: this '%s' is never closed", o.line, o.column, o.text)
	}
	return ""
}

@(private="file")
before :: proc(toks: []Piece, i: int) -> ^Piece { // the last token that isn't a comment
	for k := i - 1; k >= 0; k -= 1 do if toks[k].kind != .Comment do return &toks[k]
	return nil
}

@(private="file")
is_soft :: proc(t: ^Piece) -> bool { return t.kind == .Word && slice.contains(SOFT_WORDS, t.text) }

// Whether a value or a type can end with it, so that a - behind it takes something away
@(private="file")
ends_value :: proc(t: ^Piece) -> bool {
	if t == nil do return false
	#partial switch t.kind {
	case .Word: return !is_soft(t)
	case .Int, .Float, .Text: return true
	case .Keyword:
		switch t.text {
		case "this", "true", "false", "null", "auto": return true
		}
	case .Symbol:
		switch t.text {
		case ")", "]", "}": return true
		}
		return t.role == .Postfix || t.role == .Close_Angle
	}
	return false
}

// The > of List<int>, or -1 if this < compares
@(private="file")
angle_end :: proc(toks: []Piece, i: int) -> int {
	if i == 0 || i + 1 >= len(toks) || toks[i].gap > 0 || toks[i + 1].gap > 0 || toks[i + 1].first do return -1
	if p := toks[i - 1]; p.kind != .Word do return -1
	depth := 1
	for k := i + 1; k < len(toks) && k < i + 60; k += 1 {
		t := &toks[k]
		#partial switch t.kind {
		case .Word, .Comment:
		case .Keyword:
			if t.text != "fn" && t.text != "map" do return -1
		case .Symbol:
			switch t.text {
			case "<": depth += 1
			case ">": depth -= 1
			case ">>": depth -= 2
			case ",", ".", "[", "]", "?", "!", "(", ")", ":":
			case: return -1
			}
			if depth < 0 do return -1
			if depth == 0 do return k
		case: return -1
		}
	}
	return -1
}

@(private="file")
find_roles :: proc(toks: []Piece) {
	for &t, i in toks {
		if t.kind != .Symbol || t.role != .Plain do continue
		p := before(toks, i)
		value := ends_value(p)
		// left - 1 takes away from a variable, and in `where -x < 3` it doesn't
		if p != nil && is_soft(p) do value = t.gap == 0 || i + 1 < len(toks) && toks[i + 1].gap > 0
		switch t.text {
		case "=", "==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=", "%=", "=>", "|>", "??":
			t.role = .Binary
		case "+", "-":
			t.role = .Binary if value else .Prefix
		case "*", "/", "%", "&", "|", "^", "<<":
			if value do t.role = .Binary
		case "~":
			t.role = .Prefix
		case "!":
			t.role = .Postfix if (value || p != nil && is_key(p, "switch")) && t.gap == 0 && !t.first else .Prefix
		case "++", "--":
			t.role = .Postfix if value && t.gap == 0 && !t.first else .Prefix
		case "<":
			if end := angle_end(toks, i); end >= 0 {
				t.role = .Open_Angle
				toks[end].role = .Close_Angle
				for k in i + 1 ..< end { // those inside
					if is_sign(&toks[k], "<") do toks[k].role = .Open_Angle
					if is_sign(&toks[k], ">") do toks[k].role = .Close_Angle
				}
			} else if value {
				t.role = .Binary
			}
		case ">", ">>":
			if value do t.role = .Binary
		}
	}
	// The colon of a case
	for &t, i in toks {
		if !is_key(&t, "case") && !is_key(&t, "default") do continue
		asks := 0
		for k := i + 1; k < len(toks); k += 1 {
			c := &toks[k]
			if c.kind != .Symbol do continue
			switch c.text {
			case "(", "[", "{": k = c.match
			case "?": if c.role == .Plain do asks += 1
			case ":":
				if asks == 0 {
					c.role = .Label_Colon
					k = len(toks)
				}
				asks -= 1
			case ")", "]", "}", ";", "=>": k = len(toks)
			}
		}
	}
}

// Puts a { that has a line of its own behind what it belongs to, and else and catch behind their }
@(private="file")
join_lines :: proc(toks: []Piece) {
	for &t, i in toks {
		if !t.first || i == 0 do continue
		p := &toks[i - 1]
		joins := false
		if is_sign(&t, "{") {
			joins = p.kind == .Word && !is_soft(p) || is_sign(p, ")") || p.role == .Close_Angle || p.role == .Postfix || is_sign(p, "=>") ||
			        is_key(p, "else") || is_key(p, "try") || is_key(p, "defer")
		} else if is_key(&t, "else") || is_key(&t, "catch") {
			joins = is_sign(p, "}") && p.first && toks[p.match].block
		}
		if joins {
			t.first, t.blank = false, false
			t.gap = 1
		}
	}
}

// A wide gap is kept if it lines a token up: one near it, above or below, starts or ends in the
// same column. So is the space in f( 45, 7), if a number in the same place ends there too.
@(private="file")
find_lined :: proc(toks: []Piece) {
	lines: [dynamic][2]int // the first token of each line, and behind its last
	for t, i in toks {
		if t.first do append(&lines, [2]int{i, i})
		lines[len(lines) - 1][1] = i + 1
	}
	NEAR :: 8 // lines
	width :: proc(t: ^Piece) -> int { return strings.rune_count(t.text) }
	for line, l in lines {
		for i in line[0] + 1 ..< line[1] {
			t := &toks[i]
			if t.gap == 0 || t.kind == .Comment do continue
			p := &toks[i - 1]
			opened := (t.kind == .Int || t.kind == .Float || t.role == .Prefix) && (is_sign(p, "(") || is_sign(p, "["))
			if t.gap == 1 && !opened do continue
			end := t.col + width(t)
			if t.role == .Prefix && i + 1 < line[1] do end = toks[i + 1].col + width(&toks[i + 1])
			near: for step in ([2]int{-1, 1}) {
				if step < 0 && toks[line[0]].blank do continue // the first of its paragraph
				for l2 := l + step; l2 >= 0 && l2 < len(lines) && abs(l2 - l) <= NEAR; l2 += step {
					other := lines[l2]
					if step > 0 && toks[other[0]].blank do break // another paragraph
					for k in other[0] + 1 ..< other[1] {
						o := &toks[k]
						if o.kind == .Comment do continue
						if opened {
							n := &toks[k + 1] if o.role == .Prefix && k + 1 < other[1] else o // the number behind a -
							if toks[k - 1].col == p.col && toks[k - 1].text == p.text && n.col + width(n) == end do t.lined = true
						} else if o.gap > 0 && (o.col == t.col || o.col + width(o) == t.col + width(t)) {
							t.lined = true
						}
						if t.lined do break near
					}
					if step < 0 && toks[other[0]].blank do break
				}
			}
		}
	}
}

@(private="file")
space_before :: proc(toks: []Piece, i: int) -> int {
	t, p := &toks[i], &toks[i - 1]
	if t.kind == .Comment do return max(t.gap, 1)
	if t.lined do return t.gap
	taste := min(t.gap, 1)
	if p.kind == .Comment do return 1

	is_word :: proc(t: ^Piece) -> bool {
		#partial switch t.kind {
		case .Word, .Keyword, .Int, .Float, .Text: return true
		}
		return false
	}

	if t.kind == .Symbol {
		switch t.text {
		case ";":
			return 1 if p.role == .Label_Colon else 0
		case ",", ")", "]", "?.":
			return 0
		case "}":
			if is_sign(p, "{") do return 0
			return 1 if toks[t.match].block else taste
		}
		if t.role == .Label_Colon || t.role == .Postfix || t.role == .Open_Angle || t.role == .Close_Angle do return 0
	}
	if p.kind == .Symbol {
		switch p.text {
		case "(", "[", ".", "?.", "@": return 0
		case ",", ";": return clamp(t.gap, 1, 3) // two or three set groups apart
		case "]": // map[string]int
			if p.match > 0 && is_key(&toks[p.match - 1], "map") && t.kind != .Symbol do return 0
		case "{": return 1 if p.block else taste
		}
		#partial switch p.role {
		case .Prefix:
			// - -x must not become --x
			return taste if t.kind == .Symbol && (t.text == "-" || t.text == "+" || t.text == "--" || t.text == "++") else 0
		case .Open_Angle: return 0
		case .Binary, .Label_Colon: return 1
		}
	}
	if t.role == .Binary do return 1

	if is_sign(p, "!") && i > 1 && is_key(&toks[i - 2], "switch") do return 1
	control := false // a word that a ( or a [ doesn't belong to
	if p.kind == .Keyword {
		switch p.text {
		case "if", "while", "for", "switch", "return", "else", "case", "try", "defer", "yield", "catch", "is", "const": control = true
		}
	}
	if t.kind == .Symbol {
		switch t.text {
		case "{":
			if is_sign(p, ")") || p.kind == .Keyword || t.block || opens_type(toks, i) do return 1
			return taste
		case ".":
			return 0 if ends_value(p) && p.role != .Postfix else 1 if control else taste
		case "(":
			return 1 if control else 0 if p.kind == .Word && !is_soft(p) else taste
		case "[":
			return 1 if control else 0 if ends_value(p) && !is_sign(p, "}") || is_key(p, "map") else taste
		}
		if t.role == .Prefix && p.kind == .Keyword do return 1
		return taste
	}
	if is_word(t) && (is_word(p) || ends_value(p)) do return 1
	return taste
}

// class Name : Other {, enum Name {
@(private="file")
opens_type :: proc(toks: []Piece, i: int) -> bool {
	for k := i - 1; k >= 0; k -= 1 {
		t := &toks[k]
		if t.kind == .Keyword {
			switch t.text {
			case "class", "struct", "interface", "enum": return true
			}
			return false
		}
		if t.kind != .Word && !(t.kind == .Symbol && (t.text == "," || t.text == ":" || t.text == "." || t.text == "<" || t.text == ">")) do return false
	}
	return false
}

@(private="file")
Level :: struct {
	open:       int,  // the bracket, or -1 for the file
	hangs:      bool, // nothing but a comment is behind it on its line
	base, was:  int,  // the indent of its line: now, and as it was
	stmt, sorg: int,  // the same of the line where the statement or element in it began
	cases:      bool, // the { of a switch with cases
	case_was:   int,
	case_now:   int,
	case_body:  int,  // the column of what is behind the colon on its line, or -1
	in_case:    bool, // behind the colon of one
}

@(private="file")
write_lines :: proc(toks: []Piece) -> string {
	b := strings.builder_make()
	levels: [dynamic]Level
	append(&levels, Level{open = -1, hangs = true, base = -INDENT, was = -INDENT})

	comments: [dynamic][3]int // of lines in a row with one behind the code: token, column it had, columns of code
	starts: [dynamic]string   // the lines, without that comment
	line := strings.builder_make()

	for i := 0; i < len(toks); {
		end := i + 1
		for end < len(toks) && !toks[end].first do end += 1
		t := &toks[i]
		org := t.col
		top := &levels[len(levels) - 1]
		indent := 0
		p := before(toks, i)
		next := i // the first that isn't a comment
		for next < len(toks) && toks[next].kind == .Comment do next += 1
		whole_comment := next >= end

		relative :: proc(now, was, org: int) -> int { return now + max(org - was, INDENT) }
		closes := t.kind == .Symbol && (t.text == ")" || t.text == "]" || t.text == "}")
		// Does something new begin here, or does the line before go on?
		new := p == nil || top.open >= 0 && p == &toks[top.open] || is_sign(p, ";") || p.role == .Label_Colon
		if !new && is_sign(p, "}") {
			new = !(t.role == .Binary || t.kind == .Symbol && (t.text == "." || t.text == "?." || t.text == "," || t.text == ";" || t.text == "?" || t.text == ":"))
			if t.kind == .Word && t.text == "with" do new = false
		}
		if !new && is_sign(p, ",") do new = top.open >= 0 && !toks[top.open].block

		switch {
		case closes && top.hangs || closes && t.text == "}":
			indent = top.base
		case closes:
			indent = top.base + max(org - top.was, 0)
		case new && top.hangs:
			indent = top.base + INDENT
			if top.cases {
				label := next < len(toks) && (is_key(&toks[next], "case") || is_key(&toks[next], "default"))
				// A comment before a case is about that one, unless it stands further in
				if label && whole_comment && top.in_case && org > top.case_was do label = false
				if !label && top.in_case {
					// case 1: a();  and b(); right below a();
					indent = top.case_now + org - top.case_was if org == top.case_body else indent + INDENT
				}
				if label && !whole_comment {
					top.case_was, top.case_now, top.in_case = org, indent, true
					top.case_body = -1
					for k in i ..< end - 1 do if toks[k].role == .Label_Colon {
						top.case_body = toks[k + 1].col
						break
					}
				}
			}
			top.stmt, top.sorg = indent, org
		case new && top.open >= 0 && toks[top.open].block:
			// { a();  and more on the next line
			indent = relative(top.base, top.was, org)
			top.stmt, top.sorg = indent, org
		case new:
			indent = relative(top.base, top.was, org)
			top.stmt, top.sorg = indent, org
		case top.hangs && top.open >= 0 && toks[top.open].text != "{" && org == top.sorg:
			indent = top.stmt // a long sum in brackets of its own
		case:
			indent = relative(top.stmt, top.sorg, org)
		}

		// The line
		strings.builder_reset(&line)
		tail := -1
		// Where the brackets of this line belong: behind the ) of parameters on several lines, to the first
		base, was := indent, org
		for k in i ..< end {
			c := &toks[k]
			if k == i {
				for _ in 0 ..< indent do strings.write_byte(&line, ' ')
				if c.kind == .Comment && strings.contains(c.text, "\n") {
					write_moved(&line, c.text, indent - org)
					continue
				}
			} else if k == end - 1 && c.kind == .Comment && !strings.contains(c.text, "\n") {
				tail = k
				break
			} else {
				for _ in 0 ..< c.space do strings.write_byte(&line, ' ')
			}
			strings.write_string(&line, strings.trim_right_space(c.text) if c.kind == .Comment else c.text)

			if c.kind != .Symbol do continue
			switch c.text {
			case "(", "[", "{":
				hangs := k == end - 1 || toks[k + 1].kind == .Comment && k + 1 == end - 1
				append(&levels, Level{
					open = k, hangs = hangs, base = base, was = was, stmt = base, sorg = was,
					cases = c.text == "{" && has_cases(toks, k), case_was = org,
				})
			case ")", "]", "}":
				level := pop(&levels)
				if level.open < i do base, was = level.base, level.was
			}
		}

		// Comments behind the code of lines in a row, that stood in one column, stay in one
		lone := t.blank || tail < 0
		if len(comments) > 0 && (lone || toks[tail].col != comments[0][1]) do flush(&b, toks, &starts, &comments)
		if t.blank && !(p != nil && top_opened(toks, i)) && !closes do strings.write_byte(&b, '\n')
		if tail >= 0 {
			append(&starts, strings.clone(strings.to_string(line)))
			append(&comments, [3]int{tail, toks[tail].col, strings.rune_count(starts[len(starts) - 1])})
		} else {
			strings.write_string(&b, strings.to_string(line))
			strings.write_byte(&b, '\n')
		}
		i = end
	}
	flush(&b, toks, &starts, &comments)
	return strings.to_string(b)

	flush :: proc(b: ^strings.Builder, toks: []Piece, starts: ^[dynamic]string, comments: ^[dynamic][3]int) {
		widest, gap := 0, max(int)
		for c in comments {
			widest = max(widest, c[2])
			gap = min(gap, max(toks[c[0]].gap, 1))
		}
		for c, i in comments {
			strings.write_string(b, starts[i])
			for _ in c[2] ..< widest + gap do strings.write_byte(b, ' ')
			strings.write_string(b, strings.trim_right_space(toks[c[0]].text))
			strings.write_byte(b, '\n')
		}
		clear(starts)
		clear(comments)
	}
	// Whether only the opening bracket is before it: no empty line goes there
	top_opened :: proc(toks: []Piece, i: int) -> bool {
		p := &toks[i - 1]
		return is_sign(p, "{") || is_sign(p, "(") || is_sign(p, "[")
	}
	has_cases :: proc(toks: []Piece, open: int) -> bool {
		for k := open + 1; k < toks[open].match; k += 1 {
			t := &toks[k]
			if t.kind == .Comment do continue
			return is_key(t, "case") || is_key(t, "default")
		}
		return false
	}
	// The other lines of a comment go as far to the side as its first
	write_moved :: proc(b: ^strings.Builder, text: string, by: int) {
		rest := text
		n := 0
		for l in strings.split_lines_iterator(&rest) {
			l := strings.trim_right_space(l)
			if n > 0 {
				strings.write_byte(b, '\n')
				free := len(l) - len(strings.trim_left(l, " "))
				if by < 0 do l = l[min(free, -by):]
				if by > 0 && l != "" do for _ in 0 ..< by do strings.write_byte(b, ' ')
			}
			strings.write_string(b, l)
			n += 1
		}
	}
}

// What isn't the same in two versions of a script but for its layout, or "".
@(private="file")
differs :: proc(old, new: string) -> string {
	a, aerr := tokenize(old, "line")
	if aerr != "" do return aerr
	b, berr := tokenize(new, "line")
	if berr != "" do return berr
	if len(a) != len(b) do return "the layout would change the code"
	for t, i in a {
		u := b[i]
		if t.kind != u.kind || t.text != u.text || t.ival != u.ival || t.uval != u.uval || t.fval != u.fval {
			return fmt.aprintf("line:%d: the layout would change the code", t.line)
		}
	}
	comments :: proc(src: string) -> string {
		all, _ := scan_tokens(src, LAYOUT_RULES)
		b := strings.builder_make()
		for t in all do if t.kind == .Comment {
			rest := t.text
			for l in strings.split_lines_iterator(&rest) do fmt.sbprintln(&b, strings.trim_space(l))
		}
		return strings.to_string(b)
	}
	if comments(old) != comments(new) do return "the layout would change a comment"
	return ""
}
