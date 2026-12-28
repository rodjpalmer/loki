package loki_data

import "base:runtime"
import "core:c"
import "core:dynlib"
import "core:fmt"
import "core:strings"
import "core:sync"
import loki ".."

// ---------------------------------------------------------------------------
// Dynamic SQLite3 binding (core:dynlib — zero compile-time .lib required)
// ---------------------------------------------------------------------------
//
// On Windows: prefers `sqlite3.dll` next to the executable, automatically
// falling back to Windows' built-in `winsqlite3.dll`.
// On Linux/macOS: loads system `libsqlite3`.

@(private) SQLITE_OK         :: c.int(0)
@(private) SQLITE_ROW        :: c.int(100)
@(private) SQLITE_DONE       :: c.int(101)
@(private) SQLITE_NULL       :: c.int(5)

@(private) SQLITE_OPEN_READWRITE :: c.int(0x00000002)
@(private) SQLITE_OPEN_CREATE    :: c.int(0x00000004)
@(private) SQLITE_OPEN_FULLMUTEX :: c.int(0x00010000)

@(private)
SQLite_API :: struct {
	lib:               dynlib.Library,
	loaded:            bool,
	tried:             bool,
	open_v2:           proc "c" (filename: cstring, ppDb: ^rawptr, flags: c.int, zVfs: cstring) -> c.int,
	close_v2:          proc "c" (db: rawptr) -> c.int,
	errmsg:            proc "c" (db: rawptr) -> cstring,
	exec:              proc "c" (db: rawptr, sql: cstring, cb: rawptr, arg: rawptr, errmsg: ^cstring) -> c.int,
	free:              proc "c" (ptr: rawptr),
	busy_timeout:      proc "c" (db: rawptr, ms: c.int) -> c.int,
	changes:           proc "c" (db: rawptr) -> c.int,
	last_insert_rowid: proc "c" (db: rawptr) -> i64,
	prepare_v2:        proc "c" (db: rawptr, zSql: cstring, nByte: c.int, ppStmt: ^rawptr, pzTail: ^cstring) -> c.int,
	finalize:          proc "c" (stmt: rawptr) -> c.int,
	reset:             proc "c" (stmt: rawptr) -> c.int,
	clear_bindings:    proc "c" (stmt: rawptr) -> c.int,
	step:              proc "c" (stmt: rawptr) -> c.int,
	bind_int64:        proc "c" (stmt: rawptr, idx: c.int, val: i64) -> c.int,
	bind_double:       proc "c" (stmt: rawptr, idx: c.int, val: f64) -> c.int,
	bind_text:         proc "c" (stmt: rawptr, idx: c.int, val: rawptr, n: c.int, dtor: rawptr) -> c.int,
	bind_blob:         proc "c" (stmt: rawptr, idx: c.int, val: rawptr, n: c.int, dtor: rawptr) -> c.int,
	bind_null:         proc "c" (stmt: rawptr, idx: c.int) -> c.int,
	column_count:      proc "c" (stmt: rawptr) -> c.int,
	column_name:       proc "c" (stmt: rawptr, i: c.int) -> cstring,
	column_type:       proc "c" (stmt: rawptr, i: c.int) -> c.int,
	column_int64:      proc "c" (stmt: rawptr, i: c.int) -> i64,
	column_double:     proc "c" (stmt: rawptr, i: c.int) -> f64,
	column_text:       proc "c" (stmt: rawptr, i: c.int) -> [^]u8,
	column_blob:       proc "c" (stmt: rawptr, i: c.int) -> rawptr,
	column_bytes:      proc "c" (stmt: rawptr, i: c.int) -> c.int,
	// Only for VMs that are limited (sqlite_guard.odin), may be nil
	vfs_find:          proc "c" (name: cstring) -> ^Sq_Vfs,
	vfs_register:      proc "c" (vfs: ^Sq_Vfs, default: c.int) -> c.int,
	vfs_unregister:    proc "c" (vfs: ^Sq_Vfs) -> c.int,
	set_authorizer:    proc "c" (db: rawptr, cb: proc "c" (user: rawptr, action: c.int, a, b, db, trigger: cstring) -> c.int, user: rawptr) -> c.int,
}

@(private) sq: SQLite_API
@(private) sq_mu: sync.Mutex

@(private)
SQLite_DB_Entry :: struct {
	handle: rawptr,
	owner:  loki.Owner,
	vfs:    ^Guarded_Vfs, // only if the VM is limited
	closed: bool,
}

@(private)
SQLite_Stmt_Entry :: struct {
	handle: rawptr,
	db_id:  i64,
	owner:  loki.Owner,
	closed: bool,
}

@(private) sq_dbs:      map[i64]^SQLite_DB_Entry
@(private) sq_stmts:    map[i64]^SQLite_Stmt_Entry
@(private) sq_next_id:  i64 = 1
@(private) empty_byte:  u8  = 0

@(private)
sqlite_transient :: #force_inline proc() -> rawptr {
	return rawptr(uintptr(~uintptr(0)))
}

@(private)
ensure_sqlite :: proc() -> bool {
	if sq.tried do return sq.loaded
	sq.tried = true

	when ODIN_OS == .Windows {
		candidates := [?]string{"sqlite3.dll", "winsqlite3.dll"}
	} else when ODIN_OS == .Darwin {
		candidates := [?]string{"libsqlite3.dylib", "/usr/lib/libsqlite3.dylib"}
	} else {
		candidates := [?]string{"libsqlite3.so.0", "libsqlite3.so"}
	}

	lib: dynlib.Library
	ok := false
	for name in candidates {
		if l, loaded := dynlib.load_library(name); loaded {
			lib = l
			ok = true
			break
		}
	}
	if !ok do return false

	sym :: proc(lib: dynlib.Library, name: string, $T: typeid) -> (T, bool) {
		p, found := dynlib.symbol_address(lib, name)
		if !found || p == nil do return nil, false
		return cast(T)p, true
	}

	ok_all := true
	load :: proc(lib: dynlib.Library, name: string, dst: ^$T, ok_all: ^bool) {
		p, found := dynlib.symbol_address(lib, name)
		if !found || p == nil {
			ok_all^ = false
			return
		}
		dst^ = cast(T)p
	}

	load(lib, "sqlite3_open_v2", &sq.open_v2, &ok_all)
	load(lib, "sqlite3_close_v2", &sq.close_v2, &ok_all)
	load(lib, "sqlite3_errmsg", &sq.errmsg, &ok_all)
	load(lib, "sqlite3_exec", &sq.exec, &ok_all)
	load(lib, "sqlite3_free", &sq.free, &ok_all)
	load(lib, "sqlite3_busy_timeout", &sq.busy_timeout, &ok_all)
	load(lib, "sqlite3_changes", &sq.changes, &ok_all)
	load(lib, "sqlite3_last_insert_rowid", &sq.last_insert_rowid, &ok_all)
	load(lib, "sqlite3_prepare_v2", &sq.prepare_v2, &ok_all)
	load(lib, "sqlite3_finalize", &sq.finalize, &ok_all)
	load(lib, "sqlite3_reset", &sq.reset, &ok_all)
	load(lib, "sqlite3_clear_bindings", &sq.clear_bindings, &ok_all)
	load(lib, "sqlite3_step", &sq.step, &ok_all)
	load(lib, "sqlite3_bind_int64", &sq.bind_int64, &ok_all)
	load(lib, "sqlite3_bind_double", &sq.bind_double, &ok_all)
	load(lib, "sqlite3_bind_text", &sq.bind_text, &ok_all)
	load(lib, "sqlite3_bind_blob", &sq.bind_blob, &ok_all)
	load(lib, "sqlite3_bind_null", &sq.bind_null, &ok_all)
	load(lib, "sqlite3_column_count", &sq.column_count, &ok_all)
	load(lib, "sqlite3_column_name", &sq.column_name, &ok_all)
	load(lib, "sqlite3_column_type", &sq.column_type, &ok_all)
	load(lib, "sqlite3_column_int64", &sq.column_int64, &ok_all)
	load(lib, "sqlite3_column_double", &sq.column_double, &ok_all)
	load(lib, "sqlite3_column_text", &sq.column_text, &ok_all)
	load(lib, "sqlite3_column_blob", &sq.column_blob, &ok_all)
	load(lib, "sqlite3_column_bytes", &sq.column_bytes, &ok_all)

	if !ok_all {
		dynlib.unload_library(lib)
		return false
	}
	found_all := true
	load(lib, "sqlite3_vfs_find", &sq.vfs_find, &found_all)
	load(lib, "sqlite3_vfs_register", &sq.vfs_register, &found_all)
	load(lib, "sqlite3_vfs_unregister", &sq.vfs_unregister, &found_all)
	load(lib, "sqlite3_set_authorizer", &sq.set_authorizer, &found_all)
	sq.lib = lib
	sq.loaded = true
	return true
}

@(private)
sqlite_shutdown :: proc() {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	context.allocator = runtime.heap_allocator()
	for _, s in sq_stmts {
		if !s.closed && s.handle != nil && sq.loaded {
			sq.finalize(s.handle)
		}
		loki.owner_free(s.owner)
		free(s)
	}
	delete(sq_stmts)
	sq_stmts = {}

	for _, d in sq_dbs {
		if !d.closed && d.handle != nil && sq.loaded {
			sq.close_v2(d.handle)
		}
		loki.owner_free(d.owner)
		vfs_destroy(d.vfs)
		free(d)
	}
	delete(sq_dbs)
	sq_dbs = {}

	if sq.loaded && sq.lib != nil {
		dynlib.unload_library(sq.lib)
	}
	sq = {}
}

@(private)
sq_err_str :: proc(db: rawptr) -> string {
	if db == nil || !sq.loaded do return "sqlite3 error"
	msg := sq.errmsg(db)
	if msg == nil do return "sqlite3 error"
	return string(msg)
}

@(private)
get_db_id :: proc(v: loki.Value) -> i64 {
	f, ok := loki.struct_field(v, "id")
	return loki.as_int(f) if ok else 0
}

@(private)
get_db_locked :: proc(vm: ^loki.VM, id: i64) -> (^SQLite_DB_Entry, bool) {
	e, ok := sq_dbs[id]
	if !ok || e.closed || e.handle == nil || !loki.vm_may_use(vm, e.owner) do return nil, false
	return e, true
}

@(private)
get_stmt_locked :: proc(vm: ^loki.VM, id: i64) -> (^SQLite_Stmt_Entry, bool) {
	e, ok := sq_stmts[id]
	if !ok || e.closed || e.handle == nil || !loki.vm_may_use(vm, e.owner) do return nil, false
	return e, true
}

@(private)
quote_ident :: proc(name: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_byte(&b, '"')
	for ch in name {
		if ch == '"' do strings.write_string(&b, "\"\"")
		else do strings.write_rune(&b, ch)
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

// ---------------------------------------------------------------------------
// SQLite DB / Stmt / Table natives
// ---------------------------------------------------------------------------

@(private)
sqlite_available :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	return loki.bool_value(ensure_sqlite())
}

@(private)
db_open :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	if !ensure_sqlite() {
		return loki.vm_fail(vm, .NotFound, "sqlite3 library not found (place sqlite3.dll next to the program)")
	}
	path := loki.as_string(a[0])
	if path == "" do return loki.vm_fail(vm, .Invalid, "database path cannot be empty (use \":memory:\" for in-memory)")

	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	vfs: ^Guarded_Vfs
	if vm.root != "" || vm.bastion != nil {
		if path != ":memory:" {
			real, ok := loki.vm_path(vm, path, .Fs_Open)
			if !ok do return loki.vm_path_denied(vm, path)
			cpath = strings.clone_to_cstring(loki.vm_shown_path(vm, real), context.temp_allocator)
		}
		vfs = vfs_make(vm)
		if vfs == nil do return loki.vm_fail(vm, .Denied, "sqlite open '%s': this SQLite library can't be guarded", path)
	}
	handle: rawptr
	flags := SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
	rc := sq.open_v2(cpath, &handle, flags, vfs.name if vfs != nil else nil)
	if rc != SQLITE_OK {
		msg := sq_err_str(handle)
		if handle != nil do sq.close_v2(handle)
		vfs_destroy(vfs)
		return loki.vm_fail(vm, .Failed, "sqlite open '%s': %s", path, msg)
	}
	sq.busy_timeout(handle, 5000)
	if vfs != nil do sq.set_authorizer(handle, guarded_authorizer, nil)

	entry := new(SQLite_DB_Entry, runtime.heap_allocator())
	entry.handle = handle
	entry.owner = loki.owner_make(vm)
	entry.vfs = vfs
	id := sq_next_id
	sq_next_id += 1
	if sq_dbs == nil do sq_dbs = make(map[i64]^SQLite_DB_Entry, 8, runtime.heap_allocator())
	sq_dbs[id] = entry

	out := loki.vm_new_struct(vm, "data.DB")
	loki.struct_set(out, "id", loki.int_value(id))
	return out
}

@(private)
db_exec :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db, ok := get_db_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")

	csql := strings.clone_to_cstring(loki.as_string(a[1]), context.temp_allocator)
	errmsg: cstring
	rc := sq.exec(db.handle, csql, nil, nil, &errmsg)
	if rc != SQLITE_OK {
		msg := string(errmsg) if errmsg != nil else sq_err_str(db.handle)
		res := loki.vm_fail(vm, .Failed, "sqlite exec: %s", msg)
		if errmsg != nil do sq.free(rawptr(errmsg))
		return res
	}
	return {}
}

@(private)
db_prepare :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	id := get_db_id(a[0])
	db, ok := get_db_locked(vm, id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")

	sql := loki.as_string(a[1])
	csql := strings.clone_to_cstring(sql, context.temp_allocator)
	stmt: rawptr
	rc := sq.prepare_v2(db.handle, csql, c.int(len(sql)), &stmt, nil)
	if rc != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "sqlite prepare: %s", sq_err_str(db.handle))
	}

	entry := new(SQLite_Stmt_Entry, runtime.heap_allocator())
	entry.owner = loki.owner_make(vm)
	entry.handle = stmt
	entry.db_id = id
	sid := sq_next_id
	sq_next_id += 1
	if sq_stmts == nil do sq_stmts = make(map[i64]^SQLite_Stmt_Entry, 16, runtime.heap_allocator())
	sq_stmts[sid] = entry

	out := loki.vm_new_struct(vm, "data.Stmt")
	loki.struct_set(out, "id", loki.int_value(sid))
	return out
}

@(private)
sql_type_for :: proc(t: ^loki.Type) -> (string, bool) {
	#partial switch t.kind {
	case .Int, .Enum, .Rune, .Bool: return "INTEGER", true
	case .Float:                    return "REAL", true
	case .String:                   return "TEXT", true
	case .Binary:                   return "BLOB", true
	}
	return "", false
}

@(private)
db_create_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db, ok := get_db_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")

	name := loki.as_string(a[1])
	if name == "" do return loki.vm_fail(vm, .Invalid, "table name cannot be empty")
	row_t := loki.as_type(a[2])
	if row_t == nil || row_t.kind != .Struct {
		return loki.vm_fail(vm, .Invalid, "create_table requires a struct Type (use type_of(MyStruct))")
	}
	if len(row_t.fields) == 0 {
		return loki.vm_fail(vm, .Invalid, "struct '%s' has no fields", row_t.name)
	}

	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "CREATE TABLE IF NOT EXISTS %s (", quote_ident(name))
	for f, i in row_t.fields {
		st, sok := sql_type_for(f.type)
		if !sok {
			return loki.vm_fail(vm, .Invalid, "field '%s.%s' has type '%s' which cannot be stored in a SQLite column", row_t.name, f.name, loki.type_name(f.type))
		}
		if i > 0 do strings.write_string(&b, ", ")
		fmt.sbprintf(&b, "%s %s", quote_ident(f.name), st)
	}
	strings.write_byte(&b, ')')

	csql := strings.clone_to_cstring(strings.to_string(b), context.temp_allocator)
	errmsg: cstring
	rc := sq.exec(db.handle, csql, nil, nil, &errmsg)
	if rc != SQLITE_OK {
		msg := string(errmsg) if errmsg != nil else sq_err_str(db.handle)
		res := loki.vm_fail(vm, .Failed, "create_table '%s': %s", name, msg)
		if errmsg != nil do sq.free(rawptr(errmsg))
		return res
	}
	return {}
}

@(private)
db_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db_id := get_db_id(a[0])
	if _, ok := get_db_locked(vm, db_id); !ok {
		return loki.vm_fail(vm, .Closed, "database is closed")
	}
	name := loki.as_string(a[1])
	if name == "" do return loki.vm_fail(vm, .Invalid, "table name cannot be empty")
	row_t := loki.as_type(a[2])
	if row_t == nil || row_t.kind != .Struct {
		return loki.vm_fail(vm, .Invalid, "table() requires a struct Type (use type_of(MyStruct))")
	}

	out := loki.vm_new_struct(vm, "data.Table")
	loki.struct_set(out, "db", loki.int_value(db_id))
	loki.struct_set(out, "name", loki.vm_string(vm, name))
	loki.struct_set(out, "row_type", loki.type_value(row_t))
	return out
}

@(private)
db_changes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db, ok := get_db_locked(vm, get_db_id(a[0]))
	if !ok do return loki.int_value(0)
	return loki.int_value(i64(sq.changes(db.handle)))
}

@(private)
db_last_insert_id :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db, ok := get_db_locked(vm, get_db_id(a[0]))
	if !ok do return loki.int_value(0)
	return loki.int_value(sq.last_insert_rowid(db.handle))
}

@(private)
db_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	id := get_db_id(a[0])
	if _, ok := get_db_locked(vm, id); !ok do return {}
	// Close any statements belonging to this DB first.
	for _, s in sq_stmts {
		if s.db_id == id && !s.closed && s.handle != nil {
			sq.finalize(s.handle)
			s.handle = nil
			s.closed = true
		}
	}
	if db, ok := sq_dbs[id]; ok && !db.closed {
		if db.handle != nil do sq.close_v2(db.handle)
		vfs_destroy(db.vfs)
		db.vfs = nil
		db.handle = nil
		db.closed = true
	}
	return {}
}

// --- Stmt natives ---

@(private)
stmt_bind_int :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	if sq.bind_int64(s.handle, c.int(loki.as_int(a[1])), loki.as_int(a[2])) != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "bind_int failed at index %d", loki.as_int(a[1]))
	}
	return {}
}

@(private)
stmt_bind_float :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	if sq.bind_double(s.handle, c.int(loki.as_int(a[1])), loki.as_float(a[2])) != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "bind_float failed at index %d", loki.as_int(a[1]))
	}
	return {}
}

@(private)
stmt_bind_string :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	txt := loki.as_string(a[2])
	ptr: rawptr = raw_data(txt) if len(txt) > 0 else &empty_byte
	if sq.bind_text(s.handle, c.int(loki.as_int(a[1])), ptr, c.int(len(txt)), sqlite_transient()) != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "bind_string failed at index %d", loki.as_int(a[1]))
	}
	return {}
}

@(private)
stmt_bind_bytes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	bs := loki.as_bytes(a[2])
	ptr: rawptr = raw_data(bs) if len(bs) > 0 else &empty_byte
	if sq.bind_blob(s.handle, c.int(loki.as_int(a[1])), ptr, c.int(len(bs)), sqlite_transient()) != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "bind_bytes failed at index %d", loki.as_int(a[1]))
	}
	return {}
}

@(private)
stmt_bind_null :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	if sq.bind_null(s.handle, c.int(loki.as_int(a[1]))) != SQLITE_OK {
		return loki.vm_fail(vm, .Invalid, "bind_null failed at index %d", loki.as_int(a[1]))
	}
	return {}
}

@(private)
stmt_step :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	rc := sq.step(s.handle)
	if rc == SQLITE_ROW do return loki.bool_value(true)
	if rc == SQLITE_DONE do return loki.bool_value(false)
	db, _ := get_db_locked(vm, s.db_id)
	return loki.vm_fail(vm, .Failed, "sqlite step: %s", sq_err_str(db.handle if db != nil else nil))
}

@(private)
stmt_reset :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_fail(vm, .Closed, "statement is closed")
	sq.reset(s.handle)
	sq.clear_bindings(s.handle)
	return {}
}

@(private)
stmt_col_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.int_value(0)
	return loki.int_value(i64(sq.column_count(s.handle)))
}

@(private)
stmt_col_name :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_string(vm, "")
	nm := sq.column_name(s.handle, c.int(loki.as_int(a[1])))
	return loki.vm_string(vm, string(nm) if nm != nil else "")
}

@(private)
stmt_col_is_null :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.bool_value(true)
	return loki.bool_value(sq.column_type(s.handle, c.int(loki.as_int(a[1]))) == SQLITE_NULL)
}

@(private)
stmt_col_int :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.int_value(0)
	return loki.int_value(sq.column_int64(s.handle, c.int(loki.as_int(a[1]))))
}

@(private)
stmt_col_float :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.float_value(0)
	return loki.float_value(sq.column_double(s.handle, c.int(loki.as_int(a[1]))))
}

@(private)
stmt_col_string :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_string(vm, "")
	col := c.int(loki.as_int(a[1]))
	n := int(sq.column_bytes(s.handle, col))
	p := sq.column_text(s.handle, col)
	if p == nil || n <= 0 do return loki.vm_string(vm, "")
	return loki.vm_string(vm, string(p[:n]))
}

@(private)
stmt_col_bytes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	s, ok := get_stmt_locked(vm, get_db_id(a[0]))
	if !ok do return loki.vm_binary(vm, nil)
	col := c.int(loki.as_int(a[1]))
	n := int(sq.column_bytes(s.handle, col))
	p := sq.column_blob(s.handle, col)
	if p == nil || n <= 0 do return loki.vm_binary(vm, nil)
	return loki.vm_binary(vm, ([^]u8)(p)[:n])
}

@(private)
stmt_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	id := get_db_id(a[0])
	if s, ok := get_stmt_locked(vm, id); ok {
		if s.handle != nil do sq.finalize(s.handle)
		s.handle = nil
		s.closed = true
	}
	return {}
}

// --- Table natives ---

@(private)
table_info :: proc(tv: loki.Value) -> (db_id: i64, name: string, row_t: ^loki.Type) {
	if f, ok := loki.struct_field(tv, "db"); ok do db_id = loki.as_int(f)
	if f, ok := loki.struct_field(tv, "name"); ok do name = loki.as_string(f)
	if f, ok := loki.struct_field(tv, "row_type"); ok do row_t = loki.as_type(f)
	return
}

@(private)
bind_loki_value :: proc(stmt: rawptr, idx: c.int, v: loki.Value) -> c.int {
	#partial switch v.kind {
	case .Nil:
		return sq.bind_null(stmt, idx)
	case .Int, .UInt:
		return sq.bind_int64(stmt, idx, loki.as_int(v))
	case .Float:
		return sq.bind_double(stmt, idx, loki.as_float(v))
	case .Bool:
		return sq.bind_int64(stmt, idx, 1 if loki.as_bool(v) else 0)
	case .Str:
		s := loki.as_string(v)
		p: rawptr = raw_data(s) if len(s) > 0 else &empty_byte
		return sq.bind_text(stmt, idx, p, c.int(len(s)), sqlite_transient())
	case .Bin:
		bs := loki.as_bytes(v)
		p: rawptr = raw_data(bs) if len(bs) > 0 else &empty_byte
		return sq.bind_blob(stmt, idx, p, c.int(len(bs)), sqlite_transient())
	}
	return sq.bind_null(stmt, idx)
}

@(private)
prepare_insert_sql :: proc(name: string, row_t: ^loki.Type) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "INSERT INTO %s (", quote_ident(name))
	for f, i in row_t.fields {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, quote_ident(f.name))
	}
	strings.write_string(&b, ") VALUES (")
	for i in 0 ..< len(row_t.fields) {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_byte(&b, '?')
	}
	strings.write_byte(&b, ')')
	return strings.to_string(b)
}

@(private)
table_insert :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db_id, name, row_t := table_info(a[0])
	db, ok := get_db_locked(vm, db_id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")
	if row_t == nil || row_t.kind != .Struct do return loki.vm_fail(vm, .Invalid, "table has no struct row type")
	if loki.struct_field_count(a[1]) != len(row_t.fields) {
		return loki.vm_fail(vm, .Invalid, "insert into '%s': row does not match '%s'", name, row_t.name)
	}

	sql := prepare_insert_sql(name, row_t)
	csql := strings.clone_to_cstring(sql, context.temp_allocator)
	stmt: rawptr
	if sq.prepare_v2(db.handle, csql, c.int(len(sql)), &stmt, nil) != SQLITE_OK {
		return loki.vm_fail(vm, .Failed, "insert into '%s': %s", name, sq_err_str(db.handle))
	}
	defer sq.finalize(stmt)

	for i in 0 ..< len(row_t.fields) {
		fv := loki.struct_get_index(a[1], i)
		bind_loki_value(stmt, c.int(i + 1), fv)
		loki.vm_release(vm, fv)
	}
	if sq.step(stmt) != SQLITE_DONE {
		return loki.vm_fail(vm, .Failed, "insert into '%s': %s", name, sq_err_str(db.handle))
	}
	return {}
}

@(private)
table_insert_many :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db_id, name, row_t := table_info(a[0])
	db, ok := get_db_locked(vm, db_id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")
	if row_t == nil || row_t.kind != .Struct do return loki.vm_fail(vm, .Invalid, "table has no struct row type")

	if a[1].kind != .Slice do return loki.vm_fail(vm, .Invalid, "insert_many into '%s': expected a slice of rows", name)
	nrows := loki.slice_len(a[1])
	if nrows == 0 do return {}

	sql := prepare_insert_sql(name, row_t)
	csql := strings.clone_to_cstring(sql, context.temp_allocator)
	stmt: rawptr
	if sq.prepare_v2(db.handle, csql, c.int(len(sql)), &stmt, nil) != SQLITE_OK {
		return loki.vm_fail(vm, .Failed, "insert_many into '%s': %s", name, sq_err_str(db.handle))
	}
	defer sq.finalize(stmt)

	in_tx := sq.exec(db.handle, "BEGIN", nil, nil, nil) == SQLITE_OK
	for ridx in 0 ..< nrows {
		rv := loki.slice_get(a[1], ridx)
		if loki.struct_field_count(rv) != len(row_t.fields) {
			loki.vm_release(vm, rv)
			if in_tx do sq.exec(db.handle, "ROLLBACK", nil, nil, nil)
			return loki.vm_fail(vm, .Invalid, "insert_many into '%s': row does not match '%s'", name, row_t.name)
		}
		for i in 0 ..< len(row_t.fields) {
			fv := loki.struct_get_index(rv, i)
			bind_loki_value(stmt, c.int(i + 1), fv)
			loki.vm_release(vm, fv)
		}
		loki.vm_release(vm, rv)
		if sq.step(stmt) != SQLITE_DONE {
			msg := sq_err_str(db.handle)
			if in_tx do sq.exec(db.handle, "ROLLBACK", nil, nil, nil)
			return loki.vm_fail(vm, .Failed, "insert_many into '%s': %s", name, msg)
		}
		sq.reset(stmt)
		sq.clear_bindings(stmt)
	}
	if in_tx do sq.exec(db.handle, "COMMIT", nil, nil, nil)
	return {}
}

@(private)
table_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db_id, name, _ := table_info(a[0])
	db, ok := get_db_locked(vm, db_id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")

	sql := fmt.tprintf("SELECT COUNT(*) FROM %s", quote_ident(name))
	csql := strings.clone_to_cstring(sql, context.temp_allocator)
	stmt: rawptr
	if sq.prepare_v2(db.handle, csql, c.int(len(sql)), &stmt, nil) != SQLITE_OK {
		return loki.vm_fail(vm, .Failed, "count '%s': %s", name, sq_err_str(db.handle))
	}
	defer sq.finalize(stmt)
	if sq.step(stmt) == SQLITE_ROW {
		return loki.int_value(sq.column_int64(stmt, 0))
	}
	return loki.int_value(0)
}

@(private)
table_drop :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)
	db_id, name, _ := table_info(a[0])
	db, ok := get_db_locked(vm, db_id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")
	sql := fmt.tprintf("DROP TABLE IF EXISTS %s", quote_ident(name))
	csql := strings.clone_to_cstring(sql, context.temp_allocator)
	if sq.exec(db.handle, csql, nil, nil, nil) != SQLITE_OK {
		return loki.vm_fail(vm, .Failed, "drop '%s': %s", name, sq_err_str(db.handle))
	}
	return {}
}

// ---------------------------------------------------------------------------
// Parameterized SQL compiler & executor for `from <table> |> ...`
// ---------------------------------------------------------------------------

@(private)
SQL_Build :: struct {
	binds:       [dynamic]loki.Value,
	derived_sql: map[string]string, // derived column name -> SQL expr
	group_sql:   map[int]string,    // post-group col_idx -> SQL expr
	grouped:     bool,
	params:      []loki.Value,
	err:         string,
}

@(private)
glob_to_sql_like :: proc(pattern: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for ch in pattern {
		switch ch {
		case '*': strings.write_byte(&b, '%')
		case '?': strings.write_byte(&b, '_')
		case '%', '_', '\\':
			strings.write_byte(&b, '\\')
			strings.write_rune(&b, ch)
		case:
			strings.write_rune(&b, ch)
		}
	}
	return strings.to_string(b)
}

@(private)
emit_sql_expr :: proc(sb: ^SQL_Build, b: ^strings.Builder, e: ^loki.QExpr) {
	if e == nil || sb.err != "" do return
	switch e.kind {
	case .Col:
		if e.table_idx >= 0 {
			fmt.sbprintf(b, "t%d.%s", e.table_idx, quote_ident(e.name))
		} else if sb.grouped {
			if s, ok := sb.group_sql[e.col_idx]; ok {
				strings.write_string(b, s)
			} else {
				strings.write_string(b, quote_ident(e.name))
			}
		} else if s, ok := sb.derived_sql[e.name]; ok {
			strings.write_string(b, s)
		} else {
			strings.write_string(b, quote_ident(e.name))
		}

	case .Param:
		strings.write_byte(b, '?')
		append(&sb.binds, sb.params[e.param_idx])

	case .Int_Lit:
		fmt.sbprintf(b, "%d", e.ival)

	case .Float_Lit:
		fmt.sbprintf(b, "%.17g", e.fval)

	case .Bool_Lit:
		strings.write_string(b, "1" if e.bval else "0")

	case .Str_Lit:
		strings.write_byte(b, '?')
		append(&sb.binds, loki.Value{kind = .Str}) // handled below via literal quoting
		pop(&sb.binds)
		strings.pop_byte(b)
		strings.write_byte(b, '\'')
		for ch in e.sval {
			if ch == '\'' do strings.write_string(b, "''")
			else do strings.write_rune(b, ch)
		}
		strings.write_byte(b, '\'')

	case .Null_Lit:
		strings.write_string(b, "NULL")

	case .Unary:
		strings.write_byte(b, '(')
		#partial switch e.op {
		case .Minus: strings.write_byte(b, '-')
		case .Bang:  strings.write_string(b, "NOT ")
		case .Tilde: strings.write_byte(b, '~')
		}
		emit_sql_expr(sb, b, e.a)
		strings.write_byte(b, ')')

	case .Like:
		like_pat := glob_to_sql_like(e.sval)
		strings.write_byte(b, '(')
		if e.bval {
			strings.write_string(b, "LOWER(")
			emit_sql_expr(sb, b, e.a)
			strings.write_string(b, ") LIKE LOWER('")
		} else {
			emit_sql_expr(sb, b, e.a)
			strings.write_string(b, " LIKE '")
		}
		for ch in like_pat {
			if ch == '\'' do strings.write_string(b, "''")
			else do strings.write_rune(b, ch)
		}
		if e.bval do strings.write_string(b, "') ESCAPE '\\')")
		else do strings.write_string(b, "' ESCAPE '\\')")

	case .Binary:
		// Handle `x == null` / `x != null` cleanly as IS NULL / IS NOT NULL
		if (e.op == .EqEq || e.op == .NotEq) && (e.b.kind == .Null_Lit || (e.b.kind == .Param && sb.params[e.b.param_idx].kind == .Nil)) {
			strings.write_byte(b, '(')
			emit_sql_expr(sb, b, e.a)
			strings.write_string(b, " IS NULL)" if e.op == .EqEq else " IS NOT NULL)")
			return
		}
		strings.write_byte(b, '(')
		emit_sql_expr(sb, b, e.a)
		#partial switch e.op {
		case .Plus:    strings.write_string(b, " || " if e.type.kind == .String else " + ")
		case .Minus:   strings.write_string(b, " - ")
		case .Star:    strings.write_string(b, " * ")
		case .Slash:   strings.write_string(b, " / ")
		case .Percent: strings.write_string(b, " % ")
		case .EqEq:    strings.write_string(b, " = ")
		case .NotEq:   strings.write_string(b, " != ")
		case .Lt:      strings.write_string(b, " < ")
		case .LtEq:    strings.write_string(b, " <= ")
		case .Gt:      strings.write_string(b, " > ")
		case .GtEq:    strings.write_string(b, " >= ")
		case .AndAnd:  strings.write_string(b, " AND ")
		case .OrOr:    strings.write_string(b, " OR ")
		case .Amp:     strings.write_string(b, " & ")
		case .Pipe:    strings.write_string(b, " | ")
		case .Shl:     strings.write_string(b, " << ")
		case .Shr:     strings.write_string(b, " >> ")
		case:
			sb.err = fmt.tprintf("unsupported SQL operator '%v'", e.op)
			return
		}
		emit_sql_expr(sb, b, e.b)
		strings.write_byte(b, ')')

	case .Bucket:
		strings.write_string(b, "(CAST(((")
		emit_sql_expr(sb, b, e.a)
		strings.write_string(b, ") / (")
		emit_sql_expr(sb, b, e.b)
		strings.write_string(b, ")) AS INTEGER) * (")
		emit_sql_expr(sb, b, e.b)
		strings.write_string(b, "))")

	case .Agg:
		switch e.agg {
		case .Count: strings.write_string(b, "COUNT(*)")
		case .Sum:
			strings.write_string(b, "COALESCE(SUM(")
			emit_sql_expr(sb, b, e.a)
			strings.write_string(b, "), 0)")
		case .Avg:
			strings.write_string(b, "COALESCE(AVG(")
			emit_sql_expr(sb, b, e.a)
			strings.write_string(b, "), 0.0)")
		case .Min:
			strings.write_string(b, "MIN(")
			emit_sql_expr(sb, b, e.a)
			strings.write_byte(b, ')')
		case .Max:
			strings.write_string(b, "MAX(")
			emit_sql_expr(sb, b, e.a)
			strings.write_byte(b, ')')
		}

	case .Call:
		switch e.name {
		case "lower":
			strings.write_string(b, "LOWER(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_byte(b, ')')
		case "upper":
			strings.write_string(b, "UPPER(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_byte(b, ')')
		case "len":
			strings.write_string(b, "LENGTH(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_byte(b, ')')
		case "abs", "iabs":
			strings.write_string(b, "ABS(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_byte(b, ')')
		case "round":
			strings.write_string(b, "ROUND(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_byte(b, ')')
		case "floor":
			strings.write_string(b, "CAST(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_string(b, " AS INTEGER)")
		case "min", "imin":
			strings.write_string(b, "MIN(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_string(b, ", ")
			emit_sql_expr(sb, b, e.args[1])
			strings.write_byte(b, ')')
		case "max", "imax":
			strings.write_string(b, "MAX(")
			emit_sql_expr(sb, b, e.args[0])
			strings.write_string(b, ", ")
			emit_sql_expr(sb, b, e.args[1])
			strings.write_byte(b, ')')
		case:
			sb.err = fmt.tprintf("unsupported SQL scalar function '%s'", e.name)
		}

	case .Struct_Lit:
		sb.err = "nested struct literals are not supported in SQL expressions"
	}
}

@(private)
sql_expr_to_string :: proc(sb: ^SQL_Build, e: ^loki.QExpr) -> string {
	b := strings.builder_make(context.temp_allocator)
	emit_sql_expr(sb, &b, e)
	return strings.to_string(b)
}

@(private)
read_sql_val :: proc(vm: ^loki.VM, stmt: rawptr, col: c.int, t: ^loki.Type) -> loki.Value {
	if sq.column_type(stmt, col) == SQLITE_NULL {
		#partial switch t.kind {
		case .Int, .Enum, .Rune: return loki.int_value(0)
		case .Float:             return loki.float_value(0)
		case .Bool:              return loki.bool_value(false)
		case .String:            return loki.vm_string(vm, "")
		case .Binary:            return loki.vm_binary(vm, nil)
		case:                    return {}
		}
	}
	#partial switch t.kind {
	case .Int:
		return loki.narrow_value(loki.int_value(sq.column_int64(stmt, col)), t.scalar)
	case .Enum, .Rune:
		return loki.int_value(sq.column_int64(stmt, col))
	case .Float:
		return loki.narrow_value(loki.float_value(sq.column_double(stmt, col)), t.scalar)
	case .Bool:
		return loki.bool_value(sq.column_int64(stmt, col) != 0)
	case .String:
		n := int(sq.column_bytes(stmt, col))
		p := sq.column_text(stmt, col)
		if p == nil || n <= 0 do return loki.vm_string(vm, "")
		return loki.vm_string(vm, string(p[:n]))
	case .Binary:
		n := int(sq.column_bytes(stmt, col))
		p := sq.column_blob(stmt, col)
		if p == nil || n <= 0 do return loki.vm_binary(vm, nil)
		return loki.vm_binary(vm, ([^]u8)(p)[:n])
	}
	return {}
}

@(private)
run_sqlite_query :: proc(vm: ^loki.VM, plan: ^loki.Query_Plan, sources, params: []loki.Value) -> loki.Value {
	sync.mutex_lock(&sq_mu)
	defer sync.mutex_unlock(&sq_mu)

	db_id, t0_name, _ := table_info(sources[0])
	db, ok := get_db_locked(vm, db_id)
	if !ok do return loki.vm_fail(vm, .Closed, "database is closed")

	sb := SQL_Build{
		binds       = make([dynamic]loki.Value, context.temp_allocator),
		derived_sql = make(map[string]string, 8, context.temp_allocator),
		group_sql   = make(map[int]string, 8, context.temp_allocator),
		params      = params,
	}

	Join_SQL :: struct {
		left: bool,
		tname: string,
		tidx: int,
		on_sql: string,
	}
	joins := make([dynamic]Join_SQL, context.temp_allocator)
	where_clauses := make([dynamic]string, context.temp_allocator)
	having_clauses := make([dynamic]string, context.temp_allocator)
	group_by := make([dynamic]string, context.temp_allocator)
	order_by := make([dynamic]string, context.temp_allocator)
	is_distinct := false
	has_limit := false
	limit_val: i64 = -1
	has_offset := false
	offset_val: i64 = 0
	select_expr: ^loki.QExpr
	set_ops := make([dynamic]loki.Query_Stage, context.temp_allocator)

	// Walk stages in order to collect SQL clauses (binding parameters in exact
	// SQL text order at assembly time).
	where_nodes := make([dynamic]^loki.QExpr, context.temp_allocator)
	having_nodes := make([dynamic]^loki.QExpr, context.temp_allocator)
	join_stages := make([dynamic]loki.Query_Stage, context.temp_allocator)
	group_stage: ^loki.Query_Stage
	order_terms := make([dynamic]loki.Query_Order_Term, context.temp_allocator)

	// First pass: capture derives, group mappings, joins, filters, orders, limits.
	join_counter := 0
	for &st in plan.stages {
		switch st.kind {
		case .Where:
			if sb.grouped do append(&having_nodes, st.expr)
			else do append(&where_nodes, st.expr)
		case .Join:
			join_counter += 1
			append(&join_stages, st)
		case .Derive:
			for d in st.derived {
				// Record derived SQL expression template using a scratch builder
				// (re-evaluated with real binds where used).
				sb_tmp := sb
				sb_tmp.binds = make([dynamic]loki.Value, context.temp_allocator)
				s := sql_expr_to_string(&sb_tmp, d.expr)
				if sb_tmp.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb_tmp.err)
				if len(sb_tmp.binds) > 0 {
					return loki.vm_fail(vm, .Invalid, "derived SQL columns referencing outer variables are not yet supported in SQLite queries")
				}
				sb.derived_sql[d.name] = s
			}
		case .Group:
			group_stage = &st
			sb.grouped = true
			for gk, ki in st.group_keys {
				sb_tmp := sb
				sb_tmp.grouped = false
				sb_tmp.binds = make([dynamic]loki.Value, context.temp_allocator)
				s := sql_expr_to_string(&sb_tmp, gk.expr)
				if sb_tmp.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb_tmp.err)
				sb.group_sql[ki] = s
			}
			for ag, ai in st.aggs {
				ae := loki.QExpr{kind = .Agg, agg = ag.op, a = ag.expr, type = ag.type}
				sb_tmp := sb
				sb_tmp.grouped = false
				sb_tmp.binds = make([dynamic]loki.Value, context.temp_allocator)
				s := sql_expr_to_string(&sb_tmp, &ae)
				if sb_tmp.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb_tmp.err)
				sb.group_sql[len(st.group_keys) + ai] = s
			}
		case .Distinct:
			is_distinct = true
		case .Order:
			clear(&order_terms)
			for ot in st.orders do append(&order_terms, ot)
		case .Skip:
			has_offset = true
			offset_val = loki.as_int(params[st.param_idx])
			if offset_val < 0 do offset_val = 0
		case .Take:
			has_limit = true
			limit_val = loki.as_int(params[st.param_idx])
			if limit_val < 0 do limit_val = 0
		case .Select:
			select_expr = st.expr
		case .Set_Op:
			append(&set_ops, st)
		case .To_Batch:
		}
	}

	// Assemble SQL in exact SQLite clause order so `?` binds match 1:1!
	sql := strings.builder_make(context.temp_allocator)
	strings.write_string(&sql, "SELECT DISTINCT " if is_distinct else "SELECT ")

	if select_expr == nil {
		// Whole primary table row
		for f, i in plan.source_type.fields {
			if i > 0 do strings.write_string(&sql, ", ")
			fmt.sbprintf(&sql, "t0.%s", quote_ident(f.name))
		}
	} else if select_expr.kind == .Struct_Lit {
		for ae, i in select_expr.args {
			if i > 0 do strings.write_string(&sql, ", ")
			emit_sql_expr(&sb, &sql, ae)
		}
	} else if select_expr.kind == .Col && select_expr.col_idx == -1 && select_expr.type.kind == .Struct {
		for f, i in select_expr.type.fields {
			if i > 0 do strings.write_string(&sql, ", ")
			fmt.sbprintf(&sql, "t%d.%s", select_expr.table_idx, quote_ident(f.name))
		}
	} else {
		emit_sql_expr(&sb, &sql, select_expr)
	}
	if sb.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb.err)

	fmt.sbprintf(&sql, " FROM %s AS t0", quote_ident(t0_name))

	// JOIN clauses
	for jst, ji in join_stages {
		jdb_id, jname, _ := table_info(sources[jst.source_idx])
		if jdb_id != db_id {
			return loki.vm_fail(vm, .Invalid, "SQLite join requires both tables to belong to the same database")
		}
		strings.write_string(&sql, " LEFT JOIN " if jst.left_join else " INNER JOIN ")
		fmt.sbprintf(&sql, "%s AS t%d ON ", quote_ident(jname), ji + 1)
		prev_g := sb.grouped
		sb.grouped = false
		emit_sql_expr(&sb, &sql, jst.expr)
		sb.grouped = prev_g
		if sb.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb.err)
	}

	// WHERE clauses (pre-group)
	if len(where_nodes) > 0 {
		strings.write_string(&sql, " WHERE ")
		prev_g := sb.grouped
		sb.grouped = false
		for wn, i in where_nodes {
			if i > 0 do strings.write_string(&sql, " AND ")
			emit_sql_expr(&sb, &sql, wn)
		}
		sb.grouped = prev_g
		if sb.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb.err)
	}

	// GROUP BY
	if group_stage != nil && len(group_stage.group_keys) > 0 {
		strings.write_string(&sql, " GROUP BY ")
		for _, ki in group_stage.group_keys {
			if ki > 0 do strings.write_string(&sql, ", ")
			strings.write_string(&sql, sb.group_sql[ki])
		}
	}

	// HAVING clauses (post-group where)
	if len(having_nodes) > 0 {
		strings.write_string(&sql, " HAVING ")
		for hn, i in having_nodes {
			if i > 0 do strings.write_string(&sql, " AND ")
			emit_sql_expr(&sb, &sql, hn)
		}
		if sb.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb.err)
	}

	// ORDER BY
	if len(order_terms) > 0 {
		strings.write_string(&sql, " ORDER BY ")
		for ot, i in order_terms {
			if i > 0 do strings.write_string(&sql, ", ")
			emit_sql_expr(&sb, &sql, ot.expr)
			strings.write_string(&sql, " DESC" if ot.desc else " ASC")
		}
		if sb.err != "" do return loki.vm_fail(vm, .Invalid, "%s", sb.err)
	}

	// LIMIT / OFFSET
	if has_limit || has_offset {
		fmt.sbprintf(&sql, " LIMIT %d", limit_val if has_limit else -1)
		if has_offset do fmt.sbprintf(&sql, " OFFSET %d", offset_val)
	}

	_ = joins
	_ = where_clauses
	_ = having_clauses
	_ = group_by
	_ = order_by

	sql_str := strings.to_string(sql)
	csql := strings.clone_to_cstring(sql_str, context.temp_allocator)
	stmt: rawptr
	if sq.prepare_v2(db.handle, csql, c.int(len(sql_str)), &stmt, nil) != SQLITE_OK {
		return loki.vm_fail(vm, .Failed, "sqlite query: %s (SQL: %s)", sq_err_str(db.handle), sql_str)
	}
	defer sq.finalize(stmt)

	for bv, i in sb.binds {
		bind_loki_value(stmt, c.int(i + 1), bv)
	}

	items := make([dynamic]loki.Value, context.temp_allocator)
	out_t := plan.out_elem
	is_struct := out_t.kind == .Struct

	for {
		rc := sq.step(stmt)
		if rc == SQLITE_DONE do break
		if rc != SQLITE_ROW {
			for it in items do loki.vm_release(vm, it)
			return loki.vm_fail(vm, .Failed, "sqlite query step: %s", sq_err_str(db.handle))
		}
		if is_struct {
			fvals := make([]loki.Value, len(out_t.fields), context.temp_allocator)
			for f, fi in out_t.fields {
				fvals[fi] = read_sql_val(vm, stmt, c.int(fi), f.type)
			}
			append(&items, loki.vm_make_struct_values(vm, out_t, fvals))
		} else {
			append(&items, read_sql_val(vm, stmt, 0, out_t))
		}
	}

	// Apply any trailing set operations (union / union all / intersect / except)
	if len(set_ops) > 0 {
		for sop in set_ops {
			rhs_src := sources[sop.source_idx]
			nr := loki.slice_len(rhs_src)
			rhs_vals := make([]loki.Value, nr, context.temp_allocator)
			for ri in 0 ..< nr do rhs_vals[ri] = loki.slice_get(rhs_src, ri)
			apply_set_op_values(vm, &items, rhs_vals, sop.set_op)
			for rv in rhs_vals do loki.vm_release(vm, rv)
		}
	}

	return loki.vm_new_slice_type(vm, out_t, items[:])
}

// Shared set-op helper for backend result slices.
@(private)
apply_set_op_values :: proc(vm: ^loki.VM, items: ^[dynamic]loki.Value, rhs: []loki.Value, op: loki.Query_Set_Kind) {
	switch op {
	case .Union_All:
		for v in rhs {
			loki.vm_retain(vm, v)
			append(items, v)
		}
	case .Union:
		next := make([dynamic]loki.Value, context.temp_allocator)
		hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		add_u :: proc(vm: ^loki.VM, next: ^[dynamic]loki.Value, hm: ^map[u64][dynamic]int, v: loki.Value, retain_v: bool) {
			h := loki.q_hash_value(v)
			if cands, ok := hm^[h]; ok {
				for ci in cands {
					if loki.q_equal_value(next^[ci], v) {
						if !retain_v do loki.vm_release(vm, v)
						return
					}
				}
			}
			idx := len(next^)
			if retain_v do loki.vm_retain(vm, v)
			append(next, v)
			lst := hm^[h]
			append(&lst, idx)
			hm^[h] = lst
		}
		for v in items^ do add_u(vm, &next, &hm, v, false)
		for v in rhs do add_u(vm, &next, &hm, v, true)
		items^ = next
	case .Intersect, .Except:
		rhs_hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		for v, i in rhs {
			h := loki.q_hash_value(v)
			lst := rhs_hm[h]
			append(&lst, i)
			rhs_hm[h] = lst
		}
		next := make([dynamic]loki.Value, context.temp_allocator)
		seen_hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		for v in items^ {
			h := loki.q_hash_value(v)
			in_rhs := false
			if cands, ok := rhs_hm[h]; ok {
				for ci in cands {
					if loki.q_equal_value(rhs[ci], v) { in_rhs = true; break }
				}
			}
			keep := in_rhs if op == .Intersect else !in_rhs
			if !keep { loki.vm_release(vm, v); continue }
			dup := false
			if cands, ok := seen_hm[h]; ok {
				for ci in cands {
					if loki.q_equal_value(next[ci], v) { dup = true; break }
				}
			}
			if dup { loki.vm_release(vm, v); continue }
			idx := len(next)
			append(&next, v)
			lst := seen_hm[h]
			append(&lst, idx)
			seen_hm[h] = lst
		}
		items^ = next
	}
}
