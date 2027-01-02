package loki

import "core:strconv"
import "core:strings"
import "core:fmt"
import "core:unicode/utf8"

Tok :: enum u8 {
	EOF,
	Ident, Int, Float, String, Char,

	LParen, RParen, LBrace, RBrace, LBracket, RBracket,
	Comma, Semi, Colon, Dot, DotDot, Question, QuestionDot, QuestionQuestion, At,

	Plus, Minus, Star, Slash, Percent,
	Amp, Pipe, Caret, Tilde, Bang, Shl, Shr,
	Eq, EqEq, NotEq, Lt, LtEq, Gt, GtEq, AndAnd, OrOr,
	PlusEq, MinusEq, StarEq, SlashEq, PercentEq,
	PlusPlus, MinusMinus, Arrow, FatArrow, PipeGt,

	// keywords
	K_Class, K_Struct, K_Interface, K_Extern, K_Null,
	K_If, K_Else, K_Catch, K_While, K_For, K_Return, K_Break, K_Continue,
	K_True, K_False, K_Auto, K_This, K_Is, K_Make,
	K_Enum, K_Union, K_Match, K_Case, K_Default, K_Map, K_Fn, K_Typedef, K_Spawn, K_Import, K_Try,
	K_Const, K_Defer, K_Yield,
}

Token :: struct {
	kind:   Tok,
	text:   string, // identifier text / processed string literal
	line:   int,
	ival:   i64,
	uval:   u64,
	is_u64: bool,   // integer literal > max(i64), fits in u64
	fval:   f64,
}

keyword_kind :: proc(word: string) -> (Tok, bool) {
	switch word {
	case "class":     return .K_Class, true
	case "struct":    return .K_Struct, true
	case "interface": return .K_Interface, true
	case "null":      return .K_Null, true
	case "extern":    return .K_Extern, true
	case "if":        return .K_If, true
	case "else":      return .K_Else, true
	case "catch":     return .K_Catch, true
	case "while":     return .K_While, true
	case "for":       return .K_For, true
	case "return":    return .K_Return, true
	case "break":     return .K_Break, true
	case "continue":  return .K_Continue, true
	case "true":      return .K_True, true
	case "false":     return .K_False, true
	case "auto":      return .K_Auto, true
	case "this":      return .K_This, true
	case "is":        return .K_Is, true
	case "make":      return .K_Make, true
	case "enum":      return .K_Enum, true
	case "union":     return .K_Union, true
	case "map":       return .K_Map, true
	case "fn":        return .K_Fn, true
	case "typedef":   return .K_Typedef, true
	case "spawn":     return .K_Spawn, true
	case "import":    return .K_Import, true
	case "try":       return .K_Try, true
	case "const":     return .K_Const, true
	case "defer":     return .K_Defer, true
	case "yield":     return .K_Yield, true
	case "match":      return .K_Match, true
	case "case":      return .K_Case, true
	case "default":   return .K_Default, true
	}
	return .EOF, false
}

// Tokenizes the whole source. Allocates with context.allocator (the program arena).
tokenize :: proc(src: string, file: string) -> (toks: [dynamic]Token, err: string) {
	i := 0
	line := 1
	n := len(src)

	// Source files are UTF-8, as in Odin.
	if !utf8.valid_string(src) {
		bad_line := 1
		for k := 0; k < n; {
			r, w := utf8.decode_rune_in_string(src[k:])
			if r == utf8.RUNE_ERROR && w <= 1 do break
			if src[k] == '\n' do bad_line += 1
			k += w
		}
		return toks, fmt.aprintf("%s:%d: the file is not valid UTF-8 (save it as UTF-8)", file, bad_line)
	}

	add :: proc(toks: ^[dynamic]Token, k: Tok, line: int) {
		append(toks, Token{kind = k, line = line})
	}

	// Skip optional UTF-8 BOM
	if n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF {
		i = 3
	}

	// Skip optional Unix shebang on line 1 (#!/usr/bin/env loki)
	if i + 1 < n && src[i] == '#' && src[i + 1] == '!' {
		for i < n && src[i] != '\n' do i += 1
	}

	for i < n {
		c := src[i]
		switch {
		case c == '\n':
			line += 1
			i += 1
			continue
		case c == ' ' || c == '\t' || c == '\r':
			i += 1
			continue
		case c == '/' && i + 1 < n && src[i+1] == '/':
			for i < n && src[i] != '\n' do i += 1
			continue
		case c == '/' && i + 1 < n && src[i+1] == '*':
			i += 2
			for i + 1 < n && !(src[i] == '*' && src[i+1] == '/') {
				if src[i] == '\n' do line += 1
				i += 1
			}
			if i + 1 >= n {
				return toks, fmt.aprintf("%s:%d: unterminated block comment", file, line)
			}
			i += 2
			continue
		case is_alpha(c):
			start := i
			for i < n && (is_alpha(src[i]) || is_digit(src[i])) do i += 1
			word := src[start:i]
			if kw, ok := keyword_kind(word); ok {
				append(&toks, Token{kind = kw, text = word, line = line})
			} else {
				append(&toks, Token{kind = .Ident, text = word, line = line})
			}
			continue
		case is_digit(c):
			start := i
			is_float := false
			if c == '0' && i + 1 < n && (src[i+1] == 'x' || src[i+1] == 'X') {
				i += 2
				for i < n && (is_hex(src[i]) || src[i] == '_') do i += 1
			} else if c == '0' && i + 1 < n && (src[i+1] == 'b' || src[i+1] == 'B') {
				i += 2
				for i < n && (src[i] == '0' || src[i] == '1' || src[i] == '_') do i += 1
			} else {
				for i < n && (is_digit(src[i]) || src[i] == '_') do i += 1
				if i + 1 < n && src[i] == '.' && is_digit(src[i+1]) {
					is_float = true
					i += 1
					for i < n && is_digit(src[i]) do i += 1
				}
				if i < n && (src[i] == 'e' || src[i] == 'E') {
					is_float = true
					i += 1
					if i < n && (src[i] == '+' || src[i] == '-') do i += 1
					for i < n && is_digit(src[i]) do i += 1
				}
			}
			text := src[start:i]
			if is_float {
				v, ok := strconv.parse_f64(text)
				if !ok do return toks, fmt.aprintf("%s:%d: bad float literal '%s'", file, line, text)
				append(&toks, Token{kind = .Float, text = text, line = line, fval = v})
			} else {
				v, ok := strconv.parse_i64(text)
				if ok {
					append(&toks, Token{kind = .Int, text = text, line = line, ival = v, uval = u64(v)})
				} else if uv, uok := strconv.parse_u64(text); uok {
					append(&toks, Token{kind = .Int, text = text, line = line, ival = i64(uv), uval = uv, is_u64 = true})
				} else {
					return toks, fmt.aprintf("%s:%d: bad integer literal '%s'", file, line, text)
				}
			}
			continue
		case c == '`':
			// Raw / multiline string literal: verbatim bytes, strips CR in CRLF.
			start_line := line
			i += 1
			b := strings.builder_make()
			for i < n && src[i] != '`' {
				ch := src[i]
				if ch == '\r' && i + 1 < n && src[i + 1] == '\n' {
					i += 1
					continue
				}
				if ch == '\n' do line += 1
				strings.write_byte(&b, ch)
				i += 1
			}
			if i >= n do return toks, fmt.aprintf("%s:%d: unterminated raw string literal", file, start_line)
			i += 1
			append(&toks, Token{kind = .String, text = strings.to_string(b), line = start_line})
			continue
		case c == '"':
			i += 1
			b := strings.builder_make()
			for i < n && src[i] != '"' {
				ch := src[i]
				if ch == '\n' do return toks, fmt.aprintf("%s:%d: newline in string literal", file, line)
				if ch == '\\' {
					r, raw, ok := lex_escape(src, &i)
					if !ok do return toks, fmt.aprintf("%s:%d: bad escape sequence in string literal", file, line)
					if raw {
						strings.write_byte(&b, u8(r)) // \xNN: one raw byte, as in Odin
					} else {
						strings.write_rune(&b, r)
					}
					continue
				}
				strings.write_byte(&b, ch)
				i += 1
			}
			if i >= n do return toks, fmt.aprintf("%s:%d: unterminated string literal", file, line)
			i += 1
			append(&toks, Token{kind = .String, text = strings.to_string(b), line = line})
			continue
		case c == '\'':
			// rune literal: 'a', 'é', '\n', '\u00e9', '\U0001F600'
			i += 1
			if i >= n || src[i] == '\'' || src[i] == '\n' {
				return toks, fmt.aprintf("%s:%d: empty rune literal", file, line)
			}
			r: rune
			if src[i] == '\\' {
				esc, _, ok := lex_escape(src, &i)
				if !ok do return toks, fmt.aprintf("%s:%d: bad escape sequence in rune literal", file, line)
				r = esc
			} else {
				dr, w := utf8.decode_rune_in_string(src[i:])
				r = dr
				i += w
			}
			if i >= n || src[i] != '\'' {
				return toks, fmt.aprintf("%s:%d: a rune literal holds exactly one character (use \"...\" for strings)", file, line)
			}
			i += 1
			append(&toks, Token{kind = .Char, text = "'", line = line, ival = i64(r)})
			continue
		}

		// punctuation
		next: u8 = 0
		if i + 1 < n do next = src[i+1]
		two := true
		kind: Tok
		switch {
		case c == '=' && next == '=': kind = .EqEq
		case c == '!' && next == '=': kind = .NotEq
		case c == '<' && next == '=': kind = .LtEq
		case c == '>' && next == '=': kind = .GtEq
		case c == '<' && next == '<': kind = .Shl
		case c == '>' && next == '>': kind = .Shr
		case c == '&' && next == '&': kind = .AndAnd
		case c == '|' && next == '|': kind = .OrOr
		case c == '+' && next == '=': kind = .PlusEq
		case c == '-' && next == '=': kind = .MinusEq
		case c == '*' && next == '=': kind = .StarEq
		case c == '/' && next == '=': kind = .SlashEq
		case c == '%' && next == '=': kind = .PercentEq
		case c == '+' && next == '+': kind = .PlusPlus
		case c == '-' && next == '-': kind = .MinusMinus
		case c == '-' && next == '>': kind = .Arrow
		case c == '=' && next == '>': kind = .FatArrow
		case c == '|' && next == '>': kind = .PipeGt
		case c == '.' && next == '.': kind = .DotDot
		case c == '?' && next == '.': kind = .QuestionDot
		case c == '?' && next == '?': kind = .QuestionQuestion
		case:
			two = false
			switch c {
			case '(': kind = .LParen
			case ')': kind = .RParen
			case '{': kind = .LBrace
			case '}': kind = .RBrace
			case '[': kind = .LBracket
			case ']': kind = .RBracket
			case ',': kind = .Comma
			case ';': kind = .Semi
			case ':': kind = .Colon
			case '.': kind = .Dot
			case '?': kind = .Question
			case '@': kind = .At
			case '+': kind = .Plus
			case '-': kind = .Minus
			case '*': kind = .Star
			case '/': kind = .Slash
			case '%': kind = .Percent
			case '&': kind = .Amp
			case '|': kind = .Pipe
			case '^': kind = .Caret
			case '~': kind = .Tilde
			case '!': kind = .Bang
			case '=': kind = .Eq
			case '<': kind = .Lt
			case '>': kind = .Gt
			case:
				return toks, fmt.aprintf("%s:%d: unexpected character '%c'", file, line, rune(c))
			}
		}
		add(&toks, kind, line)
		i += 2 if two else 1
	}
	add(&toks, .EOF, line)
	return toks, ""
}

// Reads an escape sequence starting at src[i^] == '\\' and advances past it.
// raw is true for \xNN, which stands for one byte rather than a character.
@(private)
lex_escape :: proc(src: string, i: ^int) -> (r: rune, raw: bool, ok: bool) {
	n := len(src)
	k := i^ + 1
	if k >= n do return 0, false, false
	hex :: proc(src: string, k: int, digits: int) -> (v: rune, ok: bool) {
		if k + digits > len(src) do return 0, false
		for d in 0 ..< digits {
			ch := src[k + d]
			x: rune
			switch {
			case ch >= '0' && ch <= '9': x = rune(ch - '0')
			case ch >= 'a' && ch <= 'f': x = rune(ch - 'a' + 10)
			case ch >= 'A' && ch <= 'F': x = rune(ch - 'A' + 10)
			case: return 0, false
			}
			v = v * 16 + x
		}
		return v, true
	}
	switch src[k] {
	case 'n':  r = '\n'
	case 't':  r = '\t'
	case 'r':  r = '\r'
	case 'a':  r = '\a'
	case 'b':  r = '\b'
	case 'f':  r = '\f'
	case 'v':  r = '\v'
	case '0':  r = 0
	case '\\': r = '\\'
	case '"':  r = '"'
	case '\'': r = '\''
	case 'x':
		v, hok := hex(src, k + 1, 2)
		if !hok do return 0, false, false
		i^ = k + 3
		return v, true, true
	case 'u', 'U':
		digits := 4 if src[k] == 'u' else 8
		v, hok := hex(src, k + 1, digits)
		if !hok || v > utf8.MAX_RUNE || (v >= 0xD800 && v <= 0xDFFF) do return 0, false, false
		i^ = k + 1 + digits
		return v, false, true
	case:
		return 0, false, false
	}
	i^ = k + 1
	return r, false, true
}

is_alpha :: #force_inline proc(c: u8) -> bool { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' }
is_digit :: #force_inline proc(c: u8) -> bool { return c >= '0' && c <= '9' }
is_hex   :: #force_inline proc(c: u8) -> bool { return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') }

tok_name :: proc(k: Tok) -> string {
	#partial switch k {
	case .EOF: return "end of file"
	case .Ident: return "identifier"
	case .Int: return "integer"
	case .Float: return "float"
	case .String: return "string"
	case .Char: return "rune literal"
	case .FatArrow: return "'=>'"
	case .LParen: return "'('"
	case .RParen: return "')'"
	case .LBrace: return "'{'"
	case .RBrace: return "'}'"
	case .LBracket: return "'['"
	case .RBracket: return "']'"
	case .Comma: return "','"
	case .Semi: return "';'"
	case .Colon: return "':'"
	case .Dot: return "'.'"
	case .DotDot: return "'..'"
	case .PipeGt: return "'|>'"
	case .QuestionDot: return "'?.'"
	case .QuestionQuestion: return "'??'"
	case .At: return "'@'"
	case .Eq: return "'='"
	}
	return fmt.tprintf("%v", k)
}
