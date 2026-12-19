# API — `loki:net`

TCP clients and servers. A connection is an `io.BinaryIO`, so `io.text`, `loki:json` and `loki:pack` work over it as they do on a file.

How to use it: [HOWTO — networking](../HOWTO/networking.md). Source of truth: [`loki/net/net.odin`](../../loki/net/net.odin).

```c
import "loki:net";
```

## Functions

| Signature | Notes |
|---|---|
| `Connection! connect(string host, int port)` | Connects to a server (`host` is a name, IPv4, or IPv6 address). Gives up after 10 seconds |
| `Listener! listen(string address, int port)` | Starts a server (`"localhost"` for local only, `""` for all IPv4 interfaces; port `0` picks a free port) |

## `net.Connection`

| Field | Description |
|---|---|
| `string address`, `int port` | The other side |
| `int timeout` | How long `read` and `write` may wait, in milliseconds. `0` (default) is no limit |

| Method | Description |
|---|---|
| `binary! read(int count)` | What has arrived, up to `count` bytes (max 64 KB/call). Waits if nothing has. Empty at clean EOF |
| `void! write(binary data)` | Sends all of `data` |
| `bool ready(int ms)` | Would `read` return at once? Waits up to `ms` (`0` polls, negative waits indefinitely) |
| `void! finish()` | Half-closes the send side; you can still read |
| `void close()` | Closes the connection for every copy. Closing twice is safe |

## `net.Listener`

| Field | Description |
|---|---|
| `string address`, `int port` | Where it listens (`port` is the assigned port if you passed `0`) |

| Method | Description |
|---|---|
| `Connection! accept()` | Waits for the next client |
| `bool ready(int ms)` | Would `accept` return at once? |
| `void close()` | Stops listening. Connections already accepted stay open |

## Errors

Failures return `Error` with `ErrorKind`: `.Unreachable` (refused / no route), `.NotFound` (unknown host), `.Timeout`, `.Closed`, `.Exists` (port in use), `.Invalid`, or `.Failed`. Normal EOF from the peer is not an error (`read` returns an empty `binary`).

## Notes

- **Threads.** Connections and listeners can be sent to a spawned function; every copy refers to the same underlying socket handle, and `close()` from one thread wakes another waiting on it.
- **Closing.** Always close connections/listeners when done; `loki_net.shutdown()` closes any remaining sockets when the host exits.
- **Not included yet.** No TLS and no UDP (TCP stream only).
