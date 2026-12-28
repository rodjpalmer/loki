// loki-cli: headless, zero-DLL runner for Loki CLI scripts, servers, data jobs,
// and automated test suites.
//
//     odin build tools/loki-cli -out:loki-cli.exe                  (Windows)
//     mkdir -p bin && odin build tools/loki-cli -out:bin/loki-cli  (Linux, macOS)
//
// Registers all pure-Odin modules (loki:io, loki:json, loki:pack, loki:uuid,
// loki:math, loki:compress, loki:encode, loki:regex, loki:fs, loki:net,
// loki:sys, loki:time, loki:data) and the std: collection — with no SDL3,
// no synth, no external DLLs, and no SDL prelude globals.
package main

import "core:fmt"
import "core:os"
import "core:strings"
import loki "../../loki"
import loki_asm "../../loki/asm"
import loki_data "../../loki/data"
import loki_fs "../../loki/fs"
import loki_markdown "../../loki/markdown"
import loki_net "../../loki/net"
import loki_repl "../../loki/repl"
import loki_sys "../../loki/sys"
import loki_term "../../loki/term"
import loki_time "../../loki/time"
import loki_ui "../../loki/ui"

USAGE :: `usage: loki-cli [options] [script.loki [-- script args...]]
  (no script)            start the interactive Loki REPL
  -i                     run script (if given) and enter the interactive REPL
  -collection:name=dir   add an import collection (import "name:module";)
  -check                 compile only
  -test                  run all test "..." { ... } blocks
  -jit, -no-jit          run functions that only compute with numbers as native
                         code (default), or interpret everything
  -dis:function          print a function's bytecode, and whether the JIT compiles it
`

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	if bundle, has_bundle := loki.bundle_read_self(); has_bundle {
		defer loki.bundle_destroy(&bundle)
		return run_bundled(&bundle, os.args[1:])
	}

	script := ""
	check_only := false
	run_tests := false
	interactive := false
	dis := ""
	has_std := false
	use_jit := true
	collections: [dynamic][2]string
	defer delete(collections)
	script_args: [dynamic]string
	defer delete(script_args)

	for arg in os.args[1:] {
		if script != "" {
			if len(script_args) == 0 && arg == "--" do continue
			append(&script_args, arg)
			continue
		}
		switch {
		case strings.has_prefix(arg, "-collection:"):
			spec := arg[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 {
				fmt.eprintln("loki-cli: expected -collection:name=dir, got", arg)
				return 2
			}
			append(&collections, [2]string{spec[:eq], spec[eq + 1:]})
			if spec[:eq] == "std" do has_std = true
		case arg == "-jit":
			use_jit = true
		case arg == "-no-jit":
			use_jit = false
		case arg == "-check":
			check_only = true
		case arg == "-test":
			run_tests = true
		case arg == "-i" || arg == "-repl":
			interactive = true
		case strings.has_prefix(arg, "-dis:"):
			dis = arg[len("-dis:"):]
		case arg == "-h" || arg == "-help" || arg == "--help":
			fmt.print(USAGE)
			return 0
		case strings.has_prefix(arg, "-"):
			fmt.eprintln("loki-cli: unknown option", arg)
			fmt.eprint(USAGE)
			return 2
		case:
			script = arg
		}
	}
	if script == "" && (check_only || run_tests || dis != "") {
		fmt.eprint(USAGE)
		return 2
	}

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	if !use_jit do vm.use_jit = false
	loki_asm.register(vm)
	defer loki_asm.shutdown()
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, script_args[:])
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	loki_data.register(vm)
	defer loki_data.shutdown()
	loki_net.register(vm)
	defer loki_net.shutdown() // before vm_destroy, which waits for workers

	if !has_std {
		if dir, ok := find_std(); ok {
			loki.vm_add_collection(vm, "std", dir)
		}
	}
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])

	if script == "" {
		return loki_repl.run(vm, "Loki REPL (loki-cli)")
	}

	src_bytes, rerr := os.read_entire_file(script, context.allocator)
	if rerr != nil {
		fmt.eprintln("loki-cli: can't read", script)
		return 1
	}
	defer delete(src_bytes)

	if !loki.vm_load(vm, string(src_bytes), script) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)

	if check_only {
		fmt.println("ok:", strings.join(loki.vm_source_files(vm), ", ", context.temp_allocator))
		return 0
	}
	if dis != "" {
		if !loki.vm_has_function(vm, dis) {
			fmt.eprintf("loki-cli: no function '%s'\n", dis)
			return 1
		}
		fmt.print(loki.vm_disassemble(vm, dis))
		fmt.println(loki.vm_jit_status(vm, dis))
		return 0
	}
	if run_tests {
		total := loki.vm_test_count(vm)
		if total == 0 {
			fmt.println("0 tests found")
			return 0
		}
		passed := 0
		for i in 0 ..< total {
			name, err, ok := loki.vm_run_test(vm, i)
			if ok {
				fmt.printf("PASS  %s\n", name)
				passed += 1
			} else {
				fmt.printf("FAIL  %s\n  %s\n", name, err)
			}
		}
		fmt.printf("%d/%d tests passed\n", passed, total)
		return 0 if passed == total else 1
	}

	if loki.vm_has_function(vm, "main") {
		r, ok := loki.vm_call(vm, "main")
		if !ok {
			fmt.eprintln(loki.vm_error(vm))
			if !interactive do return 1
		} else {
			defer loki.vm_release(vm, r)
			if loki.is_error(r) {
				fmt.eprintln("error:", loki.error_message(r))
				if !interactive do return 1
			} else if !interactive && loki.is_int(r) {
				return int(loki.as_int(r))
			}
		}
	} else if !interactive {
		fmt.eprintln("loki-cli:", script, "does not define main()")
		return 1
	}

	if interactive {
		return loki_repl.run(vm, "Loki REPL (loki-cli)", script, string(src_bytes))
	}
	return 0
}

run_bundled :: proc(bundle: ^loki.Bundle, args: []string) -> int {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	loki_asm.register(vm)
	defer loki_asm.shutdown()
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, args)
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	loki_data.register(vm)
	defer loki_data.shutdown()
	loki_net.register(vm)
	defer loki_net.shutdown()

	if !loki.vm_load_bundle(vm, bundle) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	if !loki.vm_has_function(vm, "main") {
		fmt.eprintln("error: bundled script does not define main()")
		return 1
	}
	r, ok := loki.vm_call(vm, "main")
	if !ok {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	defer loki.vm_release(vm, r)
	if loki.is_error(r) {
		fmt.eprintln("error:", loki.error_message(r))
		return 1
	}
	if loki.is_int(r) do return int(loki.as_int(r))
	return 0
}

find_std :: proc() -> (string, bool) {
	if os.is_directory("std") do return "std", true
	if exe, err := os.get_executable_directory(context.temp_allocator); err == nil {
		for rel in ([]string{"/std", "/../std"}) {
			cand := strings.concatenate({exe, rel}, context.temp_allocator)
			if os.is_directory(cand) do return cand, true
		}
	}
	return "", false
}
