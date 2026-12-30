// What a program uses, but its meta.toml doesn't ask for, or the other way around. For its
// author, who isn't locked in and wouldn't notice: loki -bundle and loki -check say it.
package main

import "core:fmt"
import "core:slice"
import "core:strings"
import loki "../../loki"

// Whose files are its own: not those of collections, and not the modules in memory.
@(private="file")
Own :: struct { files: []string, others: [][2]string }

// Not files: which are fine depends on the path, and the user may name some.
compare_needs :: proc(vm: ^loki.VM, asks: loki.Asks, collections: [][2]string) -> []string {
	out := make([dynamic]string)
	own := Own{loki.vm_source_files(vm), collections}
	needs, open, ok := loki.program_needs(vm, &own, proc(data: rawptr, file: string) -> bool {
		own := (^Own)(data)
		if !slice.contains(own.files, file) do return false
		for c in own.others do if strings.has_prefix(file, c[1]) && len(file) > len(c[1]) && (file[len(c[1])] == '/' || file[len(c[1])] == '\\') do return false
		return true
	}, {"vm.vm_load", "data.open"}, // they can do more than we see: run any script, reach a server
	{"loki:ui_sdl"}) // copy and paste in text fields
	if !ok do return nil

	asked := make(map[string]bool, 8, context.temp_allocator)
	used := make(map[string]bool, 8, context.temp_allocator)
	for a in asks.list do asked[a.name] = true
	for n in needs {
		does, name, line: string
		#partial switch n.op {
		case .Net_Connect: does, name, line = "connects to other computers", "net", `net = ["HOST:PORT"]`
		case .Net_Listen:  does, name, line = "accepts connections", "listen", `listen = ["localhost:PORT"]`
		case .Clipboard:   does, name, line = "uses the clipboard", "clipboard", "clipboard = true"
		case .Desktop:     does, name, line = "opens web pages", "desktop", "desktop = true"
		case .Proc_Exec:   does, name = "runs other programs", "system"
		case .Env_Write:   does, name = "changes environment variables", "system"
		case .Env_Read:    does, name = "reads environment variables", "system"
		case .Jit_Asm:     does, name = "runs machine code", "system"
		case: continue
		}
		used[name] = true
		if asked[name] || asked["system"] do continue
		if line == "" do line = "system = true, which unlocks everything"
		who := "the program" if n.file == "" else fmt.tprintf("%s:%d: %s()", n.file, n.line, n.called)
		append(&out, fmt.aprintf("note: %s %s. A bundle may only do that if %s asks for it, in [bastion]: %s", who, does, loki.META_FILE, line))
	}
	if open do return out[:]
	for name in ([]string{"net", "listen", "clipboard", "desktop"}) { // system is also for files
		if asked[name] && !used[name] do append(&out, fmt.aprintf("note: %s asks for %s, but nothing in the program uses it", loki.META_FILE, name))
	}
	return out[:]
}
