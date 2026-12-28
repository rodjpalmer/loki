#+build windows
package loki

import "core:mem"
import win32 "core:sys/windows"

@(private)
self_exe_windows :: proc(allocator: mem.Allocator) -> string {
	buf: [1024]u16
	n := win32.GetModuleFileNameW(nil, &buf[0], u32(len(buf)))
	if n == 0 || int(n) >= len(buf) do return ""
	s, err := win32.utf16_to_utf8_alloc(buf[:n], allocator)
	if err != nil do return ""
	return s
}
