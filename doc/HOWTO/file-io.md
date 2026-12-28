# HOWTO — File IO

For whole text files, use `sdl:files`. For bytes, large files, or code that should also work on other kinds of storage, use `loki:fs`. To save your structs, use `loki:json` or `loki:pack`.

The calls are in [API — `sdl:files`](../API/sdl_files.md), [API — `loki:fs`](../API/fs.md), [API — `loki:io`](../API/io.md) and [API — serialization](../API/serial.md). Each example is a whole script. Run it with `loki name.loki`.

## Whole Text Files

```c
import "sdl:files";

void! main() {
    try files.write_text("notes.txt", "first line\nsecond line\n");
    if (files.exists("notes.txt")) print(try files.read_text("notes.txt"));
    try files.remove("notes.txt");
}
```

Put saved games and settings in `files.save_dir("MyStudio", "MyGame")`, a folder the player can always write to.

Most of these calls can fail, so they return a `T!`. `try` passes the error on to the caller, and an error that leaves `main` is printed. To deal with it yourself, use `catch`: `string s = files.read_text("notes.txt") catch "";`.

## Line by Line

A file from `loki:fs` is a stream of bytes. `io.text` turns it into lines. Reading this way doesn't load the whole file at once.

```c
import "loki:fs";
import "loki:io";

void! main() {
    fs.Path dir = try fs.local(".");
    fs.File f = dir.create("log.txt", "rw") catch (e) {      // r: read, w: write and delete
        print("can't create it:", e.message);
        return;
    };
    io.StringIO t = io.text(f);
    try t.write_line("started");
    try t.write_line("finished");

    while (!t.at_end()) print("line:", try t.read_line());
    try f.delete();
}
```

In the `catch` block, `e.message` says what went wrong, and `e.kind` is something to test for, such as `.NotFound` or `.Denied`.

## Folders

```c
import "loki:fs";

void! show(fs.Path dir, string indent) {
    for (fs.Path p : try dir.list("*")) {
        print(indent + p.name);
        if (p.type == .Directory) try show(p, indent + "  ");
    }
}

void! main() {
    try show(try fs.local("examples"), "");         // .NotFound if it doesn't exist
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

void! save(GameState s) { try files.write_text("save.json", json.encode_pretty(s)); }

GameState! load() {
    string text = try files.read_text("save.json");
    return GameState(try json.decode(text, type_of(GameState)));
}

void! main() {
    try save(GameState{.score = 120, .x = 3.5, .items = ["key", "torch"]});
    GameState s = load() catch (e) {
        print("can't load:", e.message);            // no file, or a damaged one
        return;
    };
    print(s.score, s.items);
    try files.remove("save.json");
}
```

Nothing has to be declared on the struct. You can add fields later: old saves still load, and the new fields get their defaults.

## Bytes

`loki:pack` makes smaller files than JSON. It writes to any stream, and one file can hold many values.

```c
import "loki:fs";
import "loki:pack";

struct Score { string name; int points; }

void! main() {
    fs.Path dir = try fs.local(".");
    fs.File f = try dir.create("scores.bin", "rw");
    try pack.write(f, Score{"ann", 300});
    try pack.write(f, Score{"bob", 250});

    while (true) {
        Any v = pack.read(f, type_of(Score)) catch (e) {
            if (e.kind != .End) print("damaged file:", e.message);
            break;                                  // .End: there are no more
        };
        Score s = Score(v);
        print(s.name, s.points);
    }
    try f.delete();
}
```

## Copying

`io.stream` moves the rest of one stream into another, whatever they are, without holding it all in memory. This copies a file. With a connection from [`loki:net`](networking.md) on one side it is a download or an upload:

```c
import "loki:fs";
import "loki:io";

void! main() {
    fs.Path dir = try fs.local(".");
    fs.File made = try dir.create("a.txt", "w");
    try made.write(binary("hello"));

    fs.File from = try (try fs.local("a.txt")).open("r");
    fs.File to = try dir.create("b.txt", "w");
    print(try io.stream(from, to), "bytes");        // 5 bytes
    from.close();
    to.close();
    try made.delete();
    try to.delete();
}
```

It picks the size of its buffer itself. How, and when to give one: [`loki:io`](../API/io.md#the-size-of-the-buffer).
