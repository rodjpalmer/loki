# API — Serialization

`loki:json` and `loki:pack` turn any value into data and back, guided by its type. The data is the same on every platform. Source of truth: `JSON_MODULE` and `PACK_MODULE` in [`loki/serial.odin`](../../loki/serial.odin).

How to use it: [HOWTO — file IO](../HOWTO/file-io.md).

## `loki:json`

JSON text.

```c
import "loki:json";
```

| Signature | Notes |
|---|---|
| `string encode(Any v)` | on one line |
| `string encode_pretty(Any v)` | indented, for people |
| `Result decode(string text, Type t)` | `t` is the type to make, as in `type_of(Player)`. `null`: whatever is there |
| `bool write(io.BinaryIO to, Any v)` | one value into a stream. False on an error: see `to.error` |
| `Result read(io.BinaryIO from, Type t)` | one value from the rest of a stream |

| `json.Result` | Notes |
|---|---|
| `Any value` | cast it to your type: `Player(r.value)` |
| `string error` | `""` if it worked, otherwise what is wrong and where |

## `loki:pack`

Compact binary data, in the standard MessagePack format.

```c
import "loki:pack";
```

| Signature | Notes |
|---|---|
| `binary encode(Any v)` | plain MessagePack |
| `Result decode(binary data, Type t)` | as in `loki:json` |
| `bool write(io.BinaryIO to, Any v)` | puts the length in front (4 bytes, highest first), so any number of values can follow each other |
| `Result read(io.BinaryIO from, Type t)` | the next value that `write` made |

| `pack.Result` | Notes |
|---|---|
| `Any value`, `string error` | as in `json.Result` |
| `bool at_end` | `read`: the stream ended, there was no other value |

`pack.max_size` is the longest value `pack.read` accepts, in bytes. It starts at 268435456 (256 MB) and you can change it.

## Notes

- Bad input gives a `Result` with an `error`, never a runtime error. Encoding something that can't be saved, such as an object that contains itself, is a runtime error.
- Fields and enum members are saved by name. On loading, unknown fields are ignored and missing ones keep their default.
- A struct held in an interface or `Any` is saved with its name as `"$type"`, and comes back as that struct.
- With `null` as the type, objects become `json.Object` (`map[string]Any`) and lists `json.Array` (`Any[]`). `loki:pack` has the same two.
