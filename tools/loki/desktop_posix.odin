#+build linux, darwin, freebsd, openbsd, netbsd
package main

import "core:os"

// Is there a screen where a window would be seen?
has_desktop :: proc() -> bool {
	is_set :: proc(name: string) -> bool { return os.get_env(name, context.temp_allocator) != "" }
	switch os.get_env("SDL_VIDEO_DRIVER", context.temp_allocator) {
	case "dummy", "offscreen": return false
	}
	when ODIN_OS == .Darwin do return !is_set("SSH_CONNECTION")
	else do return is_set("DISPLAY") || is_set("WAYLAND_DISPLAY")
}
