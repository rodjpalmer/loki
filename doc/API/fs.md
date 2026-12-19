# API — `loki:fs`

Files and folders behind two interfaces, `fs.Path` and `fs.File`. Code that takes an `fs.Path` works with any provider: local folders, a network protocol, or a virtual filesystem.

How to use it: [HOWTO — file IO](../HOWTO/file-io.md). Source of truth: `MODULE` in [`loki/fs/fs.odin`](../../loki/fs/fs.odin).

```c
import "loki:fs";
```

## Functions

| Signature | Notes |
|---|---|
| `LocalPath local(string path)` | a local file or folder, as an `fs.Path`. **null if it doesn't exist** |

## `fs.Path`

| Field | Notes |
|---|---|
| `PathType type` | `fs.PathType.File` or `fs.PathType.Directory` |
| `string name` | its own name, without the folder |
| `string error` | what went wrong in the last call on this object, `""` if nothing |

| Method | Notes |
|---|---|
| `Path[] list(string pattern)` | on a folder: entries matching a pattern such as `"*.png"`, sorted. `""` or `"*"` for all |
| `Path mkdir(string name)` | the new folder, or the one already there |
| `Path rmdir(string name)` | removes an empty folder. Returns the folder it was in |
| `File create(string name, string mode)` | makes the file if it's missing, and opens it. An existing file keeps its contents |
| `File open(string mode)` | on a file: opens it |

Calls that return a path or a file return `null` when they fail; `list` returns an empty slice. `error` says why.

## `fs.File`

An `io.BinaryIO`: it deals in bytes. For text, wrap it with `io.text(file)`, see [`loki:io`](io.md).

| Field | Notes |
|---|---|
| `PathType type`, `string name`, `string error` | as above |

| Method | Notes |
|---|---|
| `binary read(int count)` | the next `count` bytes: fewer at the end of the file, then empty |
| `void write(binary data)` | the first call replaces the contents, later calls continue |
| `void close()` | no more reading or writing |
| `void delete()` | deletes the file |

## Modes

A mode combines these letters. Opening never changes the file.

| Letter | Allows |
|---|---|
| `r` | `read` |
| `w` | `write`, `delete` |
| `a` | `write`, always at the end of the file |

## Notes

- Names are single names. Separators, `..` and characters Windows can't store are refused.
- A provider is any two structs with these members. Nothing has to be declared.
