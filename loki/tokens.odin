package loki

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

// ---------------------------------------------------------------------------
// loki:tokens - a tokenizer for any small language, told by rules what it is like
// ---------------------------------------------------------------------------
//
// It loses nothing: a token knows where it stands, and what is between two tokens is
// only space. loki -format (format.odin) is built on that. The language itself keeps
// its own lexer (lexer.odin), which is faster and drops what the compiler has no use for.

TOKENS_MODULE :: `
// loki:tokens - cuts text into words, numbers, symbols: the first half of any small language.
//
//     import "loki:tokens";
//     tokens.Rules rules = tokens.rules(["let", "if"], ["==", "<=", "=", "+", "(", ")"]);
//     for (tokens.Token t : try tokens.scan("let x = 1 + 2", rules)) print(t.kind, t.text);
//
//     tokens.Reader r = try tokens.read("let x = 1", rules);
//     try r.expect("let");
//     string name = (try r.word()).text;

enum Kind { End, Word, Keyword, Int, Float, Text, Symbol, Comment, Newline }

struct Token {
    Kind   kind;
    string text;            // as it is written, with its quotes
    string value;           // of a Text: what it says, without quotes and escapes. Else the same as text
    int    whole;           // of an Int
    float  number;          // of an Int or a Float
    int    start, end;      // its bytes in the source: from, and up to but without
    int    line, column;    // both from 1; a column is a character
}

class Rules {
    string[] keywords;      // the words that come as .Keyword
    string[] symbols;       // like "==" and "="; the longest that fits is taken. None: each sign by itself
    string[] line_comments; // what starts one: "//", "#", "--"
    string[] block_comments;// what starts and ends one, in turn: "/*", "*/"
    bool     nested;        // block comments may hold others
    string   quotes;        // each of these signs starts a text on one line, with escapes like \n
    bool     doubled;       // in a text the quote written twice stands for one, and \ is only a \
    string   raw_quotes;    // the same for texts of several lines, where nothing is an escape
    string   word_start;    // signs that a word may start with too, like "$". Letters and _ always may
    string   word_more;     // signs that may come later in a word, like "-" or "?"
    bool     any_case;      // keywords in capitals or not
    bool     comments;      // true: they come as tokens
    bool     newlines;      // true: the end of a line that has something on it comes as a token
}

// Like C, JavaScript and Loki. Change what is different: rules([...]) with { line_comments = ["#"] }
Rules rules(string[] keywords = [], string[] symbols = []) {
    return Rules{
        .keywords = keywords, .symbols = symbols, .line_comments = ["//"], .block_comments = ["/*", "*/"],
        .quotes = "\"'", .raw_quotes = "\x60", .word_start = "", .word_more = ""
    };
}

// The tokens, with an .End behind them. An error starts with where it is: "3:14: ..."
extern Token[]! scan(string source, Rules rules);

Reader! read(string source, Rules rules) { return Reader{.all = try scan(source, rules)}; }

// Goes through the tokens one by one, as a parser does. Texts never count as a word or symbol.
class Reader {
    Token[] all;
    int at;

    Token peek(int ahead = 0) { return all[imin(at + ahead, all.len - 1)]; }
    Token next() { Token t = peek(); if (at < all.len - 1) at++; return t; }
    bool  done() { return peek().kind == .End; }

    // Whether the next one is written like this: a word or a symbol
    bool  sees(string text) { Token t = peek(); return t.text == text && t.kind != .Text && t.kind != .End && t.kind != .Comment; }
    // Takes it if so
    bool  accept(string text) { if (!sees(text)) return false; at++; return true; }

    Token! expect(string text) { return sees(text) ? next() : fail("expected '" + text + "'"); }
    Token! take(Kind kind) { return peek().kind == kind ? next() : fail(format("expected {}", kind)); }
    Token! word() { return peek().kind == .Word ? next() : fail("expected a name"); }

    // An error that says where: "3:14: expected ')', not 'x'"
    Token! fail(string what) {
        Token t = peek();
        string found = t.kind == .End ? "the end" : t.kind == .Newline ? "the end of the line" : "'" + t.text + "'";
        return error(.Invalid, format("{}:{}: {}, not {}", t.line, t.column, what, found));
    }
}
`

Token_Kind :: enum u8 { End, Word, Keyword, Int, Float, Text, Symbol, Comment, Newline }

Token_Rules :: struct {
	keywords, symbols, line_comments, block_comments: []string,
	quotes, raw_quotes, word_start, word_more: string,
	nested, doubled, any_case, comments, newlines: bool,
}

Plain_Token :: struct {
	kind:         Token_Kind,
	text, value:  string, // value may be made with context.allocator; the rest is a part of the source
	whole:        i64,
	number:       f64,
	start, end:   int,
	line, column: int,
}

// Everything it makes comes from context.allocator.
scan_tokens :: proc(src: string, rules: Token_Rules) -> (out: [dynamic]Plain_Token, err: string) {
	at_sign :: proc(src: string, i: int) -> (r: rune, w: int) {
		if i >= len(src) do return 0, 0
		return utf8.decode_rune_in_string(src[i:])
	}
	has :: proc(signs: string, r: rune) -> bool { return strings.index_rune(signs, r) >= 0 }
	starts_word :: proc(rules: ^Token_Rules, r: rune) -> bool { return r == '_' || unicode.is_letter(r) || has(rules.word_start, r) }

	rules := rules
	symbols := slice.clone(rules.symbols)
	slice.stable_sort_by(symbols, proc(a, b: string) -> bool { return len(a) > len(b) })

	n := len(src)
	i, line, line_start := 0, 1, 0
	if strings.has_prefix(src, "\uFEFF") do i, line_start = 3, 3

	add :: proc(out: ^[dynamic]Plain_Token, src: string, kind: Token_Kind, start, end, line, line_start: int) -> ^Plain_Token {
		text := src[start:end]
		append(out, Plain_Token{
			kind = kind, text = text, value = text, start = start, end = end,
			line = line, column = utf8.rune_count_in_string(src[line_start:start]) + 1,
		})
		return &out[len(out) - 1]
	}
	fail :: proc(src: string, at, line, line_start: int, what: string) -> string {
		return fmt.aprintf("%d:%d: %s", line, utf8.rune_count_in_string(src[line_start:at]) + 1, what)
	}

	scan: for i < n {
		c := src[i]
		if c == '\n' {
			if rules.newlines && len(out) > 0 && out[len(out) - 1].kind != .Newline do add(&out, src, .Newline, i, i + 1, line, line_start)
			i += 1
			line += 1
			line_start = i
			continue
		}
		if c == ' ' || c == '\t' || c == '\r' {
			i += 1
			continue
		}
		start := i
		start_line, start_of_line := line, line_start

		// Comments
		for mark in rules.line_comments do if mark != "" && strings.has_prefix(src[i:], mark) {
			for i < n && src[i] != '\n' do i += 1
			if rules.comments {
				end := i
				if end > start && src[end - 1] == '\r' do end -= 1
				add(&out, src, .Comment, start, end, line, line_start)
			}
			continue scan
		}
		for k := 0; k + 1 < len(rules.block_comments); k += 2 {
			open, close := rules.block_comments[k], rules.block_comments[k + 1]
			if open == "" || close == "" || !strings.has_prefix(src[i:], open) do continue
			i += len(open)
			depth := 1
			for depth > 0 {
				switch {
				case i >= n:
					return out, fail(src, start, start_line, start_of_line, "this comment never ends")
				case strings.has_prefix(src[i:], close):
					depth -= 1
					i += len(close)
				case rules.nested && strings.has_prefix(src[i:], open):
					depth += 1
					i += len(open)
				case:
					if src[i] == '\n' {
						line += 1
						line_start = i + 1
					}
					i += 1
				}
			}
			if rules.comments do add(&out, src, .Comment, start, i, start_line, start_of_line)
			continue scan
		}

		r, w := at_sign(src, i)
		switch {
		case starts_word(&rules, r):
			for i < n {
				r, w = at_sign(src, i)
				if i > start && !starts_word(&rules, r) && !unicode.is_digit(r) && !has(rules.word_more, r) do break
				i += w
			}
			t := add(&out, src, .Word, start, i, line, line_start)
			for word in rules.keywords do if word == t.text || rules.any_case && strings.equal_fold(word, t.text) {
				t.kind = .Keyword
				break
			}
			continue

		case is_digit(c):
			kind := Token_Kind.Int
			if c == '0' && i + 2 < n && (src[i + 1] == 'x' || src[i + 1] == 'X') && is_hex(src[i + 2]) {
				i += 2
				for i < n && (is_hex(src[i]) || src[i] == '_') do i += 1
			} else if c == '0' && i + 2 < n && (src[i + 1] == 'b' || src[i + 1] == 'B') && (src[i + 2] == '0' || src[i + 2] == '1') {
				i += 2
				for i < n && (src[i] == '0' || src[i] == '1' || src[i] == '_') do i += 1
			} else {
				for i < n && (is_digit(src[i]) || src[i] == '_') do i += 1
				if i + 1 < n && src[i] == '.' && is_digit(src[i + 1]) {
					kind = .Float
					i += 1
					for i < n && (is_digit(src[i]) || src[i] == '_') do i += 1
				}
				if i < n && (src[i] == 'e' || src[i] == 'E') {
					k := i + 1
					if k < n && (src[k] == '+' || src[k] == '-') do k += 1
					if k < n && is_digit(src[k]) {
						kind = .Float
						for i = k; i < n && is_digit(src[i]); do i += 1
					}
				}
			}
			t := add(&out, src, kind, start, i, line, line_start)
			ok: bool
			if kind == .Int {
				t.whole, ok = strconv.parse_i64(strings.to_lower(t.text))
				t.number = f64(t.whole)
				if !ok { // one that only fits without a sign
					big: u64
					big, ok = strconv.parse_u64(strings.to_lower(t.text))
					t.whole, t.number = i64(big), f64(big)
				}
			} else {
				digits, _ := strings.remove_all(t.text, "_")
				t.number, ok = strconv.parse_f64(digits)
			}
			if !ok do return out, fail(src, start, start_line, start_of_line, fmt.tprintf("the number %s is too big", src[start:i]))
			continue

		case has(rules.quotes, r), has(rules.raw_quotes, r):
			raw := !has(rules.quotes, r)
			quote := src[i:i + w]
			b := strings.builder_make()
			i += w
			for {
				if i >= n || src[i] == '\n' && !raw do return out, fail(src, start, start_line, start_of_line, "this text never ends")
				if strings.has_prefix(src[i:], quote) {
					i += w
					if !rules.doubled || !strings.has_prefix(src[i:], quote) do break
					strings.write_string(&b, quote)
					i += w
					continue
				}
				if src[i] == '\\' && !raw && !rules.doubled {
					// A mini language may have other quotes than ": those are escaped the same way
					if strings.has_prefix(src[i + 1:], quote) {
						strings.write_string(&b, quote)
						i += 1 + w
						continue
					}
					sign, one_byte, ok := lex_escape(src, &i)
					if !ok do return out, fail(src, i, line, line_start, "this isn't an escape: write \\\\ for a \\")
					if one_byte do strings.write_byte(&b, u8(sign))
					else do strings.write_rune(&b, sign)
					continue
				}
				if src[i] == '\n' {
					line += 1
					line_start = i + 1
				}
				if !(src[i] == '\r' && i + 1 < n && src[i + 1] == '\n') do strings.write_byte(&b, src[i])
				i += 1
			}
			t := add(&out, src, .Text, start, i, start_line, start_of_line)
			t.value = strings.to_string(b)
			continue
		}

		if len(symbols) == 0 {
			i += w
		} else {
			for s in symbols do if s != "" && strings.has_prefix(src[i:], s) {
				i += len(s)
				break
			}
			if i == start do return out, fail(src, start, line, line_start, fmt.tprintf("'%s' means nothing here", src[i:i + w]))
		}
		add(&out, src, .Symbol, start, i, line, line_start)
	}
	add(&out, src, .End, n, n, line, line_start)
	return out, ""
}

@(private)
register_tokens :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:tokens", TOKENS_MODULE)

	vm_bind(vm, "tokens.scan", proc(vm: ^VM, a: []Value) -> Value {
		context.allocator = context.temp_allocator
		if a[1].kind == .Nil do return vm_fail(vm, .Invalid, "tokens.scan needs rules: tokens.rules() makes some")
		texts :: proc(v: Value, name: string) -> []string {
			field, _ := struct_field(v, name)
			items := as_slice(field)
			out := make([]string, len(items))
			for item, i in items do out[i] = str_view(item)
			return out
		}
		text :: proc(v: Value, name: string) -> string {
			field, _ := struct_field(v, name)
			return str_view(field)
		}
		yes :: proc(v: Value, name: string) -> bool {
			field, _ := struct_field(v, name)
			return as_bool(field)
		}
		r := a[1]
		all, err := scan_tokens(str_view(a[0]), Token_Rules{
			keywords       = texts(r, "keywords"),
			symbols        = texts(r, "symbols"),
			line_comments  = texts(r, "line_comments"),
			block_comments = texts(r, "block_comments"),
			quotes         = text(r, "quotes"),
			raw_quotes     = text(r, "raw_quotes"),
			word_start     = text(r, "word_start"),
			word_more      = text(r, "word_more"),
			nested         = yes(r, "nested"),
			doubled        = yes(r, "doubled"),
			any_case       = yes(r, "any_case"),
			comments       = yes(r, "comments"),
			newlines       = yes(r, "newlines"),
		})
		if err != "" do return vm_fail(vm, .Invalid, "%s", err)
		items := make([]Value, len(all))
		for t, i in all {
			v := vm_new_struct(vm, "tokens.Token")
			struct_set(v, "kind", val_int(i64(t.kind)))
			struct_set(v, "text", vm_string(vm, t.text))
			struct_set(v, "value", vm_string(vm, t.value))
			struct_set(v, "whole", val_int(t.whole))
			struct_set(v, "number", val_float(t.number))
			struct_set(v, "start", val_int(i64(t.start)))
			struct_set(v, "end", val_int(i64(t.end)))
			struct_set(v, "line", val_int(i64(t.line)))
			struct_set(v, "column", val_int(i64(t.column)))
			items[i] = v
		}
		return vm_new_slice(vm, "tokens.Token", items)
	})
}
