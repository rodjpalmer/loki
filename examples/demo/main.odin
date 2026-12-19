package main

import "core:fmt"
import loki "../../loki"

GAME_V1 :: #load("game.loki", string)
GAME_V2 :: #load("game_v2.loki", string)

main :: proc() {
	vm := loki.vm_create()
	defer loki.vm_destroy(vm)

	// Host functions the script declares with `extern`.
	loki.vm_bind(vm, "draw_text", proc(vm: ^loki.VM, args: []loki.Value) -> loki.Value {
		fmt.printf("[host] draw_text(\"%s\", %d, %d)\n", loki.as_string(args[0]), loki.as_int(args[1]), loki.as_int(args[2]))
		return {}
	})
	loki.vm_bind(vm, "delta_time", proc(vm: ^loki.VM, args: []loki.Value) -> loki.Value {
		return loki.float_value(1.0 / 60.0)
	})

	// Imports are read from disk relative to the script's path, and "std:..."
	// from the std collection. Run from the repository root.
	loki.vm_add_collection(vm, "std", "std")
	if !loki.vm_load(vm, GAME_V1, "examples/demo/game.loki") {
		fmt.eprintln(loki.vm_error(vm))
		return
	}

	for frame in 0 ..< 3 {
		if _, ok := loki.vm_call(vm, "update", loki.int_value(i64(frame))); !ok {
			fmt.eprintln(loki.vm_error(vm))
			return
		}
		free_all(context.temp_allocator) // once per game frame
	}

	commands := []string{"GO north", "give sword to bob", "42 apples", "where am I?", "dance", "quit"}
	for line in commands {
		arg := loki.vm_string(vm, line)
		r, ok := loki.vm_call(vm, "command", arg)
		loki.vm_release(vm, arg) // vm_call takes its own reference
		if !ok {
			fmt.eprintln(loki.vm_error(vm))
			return
		}
		fmt.printf("[host] %q -> %s\n", line, loki.as_string(r))
		loki.vm_release(vm, r)
	}

	score, _ := loki.vm_get_global(vm, "score")
	fmt.println("[host] score read from the VM:", loki.as_int(score))

	fmt.println("\n--- hot reload: game_v2.loki ---\n")
	if !loki.vm_load(vm, GAME_V2, "examples/demo/game_v2.loki") {
		fmt.eprintln(loki.vm_error(vm))
		return
	}
	for frame in 3 ..< 5 {
		if _, ok := loki.vm_call(vm, "update", loki.int_value(i64(frame))); !ok {
			fmt.eprintln(loki.vm_error(vm))
			return
		}
		free_all(context.temp_allocator)
	}

	if s, ok := loki.vm_call(vm, "summary"); ok {
		fmt.println("[host]", loki.as_string(s))
		loki.vm_release(vm, s)
	}

	fmt.println("[host] cycle collector freed", loki.vm_collect(vm), "more objects")

	// A compile error leaves the running program untouched.
	if !loki.vm_load(vm, "void update(int frame) { undefined_thing(); }", "broken.loki") {
		fmt.println("[host] reload rejected:", loki.vm_error(vm))
	}
}
