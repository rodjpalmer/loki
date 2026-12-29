# API — `loki:io`

Streams of bytes, and text on top of them. Source of truth: `IO_MODULE` in [`loki/io.odin`](../../../loki/io.odin).

```c
import "loki:io";
```

## `io.BinaryIO`

The interface for anything that moves bytes. `fs.File`, `net.Connection`, `sys.StdStream`, and `io.MemoryIO` implement these members, and any struct of yours that does works with everything here.

| Member | Notes |
|---|---|
| `binary! read(int count)` | up to `count` bytes. Empty only at the end |
| `void! write(binary data)` | all of `data`, after what was written before |
| `void close()` | |

There is no seeking: streams are read and written in order.

## `io.StringIO`

UTF-8 text over a `BinaryIO`. Make one with `io.text(base)`.

| Member | Notes |
|---|---|
| `bool at_end()` | is there nothing left to read? Waits for data if the stream does |
| `string! read_line()` | the next line, without its line ending (`\n` or `\r\n`); `.End` if none left |
| `string! read_all()` | everything that is left (`""` at the end) |
| `void! write(string text)` | |
| `void! write_line(string text)` | adds `\n` |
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
| `binary! read_all(BinaryIO from)` | everything left in a stream |
| `int! stream(BinaryIO from, BinaryIO to, int bufsiz = 0)` | copies the rest of one stream into another, up to `bufsiz` bytes at a time, and returns how many it were. Without `bufsiz` it picks a good one, see [below](#the-size-of-the-buffer). Closes neither |
| `void! copy(BinaryIO from, BinaryIO to)` | `stream`, if you don't need the number |
| `int bufsiz_for(int bytes)` | a buffer size for a stream of about that many bytes: 4 KB to `MAX_BUFSIZ` |
| `int next_bufsiz(int size, int got)` | the size for the next read after one of `size` gave `got` bytes, for a loop of your own |
| `const int BUFSIZ`, `MAX_BUFSIZ` | 64 KB, where `stream` starts, and 1 MB, where it stops growing |
| `binary join(binary[] parts)` | all of them, one after the other |
| `int find_byte(binary b, int value, int from)` | the index of a byte at or after `from`, or -1 |

## The Size of the Buffer

`stream` starts with 64 KB and doubles that as long as every read fills it, up to 1 MB. A file copies about four times as fast with 1 MB as with 64 KB, and 35 times as fast as with 4 KB. A socket gives at most 64 KB at a time, so it stays there.

Give a size yourself to limit memory when many streams run side by side (`bufsiz_for(expected)`), or when the other side wants pieces of a certain size. A piece is never larger than `bufsiz`, but it can be smaller: `read` gives what there is.
