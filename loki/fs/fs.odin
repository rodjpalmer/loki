// loki:fs - files and folders behind two interfaces, Path and File, so the
// same script code works on any provider: local folders (here), or a network
// protocol or virtual filesystem written as a host library or in Loki itself.
// No SDL needed; every native is thread-safe.
package loki_fs

import "core:io"
import "core:os"
import "core:strings"
import loki ".."

MODULE :: `
// loki:fs - files and folders, whoever provides them.
//
//     import "loki:fs";
//     void! save(string text) {
//         fs.Path saves = try fs.local("saves");
//         fs.File f = try saves.create("slot1.txt", "rw");
//         try io.text(f).write(text);             // with import "loki:io";
//         for (fs.Path p : try saves.list("*.txt")) print(p.name);
//     }
//
// Take fs.Path and fs.File in your own functions and they work with every
// provider. A provider is any two structs with these members.
//
// What can go wrong returns an Error whose message names the file. Kinds:
// .NotFound, .Exists, .Denied (also: a File whose mode doesn't allow it),
// .Invalid (a bad name, mode or pattern), .Closed, .Failed (anything else).
//
// mode says what a File may do, as a combination of:
//     r  read     w  write, delete     a  write at the end
// Opening never changes the file. With w, the first write() replaces the
// contents and the next ones continue; with a, every write() adds to the end.
//
// Names are single names, not paths: no separators and no "..".

enum PathType { File, Directory }

// A file is an io.BinaryIO: a stream of bytes. For text, wrap it in io.text().
interface File {
    PathType type;
    string name;
    // io.BinaryIO
    binary! read(int count);
    void! write(binary data);
    void close();

    void! delete();
}

interface Path {
    PathType type;
    string name;
    // on a folder
    Path[]! list(string pattern);   // entries matching "*.png" (as in like), sorted; "" or "*": all
    Path! mkdir(string name);       // the new folder, or the one already there
    Path! rmdir(string name);       // removes an empty folder; returns this folder
    File! create(string name, string mode);  // makes the file if it's missing, and opens it
    // on a file
    File! open(string mode);
}

// The local filesystem. path can be relative or absolute, a folder or a file.
extern LocalPath! local(string path);

class LocalFile {
    PathType type;
    string name;
    string path;
    string mode;
    int pos;         // where read() continues
    bool started;    // write() has replaced the old contents
    bool closed;
    binary! read(int count) { return local_read(this, count); }
    void! write(binary data) { return local_write(this, data); }
    void close() { closed = true; }
    void! delete() { return local_delete(this); }
}

class LocalPath {
    PathType type;
    string name;
    string path;
    Path[]! list(string pattern) { return local_list(this, pattern); }
    Path! mkdir(string name) { return local_mkdir(this, name); }
    Path! rmdir(string name) { return local_rmdir(this, name); }
    File! create(string name, string mode) { return local_create(this, name, mode); }
    File! open(string mode) { return local_open(this, mode); }
}

extern binary!    local_read(LocalFile f, int count);
extern void!      local_write(LocalFile f, binary data);
extern void!      local_delete(LocalFile f);
extern Path[]!    local_list(LocalPath p, string pattern);
extern LocalPath! local_mkdir(LocalPath p, string name);
extern LocalPath! local_rmdir(LocalPath p, string name);
extern LocalFile! local_create(LocalPath p, string name, string mode);
extern LocalFile! local_open(LocalPath p, string mode);

// Zip / .pak archive provider (implements fs.Path and fs.File).
extern ZipPath! zip(string path, bool writable = false);
extern ZipPath! zip_create(string path);
extern ZipPath! zip_bytes(binary data);

class ZipFile {
    PathType type;
    string name;
    string archive;
    string entry;
    string mode;
    int pos;
    bool started;
    bool closed;
    bool writable;
    binary blob;
    binary! read(int count) { return zip_read(this, count); }
    void! write(binary data) { return zip_write(this, data); }
    void close() { closed = true; }
    void! delete() { return zip_delete(this); }
}

class ZipPath {
    PathType type;
    string name;
    string archive;
    string entry;
    bool writable;
    binary blob;
    Path[]! list(string pattern) { return zip_list(this, pattern); }
    Path! mkdir(string name) { return zip_mkdir(this, name); }
    Path! rmdir(string name) { return zip_rmdir(this, name); }
    File! create(string name, string mode) { return zip_create_file(this, name, mode); }
    File! open(string mode) { return zip_open_file(this, mode); }
}

extern binary!  zip_read(ZipFile f, int count);
extern void!    zip_write(ZipFile f, binary data);
extern void!    zip_delete(ZipFile f);
extern Path[]!  zip_list(ZipPath p, string pattern);
extern ZipPath! zip_mkdir(ZipPath p, string name);
extern ZipPath! zip_rmdir(ZipPath p, string name);
extern ZipFile! zip_create_file(ZipPath p, string name, string mode);
extern ZipFile! zip_open_file(ZipPath p, string mode);
`

// Call before vm_load.
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:fs", MODULE)
	loki.vm_bind(vm, "fs.local", local)
	loki.vm_bind(vm, "fs.local_read", local_read)
	loki.vm_bind(vm, "fs.local_write", local_write)
	loki.vm_bind(vm, "fs.local_delete", local_delete)
	loki.vm_bind(vm, "fs.local_list", local_list)
	loki.vm_bind(vm, "fs.local_mkdir", local_mkdir)
	loki.vm_bind(vm, "fs.local_rmdir", local_rmdir)
	loki.vm_bind(vm, "fs.local_create", local_create)
	loki.vm_bind(vm, "fs.local_open", local_open)
	register_zip(vm)
	register_app(vm)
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

// The real path in a field of a LocalPath, LocalFile, ZipPath or ZipFile. The
// object has it the way scripts see it, and a script may have changed it, so this
// asks every time. "" if the script may not.
@(private)
real_path :: proc(vm: ^loki.VM, v: loki.Value, name: string, op: loki.Access) -> string {
	shown := field(v, name)
	if shown == "" do return ""
	return loki.vm_path(vm, shown, op) or_else ""
}

// The absolute real path of one that a script gave, or the error to return.
@(private)
absolute :: proc(vm: ^loki.VM, given: string, op: loki.Access) -> (path: string, fail: loki.Value, ok: bool) {
	real, allowed := loki.vm_path(vm, given, op)
	if !allowed do return "", loki.vm_path_denied(vm, given), false
	if loki.vm_is_packed(vm, real) do return real, {}, true
	abs, err := os.get_absolute_path(real, context.temp_allocator)
	if err != nil do return "", failed(vm, given, err), false
	return abs, {}, true
}

// The script's Error for a failed operation on `name`.
@(private)
failed :: proc(vm: ^loki.VM, name: string, err: os.Error) -> loki.Value {
	switch err {
	case os.General_Error.Not_Exist:    return loki.vm_fail(vm, .NotFound, "%s: doesn't exist", name)
	case os.General_Error.Exist:        return loki.vm_fail(vm, .Exists, "%s: already exists", name)
	case io.Error.Permission_Denied:    return loki.vm_fail(vm, .Denied, "%s: access denied", name)
	}
	return loki.vm_fail(vm, .Failed, "%s: %s", name, os.error_string(err))
}

// The reason is known for a path in assets or state. Others are only named.
@(private)
refused :: proc(vm: ^loki.VM, shown, name: string) -> loki.Value {
	_, _, is := loki.mount_of(shown)
	return loki.vm_path_denied(vm, shown if is else name)
}

@(private)
bad_mode :: proc(vm: ^loki.VM, name, mode: string) -> loki.Value {
	return loki.vm_fail(vm, .Invalid, "%s: the mode \"%s\" must combine r, w and a", name, mode)
}

@(private)
is_folder :: proc(vm: ^loki.VM, name: string) -> loki.Value {
	return loki.vm_fail(vm, .Invalid, "%s: is a folder", name)
}

@(private)
new_path :: proc(vm: ^loki.VM, path, like, name: string, type: Path_Type) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.LocalPath")
	loki.struct_set(v, "type", loki.int_value(i64(type)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "path", loki.vm_string(vm, loki.vm_shown_like(vm, path, like)))
	return v
}

@(private)
new_file :: proc(vm: ^loki.VM, path, like, name, mode: string) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.LocalFile")
	loki.struct_set(v, "type", loki.int_value(i64(Path_Type.File)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "path", loki.vm_string(vm, loki.vm_shown_like(vm, path, like)))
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

// The path of `name` in folder `self`, for `op`, or the error to return.
@(private)
child :: proc(vm: ^loki.VM, self: loki.Value, name: string, op: loki.Access) -> (path: string, fail: loki.Value, ok: bool) {
	dir := field(self, "path")
	if dir != "" do dir = loki.vm_real_path(vm, dir) or_else ""
	if stat, _ := loki.vm_file_stat(vm, dir); !stat.folder {
		return "", loki.vm_fail(vm, .Invalid, "%s: not a folder", field(self, "name")), false
	}
	if !valid_name(name) {
		return "", loki.vm_fail(vm, .Invalid, "\"%s\" is not a valid name", name), false
	}
	path = join(dir, name)
	// In a VM with a root it can also be a link, or a device
	shown := loki.vm_shown_like(vm, path, field(self, "path"))
	if _, allowed := loki.vm_path(vm, shown, op); !allowed {
		return "", refused(vm, shown, name), false
	}
	return path, {}, true
}

// --- Path ---------------------------------------------------------------------

@(private)
local :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	given := loki.as_string(a[0])
	if given == "" do given = "."
	// Absolute, so a later change of working directory doesn't move it.
	path, fail, ok := absolute(vm, given, .Fs_Stat)
	if !ok do return fail
	stat, there := loki.vm_file_stat(vm, path)
	if !there do return failed(vm, given, .Not_Exist)
	type: Path_Type = .Directory if stat.folder else .File
	shown := loki.vm_shown_like(vm, path, given)
	name := os.base(shown)
	if m, rest, is := loki.mount_of(shown); is && rest == "" do name = strings.trim_suffix(loki.MOUNT_START[m], ":/")
	return new_path(vm, path, given, name, type)
}

@(private)
local_list :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, pattern := a[0], loki.as_string(a[1])
	if pattern == "" do pattern = "*"
	dir, name := real_path(vm, self, "path", .Fs_Stat), field(self, "name")
	if dir == "" do return loki.vm_path_denied(vm, name)
	if stat, _ := loki.vm_file_stat(vm, dir); !stat.folder do return loki.vm_fail(vm, .Invalid, "%s: not a folder", name)
	if _, ok := loki.glob_stars(pattern); !ok do return loki.vm_fail(vm, .Invalid, "bad pattern \"%s\"", pattern)
	entries, err := loki.vm_file_list(vm, dir)
	if err != nil do return failed(vm, name, err)

	out := make([dynamic]loki.Value, context.temp_allocator)
	for e in entries {
		if !loki.glob_match(pattern, e.name, nil, false) do continue
		path := join(dir, e.name)
		type: Path_Type = .File
		// anything but a plain file may be a link to a folder
		if e.folder || (e.link && vm.root == "" && os.is_directory(path)) do type = .Directory
		append(&out, new_path(vm, path, field(self, "path"), e.name, type))
	}
	return loki.vm_new_slice(vm, "fs.Path", out[:])
}

@(private)
local_mkdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	name := loki.as_string(a[1])
	path, fail, ok := child(vm, a[0], name, .Fs_Mutate)
	if !ok do return fail
	// one that is already there is fine
	if err := os.make_directory(path); err != nil && !os.is_directory(path) do return failed(vm, name, err)
	return new_path(vm, path, field(a[0], "path"), name, .Directory)
}

@(private)
local_rmdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name := a[0], loki.as_string(a[1])
	path, fail, ok := child(vm, self, name, .Fs_Mutate)
	if !ok do return fail
	if !os.exists(path) do return failed(vm, name, .Not_Exist)
	if !os.is_directory(path) do return loki.vm_fail(vm, .Invalid, "%s: not a folder", name)
	if err := os.remove(path); err != nil do return failed(vm, name, err) // refuses a folder with anything in it
	loki.vm_retain(vm, self) // borrowed, and returned values are owned
	return self
}

@(private)
local_create :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	name, mode := loki.as_string(a[1]), loki.as_string(a[2])
	path, fail, ok := child(vm, a[0], name, .Fs_Mutate)
	if !ok do return fail
	if !valid_mode(mode) do return bad_mode(vm, name, mode)
	if os.is_directory(path) do return is_folder(vm, name)
	if !os.exists(path) {
		f, err := os.open(path, os.O_WRONLY | os.O_CREATE, os.Permissions_Read_All + {.Write_User})
		if err != nil do return failed(vm, name, err)
		os.close(f)
	}
	return new_file(vm, path, field(a[0], "path"), name, mode)
}

@(private)
local_open :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, mode := a[0], loki.as_string(a[1])
	name := field(self, "name")
	path := real_path(vm, self, "path", .Fs_Mutate if strings.contains_any(mode, "wa") else .Fs_Open)
	if !valid_mode(mode) do return bad_mode(vm, name, mode)
	if path == "" do return refused(vm, field(self, "path"), name)
	stat, there := loki.vm_file_stat(vm, path)
	if stat.folder do return is_folder(vm, name)
	if loki.vm_is_packed(vm, path) {
		if !there do return failed(vm, name, .Not_Exist)
		return new_file(vm, path, field(a[0], "path"), name, mode)
	}
	// Open it once, so a missing or forbidden file fails here and not later.
	flags: os.File_Flags
	if strings.contains_any(mode, "r") do flags += {.Read}
	if strings.contains_any(mode, "wa") do flags += {.Write}
	f, err := os.open(path, flags)
	if err != nil do return failed(vm, name, err)
	os.close(f)
	return new_file(vm, path, field(a[0], "path"), name, mode)
}

// --- File ---------------------------------------------------------------------

// Can this File still be used, for something that needs one of `modes`?
@(private)
usable :: proc(vm: ^loki.VM, self: loki.Value, modes, what: string) -> (fail: loki.Value, ok: bool) {
	if closed, _ := loki.struct_field(self, "closed"); loki.as_bool(closed) {
		return loki.vm_fail(vm, .Closed, "%s: closed", field(self, "name")), false
	}
	if !strings.contains_any(field(self, "mode"), modes) {
		return loki.vm_fail(vm, .Denied, "%s: not opened for %s", field(self, "name"), what), false
	}
	return {}, true
}

// The next `count` bytes. The file is only open during the call: the object
// keeps the position.
@(private)
local_read :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, count := a[0], loki.as_int(a[1])
	name := field(self, "name")
	if fail, ok := usable(vm, self, "r", "reading"); !ok do return fail
	if count < 0 do return loki.vm_fail(vm, .Invalid, "count is negative")
	path := real_path(vm, self, "path", .Fs_Open)
	if path == "" do return loki.vm_path_denied(vm, name)
	size: i64
	f: ^os.File
	if loki.vm_is_packed(vm, path) {
		stat, there := loki.vm_file_stat(vm, path)
		if !there do return failed(vm, name, .Not_Exist)
		size = stat.size
	} else {
		err: os.Error
		f, err = os.open(path)
		if err != nil do return failed(vm, name, err)
		size, err = os.file_size(f)
		if err != nil {
			os.close(f)
			return failed(vm, name, err)
		}
	}
	defer if f != nil do os.close(f)

	pos_v, _ := loki.struct_field(self, "pos")
	pos := loki.as_int(pos_v)
	n := min(count, size - pos) // never allocates more than the file holds
	if n <= 0 do return loki.vm_binary(vm, nil)
	if n > i64(max(i32)) do return loki.vm_fail(vm, .Invalid, "can't read more than 2 GB at once")
	buf := make([]u8, n)
	defer delete(buf)
	got := 0
	if f == nil {
		rerr: os.Error
		got, rerr = loki.vm_file_read_at(vm, path, buf, pos)
		if rerr != nil do return failed(vm, name, rerr)
	} else do for got < len(buf) {
		k, rerr := os.read_at(f, buf[got:], pos + i64(got))
		got += k
		if rerr == .EOF || (rerr == nil && k == 0) do break // it shrank meanwhile
		if rerr != nil do return failed(vm, name, rerr)
	}
	loki.struct_set(self, "pos", loki.int_value(pos + i64(got)))
	return loki.vm_binary(vm, buf[:got])
}

// The first call replaces the contents and later ones continue, so a loop of
// writes builds the file. With "a" in the mode every call adds to the end.
@(private)
local_write :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, data := a[0], loki.as_bytes(a[1])
	name := field(self, "name")
	if fail, ok := usable(vm, self, "wa", "writing"); !ok do return fail
	started, _ := loki.struct_field(self, "started")
	replace := !loki.as_bool(started) && !strings.contains_any(field(self, "mode"), "a")

	flags := os.O_WRONLY | os.O_CREATE | (os.O_TRUNC if replace else os.O_APPEND)
	path := real_path(vm, self, "path", .Fs_Mutate)
	if path == "" do return loki.vm_path_denied(vm, name)
	f, err := os.open(path, flags, os.Permissions_Read_All + {.Write_User})
	if err != nil do return failed(vm, name, err)
	defer os.close(f)
	if replace do loki.struct_set(self, "pos", loki.int_value(0))
	if len(data) > 0 {
		if _, werr := os.write(f, data); werr != nil do return failed(vm, name, werr)
	}
	loki.struct_set(self, "started", loki.bool_value(true))
	return {}
}

// Also works on a File that has been closed.
@(private)
local_delete :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	path, name := real_path(vm, self, "path", .Fs_Mutate), field(self, "name")
	if path == "" do return loki.vm_path_denied(vm, name)
	if !strings.contains_any(field(self, "mode"), "w") {
		return loki.vm_fail(vm, .Denied, "%s: not opened for writing", name)
	}
	if os.is_directory(path) do return is_folder(vm, name) // replaced since it was opened
	if err := os.remove(path); err != nil do return failed(vm, name, err)
	return {}
}
