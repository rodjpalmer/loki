# HOWTO — File IO

For the assets of a program and what it saves, use `loki:app`. For other whole text files, use `sdl:files`. For bytes, large files, or code that should also work on other kinds of storage, use `loki:fs`. To save your structs, use `loki:json` or `loki:pack`, and `loki:toml` for settings that people edit. To give the program away, see [give your program away](give-it-away.md).

The calls are in [API — `sdl:files`](../API/sdl/files.md), [API — `loki:fs`](../API/sys/fs.md), [API — `loki:io`](../API/sys/io.md) and [API — serialization](../API/sys/serial.md). Each example is a whole script. Run it with `loki name.loki`.

## The Files of a Program

Put images, sounds and levels in a folder `assets` next to the script, and let `loki:app` find them. It works from whatever folder the program is started, and `app.state` is a place to save things:

```c
import "loki:app";
import "loki:json";

struct Settings { int volume; string name; }

Settings! read_settings() {
    if (!app.state.exists("settings.json")) return Settings{.volume = 8};
    return Settings(try json.decode(try app.state.read_text("settings.json"), type_of(Settings)));
}

void! main() {
    for (string level : try app.assets.list("levels/*.txt")) print(level, try app.assets.read_text(level));
    Settings s = try read_settings();
    s.volume += 1;
    try app.state.write_text("settings.json", json.encode_pretty(s));
}
```

- Whatever takes a path takes `app.assets.path("hero.png")`: `load_texture`, `load_font`, `audio.load`, `data.open`.
- Files that `state` should begin with go in `assets/skeleton`.
- `app.system` has the same calls for other files, such as one that the user names on the command line.

The rest is in [API — `loki:app`](../API/sys/app.md).

## Whole Text Files

```c
import "sdl:files";

void! main() {
    try files.write_text("notes.txt", "first line\nsecond line\n");
    if (files.exists("notes.txt")) print(try files.read_text("notes.txt"));
    try files.remove("notes.txt");
}
```

Put saved games and settings in `files.save_dir("MyStudio", "MyGame")`, a folder the player can always write to. A program that you want to give away as a [bundle](give-it-away.md) uses `app.state` instead, or `std:game/saves`, which works for both.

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

## Settings and Saved Games

For a game, `std:game/saves` does it in a line each: it finds the folder that the system has for such files, or that a bundle may use, and a missing or damaged file never stops the game.

```c
import "std:game/saves";

struct Settings { int music, sound; }
class Game { int level; float x, y; string[] items; }

void main() {
    saves.Store store = saves.store("My Studio", "My Game");
    Settings now = store.load("settings", Settings{.music = 8, .sound = 8});    // the first time: these
    now.music = 5;
    if (!store.save("settings", now)) print("not saved:", store.problem);

    // Slots are only names
    store.save("slot1", Game{.level = 3, .x = 10, .items = ["key"]});
    for (string slot : store.names("slot")) print(slot, "level", store.load(slot, Game{}).level);

    // The ten best
    saves.Scores best = store.load("best", saves.scores(10));
    int place = best.add(1250, "ANNA");
    if (place >= 0) { store.save("best", best); print("place", place + 1); }
    for (int i, saves.Score s : best.all) print(i + 1, s.name, s.value);
}
```

- A new version of the game can have more settings: what an old file lacks comes from the value you pass to `load`.
- For times the lowest is the best: `saves.scores(5, true)`.
- Save when something was reached or changed, not in every frame.

The rest of this page does it by hand, with your own files and folders.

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

## Settings that people edit

JSON has no comments and is easy to get wrong by hand. For a file that the user is meant to edit, use `loki:toml`. It works the same way:

```c
import "loki:toml";
import "sdl:files";

struct Settings { string title; int width, height; bool fullscreen; }

Settings! read_settings() {
    return Settings(try toml.decode(try files.read_text("settings.toml"), type_of(Settings)));
}
```

```toml
title = "Critter"
width = 1280            # comments are fine
height = 720
```

A mistake in the file is an error with its line: `expected a value: text goes in quotes (line 1)`. Don't write such a file back with `toml.encode`, as the comments would be gone.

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

It picks the size of its buffer itself. How, and when to give one: [`loki:io`](../API/sys/io.md#the-size-of-the-buffer).
