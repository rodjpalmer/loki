# API — `loki:data` and query pipelines

SQL databases (`data.Table<T>`, in SQLite, Postgres or an engine of the host) and high-frequency ClickHouse/Arrow-style columnar storage (`data.ColumnTable<T>`, `data.Batch<T>`), queried through Loki's `from ... |> ...` pipeline syntax and list comprehensions.

Guide: [HOWTO — data and queries](../../HOWTO/data-and-queries.md). Examples: [`data_demo.loki`](../../../examples/data/queries/data_demo.loki), [`latency.loki`](../../../examples/data/queries/latency.loki). Source of truth: `MODULE` in [`loki/data/data.odin`](../../../loki/data/data.odin).

```c
import "loki:data";
```

Every native and query backend is thread-safe. A host calls `loki_data.register(vm)`, and `loki_postgres.register()` once if it wants Postgres; `loki_modules.register` does both. SQLite loads dynamically via `core:dynlib` (prefers `sqlite3.dll` next to the executable, falling back to Windows' built-in `winsqlite3.dll`, or system `libsqlite3` on Linux/macOS).

## Query language

Works uniformly over in-memory slices (`T[]`), SQL tables (`data.Table<T>`), columnar tables (`data.ColumnTable<T>`), and columnar batches (`data.Batch<T>`).

- Queries on `T[]` return `Out[]` directly.
- Queries on `data.Table<T>`, `data.ColumnTable<T>`, and `data.Batch<T>` return `Out[]!` (or `data.Batch<Out>!` when terminated with `|> to_batch`).
- Captured outer Loki variables automatically become bind parameters in SQL queries (never string-concatenated).
- A bare name means the column first, and the variable outside only if there is no such column: in `where t.day == day` both are the column. In a comprehension, `[t for t in ts if t.day == day]`, that is an error.

### Stages

| Stage | Syntax | Notes |
|---|---|---|
| Source | `from src [as a]` | `T[]`, `data.Table<T>`, `data.ColumnTable<T>`, or `data.Batch<T>` |
| Filter | `\|> where cond` | Works before or after `group` (SQL `WHERE` / `HAVING`; triggers granule pruning on `ColumnTable`) |
| Join | `\|> [left] join src [as b] on cond` | SQL `INNER`/`LEFT JOIN` on tables of the same database; hash join on equi-joins in `ColumnTable` |
| Derive | `\|> derive { name = expr, ... }` | Adds computed columns without dropping existing ones |
| Group / Aggregate | `\|> group keys... aggregate { name = agg, ... }` | See [Aggregates](#aggregates). `bucket(x, step)` as a key rounds down to a multiple of `step`. `aggregate { ... }` without `group` summarizes all rows |
| Distinct | `\|> distinct [by expr, ...]` | Deduplicates rows |
| Order | `\|> order expr [asc\|desc], ...` | Stable multi-key sort |
| Page | `\|> skip n` / `\|> take n` | Offset and limit |
| Project | `\|> select expr` | Scalar expression, table alias, or `OutStruct{ .field = expr, ... }` |
| Set ops | `\|> union [all] rhs`, `\|> intersect rhs`, `\|> except rhs` | Set operations between compatible sequences |
| Batch output | `\|> to_batch` | `ColumnTable`/`Batch` only: returns `data.Batch<Out>!` without allocating Loki row structs |

### Aggregates

| Aggregate | Gives |
|---|---|
| `count()` | rows |
| `count_distinct(x)` | different values |
| `sum(x)`, `avg(x)` | of numbers, or of bools (`sum(ok)` counts them) |
| `min(x)`, `max(x)` | of anything that has an order |
| `stddev(x)`, `variance(x)` | of a sample (n − 1) |
| `median(x)`, `quantile(x, q)` | `q` from 0 to 1, the same for the whole query, so it can't use columns. Between two values: the point on the line between them |
| `corr(x, y)` | Pearson's correlation, −1 to 1 |

They give the same on slices, columnar tables, SQLite and Postgres. Of no rows, the statistics are 0. For statistics over the results of several queries, see [`loki:stats`](stats.md).

### On SQL tables

A query becomes one `SELECT`, written to mean the same as on a slice: `like` heeds case and knows `[a-z]`, text is ordered by its bytes, `floor` and `bucket` round down for negative numbers too, and NULL comes first in `order` and reads as 0, `""` or `false`. Some things don't fit in one `SELECT`: `where`, `join`, `group`, `order` or `distinct` after `skip` or `take`, a second `group`, and `distinct by` together with `group` or `order`. Those are an error of kind `.Invalid`. Collect into a slice and go on from there. Your own functions can't run in the database either.

### Shorthands

- **List comprehension:** `[expr for x in xs]` and `[expr for x in xs if cond]`
- **Function pipe:** `x |> f` desugars to `f(x)`; `x |> f(a, b)` desugars to `f(x, a, b)`.

## Module functions

| Signature | Notes |
|---|---|
| `bool sqlite_available()` | Whether a SQLite3 library could be loaded |
| `DB! open(string path)` | A SQLite file, `":memory:"`, or a URL that names another engine: [Postgres](#postgres) |
| `ColumnTable<T>! column_table(string name, Type row_type)` | Creates a high-frequency columnar table for `type_of(T)` |
| `ColumnTable<T>! load_column_table(string path, Type row_type)` | Loads a delta + LZ4 `.lkc` columnar file saved with `save()` |

## `data.DB`

| Method | Notes |
|---|---|
| `string engine()` | `"sqlite"`, `"postgres"`, or the name of the host's engine |
| `void! exec(string sql)` | Runs raw SQL, also several statements |
| `Stmt! prepare(string sql)` | Prepares a parameterized SQL statement. Parameters are written `?1` for SQLite and `$1` for Postgres |
| `void! create_table(string name, Type row_t)` | `CREATE TABLE IF NOT EXISTS` matching a struct's fields |
| `Table<T>! table(string name, Type row_t)` | Returns a typed table handle (`auto t = try db.table("...", type_of(T))`) |
| `void! begin()`, `void! commit()`, `void! rollback()` | Transaction control |
| `int changes()`, `int last_insert_id()` | Rows changed by the last statement, and the last rowid (Postgres: the last value of a sequence that this connection used) |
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
| `void! insert_many(Any rows)` | Inserts a slice of struct rows: all or none. In a transaction of your own, that decides |
| `int! count()` | Returns `SELECT COUNT(*)` |
| `void! drop()` | `DROP TABLE IF EXISTS` |

## Postgres

```
postgres://user:password@host:5432/database?sslmode=verify-full&timeout=5000
```

Everything but the host can be left out: the user is `postgres`, the port 5432, the database is named like the user. Write special characters in the password as `%` and two hex digits (`@` is `%40`). No library is needed.

| Option | Notes |
|---|---|
| `sslmode` | `verify-full`: encrypted, and the certificate must be right. The default, except for `localhost`, `127.*` and `::1`, where it is `disable`. `require`: encrypted, any certificate |
| `timeout` | ms that a call may wait for the server; without it there is no limit. The connection can't be used after that. Connecting always gives up after 10 s |

- Passwords: SCRAM-SHA-256, MD5, and unencrypted ones only over TLS or on this computer.
- `create_table` makes `BIGINT`, `DOUBLE PRECISION`, `BOOLEAN`, `TEXT` and `BYTEA`. A table with other types works as well: read a `uuid`, `timestamptz` or `jsonb` as a `string`, a `numeric` as a `float` (or a `string`, for all of its digits).
- `"schema.name"` as a table name names a table in a schema. Names are case-sensitive.
- A result is read whole before the first row is given: put a `take` on a query that could give very many.
- `insert_many` sends 1,000 rows at a time without waiting in between.
- Errors have Postgres' code at the end: `duplicate key value violates unique constraint "x" (...) [23505]`. When the connection is lost the kind is `.Closed`: open it again. After an error in a transaction nothing works until `rollback()`.
- One connection does one thing at a time, also when several spawned functions share it. `close()` ends a query that another one is waiting for.
- With a [bastion](../runtime/bastion.md), `allow-net` decides about the host and port.

## Engines of a host

An engine is an `Engine` from `loki/data/sql.odin`: a scheme, a `Dialect` that says how its SQL differs, and procs to connect, run and read. After `loki_data.register_engine(&engine)`, `data.open("scheme://...")` uses it, and tables and queries work as they do for the others. `loki/data/sqlite.odin` and `loki/postgres/postgres.odin` are the examples. An engine has to ask the VM's bastion itself (`vm_allows`, `vm_path`).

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
