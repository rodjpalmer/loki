// loki/modules: everything a script can import, in one call. Used by the
// runner (tools/loki) and by loki-tp, so that both know the same modules.
//
//     vm := loki.vm_create()
//     defer loki.vm_destroy(vm)
//     loki_modules.register(vm, args)       // before loki.vm_load
//     defer loki_modules.shutdown()
//
// SDL3 is only there for scripts that use it: ones that import sdl:*,
// loki:audio or loki:ui_sdl, call the 2D API (window_open, draw_text...), or
// define frame(). On Windows its DLLs are loaded then too, if the program is
// linked with DELAYLOAD (see build.bat); other systems link SDL3 as usual.
// -define:LOKI_SDL=false builds without it.
package loki_modules

import "core:dynlib"
import "core:strings"
import "core:time"
import loki ".."
import loki_asm "../asm"
import loki_audio "../audio"
import loki_csg "../csg"
import loki_sdf "../sdf"
import loki_data "../data"
import loki_fs "../fs"
import loki_markdown "../markdown"
import loki_net "../net"
import loki_postgres "../postgres"
import loki_sdl3 "../sdl3"
import loki_sys "../sys"
import loki_term "../term"
import loki_time "../time"
import loki_ui "../ui"

SDL_SUPPORTED :: #config(LOKI_SDL, true)

register :: proc(vm: ^loki.VM, args: []string = nil) {
	loki_asm.register(vm)
	loki_csg.register(vm)
	loki_sdf.register(vm)
	loki_fs.register(vm)
	loki_markdown.register(vm)
	loki_sys.register(vm, args)
	loki_term.register(vm)
	loki_time.register(vm)
	loki_ui.register(vm)
	loki_data.register(vm)
	loki_postgres.register()
	loki_net.register(vm)
	register_vm(vm)

	if started == {} do started = time.tick_now()
	loki.vm_add_extension(vm, {name = "time", add = add_time})
	when SDL_SUPPORTED {
		loki.vm_add_extension(vm, {name = "sdl", add = add_sdl, function = "frame", ready = sdl_ready})
	}
}

// Call before vm_destroy, which waits for workers: loki:net stops them waiting.
shutdown :: proc() {
	shutdown_vm() // they may use everything below
	loki_net.shutdown() // also ends the queries that are waiting for Postgres
	loki_data.shutdown()
	loki_sdf.shutdown()
	loki_csg.shutdown()
	loki_asm.shutdown()
	when SDL_SUPPORTED {
		if sdl_used { // or this would be the first call into the DLLs
			loki_audio.shutdown()
			loki_sdl3.shutdown()
		}
	}
}

// Does this VM's program use SDL3?
uses_sdl :: proc(vm: ^loki.VM) -> bool { return loki.vm_extension(vm) == "sdl" }

// --- what SDL3 has too, for scripts that only want these: they don't load it ---

@(private) started: time.Tick

@(private)
add_time :: proc(vm: ^loki.VM) {
	loki.vm_add_prelude(vm, "time", "extern float time();\nextern void sleep(int ms);\nextern bool sdl_available();\n")
	loki.vm_bind(vm, "sdl_available", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return loki.bool_value(false) })
	loki.vm_bind(vm, "time", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.float_value(time.duration_seconds(time.tick_since(started)))
	})
	loki.vm_bind(vm, "sleep", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if a[0].i > 0 do time.sleep(time.Duration(a[0].i) * time.Millisecond)
		return {}
	})
}

// --- SDL3 -----------------------------------------------------------------------

@(private) sdl_used: bool

when SDL_SUPPORTED {
	@(private)
	add_sdl :: proc(vm: ^loki.VM) {
		loki_sdl3.register(vm)
		loki_audio.register(vm)
		loki_ui.register_sdl(vm)
		register_clock(vm)
	}

	@(private)
	sdl_ready :: proc(vm: ^loki.VM) -> string {
		when ODIN_OS == .Windows {
			// A DLL that is missing at the first call would end the program
			missing: [dynamic]string
			missing.allocator = context.temp_allocator
			for name in ([]string{"SDL3.dll", "SDL3_image.dll", "SDL3_ttf.dll"}) {
				if _, ok := dynlib.load_library(name, false, context.temp_allocator); !ok do append(&missing, name)
			}
			if len(missing) > 0 {
				return strings.concatenate({"this script uses SDL3, but can't load ",
					strings.join(missing[:], ", ", context.temp_allocator),
					": put them next to the program"}, context.temp_allocator)
			}
		}
		sdl_used = true
		return ""
	}
}
