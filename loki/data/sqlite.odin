package loki_data

import "base:runtime"
import "core:c"
import "core:dynlib"
import "core:fmt"
import "core:math"
import "core:os"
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

@(private) SQLITE_OPEN_READONLY  :: c.int(0x00000001)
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
	create_function_v2: proc "c" (db: rawptr, name: cstring, args, flags: c.int, user: rawptr,
		func, step: proc "c" (ctx: rawptr, n: c.int, args: [^]rawptr), final: proc "c" (ctx: rawptr), destroy: rawptr) -> c.int,
	aggregate_context: proc "c" (ctx: rawptr, size: c.int) -> rawptr,
	user_data:         proc "c" (ctx: rawptr) -> rawptr,
	value_type:        proc "c" (v: rawptr) -> c.int,
	value_double:      proc "c" (v: rawptr) -> f64,
	value_int64:       proc "c" (v: rawptr) -> i64,
	value_text:        proc "c" (v: rawptr) -> [^]u8,
	value_bytes:       proc "c" (v: rawptr) -> c.int,
	result_double:     proc "c" (ctx: rawptr, v: f64),
	result_int64:      proc "c" (ctx: rawptr, v: i64),
	get_autocommit:    proc "c" (db: rawptr) -> c.int,
	bind_count:        proc "c" (stmt: rawptr) -> c.int,
	// Only for VMs that are limited (sqlite_guard.odin), may be nil
	vfs_find:          proc "c" (name: cstring) -> ^Sq_Vfs,
	vfs_register:      proc "c" (vfs: ^Sq_Vfs, default: c.int) -> c.int,
	vfs_unregister:    proc "c" (vfs: ^Sq_Vfs) -> c.int,
	// Only for a database in packed assets, may be nil
	malloc64:          proc "c" (n: u64) -> rawptr,
	deserialize:       proc "c" (db: rawptr, schema: cstring, data: [^]u8, size, room: i64, flags: c.uint) -> c.int,
	set_authorizer:    proc "c" (db: rawptr, cb: proc "c" (user: rawptr, action: c.int, a, b, db, trigger: cstring) -> c.int, user: rawptr) -> c.int,
}

@(private) sq: SQLite_API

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

	load(lib, "sqlite3_create_function_v2", &sq.create_function_v2, &ok_all)
	load(lib, "sqlite3_aggregate_context", &sq.aggregate_context, &ok_all)
	load(lib, "sqlite3_user_data", &sq.user_data, &ok_all)
	load(lib, "sqlite3_value_type", &sq.value_type, &ok_all)
	load(lib, "sqlite3_value_double", &sq.value_double, &ok_all)
	load(lib, "sqlite3_value_int64", &sq.value_int64, &ok_all)
	load(lib, "sqlite3_value_text", &sq.value_text, &ok_all)
	load(lib, "sqlite3_value_bytes", &sq.value_bytes, &ok_all)
	load(lib, "sqlite3_result_double", &sq.result_double, &ok_all)
	load(lib, "sqlite3_result_int64", &sq.result_int64, &ok_all)
	load(lib, "sqlite3_get_autocommit", &sq.get_autocommit, &ok_all)
	load(lib, "sqlite3_bind_parameter_count", &sq.bind_count, &ok_all)

	if !ok_all {
		dynlib.unload_library(lib)
		return false
	}
	found_all := true
	load(lib, "sqlite3_vfs_find", &sq.vfs_find, &found_all)
	load(lib, "sqlite3_malloc64", &sq.malloc64, &found_all)
	load(lib, "sqlite3_deserialize", &sq.deserialize, &found_all)
	load(lib, "sqlite3_vfs_register", &sq.vfs_register, &found_all)
	load(lib, "sqlite3_vfs_unregister", &sq.vfs_unregister, &found_all)
	load(lib, "sqlite3_set_authorizer", &sq.set_authorizer, &found_all)
	sq.lib = lib
	sq.loaded = true
	return true
}

@(private)
sq_err_str :: proc(db: rawptr) -> string {
	if db == nil || !sq.loaded do return "sqlite3 error"
	msg := sq.errmsg(db)
	if msg == nil do return "sqlite3 error"
	return string(msg)
}

// --- the engine ---------------------------------------------------------------

@(private)
SQLite :: struct {
	handle: rawptr,
	vfs:    ^Guarded_Vfs, // only if the VM is limited
}

@(private)
sqlite_engine := Engine{
	name     = "sqlite",
	dialect  = {
		param       = '?',
		int_type    = "INTEGER", float_type = "REAL", bool_type = "INTEGER", string_type = "TEXT", bytes_type = "BLOB",
		yes         = "1", no = "0",
		no_limit    = "-1",
		floor       = "loki_floor({a})",
		ceil        = "-loki_floor(-({a}))",
		round       = "ROUND({a})",
		mod         = "loki_mod({a}, {b})",
		bucket      = "(loki_floor(({a}) * 1.0 / ({b})) * ({b}))",
		int_bucket  = "({a} - (({a}) % ({b}) + ({b})) % ({b}))",
		length      = "LENGTH(CAST({a} AS BLOB))",
		least       = "MIN({a}, {b})", greatest = "MAX({a}, {b})",
		stddev      = "loki_stddev({a})", variance = "loki_variance({a})",
		median      = "loki_quantile({a}, 0.5)", quantile = "loki_quantile({a}, {b})",
		corr        = "loki_corr({a}, {b})",
		like        = proc(text, pattern: string, ci: bool) -> string {
			return fmt.tprintf("loki_like(%s, %s, %d)", text, sql_string(pattern), 1 if ci else 0)
		},
	},
	connect  = sqlite_connect,
	close    = proc(conn: rawptr) {
		db := (^SQLite)(conn)
		sq.close_v2(db.handle)
		vfs_destroy(db.vfs)
		free(db, runtime.heap_allocator())
	},
	exec     = proc(conn: rawptr, sql: string) -> (err: string) {
		db := (^SQLite)(conn)
		msg: cstring
		if sq.exec(db.handle, strings.clone_to_cstring(sql, context.temp_allocator), nil, nil, &msg) == SQLITE_OK do return ""
		err = strings.clone(string(msg) if msg != nil else sq_err_str(db.handle), context.temp_allocator)
		if msg != nil do sq.free(rawptr(msg))
		return
	},
	prepare  = proc(conn: rawptr, sql: string, params: Maybe([]Sql_Value)) -> (stmt: rawptr, err: string) {
		db := (^SQLite)(conn)
		if sq.prepare_v2(db.handle, strings.clone_to_cstring(sql, context.temp_allocator), c.int(len(sql)), &stmt, nil) != SQLITE_OK {
			return nil, strings.clone(sq_err_str(db.handle), context.temp_allocator)
		}
		if stmt == nil do return nil, "there is no statement in it"
		for p, i in params.? or_else nil do sqlite_bind(stmt, i + 1, p)
		return
	},
	bind     = sqlite_bind,
	step     = proc(conn, stmt: rawptr) -> (row: bool, err: string) {
		switch sq.step(stmt) {
		case SQLITE_ROW:  return true, ""
		case SQLITE_DONE: return false, ""
		}
		return false, strings.clone(sq_err_str((^SQLite)(conn).handle), context.temp_allocator)
	},
	reset    = proc(stmt: rawptr) {
		sq.reset(stmt)
		sq.clear_bindings(stmt)
	},
	finalize = proc(conn, stmt: rawptr) { sq.finalize(stmt) },
	column_count = proc(stmt: rawptr) -> int { return int(sq.column_count(stmt)) },
	column_name  = proc(stmt: rawptr, i: int) -> string { return string(sq.column_name(stmt, c.int(i))) },
	column   = sqlite_column,
	in_transaction = proc(conn: rawptr) -> bool { return sq.get_autocommit((^SQLite)(conn).handle) == 0 },
	changes        = proc(conn: rawptr) -> i64 { return i64(sq.changes((^SQLite)(conn).handle)) },
	last_insert_id = proc(conn: rawptr) -> i64 { return sq.last_insert_rowid((^SQLite)(conn).handle) },
}

@(private)
sqlite_available :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	sync.mutex_lock(&db_mu)
	defer sync.mutex_unlock(&db_mu)
	return loki.bool_value(ensure_sqlite())
}

@(private)
sqlite_shutdown :: proc() {
	if sq.loaded && sq.lib != nil do dynlib.unload_library(sq.lib)
	sq = {}
}

@(private)
sqlite_connect :: proc(vm: ^loki.VM, path: string) -> (conn: rawptr, fail: loki.Value) {
	sync.mutex_lock(&db_mu)
	defer sync.mutex_unlock(&db_mu)
	if !ensure_sqlite() {
		return nil, loki.vm_fail(vm, .NotFound, "sqlite3 library not found (place sqlite3.dll next to the program)")
	}
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	vfs: ^Guarded_Vfs
	packed: []u8 // a database in packed assets, which SQLite gets from memory
	defer delete(packed)
	flags := SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
	mount, _, mounted := loki.mount_of(path)
	if mounted {
		real, ok := loki.vm_path(vm, path, .Fs_Open if mount == .Assets else .Fs_Mutate)
		if !ok do return nil, loki.vm_path_denied(vm, path)
		cpath = strings.clone_to_cstring(real, context.temp_allocator)
		if loki.vm_is_packed(vm, real) {
			if sq.deserialize == nil || sq.malloc64 == nil do return nil, loki.vm_fail(vm, .Failed, "sqlite open '%s': this SQLite library can't read packed databases", path)
			err: os.Error
			packed, err = loki.vm_file_read(vm, real)
			if err == .Not_Exist do return nil, loki.vm_fail(vm, .NotFound, "sqlite open '%s': doesn't exist", path)
			if err != nil || len(packed) < 100 do return nil, loki.vm_fail(vm, .Invalid, "sqlite open '%s': not a database", path)
			cpath = ":memory:"
		} else if mount == .Assets do flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
	}
	if vm.root != "" || vm.bastion != nil {
		if mounted {
			if packed == nil do cpath = strings.clone_to_cstring(loki.vm_shown_like(vm, loki.vm_path(vm, path, .Fs_Stat) or_else "", path), context.temp_allocator)
		} else if path != ":memory:" {
			real, ok := loki.vm_path(vm, path, .Fs_Open)
			if !ok do return nil, loki.vm_path_denied(vm, path)
			cpath = strings.clone_to_cstring(loki.vm_shown_path(vm, real), context.temp_allocator)
		}
		vfs = vfs_make(vm)
		if vfs == nil do return nil, loki.vm_fail(vm, .Denied, "sqlite open '%s': this SQLite library can't be guarded", path)
	}
	handle: rawptr
	if sq.open_v2(cpath, &handle, flags, vfs.name if vfs != nil else nil) != SQLITE_OK {
		fail = loki.vm_fail(vm, .Failed, "sqlite open '%s': %s", path, sq_err_str(handle))
		if handle != nil do sq.close_v2(handle)
		vfs_destroy(vfs)
		return nil, fail
	}
	if packed != nil && !sqlite_load(handle, packed) {
		fail = loki.vm_fail(vm, .Failed, "sqlite open '%s': %s", path, sq_err_str(handle))
		sq.close_v2(handle)
		vfs_destroy(vfs)
		return nil, fail
	}
	sq.busy_timeout(handle, 5000)
	if vfs != nil do sq.set_authorizer(handle, guarded_authorizer, nil)
	sqlite_functions(handle)
	db := new(SQLite, runtime.heap_allocator())
	db^ = {handle, vfs}
	return db, {}
}

// Makes `data` the database of a connection, to read only.
@(private)
sqlite_load :: proc(handle: rawptr, data: []u8) -> bool {
	FREEONCLOSE, READONLY :: 1, 4
	own := ([^]u8)(sq.malloc64(u64(len(data))))
	if own == nil do return false
	copy(own[:len(data)], data)
	// One that was in WAL mode wants to have its second file. Without one, 1 says the same
	for &b in own[18:20] do if b == 2 do b = 1
	return sq.deserialize(handle, "main", own, i64(len(data)), i64(len(data)), FREEONCLOSE | READONLY) == SQLITE_OK // frees it, also when it fails
}

@(private)
sqlite_bind :: proc(stmt: rawptr, index: int, v: Sql_Value) -> bool {
	i := c.int(index)
	switch x in v {
	case nil:    return sq.bind_null(stmt, i) == SQLITE_OK
	case i64:    return sq.bind_int64(stmt, i, x) == SQLITE_OK
	case f64:    return sq.bind_double(stmt, i, x) == SQLITE_OK
	case bool:   return sq.bind_int64(stmt, i, 1 if x else 0) == SQLITE_OK
	case string:
		p: rawptr = raw_data(x) if len(x) > 0 else &empty_byte
		return sq.bind_text(stmt, i, p, c.int(len(x)), sqlite_transient()) == SQLITE_OK
	case []u8:
		p: rawptr = raw_data(x) if len(x) > 0 else &empty_byte
		return sq.bind_blob(stmt, i, p, c.int(len(x)), sqlite_transient()) == SQLITE_OK
	}
	return false
}

@(private)
sqlite_column :: proc(stmt: rawptr, index: int, want: Sql_Kind) -> Sql_Value {
	i := c.int(index)
	if sq.column_type(stmt, i) == SQLITE_NULL do return nil
	switch want {
	case .Int:   return sq.column_int64(stmt, i)
	case .Float: return sq.column_double(stmt, i)
	case .Bool:  return sq.column_int64(stmt, i) != 0
	case .String:
		p := sq.column_text(stmt, i) // before column_bytes: it may convert
		n := int(sq.column_bytes(stmt, i))
		return string(p[:n]) if p != nil else ""
	case .Bytes:
		p := ([^]u8)(sq.column_blob(stmt, i))
		n := int(sq.column_bytes(stmt, i))
		return p[:n] if p != nil else []u8{}
	}
	return nil
}

// --- what SQLite's SQL lacks ----------------------------------------------------

// Its own LIKE ignores case, its CAST rounds to zero, and it has no statistics.
// These give the same results as queries on slices.
@(private)
sqlite_functions :: proc(db: rawptr) {
	UTF8_DETERMINISTIC :: c.int(1 | 0x800)
	number :: proc "c" (v: rawptr) -> (f64, bool) {
		return sq.value_double(v), sq.value_type(v) != SQLITE_NULL
	}
	sq.create_function_v2(db, "loki_floor", 1, UTF8_DETERMINISTIC, nil, proc "c" (ctx: rawptr, n: c.int, args: [^]rawptr) {
		SQLITE_INTEGER :: 1
		if sq.value_type(args[0]) == SQLITE_INTEGER {
			sq.result_int64(ctx, sq.value_int64(args[0]))
		} else if x, ok := number(args[0]); ok {
			sq.result_double(ctx, math.floor(x))
		}
	}, nil, nil, nil)
	sq.create_function_v2(db, "loki_mod", 2, UTF8_DETERMINISTIC, nil, proc "c" (ctx: rawptr, n: c.int, args: [^]rawptr) {
		x, x_ok := number(args[0])
		y, y_ok := number(args[1])
		if x_ok && y_ok do sq.result_double(ctx, math.mod(x, y))
	}, nil, nil, nil)
	sq.create_function_v2(db, "loki_like", 3, UTF8_DETERMINISTIC, nil, proc "c" (ctx: rawptr, n: c.int, args: [^]rawptr) {
		if sq.value_type(args[0]) == SQLITE_NULL do return
		context = runtime.default_context()
		text :: proc(v: rawptr) -> string {
			p := sq.value_text(v)
			return string(p[:sq.value_bytes(v)]) if p != nil else ""
		}
		sq.result_int64(ctx, 1 if loki.glob_match(text(args[1]), text(args[0]), nil, sq.value_int64(args[2]) != 0) else 0)
	}, nil, nil, nil)

	Aggregate :: struct { name: cstring, args: c.int, op: loki.Query_Agg_Op }
	@(static) aggregates := [?]Aggregate{{"loki_stddev", 1, .Stddev}, {"loki_variance", 1, .Variance}, {"loki_quantile", 2, .Quantile}, {"loki_corr", 2, .Corr}}
	for &a in aggregates {
		sq.create_function_v2(db, a.name, a.args, UTF8_DETERMINISTIC, &a.op, nil, proc "c" (ctx: rawptr, n: c.int, args: [^]rawptr) {
			acc := (^loki.Stat_Acc)(sq.aggregate_context(ctx, size_of(loki.Stat_Acc)))
			if acc == nil do return
			x, ok := number(args[0])
			y: f64
			if n > 1 {
				oky: bool
				y, oky = number(args[1])
				ok = ok && oky
			}
			if !ok do return
			context = runtime.default_context()
			loki.stat_add(acc, (^loki.Query_Agg_Op)(sq.user_data(ctx))^, x, y)
		}, proc "c" (ctx: rawptr) {
			acc := (^loki.Stat_Acc)(sq.aggregate_context(ctx, size_of(loki.Stat_Acc)))
			if acc == nil {
				sq.result_double(ctx, 0)
				return
			}
			context = runtime.default_context()
			sq.result_double(ctx, loki.stat_result(acc, (^loki.Query_Agg_Op)(sq.user_data(ctx))^))
			loki.stat_free(acc)
		}, nil)
	}
}
