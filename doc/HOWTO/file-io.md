# HOWTO — File IO

For whole text files, use `sdl:files`. For bytes, large files, or code that should also work on other kinds of storage, use `loki:fs`. To save your structs, use `loki:json` or `loki:pack`.

The calls are in [API — `sdl:files`](../API/sdl_files.md), [API — `loki:fs`](../API/fs.md), [API — `loki:io`](../API/io.md) and [API — serialization](../API/serial.md). Each example is a whole script. Run it with `loki name.loki`.

## Whole Text Files

```c
import "sdl:files";

void main() {
    if (!files.write_text("notes.txt", "first line\nsecond line\n")) {
        print("can't write:", sdl_error());
        return;
    }
    if (files.exists("notes.txt")) print(files.read_text("notes.txt"));
    files.remove("notes.txt");
}
```

Put saved games and settings in `files.save_dir("MyStudio", "MyGame")`, a folder the player can always write to.

## Line by Line

A file from `loki:fs` is a stream of bytes. `io.text` turns it into lines. Reading this way doesn't load the whole file at once.

```c
import "loki:fs";
import "loki:io";

void main() {
    fs.Path dir = fs.local(".");
    fs.File f = dir.create("log.txt", "rw");        // r: read, w: write and delete
    if (f == null) {
        print("can't create it:", dir.error);
        return;
    }
    io.StringIO t = io.text(f);
    t.write_line("started");
    t.write_line("finished");

    while (!t.at_end()) print("line:", t.read_line());
    if (t.error != "") print("can't read it:", t.error);
    f.delete();
}
```

Files never stop the script. A call that should return a file or folder returns `null` instead, and `error` on the object you called says why.

## Folders

```c
import "loki:fs";

void show(fs.Path dir, string indent) {
    for (fs.Path p : dir.list("*")) {
        print(indent + p.name);
        if (p.type == .Directory) show(p, indent + "  ");
    }
}

void main() {
    fs.Path dir = fs.local("examples");             // null if it doesn't exist
    if (dir != null) show(dir, "");
}
```

## Saving a Struct

```c
import "loki:json";
import "sdl:files";

struct GameState {
    int score;
    float x, y;
    string[] items;
}

bool save(GameState s) { return files.write_text("save.json", json.encode_pretty(s)); }

// null if there is no usable save
GameState load() {
    json.Result r = json.decode(files.read_text("save.json"), type_of(GameState));
    if (r.error != "") {
        print("can't load:", r.error);
        return null;
    }
    return GameState(r.value);
}

void main() {
    save(GameState{.score = 120, .x = 3.5, .items = ["key", "torch"]});
    GameState s = load();
    if (s != null) print(s.score, s.items);
    files.remove("save.json");
}
```

Nothing has to be declared on the struct. You can add fields later: old saves still load, and the new fields get their defaults.

## Bytes

`loki:pack` makes smaller files than JSON. It writes to any stream, and one file can hold many values.

```c
import "loki:fs";
import "loki:pack";

struct Score { string name; int points; }

void main() {
    fs.File f = fs.local(".").create("scores.bin", "rw");
    if (f == null) return;
    pack.write(f, Score{"ann", 300});
    pack.write(f, Score{"bob", 250});

    pack.Result r = pack.read(f, type_of(Score));
    while (!r.at_end && r.error == "") {
        Score s = Score(r.value);
        print(s.name, s.points);
        r = pack.read(f, type_of(Score));
    }
    if (r.error != "") print("damaged file:", r.error);
    f.delete();
}
```
