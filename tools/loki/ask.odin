// The question before a bundle runs: what [bastion] in its meta.toml wants, and what the user
// allows of it. Whoever made the bundle isn't trusted, so
//
//     - it is asked before any code of the program runs
//     - the form is built into loki (ask.loki, with the std in the executable), and never comes
//       from the std in the bundle
//     - the names and texts of the bundle are cleaned and shortened before they are shown
//     - an answer belongs to these exact bytes: anybody can use the id of another program
//     - answers are next to the program's state and not in it, where it could write one
package main

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode"
import loki "../../loki"
import loki_bastion "../../loki/bastion"
import loki_modules "../../loki/modules"
import loki_term "../../loki/term"

@(private="file") ASK_SCRIPT    := #load("ask.loki", string)
@(private="file") ASK_UI_SCRIPT := #load("ask_ui.loki", string)

@(private="file") WHY_MAX  :: 200 // characters that are shown
@(private="file") NAME_MAX :: 40

// The requests of a meta.toml, checked like the rules that they become.
read_asks :: proc(meta: string) -> (asks: loki.Asks, err: string) {
	if asks, err = loki.meta_asks(meta); err != "" do return
	p := loki_bastion.make_profile()
	defer loki_bastion.destroy_profile(p)
	for a in asks.list {
		if a.host == "" do continue
		if loki_bastion.add(p, a.name, a.host) != "" do return {}, fmt.tprintf("[bastion] %s: \"%s\" is not a host, host:port or address/bits", a.name, a.host)
	}
	return
}

// For messages. In the temp allocator.
asked_names :: proc(asks: loki.Asks) -> []string {
	out := make([]string, len(asks.list), context.temp_allocator)
	for a, i in asks.list do out[i] = one_line(a)
	return out
}

@(private="file")
one_line :: proc(a: loki.Ask) -> string {
	return fmt.tprintf("%s %s", a.name, a.host) if a.host != "" else a.name
}

// Adds to the rules what the user allows. Not run_it: the program shouldn't run, and this is
// the exit code. data: the bundle, if it is only in memory.
ask_user :: proc(rules: ^loki_bastion.Profile, path: string, data: []u8, b: ^loki.Bundle, again: bool) -> (code: int, run_it: bool) {
	asks, err := read_asks(b.meta)
	if err != "" {
		fmt.eprintfln("loki: %s: %s: %s", path, loki.META_FILE, err)
		return 1, false
	}
	file := clean(path[strings.last_index_any(path, "/\\") + 1:], NAME_MAX)
	if len(asks.list) == 0 {
		if again do fmt.eprintfln("loki: %s asks for nothing", file)
		return 0, true
	}

	store := answer_file(path, data, b.id)
	if again && store != "" do os.remove(store)
	yes := make([]bool, len(asks.list))
	defer delete(yes)
	if !read_answer(store, asks, yes) {
		terminal := loki_term.can_ask()
		if !terminal && !has_desktop() {
			tell_how(file, asks)
			return 0, true
		}
		switch form(file, b.id, asks, !terminal, yes) {
		case .Failed:
			tell_how(file, asks)
			return 0, true
		case .Leave:
			loki_modules.shutdown()
			return 1, false
		case .Once:
		case .Remember: write_answer(store, file, asks, yes)
		}
	}
	for a, i in asks.list {
		if !yes[i] do continue
		if a.host != "" do loki_bastion.add(rules, a.name, a.host)
		else do loki_bastion.allow(rules, a.name, true)
	}
	return 0, true
}

// Nobody can be asked, so the answer is no. This is how to give another one.
@(private="file")
tell_how :: proc(file: string, asks: loki.Asks) {
	options := strings.builder_make(context.temp_allocator)
	for a in asks.list {
		if a.host != "" do fmt.sbprintf(&options, " -bastion:allow-%s=%s", a.name, a.host)
		else do fmt.sbprintf(&options, " -bastion:allow=%s", a.name)
	}
	fmt.eprintfln("loki: %s wants more than its own files, and there is nobody to ask, so it doesn't get it. To allow it:%s", file, strings.to_string(options))
	fmt.eprintln("loki: to run it without, and without this message: -bastion:strict")
}

// --- the form ----------------------------------------------------------------------

@(private="file")
Answer :: enum { Failed, Leave, Once, Remember }

@(private="file")
form :: proc(file, id: string, asks: loki.Asks, window: bool, yes: []bool) -> Answer {
	b := loki.Bundle{entry = "ask_ui.loki" if window else "ask.loki"}
	defer delete(b.files)
	b.files["ask.loki"] = ASK_SCRIPT
	b.files["ask_ui.loki"] = ASK_UI_SCRIPT

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	loki_modules.register(vm)
	loki_modules.add_std(vm)
	if !loki.vm_load_bundle(vm, &b) {
		fmt.eprintln("loki: can't ask:", loki.vm_error(vm))
		return .Failed
	}
	args := [4]loki.Value{
		loki.vm_string(vm, file),
		loki.vm_string(vm, clean(id, NAME_MAX)),
		loki.vm_string(vm, clean(asks.why, WHY_MAX)),
		loki.vm_string(vm, strings.join(asked_names(asks), "\n", context.temp_allocator)),
	}
	defer for a in args do loki.vm_release(vm, a)
	r, ok := loki.vm_call(vm, "ask", ..args[:])
	loki.restore_console()
	if !ok {
		fmt.eprintln("loki: can't ask:", loki.vm_error(vm))
		return .Failed
	}
	defer loki.vm_release(vm, r)
	if loki.is_error(r) {
		fmt.eprintln("loki: can't ask:", loki.error_story(r))
		return .Failed
	}
	// "remember 101": the second and any other that isn't 1 is no
	text := loki.as_string(r)
	space := strings.index_byte(text, ' ')
	if space < 0 do return .Leave
	for c, i in transmute([]u8)text[space + 1:] do if i < len(yes) do yes[i] = c == '1'
	return .Remember if text[:space] == "remember" else .Once
}

// For the eyes of the user: on one line, without anything that moves the cursor, turns the
// direction of the text or can't be seen, and not longer than n characters. In the temp allocator.
clean :: proc(s: string, n: int) -> string {
	out := strings.builder_make(context.temp_allocator)
	count := 0
	space := true // at the start, or after one
	for r in s {
		c := r
		switch {
		case c == '"': c = '\'' // the text is shown between these
		case unicode.is_space(c), unicode.is_control(c): c = ' '
		case !unicode.is_print(c), c == utf8_error, c >= 0x200B && c <= 0x200F, c >= 0x202A && c <= 0x202E, c >= 0x2060 && c <= 0x206F, c == 0xFEFF, c == 0x061C: continue
		}
		if c == ' ' && space do continue
		space = c == ' '
		if count == n {
			strings.write_rune(&out, '…')
			break
		}
		strings.write_rune(&out, c)
		count += 1
	}
	return strings.trim_right_space(strings.to_string(out))
}

@(private="file") utf8_error :: '\uFFFD'

// --- the answers that are kept ------------------------------------------------------

// By what is in the file. "" if it can't be read, and then nothing is remembered.
@(private="file")
answer_file :: proc(path: string, data: []u8, id: string) -> string {
	folder := loki.program_folder(id)
	if folder == "" do return ""
	sum: []u8
	if data != nil do sum = hash.hash_bytes(.SHA256, data, context.temp_allocator)
	else {
		err: os.Error
		if sum, err = hash.hash_file_by_name(.SHA256, path, allocator = context.temp_allocator); err != nil do return ""
	}
	return fmt.aprintf("%s/allowed/%s.txt", folder, string(hex.encode(sum, context.temp_allocator)))
}

@(private="file")
read_answer :: proc(store: string, asks: loki.Asks, yes: []bool) -> bool {
	if store == "" do return false
	data, err := os.read_entire_file(store, context.temp_allocator)
	if err != nil do return false
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		for a, i in asks.list do if line == one_line(a) do yes[i] = true
	}
	return true
}

@(private="file")
write_answer :: proc(store, file: string, asks: loki.Asks, yes: []bool) {
	text := strings.builder_make(context.temp_allocator)
	fmt.sbprintfln(&text, "# What %s may do besides using its own files. loki -ask asks again.", file)
	for a, i in asks.list do if yes[i] do fmt.sbprintln(&text, one_line(a))
	if store != "" {
		os.make_directory_all(store[:strings.last_index_byte(store, '/')])
		if os.write_entire_file(store, text.buf[:]) == nil do return
	}
	fmt.eprintln("loki: can't keep the answer, so this will be asked again")
}
