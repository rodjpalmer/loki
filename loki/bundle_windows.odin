#+build windows
package loki

import "core:os"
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

// Opens a file to read it, also while something else (a virus scanner, with a new
// executable) has it open for deleting. Windows does start such a program, but
// os.open is refused: a bundle would not find its script.
@(private)
open_shared :: proc(path: string) -> (f: ^os.File, ok: bool) {
	wpath := win32.utf8_to_wstring(path, context.temp_allocator)
	h := win32.CreateFileW(wpath, win32.GENERIC_READ,
		win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE | win32.FILE_SHARE_DELETE,
		nil, win32.OPEN_EXISTING, win32.FILE_ATTRIBUTE_NORMAL, nil)
	if h == win32.INVALID_HANDLE_VALUE do return nil, false
	f = os.new_file(uintptr(h), path)
	return f, f != nil
}
