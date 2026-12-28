// loki-c: compiles Loki scripts into standalone executable binaries.
//
// Two compilation modes:
//   1. Default (full-Loki standalone binary):
//      Validates and bundles the script + all imported local & std: modules into
//      a self-contained executable (zero .loki files needed at runtime, 100% of
//      Loki features & modules supported): the runner with the scripts
//      appended.
//
//   2. Machine code (-native):
//      Compiles every function to x86-64 machine code (loki/native.odin). The
//      executable is the runner, for the heap and the modules, with the code
//      and the program's types appended: no source and no bytecode. A script
//      that only computes with numbers gives a tiny executable (2 to 4 KB)
//      without the runner instead. -emit-asm lists the code, -run runs it.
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
import loki_asm "../../loki/asm"

USAGE :: `usage: loki-c [options] script.loki
  -o <path>              output executable path (default: <script>.exe on Windows, <script> on POSIX)
  -stub:<path>           override runtime stub executable path (for standalone bundle mode)
  -collection:name=dir   add an import collection (import "name:module";)
  -native                compile to x86-64 machine code instead of bundling the scripts
  -test                  with -native: the executable runs the test "..." { ... } blocks
  -target:pe64|elf64     with -native: the system to build for (default: this one). For
                         another one, pass that system's runner with -stub, unless the
                         script only computes with numbers
  -emit-asm              with -native: print the machine code
  -run                   with -native: run it now
`

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	script := ""
	out_path := ""
	stub_override := ""
	native_mode := false
	emit_asm := false
	run_native := false
	tests := false
	native_target := "pe64" when ODIN_OS == .Windows else "elf64"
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
		case arg == "-native":
			native_mode = true
		case arg == "-emit-asm":
			emit_asm = true
			native_mode = true
		case arg == "-run":
			run_native = true
			native_mode = true
		case arg == "-test":
			tests = true
		case strings.has_prefix(arg, "-target:"):
			t := strings.to_lower(arg[len("-target:"):], context.temp_allocator)
			if t != "pe64" && t != "elf64" {
				fmt.eprintln("loki-c: -target must be pe64 or elf64, got", t)
				return 2
			}
			native_target = t
			native_mode = true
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

	if tests && !native_mode {
		fmt.eprintln("loki-c: -test needs -native")
		return 2
	}

	if !has_std {
		if dir, ok := find_std(); ok {
			append(&collections, [2]string{"std", dir})
		}
	}

	if out_path == "" && !(native_mode && (emit_asm || run_native)) {
		out_path = default_output_path(script, native_mode, native_target)
	}
	if out_path != "" && same_file(out_path, script) {
		fmt.eprintf("loki-c: the output '%s' would overwrite the script: choose another name with -o\n", out_path)
		return 2
	}

	if native_mode {
		return compile_native(script, out_path, native_target, stub_override, emit_asm, run_native, tests, collections[:])
	}
	return compile_standalone(script, out_path, stub_override, collections[:])
}

// ---------------------------------------------------------------------------
// Mode 1: Direct Native x86-64 AOT Compiler (-native)
// ---------------------------------------------------------------------------

compile_native :: proc(
	script, out_path, target, stub_override: string,
	emit_asm, run_now, tests: bool,
	collections: [][2]string,
) -> int {
	src_bytes, rerr := os.read_entire_file(script, context.allocator)
	if rerr != nil {
		fmt.eprintln("loki-c: can't read", script)
		return 1
	}
	defer delete(src_bytes)

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	vm.use_jit = false
	loki_modules.register(vm)
	defer loki_modules.shutdown()
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])

	if !loki.vm_load(vm, string(src_bytes), script, run_init = false) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)

	// Only numbers? Then it doesn't need the runner.
	if !tests {
		if code, ok := compile_tiny(vm.prog, out_path, target, emit_asm, run_now); ok do return code
	}

	image, info, nerr := loki.vm_native_image(vm, tests)
	if nerr != "" {
		fmt.eprintln("loki-c:", nerr)
		return 1
	}
	defer delete(image)
	if emit_asm do print_code(info)
	if run_now {
		if code := run_image(image); code != 0 do return code
	}
	if out_path == "" do return 0

	if stub_override == "" && target != ("pe64" when ODIN_OS == .Windows else "elf64") {
		fmt.eprintfln("loki-c: to build this script for %s, pass that system's runner with -stub:<path>", target)
		return 1
	}
	stub_path, stub, serr := read_stub(stub_override, out_path)
	if serr != 0 do return serr
	defer delete(stub)
	want := "MZ" if target == "pe64" else "\x7FELF"
	if !strings.has_prefix(string(stub), want) {
		fmt.eprintfln("loki-c: %s isn't a runner for %s", stub_path, target)
		return 1
	}
	if !loki.payload_write_executable(stub, image, loki.NATIVE_MAGIC, out_path) {
		fmt.eprintln("loki-c: failed to write output binary", out_path)
		return 1
	}
	make_executable_if_posix(out_path)
	fmt.printf("loki-c: built native %s binary '%s' (%d functions, %d bytes of code%s)\n",
		target, out_path, len(info.funcs), len(info.text), ", uses SDL3" if loki_modules.uses_sdl(vm) else "")
	return 0
}

// The program without a runner. ok = false: it needs one.
compile_tiny :: proc(src: ^loki.Program, out_path, target: string, emit_asm, run_now: bool) -> (code: int, ok: bool) {
	// What a runtime error does depends on the target, so -run gets its own code.
	exe_target := loki.Aot_Target.Pe64 if target == "pe64" else loki.Aot_Target.Elf64
	prog, aot_info, nerr := compile_native_prog(src, exe_target)
	if nerr != "" do return 0, false
	defer loki_asm.program_destroy(&prog)
	defer loki.aot_output_destroy(&aot_info)

	if emit_asm {
		listing, _ := format_native_listing(src, exe_target)
		defer delete(listing)
		fmt.print(listing)
	}
	if run_now {
		if code = run_native_program(src); code != 0 do return code, true
	}
	if out_path == "" do return 0, true

	written, werr := (loki_asm.write_pe64_prog if target == "pe64" else loki_asm.write_elf64_prog)(&prog, out_path)
	if !written {
		fmt.eprintln("loki-c: failed to write the executable:", werr)
		return 1, true
	}
	size: i64
	if fi, serr := os.stat(out_path, context.temp_allocator); serr == nil do size = i64(fi.size)
	fmt.printf("loki-c: built native %s binary '%s' (%d bytes, .text=%dB, .data=%dB)\n",
		target, out_path, size, len(prog.text), len(prog.data))
	return 0, true
}

print_code :: proc(info: loki.Native_Info) {
	fmt.printfln("; x86-64 code by loki-c -native: %d bytes", len(info.text))
	for f in info.funcs {
		fmt.printfln("%s: ; offset=0x%04X, size=%d bytes", f.name, f.offset, f.size)
		for pos := f.offset; pos < f.offset + f.size; pos += 16 {
			fmt.printf("    %04X:", pos)
			for b in info.text[pos:min(pos + 16, f.offset + f.size)] do fmt.printf(" %02X", b)
			fmt.println()
		}
	}
}

// Runs a program's main() in this process, as its executable would.
run_image :: proc(image: []u8) -> int {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	loki_modules.register(vm)
	defer loki_modules.shutdown()
	if !loki.vm_load_native(vm, image) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	if !loki.vm_has_function(vm, "main") || loki.vm_native_tests(vm) {
		fmt.eprintln("loki-c: -run only runs main(): build an executable with -o")
		return 1
	}
	r, ok := loki.vm_call(vm, "main")
	if !ok {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	defer loki.vm_release(vm, r)
	if loki.is_error(r) {
		fmt.eprintln("error:", loki.error_story(r))
		return 1
	}
	return int(loki.as_int(r)) if loki.is_int(r) else 0
}

// Runs the program in memory and prints what main() returned.
run_native_program :: proc(src: ^loki.Program) -> int {
	prog, aot_info, nerr := compile_native_prog(src, .Run)
	if nerr != "" {
		fmt.eprintln("loki-c:", nerr)
		return 1
	}
	defer loki_asm.program_destroy(&prog)
	defer loki.aot_output_destroy(&aot_info)
	buf, jerr := loki_asm.jit_alloc_prog(&prog)
	if jerr != "" {
		fmt.eprintln("loki-c: JIT error:", jerr)
		return 1
	}
	defer loki_asm.jit_free(&buf)
	res, cerr := loki_asm.jit_call_i64(buf, nil)
	if cerr != "" {
		fmt.eprintln("loki-c: execution error:", cerr)
		return 1
	}
	if msg := (^[^]u8)(loki_asm.jit_data_ptr(buf, &prog, "_rt_msg")); msg != nil && msg^ != nil {
		n := (^int)(loki_asm.jit_data_ptr(buf, &prog, "_rt_len"))^
		fmt.eprint(string(msg^[:n]))
		return 1
	}
	fmt.println(res)
	return 0
}

// ---------------------------------------------------------------------------
// Mode 2: Full-Loki Standalone Executable Bundler (default)
// ---------------------------------------------------------------------------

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

default_output_path :: proc(script: string, native_mode: bool, native_target: string) -> string {
	base := strings.trim_suffix(script, ".loki")
	if sl := strings.last_index_any(base, "/\\"); sl >= 0 {
		base = base[sl + 1:]
	}
	if native_mode {
		return fmt.aprintf("%s.exe", base) if native_target == "pe64" else strings.clone(base)
	}
	when ODIN_OS == .Windows {
		return fmt.aprintf("%s.exe", base)
	} else {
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
