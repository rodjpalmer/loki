// loki: runs any Loki script.
//
//     odin build tools/loki -out:loki.exe                  (Windows)
//     mkdir -p bin && odin build tools/loki -out:bin/loki  (Linux, macOS)
//     loki examples/loderunner/loderunner.loki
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
// Options:
//     -fps:N                 at most N frames a second (default: the display's
//                            refresh rate, through vsync)
//     -tick:N                call tick() N times a second (default 60)
//     -collection:name=dir   add an import collection: import "name:module";
//     -check                 compile only: report errors and exit
//     -test                  run all `test "..." { ... }` blocks and exit
//     -dis:function          print a function's bytecode and exit
//
// The std collection is found automatically: ./std, then next to the
// executable, then one folder above it. -collection:std=dir overrides it.
// Every script gets the SDL3 library (window, drawing, input, sound, text),
// the dynamic music/synth engine (import "loki:audio";), files and folders (import "loki:fs";),
// TCP connections (import "loki:net";) and these, from the runner:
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
import loki "../../loki"
import loki_asm "../../loki/asm"
import loki_data "../../loki/data"
import loki_fs "../../loki/fs"
import loki_markdown "../../loki/markdown"
import loki_net "../../loki/net"
import loki_repl "../../loki/repl"
import loki_sdl3 "../../loki/sdl3"
import loki_audio "../../loki/audio"
import loki_sys "../../loki/sys"
import loki_term "../../loki/term"
import loki_time "../../loki/time"
import loki_ui "../../loki/ui"
import SDL "vendor:sdl3"

USAGE :: `usage: loki [options] script.loki [-- script args...]
  -fps:N                 at most N frames a second (default: vsync)
  -tick:N                call the script's tick() N times a second (default 60)
  -collection:name=dir   add an import collection (import "name:module";)
  -check                 compile only
  -test                  run all test "..." { ... } blocks
  -repl                  start the interactive Loki REPL (with synth/SDL modules)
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
	run_repl := false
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
			clock.fps = n
		case strings.has_prefix(arg, "-tick:"):
			n, ok := strconv.parse_int(arg[len("-tick:"):])
			if !ok || n < 1 {
				fmt.eprintln("loki: expected -tick:N (1 or more), got", arg)
				return 2
			}
			clock.tick_rate = n
		case arg == "-jit":
			use_jit = true
		case arg == "-no-jit":
			use_jit = false
		case arg == "-check":
			check_only = true
		case arg == "-test":
			run_tests = true
		case arg == "-repl" || arg == "-i":
			run_repl = true
		case strings.has_prefix(arg, "-dis:"):
			dis = arg[len("-dis:"):]
		case arg == "-h" || arg == "-help" || arg == "--help":
			fmt.print(USAGE)
			return 0
		case strings.has_prefix(arg, "-"):
			fmt.eprintln("loki: unknown option", arg)
			fmt.eprint(USAGE)
			return 2
		case:
			script = arg
		}
	}
	if script == "" && !run_repl {
		fmt.eprint(USAGE)
		return 2
	}

	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	if !use_jit do vm.use_jit = false
	loki_sdl3.register(vm) // before vm_load: the window/draw/input API
	defer loki_sdl3.shutdown()
	loki_audio.register(vm)
	defer loki_audio.shutdown()
	loki_asm.register(vm)
	defer loki_asm.shutdown()
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, script_args[:])
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	loki_ui.register_sdl(vm)
	loki_data.register(vm)
	defer loki_data.shutdown()
	loki_net.register(vm)
	defer loki_net.shutdown() // before vm_destroy, which waits for workers
	register_clock(vm)

	if !has_std {
		if dir, ok := find_std(); ok {
			loki.vm_add_collection(vm, "std", dir)
		}
	}
	for c in collections do loki.vm_add_collection(vm, c[0], c[1])

	if run_repl && script == "" {
		return loki_repl.run(vm, "Loki REPL (loki)")
	}

	if !load(vm, script) do return 1

	if check_only {
		fmt.println("ok:", strings.join(loki.vm_source_files(vm), ", ", context.temp_allocator))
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

	if loki.vm_has_function(vm, "frame") do return run_game(vm, script)
	if loki.vm_has_function(vm, "main") {
		code := run_main(vm)
		if !run_repl do return code
	} else if !run_repl {
		fmt.eprintln("loki:", script, "defines neither frame(float dt) nor main()")
		return 1
	}
	if run_repl {
		src, _ := loki_sdl3.load_text_file(script)
		defer delete(src)
		return loki_repl.run(vm, "Loki REPL (loki)", script, src)
	}
	return 0
}

run_bundled :: proc(bundle: ^loki.Bundle, args: []string) -> int {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	loki_sdl3.register(vm)
	defer loki_sdl3.shutdown()
	loki_audio.register(vm)
	defer loki_audio.shutdown()
	loki_asm.register(vm)
	defer loki_asm.shutdown()
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, args)
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	loki_ui.register_sdl(vm)
	loki_data.register(vm)
	defer loki_data.shutdown()
	loki_net.register(vm)
	defer loki_net.shutdown()
	register_clock(vm)

	if !loki.vm_load_bundle(vm, bundle) {
		fmt.eprintln(loki.vm_error(vm))
		return 1
	}
	if loki.vm_has_function(vm, "frame") do return run_game(vm, "")
	if loki.vm_has_function(vm, "main") do return run_main(vm)
	fmt.eprintln("error: bundled script defines neither frame(float dt) nor main()")
	return 1
}

run_main :: proc(vm: ^loki.VM) -> int {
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

run_game :: proc(vm: ^loki.VM, script: string) -> int {
	if loki.vm_has_function(vm, "init") {
		r, ok := loki.vm_call(vm, "init")
		if !ok {
			fmt.eprintln(loki.vm_error(vm))
			return 1
		}
		defer loki.vm_release(vm, r)
		if loki.is_error(r) {
			fmt.eprintln("[loki] init() failed:", loki.error_message(r))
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
				if r, ok := loki.vm_call(vm, "tick"); failed(vm, "tick", r, ok) {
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
		if failed(vm, "frame", r, ok) {
			broken = true
		} else if !loki.as_bool(r) {
			break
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
		if loki.is_error(r) do fmt.eprintln("[loki] shutdown() failed:", loki.error_message(r))
		loki.vm_release(vm, r)
	}
	return 0
}

// Did a call stop on a runtime error, or return an error? Reports it, and
// releases r if so.
failed :: proc(vm: ^loki.VM, name: string, r: loki.Value, ok: bool) -> bool {
	switch {
	case !ok:
		fmt.eprintln("[loki]", loki.vm_error(vm))
	case loki.is_error(r):
		fmt.eprintfln("[loki] %s() failed: %s", name, loki.error_message(r))
		loki.vm_release(vm, r)
	case:
		return false
	}
	fmt.eprintln("[loki] fix the script and save it to continue")
	return true
}

// --- the frame clock: -fps, -tick and the script functions for them ----------------

Clock :: struct {
	fps:        int, // 0: vsync
	tick_rate:  int,
	ticks:      i64,
	alpha:      f32,
	measured:   f64,
	vsync_on:   bool, // what the renderer has now
	vsync_set:  bool,
}

clock := Clock{tick_rate = 60, measured = 60}

CLOCK_PRELUDE :: `
extern void  set_fps(int fps);         // at most this many frames a second; 0: vsync
extern void  set_tick_rate(int hz);    // how often tick() runs (default 60)
extern float tick_alpha();             // 0..1: this frame's place between two ticks
extern int   ticks();                  // tick() calls so far
extern float fps();                    // measured frames a second
`

register_clock :: proc(vm: ^loki.VM) {
	loki.vm_add_prelude(vm, "runner", CLOCK_PRELUDE)
	loki.vm_bind(vm, "set_fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clock.fps = int(max(a[0].i, 0))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "set_tick_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clock.tick_rate = int(clamp(a[0].i, 1, 10000))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "tick_alpha", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(f64(clock.alpha))
	}, thread_safe = false)
	loki.vm_bind(vm, "ticks", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.int_value(clock.ticks)
	}, thread_safe = false)
	loki.vm_bind(vm, "fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(clock.measured)
	}, thread_safe = false)
}

// Vsync on without a frame cap, off with one (the cap does the pacing).
apply_vsync :: proc() {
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

load :: proc(vm: ^loki.VM, script: string) -> bool {
	src, ok := loki_sdl3.load_text_file(script)
	if !ok {
		fmt.eprintln("loki: can't read", script)
		return false
	}
	defer delete(src) // vm_load keeps its own copy
	if !loki.vm_load(vm, src, script) {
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
		append(&out, Stamp{strings.clone(f), loki_sdl3.file_modified(f)})
	}
	return out
}

changed :: proc(stamps: [dynamic]Stamp) -> bool {
	for s in stamps {
		if t := loki_sdl3.file_modified(s.path); t != 0 && t != s.time do return true
	}
	return false
}

delete_stamps :: proc(stamps: [dynamic]Stamp) {
	for s in stamps do delete(s.path)
	delete(stamps)
}

// ./std, then <exe dir>/std, then <exe dir>/../std
find_std :: proc() -> (string, bool) {
	if loki_sdl3.file_modified("std") != 0 do return "std", true
	base := string(SDL.GetBasePath()) // owned by SDL, ends with a separator
	for rel in ([]string{"std", "../std"}) {
		dir := fmt.tprintf("%s%s", base, rel)
		if loki_sdl3.file_modified(dir) != 0 do return dir, true
	}
	return "", false
}
