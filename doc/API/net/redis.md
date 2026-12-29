# API — `loki:redis`

Redis / Valkey / Dragonfly RESP2 client (KV, lists, pub/sub, and Redis Streams `XADD`/`XREAD`) built on [`loki:net`](net.md) (TCP + TLS 1.3). Zero extra DLLs; thread-safe. Source of truth: [`loki/net/redis.odin`](../../../loki/net/redis.odin).

```c
import "loki:redis";

void! main() {
    redis.Client r = try redis.connect("127.0.0.1", 6379);
    defer r.close();
    try r.set("hero", "Aria", 60);
    print(try r.get("hero"));
    string id = try r.xadd("events", {"type": "spawn", "zone": "forest"});
    print("stream id:", id);
}
```

## Types
- `redis.ReplyKind`: `Simple`, `Bulk`, `Int`, `Array`, `Null`
- `redis.Reply`: `ReplyKind kind`, `string str`, `binary data`, `int num`, `Reply[] items`, `bool is_null()`
- `redis.PubSubMessage`: `string channel`, `string payload`
- `redis.StreamEntry`: `string id`, `map[string]string fields`

## Connection & Raw Commands

| Signature | Notes |
|---|---|
| `Client! connect(string host = "127.0.0.1", int port = 6379, string password = "", int db = 0, bool tls = false, bool insecure = false, int timeout_ms = 5000)` | connects over TCP or TLS; optionally runs `AUTH` and `SELECT` |
| `Reply! cmd(string[] args)` | send any RESP2 command and decode the reply (`-ERR` returns `Error(.Failed)`) |
| `void close()` | closes the connection |

## Key-Value, Lists, Pub/Sub & Streams

| Method | Notes |
|---|---|
| `string! ping(string msg = "")` | `PING` |
| `string! get(string key)`, `string! get_or(string key, string fallback = "")` | `GET` (`get` returns `.NotFound` on missing key) |
| `void! set(string key, string val, int ex_sec = 0)` | `SET` with optional `EX` TTL in seconds |
| `int! del(string key)`, `int! incr(string key)`, `int! incr_by(string key, int delta)`, `bool! expire(string key, int seconds)` | common key ops |
| `int! lpush(key, val)`, `int! rpush(key, val)`, `string! lpop(key)`, `string! rpop(key)`, `int! llen(key)` | Redis list job queues |
| `int! publish(string channel, string message)`, `void! subscribe(string channel)`, `void! unsubscribe(string channel)`, `PubSubMessage! next_pubsub(int timeout_ms = 0)` | Pub/Sub |
| `string! xadd(string stream, map[string]string fields, string id = "*")` | append entry to a Redis Stream |
| `StreamEntry[]! xread(string stream, string last_id = "0", int count = 10, int block_ms = 0)` | read entries from a Redis Stream |
