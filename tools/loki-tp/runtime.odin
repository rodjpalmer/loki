// The part of a generated program that is the same every time: rt/*.odin.
//
// Those are ordinary Odin files that can be checked by themselves. Each has a
// marker line ("//---"): what is above it stays behind, apart from its imports.
package main

import "core:fmt"
import "core:slice"
import "core:strings"

RT_CORE   :: #load("rt/core.odin", string)
RT_GC     :: #load("rt/gc.odin", string)
RT_TYPES  :: #load("rt/types.odin", string)
RT_QUEUE  :: #load("rt/queue.odin", string)
RT_GLOB   :: #load("rt/glob.odin", string)
RT_SORT   :: #load("rt/sort.odin", string)
RT_SMALL  :: #load("rt/small.odin", string)
RT_HOST   :: #load("rt/host.odin", string)
RT_TEST   :: #load("rt/test.odin", string)
RT_GAME   :: #load("rt/game.odin", string)
RT_NOHOST :: #load("rt/nohost.odin", string)
RT_MATCH  :: #load("../../loki/match.odin", string) // like / ilike, shared with the VM
RT_STATS  :: #load("../../loki/stats.odin", string) // the statistics of queries, too

// What a program needs that calls native functions of modules (rt/host.odin).
Host :: struct {
	entry:       string,            // virtual path of the script
	entry_dir:   string,            // its real directory
	files:       map[string]string, // virtual path -> source
	collections: map[string]string, // name -> virtual directory
	modules:     []string,          // names in MODULES
	assets:      string,            // the zip next to the Odin file, or ""
	id:          string,            // names the folder for its state
}

host_has :: proc(host: ^Host, module: string) -> bool {
	return host != nil && slice.contains(host.modules, module)
}

emit_runtime :: proc(sb: ^strings.Builder, tp: ^TP_Program, host: ^Host) {
	parts := make([dynamic]string, context.temp_allocator)
	append(&parts, RT_CORE, RT_GC, RT_TYPES, RT_QUEUE)
	if tp.used_sort do append(&parts, RT_SORT)
	if tp.used_small do append(&parts, RT_SMALL)
	if tp.used_glob do append(&parts, RT_GLOB, RT_MATCH)
	if tp.used_stats do append(&parts, RT_STATS)
	if tp.mode == .Test do append(&parts, RT_TEST)
	if host_has(host, "runner") do append(&parts, RT_GAME)
	append(&parts, RT_HOST if tp.used_host else RT_NOHOST)

	imports := make([dynamic]string, context.temp_allocator)
	add :: proc(imports: ^[dynamic]string, line: string) {
		if !slice.contains(imports[:], line) do append(imports, line)
	}
	add(&imports, `import "core:os"`)
	add(&imports, `import "core:fmt"`)
	add(&imports, `import "core:math"`)
	add(&imports, `import "core:strings"`)
	bodies := make([dynamic]string, context.temp_allocator)
	for part in parts {
		text, _ := strings.replace_all(part, "\r\n", "\n", context.temp_allocator)
		marker := "\n//---\n" if !strings.contains(text, "package loki") else "\n// ---"
		cut := strings.index(text, marker)
		assert(cut >= 0, "loki-tp: a runtime file has no marker line")
		head := text[:cut]
		for line in strings.split_lines_iterator(&head) {
			if !strings.has_prefix(line, "import ") do continue
			// The program finds Loki's packages through a collection.
			path, _ := strings.replace_all(line, `"../../../loki`, `"lokisrc:loki`, context.temp_allocator)
			add(&imports, path)
		}
		append(&bodies, text[cut + (len(marker) if marker == "\n//---\n" else 1):])
	}
	if tp.used_host {
		for m in host.modules do if m != "runner" && m != "ui_sdl" {
			dir := "modules" if m == "vm" else m
			add(&imports, fmt.tprintf("import loki_%s \"lokisrc:loki/%s\"", dir, dir))
			if m == "data" do add(&imports, `import loki_postgres "lokisrc:loki/postgres"`)
		}
	}
	slice.sort(imports[:])

	strings.write_string(sb, "// Written by loki-tp.\n")
	if tp.used_host do strings.write_string(sb, "// Build with -collection:lokisrc=<the directory that has Loki's loki/ directory>\n")
	strings.write_string(sb, "package main\n\n")
	for line in imports do fmt.sbprintln(sb, line)
	for body in bodies {
		strings.write_string(sb, "\n")
		strings.write_string(sb, body)
	}
	strings.write_string(sb, "\n")
	if tp.used_host do emit_host_tables(sb, host, len(tp.prog.funcs))
}

@(private = "file")
emit_host_tables :: proc(sb: ^strings.Builder, host: ^Host, n_funcs: int) {
	pairs :: proc(sb: ^strings.Builder, name: string, m: map[string]string) {
		keys, _ := slice.map_keys(m, context.temp_allocator)
		slice.sort(keys)
		fmt.sbprintf(sb, "%s := [?][2]string{{\n", name)
		for k in keys do fmt.sbprintf(sb, "\t{{%q, %q}},\n", k, m[k])
		strings.write_string(sb, "}\n")
	}
	fmt.sbprintf(sb, "_loki_entry :: %q\n_loki_n_funcs :: %d\n", host.entry, n_funcs)
	fmt.sbprintf(sb, "_loki_id :: %q\n", host.id)
	if host.assets != "" do fmt.sbprintf(sb, "_loki_assets := #load(%q)\n", host.assets)
	else do strings.write_string(sb, "_loki_assets: []u8\n")
	pairs(sb, "_loki_files", host.files)
	pairs(sb, "_loki_collections", host.collections)
	strings.write_string(sb, "_loki_host_register :: proc(vm: ^loki.VM) {\n")
	if !host_has(host, "sdl3") {
		fmt.sbprintf(sb, "\tnop := proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {{ return {{}} }}\n")
		fmt.sbprintf(sb, "\tloki.vm_add_prelude(vm, \"loki_tp_time\", %q)\n\tloki.vm_bind(vm, \"time\", nop)\n\tloki.vm_bind(vm, \"sleep\", nop)\n\tloki.vm_bind(vm, \"sdl_available\", nop)\n", TIME_PRELUDE)
	}
	for m in host.modules {
		switch m {
		case "sys":    strings.write_string(sb, "\tloki_sys.register(vm, os.args[1:])\n")
		case "ui_sdl": strings.write_string(sb, "\tloki_ui.register_sdl(vm)\n")
		case "vm":     strings.write_string(sb, "\tloki_modules.register_vm(vm)\n")
		case "data":   strings.write_string(sb, "\tloki_data.register(vm)\n\tloki_postgres.register()\n")
		case "runner": fmt.sbprintf(sb, "\t_loki_register_clock(vm, %q)\n", CLOCK_PRELUDE)
		case:          fmt.sbprintf(sb, "\tloki_%s.register(vm)\n", m)
		}
	}
	strings.write_string(sb, "}\n_loki_host_shutdown :: proc() {\n")
	#reverse for m in host.modules {
		if m == "vm" do strings.write_string(sb, "\tloki_modules.shutdown_vm()\n")
		if m == "asm" || m == "csg" || m == "sdf" || m == "data" || m == "net" || m == "audio" || m == "sdl3" do fmt.sbprintf(sb, "\tloki_%s.shutdown()\n", m)
	}
	strings.write_string(sb, "}\n\n")
}
