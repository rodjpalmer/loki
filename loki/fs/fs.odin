// loki:fs - files and folders behind two interfaces, Path and File, so the
// same script code works on any provider: local folders (here), or a network
// protocol or virtual filesystem written as a host library or in Loki itself.
// No SDL needed; every native is thread-safe.
package loki_fs

import "core:os"
import "core:slice"
import "core:strings"
import loki ".."

MODULE :: `
// loki:fs - files and folders, whoever provides them.
//
//     import "loki:fs";
//     fs.Path saves = fs.local("saves");             // null if it doesn't exist
//     fs.File f = saves.create("slot1.txt", "rw");
//     if (f == null) print(saves.error);
//     f.write("level=3");
//     for (fs.Path p : saves.list("*.txt")) print(p.name, p.open("r").read());
//
// Take fs.Path and fs.File in your own functions and they work with every
// provider. A provider is any two structs with these members.
//
// error describes the last call on that object: "" if it worked. Calls that
// return a Path or File return null when they fail.
//
// mode says what a File may do, as a combination of:
//     r  read     w  write, append, delete     a  append
// Opening never changes the file: write() replaces the contents.
//
// Names are single names, not paths: no separators and no "..".

enum PathType { File, Directory }

interface File {
    PathType type;
    string name;
    string error;
    string read();                  // all of it
    void write(string content);     // replaces the contents
    void append(string content);    // adds to the end
    void delete();
}

interface Path {
    PathType type;
    string name;
    string error;
    // on a folder
    Path[] list(string pattern);    // entries matching "*.png" (as in like), sorted; "" or "*": all
    Path mkdir(string name);        // the new folder, or the one already there
    Path rmdir(string name);        // removes an empty folder; returns this folder
    File create(string name, string mode);  // makes the file if it's missing, and opens it
    // on a file
    File open(string mode);
}

// The local filesystem. path can be relative or absolute, a folder or a file.
extern LocalPath local(string path);

struct LocalFile {
    PathType type;
    string name;
    string error;
    string path;
    string mode;
    string read() { return local_read(this); }
    void write(string content) { local_write(this, content); }
    void append(string content) { local_append(this, content); }
    void delete() { local_delete(this); }
}

struct LocalPath {
    PathType type;
    string name;
    string error;
    string path;
    Path[] list(string pattern) { return local_list(this, pattern); }
    Path mkdir(string name) { return local_mkdir(this, name); }
    Path rmdir(string name) { return local_rmdir(this, name); }
    File create(string name, string mode) { return local_create(this, name, mode); }
    File open(string mode) { return local_open(this, mode); }
}

extern string    local_read(LocalFile f);
extern void      local_write(LocalFile f, string content);
extern void      local_append(LocalFile f, string content);
extern void      local_delete(LocalFile f);
extern Path[]    local_list(LocalPath p, string pattern);
extern LocalPath local_mkdir(LocalPath p, string name);
extern LocalPath local_rmdir(LocalPath p, string name);
extern LocalFile local_create(LocalPath p, string name, string mode);
extern LocalFile local_open(LocalPath p, string mode);
`

// Call before vm_load.
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:fs", MODULE)
	loki.vm_bind(vm, "fs.local", local)
	loki.vm_bind(vm, "fs.local_read", local_read)
	loki.vm_bind(vm, "fs.local_write", local_write)
	loki.vm_bind(vm, "fs.local_append", local_append)
	loki.vm_bind(vm, "fs.local_delete", local_delete)
	loki.vm_bind(vm, "fs.local_list", local_list)
	loki.vm_bind(vm, "fs.local_mkdir", local_mkdir)
	loki.vm_bind(vm, "fs.local_rmdir", local_rmdir)
	loki.vm_bind(vm, "fs.local_create", local_create)
	loki.vm_bind(vm, "fs.local_open", local_open)
}

// --- helpers ------------------------------------------------------------------

// Order of the script's PathType.
@(private)
Path_Type :: enum i64 { File, Directory }

@(private)
field :: proc(v: loki.Value, name: string) -> string {
	f, _ := loki.struct_field(v, name)
	return loki.as_string(f)
}

@(private)
set_error :: proc(vm: ^loki.VM, self: loki.Value, msg: string) {
	loki.struct_set(self, "error", loki.vm_string(vm, msg))
}

// Records how an operation went. True if it worked.
@(private)
check :: proc(vm: ^loki.VM, self: loki.Value, err: os.Error) -> bool {
	set_error(vm, self, os.error_string(err))
	return err == nil
}

@(private)
new_path :: proc(vm: ^loki.VM, path, name: string, type: Path_Type) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.LocalPath")
	loki.struct_set(v, "type", loki.int_value(i64(type)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "path", loki.vm_string(vm, path))
	return v
}

@(private)
new_file :: proc(vm: ^loki.VM, path, name, mode: string) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.LocalFile")
	loki.struct_set(v, "type", loki.int_value(i64(Path_Type.File)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "path", loki.vm_string(vm, path))
	loki.struct_set(v, "mode", loki.vm_string(vm, mode))
	return v
}

@(private)
join :: proc(dir, name: string) -> string {
	sep := "/"
	if strings.has_suffix(dir, "/") || strings.has_suffix(dir, "\\") do sep = ""
	return strings.concatenate({dir, sep, name}, context.temp_allocator)
}

// One name that stays inside its folder on every platform. Windows drops
// trailing dots and spaces (so ".. " would be ".."), and "a:b" names a hidden
// stream of a.
@(private)
valid_name :: proc(name: string) -> bool {
	if name == "" do return false
	for c in transmute([]u8)name {
		switch c {
		case 0 ..< 32, '/', '\\', ':', '*', '?', '"', '<', '>', '|':
			return false
		}
	}
	last := name[len(name) - 1]
	return last != '.' && last != ' '
}

@(private)
valid_mode :: proc(mode: string) -> bool {
	if mode == "" do return false
	for c in transmute([]u8)mode {
		if c != 'r' && c != 'w' && c != 'a' do return false
	}
	return true
}

// The path of `name` in folder `self`, or false with the error set.
@(private)
child :: proc(vm: ^loki.VM, self: loki.Value, name: string) -> (string, bool) {
	dir := field(self, "path")
	if !os.is_directory(dir) {
		set_error(vm, self, "not a folder")
		return "", false
	}
	if !valid_name(name) {
		set_error(vm, self, "not a valid name")
		return "", false
	}
	return join(dir, name), true
}

@(private)
allowed :: proc(vm: ^loki.VM, self: loki.Value, modes: string, what: string) -> bool {
	if strings.contains_any(field(self, "mode"), modes) do return true
	set_error(vm, self, what)
	return false
}

// --- Path ---------------------------------------------------------------------

@(private)
local :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	given := loki.as_string(a[0])
	if given == "" do given = "."
	// Absolute, so a later change of working directory doesn't move it.
	path, err := os.get_absolute_path(given, context.temp_allocator)
	if err != nil || !os.exists(path) do return {}
	type: Path_Type = .File
	if os.is_directory(path) do type = .Directory
	return new_path(vm, path, os.base(path), type)
}

@(private)
local_list :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, pattern := a[0], loki.as_string(a[1])
	if pattern == "" do pattern = "*"
	dir := field(self, "path")
	out := make([dynamic]loki.Value, context.temp_allocator)

	if !os.is_directory(dir) {
		set_error(vm, self, "not a folder")
	} else if _, ok := loki.glob_stars(pattern); !ok {
		set_error(vm, self, "bad pattern")
	} else {
		entries, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if check(vm, self, err) {
			slice.sort_by(entries, proc(x, y: os.File_Info) -> bool { return x.name < y.name })
			for e in entries {
				if !loki.glob_match(pattern, e.name, nil, false) do continue
				path := join(dir, e.name)
				type: Path_Type = .File
				// anything but a plain file may be a link to a folder
				if e.type == .Directory || (e.type != .Regular && os.is_directory(path)) do type = .Directory
				append(&out, new_path(vm, path, e.name, type))
			}
		}
	}
	return loki.vm_new_slice(vm, "fs.Path", out[:])
}

@(private)
local_mkdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name := a[0], loki.as_string(a[1])
	path, ok := child(vm, self, name)
	if !ok do return {}
	err := os.make_directory(path)
	if err != nil && os.is_directory(path) do err = nil // already there
	if !check(vm, self, err) do return {}
	return new_path(vm, path, name, .Directory)
}

@(private)
local_rmdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	path, ok := child(vm, self, loki.as_string(a[1]))
	if !ok do return {}
	if !os.is_directory(path) {
		set_error(vm, self, "no such folder")
		return {}
	}
	if !check(vm, self, os.remove(path)) do return {} // refuses a folder with anything in it
	loki.vm_retain(vm, self) // borrowed, and returned values are owned
	return self
}

@(private)
local_create :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name, mode := a[0], loki.as_string(a[1]), loki.as_string(a[2])
	path, ok := child(vm, self, name)
	if !ok do return {}
	if !valid_mode(mode) {
		set_error(vm, self, "mode must combine r, w and a")
		return {}
	}
	if os.is_directory(path) {
		set_error(vm, self, "is a folder")
		return {}
	}
	if !os.exists(path) {
		f, err := os.open(path, os.O_WRONLY | os.O_CREATE, os.Permissions_Read_All + {.Write_User})
		if !check(vm, self, err) do return {}
		os.close(f)
	}
	set_error(vm, self, "")
	return new_file(vm, path, name, mode)
}

@(private)
local_open :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, mode := a[0], loki.as_string(a[1])
	path := field(self, "path")
	if !valid_mode(mode) {
		set_error(vm, self, "mode must combine r, w and a")
		return {}
	}
	if os.is_directory(path) {
		set_error(vm, self, "is a folder")
		return {}
	}
	// Open it once, so a missing or forbidden file fails here and not later.
	flags: os.File_Flags
	if strings.contains_any(mode, "r") do flags += {.Read}
	if strings.contains_any(mode, "wa") do flags += {.Write}
	f, err := os.open(path, flags)
	if !check(vm, self, err) do return {}
	os.close(f)
	return new_file(vm, path, field(self, "name"), mode)
}

// --- File ---------------------------------------------------------------------

@(private)
local_read :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	if !allowed(vm, self, "r", "not opened for reading") do return loki.vm_string(vm, "")
	data, err := os.read_entire_file(field(self, "path"), context.allocator)
	defer delete(data)
	if !check(vm, self, err) do return loki.vm_string(vm, "")
	if len(data) > int(max(i32)) { // string lengths are 32-bit
		set_error(vm, self, "file too large")
		return loki.vm_string(vm, "")
	}
	return loki.vm_string(vm, string(data))
}

@(private)
local_write :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	if allowed(vm, self, "w", "not opened for writing") {
		check(vm, self, os.write_entire_file(field(self, "path"), loki.as_string(a[1])))
	}
	return {}
}

@(private)
local_append :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	if !allowed(vm, self, "wa", "not opened for appending") do return {}
	flags := os.O_WRONLY | os.O_APPEND | os.O_CREATE
	f, err := os.open(field(self, "path"), flags, os.Permissions_Read_All + {.Write_User})
	if !check(vm, self, err) do return {}
	defer os.close(f)
	_, werr := os.write_string(f, loki.as_string(a[1]))
	check(vm, self, werr)
	return {}
}

@(private)
local_delete :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	if !allowed(vm, self, "w", "not opened for writing") do return {}
	path := field(self, "path")
	if os.is_directory(path) { // replaced since it was opened
		set_error(vm, self, "is a folder")
		return {}
	}
	check(vm, self, os.remove(path))
	return {}
}
