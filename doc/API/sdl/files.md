# API — `sdl:files`

Simple calls for whole files of text. For streams, bytes and providers, see [`loki:fs`](../sys/fs.md). Spawned functions may use these. Source of truth: [`loki/sdl3/files.odin`](../../../loki/sdl3/files.odin).

```c
import "sdl:files";
```

Call these with the module's name in front: `try files.read_text("a.txt")`. Paths can use `/` on every platform.

| Signature | Notes |
|---|---|
| `bool exists(string path)` | |
| `bool is_dir(string path)` | |
| `int! size(string path)` | bytes |
| `int! modified(string path)` | seconds since 1970 |
| `string! read_text(string path)` | UTF-8 validated (`.Invalid` if not UTF-8) |
| `void! write_text(string path, string text)` | replaces the file |
| `string[]! list(string dir)` | names in a folder, sorted |
| `string[]! find(string dir, string pattern)` | names matching `"*.png"`, sorted |
| `void! make_dir(string path)` | makes missing parent folders too |
| `void! remove(string path)` | a file, or an empty folder |
| `void! rename(string from, string to)` | |
| `void! copy(string from, string to)` | |
| `string! save_dir(string org, string app)` | this user's folder for saves and settings; ends with a separator |
| `string base_dir()` | the folder the program runs from; ends with a separator |
