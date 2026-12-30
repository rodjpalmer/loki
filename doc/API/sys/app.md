# API — `loki:app`

The files of a program, in three places: what comes with it, what it saves, and the rest of the computer. Source of truth: `APP_MODULE` in [`loki/fs/app.odin`](../../../loki/fs/app.odin) and [`loki/mount.odin`](../../../loki/mount.odin).

How to use it: [HOWTO — file IO](../../HOWTO/file-io.md#the-files-of-a-program).

```c
import "loki:app";

Texture hero = try load_texture(app.assets.path("hero.png"));
try app.state.write_text("save.json", json.encode(game));
```

| | What | Where |
|---|---|---|
| `app.assets` | images, sounds, levels, fonts. Can only be read | the folder `assets` next to the script |
| `app.state` | settings, high scores, databases | the folder `state` next to the script |
| `app.system` | everything else on the computer | plain paths, as everywhere |

In [a bundle](../runtime/fenrir.md) the assets are in the file, the state is in a folder of the user, and `app.system` is `.Denied` unless the user allows it: except for [files that the user names or picks](../runtime/fenrir.md#files-of-the-user), or if it [asks for `system`](../runtime/fenrir.md#asking-for-more). In an executable of [`loki-tp`](../runtime/loki_tp.md#assets-state-and-metatoml) the assets are in the file and the state is in that same folder of the user, but nothing is denied.

## Functions

All three are an `app.Files`:

| Method | Notes |
|---|---|
| `string path(string name)` | a path for anything that takes one: `load_texture`, `load_font`, `load_gltf`, `audio.load_midi`, `data.open`... |
| `bool exists(string name)` | a file or a folder |
| `binary! read(string name)`, `string! read_text(string name)` | the whole file. `.Invalid` if the text isn't UTF-8 |
| `void! write(string name, binary data)`, `void! write_text(string name, string text)` | replaces the whole file, and makes the folders it is in |
| `void! remove(string name)` | a file, or an empty folder |
| `string[]! list(string pattern = "*")` | sorted names that match: `list("levels/*.txt")` gives `"levels/1.txt"`..., which the other methods take. Folders end with `/`. The pattern is for the last part only |
| `fs.LocalPath! open(string name = "")` | a file or folder for [`loki:fs`](fs.md). `app.state.open()` makes the folder if it isn't there yet |

## Names

- `/` goes down into folders, on every system.
- `assets` and `state` can't be left: `..` stops at the top, and a link or a name like `C:` gives `.Denied`.
- Assets are found by their exact name. `Hero.PNG` for a file `hero.png` gives `.NotFound` on Windows too, because it would on Linux.
- `path` gives something like `assets:/hero.png`. Only Loki knows such a path, so other programs and SQL (`ATTACH`) can't use it.
- An SQLite database in `assets` is opened for reading only.
- A model in `assets` can only name images and buffers that are in there too, also by their exact names.

## State

`state` is made when the program first writes to it, or calls `app.state.open()`. If there is a folder `assets/skeleton`, `state` begins as a copy of that, when the program first uses it: put default settings or a filled database there. What the user has is never replaced later.

## In the Bastion

A [bundle](../runtime/fenrir.md) has its assets and state, whatever the rules. A script or folder that runs with a `-bastion:` option, and a VM that a script makes with [`loki:vm`](../runtime/vm.md), has none, and using them gives `.NotFound`. `app.system` follows the rules of the [bastion](../runtime/bastion.md), like all other paths.
