// SQLite in a VM that is limited (loki/bastion.odin).
//
// SQL can name files too (ATTACH, VACUUM INTO), and so can what is in them: a
// journal says which other journal to delete. So every path goes through a VFS of
// our own, one for each open database. SQLite sees the paths that scripts see. They
// become real ones when it opens, deletes or looks for a file, if the script may.
package loki_data

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:strings"
import loki ".."

@(private)
Sq_Vfs :: struct {
	version, file_size, max_path: c.int,
	next:         ^Sq_Vfs,
	name:         cstring,
	app_data:     rawptr,
	open:         proc "c" (v: ^Sq_Vfs, path: cstring, file: ^rawptr, flags: c.int, out: ^c.int) -> c.int,
	remove:       proc "c" (v: ^Sq_Vfs, path: cstring, sync_dir: c.int) -> c.int,
	access:       proc "c" (v: ^Sq_Vfs, path: cstring, flags: c.int, found: ^c.int) -> c.int,
	full_path:    proc "c" (v: ^Sq_Vfs, path: cstring, n: c.int, out: [^]u8) -> c.int,
	library_open: proc "c" (v: ^Sq_Vfs, path: cstring) -> rawptr,
	others:       [11]rawptr, // these don't get paths
}

@(private)
Guarded_Vfs :: struct {
	using vfs: Sq_Vfs, // first: SQLite gives us a pointer to it
	base:      ^Sq_Vfs,
	owner:     loki.Owner,
	mounts:    [loki.Mount]string, // assets and state, or ""
	names:     map[string][]u8, // SQLite keeps the names of open files
}

@(private) sq_vfs_count: int

@(private) SQLITE_READONLY_FLAG :: c.int(0x1)
@(private) SQLITE_MAIN_DB       :: c.int(0x100)
@(private) SQLITE_CANTOPEN      :: c.int(14)
@(private) SQLITE_IOERR_DELETE  :: c.int(2570)
@(private) SQLITE_DENY          :: c.int(1)

// nil if this SQLite can't have one.
@(private)
vfs_make :: proc(vm: ^loki.VM) -> ^Guarded_Vfs {
	if sq.vfs_find == nil || sq.vfs_register == nil || sq.vfs_unregister == nil || sq.set_authorizer == nil do return nil
	base := sq.vfs_find(nil)
	if base == nil || base.version < 3 do return nil

	context.allocator = runtime.heap_allocator()
	v := new(Guarded_Vfs)
	v.vfs = base^
	v.base = base
	v.owner = loki.owner_make(vm)
	for dir, m in vm.mounts do v.mounts[m] = strings.clone(dir)
	sq_vfs_count += 1
	v.name = fmt.caprintf("loki-%d", sq_vfs_count)
	v.next = nil
	v.open = vfs_open
	v.remove = vfs_remove
	v.access = vfs_access
	v.full_path = vfs_full_path
	v.library_open = proc "c" (v: ^Sq_Vfs, path: cstring) -> rawptr { return nil }
	if sq.vfs_register(&v.vfs, 0) != SQLITE_OK {
		vfs_free(v)
		return nil
	}
	return v
}

// After its database is closed. nil is fine.
@(private)
vfs_destroy :: proc(v: ^Guarded_Vfs) {
	if v == nil do return
	sq.vfs_unregister(&v.vfs)
	vfs_free(v)
}

@(private)
vfs_free :: proc(v: ^Guarded_Vfs) {
	context.allocator = runtime.heap_allocator()
	for k, b in v.names {
		delete(k)
		delete(b)
	}
	delete(v.names)
	for dir in v.mounts do delete(dir)
	loki.owner_free(v.owner)
	delete(v.name)
	free(v)
}

// What SQL may not do in a VM that is limited. ATTACH can choose another VFS with a
// "file:" name, and these pragmas set folders for the whole process.
@(private)
guarded_authorizer :: proc "c" (user: rawptr, action: c.int, a, b, db, trigger: cstring) -> c.int {
	context = runtime.default_context()
	switch action {
	case 24: // SQLITE_ATTACH. nil: only known when it runs
		if a == nil || strings.equal_fold(string(a)[:min(5, len(a))], "file:") do return SQLITE_DENY
	case 19: // SQLITE_PRAGMA
		if strings.equal_fold(string(a), "temp_store_directory") || strings.equal_fold(string(a), "data_store_directory") do return SQLITE_DENY
	}
	return SQLITE_OK
}

@(private)
vfs_real :: proc(v: ^Guarded_Vfs, path: cstring, op: loki.Access) -> (real: string, ok: bool) {
	real = string(path)
	if m, rest, is := loki.mount_of(real); is {
		if v.mounts[m] == "" || (m == .Assets && op == .Fs_Mutate) do return "", false
		return loki.root_path(v.mounts[m], "/", rest)
	}
	if v.owner.root != "" do real = loki.root_path(v.owner.root, "/", real) or_return
	return real, loki.bastion_allows(v.owner.bastion, {op = op, what = real})
}

@(private)
vfs_open :: proc "c" (self: ^Sq_Vfs, path: cstring, file: ^rawptr, flags: c.int, out: ^c.int) -> c.int {
	context = runtime.default_context()
	v := (^Guarded_Vfs)(self)
	if path == nil do return v.base.open(v.base, nil, file, flags, out) // a temporary file
	flags := flags
	writes := SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
	real, ok := vfs_real(v, path, .Fs_Mutate if flags & writes != 0 else .Fs_Open)
	if !ok && flags & writes != 0 && flags & SQLITE_MAIN_DB != 0 {
		// It may read: SQLite takes that for a read-only database
		flags = flags &~ writes | SQLITE_READONLY_FLAG
		real, ok = vfs_real(v, path, .Fs_Open)
	}
	if !ok {
		file^ = nil // no methods: SQLite won't close it
		return SQLITE_CANTOPEN
	}
	context.allocator = runtime.heap_allocator()
	name, seen := v.names[real]
	if !seen {
		// SQLite looks for parameters around the name, up to four zeros
		name = make([]u8, len(real) + 8)
		copy(name[4:], real)
		v.names[strings.clone(real)] = name
	}
	return v.base.open(v.base, cstring(raw_data(name[4:])), file, flags, out)
}

@(private)
vfs_remove :: proc "c" (self: ^Sq_Vfs, path: cstring, sync_dir: c.int) -> c.int {
	context = runtime.default_context()
	v := (^Guarded_Vfs)(self)
	real, ok := vfs_real(v, path, .Fs_Mutate)
	if !ok do return SQLITE_IOERR_DELETE
	return v.base.remove(v.base, strings.clone_to_cstring(real, context.temp_allocator), sync_dir)
}

@(private)
vfs_access :: proc "c" (self: ^Sq_Vfs, path: cstring, flags: c.int, found: ^c.int) -> c.int {
	context = runtime.default_context()
	v := (^Guarded_Vfs)(self)
	real, ok := vfs_real(v, path, .Fs_Stat)
	if !ok {
		found^ = 0
		return SQLITE_OK
	}
	return v.base.access(v.base, strings.clone_to_cstring(real, context.temp_allocator), flags, found)
}

@(private)
vfs_full_path :: proc "c" (self: ^Sq_Vfs, path: cstring, n: c.int, out: [^]u8) -> c.int {
	context = runtime.default_context()
	v := (^Guarded_Vfs)(self)
	m, rest, mounted := loki.mount_of(string(path))
	if v.owner.root == "" && !mounted do return v.base.full_path(v.base, path, n, out)
	root := v.mounts[m] if mounted else v.owner.root
	if root == "" do return SQLITE_CANTOPEN
	real, ok := loki.root_path(root, "/", rest if mounted else string(path))
	if !ok do return SQLITE_CANTOPEN
	shown := loki.root_shown(root, real)
	if mounted do shown = strings.concatenate({loki.MOUNT_START[m], shown[1:]}, context.temp_allocator)
	if len(shown) >= int(n) do return SQLITE_CANTOPEN
	copy(out[:n], shown)
	out[len(shown)] = 0
	return SQLITE_OK
}
