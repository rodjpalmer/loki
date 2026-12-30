// sdl:files - files and folders through SDL3's filesystem API. These
// natives are thread-safe, so spawned functions can use them too.
package loki_sdl3

import "core:c"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"
import loki ".."
import SDL "vendor:sdl3"

FILES_MODULE :: `
// sdl:files - reading, writing and listing files.
//
//     import "sdl:files";
//     string dir = try files.save_dir("MyStudio", "MyGame");   // per-user, writable
//     try files.write_text(dir + "settings.txt", "volume=0.8");
//     for (string name : try files.list("levels")) print(name);
//
// What is missing gives the error .NotFound, anything else .Failed.
// Paths can use / on every platform. Text is UTF-8.

extern bool     exists(string path);
extern bool     is_dir(string path);
extern int!     size(string path);               // bytes
extern int!     modified(string path);           // seconds since 1970
extern string!  read_text(string path);
extern void!    write_text(string path, string text);   // replaces the file
extern string[]! list(string dir);               // also what is in the folders below it, sorted
extern string[]! find(string dir, string pattern);  // names matching "*.png", sorted
extern void!    make_dir(string path);           // creates missing parent folders too
extern void!    remove(string path);             // a file, or an empty folder
extern void!    rename(string from, string to);
extern void!    copy(string from, string to);
extern string!  save_dir(string org, string app);   // a folder for saves and settings, ends with a separator
extern string   base_dir();                      // the folder the program runs from, ends with a separator
`

@(private)
register_files :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:files", FILES_MODULE)

	loki.vm_bind(vm, "files.exists", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(vm, a[0])
		return loki.bool_value(ok && info.type != .NONE)
	})
	loki.vm_bind(vm, "files.is_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(vm, a[0])
		return loki.bool_value(ok && info.type == .DIRECTORY)
	})
	loki.vm_bind(vm, "files.size", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(vm, a[0])
		if !ok do return load_failed(vm, a[0])
		return loki.int_value(i64(info.size))
	})
	loki.vm_bind(vm, "files.modified", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		info, ok := path_info(vm, a[0])
		if !ok do return load_failed(vm, a[0])
		return loki.int_value(i64(info.modify_time) / 1_000_000_000) // SDL_Time is in ns
	})
	loki.vm_bind(vm, "files.read_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		data := load_file(vm, a[0])
		if data == nil do return load_failed(vm, a[0])
		defer SDL.free(raw_data(data))
		text := string(data)
		if !utf8.valid_string(text) do return loki.vm_fail(vm, .Invalid, "%s: not UTF-8 text", loki.as_string(a[0]))
		return loki.vm_string(vm, text)
	})
	loki.vm_bind(vm, "files.write_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := loki.as_string(a[1])
		return done(vm, SDL.SaveFile(cstr(a[0]), raw_data(s), uint(len(s))), a[0])
	})
	loki.vm_bind(vm, "files.list", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return glob(vm, a[0], nil)
	})
	loki.vm_bind(vm, "files.find", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return glob(vm, a[0], cstr(a[1]))
	})
	loki.vm_bind(vm, "files.make_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return done(vm, SDL.CreateDirectory(cstr(a[0])), a[0])
	})
	loki.vm_bind(vm, "files.remove", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if _, ok := path_info(vm, a[0]); !ok do return load_failed(vm, a[0]) // SDL calls that a success
		return done(vm, SDL.RemovePath(cstr(a[0])), a[0])
	})
	loki.vm_bind(vm, "files.rename", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if SDL.RenamePath(cstr(a[0]), cstr(a[1])) do return {}
		return load_failed(vm, a[0])
	})
	loki.vm_bind(vm, "files.copy", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if loki.vm_is_packed(vm, loki.as_string(a[0])) {
			data := load_file(vm, a[0])
			if data == nil do return load_failed(vm, a[0])
			defer SDL.free(raw_data(data))
			return done(vm, SDL.SaveFile(cstr(a[1]), raw_data(data), uint(len(data))), a[1])
		}
		if SDL.CopyFile(cstr(a[0]), cstr(a[1])) do return {}
		return load_failed(vm, a[0])
	})
	loki.vm_bind(vm, "files.save_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if vm.root != "" { // its own folder for this, inside the root
			dir := strings.concatenate({"/", loki.as_string(a[0]), "/", loki.as_string(a[1])}, context.temp_allocator)
			real, ok := loki.vm_path(vm, dir, .Fs_Mutate)
			if !ok do return loki.vm_path_denied(vm, dir)
			if !SDL.CreateDirectory(strings.clone_to_cstring(real, context.temp_allocator)) do return sdl_failed(vm, "no folder for saves")
			return loki.vm_string(vm, strings.concatenate({strings.trim_right(loki.vm_shown_path(vm, real), "/"), "/"}, context.temp_allocator))
		}
		if !loki.vm_allows(vm, {op = .Fs_Mutate, what = "save_dir"}) do return loki.vm_path_denied(vm, "save_dir()")
		p := SDL.GetPrefPath(cstr(a[0]), cstr(a[1]))
		if p == nil do return sdl_failed(vm, "no folder for saves")
		defer SDL.free(p)
		return loki.vm_string(vm, string(cstring(p)))
	})
	loki.vm_bind(vm, "files.base_dir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if vm.root != "" do return loki.vm_string(vm, "/")
		return loki.vm_string(vm, string(SDL.GetBasePath()))
	})
	for name in ([]string{"files.exists", "files.is_dir", "files.size", "files.modified", "files.list", "files.find"}) do loki.vm_guard_path(vm, name, .Fs_Stat, 0)
	for name in ([]string{"files.write_text", "files.make_dir", "files.remove"}) do loki.vm_guard_path(vm, name, .Fs_Mutate, 0)
	loki.vm_guard_path(vm, "files.read_text", .Fs_Open, 0)
	loki.vm_guard_path(vm, "files.rename", .Fs_Mutate, 0, 1)
	loki.vm_guard_path(vm, "files.copy", .Fs_Open, 0)
	loki.vm_guard_path(vm, "files.copy", .Fs_Mutate, 1)
}

@(private)
path_info :: proc(vm: ^loki.VM, path: loki.Value) -> (SDL.PathInfo, bool) {
	info: SDL.PathInfo
	if loki.vm_is_packed(vm, loki.as_string(path)) {
		stat, there := loki.vm_file_stat(vm, loki.as_string(path))
		if !there do return {}, false
		return {type = .DIRECTORY if stat.folder else .FILE, size = u64(stat.size), modify_time = SDL.Time(stat.modified)}, true
	}
	ok := SDL.GetPathInfo(cstr(path), &info)
	return info, ok
}

// The result of writing to a path, which didn't have to exist.
@(private)
done :: proc(vm: ^loki.VM, ok: bool, path: loki.Value) -> loki.Value {
	return {} if ok else sdl_failed(vm, loki.as_string(path))
}

// Names in a folder, optionally matching a pattern, sorted, as a string[].
@(private)
glob :: proc(vm: ^loki.VM, dir: loki.Value, pattern: cstring) -> loki.Value {
	if real := loki.as_string(dir); loki.vm_is_packed(vm, real) {
		if stat, there := loki.vm_file_stat(vm, real); !there || !stat.folder do return load_failed(vm, dir)
		found := make([dynamic]string, context.temp_allocator)
		glob_packed(vm, strings.trim_right(real, "/"), "", pattern, &found)
		slice.sort(found[:])
		return new_string_slice(vm, found[:])
	}
	n: c.int
	list := SDL.GlobDirectory(cstr(dir), pattern, {}, &n)
	if list == nil do return load_failed(vm, dir)
	defer SDL.free(list) // one allocation holds the array and the strings
	out := make([]string, n, context.temp_allocator)
	for i in 0 ..< int(n) {
		out[i] = strings.clone(string(cstring(list[i])), context.temp_allocator)
		when ODIN_OS == .Windows do out[i], _ = strings.replace_all(out[i], "\\", "/", context.temp_allocator)
	}
	slice.sort(out)
	return new_string_slice(vm, out)
}

// Like SDL.GlobDirectory: also what is in the folders below, and * and ? stop at "/".
@(private)
glob_packed :: proc(vm: ^loki.VM, dir, under: string, pattern: cstring, found: ^[dynamic]string) {
	names, _ := loki.vm_file_list(vm, strings.concatenate({dir, "/", under}, context.temp_allocator))
	for e in names {
		path := strings.concatenate({under, e.name}, context.temp_allocator)
		if pattern == nil || (strings.count(path, "/") == strings.count(string(pattern), "/") && loki.glob_match_text(string(pattern), path)) do append(found, path)
		if e.folder do glob_packed(vm, dir, strings.concatenate({path, "/"}, context.temp_allocator), pattern, found)
	}
}
