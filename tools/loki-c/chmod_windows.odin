#+build windows
package main

make_executable_if_posix :: proc(path: string) {
	// No POSIX mode bits on Windows.
}
