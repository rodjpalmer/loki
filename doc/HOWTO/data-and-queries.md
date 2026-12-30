# HOWTO — Data and Queries

Keep rows somewhere, ask questions about them, and work with the numbers that come back. The full lists are in [API — `loki:data`](../API/data/data.md) and [API — `loki:stats`](../API/data/stats.md). A complete program is [`examples/data/queries/latency.loki`](../../examples/data/queries/latency.loki).

## Where to keep the rows

| | for |
|---|---|
| a slice, `T[]` | what fits in memory and belongs to the program |
| `data.Table<T>` in SQLite | what has to survive, in one file |
| `data.Table<T>` in Postgres | what several programs or computers share |
| `data.ColumnTable<T>` | very many rows that only get added: measurements, logs |

The query is the same for all of them. Only the source changes, and with a table the result can be an error, so it needs a `try` or `catch`.

```c
import "loki:data";

struct Sale { int day; string item; float price; }
struct Best { string item; int sold; float usual; }

void! main() {
    data.DB db = try data.open(":memory:");      // or "sales.db", or "postgres://user:password@host/shop"
    defer db.close();
    try db.create_table("sales", type_of(Sale));
    auto sales = try db.table("sales", type_of(Sale));
    try sales.insert_many([Sale{1, "tea", 2.5}, Sale{1, "cake", 4.0}, Sale{2, "tea", 3.5}, Sale{3, "tea", 2.5}]);

    int since = 1;
    Best[] best = try from sales as s
        |> where s.day >= since
        |> group s.item aggregate { sold = count(), usual = median(s.price) }
        |> order sold desc
        |> select Best{s.item, sold, usual};
    for (Best b : best) print(b.item, b.sold, b.usual);
}
```

`since` is sent to the database as a parameter, never pasted into the SQL.

**A name in a query means the column first.** In `where s.day == day`, `day` is the column again, so the condition is always true. Give the variable another name.

## Passwords

A Postgres address has a password in it. Keep it out of the script: take it from the environment (`sys.env("DATABASE_URL")`) or an argument. A failed connection never shows it.

To any computer but this one, the connection is encrypted and the server's certificate is checked. For a server that made its own certificate add `?sslmode=require`: encrypted, but without knowing who is at the other end.

## Several changes, or none

`insert_many` adds all of its rows or none. For more than that:

```c
import "loki:data";
struct Account { int id; float money; }

void! pay(data.DB db, int from_, int to, float sum) {
    try db.begin();
    _pay(db, from_, to, sum) catch (e) {
        db.rollback() catch (e2) {};
        return error("the payment failed", e);
    };
    try db.commit();
}
void! _pay(data.DB db, int from_, int to, float sum) {
    data.Stmt s = try db.prepare("UPDATE accounts SET money = money + ?1 WHERE id = ?2");   // Postgres: $1 and $2
    defer s.close();
    try s.bind_float(1, -sum); try s.bind_int(2, from_); try s.step();
    try s.reset();
    try s.bind_float(1, sum); try s.bind_int(2, to); try s.step();
}
void! main() {
    data.DB db = try data.open(":memory:");
    try db.create_table("accounts", type_of(Account));
    auto accounts = try db.table("accounts", type_of(Account));
    try accounts.insert_many([Account{1, 100.0}, Account{2, 0.0}]);
    try pay(db, 1, 2, 30.0);
    print(try from accounts as a |> order a.id |> select a.money);
}
```

## Statistics

Per group, inside the query: `stddev(x)`, `variance(x)`, `median(x)`, `quantile(x, 0.99)`, `corr(x, y)` and `count_distinct(x)`, next to `count`, `sum`, `avg`, `min` and `max`. They give the same numbers on every kind of table.

Over the numbers that a query gave: `loki:stats`.

```c
import "loki:stats";

struct Reading { int minute; float celsius; }

void main() {
    Reading[] all;
    for (int m : 0..60) all.push(Reading{m, 20.0 + m * 0.1 + (m == 33 ? 9.0 : 0.0)});
    float[] minutes = from all as r |> select r.minute * 1.0;
    float[] celsius = from all as r |> select r.celsius;
    print(stats.describe(celsius));
    stats.Line trend = stats.fit(minutes, celsius);
    print(format("rises {:.2f} degrees an hour", trend.slope * 60.0));
    for (int i, float z : stats.zscores(celsius)) if (z > 3.0) print("odd at minute", i);
}
```

## Across queries

Sometimes the values never are in one place: a file per day, a table per customer, a worker per part. The mean of the means is wrong when the parts differ in size, and the median of the medians nearly always. Make a `stats.Summary` of each part and merge those:

```c
import "loki:stats";

void main() {
    float[][] days = [[1.0, 2.0, 3.0], [10.0], [4.0, 5.0]];
    stats.Summary week = stats.Summary{};
    for (float[] day : days) week.merge(stats.summarize(day));
    print(week.count, week.mean, week.max, week.stddev());
    print(week.quantile(0.5));     // within 1%
}
```

A summary stays small however many values it has seen, and can be sent from a spawned function.
