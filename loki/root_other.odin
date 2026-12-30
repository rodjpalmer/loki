#+build !windows
#+private
package loki

name_on_disk :: proc(path: string) -> string { return "" }
no_libraries_from_cwd :: proc() {}
