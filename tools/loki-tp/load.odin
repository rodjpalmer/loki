// Loading a script with the modules it may import.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import loki "../../loki"
import loki_asm "../../loki/asm"
import loki_audio "../../loki/audio"
import loki_csg "../../loki/csg"
import loki_sdf "../../loki/sdf"
import loki_data "../../loki/data"
import loki_fs "../../loki/fs"
import loki_markdown "../../loki/markdown"
import loki_modules "../../loki/modules"
import loki_net "../../loki/net"
import loki_sdl3 "../../loki/sdl3"
import loki_sys "../../loki/sys"
import loki_term "../../loki/term"
import loki_time "../../loki/time"
import loki_ui "../../loki/ui"

// Packages under loki/ that register modules, in the order of loki/modules.
MODULES := []string{"asm", "csg", "sdf", "fs", "markdown", "sys", "term", "time", "ui", "data", "net", "vm"}
// And with SDL3, for programs with a window. "ui_sdl" is part of loki/ui,
// "runner" the frame clock (rt/game.odin).
GUI_MODULES := []string{"sdl3", "audio", "asm", "csg", "sdf", "fs", "markdown", "sys", "term", "time", "ui", "ui_sdl", "data", "net", "vm", "runner"}

// What loki/modules has for scripts without SDL3, which the generated program has itself.
TIME_PRELUDE :: "extern float time();\nextern void sleep(int ms);\nextern bool sdl_available();\n"

// The functions of rt/game.odin; the same as in loki/modules/clock.odin.
CLOCK_PRELUDE :: `extern void  set_fps(int fps);
extern void  set_tick_rate(int hz);
extern float tick_alpha();
extern int   ticks();
extern float fps();
`

new_vm :: proc(modules: []string) -> ^loki.VM {
	vm := loki.vm_create()
	vm.use_jit = false
	nop := proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return {} }
	if !slice.contains(modules, "sdl3") { // which has them
		loki.vm_add_prelude(vm, "loki_tp_time", TIME_PRELUDE)
		loki.vm_bind(vm, "time", nop)
		loki.vm_bind(vm, "sleep", nop)
		loki.vm_bind(vm, "sdl_available", nop)
	}
	for m in modules {
		switch m {
		case "asm":      loki_asm.register(vm)
		case "csg":      loki_csg.register(vm)
		case "sdf":      loki_sdf.register(vm)
		case "fs":       loki_fs.register(vm)
		case "markdown": loki_markdown.register(vm)
		case "sys":      loki_sys.register(vm, nil)
		case "term":     loki_term.register(vm)
		case "time":     loki_time.register(vm)
		case "ui":       loki_ui.register(vm)
		case "data":     loki_data.register(vm)
		case "net":      loki_net.register(vm)
		case "vm":       loki_modules.register_vm(vm)
		case "sdl3":     loki_sdl3.register(vm)
		case "audio":    loki_audio.register(vm)
		case "ui_sdl":   loki_ui.register_sdl(vm)
		case "runner":
			loki.vm_add_prelude(vm, "runner", CLOCK_PRELUDE)
			for name in ([]string{"set_fps", "set_tick_rate", "tick_alpha", "ticks", "fps"}) do loki.vm_bind(vm, name, nop)
		}
	}
	return vm
}

// Loads the script again the way the generated program will: with only the
// modules it needs, and from virtual paths (@app/..., @col/<name>/...), so that
// no path of this computer ends up in the program. `host` gets every file read.
load_for_host :: proc(src, script: string, collections: [][2]string, modules: []string, host: ^Host) -> (vm: ^loki.VM, err: string) {
	norm, _ := strings.replace_all(script, "\\", "/", context.temp_allocator)
	name := norm
	host.entry_dir = "."
	if sl := strings.last_index_byte(norm, '/'); sl >= 0 {
		host.entry_dir = norm[:sl]
		name = norm[sl + 1:]
	}
	host.entry = fmt.aprintf("@app/%s", name)

	reader.host = host
	reader.dirs = collections
	reader.allocator = context.allocator
	for c in collections do host.collections[c[0]] = fmt.aprintf("@col/%s", c[0])

	try :: proc(src: string, host: ^Host, modules: []string) -> (^loki.VM, bool) {
		vm := new_vm(modules)
		for k, v in host.collections do loki.vm_add_collection(vm, k, v)
		vm.read_file = read_and_keep
		return vm, loki.vm_load(vm, src, host.entry, run_init = false)
	}

	first, _ := try(src, host, modules)
	game := loki.vm_has_function(first, "frame")
	loki.vm_destroy(first)
	need := make([dynamic]string)
	append(&need, ..modules)
	for m in modules {
		if game && (m == "sdl3" || m == "runner") do continue // the loop needs them
		without := make([dynamic]string, context.temp_allocator)
		for n in need do if n != m do append(&without, n)
		test, ok := try(src, host, without[:])
		loki.vm_destroy(test)
		if ok {
			clear(&need)
			append(&need, ..without[:])
		}
	}
	host.modules = need[:]
	clear(&host.files)
	host.files[host.entry] = src
	ok: bool
	vm, ok = try(src, host, host.modules)
	if !ok do err = strings.clone(loki.vm_error(vm))
	return
}

@(private = "file")
reader: struct {
	host: ^Host,
	dirs: [][2]string,
	allocator: mem.Allocator,
}

@(private = "file")
read_and_keep :: proc(path: string, allocator: mem.Allocator) -> (string, bool) {
	real := ""
	if strings.has_prefix(path, "@col/") {
		rest := path[len("@col/"):]
		slash := strings.index_byte(rest, '/')
		if slash <= 0 do return "", false
		for d in reader.dirs {
			if d[0] == rest[:slash] do real = fmt.tprintf("%s/%s", d[1], rest[slash + 1:])
		}
		if real == "" do return "", false
	} else if strings.has_prefix(path, "@app/") {
		real = fmt.tprintf("%s/%s", reader.host.entry_dir, path[len("@app/"):])
	} else { // an import that climbed out of the script's directory
		real = fmt.tprintf("%s/../%s", reader.host.entry_dir, path)
	}
	context.allocator = reader.allocator // not the VM's, which goes away with it
	raw, err := os.read_entire_file(real, context.allocator)
	if err != nil do return "", false
	if path not_in reader.host.files do reader.host.files[strings.clone(path)] = string(raw)
	return strings.clone(string(raw), allocator), true
}

// The directory that has Loki's own packages: programs that call module
// functions are built with them.
find_loki_source :: proc() -> (string, bool) {
	has :: proc(dir: string) -> bool { return os.is_file(fmt.tprintf("%s/loki/host.odin", dir)) }
	if exe, err := os.get_executable_directory(context.temp_allocator); err == nil {
		for rel in ([]string{"", "/.."}) {
			dir := fmt.tprintf("%s%s", exe, rel)
			if has(dir) do return dir, true
		}
	}
	if has(".") do return ".", true
	return "", false
}
