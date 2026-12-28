#+build windows
#+private
package loki

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	SetDllDirectoryW :: proc(path: [^]u16) -> b32 ---
}

// Windows also looks for libraries in the current folder, where a script of a
// VM with a root may have written one.
no_libraries_from_cwd :: proc() {
	empty := [1]u16{0}
	SetDllDirectoryW(&empty[0])
}
