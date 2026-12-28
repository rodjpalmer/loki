package loki_data

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:sync"
import loki ".."

// ---------------------------------------------------------------------------
// SQL databases: data.DB, data.Stmt and data.Table over any engine
// ---------------------------------------------------------------------------
//
// An Engine is a table of procs for one kind of database. data.open() picks it
// by the scheme of the URL ("postgres://..."); anything without one is a SQLite
// file. SQLite is built in (sqlite.odin), Postgres is the package loki/postgres,
// and a host can add its own with register_engine().

Sql_Value :: union { i64, f64, bool, string, []u8 } // nil: NULL

Sql_Kind :: enum { Int, Float, Bool, String, Bytes }

// How an engine's SQL differs. In the templates {a} and {b} are the operands.
Dialect :: struct {
	param:         u8, // '?' for ?1, '$' for $1
	int_type, float_type, bool_type, string_type, bytes_type: string,
	yes, no:       string, // the bool literals
	no_limit:      string, // for an OFFSET without a LIMIT; "": leave LIMIT out
	number:        string, // a bool as a number, for sum() and the like; "": it is one
	floor, ceil, round: string,
	bucket:        string, // {a} rounded down to a multiple of {b}
	int_bucket:    string, // the same for two ints; "": as `bucket`
	mod:           string, // the remainder of floats
	length:        string, // of a string, in bytes
	least, greatest: string,
	stddev, variance, median, quantile, corr: string, // may give NULL for no rows
	by_bytes:      string, // orders text by its bytes, as Loki does; "": it does so already
	nulls_first:   bool,   // has to be told that NULL comes before everything
	distinct_on:   bool,   // has DISTINCT ON (...); others group by them
	schemas:       bool,   // "a.b" is table b of schema a
	like:          proc(text, pattern: string, ci: bool) -> string, // pattern: as in Loki
}

// Every proc but `connect` and `interrupt` is called by one thread at a time per
// connection. A text they return, `err` included, only has to last until the next
// call; err "" is success.
Engine :: struct {
	name:           string,   // in messages
	schemes:        []string, // of its URLs, without "://"
	dialect:        Dialect,
	// Has to ask the VM's bastion itself (vm_path, vm_allows). fail: from vm_fail.
	connect:        proc(vm: ^loki.VM, url: string) -> (conn: rawptr, fail: loki.Value),
	close:          proc(conn: rawptr),
	// Optional: makes a call that is waiting in another thread give up; close follows.
	interrupt:      proc(conn: rawptr),
	// Optional: the connection broke, so that errors are .Closed.
	lost:           proc(conn: rawptr) -> bool,
	exec:           proc(conn: rawptr, sql: string) -> (err: string), // may be several statements
	// params: the values, for a statement that runs once; nil if bind() will give them.
	prepare:        proc(conn: rawptr, sql: string, params: Maybe([]Sql_Value)) -> (stmt: rawptr, err: string),
	bind:           proc(stmt: rawptr, index: int, v: Sql_Value) -> bool, // index: from 1; copies v
	step:           proc(conn, stmt: rawptr) -> (row: bool, err: string),
	reset:          proc(stmt: rawptr), // also forgets what was bound
	finalize:       proc(conn, stmt: rawptr),
	column_count:   proc(stmt: rawptr) -> int,
	column_name:    proc(stmt: rawptr, i: int) -> string,
	column:         proc(stmt: rawptr, i: int, want: Sql_Kind) -> Sql_Value, // converts if it must
	in_transaction: proc(conn: rawptr) -> bool,
	changes:        proc(conn: rawptr) -> i64,
	last_insert_id: proc(conn: rawptr) -> i64,
	// Optional: a statement for many rows at once, for less waiting on a network.
	run_many:       proc(conn: rawptr, sql: string, rows: [][]Sql_Value) -> (err: string),
}

// For every VM of the process; call it before scripts run. A second engine for
// the same scheme takes the place of the first.
register_engine :: proc(e: ^Engine) {
	sync.mutex_lock(&db_mu)
	defer sync.mutex_unlock(&db_mu)
	for i in 0 ..< n_engines do if engines[i] == e do return
	assert(n_engines < len(engines), "too many SQL engines")
	engines[n_engines] = e
	n_engines += 1
}

@(private) engines: [16]^Engine
@(private) n_engines: int

@(private)
Database :: struct {
	engine: ^Engine,
	conn:   rawptr,
	owner:  loki.Owner,
	mutex:  sync.Mutex, // held while the engine is used; guards conn and the statements
	users:  int,        // calls holding or waiting for it; guarded by db_mu
	gone:   bool,       // left the table; guarded by db_mu
}

@(private)
Statement :: struct { // guarded by db.mutex
	db:     ^Database,
	handle: rawptr,
	owner:  loki.Owner,
}

// Guards the maps and the loading of SQLite. Never held while an engine works,
// and taken after a database's mutex, not before.
@(private) db_mu:      sync.Mutex
@(private) databases:  map[i64]^Database
@(private) statements: map[i64]^Statement
@(private) next_id:    i64 = 1

@(private)
id_of :: proc(v: loki.Value, field := "id") -> i64 {
	f, ok := loki.struct_field(v, field)
	return loki.as_int(f) if ok else 0
}

// Locks the database for this call, or nil if it is closed. Pair with unlock_db().
@(private)
lock_db :: proc(vm: ^loki.VM, id: i64) -> ^Database {
	sync.mutex_lock(&db_mu)
	db := databases[id]
	if db == nil || !loki.vm_may_use(vm, db.owner) {
		sync.mutex_unlock(&db_mu)
		return nil
	}
	return lock_found(db)
}

// db_mu is held, and let go.
@(private)
lock_found :: proc(db: ^Database) -> ^Database {
	db.users += 1
	sync.mutex_unlock(&db_mu)
	sync.mutex_lock(&db.mutex)
	if db.conn != nil do return db
	unlock_db(db)
	return nil
}

@(private)
unlock_db :: proc(db: ^Database) {
	sync.mutex_unlock(&db.mutex)
	sync.mutex_lock(&db_mu)
	db.users -= 1
	last := db.users == 0 && db.gone
	sync.mutex_unlock(&db_mu)
	if last {
		loki.owner_free(db.owner)
		free(db, runtime.heap_allocator())
	}
}

// Locks the statement's database, or nil if either is closed. Pair with unlock_db(s.db).
@(private)
lock_stmt :: proc(vm: ^loki.VM, v: loki.Value) -> ^Statement {
	id := id_of(v)
	sync.mutex_lock(&db_mu)
	s := statements[id]
	if s == nil || !loki.vm_may_use(vm, s.owner) {
		sync.mutex_unlock(&db_mu)
		return nil
	}
	db := lock_found(s.db)
	if db == nil do return nil
	// It may have been closed while this waited.
	sync.mutex_lock(&db_mu)
	s = statements[id]
	sync.mutex_unlock(&db_mu)
	if s == nil do unlock_db(db)
	return s
}

// db.mutex is held.
@(private)
drop_stmt :: proc(s: ^Statement) {
	s.db.engine.finalize(s.db.conn, s.handle)
	loki.owner_free(s.owner)
	free(s, runtime.heap_allocator())
}

@(private)
close_db :: proc(id: i64) {
	sync.mutex_lock(&db_mu)
	db := databases[id]
	if db == nil {
		sync.mutex_unlock(&db_mu)
		return
	}
	delete_key(&databases, id)
	db.gone = true
	db.users += 1
	if db.engine.interrupt != nil do db.engine.interrupt(db.conn)
	sync.mutex_unlock(&db_mu)

	sync.mutex_lock(&db.mutex)
	sync.mutex_lock(&db_mu)
	mine := make([dynamic]^Statement, context.temp_allocator)
	ids := make([dynamic]i64, context.temp_allocator)
	for sid, s in statements do if s.db == db {
		append(&mine, s)
		append(&ids, sid)
	}
	for sid in ids do delete_key(&statements, sid)
	sync.mutex_unlock(&db_mu)
	for s in mine do drop_stmt(s)
	db.engine.close(db.conn)
	db.conn = nil
	unlock_db(db)
}

@(private)
sql_shutdown :: proc() {
	for {
		id: i64
		sync.mutex_lock(&db_mu)
		for k in databases {
			id = k
			break
		}
		sync.mutex_unlock(&db_mu)
		if id == 0 do break
		close_db(id)
	}
	sync.mutex_lock(&db_mu)
	defer sync.mutex_unlock(&db_mu)
	delete(databases)
	delete(statements)
	databases, statements = {}, {}
	sqlite_shutdown()
}

@(private)
closed_db :: proc(vm: ^loki.VM) -> loki.Value {
	return loki.vm_fail(vm, .Closed, "database is closed")
}

@(private)
sql_fail :: proc(vm: ^loki.VM, db: ^Database, what, err: string) -> loki.Value {
	kind := loki.Error_Kind.Failed
	if db.engine.lost != nil && db.engine.lost(db.conn) do kind = .Closed
	return loki.vm_fail(vm, kind, "%s: %s", what, err)
}

// --- values ---------------------------------------------------------------------

// Points into v: only as long as v lives.
@(private)
sql_value :: proc(v: loki.Value) -> Sql_Value {
	#partial switch v.kind {
	case .Int, .UInt: return loki.as_int(v)
	case .Float:      return loki.as_float(v)
	case .Bool:       return loki.as_bool(v)
	case .Str:        return loki.as_string(v)
	case .Bin:        return loki.as_bytes(v)
	}
	return nil
}

@(private)
sql_kind :: proc(t: ^loki.Type) -> (Sql_Kind, bool) {
	#partial switch t.kind {
	case .Int, .Enum, .Rune: return .Int, true
	case .Float:             return .Float, true
	case .Bool:              return .Bool, true
	case .String:            return .String, true
	case .Binary:            return .Bytes, true
	}
	return .Int, false
}

// NULL becomes the zero of the type.
@(private)
loki_value :: proc(vm: ^loki.VM, v: Sql_Value, t: ^loki.Type) -> loki.Value {
	#partial switch t.kind {
	case .Int:        return loki.narrow_value(loki.int_value(v.(i64) or_else 0), t.scalar)
	case .Enum, .Rune: return loki.int_value(v.(i64) or_else 0)
	case .Float:      return loki.narrow_value(loki.float_value(v.(f64) or_else 0), t.scalar)
	case .Bool:       return loki.bool_value(v.(bool) or_else false)
	case .String:     return loki.vm_string(vm, v.(string) or_else "")
	case .Binary:     return loki.vm_binary(vm, v.([]u8) or_else nil)
	}
	return {}
}

@(private)
quote_ident :: proc(name: string) -> string {
	s, _ := strings.replace_all(name, `"`, `""`, context.temp_allocator)
	return strings.concatenate({`"`, s, `"`}, context.temp_allocator)
}

@(private)
quote_table :: proc(e: ^Engine, name: string) -> string {
	if dot := strings.index_byte(name, '.'); e.dialect.schemas && dot > 0 {
		return strings.concatenate({quote_ident(name[:dot]), ".", quote_ident(name[dot + 1:])}, context.temp_allocator)
	}
	return quote_ident(name)
}

sql_string :: proc(s: string) -> string {
	t, _ := strings.replace_all(s, "'", "''", context.temp_allocator)
	return strings.concatenate({"'", t, "'"}, context.temp_allocator)
}

// A NUL would end the statement early.
@(private)
sql_text :: proc(vm: ^loki.VM, v: loki.Value) -> (sql: string, fail: loki.Value) {
	sql = loki.as_string(v)
	if strings.index_byte(sql, 0) >= 0 do return "", loki.vm_fail(vm, .Invalid, "the SQL has a zero byte in it")
	return
}

// --- data.DB --------------------------------------------------------------------

@(private)
db_open :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	path := loki.as_string(a[0])
	if path == "" do return loki.vm_fail(vm, .Invalid, "database path cannot be empty (use \":memory:\" for in-memory)")
	engine := &sqlite_engine
	if at := strings.index(path, "://"); at > 0 {
		engine = nil
		scheme := path[:at]
		sync.mutex_lock(&db_mu)
		#reverse for e in engines[:n_engines] {
			for s in e.schemes do if engine == nil && strings.equal_fold(s, scheme) do engine = e
		}
		sync.mutex_unlock(&db_mu)
		if engine == nil {
			if !strings.equal_fold(scheme, "sqlite") do return loki.vm_fail(vm, .NotFound, "no database engine for %s://", scheme)
			engine = &sqlite_engine
			path = path[at + 3:]
		}
	}
	conn, fail := engine.connect(vm, path)
	if conn == nil do return fail

	db := new(Database, runtime.heap_allocator())
	db.engine = engine
	db.conn = conn
	db.owner = loki.owner_make(vm)
	sync.mutex_lock(&db_mu)
	if databases == nil do databases = make(map[i64]^Database, 8, runtime.heap_allocator())
	id := next_id
	next_id += 1
	databases[id] = db
	sync.mutex_unlock(&db_mu)

	out := loki.vm_new_struct(vm, "data.DB")
	loki.struct_set(out, "id", loki.int_value(id))
	return out
}

@(private)
db_engine :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return loki.vm_string(vm, "")
	defer unlock_db(db)
	return loki.vm_string(vm, db.engine.name)
}

@(private)
db_exec :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	sql, fail := sql_text(vm, a[1])
	if fail.kind != .Nil do return fail
	if err := db.engine.exec(db.conn, sql); err != "" do return sql_fail(vm, db, fmt.tprintf("%s exec", db.engine.name), err)
	return {}
}

@(private)
db_prepare :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	sql, fail := sql_text(vm, a[1])
	if fail.kind != .Nil do return fail
	handle, err := db.engine.prepare(db.conn, sql, nil)
	if err != "" {
		if db.engine.lost != nil && db.engine.lost(db.conn) do return loki.vm_fail(vm, .Closed, "%s prepare: %s", db.engine.name, err)
		return loki.vm_fail(vm, .Invalid, "%s prepare: %s", db.engine.name, err)
	}
	s := new(Statement, runtime.heap_allocator())
	s^ = {db, handle, loki.owner_make(vm)}
	sync.mutex_lock(&db_mu)
	if statements == nil do statements = make(map[i64]^Statement, 16, runtime.heap_allocator())
	id := next_id
	next_id += 1
	statements[id] = s
	sync.mutex_unlock(&db_mu)

	out := loki.vm_new_struct(vm, "data.Stmt")
	loki.struct_set(out, "id", loki.int_value(id))
	return out
}

@(private)
db_create_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return closed_db(vm)
	defer unlock_db(db)

	name := loki.as_string(a[1])
	if name == "" do return loki.vm_fail(vm, .Invalid, "table name cannot be empty")
	row_t := loki.as_type(a[2])
	if row_t == nil || row_t.kind != .Struct {
		return loki.vm_fail(vm, .Invalid, "create_table requires a struct Type (use type_of(MyStruct))")
	}
	if len(row_t.fields) == 0 do return loki.vm_fail(vm, .Invalid, "struct '%s' has no fields", row_t.name)

	d := &db.engine.dialect
	types := [Sql_Kind]string{.Int = d.int_type, .Float = d.float_type, .Bool = d.bool_type, .String = d.string_type, .Bytes = d.bytes_type}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "CREATE TABLE IF NOT EXISTS %s (", quote_table(db.engine, name))
	for f, i in row_t.fields {
		kind, ok := sql_kind(f.type)
		if !ok {
			return loki.vm_fail(vm, .Invalid, "field '%s.%s' has type '%s' which cannot be stored in a SQL column", row_t.name, f.name, loki.type_name(f.type))
		}
		fmt.sbprintf(&b, "%s%s %s", ", " if i > 0 else "", quote_ident(f.name), types[kind])
	}
	strings.write_byte(&b, ')')
	if err := db.engine.exec(db.conn, strings.to_string(b)); err != "" {
		return sql_fail(vm, db, fmt.tprintf("create_table '%s'", name), err)
	}
	return {}
}

@(private)
db_table :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	id := id_of(a[0])
	db := lock_db(vm, id)
	if db == nil do return closed_db(vm)
	unlock_db(db)
	name := loki.as_string(a[1])
	if name == "" do return loki.vm_fail(vm, .Invalid, "table name cannot be empty")
	row_t := loki.as_type(a[2])
	if row_t == nil || row_t.kind != .Struct {
		return loki.vm_fail(vm, .Invalid, "table() requires a struct Type (use type_of(MyStruct))")
	}
	out := loki.vm_new_struct(vm, "data.Table")
	loki.struct_set(out, "db", loki.int_value(id))
	loki.struct_set(out, "name", loki.vm_string(vm, name))
	loki.struct_set(out, "row_type", loki.type_value(row_t))
	return out
}

@(private)
db_changes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return loki.int_value(0)
	defer unlock_db(db)
	return loki.int_value(db.engine.changes(db.conn))
}

@(private)
db_last_insert_id :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	db := lock_db(vm, id_of(a[0]))
	if db == nil do return loki.int_value(0)
	defer unlock_db(db)
	return loki.int_value(db.engine.last_insert_id(db.conn))
}

@(private)
db_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	id := id_of(a[0])
	sync.mutex_lock(&db_mu)
	db := databases[id]
	ok := db != nil && loki.vm_may_use(vm, db.owner)
	sync.mutex_unlock(&db_mu)
	if ok do close_db(id)
	return {}
}

// --- data.Stmt --------------------------------------------------------------------

@(private)
bind_to :: proc(vm: ^loki.VM, a: []loki.Value, what: string, v: Sql_Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	if s == nil do return loki.vm_fail(vm, .Closed, "statement is closed")
	defer unlock_db(s.db)
	if !s.db.engine.bind(s.handle, int(loki.as_int(a[1])), v) do return loki.vm_fail(vm, .Invalid, "%s failed at index %d", what, loki.as_int(a[1]))
	return {}
}

@(private)
stmt_bind_int :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return bind_to(vm, a, "bind_int", loki.as_int(a[2])) }
@(private)
stmt_bind_float :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return bind_to(vm, a, "bind_float", loki.as_float(a[2])) }
@(private)
stmt_bind_string :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return bind_to(vm, a, "bind_string", loki.as_string(a[2])) }
@(private)
stmt_bind_bytes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return bind_to(vm, a, "bind_bytes", loki.as_bytes(a[2])) }
@(private)
stmt_bind_null :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return bind_to(vm, a, "bind_null", nil) }

@(private)
stmt_step :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	s := lock_stmt(vm, a[0])
	if s == nil do return loki.vm_fail(vm, .Closed, "statement is closed")
	defer unlock_db(s.db)
	row, err := s.db.engine.step(s.db.conn, s.handle)
	if err != "" do return sql_fail(vm, s.db, fmt.tprintf("%s step", s.db.engine.name), err)
	return loki.bool_value(row)
}

@(private)
stmt_reset :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	if s == nil do return loki.vm_fail(vm, .Closed, "statement is closed")
	defer unlock_db(s.db)
	s.db.engine.reset(s.handle)
	return {}
}

@(private)
stmt_col_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	if s == nil do return loki.int_value(0)
	defer unlock_db(s.db)
	return loki.int_value(i64(s.db.engine.column_count(s.handle)))
}

@(private)
stmt_col_name :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	if s == nil do return loki.vm_string(vm, "")
	defer unlock_db(s.db)
	i := int(loki.as_int(a[1]))
	if i < 0 || i >= s.db.engine.column_count(s.handle) do return loki.vm_string(vm, "")
	return loki.vm_string(vm, s.db.engine.column_name(s.handle, i))
}

// A column that isn't there is NULL.
@(private)
col_of :: proc(s: ^Statement, a: []loki.Value, want: Sql_Kind) -> Sql_Value {
	i := int(loki.as_int(a[1]))
	if s == nil || i < 0 || i >= s.db.engine.column_count(s.handle) do return nil
	return s.db.engine.column(s.handle, i, want)
}

@(private)
stmt_col_is_null :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	defer if s != nil do unlock_db(s.db)
	return loki.bool_value(col_of(s, a, .String) == nil)
}

@(private)
stmt_col_int :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	defer if s != nil do unlock_db(s.db)
	return loki.int_value(col_of(s, a, .Int).(i64) or_else 0)
}

@(private)
stmt_col_float :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	defer if s != nil do unlock_db(s.db)
	return loki.float_value(col_of(s, a, .Float).(f64) or_else 0)
}

@(private)
stmt_col_string :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	defer if s != nil do unlock_db(s.db)
	return loki.vm_string(vm, col_of(s, a, .String).(string) or_else "")
}

@(private)
stmt_col_bytes :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	defer if s != nil do unlock_db(s.db)
	return loki.vm_binary(vm, col_of(s, a, .Bytes).([]u8) or_else nil)
}

@(private)
stmt_close :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	s := lock_stmt(vm, a[0])
	if s == nil do return {}
	db := s.db
	sync.mutex_lock(&db_mu)
	delete_key(&statements, id_of(a[0]))
	sync.mutex_unlock(&db_mu)
	drop_stmt(s)
	unlock_db(db)
	return {}
}

// --- data.Table -------------------------------------------------------------------

@(private)
table_info :: proc(tv: loki.Value) -> (db_id: i64, name: string, row_t: ^loki.Type) {
	if f, ok := loki.struct_field(tv, "db"); ok do db_id = loki.as_int(f)
	if f, ok := loki.struct_field(tv, "name"); ok do name = loki.as_string(f)
	if f, ok := loki.struct_field(tv, "row_type"); ok do row_t = loki.as_type(f)
	return
}

@(private)
insert_sql :: proc(e: ^Engine, name: string, row_t: ^loki.Type) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "INSERT INTO %s (", quote_table(e, name))
	for f, i in row_t.fields do fmt.sbprintf(&b, "%s%s", ", " if i > 0 else "", quote_ident(f.name))
	strings.write_string(&b, ") VALUES (")
	for i in 0 ..< len(row_t.fields) do fmt.sbprintf(&b, "%s%c%d", ", " if i > 0 else "", rune(e.dialect.param), i + 1)
	strings.write_byte(&b, ')')
	return strings.to_string(b)
}

@(private)
table_insert :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	return insert_rows(vm, a[0], a[1], 1, "insert", proc(rows: loki.Value, i: int) -> loki.Value { return rows })
}

@(private)
table_insert_many :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if a[1].kind != .Slice do return loki.vm_fail(vm, .Invalid, "insert_many: expected a slice of rows")
	return insert_rows(vm, a[0], a[1], loki.slice_len(a[1]), "insert_many", proc(rows: loki.Value, i: int) -> loki.Value { return loki.slice_get(rows, i) })
}

// All of the rows or none, unless the script has its own transaction going.
@(private)
insert_rows :: proc(vm: ^loki.VM, table, rows: loki.Value, n: int, call: string, get: proc(rows: loki.Value, i: int) -> loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	id, name, row_t := table_info(table)
	db := lock_db(vm, id)
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	if row_t == nil || row_t.kind != .Struct do return loki.vm_fail(vm, .Invalid, "table has no struct row type")
	if n == 0 do return {}
	e := db.engine
	what := fmt.tprintf("%s into '%s'", call, name)
	sql := insert_sql(e, name, row_t)
	nf := len(row_t.fields)

	stmt: rawptr
	many := n > 1 && e.run_many != nil
	if !many {
		err: string
		stmt, err = e.prepare(db.conn, sql, nil)
		if err != "" do return sql_fail(vm, db, what, err)
	}
	defer if stmt != nil do e.finalize(db.conn, stmt)

	own_tx := n > 1 && !e.in_transaction(db.conn)
	if own_tx {
		if err := e.exec(db.conn, "BEGIN"); err != "" do return sql_fail(vm, db, what, err)
	}
	CHUNK :: 1000
	per := min(n, CHUNK) if many else 1
	held := make([]loki.Value, per * nf, context.temp_allocator) // keeps the values alive
	vals := make([]Sql_Value, per * nf, context.temp_allocator)
	sets := make([][]Sql_Value, per, context.temp_allocator)
	for i in 0 ..< per do sets[i] = vals[i * nf:][:nf]

	fail: loki.Value
	for at := 0; at < n && fail.kind == .Nil; at += per {
		count := min(per, n - at)
		taken := 0
		for i in 0 ..< count {
			rv := get(rows, at + i)
			ok := loki.struct_field_count(rv) == nf
			if ok {
				for k in 0 ..< nf {
					held[taken] = loki.struct_get_index(rv, k)
					vals[taken] = sql_value(held[taken])
					taken += 1
				}
			}
			if n > 1 || call == "insert_many" do loki.vm_release(vm, rv)
			if !ok {
				fail = loki.vm_fail(vm, .Invalid, "%s: row does not match '%s'", what, row_t.name)
				break
			}
		}
		if fail.kind == .Nil {
			err: string
			if many {
				err = e.run_many(db.conn, sql, sets[:count])
			} else {
				for v, k in vals do if !e.bind(stmt, k + 1, v) && err == "" do err = fmt.tprintf("can't store the field '%s'", row_t.fields[k].name)
				if err == "" do _, err = e.step(db.conn, stmt)
				if n > 1 && err == "" do e.reset(stmt)
			}
			if err != "" do fail = sql_fail(vm, db, what, err)
		}
		for v in held[:taken] do loki.vm_release(vm, v)
	}
	if own_tx {
		if fail.kind != .Nil {
			if stmt != nil do e.reset(stmt)
			e.exec(db.conn, "ROLLBACK")
		} else if err := e.exec(db.conn, "COMMIT"); err != "" {
			fail = sql_fail(vm, db, what, err)
			if e.in_transaction(db.conn) do e.exec(db.conn, "ROLLBACK")
		}
	}
	return fail
}

@(private)
table_count :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	id, name, _ := table_info(a[0])
	db := lock_db(vm, id)
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	what := fmt.tprintf("count '%s'", name)
	stmt, err := db.engine.prepare(db.conn, fmt.tprintf("SELECT COUNT(*) FROM %s", quote_table(db.engine, name)), []Sql_Value{})
	if err != "" do return sql_fail(vm, db, what, err)
	defer db.engine.finalize(db.conn, stmt)
	row, serr := db.engine.step(db.conn, stmt)
	if serr != "" do return sql_fail(vm, db, what, serr)
	return loki.int_value((db.engine.column(stmt, 0, .Int).(i64) or_else 0) if row else 0)
}

@(private)
table_drop :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	id, name, _ := table_info(a[0])
	db := lock_db(vm, id)
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	if err := db.engine.exec(db.conn, fmt.tprintf("DROP TABLE IF EXISTS %s", quote_table(db.engine, name))); err != "" {
		return sql_fail(vm, db, fmt.tprintf("drop '%s'", name), err)
	}
	return {}
}
