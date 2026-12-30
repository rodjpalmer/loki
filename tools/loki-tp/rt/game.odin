// Programs with frame(): the loop of tools/loki, without its reloading.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl3"
import loki "../../../loki"
import loki_sdl3 "../../../loki/sdl3"

//---
Loki_Clock :: struct {
	fps:       int, // 0: vsync
	tick_rate: int,
	ticks:     i64,
	alpha:     f64,
	measured:  f64,
	vsync_on:  bool, // what the renderer has now
	vsync_set: bool,
}
_loki_clock := Loki_Clock{tick_rate = 60, measured = 60}

_loki_register_clock :: proc(vm: ^loki.VM, prelude: string) {
	loki.vm_add_prelude(vm, "runner", prelude)
	loki.vm_bind(vm, "set_fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_loki_clock.fps = int(max(a[0].i, 0))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "set_tick_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		_loki_clock.tick_rate = int(clamp(a[0].i, 1, 10000))
		return {}
	}, thread_safe = false)
	loki.vm_bind(vm, "tick_alpha", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(_loki_clock.alpha)
	}, thread_safe = false)
	loki.vm_bind(vm, "ticks", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.int_value(_loki_clock.ticks)
	}, thread_safe = false)
	loki.vm_bind(vm, "fps", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(_loki_clock.measured)
	}, thread_safe = false)
}

// Each of the script's functions says if it wants to go on, or gives an Error.
_loki_game_call :: proc(name: string, on: bool, err: rawptr) -> bool {
	if err != nil {
		_loki_fail(fmt.tprintf("[loki] %s() failed: %s", name, _loki_error_story(err)))
	}
	return on
}

// Windows gives a program that somebody double-clicks a console of its own, which has no use
// behind a window. One that was there before, or a file for the output, stays.
when ODIN_OS == .Windows {
	foreign import _loki_kernel32 "system:Kernel32.lib"
	@(default_calling_convention = "system")
	foreign _loki_kernel32 {
		GetConsoleProcessList :: proc(list: [^]u32, n: u32) -> u32 ---
		FreeConsole           :: proc() -> b32 ---
		GetStdHandle          :: proc(which: u32) -> rawptr ---
		GetFileType           :: proc(file: rawptr) -> u32 ---
	}
}
_loki_drop_console :: proc() {
	when ODIN_OS == .Windows {
		list: [2]u32
		CONSOLE :: 2 // FILE_TYPE_CHAR
		if GetConsoleProcessList(&list[0], 2) != 1 || GetFileType(GetStdHandle(transmute(u32)i32(-12))) != CONSOLE do return
		FreeConsole()
		_loki_show = proc(msg: string) {
			_ = SDL.ShowSimpleMessageBox({.ERROR}, "The program stopped", strings.clone_to_cstring(msg, context.temp_allocator), nil)
		}
	}
}

_loki_run_game :: proc() -> ! {
	clock := &_loki_clock
	if !_loki_game_call("init", _loki_script_init()) {
		fmt.eprintln("[loki] init() returned false")
		_loki_exit(1)
	}
	last := SDL.GetTicksNS()
	next_frame := last // when the next frame is due, with a frame cap
	accumulator: f64   // game time not yet covered by ticks
	for {
		now := SDL.GetTicksNS()
		dt := f64(now - last) / 1e9
		last = now
		if dt > 0 do clock.measured = clock.measured * 0.9 + (1 / dt) * 0.1

		// Vsync on without a frame cap, off with one (the cap does the pacing).
		if r := loki_sdl3.renderer(); r == nil {
			clock.vsync_set = false
		} else if want := clock.fps == 0; !clock.vsync_set || clock.vsync_on != want {
			_ = SDL.SetRenderVSync(r, 1 if want else 0)
			clock.vsync_on = want
			clock.vsync_set = true
		}

		// Fixed-rate ticks: as many as the time since the last frame holds, but
		// after a long stall no burst of them.
		if _loki_has_tick {
			step := 1 / f64(max(clock.tick_rate, 1))
			accumulator += dt
			for n := 0; accumulator >= step; n += 1 {
				if n == 8 {
					accumulator = 0
					break
				}
				_loki_game_call("tick", _loki_script_tick())
				accumulator -= step
				clock.ticks += 1
			}
			clock.alpha = accumulator / step
		}

		if !_loki_game_call("frame", _loki_script_frame(dt)) do break
		free_all(context.temp_allocator)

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
	_loki_game_call("shutdown", _loki_script_shutdown())
	_loki_exit(0)
}
