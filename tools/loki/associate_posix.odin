#+build linux, darwin, freebsd, openbsd, netbsd
package main

import "core:fmt"

associate :: proc(on: bool) -> int {
	fmt.eprintln("loki: -associate only works on Windows for now")
	return 2
}

own_console :: proc() -> bool { return false }
drop_console :: proc() {}
show_error :: proc(msg: string) {}
