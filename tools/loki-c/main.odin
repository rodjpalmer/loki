// loki-c: compiles Loki scripts into standalone executable binaries.
//
// Two compilation modes:
//   1. Default (full-Loki standalone binary):
//      Validates and bundles the script + all imported local & std: modules into
//      a self-contained executable (zero .loki files needed at runtime, 100% of
//      Loki features & modules supported). Uses loki-cli stub for CLI/server
//      scripts, or loki stub (-gui, also auto-detected) for SDL3/audio/UI apps.
//
//   2. Direct native x86-64 (-native):
//      Compiles pure-compute Loki bytecode directly to x86-64 machine code via
//      loki/asm and emits a tiny zero-VM standalone PE64 (.exe) or ELF64 binary
//      (or prints the assembly with -emit-asm, or runs via W^X JIT with -run).
//
// Build:
//   odin build tools/loki-c -o:speed -out:loki-c.exe          (Windows)
//   odin build tools/loki-c -o:speed -out:bin/loki-c          (Linux / macOS)
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import loki "../../loki"
import loki_asm "../../loki/asm"
import loki_audio "../../loki/audio"
import loki_data "../../loki/data"
import loki_fs "../../loki/fs"
import loki_markdown "../../loki/markdown"
import loki_net "../../loki/net"
import loki_sdl3 "../../loki/sdl3"
import loki_sys "../../loki/sys"
import loki_term "../../loki/term"
import loki_time "../../loki/time"
import loki_ui "../../loki/ui"

USAGE :: `usage: loki-c [options] script.loki
  -o <path>              output executable path (default: <script>.exe on Windows, <script> on POSIX)
  -gui                   bundle with the SDL3/audio/UI runtime stub (auto-detected if script uses sdl:/audio/frame)
  -stub:<path>           override runtime stub executable path (for standalone bundle mode)
  -collection:name=dir   add an import collection (import "name:module";)
  -native                compile directly to zero-VM x86-64 machine code via loki/asm (numeric/control-flow subset)
  -target:pe64|elf64     output binary format for -native (default: pe64 on Windows, elf64 on POSIX)
  -emit-asm              print generated x86-64 Intel assembly (-native mode)
  -run                   assemble and execute -native code immediately via W^X JIT
`

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	script := ""
	out_path := ""
	stub_override := ""
	force_gui := false
	native_mode := false
	emit_asm := false
	run_native := false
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
		case arg == "-gui":
			force_gui = true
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
		return compile_native(script, out_path, native_target, emit_asm, run_native, collections[:])
	}
	return compile_standalone(script, out_path, force_gui, stub_override, collections[:])
}

// ---------------------------------------------------------------------------
// Mode 1: Direct Native x86-64 AOT Compiler (-native)
// ---------------------------------------------------------------------------

compile_native :: proc(
	script, out_path, target: string,
	emit_asm, run_now: bool,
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
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])
	vm.use_jit = false

	if !loki.vm_load(vm, string(src_bytes), script, run_init = false) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)

	// What a runtime error does depends on the target, so -run gets its own code.
	exe_target := Native_Target.Pe64 if target == "pe64" else Native_Target.Elf64

	if emit_asm {
		asm_src, nerr := compile_native_x86(vm.prog, exe_target)
		if nerr != "" {
			fmt.eprintln("loki-c:", nerr)
			return 1
		}
		defer delete(asm_src)
		fmt.print(asm_src)
	}
	if run_now {
		if code := run_native_program(vm.prog); code != 0 do return code
	}
	if out_path == "" do return 0

	prog, ok := assemble_native(vm.prog, exe_target)
	if !ok do return 1
	defer loki_asm.program_destroy(&prog)

	if out_path != "" {
		if target == "pe64" {
			ok, werr := loki_asm.write_pe64_prog(&prog, out_path)
			if !ok {
				fmt.eprintln("loki-c: failed to write PE64:", werr)
				return 1
			}
		} else {
			ok, werr := loki_asm.write_elf64_prog(&prog, out_path)
			if !ok {
				fmt.eprintln("loki-c: failed to write ELF64:", werr)
				return 1
			}
		}
		if fi, serr := os.stat(out_path, context.temp_allocator); serr == nil {
			fmt.printf("loki-c: built native %s binary '%s' (%d bytes, .text=%dB, .data=%dB)\n",
				target, out_path, fi.size, len(prog.text), len(prog.data))
		} else {
			fmt.printf("loki-c: built native %s binary '%s'\n", target, out_path)
		}
	}
	return 0
}

assemble_native :: proc(src: ^loki.Program, target: Native_Target) -> (prog: loki_asm.Program, ok: bool) {
	asm_src, nerr := compile_native_x86(src, target)
	if nerr != "" {
		fmt.eprintln("loki-c:", nerr)
		return {}, false
	}
	defer delete(asm_src)
	aerr: string
	prog, aerr = loki_asm.assemble_program(asm_src)
	if aerr != "" {
		fmt.eprintln("loki-c: internal x86-64 assembly error:", aerr)
		return {}, false
	}
	return prog, true
}

// Runs the program in memory and prints what main() returned.
run_native_program :: proc(src: ^loki.Program) -> int {
	prog, ok := assemble_native(src, .Run)
	if !ok do return 1
	defer loki_asm.program_destroy(&prog)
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

// Does this source use something only the SDL3 runner has?
script_needs_gui :: proc(src: string) -> bool {
	return strings.contains(src, "\"sdl:") ||
		strings.contains(src, "\"loki:audio\"") ||
		strings.contains(src, "\"loki:ui_sdl\"") ||
		strings.contains(src, "window_open(") ||
		strings.contains(src, "window_open_3d(")
}

// Compiles the script in a VM with the same modules as the runner it is for,
// which also reads every imported file through vm.read_file. Runs no script code.
load_for_bundle :: proc(src, entry: string, collections: map[string]string, gui: bool) -> (has_frame: bool, err: string) {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	vm.use_jit = false
	if gui {
		loki_sdl3.register(vm)
		loki_audio.register(vm)
	}
	defer if gui {
		loki_audio.shutdown()
		loki_sdl3.shutdown()
	}
	loki_asm.register(vm)
	defer loki_asm.shutdown()
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, nil)
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	if gui {
		loki_ui.register_sdl(vm)
		// Runner clock declarations (matching tools/loki/main.odin)
		loki.vm_add_prelude(vm, "runner", `
extern void  set_fps(int fps);
extern void  set_tick_rate(int hz);
extern float tick_alpha();
extern int   ticks();
extern float fps();
`)
		nop := proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return {} }
		for name in ([]string{"set_fps", "set_tick_rate", "tick_alpha", "ticks", "fps"}) {
			loki.vm_bind(vm, name, nop)
		}
	}
	loki_data.register(vm)
	defer loki_data.shutdown()
	loki_net.register(vm)
	defer loki_net.shutdown()

	for k, v in collections do loki.vm_add_collection(vm, k, v)
	vm.read_file = capture_read_file

	if !loki.vm_load(vm, src, entry, run_init = false) do return false, strings.clone(loki.vm_error(vm))
	has_frame = loki.vm_has_function(vm, "frame")
	// A script with frame() is loaded again for the GUI: warn only then.
	if gui || !has_frame {
		for w in loki.vm_warnings(vm) do fmt.eprintln(w)
	}
	return has_frame, ""
}

compile_standalone :: proc(
	script, out_path: string,
	force_gui: bool,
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

	// What loads without SDL3 and has no frame() runs in loki-cli. Trying it is
	// surer than searching the text: imported modules count and comments don't.
	use_gui := force_gui
	headless_err := ""
	defer delete(headless_err)
	if !use_gui {
		has_frame: bool
		has_frame, headless_err = load_for_bundle(entry_src, virtual_entry, bundle_cols, false)
		use_gui = has_frame || headless_err != ""
	}
	if use_gui {
		_, gui_err := load_for_bundle(entry_src, virtual_entry, bundle_cols, true)
		defer delete(gui_err)
		if gui_err != "" {
			// Wrong either way. Show the error of the runner it was meant for.
			wants_gui := force_gui || headless_err == ""
			for _, src in cs.captured do wants_gui ||= script_needs_gui(src)
			fmt.eprintln(gui_err if wants_gui else headless_err)
			return 1
		}
	}

	// Locate the runtime stub binary (loki-cli or loki).
	stub_path, ok := find_stub(use_gui, stub_override)
	if !ok {
		want := "loki" if use_gui else "loki-cli"
		fmt.eprintf("loki-c: could not find runtime stub '%s' (build it first or pass -stub:<path>)\n", want)
		return 1
	}

	stub_bytes, serr := os.read_entire_file(stub_path, context.allocator)
	if serr != nil {
		fmt.eprintln("loki-c: can't read runtime stub", stub_path)
		return 1
	}
	defer delete(stub_bytes)

	if same_file(out_path, stub_path) {
		fmt.eprintf("loki-c: the output '%s' would overwrite the runtime stub: choose another name with -o\n", out_path)
		return 2
	}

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

	mode_str := "standalone GUI (SDL3)" if use_gui else "standalone CLI (zero-DLL)"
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

find_stub :: proc(gui: bool, override: string) -> (string, bool) {
	if override != "" {
		if os.is_file(override) do return override, true
		return "", false
	}
	when ODIN_OS == .Windows {
		name := "loki.exe" if gui else "loki-cli.exe"
	} else {
		name := "loki" if gui else "loki-cli"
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
