# API — Serialization

`loki:json` and `loki:pack` turn any value into data and back, guided by its type. The data is the same on every platform. Source of truth: `JSON_MODULE` and `PACK_MODULE` in [`loki/serial.odin`](../../../loki/serial.odin).

How to use it: [HOWTO — file IO](../../HOWTO/file-io.md).

## `loki:json`

JSON text.

```c
import "loki:json";
```

| Signature | Notes |
|---|---|
| `string encode(Any v)` | on one line |
| `string encode_pretty(Any v)` | indented, for people |
| `Any! decode(string text, Type t)` | `t` is the type to make, as in `type_of(Player)`. `null`: whatever is there. Cast result: `Player(try json.decode(...))` |
| `void! write(io.BinaryIO to, Any v)` | one value into a stream |
| `Any! read(io.BinaryIO from, Type t)` | one value from the rest of a stream |

## `loki:pack`

Compact binary data, in the standard MessagePack format.

```c
import "loki:pack";
```

| Signature | Notes |
|---|---|
| `binary encode(Any v)` | plain MessagePack |
| `Any! decode(binary data, Type t)` | as in `loki:json` |
| `void! write(io.BinaryIO to, Any v)` | puts the length in front (4 bytes, big-endian), so any number of values can follow each other |
| `Any! read(io.BinaryIO from, Type t)` | the next value that `write` made; returns `.End` when the stream ended cleanly |

`pack.max_size` is the longest value `pack.read` accepts, in bytes. It starts at 268435456 (256 MB) and you can change it.

## Notes

- Bad input returns an `Error` (`.Invalid`, `.End`, etc.), never a runtime error. Encoding something that can't be saved, such as an object that contains itself, is a runtime error.
- Fields and enum members are saved by name. On loading, unknown fields are ignored and missing ones keep their default.
- Field tags on `class` and `struct` are honored by both `loki:json` and `loki:pack`: `@skip` omits the field from encoding and decoding, and `@rename("wire_name")` uses `wire_name` as the serialized key.
- A `class` or `struct` held in an interface or `Any` is saved with its name as `"$type"`, and comes back as that type. Decoding `null` is allowed for `class`es and rejected for value `struct`s.
- A number that doesn't fit the type asked for (`128` for an `i8`, `-1` for a `u64`, `1.5` for an `int`) is an `.Invalid` error, never wrapped or cut off. With `null` as the type, a whole number too big for an `int` becomes a `float`.
- With `null` as the type, objects become `json.Object` (`map[string]Any`) and lists `json.Array` (`Any[]`). `loki:pack` has the same two.
