// Runs examples/2d/sdl/sdl.loki in an SDL3 window, reloading it whenever it or
// a file it imports is saved. Run from the repository root:  odin run examples/2d/sdl
// On Windows, put bin on the PATH first: build.bat copies the SDL3 DLLs there.
//
// This is the smallest SDL host, as a starting point for embedding Loki in
// your own program. To just run scripts, use the runner in tools/loki.
package main

import "core:fmt"
import loki "../../../loki"
import loki_audio "../../../loki/audio"
import loki_sdl3 "../../../loki/sdl3"
import SDL "vendor:sdl3"

SCRIPT :: "examples/2d/sdl/sdl.loki"

main :: proc() {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)
	loki_sdl3.register(vm) // before vm_load: adds the window/draw/input API
	defer loki_sdl3.shutdown()
	loki_audio.register(vm) // loki:audio, for the sounds of the game. Leave it out if you have none
	defer loki_audio.shutdown()
	loki.vm_add_collection(vm, "std", "std") // import "std:..."

	if !load_script(vm) do return

	if r, ok := loki.vm_call(vm, "init"); !ok || !loki.as_bool(r) {
		if !ok do fmt.eprintln(loki.vm_error(vm))
		return
	}

	stamp := newest_source(vm)
	last := SDL.GetTicks()
	broken := false

	for {
		now := SDL.GetTicks()
		dt := f64(now - last) / 1000.0
		last = now

		// Hot reload: globals keep their values, code is replaced.
		if t := newest_source(vm); t != 0 && t != stamp {
			stamp = t
			if load_script(vm) {
				fmt.println("[loki] reloaded", SCRIPT)
				broken = false
			}
		}

		if broken {
			// The script hit a runtime error: keep the window responsive
			// until the file is fixed and saved.
			ev: SDL.Event
			for SDL.PollEvent(&ev) {
				if ev.type == .QUIT do return
			}
			SDL.Delay(50)
		} else {
			r, ok := loki.vm_call(vm, "frame", loki.float_value(dt))
			if !ok {
				fmt.eprintln("[loki]", loki.vm_error(vm))
				fmt.eprintln("[loki] fix the script and save it to continue")
				broken = true
			} else if !loki.as_bool(r) {
				break
			}
		}
		free_all(context.temp_allocator)
	}
}

load_script :: proc(vm: ^loki.VM) -> bool {
	src, ok := loki_sdl3.load_text_file(SCRIPT)
	if !ok {
		fmt.eprintln("[loki] cannot read", SCRIPT)
		return false
	}
	defer delete(src) // vm_load keeps its own copy
	if !loki.vm_load(vm, src, SCRIPT) {
		fmt.eprintln("[loki]", loki.vm_error(vm))
		return false
	}
	return true
}

// The latest modification time of the script and everything it imports.
newest_source :: proc(vm: ^loki.VM) -> i64 {
	newest: i64
	for f in loki.vm_source_files(vm) do newest = max(newest, loki_sdl3.file_modified(f))
	return newest
}
