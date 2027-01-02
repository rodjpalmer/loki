// loki: runs any Loki script: games, tools, servers, tests. Without one it
// starts the interactive prompt.
//
//     odin build tools/loki -out:bin/loki.exe                  (Windows)
//     mkdir -p bin && odin build tools/loki -out:bin/loki  (Linux, macOS)
//     loki apps/loderunner/loderunner.loki
//
// Not -out:loki at the repository root: that is the package's folder.
//
// What the script defines decides how it runs:
//
//     bool frame(float dt)   a game: called every frame until it returns false.
//                            Optional: bool init() first, void shutdown() last,
//                            and void tick(): called at a fixed rate (default
//                            60 a second) however fast frames come, for game
//                            logic that must run at a steady rate. If frame,
//                            init or tick returns an error (bool! frame), it
//                            is handled like a runtime error.
//                            Every source file (the script and its imports) is
//                            watched, and saving one reloads the code in place.
//     main()                 a program: called once. If it returns an int,
//                            that is the exit code. If it returns an error
//                            (void! main, int! main), that is printed and the
//                            exit code is 1.
//
// A bundle that wants more than its own files asks the user for it first: ask.odin.
//
// Options:
//     -fps:N                 at most N frames a second (default: the display's
//                            refresh rate, through vsync)
//     -tick:N                call tick() N times a second (default 60)
//     -mem                   print VM/native resource counts every 300 frames
//     -collection:name=dir   add an import collection: import "name:module";
//     -bastion:...           limit what the script can do to the system: see USAGE
//                            and doc/API/bastion.md
//     -bundle                make a .fenrir file of the script or folder (bundle.odin)
//     -init, -game           make the folder of a new program (init.odin)
//     -state:DIR             the folder for app.state
//     -check                 compile only: report errors and exit
//     -format, -format:check lay out scripts in the standard way (format.odin)
//     -test                  run all `test "..." { ... }` blocks and exit
//     -i, -repl              start the prompt, after the script if there is one
//     -dis:function          print a function's bytecode and exit
//
// The std collection is found automatically: ./std, then next to the
// executable, then one folder above it. -collection:std=dir overrides it.
// Scripts can import everything in loki/modules. The SDL3 library (window,
// drawing, input, sound) is added when a script uses it, together with these:
//
//     void  set_fps(int fps);          // 0: back to vsync
//     void  set_tick_rate(int hz);     // how often tick() runs
//     float tick_alpha();              // 0..1: how far between two ticks this frame
//                                      //   is, to draw moving things smoothly
//     int   ticks();                   // tick() calls so far
//     float fps();                     // measured frames a second
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import loki "../../loki"
import loki_bastion "../../loki/bastion"
import loki_modules "../../loki/modules"
import loki_repl "../../loki/repl"
import loki_sdl3 "../../loki/sdl3"
import SDL "vendor:sdl3"

USAGE :: `usage: loki [options] [script.loki or folder [-- script args...]]
  (a folder)             run its meta.toml's main, or the script named after it
  (a .fenrir file)       run that bundle, locked in the bastion: it has its assets and
                         its state, and what you allow when it asks. With
                         -bastion: options nothing is asked: they are the answer
  -bastion               run a script or folder as its bundle would: locked, with what
                         it asks for, and telling what was denied. Its state stays
                         in the folder
  -init [-game]          make the folder critter for a new program: critter.loki,
                         meta.toml and assets. -game: with a window
  -bundle [-o:FILE]      make critter.fenrir of the script or folder critter
  -associate             (Windows) open .fenrir files with this loki on a double click.
                         -associate:off undoes it
  -ask                   ask again what the bundle may do, instead of remembering it
  (no script)            start the interactive prompt
  -fps:N                 at most N frames a second (default: vsync)
  -tick:N                call the script's tick() N times a second (default 60)
  -collection:name=dir   add an import collection (import "name:module";)
  -bastion:strict        the script may only compute and print, plus what these allow:
  -bastion:root=DIR        files in this folder, which is "/" for the script,
                           and which the script itself is in
  -bastion:read=PATHS      with a root: only these in there, like /assets,/saves
  -bastion:write=PATHS       (-bastion:read alone: nothing can be written)
  -bastion:allow-net=HOSTS connect to these: api.example.com:443,*.example.org,10.0.0.0/8
  -bastion:allow-listen=HOSTS  listen on these: localhost:8080
  -bastion:allow-env=NAMES read these environment variables: LANG,GAME_*
  -bastion:allow-exec=PROGRAMS run these programs (not with a root)
  -bastion:allow=THINGS    clipboard, desktop, asm, set_env (the last two not with a root),
                           or system: everything, as for a script of your own
  -bastion:policy=FILE     the same as a JSON file
  -bastion:log             tell what was denied
  -state:DIR             where loki:app keeps the program's state
  -check                 compile only. With a meta.toml, also tell what the program uses
                         but doesn't ask for (-bundle does that too)
  -symbols               compile only and print a JSON summary of types, functions, globals,
                         modules, tests, and warnings (for editor tooling)
  -stdin                 read script source from standard input (optional filename argument
                         sets module base dir and diagnostic path)
  -format [PATHS]        lay out scripts, and all in these folders, in the one standard way:
                         only space changes. Without PATHS: this folder. - : from the
                         input to the output. -format:check only tells which would change
  -test                  run all test "..." { ... } blocks
  -i, -repl              start the prompt, after running the script if there is one
  -jit, -no-jit          run functions that only compute with numbers as native
                         code (default), or interpret everything
  -dis:function          print a function's bytecode, and whether the JIT compiles it
  -dis-asm[:function]    disassemble the program (or one function) as re-assemblable .lasm
  -no-verify             skip the bytecode verifier when loading a .lasm file
`

main :: proc() {
	code := run()
	// After a double click the window would be gone before anybody has read it
	if keep_console && own_console() {
		fmt.print("\nPress Enter to close this window")
		one: [1]u8
		for { if n, err := os.read(os.stdin, one[:]); n == 0 || err != nil || one[0] == '\n' do break }
	}
	os.exit(code)
}

keep_console := false

run :: proc() -> int {
	script := ""
	check_only := false
	dump_syms := false
	from_stdin := false
	run_tests := false
	run_repl := false
	format, format_check := false, false
	to_format: [dynamic]string
	defer delete(to_format)
	make_bundle := false
	make_new, new_game := false, false
	locked := false
	ask_again, answered := false, false
	out_path, state_dir := "", ""
	dis := ""
	dis_asm := false
	dis_asm_fn := ""
	verify_asm := true
	rules: ^loki_bastion.Profile
	has_std := false
	use_jit := true
	mem_stats := false
	collections: [dynamic][2]string
	defer delete(collections)
	script_args: [dynamic]string
	defer delete(script_args)

	for arg in os.args[1:] {
		if script != "" && !make_bundle && !make_new {
			if len(script_args) == 0 && arg == "--" do continue
			append(&script_args, arg)
			continue
		}
		if format && (arg == "-" || !strings.has_prefix(arg, "-")) {
			append(&to_format, arg)
			continue
		}
		switch {
		case arg == "-mem":
			mem_stats = true
		case arg == "-format", arg == "-format:check":
			format = true
			format_check ||= arg == "-format:check"
			if script != "" do append(&to_format, script)
			script = ""
		case strings.has_prefix(arg, "-collection:"):
			spec := arg[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 {
				fmt.eprintln("loki: expected -collection:name=dir, got", arg)
				return 2
			}
			append(&collections, [2]string{spec[:eq], spec[eq + 1:]})
			if spec[:eq] == "std" do has_std = true
		case strings.has_prefix(arg, "-fps:"):
			n, ok := strconv.parse_int(arg[len("-fps:"):])
			if !ok || n < 0 {
				fmt.eprintln("loki: expected -fps:N, got", arg)
				return 2
			}
			loki_modules.clock.fps = n
		case strings.has_prefix(arg, "-tick:"):
			n, ok := strconv.parse_int(arg[len("-tick:"):])
			if !ok || n < 1 {
				fmt.eprintln("loki: expected -tick:N (1 or more), got", arg)
				return 2
			}
			loki_modules.clock.tick_rate = n
		case arg == "-bastion":
			locked = true
		case strings.has_prefix(arg, "-bastion:"):
			if rules == nil do rules = loki_bastion.make_profile()
			if err := bastion_option(rules, arg[len("-bastion:"):]); err != "" {
				fmt.eprintfln("loki: %s: %s", arg, err)
				return 2
			}
			if arg != "-bastion:log" do answered = true
		case arg == "-ask":
			ask_again = true
		case arg == "-jit":
			use_jit = true
		case arg == "-no-jit":
			use_jit = false
		case arg == "-check":
			check_only = true
		case arg == "-symbols":
			dump_syms = true
		case arg == "-stdin":
			from_stdin = true
		case arg == "-test":
			run_tests = true
		case arg == "-repl" || arg == "-i":
			run_repl = true
		case arg == "-bundle":
			make_bundle = true
		case arg == "-init":
			make_new = true
		case arg == "-associate", arg == "-associate:off":
			if len(os.args) != 2 {
				fmt.eprintln("loki: -associate goes alone")
				return 2
			}
			return associate(arg == "-associate")
		case arg == "-game":
			new_game = true
		case strings.has_prefix(arg, "-o:"):
			out_path = arg[len("-o:"):]
		case strings.has_prefix(arg, "-state:"):
			state_dir = arg[len("-state:"):]
		case strings.has_prefix(arg, "-dis:"):
			dis = arg[len("-dis:"):]
		case arg == "-dis-asm":
			dis_asm = true
		case strings.has_prefix(arg, "-dis-asm:"):
			dis_asm = true
			dis_asm_fn = arg[len("-dis-asm:"):]
		case arg == "-no-verify":
			verify_asm = false
		case arg == "-h" || arg == "-help" || arg == "--help":
			fmt.print(USAGE)
			return 0
		case strings.has_prefix(arg, "-"):
			fmt.eprintln("loki: unknown option", arg)
			fmt.eprint(USAGE)
			return 2
		case:
			if script != "" {
				if make_new do fmt.eprintln("loki: -init takes one name, and not also", arg)
				else do fmt.eprintln("loki: -bundle takes one script or folder, and not also", arg)
				return 2
			}
			script = arg
		}
	}
	if format {
		if from_stdin {
			fmt.eprintln("loki: -format uses '-' to read from standard input, not -stdin")
			return 2
		}
		if len(os.args) != 1 + len(to_format) + 1 {
			fmt.eprintln("loki: -format only takes files and folders: leave out the other options")
			return 2
		}
		return format_files(to_format[:], format_check)
	}
	if new_game && !make_new {
		fmt.eprintln("loki: -game goes with -init")
		return 2
	}
	if make_new && (check_only || dump_syms || from_stdin || locked || run_tests || run_repl || make_bundle || out_path != "" || dis != "" || dis_asm) {
		fmt.eprintln("loki: -init only makes the folder: leave out the other options")
		return 2
	}
	if locked && make_bundle {
		fmt.eprintln("loki: -bastion runs a program, and -bundle makes a file of it: use one of them")
		return 2
	}
	if from_stdin && (locked || make_bundle || is_bundle(script)) {
		fmt.eprintln("loki: -stdin cannot be used with -bastion or -bundle")
		return 2
	}
	if from_stdin && script == "" {
		script = "stdin.loki"
	}
	if script == "" && (check_only || dump_syms || run_tests || make_bundle || make_new || locked || dis != "" || dis_asm) {
		fmt.eprint(USAGE)
		return 2
	}

	if make_new do return init_program(script, new_game)

	if !has_std {
		if dir, ok := find_std(); ok do append(&collections, [2]string{"std", dir})
	}
	if make_bundle do return bundle_program(script, out_path, collections[:])

	if ask_again && (!is_bundle(script) && !locked || answered) {
		fmt.eprintln("loki: -ask is for a bundle or -bastion, and without -bastion: options")
		return 2
	}

	given := script
	// The program of a bundle: it is locked in, as nobody knows who made it
	bundle: loki.Bundle
	pack: ^loki.Pack
	trial: Trial // the bundle of -bastion
	defer {
		delete(trial.file)
		delete(trial.state)
		delete(trial.data)
	}
	from_folder := locked && !is_bundle(script)
	bundled := from_folder || is_bundle(script)
	defer loki.bundle_destroy(&bundle)
	keep_console = bundled
	if bundled {
		if run_repl {
			fmt.eprintln("loki: -repl doesn't work with a bundle or -bastion")
			return 2
		}
		err: string
		if from_folder {
			code: int
			if bundle, pack, trial, code = try_program(script, collections[:]); code != 0 do return code
			script = trial.file
			if state_dir == "" do state_dir = trial.state
		} else if bundle, pack, err = loki.bundle_open(script); err != "" {
			fmt.eprintln("loki:", err)
			return 1
		}
		if rules == nil do rules = loki_bastion.make_profile()
		if locked do loki_bastion.allow(rules, "log", true)
		rules.takes_files = rules.root == "" // in a root the names would mean something else
	}
	defer loki.pack_close(pack)
	if bundled && strings.has_suffix(strings.to_lower(script), ".lasm") {
		fmt.eprintln("loki: .lasm is for trusted code only and cannot run in -bastion or bundles")
		return 2
	}
	if bundled && !answered && !check_only && !dump_syms && dis == "" && !dis_asm {
		if code, run_it := ask_user(rules, script, trial.data, &bundle, ask_again); !run_it {
			keep_console = false // "Don't run": it is all said
			return code
		}
	}

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	if !use_jit do vm.use_jit = false
	loki_modules.register(vm, script_args[:])
	defer loki_modules.shutdown() // before vm_destroy, which waits for workers

	if !bundled do for c in collections do loki.vm_add_collection(vm, c[0], c[1])
	if rules != nil {
		if err := loki_bastion.apply(vm, rules); err != "" {
			fmt.eprintln("loki:", err)
			return 2
		}
	}
	if bundled do for arg in script_args do give_file(vm, arg)

	if script == "" {
		return loki_repl.run(vm, "Loki")
	}

	if bundled {
		if state_dir == "" do state_dir = state_of(bundle.id)
		loki.vm_set_app_pack(vm, pack, state_dir)
	} else if !from_stdin {
		if real, allowed := loki.vm_real_path(vm, script); allowed && os.is_directory(real) {
			entry, _, err := loki.folder_script(script, real)
			if err != "" {
				fmt.eprintln("loki:", err)
				return 1
			}
			script = strings.clone(entry)
		}
	}
	// A script with rules only gets what those say
	if rules == nil {
		folder := folder_of(script)
		loki.vm_set_app_dir(vm, folder)
		if state_dir != "" do loki.vm_set_app(vm, strings.concatenate({folder, "/assets"}, context.temp_allocator), state_dir)
	}

	run_init := !check_only && !dump_syms && dis == "" && !dis_asm
	if bundled {
		if !loki.vm_load_bundle(vm, &bundle, run_init) {
			fmt.eprintln(loki.vm_error(vm))
			return 1
		}
	} else if from_stdin {
		src, rerr := os.read_entire_file(os.stdin, context.allocator)
		if rerr != nil {
			fmt.eprintln("loki: can't read standard input:", os.error_string(rerr))
			return 1
		}
		defer delete(src)
		if !load_source(vm, string(src), script, run_init, verify_asm) do return 1
	} else if !load(vm, script, run_init, verify_asm) do return 1

	if dump_syms {
		return dump_symbols(vm, script)
	}
	if check_only {
		fmt.println("ok:", strings.join(loki.vm_source_files(vm), ", ", context.temp_allocator))
		// A program that is made to be given away
		if meta := "" if bundled || rules != nil else own_meta(given, given, true) if os.is_directory(given) else own_meta(folder_of(given), given, false); meta != "" {
			asks, aerr := read_asks(meta)
			if aerr != "" {
				fmt.eprintfln("loki: %s: %s", loki.META_FILE, aerr)
				return 1
			}
			for n in compare_needs(vm, asks, collections[:]) do fmt.println(n)
		}
		return 0
	}
	if dis_asm {
		fmt.print(loki.vm_disassemble_asm(vm, dis_asm_fn))
		return 0
	}
	if dis != "" {
		if !loki.vm_has_function(vm, dis) {
			fmt.eprintf("loki: no function '%s'\n", dis)
			return 1
		}
		fmt.print(loki.vm_disassemble(vm, dis))
		fmt.println(loki.vm_jit_status(vm, dis))
		return 0
	}
	if run_tests {
		return run_tests_of(vm)
	}

	when loki_modules.SDL_SUPPORTED {
		if loki.vm_has_function(vm, "frame") do return run_game(vm, "" if bundled else script, mem_stats)
	}
	if loki.vm_has_function(vm, "main") {
		code := run_main(vm)
		if !run_repl do return code
	} else if !run_repl {
		fmt.eprintln("loki:", script, "defines neither frame(float dt) nor main()")
		return 1
	}
	if run_repl {
		path := loki.vm_real_path(vm, script) or_else ""
		src, _ := os.read_entire_file(path, context.allocator)
		defer delete(src)
		return loki_repl.run(vm, "Loki", script, string(src))
	}
	return 0
}

// A bundle may use the files that the user names: photo.png, and --out=small.png too.
give_file :: proc(vm: ^loki.VM, arg: string) {
	path := arg
	if strings.has_prefix(arg, "-") {
		eq := strings.index_byte(arg, '=')
		if eq < 0 do return
		path = arg[eq + 1:]
	}
	if !strings.contains(path, "://") do loki.vm_give(vm, path)
}

folder_of :: proc(path: string) -> string {
	cut := strings.last_index_any(path, "/\\")
	return "." if cut < 0 else path[:cut + 1]
}

run_tests_of :: proc(vm: ^loki.VM) -> int {
	total := loki.vm_test_count(vm)
	if total == 0 {
		fmt.println("0 tests found")
		return 0
	}
	passed := 0
	for i in 0 ..< total {
		name, err, ok := loki.vm_run_test(vm, i)
		loki.restore_console()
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

run_main :: proc(vm: ^loki.VM) -> int {
	r, ok := loki.vm_call(vm, "main")
	loki.restore_console()
	if !ok {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	defer loki.vm_release(vm, r)
	if loki.is_error(r) {
		fmt.eprintln("error:", loki.error_story(r))
		return 1
	}
	if loki.is_int(r) do return int(loki.as_int(r))
	return 0
}

run_game :: proc(vm: ^loki.VM, script: string, mem_stats: bool) -> int {
	clock := &loki_modules.clock
	bundled := script == ""
	if bundled && own_console() do drop_console()
	say :: proc(msg: string) {
		fmt.eprintln(msg)
		show_error(msg)
	}
	if loki.vm_has_function(vm, "init") {
		r, ok := loki.vm_call(vm, "init")
		if !ok {
			say(loki.vm_error(vm))
			return 1
		}
		defer loki.vm_release(vm, r)
		if loki.is_error(r) {
			say(fmt.tprintf("[loki] init() failed: %s", loki.error_story(r)))
			return 1
		}
		if loki.is_bool(r) && !loki.as_bool(r) {
			fmt.eprintln("[loki] init() returned false")
			return 1
		}
	}

	stamps := watch(vm)
	defer delete_stamps(stamps)
	last := SDL.GetTicksNS()
	next_frame := last // when the next frame is due, with a frame cap
	accumulator: f64   // game time not yet covered by ticks
	broken := false
	frame_count := 0

	for {
		now := SDL.GetTicksNS()
		dt := f64(now - last) / 1e9
		last = now
		if dt > 0 do clock.measured = clock.measured * 0.9 + (1 / dt) * 0.1

		// Hot reload when any source file changes: globals keep their
		// values, code is replaced. A file that fails to compile leaves the
		// running program as it was.
		if script != "" && changed(stamps) {
			if load(vm, script) {
				fmt.println("[loki] reloaded", script)
				broken = false
			}
			delete_stamps(stamps)
			stamps = watch(vm) // imports may have been added or removed
		}

		apply_vsync()

		if broken && bundled do return 1 // nobody can fix it here
		if broken {
			// a runtime error: stay responsive until a file is fixed and saved
			ev: SDL.Event
			for SDL.PollEvent(&ev) {
				if ev.type == .QUIT do return 1
			}
			SDL.Delay(50)
			last = SDL.GetTicksNS()
			next_frame = last
			accumulator = 0
			continue
		}

		// Fixed-rate ticks: as many as the time since the last frame holds.
		// After a long stall (more than 8 ticks behind) the backlog is
		// dropped instead of running in a burst.
		if loki.vm_has_function(vm, "tick") {
			step := 1 / f64(max(clock.tick_rate, 1))
			accumulator += dt
			for n := 0; accumulator >= step; n += 1 {
				if n == 8 {
					accumulator = 0
					break
				}
				if r, ok := loki.vm_call(vm, "tick"); failed(vm, "tick", r, ok, bundled) {
					broken = true
					break
				}
				accumulator -= step
				clock.ticks += 1
			}
			clock.alpha = f32(accumulator / step)
			if broken do continue
		}

		r, ok := loki.vm_call(vm, "frame", loki.float_value(dt))
		if failed(vm, "frame", r, ok, bundled) {
			broken = true
		} else if !loki.as_bool(r) {
			break
		}
		frame_count += 1
		if mem_stats && frame_count % 300 == 0 {
			vs := loki.vm_stats(vm)
			ns := loki_sdl3.native_resource_stats()
			fmt.eprintfln("[loki-mem] frame=%d gc_roots=%d gc_freed=%d workers=%d globals=%d meshes=%d copies=%d textures=%d buffers=%d",
				frame_count, vs.gc_roots, vs.gc_freed, vs.workers, vs.global_count,
				ns.meshes_used, ns.copies_used, ns.textures_used, ns.buffers_used)
		}
		free_all(context.temp_allocator)

		// Frame cap: sleep until the next frame is due. SDL_DelayPrecise
		// sleeps most of the way and spins the last part, so frames land
		// within a fraction of a millisecond.
		if clock.fps > 0 {
			period := u64(1e9 / f64(clock.fps))
			next_frame += period
			t := SDL.GetTicksNS()
			if t < next_frame {
				SDL.DelayPrecise(next_frame - t)
			} else if t - next_frame > period * 4 {
				next_frame = t // far behind: start counting again rather than rush
			}
		} else {
			next_frame = SDL.GetTicksNS()
		}
	}

	if loki.vm_has_function(vm, "shutdown") {
		r, ok := loki.vm_call(vm, "shutdown")
		if !ok do fmt.eprintln(loki.vm_error(vm))
		if loki.is_error(r) do fmt.eprintln("[loki] shutdown() failed:", loki.error_story(r))
		loki.vm_release(vm, r)
	}
	return 0
}

// Did a call stop on a runtime error, or return an error? Reports it, and
// releases r if so.
failed :: proc(vm: ^loki.VM, name: string, r: loki.Value, ok, bundled: bool) -> bool {
	msg: string
	switch {
	case !ok:
		msg = fmt.tprintf("[loki] %s", loki.vm_error(vm))
	case loki.is_error(r):
		msg = fmt.tprintf("[loki] %s() failed: %s", name, loki.error_story(r))
		loki.vm_release(vm, r)
	case:
		return false
	}
	fmt.eprintln(msg)
	if bundled {
		show_error(msg)
		return true
	}
	fmt.eprintln("[loki] fix the script and save it to continue")
	return true
}

// --- the frame clock (loki/modules/clock.odin) -------------------------------------

// Vsync on without a frame cap, off with one (the cap does the pacing).
apply_vsync :: proc() {
	clock := &loki_modules.clock
	r := loki_sdl3.renderer()
	if r == nil {
		clock.vsync_set = false
		return
	}
	want := clock.fps == 0
	if clock.vsync_set && clock.vsync_on == want do return
	_ = SDL.SetRenderVSync(r, 1 if want else 0)
	clock.vsync_on = want
	clock.vsync_set = true
}

// One -bastion: option, without that. The first one denies everything else.
bastion_option :: proc(rules: ^loki_bastion.Profile, option: string) -> (err: string) {
	eq := strings.index_byte(option, '=')
	name := option[:eq] if eq >= 0 else option
	value := option[eq + 1:] if eq >= 0 else ""
	if eq < 0 {
		switch name {
		case "strict": return ""
		case "log":    return loki_bastion.allow(rules, "log", true)
		}
		return "unknown option, or it needs a value (see -help)"
	}
	if value == "" do return "it needs a value"
	list := ""
	switch name {
	case "root":
		rules.root = value // an argument of ours: it stays
		return ""
	case "policy":       return loki_bastion.read_file(rules, value)
	case "read", "write": list = name
	case "allow-net", "allow-listen", "allow-env", "allow-exec": list = name[len("allow-"):]
	case "allow":
	case: return "unknown option (see -help)"
	}
	for item in strings.split_iterator(&value, ",") {
		if list != "" do err = loki_bastion.add(rules, list, item)
		else do err = loki_bastion.allow(rules, item, true)
		if err != "" do return
	}
	return ""
}

load :: proc(vm: ^loki.VM, script: string, run_init := true, verify_asm := true) -> bool {
	path := loki.vm_real_path(vm, script) or_else ""
	src, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintln("loki: can't read", script)
		return false
	}
	defer delete(src) // vm_load keeps its own copy
	return load_source(vm, string(src), script, run_init, verify_asm)
}

load_source :: proc(vm: ^loki.VM, src: string, script: string, run_init := true, verify_asm := true) -> bool {
	if strings.has_suffix(strings.to_lower(script), ".lasm") {
		if vm.bastion != nil {
			fmt.eprintln("loki: .lasm is for trusted code only and cannot run in -bastion")
			return false
		}
		if !loki.vm_load_asm(vm, src, script, run_init = run_init, verify = verify_asm) {
			fmt.eprintln(loki.vm_error(vm))
			return false
		}
		return true
	}
	if !loki.vm_load(vm, src, script, run_init = run_init) {
		fmt.eprintln(loki.vm_error(vm))
		return false
	}
	for w in loki.vm_warnings(vm) do fmt.eprintln(w)
	return true
}

Stamp :: struct {
	path: string,
	time: i64,
}

watch :: proc(vm: ^loki.VM) -> [dynamic]Stamp {
	out: [dynamic]Stamp
	for f in loki.vm_source_files(vm) {
		path := loki.vm_source_path(vm, f) or_else ""
		append(&out, Stamp{strings.clone(path), modified(path)})
	}
	return out
}

changed :: proc(stamps: [dynamic]Stamp) -> bool {
	for s in stamps {
		if t := modified(s.path); t != 0 && t != s.time do return true
	}
	return false
}

// Last-modified time of a file, or 0 if it can't be read.
modified :: proc(path: string) -> i64 {
	t, err := os.modification_time_by_path(path)
	return time.time_to_unix_nano(t) if err == nil else 0
}

delete_stamps :: proc(stamps: [dynamic]Stamp) {
	for s in stamps do delete(s.path)
	delete(stamps)
}

// ./std, then <exe dir>/std, then <exe dir>/../std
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
