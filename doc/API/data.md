# API — `loki:data` and query pipelines

Unified SQLite3 storage (`data.Table<T>`) and high-frequency ClickHouse/Arrow-style columnar storage (`data.ColumnTable<T>`, `data.Batch<T>`), queried through Loki's `from ... |> ...` pipeline syntax and list comprehensions.

Design background: [Loki language data.md](../../Loki%20language%20data.md). Example: [`examples/data/data_demo.loki`](../../examples/data/data_demo.loki). Source of truth: `MODULE` in [`loki/data/data.odin`](../../loki/data/data.odin).

```c
import "loki:data";
```

Every native and query backend is thread-safe. SQLite loads dynamically via `core:dynlib` (prefers `sqlite3.dll` next to the executable, falling back to Windows' built-in `winsqlite3.dll`, or system `libsqlite3` on Linux/macOS).

## Query language

Works uniformly over in-memory slices (`T[]`), SQLite tables (`data.Table<T>`), columnar tables (`data.ColumnTable<T>`), and columnar batches (`data.Batch<T>`).

- Queries on `T[]` return `Out[]` directly.
- Queries on `data.Table<T>`, `data.ColumnTable<T>`, and `data.Batch<T>` return `Out[]!` (or `data.Batch<Out>!` when terminated with `|> to_batch`).
- Captured outer Loki variables automatically become `?` bind parameters in SQLite queries (never string-concatenated).

### Stages

| Stage | Syntax | Notes |
|---|---|---|
| Source | `from src [as a]` | `T[]`, `data.Table<T>`, `data.ColumnTable<T>`, or `data.Batch<T>` |
| Filter | `\|> where cond` | Works before or after `group` (SQL `WHERE` / `HAVING`; triggers granule pruning on `ColumnTable`) |
| Join | `\|> [left] join src [as b] on cond` | SQL `INNER`/`LEFT JOIN` on SQLite; hash join on equi-joins in `ColumnTable` |
| Derive | `\|> derive { name = expr, ... }` | Adds computed columns without dropping existing ones |
| Group / Aggregate | `\|> group keys... aggregate { name = agg, ... }` | `count()`, `sum(x)`, `avg(x)`, `min(x)`, `max(x)`, plus `bucket(x, step)`. `aggregate { ... }` without `group` summarizes all rows |
| Distinct | `\|> distinct [by expr, ...]` | Deduplicates rows |
| Order | `\|> order expr [asc\|desc], ...` | Stable multi-key sort |
| Page | `\|> skip n` / `\|> take n` | Offset and limit |
| Project | `\|> select expr` | Scalar expression, table alias, or `OutStruct{ .field = expr, ... }` |
| Set ops | `\|> union [all] rhs`, `\|> intersect rhs`, `\|> except rhs` | Set operations between compatible sequences |
| Batch output | `\|> to_batch` | `ColumnTable`/`Batch` only: returns `data.Batch<Out>!` without allocating Loki row structs |

### Shorthands

- **List comprehension:** `[expr for x in xs]` and `[expr for x in xs if cond]`
- **Function pipe:** `x |> f` desugars to `f(x)`; `x |> f(a, b)` desugars to `f(x, a, b)`.

## Module functions

| Signature | Notes |
|---|---|
| `bool sqlite_available()` | Whether a SQLite3 library could be loaded |
| `DB! open(string path)` | Opens a SQLite database (`":memory:"` or a file path) |
| `ColumnTable<T>! column_table(string name, Type row_type)` | Creates a high-frequency columnar table for `type_of(T)` |
| `ColumnTable<T>! load_column_table(string path, Type row_type)` | Loads a delta + LZ4 `.lkc` columnar file saved with `save()` |

## `data.DB`

| Method | Notes |
|---|---|
| `void! exec(string sql)` | Runs raw SQL |
| `Stmt! prepare(string sql)` | Prepares a parameterized SQL statement |
| `void! create_table(string name, Type row_t)` | `CREATE TABLE IF NOT EXISTS` matching a struct's fields |
| `Table<T>! table(string name, Type row_t)` | Returns a typed table handle (`auto t = try db.table("...", type_of(T))`) |
| `void! begin()`, `void! commit()`, `void! rollback()` | Transaction control |
| `int changes()`, `int last_insert_id()` | Rows changed and last inserted rowid |
| `void close()` | Closes the database and its open statements |

## `data.Stmt`

| Method | Notes |
|---|---|
| `void! bind_int(int index, int v)`, `bind_float`, `bind_string`, `bind_bytes`, `bind_null` | 1-based parameter binding |
| `bool! step()` | Advances to the next row (`true` if a row is ready, `false` when done) |
| `void! reset()` | Resets statement and clears bindings for reuse |
| `int col_count()`, `string col_name(int col)`, `bool col_is_null(int col)` | 0-based column metadata |
| `int col_int(int col)`, `float col_float(int col)`, `string col_string(int col)`, `binary col_bytes(int col)` | 0-based column readers |
| `void close()` | Finalizes the statement |

## `data.Table<T>`

| Method | Notes |
|---|---|
| `void! insert(Any row)` | Inserts one struct row |
| `void! insert_many(Any rows)` | Inserts a slice of struct rows inside a transaction |
| `int! count()` | Returns `SELECT COUNT(*)` |
| `void! drop()` | `DROP TABLE IF EXISTS` |

## `data.ColumnTable<T>`

ClickHouse/Arrow-style columnar store with a hot append buffer, sorted immutable segments, 4,096-row granule min/max zone maps, and delta + LZ4 disk persistence.

| Method | Notes |
|---|---|
| `void! set_sort_key(string col)` | Primary sort column used on `flush()` for granule pruning |
| `void! append(Any row)` | Appends one struct row into the hot buffer |
| `void! append_many(Any rows)` | Appends a slice of struct rows |
| `void! flush()` | Sorts hot buffer by sort key, builds 4,096-row min/max zone maps, freezes immutable segment |
| `void! save(string path)` | Flushes and writes delta + LZ4 compressed `.lkc` file |
| `Batch<T>! to_batch()` | Materializes all segments into an Arrow-aligned `Batch` |
| `int row_count()`, `int segment_count()`, `int last_pruned_granules()` | Table counts and zone-map pruning diagnostics |
| `void clear()`, `void close()` | Drops rows or frees the table handle |

## `data.Batch<T>`

Immutable Arrow-aligned columnar batch designed for zero-copy analytics and direct upload to `sdl:gpu`.

| Method | Notes |
|---|---|
| `int len()`, `string[] columns()` | Row count and column names |
| `binary! col_f32(string col)`, `binary! col_i32(string col)` | Tightly packed `f32`/`i32` byte buffer |
| `float[]! col_f64(string col)`, `int[]! col_i64(string col)` | Numeric slices |
| `binary! pack_f32(string[] cols)` | Interleaved `f32` vertex bytes, ready for `gpu.vertex_buffer_bytes()` / `gpu.update_buffer_bytes()` |
| `Batch<T>! downsample_lttb(string x_col, string y_col, int target_points)` | Largest-Triangle-Three-Buckets visual downsampling preserving peaks and troughs |
| `string arrow_info()` | Summary of Arrow C Data Interface column formats |
| `void close()` | Frees the batch handle |
