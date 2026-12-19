// sdl:files - files and folders through SDL3's filesystem API. These
// natives are thread-safe, so spawned functions can use them too.
package loki_sdl3

import "core:c"
import "core:slice"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"

FILES_MODULE :: `
// sdl:files - reading, writing and listing files.
//
//     import "sdl:files";
//     string dir = files.save_dir("MyStudio", "MyGame");   // per-user, writable
//     files.write_text(dir + "settings.txt", "volume=0.8");
//     for (string name : files.list("levels")) print(name);
//
// Paths can use / on every platform. Text is UTF-8.

extern bool     exists(string path);
extern bool     is_dir(string path);
extern int      size(string path);               // bytes, -1 if it doesn't exist
extern int      modified(string path);           // seconds since 1970, 0 if it doesn't exist
extern string   read_text(string path);          // "" if it can't be read (see exists())
extern bool     write_text(string path, string text);   // replaces the file
extern string[] list(string dir);                // names in a folder, sorted
extern string[] find(string dir, string pattern);   // names matching "*.png", sorted
extern bool     make_dir(string path);           // creates missing parent folders too
extern bool     remove(string path);             // a file, or an empty folder
extern bool     rename(string from, string to);
extern bool     copy(string from, string to);
extern string   save_dir(string org, string app);   // a folder for saves and settings, ends with a separator
extern string   base_dir();                      // the folder the program runs from, ends with a separator
`

@(private)
register_files :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:files", FILES_MODULE)

	loki.vm_bind(vm, "files.exists", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(a[0])
		return loki.bool_value(ok && info.type != .NONE)
	})
	loki.vm_bind(vm, "files.is_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(a[0])
		return loki.bool_value(ok && info.type == .DIRECTORY)
	})
	loki.vm_bind(vm, "files.size", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(a[0])
		return loki.int_value(i64(info.size) if ok else -1)
	})
	loki.vm_bind(vm, "files.modified", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(a[0])
		return loki.int_value(i64(info.modify_time) / 1_000_000_000 if ok else 0) // SDL_Time is in ns
	})
	loki.vm_bind(vm, "files.read_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		size: uint
		data := SDL.LoadFile(cstr(a[0]), &size)
		if data == nil do return loki.vm_string(vm, "")
		defer SDL.free(data)
		return loki.vm_string(vm, string(([^]u8)(data)[:size]))
	})
	loki.vm_bind(vm, "files.write_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := loki.as_string(a[1])
		return loki.bool_value(SDL.SaveFile(cstr(a[0]), raw_data(s), uint(len(s))))
	})
	loki.vm_bind(vm, "files.list", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return new_string_slice(vm, glob(a[0], nil))
	})
	loki.vm_bind(vm, "files.find", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return new_string_slice(vm, glob(a[0], cstr(a[1])))
	})
	loki.vm_bind(vm, "files.make_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.CreateDirectory(cstr(a[0])))
	})
	loki.vm_bind(vm, "files.remove", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.RemovePath(cstr(a[0])))
	})
	loki.vm_bind(vm, "files.rename", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.RenamePath(cstr(a[0]), cstr(a[1])))
	})
	loki.vm_bind(vm, "files.copy", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(SDL.CopyFile(cstr(a[0]), cstr(a[1])))
	})
	loki.vm_bind(vm, "files.save_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := SDL.GetPrefPath(cstr(a[0]), cstr(a[1]))
		if p == nil do return loki.vm_string(vm, "")
		defer SDL.free(p)
		return loki.vm_string(vm, string(cstring(p)))
	})
	loki.vm_bind(vm, "files.base_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, string(SDL.GetBasePath()))
	})
}

@(private)
path_info :: proc(path: loki.Value) -> (SDL.PathInfo, bool) {
	info: SDL.PathInfo
	ok := SDL.GetPathInfo(cstr(path), &info)
	return info, ok
}

// Names in a folder, optionally matching a pattern, sorted (temp allocator).
@(private)
glob :: proc(dir: loki.Value, pattern: cstring) -> []string {
	n: c.int
	list := SDL.GlobDirectory(cstr(dir), pattern, {}, &n)
	if list == nil do return nil
	defer SDL.free(list) // one allocation holds the array and the strings
	out := make([]string, n, context.temp_allocator)
	for i in 0 ..< int(n) do out[i] = strings.clone(string(cstring(list[i])), context.temp_allocator)
	slice.sort(out)
	return out
}
