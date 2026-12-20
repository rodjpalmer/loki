# Loki language: data & query design

Dec 19, 2026 · design exploration companion to [Loki language design and handover.md](Loki%20language%20design%20and%20handover.md)

> **Implementation status (live):** Stages 1–3 and the core of Stage 4 are now implemented and verified in `loki/query.odin`, `loki/query_compile.odin`, `loki/data/` (`data.odin`, `sqlite.odin`, `column.odin`), and `loki/sdl3/gpu.odin` (`vertex_buffer_bytes` / `update_buffer_bytes`). Row schemas work with value `struct`s (including generic `struct` instantiations like `Pair<A, B>`, ≤ 8B inline packed structs, > 8B flat POD structs, fixed-size arrays `T[N]` embedded inline, sized ints `i8`..`u64`/`f32`, and contiguous byte-backed slices convertible directly via `binary(rows)` / `from_bytes`) as well as reference `class`es (`data.DB`/`Table`/`ColumnTable`/`Batch` handles are `class`es). See [doc/API/data.md](doc/API/data.md) and [examples/data/data_demo.loki](examples/data/data_demo.loki). Remaining optional items: `window` functions, composable `Query<T>` values, DB mutation stages, mutable ECS archetype tables, Arrow C export procs, and Datalog rules.

## State of the art: set theory, SQL, comprehensions, and FP

The field has largely converged on a hybrid:

> **Relational algebra / set theory won the *engine*. Functional pipelines and comprehensions won the *surface syntax*.**

Classic SQL got the math right — relational algebra over sets/multisets lets an optimizer reorder joins, push filters down, pick indexes, and execute vectorized. What aged poorly is SQL's *syntax*: `SELECT` before `FROM`, hard to compose, untyped when embedded in strings, and awkward for recursion.

### Where modern query systems sit today

1. **Language-integrated typed queries** (*LINQ in C#, Ecto in Elixir, Drizzle/Kysely in TS, Quill in Scala*)
   - Typed comprehensions or functional chains in the host language compile down to parameterized SQL.
   - Gives static type checking, refactoring safety, composability, and injection safety while keeping SQL's optimizer.
   - *(Phil Wadler's classic result showed monad comprehensions and relational algebra map closely onto each other, though joins, `GROUP BY`, and windows still benefit from explicit relational operators.)*
2. **Pipe-based SQL successors** (*PRQL, Malloy, GoogleSQL pipe syntax `|>`*)
   - Keeps SQL's full relational semantics while fixing reading order into top-to-bottom dataflow:
     ```text
     from orders
     filter status == "paid"
     aggregate (sum total) by customer_id
     sort -total
     take 10
     ```
   - GoogleSQL adopted `|>` pipe syntax directly inside SQL for this exact reason.
3. **Datalog / logic-relational queries** (*Datomic, Soufflé, CozoDB, Flix*)
   - Grounded in set theory and Horn clauses. Much cleaner than SQL's `WITH RECURSIVE` for graphs, hierarchies, pathfinding, and declarative game-world rules.
   - Tradeoff: less familiar for reporting/aggregation and narrower mainstream tooling.
4. **Incremental / reactive queries** (*Differential Dataflow, Materialize, game ECS queries*)
   - Maintain a live view and recompute only deltas as rows/components change.

### What this means for Loki
- **For persistent data:** use **SQLite via `loki:sqlite`** with parameterized queries — do not reinvent a storage engine or optimizer.
- **For in-memory data (`T[]`, `map[K]V`):** functional pipelines / comprehensions are the sweet spot.
- **For a unified language feature:** a **PRQL/GoogleSQL-style `|>` query pipeline** that works over *both* in-memory collections and SQLite tables (compiling DB queries to parameterized SQL) gives Loki the best of all four worlds — and reuses Loki's existing `==`, `&&`, `||`, `like`, `ilike`, `is`, `.Member` enums, and `T!`.

---

## Suggested superset of modern query syntax

### Design principles
- **Top-to-bottom dataflow** using `|>` (distinct from bitwise OR `|`).
- **One mental model** for in-memory slices, maps, and `loki:sqlite` tables.
- **No string-concatenated SQL:** captured Loki variables automatically become `?` bind parameters when compiled to SQL.
- **Composable by design:** every stage consumes a sequence of rows and produces a sequence of rows — so you don't need separate `WHERE` vs. `HAVING` keywords (`where` works both before and after `aggregate`).
- **Explicit errors:** database queries return `T!`; in-memory queries do not fail unless a user expression raises.
- **Optional sugar:** simple comprehensions desugar straight to the same pipeline.

---

### Core syntax: query pipelines (`from ... |> ...`)

```c
// General shape
from <source> [as <alias>]
|> <stage>
|> <stage>
...
```

#### Suggested stages

| Stage | Syntax | Purpose |
|---|---|---|
| **Source** | `from <expr> [as a]` | Start from a slice (`T[]`), map (`map[K]V`), or typed table (`Table<T>`). |
| **Filter** | `where <bool-expr>` | Keep matching rows. Works before or after `aggregate` (replaces both `WHERE` and `HAVING`). |
| **Join** | `join <src> as b on <cond>` | Inner join (`left join`, `right join`, `full join`, `cross join` as variants). |
| **Derive** | `derive { field = <expr>, ... }` | Add computed columns without dropping existing ones. |
| **Group / Aggregate** | `group <keys> aggregate { name = <agg>, ... }` | Group rows and compute `count()`, `sum()`, `avg()`, `min()`, `max()`. Can also use `aggregate { ... }` without `group` for a single summary row. |
| **Distinct** | `distinct [by <expr>, ...]` | Remove duplicates (set semantics). |
| **Order** | `order <expr> [asc\|desc], ...` | Sort rows (defaults to `asc`). |
| **Slice / Page** | `skip <n>` / `take <n>` | Offset and limit (no SQL dialect quirks). |
| **Project** | `select <expr>` or `select Type{ field = <expr>, ... }` | Shape each output item (single column, existing struct, or projected record). |
| **Set ops** | `union`, `intersect`, `except` | Classic set operations between two compatible pipelines (with `union all` for bag semantics). |
| **Window** *(advanced)* | `derive { rank = row_number() over (partition by a order by b desc) }` | Analytical window functions for leaderboards, running totals, and lags. |
| **Mutations** *(DB / optional)* | `insert <val>`, `update { field = <expr>, ... }`, `delete` | Explicit terminal stages for `Table<T>` sources. |

---

### Worked examples

#### 1. In-memory game query
```c
struct Enemy {
    string name;
    int hp;
    float dist;
    EnemyKind kind;
}

Enemy[] nearby_threats =
    from enemies as e
    |> where e.hp > 0 && e.dist < 12.0 && e.kind != .Friendly
    |> order e.dist asc, e.hp desc
    |> take 5;
```

#### 2. Shorthand comprehension (desugars to `from |> where |> select`)
```c
string[] names = [e.name for e in enemies if e.hp > 0];
int[] doubled  = [x * 2 for x in nums if x % 2 == 0];
```

#### 3. Join, group, aggregate, and project over `loki:sqlite`
```c
// Typed table handle backed by SQLite
Table<Customer> customers = db.table("customers", Customer);
Table<Order>    orders    = db.table("orders", Order);

struct TopBuyer {
    string name;
    int order_count;
    float total;
}

float min_spend = 100.0;

// Compiles to a single parameterized SQL query; min_spend becomes `?`.
TopBuyer[]! top = try
    from customers as c
    |> join orders as o on o.customer_id == c.id
    |> where o.status == .Paid && c.name ilike "a*"
    |> group c.id, c.name
       aggregate {
           order_count = count(),
           total       = sum(o.amount),
       }
    |> where total >= min_spend
    |> order total desc
    |> take 10
    |> select TopBuyer{ .name = c.name, .order_count = order_count, .total = total };
```

#### 4. Set operations (set theory directly)
```c
int[] online_friends =
    (from friends |> select id)
    |> intersect
    (from online_players |> select id);

int[] offline_friends =
    (from friends |> select id)
    |> except
    (from online_players |> select id);
```

#### 5. Reusable composable query fragments
Because pipelines are top-to-bottom values (when representing a `Query<T>`), common filters compose cleanly without string hacking:
```c
Query<Order> paid_orders(Table<Order> orders) {
    return from orders |> where status == .Paid;
}

Order[]! recent = try
    from paid_orders(orders)
    |> where created_at >= cutoff
    |> order created_at desc
    |> take 20;
```

#### 6. Optional companion: recursive / graph queries (Datalog-style)
Classic SQL struggles with transitive closure (`WITH RECURSIVE`). If Loki ever wants declarative graph, hierarchy, or AI rule queries, a small **separate** Datalog-style rule module or block fits far better than forcing recursion into `|>`:

```c
// Sketch only (separate from core pipeline syntax)
rule reachable(int a, int b) {
    edge(a, b);
    reachable(a, mid) && edge(mid, b);
}
```

#### 7. Optional DB mutation stages
```c
try from orders
|> where status == .Draft && created_at < cutoff
|> delete;

try from players
|> where id == player_id
|> update { score = score + delta };
```

---

## Compilation model: in-memory vs. SQLite

| Concern | In-memory (`T[]` / `map[K]V`) | Database (`Table<T>` / `loki:sqlite`) |
|---|---|---|
| **Execution** | Single-pass VM loop / iterators (materialize only at `order`, `group`, `distinct`, `join`) | Compiles AST of the pipeline into a **single parameterized SQL string** |
| **Captured Loki variables** | Read directly from local/closure slots | Emitted as `?` placeholders and bound via `sqlite3_bind_*` (safe from injection) |
| **Arbitrary Loki function calls** | Allowed anywhere in `where` / `select` / `derive` | Rejected at compile time unless mapped to a known SQL function (e.g. `lower`, `upper`, `len`, `abs`, `round`) |
| **`like` / `ilike`** | Existing Loki grapheme glob matcher | Translates simple `*`/`?` globs to SQL `LIKE` (escaping `%`, `_`, `\`) or fails cleanly if unsupported |
| **Errors** | Pure (no `T!` required) | Returns `T!` (`Error` from SQLite prepare/step/decode) |
| **Nulls & optional fields** | Loki's `null` reference semantics | SQL `NULL` maps to `null` (or default/error for non-nullable value fields) |

*(An explicit `collect()` or `local()` stage could optionally switch mid-pipeline from SQL execution to in-memory Loki execution when you want arbitrary Loki functions on filtered DB rows.)*

---

## High-frequency columnar backend (ClickHouse / Arrow architecture)

Apache Arrow does not replace SQL, relational algebra, or `from ... |> ...` — it sits **underneath them**, at the **in-memory layout and interchange layer**. For massive game backends and real-time data visualization, pairing **Loki** on top with a **ClickHouse/Arrow-style Odin columnar engine** underneath plays straight to Odin's strengths (`core:simd`, `core:compress/lz4`, manual arenas/pools, zero GC pauses).

### Where each layer sits

| Layer | Examples | Role in Loki |
|---|---|---|
| **Surface syntax** | `from ... \|> ...`, PRQL, SQL, comprehensions | What the programmer writes |
| **Query plan / semantics** | Relational algebra (filter, join, aggregate, bucket, sort) | What the query means |
| **Execution model** | Row-at-a-time vs. vectorized/SIMD batches | How results are computed |
| **In-memory layout** | **Row (AoS)** vs. **Columnar (SoA / Arrow)** | How data sits in RAM |
| **On-disk / wire format** | SQLite, JSON, `loki:pack` vs. immutable segments, Parquet, Arrow IPC | How data is saved or sent |

### The golden rule: never loop rows in the Loki VM
Loki's stack VM uses refcounted 64-bit `Value` slots. Iterating 10M rows in bytecode will be orders of magnitude slower than Odin.
- **Loki** = declarative query layer (`from ... |> ...`), orchestration (`spawn`), hot reload, and visualization scripting (`sdl:gpu` / `sdl:g3d`).
- **Odin** = the columnar execution engine (tight loops, 64-byte aligned buffers, `core:simd`, direct GPU upload).

### Keep the three workloads distinct behind one query syntax

| Workload | Best layout | Write pattern | Example |
|---|---|---|---|
| **Historical / telemetry (ClickHouse-style)** | **Immutable sorted chunks** (mini-MergeTree) + min/max zone maps + LZ4/delta/dict codecs | Append-heavy, never mutated in place | Combat logs, movement trails, server metrics, frame telemetry, replays, time-series viz |
| **Live simulation (ECS-style)** | **Mutable SoA archetypes** (dense contiguous columns + swap-remove + entity ID indirection) | High-frequency random updates, spawns, despawns | Active entities, physics bodies, positions, velocities, health |
| **Interchange / query batches (Arrow-style)** | **Aligned `RecordBatch`** (typed buffers + validity bitmap + string offsets) | Immutable zero-copy slices | Query results, streaming between `spawn` threads, GPU upload, external DuckDB/Polars/ClickHouse |

So `from ... |> ...` simply drives **four backends** under one syntax: `T[]` (normal AoS objects), `Table<T>` (`loki:sqlite` transactional state), `ColumnTable` (mutable live ECS or immutable historical segments), and `ArrowBatch` (zero-copy query/interchange batches).

### Lean embedded Odin engine design (~1.5k–3k lines)

1. **Compact Arrow-aligned columns (`f32`, `i32`, `i64`, `u16`, `bool` bitset, dict-encoded strings/enums)**
   - 2× less memory bandwidth than Loki's 64-bit scalars, cache-friendly, and matches GPU vertex/instance formats directly.
2. **High-frequency ingestion**
   - Lock-free / double-buffered per-thread write chunks → freeze, sort by primary key (e.g. `(time, entity_id)` or `(region, time)`), compute summary stats, and flush as immutable segments.
3. **ClickHouse's highest-ROI tricks (small in Odin)**
   - **Min/max zone maps** per 4K–64K-row granule to skip entire blocks in nanoseconds on range filters (timestamps, bounding boxes, IDs).
   - **Simple codecs:** delta encoding (timestamps / monotonic IDs), dictionary encoding (enums / event names / tags), RLE, plus `core:compress/lz4` on top.
4. **Vectorized execution with selection vectors**
   - Compile `from ... |> ...` to a small Odin physical plan running on **4K–64K-row batches**.
   - `where` produces a **bitmask / selection index slice** instead of copying columns; `core:simd` accelerates comparisons, sums, mins/maxes, and spatial bounds.
   - Include visualization-friendly aggregates: **time bucketing** (`bucket(time, 1s)`) and **downsampling** (min/max, LTTB) for huge time-series plots.
5. **Killer feature for data visualization: zero-copy to `sdl:gpu`**
   - Skip `query → JSON → heap objects → GPU array`. Upload columnar `f32`/`i32` result buffers **directly into `SDL_GPU` vertex/instance buffers** for scatter plots, heatmaps, replay trails, and live telemetry graphs at 60+ fps.
6. **External interop & storage boundaries**
   - **Arrow C Data Interface** (`ArrowSchema` + `ArrowArray` — just two tiny C structs) enables zero-copy exchange with **DuckDB, Polars, Python, Rust, or ClickHouse/Parquet** if you ever outgrow the embedded engine.
   - **`loki:sqlite`** stays strictly for small transactional state (accounts, configs, saved views, bookmarks).

### Scope reality check
Do not try to rebuild all of ClickHouse (distributed consensus, arbitrary SQL, 50 codecs, complex background merges). A focused embedded engine — **Arrow-aligned chunks + zone maps + LZ4/delta/dict + vectorized `where`/`bucket`/`aggregate`/`top-k` + direct `sdl:gpu` upload** — captures most of the performance and stays maintainable, while the `from ... |> ...` layer lets you plug in real ClickHouse or DuckDB later without rewriting scripts.

---

## Reuse of general-purpose `|>` (optional bonus)

If `|>` enters the lexer for queries, it can also serve as a clean left-to-right **function pipe** in normal Loki code:
```c
string clean = raw |> trim |> lower |> replace("-", "_");
```
*(No special runtime needed — `x |> f(a, b)` simply desugars to `f(x, a, b)`.)*

---

## Open questions & suggested staging

**Open questions:**
- **Result shape:** require a named `struct` for `select` (matches Loki's static nominal structs cleanly) or add lightweight anonymous record types (`{ string name; float total }`)?
- **Generics dependency:** `Table<T>` and `Query<T>` pair naturally with lightweight generics (see [Loki language todo.md](Loki%20language%20todo.md)). Should pipelines wait for generics, or start with built-in compiler support like `T[]` and `map[K]V`?
- **Set vs. bag semantics:** should `union` / `intersect` / `except` deduplicate by default (SQL/set-theory standard) with `union all` for keeping duplicates?
- **Empty `order` / `skip` / `take`:** keep SQL's `NULL` ordering explicit (`nulls first` / `nulls last`)?
- **Column types vs. Loki scalars:** expose compact column types (`f32`, `i32`, `u16`, `dict`) explicitly in column schemas while keeping Loki script expressions in 64-bit `int`/`float`?
- **Live ECS vs. historical segments:** build the immutable append-only telemetry store first (closest to ClickHouse), or mutable SoA archetypes first (closest to live game simulation)?
- **How much SQL translation:** support single-table + `join` + `group`/`aggregate` first, and defer `window` functions and composable `Query<T>` fragments?

**Suggested staging (updated status):**
1. **Stage 1 (done):** `loki:sqlite` inside `loki:data` with dynamic `core:dynlib` loading (`sqlite3.dll` → Windows `winsqlite3.dll`), parameterized raw SQL + `T!`, and built-in `sort(slice[, cmp])`.
2. **Stage 2 (done):** `loki/data/column.odin` with Arrow-aligned `Col_Segment` / `Batch<T>`, 4,096-row min/max zone maps, delta + LZ4 persistence (`.lkc`), vectorized `where`/`join`/`derive`/`group`/`bucket`/`aggregate`/`distinct`/`order`/`skip`/`take`/`select`/`to_batch`, LTTB downsampling, and `pack_f32` → `gpu.vertex_buffer_bytes`.
3. **Stage 3 (done):** `|>` pipe operator + `from ... |> ...` query pipelines + `[expr for x in xs if cond]` comprehensions dispatching over `T[]`, `data.ColumnTable<T>`, `data.Batch<T>`, and `data.Table<T>` (compiled to parameterized SQLite).
4. **Stage 4 (partial):** `join`/`left join`, `derive`, `group`/`aggregate`, `distinct`, `union`/`intersect`/`except` are done; Arrow C Data Interface structs are defined (runtime C export/import procs still optional).
5. **Stage 5 (optional future):** `window` functions, composable `Query<T>` values, DB mutation stages, compact per-column storage overrides via struct field `@tag` annotations (`f32`/`i32`/`u16`/`u8` — `@tag` syntax & reflection are now live), mutable ECS archetype tables, and/or a tiny Datalog rule solver module.
