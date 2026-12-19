# API — `sdl:files`

Simple calls for whole files of text. For streams, bytes and providers, see [`loki:fs`](fs.md). Spawned functions may use these. Source of truth: [`loki/sdl3/files.odin`](../../loki/sdl3/files.odin).

```c
import "sdl:files";
```

Call these with the module's name in front: `files.read_text("a.txt")`. Paths can use `/` on every platform.

| Signature | Notes |
|---|---|
| `bool exists(string path)` | |
| `bool is_dir(string path)` | |
| `int size(string path)` | bytes, -1 if it doesn't exist |
| `int modified(string path)` | seconds since 1970, 0 if it doesn't exist |
| `string read_text(string path)` | `""` if it can't be read |
| `bool write_text(string path, string text)` | replaces the file |
| `string[] list(string dir)` | names in a folder, sorted |
| `string[] find(string dir, string pattern)` | names matching `"*.png"`, sorted |
| `bool make_dir(string path)` | makes missing parent folders too |
| `bool remove(string path)` | a file, or an empty folder |
| `bool rename(string from, string to)` | |
| `bool copy(string from, string to)` | |
| `string save_dir(string org, string app)` | this user's folder for saves and settings; ends with a separator |
| `string base_dir()` | the folder the program runs from; ends with a separator |

Calls that return `bool` give false on failure.
