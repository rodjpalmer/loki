// loki:data - unified SQL databases (SQLite3, and engines such as Postgres) + high-frequency ClickHouse/Arrow-style columnar
// storage and vectorized query backends for Loki scripts (`import "loki:data";`).
//
//     vm := loki.vm_create()
//     loki_data.register(vm)
//     defer loki_data.shutdown()
//
// Zero coupling to SDL3; every native and query backend is thread-safe.
// SQLite loads dynamically via core:dynlib (preferring sqlite3.dll next to the
// executable and falling back to Windows' built-in winsqlite3.dll, or system
// libsqlite3 on Linux/macOS).
package loki_data

import loki ".."

MODULE :: `
// loki:data - SQLite3 tables and high-frequency Arrow/ClickHouse-style columnar
// tables, both queried with Loki's from ... |> ... query pipelines.
//
//     import "loki:data";
//     data.DB db = try data.open(":memory:");
//     try db.create_table("players", type_of(Player));
//     auto players = try db.table("players", type_of(Player));
//     try players.insert(Player{"Ada", 42});
//     auto top = try from players as p |> where p.score > 10 |> order p.score desc |> take 5;
//
//     auto ticks = try data.column_table("ticks", type_of(Tick));
//     try ticks.set_sort_key("ts");
//     try ticks.append(Tick{1, 10.5, 20.0});
//     try ticks.flush();
//     auto batch = try from ticks as t |> where t.ts >= 0 |> to_batch;
//     binary verts = try batch.pack_f32(["x", "y"]);

// A database: SQLite, or the engine that open() was asked for.
class DB {
    int id;

    string engine()                                { return db_engine(this); }  // "sqlite", "postgres"...
    void!  exec(string sql)                        { return db_exec(this, sql); }
    Stmt!  prepare(string sql)                     { return db_prepare(this, sql); }
    void!  create_table(string name, Type row_t)   { return db_create_table(this, name, row_t); }
    Table! table(string name, Type row_t)          { return db_table(this, name, row_t); }
    void!  begin()                                 { return db_exec(this, "BEGIN TRANSACTION"); }
    void!  commit()                                { return db_exec(this, "COMMIT"); }
    void!  rollback()                              { return db_exec(this, "ROLLBACK"); }
    int    changes()                               { return db_changes(this); }
    int    last_insert_id()                        { return db_last_insert_id(this); }
    void   close()                                 { db_close(this); }
}

// Prepared statement.
class Stmt {
    int id;

    void!   bind_int(int index, int v)             { return stmt_bind_int(this, index, v); }
    void!   bind_float(int index, float v)         { return stmt_bind_float(this, index, v); }
    void!   bind_string(int index, string v)       { return stmt_bind_string(this, index, v); }
    void!   bind_bytes(int index, binary v)        { return stmt_bind_bytes(this, index, v); }
    void!   bind_null(int index)                   { return stmt_bind_null(this, index); }
    bool!   step()                                 { return stmt_step(this); }
    void!   reset()                                { return stmt_reset(this); }
    int     col_count()                            { return stmt_col_count(this); }
    string  col_name(int col)                      { return stmt_col_name(this, col); }
    bool    col_is_null(int col)                   { return stmt_col_is_null(this, col); }
    int     col_int(int col)                       { return stmt_col_int(this, col); }
    float   col_float(int col)                     { return stmt_col_float(this, col); }
    string  col_string(int col)                    { return stmt_col_string(this, col); }
    binary  col_bytes(int col)                     { return stmt_col_bytes(this, col); }
    void    close()                                { stmt_close(this); }
}

// Typed SQL table handle (also usable as data.Table<Row>).
class Table {
    int    db;
    string name;
    Type   row_type;

    void! insert(Any row)                          { return table_insert(this, row); }
    void! insert_many(Any rows)                    { return table_insert_many(this, rows); }
    int!  count()                                  { return table_count(this); }
    void! drop()                                   { return table_drop(this); }
}

// High-frequency ClickHouse/Arrow-style columnar table (data.ColumnTable<Row>).
class ColumnTable {
    int    id;
    string name;
    Type   row_type;

    void!  set_sort_key(string col)                { return col_set_sort_key(this, col); }
    void!  append(Any row)                         { return col_append(this, row); }
    void!  append_many(Any rows)                   { return col_append_many(this, rows); }
    void!  flush()                                 { return col_flush(this); }
    void!  save(string path)                       { return col_save(this, path); }
    Batch! to_batch()                              { return col_to_batch(this); }
    int    row_count()                             { return col_row_count(this); }
    int    segment_count()                         { return col_segment_count(this); }
    int    last_pruned_granules()                  { return col_last_pruned(this); }
    void   clear()                                 { col_clear(this); }
    void   close()                                 { col_close(this); }
}

// Immutable Arrow-aligned columnar batch (data.Batch<Row>).
// Zero-copy bridge from columnar queries to GPU vertex/instance buffers.
class Batch {
    int  id;
    Type row_type;

    int      len()                                 { return batch_len(this); }
    string[] columns()                             { return batch_columns(this); }
    binary!  col_f32(string col)                   { return batch_col_f32(this, col); }
    binary!  col_i32(string col)                   { return batch_col_i32(this, col); }
    float[]! col_f64(string col)                   { return batch_col_f64(this, col); }
    int[]!   col_i64(string col)                   { return batch_col_i64(this, col); }
    binary!  pack_f32(string[] cols)               { return batch_pack_f32(this, cols); }
    Batch!   downsample_lttb(string x_col, string y_col, int target_points) {
        return batch_downsample_lttb(this, x_col, y_col, target_points);
    }
    string   arrow_info()                          { return batch_arrow_info(this); }
    void     close()                               { batch_close(this); }
}

// Entry points
extern bool         sqlite_available();
// A SQLite file, ":memory:", or a URL such as "postgres://user:password@host/database".
extern DB!          open(string path);
extern ColumnTable! column_table(string name, Type row_type);
extern ColumnTable! load_column_table(string path, Type row_type);

// Internal natives backing struct methods
extern string db_engine(DB db);
extern void!  db_exec(DB db, string sql);
extern Stmt!  db_prepare(DB db, string sql);
extern void!  db_create_table(DB db, string name, Type row_t);
extern Table! db_table(DB db, string name, Type row_t);
extern int    db_changes(DB db);
extern int    db_last_insert_id(DB db);
extern void   db_close(DB db);

extern void!  stmt_bind_int(Stmt s, int index, int v);
extern void!  stmt_bind_float(Stmt s, int index, float v);
extern void!  stmt_bind_string(Stmt s, int index, string v);
extern void!  stmt_bind_bytes(Stmt s, int index, binary v);
extern void!  stmt_bind_null(Stmt s, int index);
extern bool!  stmt_step(Stmt s);
extern void!  stmt_reset(Stmt s);
extern int    stmt_col_count(Stmt s);
extern string stmt_col_name(Stmt s, int col);
extern bool   stmt_col_is_null(Stmt s, int col);
extern int    stmt_col_int(Stmt s, int col);
extern float  stmt_col_float(Stmt s, int col);
extern string stmt_col_string(Stmt s, int col);
extern binary stmt_col_bytes(Stmt s, int col);
extern void   stmt_close(Stmt s);

extern void!  table_insert(Table t, Any row);
extern void!  table_insert_many(Table t, Any rows);
extern int!   table_count(Table t);
extern void!  table_drop(Table t);

extern void!  col_set_sort_key(ColumnTable t, string col);
extern void!  col_append(ColumnTable t, Any row);
extern void!  col_append_many(ColumnTable t, Any rows);
extern void!  col_flush(ColumnTable t);
extern void!  col_save(ColumnTable t, string path);
extern Batch! col_to_batch(ColumnTable t);
extern int    col_row_count(ColumnTable t);
extern int    col_segment_count(ColumnTable t);
extern int    col_last_pruned(ColumnTable t);
extern void   col_clear(ColumnTable t);
extern void   col_close(ColumnTable t);

extern int      batch_len(Batch b);
extern string[] batch_columns(Batch b);
extern binary!  batch_col_f32(Batch b, string col);
extern binary!  batch_col_i32(Batch b, string col);
extern float[]! batch_col_f64(Batch b, string col);
extern int[]!   batch_col_i64(Batch b, string col);
extern binary!  batch_pack_f32(Batch b, string[] cols);
extern Batch!   batch_downsample_lttb(Batch b, string x_col, string y_col, int target_points);
extern string   batch_arrow_info(Batch b);
extern void     batch_close(Batch b);
`

// Call before loki.vm_load.
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:data", MODULE)

	// SQLite natives
	loki.vm_bind(vm, "data.sqlite_available", sqlite_available)
	loki.vm_bind(vm, "data.open", db_open)
	loki.vm_bind(vm, "data.db_engine", db_engine)
	loki.vm_bind(vm, "data.db_exec", db_exec)
	loki.vm_bind(vm, "data.db_prepare", db_prepare)
	loki.vm_bind(vm, "data.db_create_table", db_create_table)
	loki.vm_bind(vm, "data.db_table", db_table)
	loki.vm_bind(vm, "data.db_changes", db_changes)
	loki.vm_bind(vm, "data.db_last_insert_id", db_last_insert_id)
	loki.vm_bind(vm, "data.db_close", db_close)

	loki.vm_bind(vm, "data.stmt_bind_int", stmt_bind_int)
	loki.vm_bind(vm, "data.stmt_bind_float", stmt_bind_float)
	loki.vm_bind(vm, "data.stmt_bind_string", stmt_bind_string)
	loki.vm_bind(vm, "data.stmt_bind_bytes", stmt_bind_bytes)
	loki.vm_bind(vm, "data.stmt_bind_null", stmt_bind_null)
	loki.vm_bind(vm, "data.stmt_step", stmt_step)
	loki.vm_bind(vm, "data.stmt_reset", stmt_reset)
	loki.vm_bind(vm, "data.stmt_col_count", stmt_col_count)
	loki.vm_bind(vm, "data.stmt_col_name", stmt_col_name)
	loki.vm_bind(vm, "data.stmt_col_is_null", stmt_col_is_null)
	loki.vm_bind(vm, "data.stmt_col_int", stmt_col_int)
	loki.vm_bind(vm, "data.stmt_col_float", stmt_col_float)
	loki.vm_bind(vm, "data.stmt_col_string", stmt_col_string)
	loki.vm_bind(vm, "data.stmt_col_bytes", stmt_col_bytes)
	loki.vm_bind(vm, "data.stmt_close", stmt_close)

	loki.vm_bind(vm, "data.table_insert", table_insert)
	loki.vm_bind(vm, "data.table_insert_many", table_insert_many)
	loki.vm_bind(vm, "data.table_count", table_count)
	loki.vm_bind(vm, "data.table_drop", table_drop)

	// Columnar engine natives
	loki.vm_bind(vm, "data.column_table", col_create_table)
	loki.vm_bind(vm, "data.load_column_table", col_load_table)
	loki.vm_bind(vm, "data.col_set_sort_key", col_set_sort_key)
	loki.vm_bind(vm, "data.col_append", col_append)
	loki.vm_bind(vm, "data.col_append_many", col_append_many)
	loki.vm_bind(vm, "data.col_flush", col_flush)
	loki.vm_bind(vm, "data.col_save", col_save)
	loki.vm_guard_path(vm, "data.load_column_table", .Fs_Open, 0)
	loki.vm_guard_path(vm, "data.col_save", .Fs_Mutate, 1)
	loki.vm_bind(vm, "data.col_to_batch", col_to_batch)
	loki.vm_bind(vm, "data.col_row_count", col_row_count)
	loki.vm_bind(vm, "data.col_segment_count", col_segment_count)
	loki.vm_bind(vm, "data.col_last_pruned", col_last_pruned)
	loki.vm_bind(vm, "data.col_clear", col_clear)
	loki.vm_bind(vm, "data.col_close", col_close)

	loki.vm_bind(vm, "data.batch_len", batch_len)
	loki.vm_bind(vm, "data.batch_columns", batch_columns)
	loki.vm_bind(vm, "data.batch_col_f32", batch_col_f32)
	loki.vm_bind(vm, "data.batch_col_i32", batch_col_i32)
	loki.vm_bind(vm, "data.batch_col_f64", batch_col_f64)
	loki.vm_bind(vm, "data.batch_col_i64", batch_col_i64)
	loki.vm_bind(vm, "data.batch_pack_f32", batch_pack_f32)
	loki.vm_bind(vm, "data.batch_downsample_lttb", batch_downsample_lttb)
	loki.vm_bind(vm, "data.batch_arrow_info", batch_arrow_info)
	loki.vm_bind(vm, "data.batch_close", batch_close)

	// Query backends for `from ... |> ...`
	loki.vm_register_query_backend(vm, "data.Table", run_sql_query, thread_safe = true)
	loki.vm_register_query_backend(vm, "data.ColumnTable", run_column_table_query, thread_safe = true)
	loki.vm_register_query_backend(vm, "data.Batch", run_batch_query, thread_safe = true)
}

// Closes all open databases, statements, column tables, and batches.
// Call before loki.vm_destroy if worker threads may still be using handles.
shutdown :: proc() {
	sql_shutdown()
	column_shutdown()
}
