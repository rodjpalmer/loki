// loki/repl — Python-style interactive REPL for Loki.
//
// Builds on Loki's hot reload (`vm_load(..., keep_globals = true)`): live
// globals survive across every prompt, imports and declarations accumulate in
// the session, bare expressions auto-print (including `T!` results), and
// compile errors leave the session untouched.
package loki_repl

import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import loki ".."
import loki_term "../term"

Decl_Item :: struct {
	name: string, // declared type/func/global name if identifiable (for redefinition replacement)
	code: string,
}

Session :: struct {
	vm:         ^loki.VM,
	file:       string,
	imports:    [dynamic]string,
	decls:      [dynamic]Decl_Item,
	history:    [dynamic]string,
	use_color:  bool,
	is_tty:     bool,
}

@(private)
session_destroy :: proc(s: ^Session) {
	for imp in s.imports do delete(imp)
	delete(s.imports)
	for d in s.decls {
		delete(d.name)
		delete(d.code)
	}
	delete(s.decls)
	for h in s.history do delete(h)
	delete(s.history)
}

// Starts an interactive REPL on `vm`. If `initial_file` and `initial_source`
// are provided (e.g. `loki -i script.loki`), they are loaded into the
// session first so all its imports, types, functions, and live globals are
// available at the prompt.
run :: proc(vm: ^loki.VM, banner := "Loki REPL", initial_file := "", initial_source := "") -> int {
	loki_term.init_console()

	s := Session{
		vm        = vm,
		file      = initial_file if initial_file != "" else "<repl>",
		use_color = loki_term.colors_active(),
		is_tty    = loki_term.is_tty(),
	}
	defer session_destroy(&s)

	if initial_source != "" {
		split_and_seed(&s, initial_source)
		// Ensure VM is loaded with the seeded source (if caller hasn't already)
		if !loki.vm_load(vm, build_source(&s, ""), s.file, keep_globals = true) {
			print_err(&s, loki.vm_error(vm))
			return 1
		}
	} else {
		// Load an empty program so built-ins/prelude are live immediately.
		_ = loki.vm_load(vm, "", s.file, keep_globals = false)
	}

	if s.is_tty {
		if s.use_color {
			fmt.printf("\x1b[1;32m%s\x1b[0m  \x1b[90m(type :help for commands, :quit or Ctrl+D to exit)\x1b[0m\n", banner)
		} else {
			fmt.printf("%s  (type :help for commands, :quit or Ctrl+D to exit)\n", banner)
		}
	}

	buf := strings.builder_make()
	defer strings.builder_destroy(&buf)

	for {
		continuation := strings.builder_len(buf) > 0
		prompt := "  ... " if continuation else "loki> "
		line, status := read_prompt(&s, prompt, continuation)
		switch status {
		case .EOF:
			if s.is_tty do fmt.println()
			return 0
		case .Cancel:
			strings.builder_reset(&buf)
			if s.is_tty do fmt.println("^C")
			continue
		case .Line:
		}

		if !continuation {
			trimmed := strings.trim_space(line)
			if trimmed == "" do continue
			if strings.has_prefix(trimmed, ":") {
				add_history(&s, trimmed)
				if handle_command(&s, trimmed) do return 0
				continue
			}
		}

		if strings.builder_len(buf) > 0 do strings.write_byte(&buf, '\n')
		strings.write_string(&buf, line)

		full := strings.trim_space(strings.to_string(buf))
		if full == "" {
			strings.builder_reset(&buf)
			continue
		}
		if needs_more_input(full) do continue

		add_history(&s, full)
		eval_input(&s, full)
		strings.builder_reset(&buf)
	}
}

// --- Session source assembly -------------------------------------------------

@(private)
build_source :: proc(s: ^Session, extra: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for imp in s.imports {
		strings.write_string(&b, imp)
		strings.write_byte(&b, '\n')
	}
	for d in s.decls {
		strings.write_string(&b, d.code)
		strings.write_byte(&b, '\n')
	}
	if extra != "" {
		strings.write_string(&b, extra)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

@(private)
strip_bom_and_shebang :: proc(src: string) -> string {
	out := src
	if len(out) >= 3 && out[0] == 0xEF && out[1] == 0xBB && out[2] == 0xBF {
		out = out[3:]
	}
	if strings.has_prefix(out, "#!") {
		if nl := strings.index_byte(out, '\n'); nl >= 0 {
			out = out[nl + 1:]
		} else {
			out = ""
		}
	}
	return out
}

// Splits a full script into top-level `import` lines and remaining declarations.
@(private)
split_and_seed :: proc(s: ^Session, raw_src: string) {
	src := strip_bom_and_shebang(raw_src)
	rest_b := strings.builder_make(context.temp_allocator)
	it := src
	for line in strings.split_lines_iterator(&it) {
		t := strings.trim_space(line)
		if is_import_line(t) {
			imp := ensure_semi(t)
			if !has_import(s, imp) {
				append(&s.imports, strings.clone(imp))
			}
		} else {
			strings.write_string(&rest_b, line)
			strings.write_byte(&rest_b, '\n')
		}
	}
	body := strings.trim_space(strings.to_string(rest_b))
	if body != "" {
		append(&s.decls, Decl_Item{name = "", code = strings.clone(body)})
	}
}

@(private)
has_import :: proc(s: ^Session, imp: string) -> bool {
	for x in s.imports {
		if x == imp do return true
	}
	return false
}

@(private)
is_import_line :: proc(t: string) -> bool {
	return strings.has_prefix(t, "import ") || strings.has_prefix(t, "import\t") || strings.has_prefix(t, "import\"")
}

@(private)
ensure_semi :: proc(t: string) -> string {
	s := strings.trim_space(t)
	if s == "" || strings.has_suffix(s, ";") || strings.has_suffix(s, "}") do return s
	return strings.concatenate({s, ";"}, context.temp_allocator)
}

@(private)
first_word :: proc(s: string) -> string {
	t := strings.trim_space(s)
	i := 0
	for i < len(t) {
		c := t[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '!'
		if !ok do break
		i += 1
	}
	return t[:i]
}

@(private)
is_stmt_keyword :: proc(w: string) -> bool {
	switch w {
	case "if", "while", "for", "switch", "switch!", "defer", "return", "break", "continue":
		return true
	}
	return false
}

@(private)
is_top_decl_keyword :: proc(w: string) -> bool {
	switch w {
	case "class", "struct", "interface", "enum", "typedef", "signature", "extern", "const", "test":
		return true
	}
	return false
}

// alias Name = Type;   (`alias` alone can be a variable)
@(private)
is_alias_decl :: proc(t: string) -> bool {
	if first_word(t) != "alias" do return false
	rest := strings.trim_space(t[len("alias"):])
	name := first_word(rest)
	return name != "" && strings.has_prefix(strings.trim_space(rest[len(name):]), "=")
}

// Extracts the declared identifier from `struct Foo ...`, `int foo(...) { ... }`,
// or `int x = 10;`, returning "" if not clearly a single named declaration.
@(private)
extract_decl_name :: proc(code: string) -> (name: string, rhs: string, is_var_init: bool) {
	t := strings.trim_space(code)
	w := first_word(t)
	if w == "class" || w == "struct" || w == "interface" || w == "enum" {
		rest := strings.trim_space(t[len(w):])
		return first_word(rest), "", false
	}
	if w == "typedef" || w == "extern" || w == "test" do return "", "", false
	if is_alias_decl(t) do return first_word(strings.trim_space(t[len("alias"):])), "", false
	if w == "signature" {
		// the word before the parameters, or before <T>(
		head := ""
		depth := 0
		for i := len(t) - 1; i >= 0; i -= 1 { // the '(' that belongs to the last ')'
			if t[i] == ')' do depth += 1
			if t[i] != '(' do continue
			depth -= 1
			if depth == 0 {
				head = t[:i]
				break
			}
		}
		head = strings.trim_space(head)
		if strings.has_suffix(head, ">") do head = strings.trim_space(head[:max(strings.last_index_byte(head, '<'), 0)])
		return head[strings.last_index_any(head, " \t\n]>)!") + 1:], "", false
	}

	// Strip optional leading `const`
	body := t
	if w == "const" do body = strings.trim_space(t[len(w):])

	// Find top-level '=' or '(' or '{'
	depth := 0
	eq_pos := -1
	paren_pos := -1
	brace_pos := -1
	for i := 0; i < len(body); i += 1 {
		c := body[i]
		switch c {
		case '"', '\'', '`':
			q := c
			i += 1
			for i < len(body) && body[i] != q {
				if q != '`' && body[i] == '\\' do i += 1
				i += 1
			}
		case '[', '<': depth += 1
		case ']', '>': if depth > 0 do depth -= 1
		case '(':
			if depth == 0 && paren_pos < 0 && eq_pos < 0 do paren_pos = i
			depth += 1
		case ')': if depth > 0 do depth -= 1
		case '{':
			if depth == 0 && brace_pos < 0 do brace_pos = i
			depth += 1
		case '}': if depth > 0 do depth -= 1
		case '=':
			if depth == 0 && eq_pos < 0 {
				if i + 1 < len(body) && body[i + 1] == '=' {
					i += 1
				} else if i > 0 && (body[i - 1] == '!' || body[i - 1] == '<' || body[i - 1] == '>' || body[i - 1] == '+' || body[i - 1] == '-' || body[i - 1] == '*' || body[i - 1] == '/') {
					// compound or comparison
				} else {
					eq_pos = i
				}
			}
		}
	}

	// Function declaration: `<type> <name>(...) { ... }`
	if paren_pos > 0 && brace_pos > paren_pos && strings.has_suffix(body, "}") && eq_pos < 0 {
		head := strings.trim_space(body[:paren_pos])
		if sp := strings.last_index_any(head, " \t]!>"); sp >= 0 {
			cand := strings.trim_space(head[sp + 1:])
			if is_ident(cand) do return cand, "", false
		}
	}

	// Variable declaration: `<type> <name> = <rhs>;` or `<type> <name>;`
	if eq_pos > 0 {
		lhs := strings.trim_space(body[:eq_pos])
		if sp := strings.last_index_any(lhs, " \t]!>"); sp >= 0 {
			cand := strings.trim_space(lhs[sp + 1:])
			if is_ident(cand) {
				r := strings.trim_space(body[eq_pos + 1:])
				if strings.has_suffix(r, ";") do r = strings.trim_space(r[:len(r) - 1])
				return cand, r, w != "const"
			}
		}
	} else if brace_pos < 0 && paren_pos < 0 {
		lhs := strings.trim_suffix(body, ";")
		lhs = strings.trim_space(lhs)
		if sp := strings.last_index_any(lhs, " \t]!>"); sp >= 0 {
			cand := strings.trim_space(lhs[sp + 1:])
			if is_ident(cand) do return cand, "", false
		}
	}
	return "", "", false
}

@(private)
is_ident :: proc(s: string) -> bool {
	if len(s) == 0 do return false
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || (i > 0 && c >= '0' && c <= '9')
		if !ok do return false
	}
	return true
}

@(private)
looks_like_func_decl :: proc(input: string) -> bool {
	t := strings.trim_space(input)
	w := first_word(t)
	if is_stmt_keyword(w) || is_top_decl_keyword(w) do return false
	if !strings.has_suffix(t, "}") do return false
	name, _, is_var := extract_decl_name(t)
	return name != "" && !is_var
}

// --- Evaluation --------------------------------------------------------------

@(private)
eval_input :: proc(s: ^Session, input: string) {
	t := strings.trim_space(input)
	if t == "" do return

	// 1. Import statement
	if is_import_line(t) {
		imp := ensure_semi(t)
		if has_import(s, imp) do return
		append(&s.imports, strings.clone(imp))
		if !loki.vm_load(s.vm, build_source(s, ""), s.file, keep_globals = true) {
			err := strings.clone(loki.vm_error(s.vm), context.temp_allocator)
			old := pop(&s.imports)
			delete(old)
			print_err(s, err)
		}
		return
	}

	w := first_word(t)

	// 2. Explicit top-level declaration (`struct`, `enum`, `interface`, `signature`, `alias`, `extern`, `const`, `test`, or function def)
	if is_top_decl_keyword(w) || is_alias_decl(t) || looks_like_func_decl(t) {
		code := t if strings.has_suffix(t, "}") else ensure_semi(t)
		try_commit_decl(s, code, true)
		return
	}

	// 3. Bare expression probe (`Any! __repl_eval()`) when not starting with a statement keyword
	expr_err := ""
	if !is_stmt_keyword(w) {
		expr := strings.trim_suffix(t, ";")
		expr = strings.trim_space(expr)

		// Try 3a: plain expression (returns value directly or Any-boxed)
		wrap_plain := strings.concatenate({"Any! __repl_eval() {\n    return (", expr, ");\n}"}, context.temp_allocator)
		if loki.vm_load(s.vm, build_source(s, wrap_plain), s.file, keep_globals = true) {
			run_eval_func(s, true)
			return
		}
		expr_err = strings.clone(loki.vm_error(s.vm), context.temp_allocator)

		// Try 3b: fallible expression returning T! without explicit `try`
		wrap_try := strings.concatenate({"Any! __repl_eval() {\n    return try (", expr, ");\n}"}, context.temp_allocator)
		if loki.vm_load(s.vm, build_source(s, wrap_try), s.file, keep_globals = true) {
			run_eval_func(s, true)
			return
		}

		// Try 3c: global variable declaration (`int x = 10`, `Vec v = Vec{3, 4}`, `auto a = [1, 2]`)
		code := t if strings.has_suffix(t, ";") else strings.concatenate({t, ";"}, context.temp_allocator)
		if try_commit_decl(s, code, false) {
			return
		}
	}

	// 4. Statement(s) or void call (`x = 20`, `v = Vec{1, 2}`, `print("hi")`, `for (...) ...`)
	need_semi := !strings.has_suffix(t, ";") && (!strings.has_suffix(t, "}") || !is_stmt_keyword(w))
	stmt_code := strings.concatenate({t, ";"}, context.temp_allocator) if need_semi else t
	wrap_stmt := strings.concatenate({"void! __repl_eval() {\n    ", stmt_code, "\n}"}, context.temp_allocator)
	if loki.vm_load(s.vm, build_source(s, wrap_stmt), s.file, keep_globals = true) {
		run_eval_func(s, false)
		return
	}
	stmt_err := strings.clone(loki.vm_error(s.vm), context.temp_allocator)

	// Print the clearest error (prefer stmt_err when it looks like a statement/decl, else expr_err)
	if expr_err != "" && !is_stmt_keyword(w) && strings.index_byte(t, '=') < 0 {
		print_err(s, expr_err)
	} else {
		print_err(s, stmt_err)
	}
}

// Commits a top-level declaration into `s.decls`, replacing any prior decl with
// the same declared name. Rolls back cleanly on compile error.
@(private)
try_commit_decl :: proc(s: ^Session, code: string, report_err: bool) -> bool {
	name, rhs, is_var_init := extract_decl_name(code)
	replaced_idx := -1
	old_item: Decl_Item
	existed_global := false
	if name != "" {
		_, existed_global = loki.vm_get_global(s.vm, name)
		for d, i in s.decls {
			if d.name == name {
				replaced_idx = i
				old_item = d
				s.decls[i] = Decl_Item{name = strings.clone(name), code = strings.clone(code)}
				break
			}
		}
	}
	if replaced_idx < 0 {
		append(&s.decls, Decl_Item{name = strings.clone(name), code = strings.clone(code)})
	}

	// If redeclaring an existing non-const global with an initializer (e.g. `int x = 20;`
	// after `int x = 10;`), also emit an assignment in __repl_eval so its value updates
	// even when hot reload preserves the old value of the same type.
	extra := ""
	if existed_global && is_var_init && rhs != "" {
		extra = strings.concatenate({"void! __repl_eval() {\n    ", name, " = (", rhs, ");\n}"}, context.temp_allocator)
	}

	if !loki.vm_load(s.vm, build_source(s, extra), s.file, keep_globals = true) {
		err := strings.clone(loki.vm_error(s.vm), context.temp_allocator)
		// Roll back
		if replaced_idx >= 0 {
			delete(s.decls[replaced_idx].name)
			delete(s.decls[replaced_idx].code)
			s.decls[replaced_idx] = old_item
		} else {
			bad := pop(&s.decls)
			delete(bad.name)
			delete(bad.code)
		}
		if report_err do print_err(s, err)
		return false
	}

	if replaced_idx >= 0 {
		delete(old_item.name)
		delete(old_item.code)
	}
	for w in loki.vm_warnings(s.vm) {
		if s.use_color do fmt.eprintf("\x1b[33m%s\x1b[0m\n", w)
		else do fmt.eprintln(w)
	}
	if extra != "" {
		run_eval_func(s, false)
	}
	return true
}

@(private)
run_eval_func :: proc(s: ^Session, show_result: bool) {
	res, ok := loki.vm_call(s.vm, "__repl_eval")
	if !ok {
		print_err(s, loki.vm_error(s.vm))
		return
	}
	defer loki.vm_release(s.vm, res)
	if loki.is_error(res) {
		print_err(s, fmt.tprintf("error (%v): %s", loki.error_kind(res), loki.error_story(res)))
		return
	}
	if show_result {
		text := loki.vm_format_value(res, quote_strings = true)
		if s.use_color {
			fmt.printf("\x1b[36m%s\x1b[0m\n", text)
		} else {
			fmt.println(text)
		}
	}
}

@(private)
print_err :: proc(s: ^Session, msg: string) {
	if s.use_color {
		fmt.eprintf("\x1b[31m%s\x1b[0m\n", msg)
	} else {
		fmt.eprintln(msg)
	}
}

// --- REPL meta-commands (:help, :vars, :funcs, :types, :load, :dis, :reset, :quit) ---

@(private)
handle_command :: proc(s: ^Session, cmdline: string) -> (should_quit: bool) {
	parts := strings.fields(cmdline, context.temp_allocator)
	if len(parts) == 0 do return false
	cmd := parts[0]
	arg := strings.trim_space(cmdline[len(cmd):])

	switch cmd {
	case ":q", ":quit", ":exit":
		return true
	case ":h", ":help":
		fmt.println("REPL commands:")
		fmt.println("  :help, :h          show this help")
		fmt.println("  :vars              list live session variables and values")
		fmt.println("  :funcs             list user-defined functions")
		fmt.println("  :types             list user-defined structs, interfaces, and enums")
		fmt.println("  :imports           list active imports")
		fmt.println("  :source            show accumulated session source")
		fmt.println("  :load <file>       load a .loki script into this session")
		fmt.println("  :dis <function>    disassemble a function's bytecode")
		fmt.println("  :clear             clear the terminal screen")
		fmt.println("  :reset             reset the session")
		fmt.println("  :quit, :q          exit the REPL")
	case ":vars":
		vars := loki.vm_list_globals(s.vm)
		if len(vars) == 0 {
			fmt.println("(no variables)")
		} else {
			for v in vars {
				prefix := "const " if v.is_const else ""
				if s.use_color {
					fmt.printf("  \x1b[90m%s%s\x1b[0m \x1b[1m%s\x1b[0m = \x1b[36m%s\x1b[0m\n", prefix, v.type_name, v.name, v.value_str)
				} else {
					fmt.printf("  %s%s %s = %s\n", prefix, v.type_name, v.name, v.value_str)
				}
			}
		}
	case ":funcs":
		fns := loki.vm_list_functions(s.vm)
		if len(fns) == 0 {
			fmt.println("(no user functions)")
		} else {
			for f in fns do fmt.printf("  %s\n", f.signature)
		}
	case ":types":
		ts := loki.vm_list_types(s.vm)
		if len(ts) == 0 {
			fmt.println("(no user types)")
		} else {
			for t in ts do fmt.printf("  %s\n", t)
		}
	case ":imports":
		if len(s.imports) == 0 {
			fmt.println("(no imports)")
		} else {
			for imp in s.imports do fmt.printf("  %s\n", imp)
		}
	case ":source":
		src := build_source(s, "")
		if strings.trim_space(src) == "" do fmt.println("(empty session)")
		else do fmt.print(src)
	case ":clear":
		if s.is_tty do fmt.print("\x1b[2J\x1b[H")
	case ":reset":
		for imp in s.imports do delete(imp)
		clear(&s.imports)
		for d in s.decls {
			delete(d.name)
			delete(d.code)
		}
		clear(&s.decls)
		_ = loki.vm_load(s.vm, "", s.file, keep_globals = false)
		fmt.println("session reset")
	case ":dis":
		if arg == "" {
			print_err(s, "usage: :dis <function_name>")
		} else if !loki.vm_has_function(s.vm, arg) {
			print_err(s, fmt.tprintf("no function '%s'", arg))
		} else {
			fmt.print(loki.vm_disassemble(s.vm, arg))
		}
	case ":load":
		if arg == "" {
			print_err(s, "usage: :load <path.loki>")
			return false
		}
		data, err := os.read_entire_file(arg, context.temp_allocator)
		if err != nil {
			print_err(s, fmt.tprintf("can't read '%s'", arg))
			return false
		}
		old_imp_len := len(s.imports)
		old_decl_len := len(s.decls)
		split_and_seed(s, string(data))
		if !loki.vm_load(s.vm, build_source(s, ""), arg, keep_globals = true) {
			lerr := strings.clone(loki.vm_error(s.vm), context.temp_allocator)
			for len(s.imports) > old_imp_len {
				x := pop(&s.imports)
				delete(x)
			}
			for len(s.decls) > old_decl_len {
				x := pop(&s.decls)
				delete(x.name)
				delete(x.code)
			}
			print_err(s, lerr)
			return false
		}
		fmt.printf("loaded %s\n", arg)
	case:
		print_err(s, fmt.tprintf("unknown command '%s' (type :help)", cmd))
	}
	return false
}

// --- Multiline balance checker -----------------------------------------------

@(private)
needs_more_input :: proc(src: string) -> bool {
	braces, parens, brackets := 0, 0, 0
	in_block_comment := false
	in_raw_str := false
	i := 0
	n := len(src)
	for i < n {
		c := src[i]
		if in_block_comment {
			if c == '*' && i + 1 < n && src[i + 1] == '/' {
				in_block_comment = false
				i += 2
				continue
			}
			i += 1
			continue
		}
		if in_raw_str {
			if c == '`' do in_raw_str = false
			i += 1
			continue
		}
		if c == '/' && i + 1 < n && src[i + 1] == '/' {
			for i < n && src[i] != '\n' do i += 1
			continue
		}
		if c == '/' && i + 1 < n && src[i + 1] == '*' {
			in_block_comment = true
			i += 2
			continue
		}
		if c == '`' {
			in_raw_str = true
			i += 1
			continue
		}
		if c == '"' || c == '\'' {
			q := c
			i += 1
			for i < n && src[i] != q {
				if src[i] == '\\' do i += 1
				i += 1
			}
			i += 1
			continue
		}
		switch c {
		case '{': braces += 1
		case '}': braces -= 1
		case '(': parens += 1
		case ')': parens -= 1
		case '[': brackets += 1
		case ']': brackets -= 1
		}
		i += 1
	}
	return braces > 0 || parens > 0 || brackets > 0 || in_block_comment || in_raw_str
}

// --- Line editor with history (TTY) & plain reader (piped stdin) -------------

@(private)
Read_Status :: enum { Line, Cancel, EOF }

@(private)
add_history :: proc(s: ^Session, entry: string) {
	if entry == "" do return
	if len(s.history) > 0 && s.history[len(s.history) - 1] == entry do return
	append(&s.history, strings.clone(entry))
}

@(private)
write_prompt :: proc(s: ^Session, prompt: string, continuation: bool) {
	if !s.is_tty do return
	if s.use_color {
		if continuation {
			fmt.printf("\x1b[90m%s\x1b[0m", prompt)
		} else {
			fmt.printf("\x1b[1;32m%s\x1b[0m", prompt)
		}
	} else {
		fmt.print(prompt)
	}
}

@(private)
read_prompt :: proc(s: ^Session, prompt: string, continuation: bool) -> (string, Read_Status) {
	if !s.is_tty {
		return read_piped_line()
	}
	return read_tty_line(s, prompt, continuation)
}

@(private)
read_piped_line :: proc() -> (string, Read_Status) {
	buf: [dynamic]u8
	defer delete(buf)
	b: [1]u8
	for {
		n, err := os.read(os.stdin, b[:])
		if n == 0 || err != nil {
			if len(buf) == 0 do return "", .EOF
			break
		}
		if b[0] == '\n' do break
		if b[0] != '\r' do append(&buf, b[0])
	}
	return strings.clone(string(buf[:]), context.temp_allocator), .Line
}

@(private)
redraw_line :: proc(s: ^Session, prompt: string, continuation: bool, runes: []rune, cursor: int) {
	fmt.print("\r\x1b[2K")
	write_prompt(s, prompt, continuation)
	for r in runes {
		enc, w := utf8.encode_rune(r)
		_, _ = os.write(os.stdout, enc[:w])
	}
	back := len(runes) - cursor
	if back > 0 {
		fmt.printf("\x1b[%dD", back)
	}
}

@(private)
read_tty_line :: proc(s: ^Session, prompt: string, continuation: bool) -> (string, Read_Status) {
	runes: [dynamic]rune
	defer delete(runes)
	cursor := 0
	hist_idx := len(s.history)
	saved_draft: [dynamic]rune
	defer delete(saved_draft)

	write_prompt(s, prompt, continuation)

	for {
		name, text, _, _ := loki_term.read_key_raw()
		switch name {
		case "Enter":
			fmt.println()
			b := strings.builder_make(context.temp_allocator)
			for r in runes do strings.write_rune(&b, r)
			return strings.to_string(b), .Line
		case "Ctrl+C":
			return "", .Cancel
		case "EOF":
			if len(runes) == 0 do return "", .EOF
		case "Backspace":
			if cursor > 0 {
				ordered_remove(&runes, cursor - 1)
				cursor -= 1
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Delete":
			if cursor < len(runes) {
				ordered_remove(&runes, cursor)
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Left":
			if cursor > 0 {
				cursor -= 1
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Right":
			if cursor < len(runes) {
				cursor += 1
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Home":
			if cursor != 0 {
				cursor = 0
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "End":
			if cursor != len(runes) {
				cursor = len(runes)
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Up":
			if len(s.history) > 0 && hist_idx > 0 {
				if hist_idx == len(s.history) {
					clear(&saved_draft)
					append(&saved_draft, ..runes[:])
				}
				hist_idx -= 1
				clear(&runes)
				for r in s.history[hist_idx] do append(&runes, r)
				cursor = len(runes)
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Down":
			if hist_idx < len(s.history) {
				hist_idx += 1
				clear(&runes)
				if hist_idx == len(s.history) {
					append(&runes, ..saved_draft[:])
				} else {
					for r in s.history[hist_idx] do append(&runes, r)
				}
				cursor = len(runes)
				redraw_line(s, prompt, continuation, runes[:], cursor)
			}
		case "Tab":
			for _ in 0 ..< 4 {
				inject_at(&runes, cursor, ' ')
				cursor += 1
			}
			redraw_line(s, prompt, continuation, runes[:], cursor)
		case "Char", "Space":
			for r in text {
				inject_at(&runes, cursor, r)
				cursor += 1
			}
			redraw_line(s, prompt, continuation, runes[:], cursor)
		}
	}
}
