#+build windows
#+private
package loki

import "core:strings"
import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	SetDllDirectoryW :: proc(path: [^]u16) -> b32 ---
}

// The name of the last part of a path as it is on the disk, or "" if there is no such file.
name_on_disk :: proc(path: string) -> string {
	found: win32.WIN32_FIND_DATAW
	for c in transmute([]u8)path do if c == '*' || c == '?' do return ""
	h := win32.FindFirstFileW(win32.utf8_to_wstring(path, context.temp_allocator), &found)
	if h == win32.INVALID_HANDLE_VALUE do return ""
	win32.FindClose(h)
	name, err := win32.wstring_to_utf8(cstring16(&found.cFileName[0]), -1, context.temp_allocator)
	return strings.clone(name, context.temp_allocator) if err == nil else ""
}

// Windows also looks for libraries in the current folder, where a script of a
// VM with a root may have written one.
no_libraries_from_cwd :: proc() {
	empty := [1]u16{0}
	SetDllDirectoryW(&empty[0])
}
