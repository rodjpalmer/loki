// loki-tp: Loki-to-Odin transpiler & native LLVM compiler.
//
// Parses, type-checks, and monomorphizes a Loki script (plus all local & std:
// imports) through Loki's real frontend, transpiles the typed program into a
// single Odin source file, and invokes `odin build` (LLVM) to produce a native
// executable. The file needs only Odin's core: library, unless the script calls
// native functions of modules (loki:json, loki:fs, ...): those are linked in from
// Loki's own packages.
//
// Build:
//   odin build tools/loki-tp -o:speed -out:bin/loki-tp.exe        (Windows)
//   odin build tools/loki-tp -o:speed -out:bin/loki-tp        (Linux / macOS)
package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import loki "../../loki"

USAGE :: `usage: loki-tp [options] script.loki or folder
  -o <path>              output executable path (or .odin path with -emit-odin)
  -emit-odin             emit transpiled Odin source only (to stdout, or to -o <path>)
  -keep-odin <path>      also save generated Odin source while compiling to a binary
  -test                  make a program that runs the script's test blocks
  -run                   transpile, compile with Odin, and execute immediately
  -O0 | -O1 | -O2 | -O3  Odin optimization level (none/minimal/size/speed; default: -O3)
  -debug                 pass -debug to odin build
  -collection:name=dir   add an import collection (import "name:module";)
  -loki:<dir>            where Loki's source is (the directory that has loki/ in it),
                         for scripts that call functions of modules like loki:json;
                         default: next to loki-tp, or the current directory
`

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	script := ""
	out_path := ""
	keep_odin := ""
	emit_odin := false
	run_now := false
	opt_flag := "-o:speed"
	debug_flag := false
	has_std := false
	collections: [dynamic][2]string
	defer delete(collections)
	loki_dir := ""
	tests := false
	script_args: [dynamic]string
	defer delete(script_args)

	args := os.args[1:]
	after_dd := false
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		if after_dd {
			append(&script_args, arg)
			continue
		}
		if arg == "--" {
			after_dd = true
			continue
		}
		switch {
		case arg == "-o" || arg == "--out":
			if i + 1 >= len(args) {
				fmt.eprintln("loki-tp: -o requires an output path")
				return 2
			}
			i += 1
			out_path = args[i]
		case strings.has_prefix(arg, "-o:"):
			out_path = arg[3:]
		case arg == "-keep-odin":
			if i + 1 >= len(args) {
				fmt.eprintln("loki-tp: -keep-odin requires a path")
				return 2
			}
			i += 1
			keep_odin = args[i]
		case strings.has_prefix(arg, "-keep-odin:"):
			keep_odin = arg[len("-keep-odin:"):]
		case arg == "-emit-odin":
			emit_odin = true
		case arg == "-test":
			tests = true
		case arg == "-run":
			run_now = true
		case arg == "-O0": opt_flag = "-o:none"
		case arg == "-O1": opt_flag = "-o:minimal"
		case arg == "-O2": opt_flag = "-o:size"
		case arg == "-O3": opt_flag = "-o:speed"
		case arg == "-debug": debug_flag = true
		case strings.has_prefix(arg, "-collection:"):
			spec := arg[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 {
				fmt.eprintln("loki-tp: expected -collection:name=dir, got", arg)
				return 2
			}
			append(&collections, [2]string{spec[:eq], spec[eq + 1:]})
			if spec[:eq] == "std" do has_std = true
		case strings.has_prefix(arg, "-loki:"):
			loki_dir = arg[len("-loki:"):]
		case arg == "-h" || arg == "-help" || arg == "--help":
			fmt.print(USAGE)
			return 0
		case script == "" && strings.has_prefix(arg, "-"):
			fmt.eprintln("loki-tp: unknown option", arg)
			fmt.eprint(USAGE)
			return 2
		case:
			if script == "" {
				script = arg
			} else {
				append(&script_args, arg)
			}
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
			fmt.eprintln("loki-tp:", err)
			return 1
		}
		script, app = strings.clone(entry), strings.clone(name)
	}
	dir, meta := program_meta(script, app != script)
	about, merr := loki.meta_about(meta)
	base: loki.Meta
	if merr == "" do base, merr = loki.meta_read(meta)
	if merr != "" {
		fmt.eprintfln("loki-tp: %s/%s: %s", dir, loki.META_FILE, merr)
		return 1
	}
	if about.name == "" do about.name = stem(app)
	id := base.id if base.id != "" else stem(app)
	assets := fmt.aprintf("%s/assets", dir)
	resources: []u8
	when ODIN_OS == .Windows {
		if meta != "" && !tests && !emit_odin {
			if resources, merr = make_resources(about, dir); merr != "" {
				fmt.eprintln("loki-tp:", merr)
				return 1
			}
		}
	}

	if !has_std {
		if dir, ok := find_std(); ok {
			append(&collections, [2]string{"std", dir})
		}
	}

	src_bytes, rerr := os.read_entire_file(script, context.allocator)
	if rerr != nil {
		fmt.eprintln("loki-tp: can't read", script)
		return 1
	}
	defer delete(src_bytes)

	// A script with frame(), or that only loads with SDL3, is for tools/loki.
	modules := MODULES
	vm, loaded := load(string(src_bytes), script, modules, collections[:])
	defer loki.vm_destroy(vm)
	if !loaded || loki.vm_has_function(vm, "frame") {
		modules = GUI_MODULES
		gui: ^loki.VM
		gui, loaded = load(string(src_bytes), script, modules, collections[:])
		if !loaded {
			// Wrong either way. Show the error of the runner it was meant for.
			wants_gui := loki.vm_has_function(vm, "frame") || script_needs_gui(string(src_bytes))
			fmt.eprintln(loki.vm_error(gui if wants_gui else vm))
			loki.vm_destroy(gui)
			return 1
		}
		vm, gui = gui, vm
		loki.vm_destroy(gui)
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)

	has_sdl := slice.contains(modules, "sdl3")
	odin_src, needs_host, terr := transpile_program(vm.prog, tests, nil, has_sdl)
	host: Host
	if terr == "" && needs_host {
		if loki_dir == "" {
			ok: bool
			if loki_dir, ok = find_loki_source(); !ok {
				fmt.eprintln("loki-tp: this script calls functions of Loki's modules, which are built from Loki's source: say where that is with -loki:<dir> (the directory that has loki/ in it)")
				return 1
			}
		}
		if !os.is_file(fmt.tprintf("%s/loki/host.odin", loki_dir)) {
			fmt.eprintfln("loki-tp: no Loki source in '%s' (there should be a loki/ in it)", loki_dir)
			return 1
		}
		if !tests do host.id = id
		vm2, lerr := load_for_host(string(src_bytes), script, collections[:], modules, &host)
		if lerr != "" {
			fmt.eprintln(lerr)
			return 1
		}
		// The zip goes next to the Odin file, whose #load reads it
		if has_files(assets) {
			if "app.Files" not_in vm2.prog.type_by_name {
				fmt.eprintln("loki-tp: the assets aren't in the program, as it doesn't use loki:app")
			} else if emit_odin && out_path == "" {
				fmt.eprintln("loki-tp: the assets aren't in this source: give it a name with -o")
			} else {
				host.assets = fmt.aprintf("%s.assets.zip", stem(out_path if emit_odin else keep_odin if keep_odin != "" else "main.odin"))
			}
		}
		odin_src, _, terr = transpile_program(vm2.prog, tests, &host, has_sdl)
	}
	if terr != "" {
		fmt.eprintln(terr)
		return 1
	}
	defer delete(odin_src)

	// Writes it, and says how many there are
	pack_assets :: proc(host: ^Host, odin_file, assets: string) -> (count: int, ok: bool) {
		if host.assets == "" do return 0, true
		to := odin_file[:strings.last_index_any(odin_file, "/\\") + 1]
		err: string
		if count, err = loki.assets_write(fmt.tprintf("%s%s", to, host.assets), assets); err != "" {
			fmt.eprintln("loki-tp:", err)
			return 0, false
		}
		return count, true
	}

	if emit_odin {
		if out_path != "" {
			if _, ok := pack_assets(&host, out_path, assets); !ok do return 1
			if werr := os.write_entire_file(out_path, transmute([]u8)odin_src); werr != nil {
				fmt.eprintln("loki-tp: failed to write", out_path)
				return 1
			}
			fmt.printf("loki-tp: wrote Odin source '%s' (%d bytes)\n", out_path, len(odin_src))
		} else {
			fmt.print(odin_src)
		}
		return 0
	}

	if keep_odin != "" {
		if werr := os.write_entire_file(keep_odin, transmute([]u8)odin_src); werr != nil {
			fmt.eprintln("loki-tp: failed to write", keep_odin)
			return 1
		}
	}

	// Determine output binary path & temporary Odin file path.
	temp_dir := ""
	if keep_odin == "" || (run_now && out_path == "") {
		td, tderr := os.make_directory_temp(".", ".loki-tp-*", context.allocator)
		if tderr != nil {
			td, tderr = os.make_directory_temp("", "loki-tp-*", context.allocator)
			if tderr != nil {
				fmt.eprintln("loki-tp: failed to create temp directory")
				return 1
			}
		}
		temp_dir = td
	}
	defer if temp_dir != "" {
		_ = os.remove_all(temp_dir)
		delete(temp_dir)
	}

	odin_file := keep_odin
	if odin_file == "" {
		odin_file = fmt.tprintf("%s/main.odin", temp_dir)
		if werr := os.write_entire_file(odin_file, transmute([]u8)odin_src); werr != nil {
			fmt.eprintln("loki-tp: failed to write temporary Odin file")
			return 1
		}
	}

	asset_count, packed := pack_assets(&host, odin_file, assets)
	if !packed do return 1

	exe_path := out_path
	if exe_path == "" {
		if run_now {
			when ODIN_OS == .Windows {
				exe_path = fmt.tprintf("%s/app.exe", temp_dir)
			} else {
				exe_path = fmt.tprintf("%s/app", temp_dir)
			}
		} else {
			exe_path = default_output_path(app)
		}
	}
	if same_file(exe_path, script) {
		fmt.eprintf("loki-tp: output '%s' would overwrite the script: choose another name with -o\n", exe_path)
		return 2
	}

	// Invoke `odin build <odin_file> -file <opt_flag> [-debug] -out:<exe_path>`
	cmd := make([dynamic]string, context.temp_allocator)
	append(&cmd, "odin", "build", odin_file, "-file", opt_flag)
	if debug_flag do append(&cmd, "-debug")
	if needs_host do append(&cmd, fmt.tprintf("-collection:lokisrc=%s", loki_dir))
	append(&cmd, fmt.tprintf("-out:%s", exe_path))
	when ODIN_OS == .Windows {
		// loki:vm brings SDL3 for the scripts it runs: load it when one uses it
		if len(resources) > 0 {
			res := fmt.tprintf("%s.res", strings.trim_suffix(odin_file, ".odin"))
			if os.write_entire_file(res, resources) == nil do append(&cmd, fmt.tprintf("-resource:%s", res))
		}
		if needs_host do append(&cmd, "-extra-linker-flags:/DELAYLOAD:SDL3.dll /DELAYLOAD:SDL3_image.dll /DELAYLOAD:SDL3_ttf.dll delayimp.lib")
	}

	state, stdout, stderr, perr := os.process_exec(os.Process_Desc{command = cmd[:]}, context.temp_allocator)
	if len(resources) > 0 do _ = os.remove(fmt.tprintf("%s.res", strings.trim_suffix(odin_file, ".odin")))
	if perr != nil {
		fmt.eprintln("loki-tp: failed to invoke 'odin' (is odin on PATH?):", perr)
		return 1
	}
	if !state.exited || state.exit_code != 0 {
		if len(stdout) > 0 do fmt.eprint(string(stdout))
		if len(stderr) > 0 do fmt.eprint(string(stderr))
		fmt.eprintln("loki-tp: odin build failed")
		return 1
	}

	dlls, no_dlls: []string
	when ODIN_OS == .Windows {
		if host_has(&host, "sdl3") do dlls, no_dlls = copy_dlls(exe_path, assets if host.assets != "" else "")
	}
	if len(no_dlls) > 0 do fmt.eprintfln("loki-tp: the program needs %s next to it, which I can't find", strings.join(no_dlls, ", ", context.temp_allocator))

	if run_now {
		rcmd := make([dynamic]string, context.temp_allocator)
		append(&rcmd, exe_path)
		for a in script_args do append(&rcmd, a)
		rstate, rstdout, rstderr, rperr := os.process_exec(os.Process_Desc{command = rcmd[:]}, context.temp_allocator)
		if rperr != nil {
			fmt.eprintln("loki-tp: failed to run compiled binary:", rperr)
			return 1
		}
		if len(rstdout) > 0 do fmt.print(string(rstdout))
		if len(rstderr) > 0 do fmt.eprint(string(rstderr))
		return rstate.exit_code
	}

	if fi, serr := os.stat(exe_path, context.temp_allocator); serr == nil {
		fmt.printf("loki-tp: built native Odin binary '%s' (%d bytes, %s)\n", exe_path, fi.size, opt_flag)
	} else {
		fmt.printf("loki-tp: built native Odin binary '%s' (%s)\n", exe_path, opt_flag)
	}
	if asset_count > 0 do fmt.printfln("loki-tp: with %d asset%s in it", asset_count, "" if asset_count == 1 else "s")
	if len(dlls) > 0 do fmt.printfln("loki-tp: it needs these next to it: %s", strings.join(dlls, ", ", context.temp_allocator))
	return 0
}

load :: proc(src, script: string, modules: []string, collections: [][2]string) -> (vm: ^loki.VM, ok: bool) {
	vm = new_vm(modules)
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])
	ok = loki.vm_load(vm, src, script, run_init = false)
	return
}

script_needs_gui :: proc(src: string) -> bool {
	for s in ([]string{"\"sdl:", "\"loki:audio\"", "\"loki:ui_sdl\"", "window_open"}) {
		if strings.contains(src, s) do return true
	}
	return false
}

// The name of a file without its folder and .loki or .odin
stem :: proc(path: string) -> string {
	base := path[strings.last_index_any(path, "/\\") + 1:]
	return strings.trim_suffix(strings.trim_suffix(base, ".loki"), ".odin")
}

default_output_path :: proc(script: string) -> string {
	base := stem(script)
	when ODIN_OS == .Windows {
		return fmt.tprintf("%s.exe", base)
	} else {
		// The folder itself has that name: into it
		if os.is_directory(base) do return fmt.tprintf("%s/%s", base, base)
		return base
	}
}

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
