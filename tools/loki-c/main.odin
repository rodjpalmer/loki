// loki-c: makes a standalone executable from a Loki script.
//
// It compiles the script, to find its errors and everything it imports (local
// and std: modules), and appends the sources to a copy of the runner. The
// executable has the whole language and every module, and needs no .loki files.
// There is no code generation here: it runs in the same VM as with `loki`.
// tools/loki-tp makes executables of machine code.
//
// Build:
//   odin build tools/loki-c -o:speed -out:bin/loki-c.exe          (Windows)
//   odin build tools/loki-c -o:speed -out:bin/loki-c          (Linux / macOS)
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import loki "../../loki"
import loki_modules "../../loki/modules"

USAGE :: `usage: loki-c [options] script.loki or folder
  -o <path>              output executable path (default: <script>.exe on Windows, <script> on POSIX)
  -stub:<path>           the runner to put in the executable (default: the loki found nearby)
  -collection:name=dir   add an import collection (import "name:module";)
`

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	script := ""
	out_path := ""
	stub_override := ""
	has_std := false
	collections: [dynamic][2]string
	defer delete(collections)

	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		switch {
		case arg == "-o" || arg == "--out":
			if i + 1 >= len(args) {
				fmt.eprintln("loki-c: -o requires an output path")
				return 2
			}
			i += 1
			out_path = args[i]
		case strings.has_prefix(arg, "-o:"):
			out_path = arg[3:]
		case strings.has_prefix(arg, "-stub:"):
			stub_override = arg[len("-stub:"):]
		case strings.has_prefix(arg, "-collection:"):
			spec := arg[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 {
				fmt.eprintln("loki-c: expected -collection:name=dir, got", arg)
				return 2
			}
			append(&collections, [2]string{spec[:eq], spec[eq + 1:]})
			if spec[:eq] == "std" do has_std = true
		case arg == "-h" || arg == "-help" || arg == "--help":
			fmt.print(USAGE)
			return 0
		case strings.has_prefix(arg, "-"):
			fmt.eprintln("loki-c: unknown option", arg)
			fmt.eprint(USAGE)
			return 2
		case:
			if script != "" {
				fmt.eprintln("loki-c: unexpected extra argument", arg)
				return 2
			}
			script = arg
		}
	}

	if script == "" {
		fmt.eprint(USAGE)
		return 2
	}

	app := script // what the executable is called after
	if os.is_directory(script) {
		entry, name, err := loki.folder_script(script)
		if err != "" {
			fmt.eprintln("loki-c:", err)
			return 1
		}
		script, app = strings.clone(entry), strings.clone(name)
	}

	if !has_std {
		if dir, ok := find_std(); ok {
			append(&collections, [2]string{"std", dir})
		}
	}

	if out_path == "" do out_path = default_output_path(app)
	if same_file(out_path, script) {
		fmt.eprintf("loki-c: the output '%s' would overwrite the script: choose another name with -o\n", out_path)
		return 2
	}

	return compile_standalone(script, out_path, stub_override, collections[:])
}

Capture_State :: struct {
	alloc:       mem.Allocator,
	entry_dir:   string,
	collections: map[string]string, // name -> real dir on disk
	captured:    map[string]string, // virtual path -> source text
}

@(private)
capture_state: ^Capture_State

capture_read_file :: proc(vpath: string, allocator: mem.Allocator) -> (string, bool) {
	cs := capture_state
	if cs == nil do return "", false

	real_path := ""
	if strings.has_prefix(vpath, "@col/") {
		rest := vpath[len("@col/"):]
		slash := strings.index_byte(rest, '/')
		if slash <= 0 do return "", false
		cname := rest[:slash]
		sub := rest[slash + 1:]
		dir, ok := cs.collections[cname]
		if !ok do return "", false
		real_path = fmt.tprintf("%s/%s", dir, sub)
	} else if strings.has_prefix(vpath, "@app/") {
		sub := vpath[len("@app/"):]
		if cs.entry_dir == "" || cs.entry_dir == "." {
			real_path = sub
		} else {
			real_path = fmt.tprintf("%s/%s", cs.entry_dir, sub)
		}
	} else {
		// Relative import that climbed above @app/ (e.g. "../shared/x.loki")
		if cs.entry_dir == "" || cs.entry_dir == "." {
			real_path = fmt.tprintf("../%s", vpath)
		} else {
			real_path = fmt.tprintf("%s/../%s", cs.entry_dir, vpath)
		}
	}

	raw, err := os.read_entire_file(real_path, context.temp_allocator)
	if err != nil do return "", false
	src := string(raw)
	if !(vpath in cs.captured) {
		cs.captured[strings.clone(vpath, cs.alloc)] = strings.clone(src, cs.alloc)
	}
	return strings.clone(src, allocator), true
}

// Compiles the script with the same modules as the runner has, which also reads
// every imported file through vm.read_file. Runs no script code.
load_for_bundle :: proc(src, entry: string, collections: map[string]string) -> (sdl: bool, ok: bool) {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	vm.use_jit = false
	loki_modules.register(vm)
	defer loki_modules.shutdown()

	for k, v in collections do loki.vm_add_collection(vm, k, v)
	vm.read_file = capture_read_file

	if !loki.vm_load(vm, src, entry, run_init = false) {
		fmt.eprintln(loki.vm_error(vm))
		return false, false
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)
	return loki_modules.uses_sdl(vm), true
}

// The runner that goes in front of a program, or an exit code.
read_stub :: proc(override, out_path: string) -> (path: string, bytes: []u8, code: int) {
	ok: bool
	path, ok = find_stub(override)
	if !ok {
		fmt.eprintln("loki-c: could not find the runner, 'loki' (build it first or pass -stub:<path>)")
		return "", nil, 1
	}
	if same_file(out_path, path) {
		fmt.eprintf("loki-c: the output '%s' would overwrite the runtime stub: choose another name with -o\n", out_path)
		return "", nil, 2
	}
	err: os.Error
	bytes, err = os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintln("loki-c: can't read runtime stub", path)
		return "", nil, 1
	}
	return path, bytes, 0
}

compile_standalone :: proc(
	script, out_path: string,
	stub_override: string,
	collections: [][2]string,
) -> int {
	src_bytes, rerr := os.read_entire_file(script, context.allocator)
	if rerr != nil {
		fmt.eprintln("loki-c: can't read", script)
		return 1
	}
	defer delete(src_bytes)
	entry_src := string(src_bytes)

	// Build virtual paths so no host filesystem paths leak into the output binary.
	norm_script, _ := strings.replace_all(script, "\\", "/", context.temp_allocator)
	entry_dir := "."
	entry_name := norm_script
	if sl := strings.last_index_byte(norm_script, '/'); sl >= 0 {
		entry_dir = norm_script[:sl]
		entry_name = norm_script[sl + 1:]
	}
	virtual_entry := fmt.aprintf("@app/%s", entry_name)
	defer delete(virtual_entry)

	cs := Capture_State{
		alloc       = context.allocator,
		entry_dir   = entry_dir,
		collections = make(map[string]string),
		captured    = make(map[string]string),
	}
	defer {
		delete(cs.collections)
		for k, v in cs.captured { delete(k); delete(v) }
		delete(cs.captured)
	}

	bundle_cols := make(map[string]string)
	defer {
		for k, v in bundle_cols { delete(k); delete(v) }
		delete(bundle_cols)
	}
	for c in collections {
		cs.collections[c[0]] = c[1]
		bundle_cols[strings.clone(c[0])] = fmt.aprintf("@col/%s", c[0])
	}

	cs.captured[strings.clone(virtual_entry)] = strings.clone(entry_src)
	capture_state = &cs
	defer capture_state = nil

	uses_sdl, loaded := load_for_bundle(entry_src, virtual_entry, bundle_cols)
	if !loaded do return 1

	stub_path, stub_bytes, serr := read_stub(stub_override, out_path)
	if serr != 0 do return serr
	defer delete(stub_bytes)

	bundle := loki.Bundle{
		entry       = virtual_entry,
		collections = bundle_cols,
		files       = cs.captured,
	}
	if !loki.bundle_write_executable(stub_bytes, &bundle, out_path) {
		fmt.eprintln("loki-c: failed to write output binary", out_path)
		return 1
	}
	make_executable_if_posix(out_path)

	mode_str := "standalone (uses SDL3)" if uses_sdl else "standalone"
	if fi, sterr := os.stat(out_path, context.temp_allocator); sterr == nil {
		fmt.printf("loki-c: built %s binary '%s' (%d bytes, %d bundled file(s))\n",
			mode_str, out_path, fi.size, len(cs.captured))
	} else {
		fmt.printf("loki-c: built %s binary '%s' (%d bundled file(s))\n",
			mode_str, out_path, len(cs.captured))
	}
	return 0
}

// ---------------------------------------------------------------------------
// Path & Stub Helpers
// ---------------------------------------------------------------------------

same_file :: proc(a, b: string) -> bool {
	fa, aerr := os.stat(a, context.temp_allocator)
	fb, berr := os.stat(b, context.temp_allocator)
	if aerr != nil || berr != nil do return false
	when ODIN_OS == .Windows {
		return strings.equal_fold(fa.fullpath, fb.fullpath)
	} else {
		return os.same_file(fa, fb)
	}
}

default_output_path :: proc(script: string) -> string {
	base := strings.trim_suffix(script, ".loki")
	if sl := strings.last_index_any(base, "/\\"); sl >= 0 {
		base = base[sl + 1:]
	}
	when ODIN_OS == .Windows {
		return fmt.aprintf("%s.exe", base)
	} else {
		// The folder itself has that name: into it
		if os.is_directory(base) do return fmt.aprintf("%s/%s", base, base)
		return strings.clone(base)
	}
}

find_stub :: proc(override: string) -> (string, bool) {
	if override != "" {
		if os.is_file(override) do return override, true
		return "", false
	}
	when ODIN_OS == .Windows {
		name := "loki.exe"
	} else {
		name := "loki"
	}
	if os.is_file(name) do return name, true
	if exe_dir, err := os.get_executable_directory(context.temp_allocator); err == nil {
		p := fmt.tprintf("%s/%s", exe_dir, name)
		if os.is_file(p) do return p, true
		p2 := fmt.tprintf("%s/../%s", exe_dir, name)
		if os.is_file(p2) do return p2, true
	}
	bin_p := fmt.tprintf("bin/%s", name)
	if os.is_file(bin_p) do return bin_p, true
	return "", false
}

find_std :: proc() -> (string, bool) {
	if os.is_directory("std") do return "std", true
	if exe, err := os.get_executable_directory(context.temp_allocator); err == nil {
		for rel in ([]string{"std", "../std"}) {
			p := fmt.tprintf("%s/%s", exe, rel)
			if os.is_directory(p) do return p, true
		}
	}
	return "", false
}
