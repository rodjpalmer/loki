// loki -bundle critter: a program as one file, critter.fenrir (loki/bundle.odin), that
// everybody with `loki` can run. loki -bastion critter runs the folder as that file.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import loki "../../loki"
import loki_modules "../../loki/modules"

is_bundle :: proc(path: string) -> bool {
	return strings.has_suffix(strings.to_lower(path, context.temp_allocator), loki.BUNDLE_SUFFIX) && !os.is_directory(path)
}

// Where the state of a bundle is: a folder of the user, by the program's id.
state_of :: proc(id: string) -> string {
	folder := loki.program_folder(id)
	return fmt.tprintf("%s/state", folder) if folder != "" else ""
}

// The files that compiling reads, by the path it asks for.
@(private="file")
Capture :: struct {
	collections: [][2]string,
	files:       map[string]string,
	own:         mem.Allocator, // the compiler has one that it clears
}

@(private="file")
capture: Capture

@(private="file")
capture_file :: proc(path: string, allocator: mem.Allocator) -> (string, bool) {
	real := path
	if strings.has_prefix(path, "@") {
		cut := strings.index_byte(path, '/')
		if cut < 0 do return "", false
		for c in capture.collections do if c[0] == path[1:cut] do real = fmt.tprintf("%s%s", c[1], path[cut:])
	}
	data, err := os.read_entire_file(real, allocator)
	if err != nil do return "", false
	if !(path in capture.files) do capture.files[strings.clone(path, capture.own)] = strings.clone(string(data), capture.own)
	return string(data), true
}

// What goes in a bundle.
@(private="file")
Program :: struct {
	using bundle: loki.Bundle,
	name:   string, // what it is called
	home:   string, // the folder of its script, with a "/"
	has_id: bool,   // or the id is just the name
	asks:   loki.Asks,
	notes:  []string, // for its author
}

@(private="file")
fail :: proc(args: ..any) -> int {
	fmt.eprint("loki: ")
	fmt.eprintln(..args)
	return 1
}

// Makes the file critter.fenrir.
bundle_program :: proc(given, given_out: string, collections: [][2]string) -> int {
	if is_bundle(given) do return fail(given, "is a bundle already")
	p: Program
	defer loki.bundle_destroy(&p.bundle)
	if code := read_program(&p, given, collections); code != 0 do return code

	out := given_out if given_out != "" else fmt.tprintf("%s%s", p.name, loki.BUNDLE_SUFFIX)
	if !strings.has_suffix(strings.to_lower(out, context.temp_allocator), loki.BUNDLE_SUFFIX) do return fail("the name of a bundle ends in", loki.BUNDLE_SUFFIX)
	assets, err := loki.bundle_write(out, &p.bundle, p.meta, fmt.tprintf("%sassets", p.home))
	if err != "" do return fail(err)
	size: i64
	if info, serr := os.stat(out, context.temp_allocator); serr == nil do size = info.size
	fmt.printfln("%s: %d script%s, %d asset%s, %d KB", out, len(p.files), "" if len(p.files) == 1 else "s", assets, "" if assets == 1 else "s", (size + 1023) / 1024)
	if len(p.asks.list) > 0 do fmt.printfln("It asks the user for %s", strings.join(asked_names(p.asks), ", ", context.temp_allocator))
	if !p.has_id do fmt.printfln("It has no id in a %s, so it shares its state with every other program called \"%s\"", loki.META_FILE, p.name)
	for n in p.notes do fmt.println(n)
	return 0
}

// A bundle that is only in memory.
Trial :: struct {
	file:  string, // "critter.fenrir"
	state: string, // the one in the folder of the program
	data:  []u8,   // the bytes that -bundle would write. The pack reads them
}

// For loki -bastion critter. A real file first, so that its bytes, and with them the answer to
// the question of the bastion, are those of the bundle.
try_program :: proc(given: string, collections: [][2]string) -> (b: loki.Bundle, pack: ^loki.Pack, t: Trial, code: int) {
	p: Program
	defer loki.bundle_destroy(&p.bundle)
	if code = read_program(&p, given, collections); code != 0 do return
	dir, derr := os.make_directory_temp("", "loki-*", context.allocator)
	if derr != nil {
		code = fail("can't make a temporary folder")
		return
	}
	defer os.remove_all(dir)
	file := fmt.tprintf("%s/try%s", dir, loki.BUNDLE_SUFFIX)
	if _, err := loki.bundle_write(file, &p.bundle, p.meta, fmt.tprintf("%sassets", p.home)); err != "" {
		code = fail(err)
		return
	}
	data, rerr := os.read_entire_file(file, context.allocator)
	if rerr != nil {
		code = fail("can't read", file)
		return
	}
	t = {fmt.aprintf("%s%s", p.name, loki.BUNDLE_SUFFIX), fmt.aprintf("%sstate", p.home), data}
	err: string
	if b, pack, err = loki.bundle_open_bytes(t.file, data); err != "" do code = fail(err)
	return
}

// Finds and compiles a script or a folder. Not 0: it has said what is wrong.
@(private="file")
read_program :: proc(p: ^Program, given: string, collections: [][2]string) -> (code: int) {
	slashes :: proc(path: string) -> string {
		s, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
		return s
	}
	// The script, what the program is called, and its meta.toml
	script := given
	name := strings.trim_suffix(given[strings.last_index_any(given, "/\\") + 1:], ".loki")
	dir := folder_of(given)
	folder := os.is_directory(given)
	if folder {
		dir = given
		err: string
		if script, name, err = loki.folder_script(given); err != "" do return fail(err)
	}
	script, name = strings.clone(script), strings.clone(name) // loading clears the temp allocator
	about: loki.Meta
	asks: loki.Asks
	meta_text := own_meta(dir, script, folder)
	if meta_text != "" {
		merr: string
		if about, merr = loki.meta_read(meta_text); merr != "" do return fail(fmt.tprintf("%s/%s: %s", dir, loki.META_FILE, merr))
		about.id = strings.clone(about.id)
		if asks, merr = read_asks(meta_text); merr != "" do return fail(fmt.tprintf("%s/%s: %s", dir, loki.META_FILE, merr))
	}

	full, perr := os.get_absolute_path(script, context.temp_allocator)
	if perr != nil || !os.is_file(full) do return fail("can't read", script)
	full = strings.clone(slashes(full))
	root := full[:strings.last_index_byte(full, '/') + 1]
	home := root // stays: for messages

	// Compiling reads every import. It runs no script code.
	capture = {collections = collections, files = make(map[string]string), own = context.allocator}
	src, ok := capture_file(full, context.allocator)
	if !ok do return fail("can't read", script)
	{
		vm := loki.vm_create()
		defer loki.vm_destroy(vm)
		vm.use_jit = false
		loki_modules.register(vm)
		defer loki_modules.shutdown()
		for c in collections do loki.vm_add_collection(vm, c[0], fmt.tprintf("@%s", c[0]))
		vm.read_file = capture_file
		if !loki.vm_load(vm, src, full, run_init = false) {
			msg, _ := strings.replace_all(loki.vm_error(vm), home, "", context.temp_allocator)
			fmt.eprintln(msg)
			return 1
		}
		for w in loki.vm_warnings(vm) {
			msg, _ := strings.replace_all(w, home, "", context.temp_allocator)
			fmt.eprintln(msg)
		}
		inside := make([dynamic][2]string, context.temp_allocator)
		for c in collections do append(&inside, [2]string{c[0], fmt.tprintf("@%s", c[0])})
		p.notes = compare_needs(vm, asks, inside[:])
		for &n in p.notes do n, _ = strings.replace_all(n, home, "")
	}

	// Names in the bundle start at the folder that all scripts are in: that of the
	// program, or one above it if it imports "../other/thing"
	for path in capture.files {
		if path[0] == '@' do continue
		for !strings.has_prefix(path, root) {
			cut := strings.last_index_byte(root[:max(len(root) - 1, 0)], '/')
			if cut < 0 do return fail(path, "is on another drive than the program")
			root = root[:cut + 1]
		}
	}
	p.entry = strings.clone(full[len(root):])
	p.id = strings.clone(about.id if about.id != "" else name)
	p.has_id = about.id != ""
	p.name, p.home, p.meta, p.asks = name, home, meta_text, asks
	for path, text in capture.files do p.files[strings.clone(path if path[0] == '@' else path[len(root):])] = strings.clone(text)
	return 0
}

// The text of the meta.toml in dir, or "": also if it is about another script in there.
own_meta :: proc(dir, script: string, folder: bool) -> string {
	text, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, loki.META_FILE), context.allocator)
	if err != nil do return ""
	if entry, _, _ := loki.folder_script(dir); !folder && !same_path(entry, script) do return ""
	return string(text)
}

@(private="file")
same_path :: proc(a, b: string) -> bool {
	x, xerr := os.stat(a, context.temp_allocator)
	y, yerr := os.stat(b, context.temp_allocator)
	return xerr == nil && yerr == nil && os.same_file(x, y)
}
