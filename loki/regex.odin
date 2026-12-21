package loki

// ---------------------------------------------------------------------------
// loki:regex — regular expressions (core:text/regex, zero DLLs, thread-safe)
// ---------------------------------------------------------------------------
//
// `regex.compile(pattern, flags)` validates the pattern and returns a Regex
// value (holding pattern + flags, so it is safely copyable across `spawn`
// workers and needs no manual free). Compiled bytecode is kept in a small
// mutex-guarded process cache so repeated matching in loops is fast.

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:text/regex"
import "core:text/regex/common"
import "core:text/regex/virtual_machine"
import "core:unicode/utf8"

REGEX_MODULE :: `
// loki:regex — regular expressions (PCRE-like, backed by Odin core:text/regex).
//
//     import "loki:regex";
//     regex.Regex re = try regex.compile("([a-z]+)=([0-9]+)", "i");
//     regex.Match m = re.find("HP=42");
//     if (m != null) print(m.groups[1], m.groups[2]);
//
// Flags string characters:
//     i   case-insensitive
//     m   multiline (^ and $ match line starts/ends)
//     u   Unicode rune matching
//     x   ignore unescaped whitespace and # comments

class Match {
    string text;
    int start;          // byte offset, inclusive
    int end;            // byte offset, exclusive
    string[] groups;    // groups[0] is the whole match; groups[1..] are capture groups
}

class Regex {
    string pattern;
    string flags;

    bool     is_match(string text) { return __re_is_match(pattern, flags, text); }
    Match    find(string text) { return __re_find(pattern, flags, text); }
    Match[]  find_all(string text) { return __re_find_all(pattern, flags, text); }
    string   replace(string text, string replacement) { return __re_replace(pattern, flags, text, replacement, false); }
    string   replace_all(string text, string replacement) { return __re_replace(pattern, flags, text, replacement, true); }
    string[] split(string text) { return __re_split(pattern, flags, text); }
}

extern Regex!    compile(string pattern, string flags = "");
extern bool!     is_match(string pattern, string text, string flags = "");
extern Match!    find(string pattern, string text, string flags = "");
extern Match[]!  find_all(string pattern, string text, string flags = "");
extern string!   replace(string pattern, string text, string replacement, string flags = "");
extern string!   replace_all(string pattern, string text, string replacement, string flags = "");
extern string[]! split(string pattern, string text, string flags = "");

extern bool     __re_is_match(string pattern, string flags, string text);
extern Match    __re_find(string pattern, string flags, string text);
extern Match[]  __re_find_all(string pattern, string flags, string text);
extern string   __re_replace(string pattern, string flags, string text, string replacement, bool all);
extern string[] __re_split(string pattern, string flags, string text);
`

@(private)
Regex_Cache_Entry :: struct {
	key: string,
	re:  regex.Regular_Expression,
}

@(private)
regex_cache_mu: sync.Mutex
@(private)
regex_cache: [dynamic]Regex_Cache_Entry
@(private)
REGEX_CACHE_MAX :: 64

@(private)
parse_regex_flags :: proc(s: string) -> (flags: regex.Flags, bad: rune, ok: bool) {
	for r in s {
		switch r {
		case 'i': flags += {.Case_Insensitive}
		case 'm': flags += {.Multiline}
		case 'u': flags += {.Unicode}
		case 'x': flags += {.Ignore_Whitespace}
		case: return {}, r, false
		}
	}
	return flags, 0, true
}

@(private)
compile_or_get_regex :: proc(pattern, flag_str: string) -> (re: regex.Regular_Expression, err_msg: string, ok: bool) {
	flags, bad, fok := parse_regex_flags(flag_str)
	if !fok {
		return {}, fmt.tprintf("regex: unknown flag '%r' (expected i, m, u, x)", bad), false
	}

	key := fmt.tprintf("%s\x00%s", flag_str, pattern)
	sync.mutex_lock(&regex_cache_mu)
	defer sync.mutex_unlock(&regex_cache_mu)

	for entry in regex_cache {
		if entry.key == key do return entry.re, "", true
	}

	compiled, rerr := regex.create(pattern, flags, runtime_heap_allocator())
	if rerr != nil {
		return {}, fmt.tprintf("regex: invalid pattern \"%s\": %v", pattern, rerr), false
	}
	if len(regex_cache) >= REGEX_CACHE_MAX {
		// Evict the oldest entry only if we exceed cache capacity; keep heap clean.
		old := regex_cache[0]
		delete(old.key, runtime_heap_allocator())
		regex.destroy(old.re, runtime_heap_allocator())
		ordered_remove(&regex_cache, 0)
	}
	append(&regex_cache, Regex_Cache_Entry{
		key = strings.clone(key, runtime_heap_allocator()),
		re  = compiled,
	})
	return compiled, "", true
}

@(private)
runtime_heap_allocator :: proc() -> runtime.Allocator {
	return runtime.heap_allocator()
}

@(private)
make_match_value :: proc(vm: ^VM, cap: regex.Capture) -> Value {
	m := vm_new_struct(vm, "regex.Match")
	if len(cap.groups) > 0 {
		struct_set(m, "text", make_string(cap.groups[0]))
		struct_set(m, "start", val_int(i64(cap.pos[0][0])))
		struct_set(m, "end", val_int(i64(cap.pos[0][1])))
	}
	items := make([]Value, len(cap.groups), context.temp_allocator)
	for g, i in cap.groups do items[i] = make_string(g)
	struct_set(m, "groups", vm_new_slice(vm, "string", items))
	return m
}

// The first match at `offset` or later. Unlike matching text[offset:], this
// lets ^ and \b see what comes before. An empty match inside a character is
// skipped, so cutting the text at a match never breaks one.
@(private)
re_match_from :: proc(re: regex.Regular_Expression, text: string, offset: int) -> (cap: regex.Capture, ok: bool) {
	context.allocator = context.temp_allocator
	at := offset
	for {
		m := virtual_machine.create(re.program, text)
		m.class_data = re.class_data
		m.string_pointer = at
		if at > 0 {
			if .Unicode in re.flags {
				m.current_rune, _ = utf8.decode_last_rune_in_string(text[:at])
			} else {
				m.current_rune = rune(text[at - 1])
			}
			m.last_rune = m.current_rune
		}
		saved: ^[2 * common.MAX_CAPTURE_GROUPS]int
		// At the end there is no byte to look at; only this mode checks that.
		if .Unicode in re.flags || at == len(text) {
			saved, ok = virtual_machine.run(&m, true)
		} else {
			saved, ok = virtual_machine.run(&m, false)
		}
		if !ok || saved == nil do return {}, ok

		if s, e := saved[0], saved[1]; s == e && !on_char_boundary(text, s) {
			at = s + 1
			for !on_char_boundary(text, at) do at += 1
			continue
		}
		groups := make([dynamic]string)
		pos := make([dynamic][2]int)
		for i := 0; i < len(saved); i += 2 {
			a, b := saved[i], saved[i + 1]
			if a == -1 || b == -1 do continue
			append(&groups, text[a:b])
			append(&pos, [2]int{a, b})
		}
		return {pos = pos[:], groups = groups[:]}, true
	}
}

// False between the bytes of one UTF-8 character. Bytes that aren't UTF-8
// count as a character each.
@(private)
on_char_boundary :: proc(text: string, at: int) -> bool {
	if at <= 0 || at >= len(text) || text[at] & 0xC0 != 0x80 do return true
	for start := at - 1; start >= max(0, at - 3); start -= 1 {
		if text[start] & 0xC0 == 0x80 do continue
		_, w := utf8.decode_rune_in_string(text[start:])
		return start + w <= at
	}
	return true
}

@(private)
re_exec_find_all :: proc(re: regex.Regular_Expression, text: string) -> [dynamic]regex.Capture {
	out := make([dynamic]regex.Capture, context.temp_allocator)
	offset := 0
	for offset <= len(text) {
		cap, matched := re_match_from(re, text, offset)
		if !matched || len(cap.pos) == 0 do break
		append(&out, cap)
		offset = cap.pos[0][1]
		if cap.pos[0][0] == offset {
			// An empty match: go on after the next character, or it would be found again.
			offset += 1
			for !on_char_boundary(text, offset) do offset += 1
		}
	}
	return out
}

@(private)
write_replacement :: proc(b: ^strings.Builder, repl: string, cap: regex.Capture) {
	i := 0
	for i < len(repl) {
		if repl[i] == '$' && i + 1 < len(repl) {
			nxt := repl[i + 1]
			if nxt == '$' {
				strings.write_byte(b, '$')
				i += 2
				continue
			}
			if nxt >= '0' && nxt <= '9' {
				idx := int(nxt - '0')
				if idx < len(cap.groups) do strings.write_string(b, cap.groups[idx])
				i += 2
				continue
			}
		}
		strings.write_byte(b, repl[i])
		i += 1
	}
}

@(private)
re_do_replace :: proc(re: regex.Regular_Expression, text, repl: string, all: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	if !all {
		cap, matched := re_match_from(re, text, 0)
		if !matched || len(cap.pos) == 0 do return text
		strings.write_string(&b, text[:cap.pos[0][0]])
		write_replacement(&b, repl, cap)
		strings.write_string(&b, text[cap.pos[0][1]:])
		return strings.to_string(b)
	}
	matches := re_exec_find_all(re, text)
	if len(matches) == 0 do return text
	prev := 0
	for cap in matches {
		s, e := cap.pos[0][0], cap.pos[0][1]
		strings.write_string(&b, text[prev:s])
		write_replacement(&b, repl, cap)
		prev = e
	}
	strings.write_string(&b, text[prev:])
	return strings.to_string(b)
}

@(private)
re_do_split :: proc(vm: ^VM, re: regex.Regular_Expression, text: string) -> Value {
	matches := re_exec_find_all(re, text)
	parts := make([dynamic]Value, 0, len(matches) + 1, context.temp_allocator)
	prev := 0
	for cap in matches {
		s, e := cap.pos[0][0], cap.pos[0][1]
		append(&parts, make_string(text[prev:s]))
		prev = e
	}
	append(&parts, make_string(text[prev:]))
	return vm_new_slice(vm, "string", parts[:])
}

@(private)
register_regex :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:regex", REGEX_MODULE)

	vm_bind(vm, "regex.compile", proc(vm: ^VM, a: []Value) -> Value {
		pat, fl := str_view(a[0]), str_view(a[1])
		_, err, ok := compile_or_get_regex(pat, fl)
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		v := vm_new_struct(vm, "regex.Regex")
		struct_set(v, "pattern", make_string(pat))
		struct_set(v, "flags", make_string(fl))
		return v
	})

	vm_bind(vm, "regex.is_match", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[2]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		_, matched := regex.match(re, str_view(a[1]), context.temp_allocator, context.temp_allocator)
		return val_bool(matched)
	})

	vm_bind(vm, "regex.find", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[2]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		cap, matched := re_match_from(re, str_view(a[1]), 0)
		if !matched do return {}
		return make_match_value(vm, cap)
	})

	vm_bind(vm, "regex.find_all", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[2]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		ms := re_exec_find_all(re, str_view(a[1]))
		items := make([]Value, len(ms), context.temp_allocator)
		for cap, i in ms do items[i] = make_match_value(vm, cap)
		return vm_new_slice(vm, "regex.Match", items)
	})

	vm_bind(vm, "regex.replace", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[3]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		return make_string(re_do_replace(re, str_view(a[1]), str_view(a[2]), false))
	})

	vm_bind(vm, "regex.replace_all", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[3]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		return make_string(re_do_replace(re, str_view(a[1]), str_view(a[2]), true))
	})

	vm_bind(vm, "regex.split", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[2]))
		if !ok do return vm_fail(vm, .Invalid, "%s", err)
		return re_do_split(vm, re, str_view(a[1]))
	})

	// Internal method bindings (already validated at compile(), or handle manual struct literals safely)
	vm_bind(vm, "regex.__re_is_match", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[1]))
		if !ok { vm_raise(vm, "%s", err); return {} }
		_, matched := regex.match(re, str_view(a[2]), context.temp_allocator, context.temp_allocator)
		return val_bool(matched)
	})

	vm_bind(vm, "regex.__re_find", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[1]))
		if !ok { vm_raise(vm, "%s", err); return {} }
		cap, matched := re_match_from(re, str_view(a[2]), 0)
		if !matched do return {}
		return make_match_value(vm, cap)
	})

	vm_bind(vm, "regex.__re_find_all", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[1]))
		if !ok { vm_raise(vm, "%s", err); return {} }
		ms := re_exec_find_all(re, str_view(a[2]))
		items := make([]Value, len(ms), context.temp_allocator)
		for cap, i in ms do items[i] = make_match_value(vm, cap)
		return vm_new_slice(vm, "regex.Match", items)
	})

	vm_bind(vm, "regex.__re_replace", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[1]))
		if !ok { vm_raise(vm, "%s", err); return {} }
		return make_string(re_do_replace(re, str_view(a[2]), str_view(a[3]), a[4].b))
	})

	vm_bind(vm, "regex.__re_split", proc(vm: ^VM, a: []Value) -> Value {
		re, err, ok := compile_or_get_regex(str_view(a[0]), str_view(a[1]))
		if !ok { vm_raise(vm, "%s", err); return {} }
		return re_do_split(vm, re, str_view(a[2]))
	})
}
