// loki -bundle critter: a program as one file, critter.fenrir (loki/bundle.odin), that
// everybody with `loki` can run.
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
	folder := folder_of_id(id)
	return fmt.tprintf("%s/state", folder) if folder != "" else ""
}

folder_of_id :: proc(id: string) -> string {
	dir, err := os.user_data_dir(context.temp_allocator)
	if err != nil do return ""
	return fmt.tprintf("%s/loki/%s", dir, id)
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

bundle_program :: proc(given, given_out: string, collections: [][2]string) -> int {
	fail :: proc(args: ..any) -> int {
		fmt.eprint("loki: ")
		fmt.eprintln(..args)
		return 1
	}
	slashes :: proc(path: string) -> string {
		s, _ := strings.replace_all(path, "\\", "/", context.temp_allocator)
		return s
	}
	if is_bundle(given) do return fail(given, "is a bundle already")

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
	meta_text: string
	about: loki.Meta
	asks: loki.Asks
	if text, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, loki.META_FILE), context.allocator); err == nil {
		// It isn't about any other script in there
		entry, _, _ := loki.folder_script(dir)
		if folder || same_path(entry, script) {
			meta_text = string(text)
			merr: string
			if about, merr = loki.meta_read(meta_text); merr != "" do return fail(fmt.tprintf("%s/%s: %s", dir, loki.META_FILE, merr))
			about.id = strings.clone(about.id)
			if asks, merr = read_asks(meta_text); merr != "" do return fail(fmt.tprintf("%s/%s: %s", dir, loki.META_FILE, merr))
		}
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
	b := loki.Bundle{entry = strings.clone(full[len(root):]), id = strings.clone(about.id if about.id != "" else name)}
	defer loki.bundle_destroy(&b)
	for path, text in capture.files do b.files[strings.clone(path if path[0] == '@' else path[len(root):])] = strings.clone(text)

	out := given_out if given_out != "" else fmt.tprintf("%s%s", name, loki.BUNDLE_SUFFIX)
	if !strings.has_suffix(strings.to_lower(out, context.temp_allocator), loki.BUNDLE_SUFFIX) do return fail("the name of a bundle ends in", loki.BUNDLE_SUFFIX)
	assets, err := loki.bundle_write(out, &b, meta_text, fmt.tprintf("%sassets", home))
	if err != "" do return fail(err)
	size: i64
	if info, serr := os.stat(out, context.temp_allocator); serr == nil do size = info.size
	fmt.printfln("%s: %d script%s, %d asset%s, %d KB", out, len(b.files), "" if len(b.files) == 1 else "s", assets, "" if assets == 1 else "s", (size + 1023) / 1024)
	if len(asks.list) > 0 do fmt.printfln("It asks the user for %s", strings.join(asked_names(asks), ", ", context.temp_allocator))
	if about.id == "" do fmt.printfln("It has no id in a %s, so it shares its state with every other program called \"%s\"", loki.META_FILE, name)
	return 0
}

@(private="file")
same_path :: proc(a, b: string) -> bool {
	x, xerr := os.stat(a, context.temp_allocator)
	y, yerr := os.stat(b, context.temp_allocator)
	return xerr == nil && yerr == nil && os.same_file(x, y)
}
