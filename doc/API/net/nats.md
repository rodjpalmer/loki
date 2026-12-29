# API — `loki:nats`

NATS Core pub/sub, queue-group, and request-reply client built on [`loki:net`](net.md) (TCP + TLS 1.3). Zero extra DLLs; thread-safe. Source of truth: [`loki/net/nats.odin`](../../../loki/net/nats.odin).

```c
import "loki:nats";

void! main() {
    nats.Client c = try nats.connect("127.0.0.1", 4222);
    defer c.close();
    int sid = try c.subscribe("game.events");
    try c.publish_text("game.events", "boss_spawned");
    nats.Message m = try c.next_message(2000);
    print(m.subject, m.text());
}
```

## Types
- `nats.Message`: `string subject`, `int sid`, `string reply`, `binary data`, `string text()`
- `nats.Client`: `string server_info`, `bool closed`

## Functions & Methods

| Signature | Notes |
|---|---|
| `Client! connect(string host = "127.0.0.1", int port = 4222, string token = "", string user = "", string pass = "", bool tls = false, bool insecure = false, int timeout_ms = 5000)` | reads server `INFO`, sends `CONNECT`, flushes with `PING`/`PONG` |
| `void! publish(string subject, binary payload, string reply = "")` | publish binary payload |
| `void! publish_text(string subject, string text, string reply = "")` | publish UTF-8 text |
| `int! subscribe(string subject, string queue_group = "")` | subscribe (returns subscription `sid`) |
| `void! unsubscribe(int sid, int max_msgs = 0)` | unsubscribe immediately or after `max_msgs` |
| `Message! next_message(int timeout_ms = 0)` | waits for next message (auto-replies `PONG` to server `PING`) |
| `Message! request(string subject, binary payload, int timeout_ms = 5000)` | request-reply using an auto-generated `_INBOX.<uuid>` |
| `void! flush(int timeout_ms = 5000)` | `PING`/`PONG` round-trip barrier |
| `bool ready(int ms = 0)` | whether a buffered or socket message is ready |
| `void close()` | closes the connection |
