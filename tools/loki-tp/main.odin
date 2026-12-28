// loki-tp: Loki-to-Odin transpiler & native LLVM compiler.
//
// Parses, type-checks, and monomorphizes a Loki script (plus all local & std:
// imports) through Loki's real frontend, transpiles the typed program into a
// single self-contained Odin source file, and invokes `odin build` (LLVM) to
// produce a native executable.
//
// Build:
//   odin build tools/loki-tp -o:speed -out:loki-tp.exe        (Windows)
//   odin build tools/loki-tp -o:speed -out:bin/loki-tp        (Linux / macOS)
package main

import "core:fmt"
import "core:os"
import "core:strings"
import loki "../../loki"
import loki_sys "../../loki/sys"

USAGE :: `usage: loki-tp [options] script.loki
  -o <path>              output executable path (or .odin path with -emit-odin)
  -emit-odin             emit transpiled Odin source only (to stdout, or to -o <path>)
  -keep-odin <path>      also save generated Odin source while compiling to a binary
  -run                   transpile, compile with Odin, and execute immediately
  -O0 | -O1 | -O2 | -O3  Odin optimization level (none/minimal/size/speed; default: -O3)
  -debug                 pass -debug to odin build
  -collection:name=dir   add an import collection (import "name:module";)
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

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	vm.use_jit = false
	loki_sys.register(vm, nil)
	// Register runner clock/sleep stubs if script uses time()/sleep().
	loki.vm_add_prelude(vm, "loki_tp_time", "extern float time();\nextern void sleep(int ms);\n")
	nop := proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return {} }
	loki.vm_bind(vm, "time", nop)
	loki.vm_bind(vm, "sleep", nop)
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])

	if !loki.vm_load(vm, string(src_bytes), script, run_init = false) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)

	odin_src, terr := transpile_program(vm.prog)
	if terr != "" {
		fmt.eprintln(terr)
		return 1
	}
	defer delete(odin_src)

	if emit_odin {
		if out_path != "" {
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

	exe_path := out_path
	if exe_path == "" {
		if run_now {
			when ODIN_OS == .Windows {
				exe_path = fmt.tprintf("%s/app.exe", temp_dir)
			} else {
				exe_path = fmt.tprintf("%s/app", temp_dir)
			}
		} else {
			exe_path = default_output_path(script)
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
	append(&cmd, fmt.tprintf("-out:%s", exe_path))

	state, stdout, stderr, perr := os.process_exec(os.Process_Desc{command = cmd[:]}, context.temp_allocator)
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
	return 0
}

default_output_path :: proc(script: string) -> string {
	base := strings.trim_suffix(script, ".loki")
	if sl := strings.last_index_any(base, "/\\"); sl >= 0 {
		base = base[sl + 1:]
	}
	when ODIN_OS == .Windows {
		return fmt.tprintf("%s.exe", base)
	} else {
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
