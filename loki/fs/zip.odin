// Zip/pak archive provider for loki:fs (core:archive/zip).
// Implements fs.Path and fs.File so scripts that accept fs.Path / fs.File work
// identically on local folders, .zip/.pak files on disk, and in-memory zip blobs.
package loki_fs

import "core:archive"
import "core:archive/zip"
import "core:io"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import loki ".."

@(private)
register_zip :: proc(vm: ^loki.VM) {
	loki.vm_bind(vm, "fs.zip", zip_open_disk)
	loki.vm_bind(vm, "fs.zip_create", zip_create_disk)
	loki.vm_bind(vm, "fs.zip_bytes", zip_open_bytes)
	loki.vm_bind(vm, "fs.zip_read", zip_read)
	loki.vm_bind(vm, "fs.zip_write", zip_write)
	loki.vm_bind(vm, "fs.zip_delete", zip_delete)
	loki.vm_bind(vm, "fs.zip_list", zip_list)
	loki.vm_bind(vm, "fs.zip_mkdir", zip_mkdir)
	loki.vm_bind(vm, "fs.zip_rmdir", zip_rmdir)
	loki.vm_bind(vm, "fs.zip_create_file", zip_create_file)
	loki.vm_bind(vm, "fs.zip_open_file", zip_open_file)
}

@(private)
zip_fail :: proc(vm: ^loki.VM, name: string, err: zip.Error) -> loki.Value {
	#partial switch e in err {
	case archive.General_Error:
		#partial switch e {
		case .Not_Found:      return loki.vm_fail(vm, .NotFound, "%s: not found in archive", name)
		case .Exists:         return loki.vm_fail(vm, .Exists, "%s: already exists in archive", name)
		case .Busy:           return loki.vm_fail(vm, .Denied, "%s: archive is busy", name)
		case .Wrong_Password: return loki.vm_fail(vm, .Denied, "%s: wrong archive password", name)
		case:
			return loki.vm_fail(vm, .Invalid, "%s: archive error (%v)", name, e)
		}
	case os.Error:
		return failed(vm, name, e)
	case zip.Zip_Error:
		return loki.vm_fail(vm, .Invalid, "%s: invalid zip archive (%v)", name, e)
	}
	return loki.vm_fail(vm, .Failed, "%s: %v", name, err)
}

@(private)
clean_zip_path :: proc(s: string) -> string {
	p := s
	for strings.has_prefix(p, "./") do p = p[2:]
	for strings.has_prefix(p, "/") do p = p[1:]
	for strings.has_suffix(p, "/") do p = p[:len(p) - 1]
	return p
}

@(private)
zip_join :: proc(prefix, name: string) -> string {
	if prefix == "" do return name
	return strings.concatenate({prefix, "/", name}, context.temp_allocator)
}

@(private)
zip_is_writable :: proc(v: loki.Value) -> bool {
	f, _ := loki.struct_field(v, "writable")
	return loki.as_bool(f)
}

@(private)
zip_blob :: proc(v: loki.Value) -> loki.Value {
	f, _ := loki.struct_field(v, "blob")
	return f
}

@(private)
zip_path_type :: proc(v: loki.Value) -> Path_Type {
	f, _ := loki.struct_field(v, "type")
	return Path_Type(loki.as_int(f))
}

@(private)
new_zip_path :: proc(vm: ^loki.VM, archive_path, like, entry, name: string, type: Path_Type, writable: bool, blob: loki.Value) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.ZipPath")
	loki.struct_set(v, "type", loki.int_value(i64(type)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "archive", loki.vm_string(vm, loki.vm_shown_like(vm, archive_path, like)))
	loki.struct_set(v, "entry", loki.vm_string(vm, entry))
	loki.struct_set(v, "writable", loki.bool_value(writable))
	loki.vm_retain(vm, blob)
	loki.struct_set(v, "blob", blob)
	return v
}

@(private)
new_zip_file :: proc(vm: ^loki.VM, archive_path, like, entry, name, mode: string, writable: bool, blob: loki.Value) -> loki.Value {
	v := loki.vm_new_struct(vm, "fs.ZipFile")
	loki.struct_set(v, "type", loki.int_value(i64(Path_Type.File)))
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	loki.struct_set(v, "archive", loki.vm_string(vm, loki.vm_shown_like(vm, archive_path, like)))
	loki.struct_set(v, "entry", loki.vm_string(vm, entry))
	loki.struct_set(v, "mode", loki.vm_string(vm, mode))
	loki.struct_set(v, "writable", loki.bool_value(writable))
	loki.vm_retain(vm, blob)
	loki.struct_set(v, "blob", blob)
	return v
}

@(private)
open_zip_reader :: proc(vm: ^loki.VM, r: ^zip.Reader, self: loki.Value) -> zip.Error {
	if field(self, "archive") != "" {
		path := real_path(vm, self, "archive", .Fs_Open)
		if path == "" do return os.Error(io.Error.Permission_Denied)
		return open_zip_at(vm, r, path)
	}
	blob := zip_blob(self)
	return zip.open(r, loki.as_bytes(blob))
}

@(private)
open_zip_at :: proc(vm: ^loki.VM, r: ^zip.Reader, path: string) -> zip.Error {
	if !loki.vm_is_packed(vm, path) do return zip.open(r, path)
	data, err := loki.vm_file_keep(vm, path)
	if err != nil do return err
	return zip.open(r, data)
}

@(private)
zip_dir_has_children :: proc(r: ^zip.Reader, dir_entry: string) -> bool {
	prefix := ""
	if dir_entry != "" {
		prefix = strings.concatenate({dir_entry, "/"}, context.temp_allocator)
	}
	it := zip.iterator_create(r)
	defer zip.iterator_destroy(&it)
	for fi in zip.iterate(&it) {
		p := clean_zip_path(fi.path)
		if p == "" || p == dir_entry do continue
		if prefix == "" || strings.has_prefix(p, prefix) do return true
	}
	return false
}

@(private)
zip_entry_exists :: proc(r: ^zip.Reader, target: string) -> (exists: bool, is_dir: bool) {
	if target == "" do return true, true
	prefix := strings.concatenate({target, "/"}, context.temp_allocator)
	it := zip.iterator_create(r)
	defer zip.iterator_destroy(&it)
	for fi in zip.iterate(&it) {
		p := clean_zip_path(fi.path)
		if p == target {
			return true, fi.type == .Directory || strings.has_suffix(fi.path, "/")
		}
		if strings.has_prefix(p, prefix) {
			return true, true
		}
	}
	return false, false
}

// --- Constructors ------------------------------------------------------------

@(private)
zip_open_disk :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	given := loki.as_string(a[0])
	writable := loki.as_bool(a[1])
	path, fail, ok := absolute(vm, given, .Fs_Mutate if writable else .Fs_Open)
	if !ok do return fail
	if _, there := loki.vm_file_stat(vm, path); !there do return failed(vm, given, .Not_Exist)
	r: zip.Reader
	if zerr := open_zip_at(vm, &r, path); zerr != nil do return zip_fail(vm, given, zerr)
	zip.close(&r)
	return new_zip_path(vm, path, given, "", os.base(path), .Directory, writable, loki.vm_binary(vm, nil))
}

@(private)
zip_create_disk :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	given := loki.as_string(a[0])
	path, fail, ok := absolute(vm, given, .Fs_Mutate)
	if !ok do return fail
	if os.is_directory(path) do return is_folder(vm, given)
	zw: zip.Writer
	if zerr := zip.create(&zw, path); zerr != nil do return zip_fail(vm, given, zerr)
	defer zip.close(&zw)
	if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, given, cerr)
	return new_zip_path(vm, path, given, "", os.base(path), .Directory, true, loki.vm_binary(vm, nil))
}

@(private)
zip_open_bytes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	bytes := loki.as_bytes(a[0])
	r: zip.Reader
	if zerr := zip.open(&r, bytes); zerr != nil do return zip_fail(vm, "<memory.zip>", zerr)
	zip.close(&r)
	return new_zip_path(vm, "", "", "", "<memory.zip>", .Directory, false, a[0])
}

// --- Path methods ------------------------------------------------------------

@(private)
zip_list :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, pattern := a[0], loki.as_string(a[1])
	if pattern == "" do pattern = "*"
	name := field(self, "name")
	if zip_path_type(self) != .Directory do return loki.vm_fail(vm, .Invalid, "%s: not a folder", name)
	if _, ok := loki.glob_stars(pattern); !ok do return loki.vm_fail(vm, .Invalid, "bad pattern \"%s\"", pattern)

	r: zip.Reader
	if zerr := open_zip_reader(vm, &r, self); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&r)

	base := clean_zip_path(field(self, "entry"))
	prefix := ""
	if base != "" {
		prefix = strings.concatenate({base, "/"}, context.temp_allocator)
	}

	children := make(map[string]Path_Type, 16, context.temp_allocator)
	it := zip.iterator_create(&r)
	defer zip.iterator_destroy(&it)
	for fi in zip.iterate(&it) {
		p := clean_zip_path(fi.path)
		if p == "" || p == base do continue
		rel := p
		if prefix != "" {
			if !strings.has_prefix(p, prefix) do continue
			rel = p[len(prefix):]
		}
		if rel == "" do continue
		slash := strings.index_byte(rel, '/')
		if slash >= 0 {
			child_name := rel[:slash]
			if child_name != "" do children[child_name] = .Directory
		} else {
			t: Path_Type = .Directory if (fi.type == .Directory || strings.has_suffix(fi.path, "/")) else .File
			if prev, exists := children[rel]; !exists || t == .Directory {
				children[rel] = t
			}
		}
	}

	names := make([dynamic]string, 0, len(children), context.temp_allocator)
	for k in children {
		if loki.glob_match(pattern, k, nil, false) do append(&names, k)
	}
	slice.sort(names[:])

	archive_path := real_path(vm, self, "archive", .Fs_Open)
	writable := zip_is_writable(self)
	blob := zip_blob(self)
	out := make([dynamic]loki.Value, 0, len(names), context.temp_allocator)
	for cname in names {
		t := children[cname]
		append(&out, new_zip_path(vm, archive_path, field(self, "archive"), zip_join(base, cname), cname, t, writable, blob))
	}
	return loki.vm_new_slice(vm, "fs.Path", out[:])
}

@(private)
zip_mkdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name := a[0], loki.as_string(a[1])
	if zip_path_type(self) != .Directory do return loki.vm_fail(vm, .Invalid, "%s: not a folder", field(self, "name"))
	if !valid_name(name) do return loki.vm_fail(vm, .Invalid, "\"%s\" is not a valid name", name)
	if !zip_is_writable(self) do return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)

	archive_path := real_path(vm, self, "archive", .Fs_Mutate)
	if archive_path == "" do return loki.vm_path_denied(vm, name)
	entry := zip_join(clean_zip_path(field(self, "entry")), name)

	r: zip.Reader
	if zerr := zip.open(&r, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	exists, is_dir := zip_entry_exists(&r, entry)
	zip.close(&r)

	if exists {
		if !is_dir do return loki.vm_fail(vm, .Exists, "%s: a file with that name exists", name)
		return new_zip_path(vm, archive_path, field(self, "archive"), entry, name, .Directory, true, zip_blob(self))
	}

	zw: zip.Writer
	if zerr := zip.update(&zw, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&zw)
	fi := archive.File_Info{
		path              = strings.concatenate({entry, "/"}, context.temp_allocator),
		type              = .Directory,
		modification_time = time.now(),
	}
	if werr := zip.write_entry(&zw, fi, nil); werr != nil do return zip_fail(vm, name, werr)
	if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, name, cerr)
	return new_zip_path(vm, archive_path, field(self, "archive"), entry, name, .Directory, true, zip_blob(self))
}

@(private)
zip_rmdir :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name := a[0], loki.as_string(a[1])
	if zip_path_type(self) != .Directory do return loki.vm_fail(vm, .Invalid, "%s: not a folder", field(self, "name"))
	if !valid_name(name) do return loki.vm_fail(vm, .Invalid, "\"%s\" is not a valid name", name)
	if !zip_is_writable(self) do return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)

	archive_path := real_path(vm, self, "archive", .Fs_Mutate)
	if archive_path == "" do return loki.vm_path_denied(vm, name)
	entry := zip_join(clean_zip_path(field(self, "entry")), name)

	r: zip.Reader
	if zerr := zip.open(&r, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	exists, is_dir := zip_entry_exists(&r, entry)
	has_kids := zip_dir_has_children(&r, entry) if exists && is_dir else false
	zip.close(&r)

	if !exists do return loki.vm_fail(vm, .NotFound, "%s: doesn't exist", name)
	if !is_dir do return loki.vm_fail(vm, .Invalid, "%s: not a folder", name)
	if has_kids do return loki.vm_fail(vm, .Failed, "%s: directory not empty", name)

	zw: zip.Writer
	if zerr := zip.update(&zw, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&zw)
	if rerr := zip.remove_entry(&zw, entry); rerr != nil do return zip_fail(vm, name, rerr)
	if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, name, cerr)
	loki.vm_retain(vm, self)
	return self
}

@(private)
zip_create_file :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, name, mode := a[0], loki.as_string(a[1]), loki.as_string(a[2])
	if zip_path_type(self) != .Directory do return loki.vm_fail(vm, .Invalid, "%s: not a folder", field(self, "name"))
	if !valid_name(name) do return loki.vm_fail(vm, .Invalid, "\"%s\" is not a valid name", name)
	if !valid_mode(mode) do return bad_mode(vm, name, mode)
	if !zip_is_writable(self) do return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)

	archive_path := real_path(vm, self, "archive", .Fs_Mutate)
	if archive_path == "" do return loki.vm_path_denied(vm, name)
	entry := zip_join(clean_zip_path(field(self, "entry")), name)

	r: zip.Reader
	if zerr := zip.open(&r, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	exists, is_dir := zip_entry_exists(&r, entry)
	zip.close(&r)

	if exists && is_dir do return is_folder(vm, name)
	if !exists {
		zw: zip.Writer
		if zerr := zip.update(&zw, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
		defer zip.close(&zw)
		if werr := zip.write_entry(&zw, entry, []u8{}); werr != nil do return zip_fail(vm, name, werr)
		if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, name, cerr)
	}
	return new_zip_file(vm, archive_path, field(self, "archive"), entry, name, mode, true, zip_blob(self))
}

@(private)
zip_open_file :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, mode := a[0], loki.as_string(a[1])
	name := field(self, "name")
	if !valid_mode(mode) do return bad_mode(vm, name, mode)
	if zip_path_type(self) == .Directory do return is_folder(vm, name)
	writable := zip_is_writable(self)
	if strings.contains_any(mode, "wa") && !writable {
		return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)
	}

	entry := clean_zip_path(field(self, "entry"))
	r: zip.Reader
	if zerr := open_zip_reader(vm, &r, self); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&r)
	if _, ferr := zip.find(&r, entry); ferr != nil do return zip_fail(vm, name, ferr)
	return new_zip_file(vm, real_path(vm, self, "archive", .Fs_Open), field(self, "archive"), entry, name, mode, writable, zip_blob(self))
}

// --- File methods ------------------------------------------------------------

@(private)
zip_read :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, count := a[0], loki.as_int(a[1])
	name := field(self, "name")
	if fail, ok := usable(vm, self, "r", "reading"); !ok do return fail
	if count < 0 do return loki.vm_fail(vm, .Invalid, "count is negative")

	r: zip.Reader
	if zerr := open_zip_reader(vm, &r, self); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&r)

	entry := clean_zip_path(field(self, "entry"))
	fi, ferr := zip.find(&r, entry)
	if ferr != nil do return zip_fail(vm, name, ferr)
	buf: [dynamic]u8
	defer delete(buf)
	if xerr := zip.extract(&r, fi.handle, &buf); xerr != nil do return zip_fail(vm, name, xerr)

	pos_v, _ := loki.struct_field(self, "pos")
	pos := loki.as_int(pos_v)
	size := i64(len(buf))
	n := min(count, size - pos)
	if n <= 0 do return loki.vm_binary(vm, nil)
	if n > i64(max(i32)) do return loki.vm_fail(vm, .Invalid, "can't read more than 2 GB at once")
	loki.struct_set(self, "pos", loki.int_value(pos + n))
	return loki.vm_binary(vm, buf[pos:pos + n])
}

@(private)
zip_write :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self, data := a[0], loki.as_bytes(a[1])
	name := field(self, "name")
	if fail, ok := usable(vm, self, "wa", "writing"); !ok do return fail
	if !zip_is_writable(self) do return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)

	archive_path := real_path(vm, self, "archive", .Fs_Mutate)
	if archive_path == "" do return loki.vm_path_denied(vm, name)
	entry := clean_zip_path(field(self, "entry"))
	started, _ := loki.struct_field(self, "started")
	replace := !loki.as_bool(started) && !strings.contains_any(field(self, "mode"), "a")

	payload: [dynamic]u8
	defer delete(payload)
	if !replace {
		r: zip.Reader
		if zerr := zip.open(&r, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
		if fi, ferr := zip.find(&r, entry); ferr == nil {
			_ = zip.extract(&r, fi.handle, &payload)
		}
		zip.close(&r)
	}
	append(&payload, ..data)

	zw: zip.Writer
	if zerr := zip.update(&zw, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&zw)
	if werr := zip.write_entry(&zw, entry, payload[:], zip.Entry_Options{replace = true}); werr != nil {
		return zip_fail(vm, name, werr)
	}
	if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, name, cerr)
	if replace do loki.struct_set(self, "pos", loki.int_value(0))
	loki.struct_set(self, "started", loki.bool_value(true))
	return {}
}

@(private)
zip_delete :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	self := a[0]
	name := field(self, "name")
	if !strings.contains_any(field(self, "mode"), "w") {
		return loki.vm_fail(vm, .Denied, "%s: not opened for writing", name)
	}
	if !zip_is_writable(self) do return loki.vm_fail(vm, .Denied, "%s: archive is read-only", name)

	archive_path := real_path(vm, self, "archive", .Fs_Mutate)
	if archive_path == "" do return loki.vm_path_denied(vm, name)
	entry := clean_zip_path(field(self, "entry"))
	zw: zip.Writer
	if zerr := zip.update(&zw, archive_path); zerr != nil do return zip_fail(vm, name, zerr)
	defer zip.close(&zw)
	if rerr := zip.remove_entry(&zw, entry); rerr != nil do return zip_fail(vm, name, rerr)
	if cerr := zip.commit(&zw); cerr != nil do return zip_fail(vm, name, cerr)
	return {}
}
