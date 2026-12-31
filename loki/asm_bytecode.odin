package loki

import "core:fmt"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"

// ---------------------------------------------------------------------------
// .lasm — 1:1 symbolic bytecode assembler for the Loki stack VM.
//
// Explicitly unstable and for trusted code only: the VM trusts its bytecode
// invariants, so .lasm is refused under -bastion, bundles, and isolated VMs.
// ---------------------------------------------------------------------------

@(private)
Asm_Tok_Kind :: enum u8 {
	End,
	Newline,
	Ident,
	Label,     // @name (trailing ':' handled as Colon token)
	Slot,      // $0, $1, ...
	Hash_Int,  // #0, #1, ...
	Directive, // .file, .line
	Int,
	UInt,      // 42u
	Float,
	Str,
	Bin,       // b"..."
	LBrace, RBrace,
	LParen, RParen,
	LBrack, RBrack,
	Comma, Colon, Arrow, Bang,
	Eq, EqEq, Ne, Lt, Le, Gt, Ge,
}

@(private)
Asm_Tok :: struct {
	kind:   Asm_Tok_Kind,
	text:   string, // raw slice (or unescaped payload for Str/Bin)
	i_val:  i64,
	u_val:  u64,
	f_val:  f64,
	line:   int,
	col:    int,
}

@(private)
asm_lex :: proc(src: string, file: string) -> (toks: [dynamic]Asm_Tok, err: string) {
	n := len(src)
	i, line, line_start := 0, 1, 0
	if strings.has_prefix(src, "\uFEFF") do i, line_start = 3, 3

	fail :: proc(file: string, line, col: int, msg: string) -> string {
		return fmt.aprintf("%s:%d:%d: %s", file, line, col, msg)
	}
	col_of :: proc(src: string, line_start, at: int) -> int {
		return at - line_start + 1
	}

	is_ident_start :: proc(c: u8) -> bool {
		return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
	}
	is_ident_char :: proc(c: u8) -> bool {
		return is_ident_start(c) || (c >= '0' && c <= '9') || c == '.'
	}

	lex_str :: proc(src: string, i: ^int, line, line_start: ^int, file: string) -> (val: string, err: string) {
		n := len(src)
		sc := i^ - line_start^ + 1
		sl := line^
		i^ += 1 // skip opening "
		b := strings.builder_make()
		for {
			if i^ >= n || src[i^] == '\n' {
				return "", fmt.aprintf("%s:%d:%d: unterminated string literal", file, sl, sc)
			}
			c := src[i^]
			if c == '"' {
				i^ += 1
				return strings.to_string(b), ""
			}
			if c == '\\' {
				r, raw, ok := lex_escape(src, i)
				if !ok {
					return "", fmt.aprintf("%s:%d:%d: invalid escape sequence", file, line^, i^ - line_start^ + 1)
				}
				if raw do strings.write_byte(&b, u8(r))
				else do strings.write_rune(&b, r)
				continue
			}
			if c != '\r' do strings.write_byte(&b, c)
			i^ += 1
		}
	}

	for i < n {
		c := src[i]
		if c == ' ' || c == '\t' || c == '\r' {
			i += 1
			continue
		}
		if c == '\n' {
			if len(toks) > 0 && toks[len(toks) - 1].kind != .Newline {
				append(&toks, Asm_Tok{kind = .Newline, text = "\n", line = line, col = col_of(src, line_start, i)})
			}
			i += 1
			line += 1
			line_start = i
			continue
		}
		// Comments
		if c == '/' && i + 1 < n && src[i + 1] == '/' {
			for i < n && src[i] != '\n' do i += 1
			continue
		}
		if c == '/' && i + 1 < n && src[i + 1] == '*' {
			sl, sc := line, col_of(src, line_start, i)
			i += 2
			closed := false
			for i + 1 < n {
				if src[i] == '*' && src[i + 1] == '/' {
					i += 2
					closed = true
					break
				}
				if src[i] == '\n' {
					line += 1
					line_start = i + 1
				}
				i += 1
			}
			if !closed do return toks, fail(file, sl, sc, "unterminated block comment")
			continue
		}

		start := i
		col := col_of(src, line_start, start)

		// Binary literal b"..."
		if c == 'b' && i + 1 < n && src[i + 1] == '"' {
			i += 1
			s, serr := lex_str(src, &i, &line, &line_start, file)
			if serr != "" do return toks, serr
			append(&toks, Asm_Tok{kind = .Bin, text = s, line = line, col = col})
			continue
		}
		// String literal "..."
		if c == '"' {
			s, serr := lex_str(src, &i, &line, &line_start, file)
			if serr != "" do return toks, serr
			append(&toks, Asm_Tok{kind = .Str, text = s, line = line, col = col})
			continue
		}
		// Label @name
		if c == '@' {
			i += 1
			ns := i
			for i < n && (is_ident_start(src[i]) || is_digit(src[i])) do i += 1
			if i == ns do return toks, fail(file, line, col, "expected label name after '@'")
			append(&toks, Asm_Tok{kind = .Label, text = src[ns:i], line = line, col = col})
			continue
		}
		// Numeric local slot $N
		if c == '$' {
			i += 1
			ns := i
			for i < n && is_digit(src[i]) do i += 1
			if i == ns do return toks, fail(file, line, col, "expected slot number after '$'")
			v, ok := strconv.parse_i64(src[ns:i])
			if !ok || v < 0 do return toks, fail(file, line, col, "invalid slot number")
			append(&toks, Asm_Tok{kind = .Slot, text = src[start:i], i_val = v, line = line, col = col})
			continue
		}
		// Raw index #N
		if c == '#' {
			i += 1
			ns := i
			for i < n && is_digit(src[i]) do i += 1
			if i == ns do return toks, fail(file, line, col, "expected index number after '#'")
			v, ok := strconv.parse_i64(src[ns:i])
			if !ok || v < 0 do return toks, fail(file, line, col, "invalid index number")
			append(&toks, Asm_Tok{kind = .Hash_Int, text = src[start:i], i_val = v, line = line, col = col})
			continue
		}
		// Directive .file / .line
		if c == '.' {
			i += 1
			ns := i
			for i < n && (is_ident_start(src[i]) || is_digit(src[i])) do i += 1
			if i == ns do return toks, fail(file, line, col, "expected directive name after '.'")
			append(&toks, Asm_Tok{kind = .Directive, text = src[start:i], line = line, col = col})
			continue
		}
		// Number (int, uint with trailing u, float, optional leading -)
		if is_digit(c) || (c == '-' && i + 1 < n && is_digit(src[i + 1])) {
			neg := c == '-'
			if neg do i += 1
			is_flt := false
			is_u := false
			if i + 1 < n && src[i] == '0' && (src[i + 1] == 'x' || src[i + 1] == 'X') {
				i += 2
				for i < n && (is_hex(src[i]) || src[i] == '_') do i += 1
			} else if i + 1 < n && src[i] == '0' && (src[i + 1] == 'b' || src[i + 1] == 'B') {
				i += 2
				for i < n && (src[i] == '0' || src[i] == '1' || src[i] == '_') do i += 1
			} else {
				for i < n && (is_digit(src[i]) || src[i] == '_') do i += 1
				if i + 1 < n && src[i] == '.' && is_digit(src[i + 1]) {
					is_flt = true
					i += 1
					for i < n && (is_digit(src[i]) || src[i] == '_') do i += 1
				}
				if i < n && (src[i] == 'e' || src[i] == 'E') {
					k := i + 1
					if k < n && (src[k] == '+' || src[k] == '-') do k += 1
					if k < n && is_digit(src[k]) {
						is_flt = true
						for i = k; i < n && is_digit(src[i]); do i += 1
					}
				}
			}
			if !is_flt && i < n && src[i] == 'u' {
				is_u = true
				i += 1
			}
			raw := src[start:i]
			clean, _ := strings.remove_all(strings.trim_suffix(raw, "u"), "_")
			if is_flt {
				fv, ok := strconv.parse_f64(clean)
				if !ok do return toks, fail(file, line, col, fmt.tprintf("invalid float literal '%s'", raw))
				append(&toks, Asm_Tok{kind = .Float, text = raw, f_val = fv, line = line, col = col})
			} else if is_u {
				if neg do return toks, fail(file, line, col, "unsigned literal cannot be negative")
				uv, ok := strconv.parse_u64(strings.to_lower(clean))
				if !ok do return toks, fail(file, line, col, fmt.tprintf("invalid uint literal '%s'", raw))
				append(&toks, Asm_Tok{kind = .UInt, text = raw, u_val = uv, i_val = i64(uv), line = line, col = col})
			} else {
				iv, ok := strconv.parse_i64(strings.to_lower(clean))
				if !ok {
					uv, uok := strconv.parse_u64(strings.to_lower(clean))
					if !uok do return toks, fail(file, line, col, fmt.tprintf("invalid int literal '%s'", raw))
					iv = i64(uv)
				}
				append(&toks, Asm_Tok{kind = .Int, text = raw, i_val = iv, f_val = f64(iv), line = line, col = col})
			}
			continue
		}
		// Identifier (may include dots for qualified names like Vec2.dot or Type.field)
		if is_ident_start(c) {
			for i < n && is_ident_char(src[i]) do i += 1
			append(&toks, Asm_Tok{kind = .Ident, text = src[start:i], line = line, col = col})
			continue
		}
		// Two-char punctuation
		if i + 1 < n {
			two := src[i:i + 2]
			switch two {
			case "->": append(&toks, Asm_Tok{kind = .Arrow, text = two, line = line, col = col}); i += 2; continue
			case "==": append(&toks, Asm_Tok{kind = .EqEq,  text = two, line = line, col = col}); i += 2; continue
			case "!=": append(&toks, Asm_Tok{kind = .Ne,    text = two, line = line, col = col}); i += 2; continue
			case "<=": append(&toks, Asm_Tok{kind = .Le,    text = two, line = line, col = col}); i += 2; continue
			case ">=": append(&toks, Asm_Tok{kind = .Ge,    text = two, line = line, col = col}); i += 2; continue
			}
		}
		// Single-char punctuation
		i += 1
		switch c {
		case '{': append(&toks, Asm_Tok{kind = .LBrace, text = "{", line = line, col = col})
		case '}': append(&toks, Asm_Tok{kind = .RBrace, text = "}", line = line, col = col})
		case '(': append(&toks, Asm_Tok{kind = .LParen, text = "(", line = line, col = col})
		case ')': append(&toks, Asm_Tok{kind = .RParen, text = ")", line = line, col = col})
		case '[': append(&toks, Asm_Tok{kind = .LBrack, text = "[", line = line, col = col})
		case ']': append(&toks, Asm_Tok{kind = .RBrack, text = "]", line = line, col = col})
		case ',': append(&toks, Asm_Tok{kind = .Comma,  text = ",", line = line, col = col})
		case ':': append(&toks, Asm_Tok{kind = .Colon,  text = ":", line = line, col = col})
		case '!': append(&toks, Asm_Tok{kind = .Bang,   text = "!", line = line, col = col})
		case '=': append(&toks, Asm_Tok{kind = .Eq,     text = "=", line = line, col = col})
		case '<': append(&toks, Asm_Tok{kind = .Lt,     text = "<", line = line, col = col})
		case '>': append(&toks, Asm_Tok{kind = .Gt,     text = ">", line = line, col = col})
		case:
			return toks, fail(file, line, col, fmt.tprintf("unexpected character '%c'", c))
		}
	}
	append(&toks, Asm_Tok{kind = .End, line = line, col = col_of(src, line_start, n)})
	return toks, ""
}

@(private)
Asm_Type_Decl :: struct {
	t:    ^Type,
	body: []Asm_Tok,
}

@(private)
Asm_Global_Decl :: struct {
	idx:      int,
	name:     string,
	is_const: bool,
	ty_toks:  []Asm_Tok,
	line:     int,
}

@(private)
Asm_Extern_Decl :: struct {
	f:        ^Func,
	sig_toks: []Asm_Tok,
	line:     int,
}

@(private)
Asm_Func_Decl :: struct {
	f:           ^Func,
	name:        string,
	param_toks:  []Asm_Tok,
	ret_toks:    []Asm_Tok,
	body_toks:   []Asm_Tok,
	is_test:     bool,
	n_captures:  int,
	has_this:    bool,
	line:        int,
}

@(private)
Asm_Cursor :: struct {
	toks: []Asm_Tok,
	at:   int,
	file: string,
}

@(private)
ac_peek :: proc(c: ^Asm_Cursor, ahead := 0) -> Asm_Tok {
	idx := c.at + ahead
	if idx < 0 do idx = 0
	if idx >= len(c.toks) do return Asm_Tok{kind = .End}
	return c.toks[idx]
}

@(private)
ac_next :: proc(c: ^Asm_Cursor) -> Asm_Tok {
	t := ac_peek(c)
	if c.at < len(c.toks) do c.at += 1
	return t
}

@(private)
ac_skip_nl :: proc(c: ^Asm_Cursor) {
	for ac_peek(c).kind == .Newline do ac_next(c)
}

@(private)
ac_err :: proc(c: ^Asm_Cursor, t: Asm_Tok, msg: string) -> string {
	return fmt.aprintf("%s:%d:%d: %s", c.file, t.line, t.col, msg)
}

@(private)
asm_parse_type :: proc(prog: ^Program, c: ^Asm_Cursor) -> (t: ^Type, err: string) {
	tok := ac_peek(c)
	if tok.kind != .Ident {
		return nil, ac_err(c, tok, fmt.tprintf("expected type name, got '%s'", tok.text))
	}
	ac_next(c)

	switch tok.text {
	case "map":
		if ac_peek(c).kind != .LBrack do return nil, ac_err(c, ac_peek(c), "expected '[' after 'map'")
		ac_next(c)
		kt, kerr := asm_parse_type(prog, c)
		if kerr != "" do return nil, kerr
		if ac_peek(c).kind != .RBrack do return nil, ac_err(c, ac_peek(c), "expected ']' in map type")
		ac_next(c)
		vt, verr := asm_parse_type(prog, c)
		if verr != "" do return nil, verr
		t = map_of(prog, kt, vt)
	case "fn":
		if ac_peek(c).kind != .LParen do return nil, ac_err(c, ac_peek(c), "expected '(' after 'fn' type")
		ac_next(c)
		params := make([dynamic]^Type)
		if ac_peek(c).kind != .RParen {
			for {
				pt, perr := asm_parse_type(prog, c)
				if perr != "" do return nil, perr
				append(&params, pt)
				if ac_peek(c).kind == .Comma { ac_next(c); continue }
				break
			}
		}
		if ac_peek(c).kind != .RParen do return nil, ac_err(c, ac_peek(c), "expected ')' in fn type")
		ac_next(c)
		ret := prog.t_void
		if ac_peek(c).kind == .Arrow {
			ac_next(c)
			rerr: string
			ret, rerr = asm_parse_type(prog, c)
			if rerr != "" do return nil, rerr
		}
		t = func_type_of(prog, params[:], ret)
	case:
		found: bool
		t, found = prog.type_by_name[tok.text]
		if !found {
			return nil, ac_err(c, tok, fmt.tprintf("unknown type '%s'", tok.text))
		}
	}

	// Postfix [], [N], !
	for {
		pk := ac_peek(c)
		if pk.kind == .LBrack {
			ac_next(c)
			if ac_peek(c).kind == .RBrack {
				ac_next(c)
				t = slice_of(prog, t)
			} else if ac_peek(c).kind == .Int {
				nt := ac_next(c)
				if ac_peek(c).kind != .RBrack do return nil, ac_err(c, ac_peek(c), "expected ']' in fixed array type")
				ac_next(c)
				if nt.i_val <= 0 || nt.i_val > 1 << 20 {
					return nil, ac_err(c, nt, "invalid fixed array length")
				}
				t = fixed_array_of(prog, t, int(nt.i_val))
			} else {
				return nil, ac_err(c, ac_peek(c), "expected ']' or integer length")
			}
		} else if pk.kind == .Bang {
			ac_next(c)
			t = result_of(prog, t)
		} else {
			break
		}
	}
	return t, ""
}

@(private)
asm_type_from_toks :: proc(prog: ^Program, toks: []Asm_Tok, file: string) -> (^Type, string) {
	c := Asm_Cursor{toks = toks, at = 0, file = file}
	t, err := asm_parse_type(prog, &c)
	if err != "" do return nil, err
	if ac_peek(&c).kind != .End && ac_peek(&c).kind != .Newline {
		return nil, ac_err(&c, ac_peek(&c), fmt.tprintf("unexpected token '%s' in type", ac_peek(&c).text))
	}
	return t, ""
}

@(private)
asm_collect_braced :: proc(c: ^Asm_Cursor) -> (body: []Asm_Tok, err: string) {
	open := ac_peek(c)
	if open.kind != .LBrace do return nil, ac_err(c, open, "expected '{'")
	ac_next(c)
	start := c.at
	depth := 1
	for ac_peek(c).kind != .End {
		t := ac_peek(c)
		if t.kind == .LBrace do depth += 1
		else if t.kind == .RBrace {
			depth -= 1
			if depth == 0 {
				body = c.toks[start:c.at]
				ac_next(c)
				return body, ""
			}
		}
		ac_next(c)
	}
	return nil, ac_err(c, open, "unterminated '{'")
}

@(private)
asm_collect_parens :: proc(c: ^Asm_Cursor) -> (inner: []Asm_Tok, err: string) {
	open := ac_peek(c)
	if open.kind != .LParen do return nil, ac_err(c, open, "expected '('")
	ac_next(c)
	start := c.at
	depth := 1
	for ac_peek(c).kind != .End {
		t := ac_peek(c)
		if t.kind == .LParen do depth += 1
		else if t.kind == .RParen {
			depth -= 1
			if depth == 0 {
				inner = c.toks[start:c.at]
				ac_next(c)
				return inner, ""
			}
		}
		ac_next(c)
	}
	return nil, ac_err(c, open, "unterminated '('")
}

@(private)
asm_const_index :: proc(prog: ^Program, v: Value) -> int {
	if v.kind == .Str {
		s := str_view(v)
		if idx, ok := prog.str_consts[s]; ok do return idx
		idx := len(prog.consts)
		append(&prog.consts, v)
		prog.str_consts[s] = idx
		return idx
	}
	for existing, i in prog.consts {
		if existing.kind == v.kind {
			switch v.kind {
			case .Int:   if existing.i == v.i do return i
			case .UInt:  if existing.uv == v.uv do return i
			case .Float: if existing.f == v.f do return i
			case .Bool:  if existing.b == v.b do return i
			case .Nil:   return i
			case .Func:  if existing.obj == v.obj do return i
			case .Bin:   if str_view(existing) == str_view(v) do return i
			case .Str, .Slice, .Struct, .Packed, .Pod, .Map, .Queue, .Type, .Err:
			}
		}
	}
	idx := len(prog.consts)
	append(&prog.consts, v)
	return idx
}

@(private)
asm_init_error_types :: proc(prog: ^Program) {
	ek := program_add_type(prog, .Enum, "ErrorKind")
	names := []string{"Failed", "NotFound", "Exists", "Denied", "Invalid", "Closed", "Timeout", "Unreachable", "End"}
	for nm, i in names {
		enum_add(ek, nm, i64(i), false, "")
	}
	et := program_add_type(prog, .Struct, "Error")
	et.is_value = false
	et.layout = .Ref
	append(&et.fields, Field{name = "kind",       type = ek})
	append(&et.fields, Field{name = "message",    type = prog.t_string})
	append(&et.fields, Field{name = "instigator", type = et})
	prog.t_error = et
}

@(private)
asm_resolve_field :: proc(prog: ^Program, c: ^Asm_Cursor, tok: Asm_Tok) -> (i32, string) {
	if tok.kind == .Hash_Int {
		return i32(tok.i_val), ""
	}
	if tok.kind != .Ident {
		return 0, ac_err(c, tok, "expected Type.field or #index")
	}
	dot := strings.last_index_byte(tok.text, '.')
	if dot <= 0 || dot + 1 >= len(tok.text) {
		return 0, ac_err(c, tok, fmt.tprintf("expected qualified field 'Type.field' or '#index', got '%s'", tok.text))
	}
	tname := tok.text[:dot]
	fname := tok.text[dot + 1:]
	t, ok := prog.type_by_name[tname]
	if !ok do return 0, ac_err(c, tok, fmt.tprintf("unknown type '%s'", tname))
	for fld, i in t.fields {
		if fld.name == fname do return i32(i), ""
	}
	return 0, ac_err(c, tok, fmt.tprintf("type '%s' has no field '%s'", tname, fname))
}

@(private)
asm_scalar_kind :: proc(name: string) -> (Scalar_Kind, bool) {
	switch name {
	case "none": return .None, true
	case "i8":   return .I8,   true
	case "i16":  return .I16,  true
	case "i32":  return .I32,  true
	case "i64", "int": return .I64, true
	case "u8":   return .U8,   true
	case "u16":  return .U16,  true
	case "u32":  return .U32,  true
	case "u64":  return .U64,  true
	case "f32":  return .F32,  true
	case "f64", "float": return .F64, true
	case "bool": return .Bool, true
	}
	return .None, false
}

@(private)
asm_parse_const :: proc(prog: ^Program, c: ^Asm_Cursor) -> (idx: i32, err: string) {
	t := ac_next(c)
	switch t.kind {
	case .Int:   return i32(asm_const_index(prog, val_int(t.i_val))), ""
	case .UInt:  return i32(asm_const_index(prog, val_uint(t.u_val))), ""
	case .Float: return i32(asm_const_index(prog, val_float(t.f_val))), ""
	case .Str:   return i32(asm_const_index(prog, make_const_string(t.text))), ""
	case .Bin:
		bv := make_const_string(t.text)
		bv.kind = .Bin
		return i32(asm_const_index(prog, bv)), ""
	case .Ident:
		if t.text == "true"  do return i32(asm_const_index(prog, val_bool(true))), ""
		if t.text == "false" do return i32(asm_const_index(prog, val_bool(false))), ""
		if t.text == "null"  do return i32(asm_const_index(prog, Value{kind = .Nil})), ""
		if t.text == "fn" {
			ft := ac_next(c)
			if ft.kind != .Ident do return 0, ac_err(c, ft, "expected function name after 'const fn'")
			fn, ok := prog.func_by_name[ft.text]
			if !ok do return 0, ac_err(c, ft, fmt.tprintf("unknown function '%s'", ft.text))
			return i32(asm_const_index(prog, func_ref(fn))), ""
		}
	case .End, .Newline, .Label, .Slot, .Hash_Int, .Directive,
	     .LBrace, .RBrace, .LParen, .RParen, .LBrack, .RBrack,
	     .Comma, .Colon, .Arrow, .Bang, .Eq, .EqEq, .Ne, .Lt, .Le, .Gt, .Ge:
	}
	return 0, ac_err(c, t, fmt.tprintf("expected constant literal, got '%s'", t.text))
}

@(private)
asm_type_is_ref_or_heap :: proc(t: ^Type) -> bool {
	if t == nil do return true
	#partial switch t.kind {
	case .Int, .Float, .Bool, .Enum, .Rune: return false
	case .Struct:      return !(t.is_value && t.layout == .Inline)
	case .Fixed_Array: return t.layout != .Inline
	}
	return true
}

@(private)
asm_assemble_func :: proc(prog: ^Program, fd: ^Asm_Func_Decl, file: string) -> string {
	f := fd.f
	locals := make(map[string]i32)
	next_slot: i32 = 0
	has_ref := false

	// Parameters occupy slots 0 ..< len(params)
	pc_cur := Asm_Cursor{toks = fd.param_toks, at = 0, file = file}
	for ac_peek(&pc_cur).kind != .End {
		pt, perr := asm_parse_type(prog, &pc_cur)
		if perr != "" do return perr
		append(&f.params, pt)
		if asm_type_is_ref_or_heap(pt) do has_ref = true
		if ac_peek(&pc_cur).kind == .Ident {
			pn := ac_next(&pc_cur)
			if _, dup := locals[pn.text]; dup {
				return ac_err(&pc_cur, pn, fmt.tprintf("duplicate parameter '%s'", pn.text))
			}
			locals[pn.text] = next_slot
		}
		next_slot += 1
		if ac_peek(&pc_cur).kind == .Comma {
			ac_next(&pc_cur)
		} else {
			break
		}
	}
	f.n_locals = int(next_slot)

	// Method linkage if name is Owner.Method and Owner is a struct/class
	if !fd.is_test {
		if dot := strings.last_index_byte(fd.name, '.'); dot > 0 && dot + 1 < len(fd.name) {
			tname := fd.name[:dot]
			mname := fd.name[dot + 1:]
			if owner, ok := prog.type_by_name[tname]; ok && owner.kind == .Struct {
				f.owner = owner
				m := Method{name = mname, func = f, params = f.params[:], ret = f.ret}
				append(&owner.methods, m)
			}
		}
	}

	c := Asm_Cursor{toks = fd.body_toks, at = 0, file = file}
	labels := make(map[string]i32)
	Label_Fixup :: struct {
		ip:   int,
		name: string,
		in_b: bool,
		tok:  Asm_Tok,
	}
	fixups := make([dynamic]Label_Fixup)
	line_override := 0

	resolve_slot :: proc(f: ^Func, locals: map[string]i32, has_ref: ^bool, c: ^Asm_Cursor, tok: Asm_Tok) -> (i32, string) {
		if tok.kind == .Slot {
			slot := i32(tok.i_val)
			if int(slot) + 1 > f.n_locals do f.n_locals = int(slot) + 1
			has_ref^ = true
			return slot, ""
		}
		if tok.kind == .Ident {
			if slot, ok := locals[tok.text]; ok do return slot, ""
			return 0, ac_err(c, tok, fmt.tprintf("unknown local '%s'", tok.text))
		}
		return 0, ac_err(c, tok, fmt.tprintf("expected local name or $slot, got '%s'", tok.text))
	}

	emit_ins :: proc(f: ^Func, op: Op, a, b: i32, line: int) {
		append(&f.code, Instr{op = op, a = a, b = b})
		append(&f.lines, i32(line))
	}

	at_line_end :: proc(c: ^Asm_Cursor) -> bool {
		k := ac_peek(c).kind
		return k == .End || k == .Newline
	}

	skip_comma :: proc(c: ^Asm_Cursor) {
		if ac_peek(c).kind == .Comma do ac_next(c)
	}

	for ac_peek(&c).kind != .End {
		ac_skip_nl(&c)
		if ac_peek(&c).kind == .End do break

		tok := ac_peek(&c)
		// Label definition @name:
		if tok.kind == .Label {
			ac_next(&c)
			if ac_peek(&c).kind != .Colon do return ac_err(&c, ac_peek(&c), "expected ':' after label definition")
			ac_next(&c)
			if _, dup := labels[tok.text]; dup {
				return ac_err(&c, tok, fmt.tprintf("duplicate label '@%s'", tok.text))
			}
			labels[tok.text] = i32(len(f.code))
			continue
		}
		// Directive .line N
		if tok.kind == .Directive {
			ac_next(&c)
			if tok.text == ".line" {
				nt := ac_next(&c)
				if nt.kind != .Int do return ac_err(&c, nt, "expected integer line number after '.line'")
				line_override = int(nt.i_val)
			} else {
				return ac_err(&c, tok, fmt.tprintf("unknown directive '%s' in function", tok.text))
			}
			continue
		}
		if tok.kind != .Ident {
			return ac_err(&c, tok, fmt.tprintf("expected instruction, got '%s'", tok.text))
		}
		ac_next(&c)

		// local [type] name
		if tok.text == "local" {
			t1 := ac_peek(&c)
			if t1.kind != .Ident do return ac_err(&c, t1, "expected local name or type after 'local'")
			if ac_peek(&c, 1).kind == .Ident || ac_peek(&c, 1).kind == .LBrack || ac_peek(&c, 1).kind == .Bang || ac_peek(&c, 1).kind == .LParen {
				lt, lerr := asm_parse_type(prog, &c)
				if lerr != "" do return lerr
				if asm_type_is_ref_or_heap(lt) do has_ref = true
				nt := ac_next(&c)
				if nt.kind != .Ident do return ac_err(&c, nt, "expected local variable name")
				if _, dup := locals[nt.text]; dup do return ac_err(&c, nt, fmt.tprintf("duplicate local '%s'", nt.text))
				locals[nt.text] = next_slot
				next_slot += 1
			} else {
				ac_next(&c)
				if _, dup := locals[t1.text]; dup do return ac_err(&c, t1, fmt.tprintf("duplicate local '%s'", t1.text))
				locals[t1.text] = next_slot
				next_slot += 1
				has_ref = true // untyped local might hold a ref
			}
			if int(next_slot) > f.n_locals do f.n_locals = int(next_slot)
			continue
		}

		ins_line := line_override if line_override > 0 else tok.line
		op_name := tok.text
		a, b: i32

		switch op_name {
		// 0-operand ops
		case "nop":          emit_ins(f, .Nop, 0, 0, ins_line)
		case "push_nil":     emit_ins(f, .Push_Nil, 0, 0, ins_line)
		case "pop":          emit_ins(f, .Pop, 0, 0, ins_line)
		case "copy_struct":  emit_ins(f, .Copy_Struct, 0, 0, ins_line)
		case "index":        emit_ins(f, .Index, 0, 0, ins_line)
		case "set_index":    emit_ins(f, .Set_Index, 0, 0, ins_line)
		case "set_val_index":emit_ins(f, .Set_Val_Index, 0, 0, ins_line)
		case "str_index":    emit_ins(f, .Str_Index, 0, 0, ins_line)
		case "len":          emit_ins(f, .Len, 0, 0, ins_line)
		case "add_i":        emit_ins(f, .Add_I, 0, 0, ins_line)
		case "sub_i":        emit_ins(f, .Sub_I, 0, 0, ins_line)
		case "mul_i":        emit_ins(f, .Mul_I, 0, 0, ins_line)
		case "div_i":        emit_ins(f, .Div_I, 0, 0, ins_line)
		case "mod_i":        emit_ins(f, .Mod_I, 0, 0, ins_line)
		case "and_i":        emit_ins(f, .And_I, 0, 0, ins_line)
		case "or_i":         emit_ins(f, .Or_I, 0, 0, ins_line)
		case "xor_i":        emit_ins(f, .Xor_I, 0, 0, ins_line)
		case "shl_i":        emit_ins(f, .Shl_I, 0, 0, ins_line)
		case "shr_i":        emit_ins(f, .Shr_I, 0, 0, ins_line)
		case "div_u":        emit_ins(f, .Div_U, 0, 0, ins_line)
		case "mod_u":        emit_ins(f, .Mod_U, 0, 0, ins_line)
		case "shr_u":        emit_ins(f, .Shr_U, 0, 0, ins_line)
		case "add_f":        emit_ins(f, .Add_F, 0, 0, ins_line)
		case "sub_f":        emit_ins(f, .Sub_F, 0, 0, ins_line)
		case "mul_f":        emit_ins(f, .Mul_F, 0, 0, ins_line)
		case "div_f":        emit_ins(f, .Div_F, 0, 0, ins_line)
		case "mod_f":        emit_ins(f, .Mod_F, 0, 0, ins_line)
		case "neg_i":        emit_ins(f, .Neg_I, 0, 0, ins_line)
		case "neg_f":        emit_ins(f, .Neg_F, 0, 0, ins_line)
		case "not":          emit_ins(f, .Not, 0, 0, ins_line)
		case "bnot":         emit_ins(f, .BNot, 0, 0, ins_line)
		case "eq_i":         emit_ins(f, .Eq_I, 0, 0, ins_line)
		case "ne_i":         emit_ins(f, .Ne_I, 0, 0, ins_line)
		case "lt_i":         emit_ins(f, .Lt_I, 0, 0, ins_line)
		case "le_i":         emit_ins(f, .Le_I, 0, 0, ins_line)
		case "gt_i":         emit_ins(f, .Gt_I, 0, 0, ins_line)
		case "ge_i":         emit_ins(f, .Ge_I, 0, 0, ins_line)
		case "lt_u":         emit_ins(f, .Lt_U, 0, 0, ins_line)
		case "le_u":         emit_ins(f, .Le_U, 0, 0, ins_line)
		case "gt_u":         emit_ins(f, .Gt_U, 0, 0, ins_line)
		case "ge_u":         emit_ins(f, .Ge_U, 0, 0, ins_line)
		case "eq_f":         emit_ins(f, .Eq_F, 0, 0, ins_line)
		case "ne_f":         emit_ins(f, .Ne_F, 0, 0, ins_line)
		case "lt_f":         emit_ins(f, .Lt_F, 0, 0, ins_line)
		case "le_f":         emit_ins(f, .Le_F, 0, 0, ins_line)
		case "gt_f":         emit_ins(f, .Gt_F, 0, 0, ins_line)
		case "ge_f":         emit_ins(f, .Ge_F, 0, 0, ins_line)
		case "eq_b":         emit_ins(f, .Eq_B, 0, 0, ins_line)
		case "ne_b":         emit_ins(f, .Ne_B, 0, 0, ins_line)
		case "eq_ref":       emit_ins(f, .Eq_Ref, 0, 0, ins_line)
		case "ne_ref":       emit_ins(f, .Ne_Ref, 0, 0, ins_line)
		case "eq_val":       emit_ins(f, .Eq_Val, 0, 0, ins_line)
		case "ne_val":       emit_ins(f, .Ne_Val, 0, 0, ins_line)
		case "concat":       emit_ins(f, .Concat, 0, 0, ins_line)
		case "f2i":          emit_ins(f, .F2I, 0, 0, ins_line)
		case "f2u":          emit_ins(f, .F2U, 0, 0, ins_line)
		case "b2i":          emit_ins(f, .B2I, 0, 0, ins_line)
		case "ret":          emit_ins(f, .Ret, 0, 0, ins_line)
		case "ret_void":     emit_ins(f, .Ret_Void, 0, 0, ins_line)
		case "missing_ret":  emit_ins(f, .Missing_Ret, 0, 0, ins_line)
		case "to_err":       emit_ins(f, .To_Err, 0, 0, ins_line)
		case "from_err":     emit_ins(f, .From_Err, 0, 0, ins_line)
		case "rune_str":     emit_ins(f, .Rune_Str, 0, 0, ins_line)
		case "to_str":       emit_ins(f, .To_Str, 0, 0, ins_line)
		case "to_bin":       emit_ins(f, .To_Bin, 0, 0, ins_line)
		case "type_of":      emit_ins(f, .Type_Of, 0, 0, ins_line)
		case "clone":        emit_ins(f, .Clone, 0, 0, ins_line)
		case "collect":      emit_ins(f, .Collect, 0, 0, ins_line)
		case "slice_pop":    emit_ins(f, .Slice_Pop, 0, 0, ins_line)
		case "slice_clear":  emit_ins(f, .Slice_Clear, 0, 0, ins_line)
		case "map_get":      emit_ins(f, .Map_Get, 0, 0, ins_line)
		case "map_get_or":   emit_ins(f, .Map_Get_Or, 0, 0, ins_line)
		case "map_set":      emit_ins(f, .Map_Set, 0, 0, ins_line)
		case "map_has":      emit_ins(f, .Map_Has, 0, 0, ins_line)
		case "map_remove":   emit_ins(f, .Map_Remove, 0, 0, ins_line)
		case "map_clear":    emit_ins(f, .Map_Clear, 0, 0, ins_line)
		case "spawn":        emit_ins(f, .Spawn, 0, 0, ins_line)
		case "queue_send":   emit_ins(f, .Queue_Send, 0, 0, ins_line)
		case "queue_pending":emit_ins(f, .Queue_Pending, 0, 0, ins_line)
		case "queue_close":  emit_ins(f, .Queue_Close, 0, 0, ins_line)
		case "queue_closed": emit_ins(f, .Queue_Closed, 0, 0, ins_line)

		// Constants
		case "const", "const_val":
			idx, cerr := asm_parse_const(prog, &c)
			if cerr != "" do return cerr
			emit_ins(f, .Const if op_name == "const" else .Const_Val, idx, 0, ins_line)

		// Optional small integer operand
		case "dup":
			a = 1
			if !at_line_end(&c) {
				nt := ac_next(&c)
				if nt.kind != .Int || (nt.i_val != 1 && nt.i_val != 2) do return ac_err(&c, nt, "dup count must be 1 or 2")
				a = i32(nt.i_val)
			}
			emit_ins(f, .Dup, a, 0, ins_line)
		case "i2f", "u2f":
			a = 0
			if !at_line_end(&c) {
				nt := ac_next(&c)
				if nt.kind != .Int || nt.i_val < 0 do return ac_err(&c, nt, "expected non-negative depth")
				a = i32(nt.i_val)
			}
			emit_ins(f, .I2F if op_name == "i2f" else .U2F, a, 0, ins_line)

		// Local slots
		case "load_local", "load_local_val", "store_local", "store_local_val",
		     "take_local", "clear_local", "mark", "str_next", "str_next_char", "map_next":
			slot, serr := resolve_slot(f, locals, &has_ref, &c, ac_next(&c))
			if serr != "" do return serr
			op: Op
			switch op_name {
			case "load_local":      op = .Load_Local
			case "load_local_val":  op = .Load_Local_Val
			case "store_local":     op = .Store_Local
			case "store_local_val": op = .Store_Local_Val
			case "take_local":      op = .Take_Local
			case "clear_local":     op = .Clear_Local
			case "mark":            op = .Mark
			case "str_next":        op = .Str_Next
			case "str_next_char":   op = .Str_Next_Char
			case "map_next":        op = .Map_Next
			}
			emit_ins(f, op, slot, 0, ins_line)

		case "drop_to":
			dt := ac_next(&c)
			if dt.kind == .Ident && dt.text == "frame" {
				a = -1
			} else {
				slot, serr := resolve_slot(f, locals, &has_ref, &c, dt)
				if serr != "" do return serr
				a = slot
			}
			emit_ins(f, .Drop_To, a, 0, ins_line)

		case "inc_local_i":
			slot, serr := resolve_slot(f, locals, &has_ref, &c, ac_next(&c))
			if serr != "" do return serr
			skip_comma(&c)
			dt := ac_next(&c)
			if dt.kind != .Int do return ac_err(&c, dt, "expected integer delta for inc_local_i")
			emit_ins(f, .Inc_Local_I, slot, i32(dt.i_val), ins_line)

		case "index_local", "set_index_local":
			slot, serr := resolve_slot(f, locals, &has_ref, &c, ac_next(&c))
			if serr != "" do return serr
			if !at_line_end(&c) {
				skip_comma(&c)
				pt := ac_next(&c)
				if pt.kind == .Ident && pt.text == "prim" do b = 1
				else if pt.kind == .Int do b = i32(pt.i_val)
				else do return ac_err(&c, pt, "expected 'prim' or 0/1")
			}
			emit_ins(f, .Index_Local if op_name == "index_local" else .Set_Index_Local, slot, b, ins_line)

		// Globals
		case "load_global", "store_global":
			gt := ac_next(&c)
			if gt.kind != .Ident do return ac_err(&c, gt, "expected global name")
			gi, ok := prog.global_by_name[gt.text]
			if !ok do return ac_err(&c, gt, fmt.tprintf("unknown global '%s'", gt.text))
			emit_ins(f, .Load_Global if op_name == "load_global" else .Store_Global, i32(gi), 0, ins_line)

		case "init_check":
			gt := ac_next(&c)
			if gt.kind != .Ident do return ac_err(&c, gt, "expected global name")
			gi, ok := prog.global_by_name[gt.text]
			if !ok do return ac_err(&c, gt, fmt.tprintf("unknown global '%s'", gt.text))
			skip_comma(&c)
			lt := ac_next(&c)
			if lt.kind != .Label do return ac_err(&c, lt, "expected @label for init_check")
			append(&fixups, Label_Fixup{ip = len(f.code), name = lt.text, in_b = true, tok = lt})
			emit_ins(f, .Init_Check, i32(gi), 0, ins_line)

		// Fields
		case "field", "set_field", "set_val_field":
			fi, ferr := asm_resolve_field(prog, &c, ac_next(&c))
			if ferr != "" do return ferr
			op := Op.Field if op_name == "field" else (Op.Set_Field if op_name == "set_field" else Op.Set_Val_Field)
			emit_ins(f, op, fi, 0, ins_line)

		// Slice / Fixed_To_Slice
		case "slice":
			for !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "lo" do a |= 1
				else if ft.kind == .Ident && ft.text == "hi" do a |= 2
				else if ft.kind == .Int do a |= i32(ft.i_val)
				else do return ac_err(&c, ft, "expected 'lo', 'hi', or bitmask")
			}
			emit_ins(f, .Slice, a, 0, ins_line)

		case "fixed_to_slice":
			st, serr := asm_parse_type(prog, &c)
			if serr != "" do return serr
			for !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "lo" do b |= 1
				else if ft.kind == .Ident && ft.text == "hi" do b |= 2
				else if ft.kind == .Int do b |= i32(ft.i_val)
				else do return ac_err(&c, ft, "expected 'lo', 'hi', or bitmask")
			}
			emit_ins(f, .Fixed_To_Slice, i32(st.index), b, ins_line)

		// String compare
		case "cmp_s":
			ot := ac_next(&c)
			switch ot.kind {
			case .EqEq: a = 0
			case .Ne:   a = 1
			case .Lt:   a = 2
			case .Le:   a = 3
			case .Gt:   a = 4
			case .Ge:   a = 5
			case .Int:  a = i32(ot.i_val)
			case .End, .Newline, .Ident, .Label, .Slot, .Hash_Int, .Directive,
			     .UInt, .Float, .Str, .Bin, .LBrace, .RBrace, .LParen, .RParen,
			     .LBrack, .RBrack, .Comma, .Colon, .Arrow, .Bang, .Eq:
				return ac_err(&c, ot, "expected comparison operator (== != < <= > >=)")
			}
			emit_ins(f, .Cmp_S, a, 0, ins_line)

		// Narrow
		case "narrow":
			nt := ac_next(&c)
			if nt.kind == .Ident {
				sk, ok := asm_scalar_kind(nt.text)
				if !ok do return ac_err(&c, nt, fmt.tprintf("unknown scalar kind '%s'", nt.text))
				a = i32(sk)
			} else if nt.kind == .Int {
				a = i32(nt.i_val)
			} else {
				return ac_err(&c, nt, "expected scalar kind (i8..u64, f32, f64, bool)")
			}
			emit_ins(f, .Narrow, a, 0, ins_line)

		// Jumps
		case "jmp", "jmp_false", "jmp_true", "jmp_ok":
			lt := ac_next(&c)
			if lt.kind != .Label do return ac_err(&c, lt, fmt.tprintf("expected @label for %s", op_name))
			append(&fixups, Label_Fixup{ip = len(f.code), name = lt.text, in_b = false, tok = lt})
			op := Op.Jmp
			switch op_name {
			case "jmp_false": op = .Jmp_False
			case "jmp_true":  op = .Jmp_True
			case "jmp_ok":    op = .Jmp_Ok
			}
			emit_ins(f, op, 0, 0, ins_line)

		// Calls
		case "call", "call_method":
			ft := ac_next(&c)
			if ft.kind != .Ident do return ac_err(&c, ft, "expected function name")
			callee, ok := prog.func_by_name[ft.text]
			if !ok do return ac_err(&c, ft, fmt.tprintf("unknown function '%s'", ft.text))
			skip_comma(&c)
			nt := ac_next(&c)
			if nt.kind != .Int || nt.i_val < 0 do return ac_err(&c, nt, "expected argument count")
			emit_ins(f, .Call if op_name == "call" else .Call_Method, i32(callee.index), i32(nt.i_val), ins_line)

		case "call_iface", "make_bound_iface":
			nt := ac_next(&c)
			if nt.kind != .Ident do return ac_err(&c, nt, "expected method name")
			ni := i32(program_name_index(prog, nt.text))
			if op_name == "call_iface" {
				skip_comma(&c)
				at := ac_next(&c)
				if at.kind != .Int || at.i_val < 0 do return ac_err(&c, at, "expected argument count")
				emit_ins(f, .Call_Iface, ni, i32(at.i_val), ins_line)
			} else {
				emit_ins(f, .Make_Bound_Iface, ni, 0, ins_line)
			}

		case "call_value":
			at := ac_next(&c)
			if at.kind != .Int || at.i_val < 0 do return ac_err(&c, at, "expected argument count")
			emit_ins(f, .Call_Value, 0, i32(at.i_val), ins_line)

		case "call_field":
			fi, ferr := asm_resolve_field(prog, &c, ac_next(&c))
			if ferr != "" do return ferr
			skip_comma(&c)
			at := ac_next(&c)
			if at.kind != .Int || at.i_val < 0 do return ac_err(&c, at, "expected argument count")
			b = i32(at.i_val)
			if !at_line_end(&c) {
				st := ac_next(&c)
				if st.kind == .Ident && st.text == "self" do b |= (1 << 16)
				else do return ac_err(&c, st, "expected optional 'self'")
			}
			emit_ins(f, .Call_Field, fi, b, ins_line)

		// Interface dynamic fields
		case "iface_field", "iface_set_field":
			nt := ac_next(&c)
			if nt.kind != .Ident do return ac_err(&c, nt, "expected field name")
			ni := i32(program_name_index(prog, nt.text))
			emit_ins(f, .Iface_Field if op_name == "iface_field" else .Iface_Set_Field, ni, 0, ins_line)

		// Type-indexed ops
		case "make_struct", "make_slice", "zero", "enum_str", "enum_text", "box", "own_slice",
		     "is", "cast", "slice_push", "slice_remove", "map_keys", "map_values":
			ty, terr := asm_parse_type(prog, &c)
			if terr != "" do return terr
			op: Op
			switch op_name {
			case "make_struct":  op = .Make_Struct
			case "make_slice":   op = .Make_Slice
			case "zero":         op = .Zero
			case "enum_str":     op = .Enum_Str
			case "enum_text":    op, b = .Enum_Str, 1
			case "box":          op = .Box
			case "own_slice":    op = .Own_Slice
			case "is":           op = .Is
			case "cast":         op = .Cast
			case "slice_push":   op = .Slice_Push
			case "slice_remove": op = .Slice_Remove
			case "map_keys":     op = .Map_Keys
			case "map_values":   op = .Map_Values
			}
			emit_ins(f, op, i32(ty.index), b, ins_line)

		case "make_array", "make_fixed_array", "make_map":
			ty, terr := asm_parse_type(prog, &c)
			if terr != "" do return terr
			skip_comma(&c)
			nt := ac_next(&c)
			if nt.kind != .Int || nt.i_val < 0 do return ac_err(&c, nt, "expected count")
			op := Op.Make_Array if op_name == "make_array" else (Op.Make_Fixed_Array if op_name == "make_fixed_array" else Op.Make_Map)
			emit_ins(f, op, i32(ty.index), i32(nt.i_val), ins_line)

		// Builtin count/flag ops
		case "print", "format":
			nt := ac_next(&c)
			if nt.kind != .Int || nt.i_val < 0 do return ac_err(&c, nt, "expected argument count")
			emit_ins(f, .Print if op_name == "print" else .Format, i32(nt.i_val), 0, ins_line)

		case "assert":
			if !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "msg" do a = 1
				else if ft.kind == .Int do a = i32(ft.i_val)
				else do return ac_err(&c, ft, "expected optional 'msg'")
			}
			emit_ins(f, .Assert, a, 0, ins_line)

		case "slice_sort":
			if !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "cmp" do a = 1
				else if ft.kind == .Int do a = i32(ft.i_val)
				else do return ac_err(&c, ft, "expected optional 'cmp'")
			}
			emit_ins(f, .Slice_Sort, a, 0, ins_line)

		case "queue_recv":
			if !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "nowait" do a = 1
				else if ft.kind == .Int do a = i32(ft.i_val)
				else do return ac_err(&c, ft, "expected optional 'nowait'")
			}
			emit_ins(f, .Queue_Recv, a, 0, ins_line)

		// Glob match: glob_match "pat" <slot> <count> [ci]
		case "glob_match":
			pt := ac_next(&c)
			if pt.kind != .Str do return ac_err(&c, pt, "expected pattern string for glob_match")
			ci_idx := i32(asm_const_index(prog, make_const_string(pt.text)))
			skip_comma(&c)
			slot, serr := resolve_slot(f, locals, &has_ref, &c, ac_next(&c))
			if serr != "" do return serr
			skip_comma(&c)
			ct := ac_next(&c)
			if ct.kind != .Int || ct.i_val < 0 || ct.i_val > MAX_CAPTURES {
				return ac_err(&c, ct, fmt.tprintf("capture count must be 0..%d", MAX_CAPTURES))
			}
			ci_flag: i32 = 0
			if !at_line_end(&c) {
				ft := ac_next(&c)
				if ft.kind == .Ident && ft.text == "ci" do ci_flag = 1
				else do return ac_err(&c, ft, "expected optional 'ci'")
			}
			b = (slot & 0xFFFF) | ((i32(ct.i_val) & 0x3FFF) << 16) | (ci_flag << 30)
			emit_ins(f, .Glob_Match, ci_idx, b, ins_line)

		// Bound functions & closures
		case "make_bound":
			ft := ac_next(&c)
			if ft.kind != .Ident do return ac_err(&c, ft, "expected function name")
			callee, ok := prog.func_by_name[ft.text]
			if !ok do return ac_err(&c, ft, fmt.tprintf("unknown function '%s'", ft.text))
			emit_ins(f, .Make_Bound, i32(callee.index), 0, ins_line)

		case "make_closure":
			ft := ac_next(&c)
			if ft.kind != .Ident do return ac_err(&c, ft, "expected function name")
			callee, ok := prog.func_by_name[ft.text]
			if !ok do return ac_err(&c, ft, fmt.tprintf("unknown function '%s'", ft.text))
			skip_comma(&c)
			ct := ac_next(&c)
			if ct.kind != .Int || ct.i_val < 0 do return ac_err(&c, ct, "expected capture count")
			emit_ins(f, .Make_Closure, i32(callee.index), i32(ct.i_val), ins_line)

		case "load_capture":
			nt := ac_next(&c)
			if nt.kind != .Int || nt.i_val < 0 do return ac_err(&c, nt, "expected capture index")
			emit_ins(f, .Load_Capture, i32(nt.i_val), 0, ins_line)

		case "run_query":
			return ac_err(&c, tok, "run_query requires a compiled Query_Plan AST and is not supported in .lasm yet")

		case:
			return ac_err(&c, tok, fmt.tprintf("unknown opcode '%s'", op_name))
		}
	}

	// Patch label fixups
	for fx in fixups {
		target, ok := labels[fx.name]
		if !ok {
			return ac_err(&c, fx.tok, fmt.tprintf("undefined label '@%s'", fx.name))
		}
		if fx.in_b do f.code[fx.ip].b = target
		else do f.code[fx.ip].a = target
	}
	if fd.is_test && (len(f.code) == 0 || (f.code[len(f.code) - 1].op != .Ret && f.code[len(f.code) - 1].op != .Ret_Void && f.code[len(f.code) - 1].op != .Missing_Ret)) {
		emit_ins(f, .Ret_Void, 0, 0, fd.line)
	}
	f.has_ref_locals = has_ref
	return ""
}

// Assembles a .lasm source string into a fresh Program arena.
assemble_program :: proc(vm: ^VM, source: string, file: string) -> (prog: ^Program, err: string) {
	prog = new(Program, vm.allocator)
	prog.allocator = vm.allocator
	prog.refs = 1
	_ = virtual.arena_init_growing(&prog.arena)
	old_alloc := context.allocator
	context.allocator = virtual.arena_allocator(&prog.arena)
	defer context.allocator = old_alloc

	fail :: proc(prog: ^Program, msg: string) -> (^Program, string) {
		out := strings.clone(msg, prog.allocator)
		return prog, out
	}

	program_init_builtins(prog)
	asm_init_error_types(prog)

	src_copy := strings.clone(source)
	file_name := strings.clone(file)
	toks, lerr := asm_lex(src_copy, file_name)
	if lerr != "" do return fail(prog, lerr)

	c := Asm_Cursor{toks = toks[:], at = 0, file = file_name}
	type_decls   := make([dynamic]Asm_Type_Decl)
	iface_decls  := make([dynamic]Asm_Type_Decl)
	global_decls := make([dynamic]Asm_Global_Decl)
	extern_decls := make([dynamic]Asm_Extern_Decl)
	func_decls   := make([dynamic]Asm_Func_Decl)
	test_count := 0

	// --- Pass 1: top-level declarations ---
	for ac_peek(&c).kind != .End {
		ac_skip_nl(&c)
		if ac_peek(&c).kind == .End do break
		tok := ac_next(&c)

		if tok.kind == .Directive {
			if tok.text == ".file" {
				st := ac_next(&c)
				if st.kind != .Str do return fail(prog, ac_err(&c, st, "expected string after '.file'"))
				file_name = st.text
				c.file = file_name
			} else {
				return fail(prog, ac_err(&c, tok, fmt.tprintf("unknown top-level directive '%s'", tok.text)))
			}
			continue
		}
		if tok.kind != .Ident {
			return fail(prog, ac_err(&c, tok, fmt.tprintf("expected declaration, got '%s'", tok.text)))
		}

		switch tok.text {
		case "struct", "class":
			nt := ac_next(&c)
			if nt.kind != .Ident do return fail(prog, ac_err(&c, nt, "expected type name"))
			if _, exists := prog.type_by_name[nt.text]; exists {
				return fail(prog, ac_err(&c, nt, fmt.tprintf("duplicate type '%s'", nt.text)))
			}
			body, berr := asm_collect_braced(&c)
			if berr != "" do return fail(prog, berr)
			t := program_add_type(prog, .Struct, nt.text)
			t.is_value = (tok.text == "struct")
			append(&type_decls, Asm_Type_Decl{t = t, body = body})

		case "enum":
			nt := ac_next(&c)
			if nt.kind != .Ident do return fail(prog, ac_err(&c, nt, "expected enum name"))
			if _, exists := prog.type_by_name[nt.text]; exists {
				return fail(prog, ac_err(&c, nt, fmt.tprintf("duplicate type '%s'", nt.text)))
			}
			body, berr := asm_collect_braced(&c)
			if berr != "" do return fail(prog, berr)
			t := program_add_type(prog, .Enum, nt.text)
			ec := Asm_Cursor{toks = body, at = 0, file = file_name}
			next_val: i64 = 0
			for ac_peek(&ec).kind != .End {
				ac_skip_nl(&ec)
				if ac_peek(&ec).kind == .End do break
				mn := ac_next(&ec)
				if mn.kind != .Ident do return fail(prog, ac_err(&ec, mn, "expected enum member name"))
				val := next_val
				if ac_peek(&ec).kind == .Eq {
					ac_next(&ec)
					vt := ac_next(&ec)
					if vt.kind != .Int do return fail(prog, ac_err(&ec, vt, "expected integer enum value"))
					val = vt.i_val
				}
				text, has_text := "", false
				if ac_peek(&ec).kind == .Str do text, has_text = ac_next(&ec).text, true
				enum_add(t, mn.text, val, has_text, text)
				next_val = val + 1
				if ac_peek(&ec).kind == .Comma do ac_next(&ec)
			}

		case "interface":
			nt := ac_next(&c)
			if nt.kind != .Ident do return fail(prog, ac_err(&c, nt, "expected interface name"))
			if _, exists := prog.type_by_name[nt.text]; exists {
				return fail(prog, ac_err(&c, nt, fmt.tprintf("duplicate type '%s'", nt.text)))
			}
			body, berr := asm_collect_braced(&c)
			if berr != "" do return fail(prog, berr)
			t := program_add_type(prog, .Interface, nt.text)
			append(&iface_decls, Asm_Type_Decl{t = t, body = body})

		case "global":
			is_const := false
			if ac_peek(&c).kind == .Ident && ac_peek(&c).text == "const" {
				is_const = true
				ac_next(&c)
			}
			tstart := c.at
			for ac_peek(&c).kind != .End && ac_peek(&c).kind != .Newline do ac_next(&c)
			line_toks := c.toks[tstart:c.at]
			if len(line_toks) < 2 {
				return fail(prog, ac_err(&c, tok, "expected 'global [const] <type> <name>'"))
			}
			name_tok := line_toks[len(line_toks) - 1]
			if name_tok.kind != .Ident do return fail(prog, ac_err(&c, name_tok, "expected global name"))
			if _, dup := prog.global_by_name[name_tok.text]; dup {
				return fail(prog, ac_err(&c, name_tok, fmt.tprintf("duplicate global '%s'", name_tok.text)))
			}
			idx := len(prog.globals)
			append(&prog.globals, Global_Info{name = name_tok.text, is_const = is_const})
			prog.global_by_name[name_tok.text] = idx
			append(&global_decls, Asm_Global_Decl{idx = idx, name = name_tok.text, is_const = is_const, ty_toks = line_toks[:len(line_toks) - 1], line = tok.line})

		case "extern":
			ft := ac_next(&c)
			if ft.kind != .Ident || ft.text != "fn" do return fail(prog, ac_err(&c, ft, "expected 'fn' after 'extern'"))
			nt := ac_next(&c)
			if nt.kind != .Ident do return fail(prog, ac_err(&c, nt, "expected extern function name"))
			entry, found := vm.natives[nt.text]
			if !found {
				return fail(prog, ac_err(&c, nt, fmt.tprintf("unknown native function '%s'", nt.text)))
			}
			params_toks, perr := asm_collect_parens(&c)
			if perr != "" do return fail(prog, perr)
			rstart := c.at
			for ac_peek(&c).kind != .End && ac_peek(&c).kind != .Newline do ac_next(&c)
			// Save sig_toks for Pass 2
			sig := make([dynamic]Asm_Tok)
			for tk in params_toks do append(&sig, tk)
			append(&sig, Asm_Tok{kind = .RParen, text = ")"})
			for tk in c.toks[rstart:c.at] do append(&sig, tk)
			append(&sig, Asm_Tok{kind = .End})

			f := new(Func)
			f.name = nt.text
			f.index = len(prog.funcs)
			f.native = entry.p
			f.native_safe = entry.thread_safe
			f.file = file_name
			append(&prog.funcs, f)
			prog.func_by_name[f.name] = f
			append(&extern_decls, Asm_Extern_Decl{f = f, sig_toks = sig[:], line = tok.line})

		case "fn":
			nt := ac_next(&c)
			if nt.kind != .Ident do return fail(prog, ac_err(&c, nt, "expected function name"))
			if _, dup := prog.func_by_name[nt.text]; dup {
				return fail(prog, ac_err(&c, nt, fmt.tprintf("duplicate function '%s'", nt.text)))
			}
			params_toks, perr := asm_collect_parens(&c)
			if perr != "" do return fail(prog, perr)
			// Copy params with End sentinel
			pt := make([]Asm_Tok, len(params_toks) + 1)
			copy(pt, params_toks)
			pt[len(params_toks)] = Asm_Tok{kind = .End}

			ret_toks: []Asm_Tok
			if ac_peek(&c).kind == .Arrow {
				ac_next(&c)
				rstart := c.at
				for ac_peek(&c).kind != .End && ac_peek(&c).kind != .LBrace &&
				    !(ac_peek(&c).kind == .Ident && (ac_peek(&c).text == "captures" || ac_peek(&c).text == "this")) {
					ac_next(&c)
				}
				rt := make([]Asm_Tok, c.at - rstart + 1)
				copy(rt, c.toks[rstart:c.at])
				rt[c.at - rstart] = Asm_Tok{kind = .End}
				ret_toks = rt
			}
			n_cap := 0
			has_this := false
			for ac_peek(&c).kind == .Ident {
				kw := ac_next(&c)
				if kw.text == "captures" {
					ct := ac_next(&c)
					if ct.kind != .Int || ct.i_val < 0 do return fail(prog, ac_err(&c, ct, "expected capture count"))
					n_cap = int(ct.i_val)
				} else if kw.text == "this" {
					has_this = true
				} else {
					return fail(prog, ac_err(&c, kw, fmt.tprintf("unexpected modifier '%s' in fn header", kw.text)))
				}
			}
			ac_skip_nl(&c)
			body, berr := asm_collect_braced(&c)
			if berr != "" do return fail(prog, berr)
			bt := make([]Asm_Tok, len(body) + 1)
			copy(bt, body)
			bt[len(body)] = Asm_Tok{kind = .End}

			f := new(Func)
			f.name = nt.text
			f.index = len(prog.funcs)
			f.file = file_name
			f.n_captures = n_cap
			f.is_lambda = n_cap > 0
			f.has_this = has_this
			append(&prog.funcs, f)
			prog.func_by_name[f.name] = f
			append(&func_decls, Asm_Func_Decl{
				f = f, name = nt.text, param_toks = pt, ret_toks = ret_toks, body_toks = bt,
				n_captures = n_cap, has_this = has_this, line = tok.line,
			})

		case "test":
			st := ac_next(&c)
			if st.kind != .Str do return fail(prog, ac_err(&c, st, "expected test name string"))
			ac_skip_nl(&c)
			body, berr := asm_collect_braced(&c)
			if berr != "" do return fail(prog, berr)
			bt := make([]Asm_Tok, len(body) + 1)
			copy(bt, body)
			bt[len(body)] = Asm_Tok{kind = .End}

			f := new(Func)
			f.name = fmt.aprintf("__test_%d", test_count)
			test_count += 1
			f.index = len(prog.funcs)
			f.file = file_name
			f.ret = prog.t_void
			append(&prog.funcs, f)
			prog.func_by_name[f.name] = f
			append(&prog.tests, Test_Info{name = st.text, func = f})
			append(&func_decls, Asm_Func_Decl{
				f = f, name = f.name, body_toks = bt, is_test = true, line = tok.line,
			})

		case:
			return fail(prog, ac_err(&c, tok, fmt.tprintf("unexpected top-level token '%s'", tok.text)))
		}
	}

	// --- Pass 2a: struct/class fields & interface members ---
	for td in type_decls {
		bc := Asm_Cursor{toks = td.body, at = 0, file = file_name}
		for ac_peek(&bc).kind != .End {
			ac_skip_nl(&bc)
			if ac_peek(&bc).kind == .End do break
			ft, ferr := asm_parse_type(prog, &bc)
			if ferr != "" do return fail(prog, ferr)
			fn := ac_next(&bc)
			if fn.kind != .Ident do return fail(prog, ac_err(&bc, fn, "expected field name"))
			append(&td.t.fields, Field{name = fn.text, type = ft})
			if ac_peek(&bc).kind == .Comma do ac_next(&bc)
		}
	}
	laid_out := make(map[^Type]bool)
	for td in type_decls do compute_type_layout(td.t, &laid_out)

	for id in iface_decls {
		bc := Asm_Cursor{toks = id.body, at = 0, file = file_name}
		for ac_peek(&bc).kind != .End {
			ac_skip_nl(&bc)
			if ac_peek(&bc).kind == .End do break
			mt, merr := asm_parse_type(prog, &bc)
			if merr != "" do return fail(prog, merr)
			mn := ac_next(&bc)
			if mn.kind != .Ident do return fail(prog, ac_err(&bc, mn, "expected interface member name"))
			if ac_peek(&bc).kind == .LParen {
				ptoks, perr := asm_collect_parens(&bc)
				if perr != "" do return fail(prog, perr)
				pc := Asm_Cursor{toks = ptoks, at = 0, file = file_name}
				params := make([dynamic]^Type)
				for ac_peek(&pc).kind != .End {
					pt, pterr := asm_parse_type(prog, &pc)
					if pterr != "" do return fail(prog, pterr)
					append(&params, pt)
					if ac_peek(&pc).kind == .Ident do ac_next(&pc)
					if ac_peek(&pc).kind == .Comma do ac_next(&pc)
				}
				append(&id.t.methods, Method{name = mn.text, params = params[:], ret = mt})
			} else {
				append(&id.t.fields, Field{name = mn.text, type = mt})
			}
		}
	}

	// --- Pass 2b: globals & extern signatures ---
	for gd in global_decls {
		tt := make([]Asm_Tok, len(gd.ty_toks) + 1)
		copy(tt, gd.ty_toks)
		tt[len(gd.ty_toks)] = Asm_Tok{kind = .End}
		gt, gerr := asm_type_from_toks(prog, tt, file_name)
		if gerr != "" do return fail(prog, gerr)
		prog.globals[gd.idx].type = gt
		if gt.kind == .Struct || gt.kind == .Fixed_Array do compute_type_layout(gt, &laid_out)
	}

	for ed in extern_decls {
		sc := Asm_Cursor{toks = ed.sig_toks, at = 0, file = file_name}
		for ac_peek(&sc).kind != .RParen && ac_peek(&sc).kind != .End {
			pt, perr := asm_parse_type(prog, &sc)
			if perr != "" do return fail(prog, perr)
			append(&ed.f.params, pt)
			if ac_peek(&sc).kind == .Ident do ac_next(&sc)
			if ac_peek(&sc).kind == .Comma do ac_next(&sc)
		}
		if ac_peek(&sc).kind == .RParen do ac_next(&sc)
		if ac_peek(&sc).kind == .Arrow {
			ac_next(&sc)
			rt, rerr := asm_parse_type(prog, &sc)
			if rerr != "" do return fail(prog, rerr)
			ed.f.ret = rt
		} else {
			ed.f.ret = prog.t_void
		}
	}

	// --- Pass 2c: resolve function return types before assembling bodies ---
	for &fd in func_decls {
		if fd.is_test {
			fd.f.ret = prog.t_void
			continue
		}
		if len(fd.ret_toks) > 0 {
			rt, rerr := asm_type_from_toks(prog, fd.ret_toks, file_name)
			if rerr != "" do return fail(prog, rerr)
			fd.f.ret = rt
		} else {
			fd.f.ret = prog.t_void
		}
	}

	// --- Pass 2d: assemble function bodies ---
	for &fd in func_decls {
		ferr := asm_assemble_func(prog, &fd, file_name)
		if ferr != "" do return fail(prog, ferr)
	}

	// Ensure __init exists
	if init_f, ok := prog.func_by_name["__init"]; ok {
		prog.init = init_f
	} else {
		f := new(Func)
		f.name = "__init"
		f.index = len(prog.funcs)
		f.ret = prog.t_void
		f.file = file_name
		append(&f.code, Instr{op = .Ret_Void})
		append(&f.lines, 1)
		append(&prog.funcs, f)
		prog.func_by_name[f.name] = f
		prog.init = f
	}

	append(&prog.files, file_name)
	return prog, ""
}
