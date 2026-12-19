# API — `loki:io`

Streams of bytes, and text on top of them. Source of truth: `IO_MODULE` in [`loki/io.odin`](../../loki/io.odin).

```c
import "loki:io";
```

## `io.BinaryIO`

The interface for anything that moves bytes. `fs.File`, `net.Connection` and `io.MemoryIO` have these members, and any struct of yours that does works with everything here.

| Member | Notes |
|---|---|
| `string error` | about the last call: `""` if it worked |
| `binary read(int count)` | up to `count` bytes. Empty only at the end, or on an error |
| `void write(binary data)` | all of `data`, after what was written before |
| `void close()` | |

There is no seeking: streams are read and written in order.

## `io.StringIO`

UTF-8 text over a `BinaryIO`. Make one with `io.text(base)`.

| Member | Notes |
|---|---|
| `string error` | about the last call: `""` if it worked |
| `bool at_end()` | is there nothing left to read? Waits for data if the stream does |
| `string read_line()` | the next line, without its line ending (`\n` or `\r\n`) |
| `string read_all()` | everything that is left |
| `void write(string text)` | |
| `void write_line(string text)` | adds `\n` |
| `void close()` | closes the stream under it |

It reads ahead, so once you read through it, don't read from the stream under it directly.

## `io.MemoryIO`

A `BinaryIO` in memory: `read` takes from the front what `write` added. Make one with `io.memory(data)`. Besides the `BinaryIO` members it has:

| Member | Notes |
|---|---|
| `binary contents()` | what hasn't been read yet, without taking it |

## Functions

| Signature | Notes |
|---|---|
| `StringIO text(BinaryIO base)` | text over a stream |
| `MemoryIO memory(binary data)` | a stream holding `data`. Start empty with `binary("")` |
| `binary read_all(BinaryIO from)` | everything left in a stream. Check `from.error` afterwards |
| `bool copy(BinaryIO from, BinaryIO to)` | copies the rest of one stream into another. False on an error in either |
| `binary join(binary[] parts)` | all of them, one after the other |
| `int find_byte(binary b, int value, int from)` | the index of a byte at or after `from`, or -1 |
