# API — `loki:fs`

Files and folders behind two interfaces, `fs.Path` and `fs.File`. Code that takes an `fs.Path` works with any provider: local folders, a network protocol, or a virtual filesystem.

How to use it: [HOWTO — file IO](../../HOWTO/file-io.md). Source of truth: `MODULE` in [`loki/fs/fs.odin`](../../../loki/fs/fs.odin).

```c
import "loki:fs";
```

For the files of your own program, `loki:app` is easier: see [app.md](app.md).

## Functions

| Signature | Notes |
|---|---|
| `LocalPath! local(string path)` | a local file or folder, as an `fs.Path`. Returns `.NotFound` if it doesn't exist |
| `ZipPath! zip(string path, bool writable = false)` | opens an existing `.zip`/`.pak` archive on disk as an `fs.Path` (read-only by default; pass `true` to allow `mkdir`/`rmdir`/`create`/`write`/`delete`) |
| `ZipPath! zip_create(string path)` | creates a new empty writable `.zip` archive on disk and returns its root `ZipPath` |
| `ZipPath! zip_bytes(binary data)` | opens an in-memory `.zip` archive from bytes (read-only `ZipPath`) |

Both `LocalPath`/`LocalFile` and `ZipPath`/`ZipFile` implement `fs.Path` and `fs.File`, so asset-loading code written against `fs.Path` works identically on local folders, `.zip`/`.pak` files, and in-memory zip blobs.

## `fs.Path`

| Field | Notes |
|---|---|
| `PathType type` | `fs.PathType.File` or `fs.PathType.Directory` |
| `string name` | its own name, without the folder |

| Method | Notes |
|---|---|
| `Path[]! list(string pattern)` | on a folder: entries matching a pattern such as `"*.png"`, sorted. `""` or `"*"` for all |
| `Path! mkdir(string name)` | the new folder, or the one already there |
| `Path! rmdir(string name)` | removes an empty folder. Returns the folder it was in |
| `File! create(string name, string mode)` | makes the file if it's missing, and opens it |
| `File! open(string mode)` | on a file: opens it |

## `fs.File`

An `io.BinaryIO`: it deals in bytes. For text, wrap it with `io.text(file)`, see [`loki:io`](io.md).

| Field | Notes |
|---|---|
| `PathType type`, `string name` | as above |

| Method | Notes |
|---|---|
| `binary! read(int count)` | the next `count` bytes: fewer at the end of the file, then empty |
| `void! write(binary data)` | writes `data` |
| `void close()` | |
| `void! delete()` | deletes the file |

`mode` is any combination of `r` (read), `w` (write/delete; first write replaces contents), and `a` (append). Names passed to `mkdir`, `rmdir`, and `create` must be single names (no separators or `".."`).

Errors use `ErrorKind`: `.NotFound`, `.Exists`, `.Denied`, `.Invalid`, `.Closed`, or `.Failed`.
