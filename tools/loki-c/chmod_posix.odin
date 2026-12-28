#+build !windows
package main

import "core:strings"
import "core:sys/posix"

make_executable_if_posix :: proc(path: string) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	_ = posix.chmod(cpath, {.IRUSR, .IWUSR, .IXUSR, .IRGRP, .IXGRP, .IROTH, .IXOTH})
}
