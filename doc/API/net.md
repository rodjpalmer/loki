# API — `loki:net`

TCP clients and servers. A connection is an `io.BinaryIO`, so `io.text`, `loki:json` and `loki:pack` work over it as they do on a file.

How to use it: [HOWTO — networking](../HOWTO/networking.md).

```c
import "loki:net";
```

## Functions

| Signature | Notes |
|---|---|
| `Connection connect(string host, int port)` | Connects to a server. `host` is a name or an IPv4 or IPv6 address. Gives up after 10 seconds. |
| `Listener listen(string address, int port)` | Starts a server. `"localhost"` accepts connections from this computer only, `""` from any computer that can reach this one (IPv4). Port `0` picks a free port. |

Neither returns `null`. If it failed, `error` on the result says why.

## `net.Connection`

| Field | Description |
|---|---|
| `string error` | What went wrong in the last call on this object, `""` if nothing. |
| `string address`, `int port` | The other side. |
| `int timeout` | How long `read` and `write` may wait, in milliseconds. `0`, the default, is no limit. |

| Method | Description |
|---|---|
| `binary read(int count)` | What has arrived, up to `count` bytes and at most 64 KB a call. Waits if nothing has. Empty at the end, or on an error. |
| `void write(binary data)` | Sends all of `data`. Waits while the other side is too slow to take it. |
| `bool ready(int ms)` | Would `read` return at once? Waits up to `ms` for that; `0` only looks, and a negative number waits without limit. Also true at the end and after an error, since `read` doesn't wait then either. |
| `void finish()` | Nothing more to write. The other side reads to the end; you can still read. |
| `void close()` | Closes the connection, for every copy of it. Closing twice is fine. |

## `net.Listener`

| Field | Description |
|---|---|
| `string error` | As above. |
| `string address`, `int port` | Where it listens. `port` is the real one if you asked for `0`. |

| Method | Description |
|---|---|
| `Connection accept()` | The next client. Waits for one. `null` once the listener is closed, or on an error. |
| `bool ready(int ms)` | Would `accept` return at once? Waits as above. |
| `void close()` | Stops listening. Connections already accepted stay open. |

`handle`, on both, is the library's own. Leave it alone.

## Errors

Network trouble never stops the script. These are the texts you are most likely to meet:

| `error` | Meaning |
|---|---|
| `connection refused` | The computer answered, but nothing listens on that port. Windows takes about 2 seconds to say so. |
| `unknown host` | No address found for that name. |
| `can't reach the host` | No route to it. |
| `timed out` | `connect`: no answer in 10 seconds. `read`, `write`: `timeout` ran out. |
| `connection lost` | The other side disappeared without closing, or you wrote to a side that has closed. |
| `closed` | This side closed it. |
| `the port is in use` | `listen`: another program has it. |

After a `read` times out, the connection still works. After a `write` does, part of the data may have been sent, so close it.

The other side closing normally is not an error: `read` gives an empty `binary` and `error` is `""`.

## Notes

- **Threads.** Connections and listeners can be sent to a spawned function, as its state or through a `MessageQueue`. Every copy is the same connection. `close()` in one thread ends a wait in another, with the error `closed`.
- **Closing.** Close what you open. Dropping the last reference doesn't close a connection, and the other side keeps waiting. The runner closes whatever is left when the program ends, even if a spawned function is still waiting.
- **Streams, not messages.** TCP delivers bytes in order but doesn't keep your writes apart: one `read` can return half of a `write`, or two of them. `pack.write`/`pack.read` and lines of text handle this for you.
- **Not included.** Data isn't encrypted (no TLS), and there is no UDP.

## Hosts

```odin
import loki_net "loki/net"

vm := loki.vm_create()
defer loki.vm_destroy(vm)
loki_net.register(vm)         // before vm_load; the runner does this
defer loki_net.shutdown()     // must run before vm_destroy
```

`vm_destroy` waits for spawned functions, and `shutdown` ends the ones waiting on a socket. It closes the connections of every VM in the process. It needs no SDL.
