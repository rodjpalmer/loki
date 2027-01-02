# Loki

A small, statically typed scripting language for games, data visualisation and experimental hacking, written in Odin.

- **C syntax**: `int x = 5;`, `for (;;)`, `while`, `if/else`, `?:`, `++`, `+=`, classes, structs, enums, `alias`, `//` and `/* */`
- **`spawn`**: run a function on its own thread, fork-style, and talk to it through a locked `MessageQueue`, like goroutines and channels
- **Values and references**: a `struct` is a value and is never null, a `class` is a shared reference. Sized numbers (`u8`, `f32`, ...) and `T[N]` arrays pack into plain bytes, ready for a GPU or a socket.
- **Generics**: `Pool<T>`, `Pair<A, B>`, `first(xs)`, compiled once per type, with no cost at runtime
- **Errors you can't miss**: a function that can fail returns `T!`, and the caller handles it with `try` or `catch`
- **Functions as values**: function pointers, bound-method delegates, capturing lambdas, and function fields that let classes reuse behaviour without wrapper methods
- **Queries**: `from enemies as e |> where e.hp > 0 |> order e.dist |> take 5`, over slices, SQLite and Postgres tables, and columnar tables; with statistics (`median`, `quantile`, `corr`...)
- **`match` with string matching**: values, ranges, guards, and glob patterns with captures (`case like "give * to *" (item, who):`)
- **Duck-typed interfaces**: a class or struct (or a string or slice, for `int len`) satisfies an interface just by having the members. There is no `implements`.
- **Strings and arrays are slices**: every one carries its length (`s.len`), and slicing (`a[1:3]`) never copies.
- **Refcounted memory**: strings, slices, maps and class instances are refcounted objects, each freed the moment its last reference disappears. A cycle collector reclaims reference cycles.
- **SDL3 library**: windows, input, 2D drawing, textures and sound for scripts, with hot reload on save (`loki/sdl3`)
- **Batteries included**: files and zip archives, TCP and TLS, HTTP, WebSockets, JSON, SQLite, Postgres, statistics, dates, regular expressions, a synthesizer, a widget toolkit, and more (see [More modules](#more-modules))
- **Runners and compilers**: `loki` for games, tools, servers, tests and a REPL (SDL3 is only loaded by scripts that use it), `loki -bundle` for one file with a program and its assets, which runs locked ([bundles](doc/API/runtime/fenrir.md)), and `loki-tp` to transpile Loki into standalone Odin compiled with LLVM ([`loki-tp`](doc/API/runtime/loki_tp.md))
- **Bytecode + numeric JIT**: source compiles to a compact stack-machine bytecode with static types resolved up front, and on x86-64 numeric functions are JIT-compiled to native machine code automatically (see [JIT](doc/JIT.md))

```c
interface Shape { float area(); }

struct Circle { float r;    float area() { return 3.14159 * r * r; } }
struct Rect   { float w, h; float area() { return w * h; } }

int frames = 0;              // a global

void update() {
    frames++;
    Shape[] shapes = [Circle{2}, Rect{3, 4}];
    float total = 0;
    for (Shape s : shapes) total += s.area();
    print("frame", frames, "total area", total);
}                            // shapes and what it holds are freed here
```

---

## Status

Loki is developed on Windows, where all the programs build with Odin and SDL 3.4. The regression suite (`bench/tests/run.sh`) and the headless examples run, and every app and example passes `loki -check`.

Some parts are less proven:

- **3D** runs on Windows with an AMD GPU; other GPUs, and loading glTF files, still need checking.
- **Linux and macOS** have a build script, but the platform-specific code has been type-checked rather than run.

## Layout

```
loki/               the package (import it from your game)
  sdl3/           optional SDL3 library for scripts (package loki_sdl3)
  lexer.odin      tokens
  parser.odin     AST + recursive-descent parser
  value.odin      types, values, refcounting, cycle collector, interface checks
  program.odin    bytecode format, Program, Func
  compiler.odin   type checker + bytecode emitter (one pass over the AST)
  generator.odin  functions with yield, as objects that remember where they are
  query.odin      query plans, and running them over slices
  query_compile.odin  compiles from ... |> ... queries
  map.odin        insertion-ordered hash maps
  spawn.odin      spawn, worker threads, MessageQueue and message encoding
  module.odin     import: module loading, paths, collections
  asm/            loki:asm, x86-64 assembler, W^X JIT runner, and ELF64/PE64 emitter (package loki_asm)
  audio/          loki:audio, dynamic music handler & synthesizer: analog, FM, wavetables, strings, winds, percussion, motors, weather, voices, grains (package loki_audio)
  csg/            loki:csg, solids that are cut, joined and collided with, and TrenchBroom maps (package loki_csg)
  ui/             loki:ui, loki:themes, loki:ui_themes, loki:ui_sdl — pluggable widget library, draw plugins & 2D/3D/GPU renderers (package loki_ui)
  fs/             loki:fs, files and folders behind interfaces, and loki:app (package loki_fs)
  mount.odin      assets and state, the two folders of a program
  net/            loki:net (TCP, TLS), loki:http, loki:nats, loki:redis, loki:mqtt (package loki_net)
  data/           loki:data, SQL and columnar tables (package loki_data)
  postgres/       Postgres as an engine of loki:data (package loki_postgres)
  sys/            loki:sys, arguments, environment, standard streams, subprocesses (package loki_sys)
  term/           loki:term, colours, keys and widgets in a terminal (package loki_term)
  time/           loki:time, dates, times and time zones (package loki_time)
  markdown/       loki:markdown (package loki_markdown)
  repl/           the interactive prompt (package loki_repl)
  io.odin         loki:io, byte streams (BinaryIO) and text over them (StringIO)
  reflect.odin    type_of, Type and TypeField: types as values
  serial.odin     loki:json and loki:pack (MessagePack)
  toml.odin       loki:toml, and meta.toml: which script a folder stands for
  math_mod.odin   loki:math; also stats_mod.odin, texture_mod.odin, uuid.odin, compress.odin, encode.odin, regex.odin and
                  argparse.odin, one built-in module each
  vector.odin     loki:vector, with vector.loki: shapes, their tree, and pixels from them
  tokens.odin     loki:tokens, a tokenizer for other small languages
  format.odin     the layout that loki -format gives to scripts
  match.odin      glob matcher behind like / ilike
  jit.odin        x86-64 numeric JIT compiler for pure-compute VM functions (see doc/JIT.md)
  bundle.odin     reads and writes .fenrir bundles: the scripts and assets of a program in a zip file
  vm.odin         the interpreter loop
  api.odin        host API, hot reload, stdlib, disassembler
std/              the std collection: strings, slices, path, set, queue... and in folders life, art, game, earth, ui, audio, 2d, 3d
doc/JIT.md        how the x86-64 numeric JIT works and what it compiles
doc/API/          every module's calls, one page each
doc/HOWTO/        guides with complete example scripts
apps/daft/    a voxel sandbox to dig and build in, with day and night, rain and snow, whose blocks can wear any texture set of std:art/shiny; nine worlds are saved where you left them
apps/atlas/    a map of the world to drag and zoom: streets, hills or from space, finding places, pins that stay, walks from GPX files with their heights, and what was seen works without a network
apps/geofetch/ pieces of the real world for your games, for any place: heights, land cover, water, roads, buildings, names, climate, rock and plants, in files that need no network
apps/dungeon/  Emberdeep, a first-person dungeon: six floors from a seed, five weapons, monsters as billboards, a king at the end, and a bot that plays it in the tests
apps/heist/    a small game of sneaking: an opening, talks and guards as scripts that wait (std:coro)
apps/loderunner/  a Lode Runner style game (three levels, digging, guards; every picture and sound is generated)
apps/midi/     a player for MIDI files on instruments that are all computed: the notes roll by, with mute, solo, volume and another instrument for each channel, speed, transposing, karaoke, playlists, and saving as a WAV
apps/explorer/  explore the world, flying, on foot, by car or by boat (`X` changes): random biomes with their own plants, animals and villages, real places with the trees and animals that live there, four worlds made of noise, streamed by spawned functions: lakes, lava, neon, about thirty generated materials, mirrors, shadows and weather, and a land for each of the 33 texture sets of std:art/shiny, with water, lava and neon that move, and plants of its own: cacti, palms, corals, giant mushrooms, crystals; and a neon city of avenues, parks and towers; with halls, gates, arches and ruins carved by loki:csg to fly through; and real places, as apps/geofetch fetched them: the Zugspitze with its towns, lakes and lifts comes with it
apps/platformer/  a 2D platformer with shooting: four levels as text, enemies, platforms that move, a tune for each level, title and pause, and tests that play each level to its end
apps/roguelike/  The Crown Below: eight floors from a seed, turns, eight kinds of monsters, a saved game, music from the seed, and a bot that plays it in the tests
apps/solitaire/  Klondike with cards, felt and card backs drawn by the program: dragging, undo and redo, hints, auto-complete, statistics and a game that is still there the next day
apps/speed/   an anti-gravity racing game in 3D: banked track, computer pilots, weapons, laps, best times, shadows and bloom, while the sun goes down
apps/tracker/ a music tracker with eight tracks, all presets and effects of loki:audio, and saving
examples/2d/sdl/     SDL3 dodge game with a title, a pause and a list of the best, and the smallest SDL host to copy when embedding
examples/lang/hello/    a console script (main) with a local module and std imports
examples/data/files/   lists, writes and deletes files through loki:fs
examples/net/chat/    a chat server and its clients, over loki:net
examples/data/saving/  saves a game as JSON and as binary, and loads it back
examples/lang/types/   one save and load for every type, through type_of
examples/cli/term/     argument parsing, colours and widgets in a terminal, and the themes of std:ui/tui
examples/ui/cells/   Snake and falling blocks on a grid of letters, the same in a terminal and in a window
examples/ui/forms/   a form for the fields of a struct, in the terminal and in a window
examples/data/queries/    SQL and columnar tables, queries over them, and statistics
examples/net/mqtt_data/  stores JSON messages from MQTT in a columnar table
examples/3d/csg/     a TrenchBroom level to walk through, with a monument of joined and cut solids
examples/2d/shiny/   every generated texture of std:art/shiny as a picture, a tile and an endless plane; water, lava, neon and others move
examples/2d/texture_genes/   random textures from three numbers each: choose parents, and breed them
examples/3d/flora/   random plants from three numbers each: choose parents, breed them, and sow a meadow of them
examples/3d/buildings/ random buildings of 32 cultures: breed them, move one round the world, found a town
examples/3d/biome/ a random world to walk through, with its land, plants, animals, town and weather, from a code of 48 letters
examples/3d/effects/ a street at night: normal and glow maps, wet ground that reflects, rain, snow, sparks, bloom
examples/runtime/plugins/  scripts that run in their own VMs, with one that breaks
examples/lang/generators/  primes without end, permutations, the lines of a file, and a sort to watch, with yield
examples/games/pathfinding/  A* with the queues, sets and signals of std
examples/cli/words/    counts words in the files that you name, also as a locked bundle
examples/runtime/permissions/  a bundle that asks the user before it goes online, and works without
examples/runtime/sandbox/  mods that are locked into a folder with a policy
examples/2d/sprites/  monsters, ships and items as pixel art that std:art/sprites makes up from seeds
examples/games/procgen/  rooms, caves and mines that std:game/procgen makes up from seeds, and what is scattered in them
examples/games/nav/  rats that find you in a dark dungeon: std:game/nav
examples/audio/gm/      the 128 instruments and the drums of General MIDI, to click through and play
examples/audio/sfx/     every sound of std:audio/sfx and variations of each, to click through
examples/2d/fonts/    the letters of std:art/font, and what weight, width, slant and outline do to them
examples/2d/particles/  every kind of std:2d/particles2d, over and over, and as a trail behind the mouse
examples/lang/asm/     x86-64 JIT assembly, SSE2 floating point, and standalone ELF64/PE64 demo (asm.loki)
examples/audio/synth/   a tune from tracker patterns with a playable keyboard; FM and strings; physical percussion; an effects rack; motors, weather and voices
examples/ui/widgets/      pluggable widget demos: 2D showcase + custom draw plugin (ui_demo.loki) and 3D HUD/GPU/diegetic panel (ui_3d_demo.loki)
examples/3d/scenes/      a 3D scene: g3d meshes and lights, a custom shader, HUD, gamepad, sound
examples/3d/sky/     day and night, seasons and weather over an island, with a key for each
bench/            tests (tests/), speed of every implementation compared (latest.md), and which features work in which (features.md)
bin/              what the build makes: the programs, and on Windows the SDL3 DLLs
tools/loki/       the runner: runs any script, with SDL3 and hot reload for games, and makes and runs bundles
tools/loki-tp/    Loki-to-Odin transpiler + LLVM native compiler (see doc/API/runtime/loki_tp.md)
tools/shaders/    compile GLSL to SPIR-V for sdl:gpu
tools/vscode-loki/  VS Code extension: highlighting, editing support, snippets
```

Scripts use the `.loki` extension. Build the runners once, from the repository root (the SDL3, SDL3_image and SDL3_ttf libraries are needed, see below):

```sh
build.bat                 # Windows: builds loki and loki-tp in bin, and copies the SDL3 DLLs there from your Odin install
bin\loki apps\loderunner
bin\loki examples\3d
bin\loki examples\synth

./build.sh                # Linux / macOS: builds bin/loki and bin/loki-tp
bin/loki apps/loderunner
```

All three are built with `-o:speed`. Extra arguments go to `odin build`, so `build.bat -debug` works. Another `-o:` doesn't, because Odin refuses the same flag twice.

The examples below write `loki` for `bin/loki`: put `bin` on your PATH to do the same.

To check a build, run the regression tests with `uv run --python 3.15 --no-project bench test`; `bench help` lists the feature check, the benchmarks and the fuzzer (see [bench/README.md](bench/README.md)).

On Windows, scripts that use SDL3 need `SDL3.dll`, `SDL3_image.dll` and `SDL3_ttf.dll` next to `loki.exe`, which `build.bat` takes care of (it asks `odin root` where Odin is installed). Other scripts run without them. On Linux and macOS the runner itself needs SDL3; `./build.sh -define:LOKI_SDL=false` builds one without, for a server.

```sh
loki examples/2d/sdl
```

`loki -init critter` starts a new program: it makes the folder `critter` with a script that runs, a `meta.toml` and `assets`. With `-game` the script opens a window.

`loki critter` runs the script of a folder: `critter/critter.loki`, or what `main` says in its `meta.toml` ([folders](doc/API/runtime/runner.md#folders)). `loki -bundle` and `loki-tp` take a folder too, and `loki -bastion critter` runs it locked, as its bundle would run.

The runner looks at what the script defines. A script with `bool frame(float dt)` is a game: `init()` runs first if it exists, then `frame` runs every frame until it returns false, then `shutdown()` if it exists. Saving the script or any file it imports reloads it. A script with `main()` runs once, like a program, and an `int` result is the exit code. Any of these may return an error (`void! main()`, `bool! frame(float dt)`): from `main` it is printed and the exit code is 1, and in a game it is handled like a runtime error.

Options go before the script, and anything after it reaches the script through `sys.args()`:

| Option | |
|---|---|
| `-fps:N` | at most N frames a second (default: vsync) |
| `-tick:N` | call the script's `tick()` N times a second (default 60) |
| `-collection:name=dir` | add an import collection |
| `-init` | make the folder of a new program; `-init -game` makes one with a window |
| `-bundle` | make a `.fenrir` file of the script or folder; `-o:FILE` names it |
| `-ask` | ask again what a bundle may do, instead of remembering it |
| `-state:DIR` | the folder for `app.state` of `loki:app` |
| `-check` | compile only, report errors and the files used |
| `-format`, `-format:check` | give scripts, or all in a folder, the [standard layout](doc/API/runtime/runner.md#layout), or only name those that don't have it |
| `-test` | run the script's `test "..." { ... }` blocks; the exit code is 1 if any fail |
| `-i` or `-repl` | start the interactive prompt, after running the script if there is one |
| `-jit`, `-no-jit` | run functions that only compute with numbers as native code (the default), or interpret everything: see [JIT](doc/JIT.md) |
| `-dis:function` | print a function's bytecode, and whether the JIT compiles it (or why not) |

The runner finds `std` in `./std`, next to the executable, or one folder above it.

**SDL3 only when it is used.** A script gets the SDL3 library if it defines `frame()`, imports `sdl:*`, `loki:audio` or `loki:ui_sdl`, or calls the 2D API (`window_open`, `load_font`...). Any other script runs without its DLLs, and may use names such as `clear` or `Event` itself.

**Without a script** `loki` starts the prompt, where `:help` lists the commands; `loki -i script.loki` runs the script first and keeps its state. A `#!` first line in a script is skipped.

**`loki -bundle critter`** makes `critter.fenrir`: a program with everything it imports and its `assets`, in one file that anybody with `loki` can run on any system. It runs locked: it can read its assets and save its own state, and use the files that the user names, picks or drops, and nothing else of the computer. If its `meta.toml` asks for more, such as a server or the clipboard, `loki` asks the user before it starts. See [bundles](doc/API/runtime/fenrir.md) and [how to give a program away](doc/HOWTO/give-it-away.md).

**`loki-tp`** transpiles a Loki script (and its local/`std:` imports) into a single Odin source file and compiles it with `odin build -o:speed` (LLVM). It handles the whole language, every module, and programs with a window; the folder `assets` is packed in, and `meta.toml` gives it a name, version and icon; `-test` builds the test blocks. See [`doc/API/runtime/loki_tp.md`](doc/API/runtime/loki_tp.md).

**Frame rate and ticks.** Without a cap, frames follow the display through vsync. With `-fps:N`, or `set_fps(N)` from the script, the runner turns vsync off and paces frames itself with `SDL_DelayPrecise`, which sleeps and then spins the last stretch, so frames land within a fraction of a millisecond. If the script defines `void tick()`, the runner calls it at a fixed rate, 60 a second unless `-tick:N` or `set_tick_rate(N)` says otherwise, however fast frames come. A slow frame runs the ticks it owes. After a stall of more than 8 ticks the backlog is dropped rather than run in a burst. Put game logic in `tick()` and drawing in `frame(dt)`; `tick_alpha()` says how far the frame is between two ticks, for drawing smooth motion. The runner gives scripts these globals:

```c
void  set_fps(int fps);        // 0: back to vsync
void  set_tick_rate(int hz);
float tick_alpha();            // 0..1
int   ticks();                 // tick() calls so far
float fps();                   // measured
```

To see how a program of your own runs scripts, look at `examples/2d/sdl`: the same dodge game as above, through a small host with hot reload.

```sh
odin run examples/2d/sdl
```

---

## Language

### Types

| Type | Kind | Default value |
|---|---|---|
| `MessageQueue` | one end of a channel to a spawned function | `null` |
| `Any` | interface satisfied by every value | `null` |
| `Type` | a type as a value, see Types as values | `null` |
| `int` / `i64`, `i8`, `i16`, `i32` | signed integers (64/8/16/32-bit; `int` = `i64`) | `0` |
| `u8`, `u16`, `u32`, `u64` | unsigned integers (8/16/32/64-bit) | `0` |
| `float` / `f64`, `f32` | IEEE-754 floats (64/32-bit; `float` = `f64`) | `0.0` |
| `bool` | | `false` |
| `string` | immutable UTF-8, refcounted view; `for (string ch : s)` gives characters, `s.len`/`s[i]` are bytes | `""` |
| `binary` | immutable bytes, refcounted view; `b.len`, `b[i]`, `b[1:3]` | empty |
| `rune` | a Unicode code point (`'é'`) | `0` |
| `T[]` | refcounted array, held through a view (contiguous raw bytes for POD structs, POD `T[N]`, and narrow/unsigned scalars) | empty |
| `T[N]` | fixed-size value array (`f32[4]`, `u8[16]`, `f32[4][4]`; embeds inline in POD structs, ≤ 8B inline in `Value`, structural `==`) | `N` zeroed elements |
| `map[K]V` | refcounted, insertion-ordered hash map | empty |
| `class` | refcounted heap reference (nullable, identity `==`; supports generics `Pool<T>`) | `null` |
| `struct` | value type (inline ≤ 8B / flat POD / CoW, structural `==`, never `null`, map-key eligible; supports generics `Pair<A, B>`) | zeroed fields |
| `interface` | reference to anything that satisfies it (supports generics `Getter<T>`) | `null` |
| `T!` | function return only: a `T` or an `Error`, see Errors | |
| `void` | function return only | |

`int` converts to `float` implicitly; untyped numeric literals adapt and range-check to any sized integer or float type. Everything else needs an explicit conversion: `i8(x)`..`u64(x)`, `f32(x)`, `f64(x)`, `int(f)`, `float(i)`, `bool(i)`, `string(anything)`, `binary(s_or_pod_or_slice)`, `T[](any_val)`. Use `sizeof(T)` for packed POD byte size and `from_bytes(type_of(T), bin)` to unpack raw bytes.

### Declarations

```c
int a = 1;
float b;                 // zero value
const int MAX = 5;       // read-only, as a local or a global
auto c = "inferred";     // type from the initialiser
Node n = null;

int add(int x, int y = 1) { return x + y; }   // add(2) is 3: trailing parameters can have defaults
extern float rand();     // implemented by the host, see vm_bind

int high_score = 0;      // top level: a global
```

Functions and types can be used before their declaration. Globals are initialised in source order when the script loads. Integers can be written `0xFF`, `0b1010` and `1_000_000`, and text between backticks is taken literally, over as many lines as you like.

### Errors

A function that can fail returns `T!`: either a `T` or an `Error`. The caller has to say what happens on failure:

```c
int! read_port(string text) {
    int p = try parse_int(text);              // try: pass the error on to my caller
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;
}

int port = read_port(raw) catch 8080;          // catch: use this instead
int other = read_port(raw) catch (e) {         // or handle it, and leave
    print(e.kind, e.message);
    return;
};
```

`Error` has a `kind`, a `message` and an `instigator`: the error that led to it, or `null`. `catch (e) { return error("loading settings", e); }` adds context and keeps the cause, which is printed too if nobody handles the error. The kinds are `Failed`, `NotFound`, `Exists`, `Denied`, `Invalid`, `Closed`, `Timeout`, `Unreachable` and `End`. A function that returns nothing but can fail is `void!`.

Mistakes in the script itself, such as an index out of range or a `null` reference, are runtime errors instead. They stop the call and report every function it went through. `assert(cond, "message")` raises one.

`defer` runs a statement when its block ends, however it ends: normally, by `return`, `break` or `continue`, or by a `try` that passes an error on. The last one deferred runs first.

```c
void! save(fs.Path folder, string text) {
    fs.File f = try folder.create("notes.txt", "w");
    defer f.close();
    try io.text(f).write(text);
}
```

### Classes (references) and Structs (values)

Loki separates **reference types (`class`)** from **value types (`struct`)**, like C# and Swift:

```c
// Value type: copy-on-write, never null, structural ==, usable as map keys.
struct Vec2 {
    float x, y;
    float length() { return sqrt(x * x + y * y); }               // fields are in scope
    Vec2  scaled(float s) { return this with { x = x * s, y = y * s }; }
}

Vec2 a = Vec2{3, 4};          // positional
Vec2 b = {.y = 1, .x = 2};    // designated (leading dot optional: { x = 2, y = 1 })
Vec2 c = a;                   // independent value (copy-on-write)
c.x = 10;                     // mutates c only; a.x stays 3.0
Vec2 d = a with { y = 9 };    // copy-with sugar -> Vec2{3, 9}
Vec2 e = Vec2{ ..a, .x = 7 }; // spread literal  -> Vec2{7, 4}
print(a.x, c.x, d.y);         // 3.0 10.0 9.0
print(a == Vec2{3, 4}, a == c); // true false  (== on structs is structural)
```

- **`struct`** (value type): never `null` (zero-initialized fields by default), copy-on-write on field mutation (`v.x = 10`, `pts[i].x += 1`, `player.pos.x = 5`), structural `==`/`!=`, usable as `map[K]V` keys when all fields are comparable, and read-only `this` inside methods (return a modified copy via `this with { ... }`).
- **`class`** (reference type): heap-allocated, nullable (`null` by default), shared by assignment, `==` compares identity, `clone(x)` / `x with { ... }` makes a shallow copy, and methods mutate fields directly. Because classes are references, they can point at each other and at themselves (linked lists, trees, parent pointers):

```c
class Node {
    string name;
    Node parent;              // null until set
    Node[] children;
    Node add(string n) { Node c = {.name = n, .parent = this}; children.push(c); return c; }
}
```

Reading a field of, or calling a method on, a `null` `class` or `interface` is a runtime error (`null reference`). `x?.field` and `x?.method()` skip the access instead and give `null`, or the zero value for a type that has no `null`. `a ?? b` is `a` unless it is `null`, so `a` has to be a type that can be `null`. Inside a method, bare field and method names refer to the receiver, and `this` is available explicitly.

**Tags** in front of a field are kept for reflection, and `loki:json`, `loki:pack` and `loki:toml` follow two of them: `@skip` leaves the field out, and `@rename("hp")` saves it under another name.

### Generics

Classes, structs, interfaces, functions and methods can take types as parameters. Each combination you use is compiled separately, and calls work out the types from their arguments:

```c
struct Pair<A, B> { A first; B second; }

class Stack<T> {
    T[] items;
    void push(T x) { items.push(x); }
    T pop() { return items.pop(); }
}

T first<T>(T[] xs) { return xs[0]; }

Stack<int> s = Stack<int>{};
s.push(4);
print(s.pop(), first([7, 8]), Pair<string, int>{"hp", 100}.second);   // 4 7 100
```

### Interfaces (duck typing)

```c
interface Entity {
    string name;             // required field
    void update(float dt);   // required method
}
interface Sized { int len; } // also satisfied by every string, binary and slice
interface Any {}             // satisfied by everything

Entity e = Player{...};      // checked at compile time: does Player have these members?
e.update(0.016);             // dynamic dispatch
e.name = "renamed";          // fields are readable and writable through the interface

if (e is Player) {           // runtime type test
    Player p = Player(e);    // checked downcast: same object
}
if (e is Player p) p.heal(); // or both at once
```

Satisfaction is structural and decided at compile time when a concrete value is converted. Field types and method signatures must match exactly. Converting from one interface to another is implicit when the target's requirements are a subset of the source's. Otherwise use a checked cast, `Target(x)`.

### Strings: UTF-8, safe with emoji and every language

A string is immutable UTF-8 text. What a reader sees as one **character**, a grapheme cluster, can be several code points. Loki works in characters wherever it matters, so emoji and non-Latin text never get cut in half:

```c
string s = "👨‍👩‍👧 é 🇯🇵 👍🏽 한";    // the family emoji is 5 code points, the flag 2, 👍🏽 2

char_count(s)              // 9 characters (5 visible ones plus 4 spaces)
for (string ch : s) ...    // each whole character, as a view of s (no copying)
chars(s)                   // string[] of characters
char_at(s, 4)              // "🇯🇵"
substr(s, 2, 3)            // "é 🇯🇵": counts in characters (clamped)
truncate(s, 1)             // "👨‍👩‍👧"
reverse("ab👍🏽c")            // "c👍🏽ba"; reversing code points would detach the skin tone
text_width("日本")          // 4 monospace cells
"👍🏽" like "?"              // true: ? is one character

s[0:4]                     // runtime error: that would cut the family emoji in half
```

**Layers, from safest to lowest:**

| | unit | |
|---|---|---|
| `for (string ch : s)`, `char_count`, `chars`, `char_at`, `substr`, `truncate`, `reverse`, `text_width`, patterns | **character** (grapheme cluster) | use for anything a player sees |
| `for (rune r : s)`, `rune_count`, `runes`, `rune_at`, `char(r)`, `'é'` literals | **code point** (`rune`) | Unicode processing, like Odin's `for r in s` |
| `s.len`, `s[i]`, `s[a:b]` | **byte** | parsing ASCII-structured text, sizes, offsets |

- **Slicing is checked:** `s[a:b]` must start and end between characters, or it's a runtime error that names `substr()`. Offsets from `str_find`, from `for (int i, string ch : s)`, and from `like` captures are always safe. `is_char_boundary(s, i)` checks any other offset.
- **`s[i]` is a byte, typed `int`,** so it can't be mistaken for a character. Rune literals adapt to it as an untyped constant: `s[i] == ','` works.
- **`s.len` is bytes,** as in Odin. Use `char_count(s)` for characters.
- **Patterns work per character.** `?`, `*` growth and captures move by whole characters. `[a-z]` tests a character's base letter, and `ilike` folds case for all of Unicode.
- **Source files must be valid UTF-8.** Escapes: `\u00e9`, `\U0001F600`, and `\x41` (one raw byte).
- **Iterating runes over invalid bytes gives U+FFFD,** one per bad byte, as in Odin. `utf8_valid(s)` checks a string.
- **Characters follow Unicode's extended grapheme cluster rules (UAX #29)**, using Odin's `core:unicode/utf8` grapheme iterator: emoji modifiers and ZWJ sequences, flags, combining marks, Hangul and Indic conjuncts.
- **To draw this text, use a font that has it:** `load_font` or [`std:art/font`](doc/HOWTO/text-and-fonts.md) (below). `builtin_font()` is ASCII-only.

### Binary: bytes

A `binary` is an immutable view of bytes with any values: file contents, packets, images. It works like a string with the text rules taken off:

```c
binary b = binary([0x89, 0x50, 0x4E, 0x47]);   // from int[], each 0..255
b.len                         // 4
b[0]                          // 137, an int
b[1:3]                        // a view, no copying; may cut anywhere
b + binary("!")               // joins; == and < compare bytes
for (int x : b) print(x);     // or (int i, int x : b)
print(b);                     // <binary 4: 89 50 4e 47>

binary raw = binary("zoë");   // a string's UTF-8 bytes, no copying
string s = string(raw);       // back again; a runtime error if it isn't UTF-8
is_utf8(raw)                  // check first
decode_utf8(raw)              // or never fail: bad bytes become U+FFFD
```

Bytes can't be changed in place. To build a binary from parts, join them with `+` or `+=`, or fill an `int[]` and convert it. A slice keeps the whole original alive, as with strings. Binaries can be sent through a `MessageQueue`. `binary(x)` also gives the bytes of a struct or slice of plain numbers, little-endian, and `from_bytes(type_of(T), b)` reads them back.

### Slices and strings
```c
int[] a = [1, 2, 3];          // literal (or C style: int[] a = {1, 2, 3};)
int[] z = make(int[], 10);    // 10 zeroed elements
a.push(4);  a.pop();  a.remove(0);  a.clear();
int[] mid = a[1:3];           // view sharing a's storage
for (int x : a) print(x);
for (int i, int x : a) print(i, x);   // index and element
sort(a);                              // in place; sort(a, less) takes a bool(T, T)
int[] big = [x * 2 for x in a if x > 1];
```

A slice is a view `(array, offset, length)`. Copying a slice shares its elements, and writing `a[i] = v` is visible through every view. `push`/`pop`/`remove`/`clear` update the view stored in the variable, field or element you call them on. `push` grows the array in place when nothing else can see the extra space. Otherwise it copies first, so it never overwrites an element another view can see. A function that pushes to a slice parameter only changes its own view, so return the slice. The compiler warns if you forget.

A `T[N]` array has a fixed length and is a value, like a struct: `f32[4] q = [0, 0, 0, 1];`. Inside a struct of plain numbers it is stored in place, and `q[1:3]` makes a slice with a copy of its elements: writing to that slice, or passing `q[:]` to a function that does, leaves the array as it was.

### Maps

```c
map[string]int stock = {"sword": 1, "potion": 3};
stock["arrow"] += 20;              // a missing key reads as the zero value (0 here)
stock.remove("sword");             // true if it was there
if (stock.has("potion")) print(stock["potion"]);
int n = stock.get("shield", -1);   // with a default
print(stock.len, stock.keys(), stock.values(), stock);   // 2 ["potion", "arrow"] [3, 20] {"potion": 3, "arrow": 20}

for (string item, int count : stock) print(item, count);   // insertion order
for (string item : stock) print(item);                       // keys only

map[Key]string bindings;           // keys: numbers, enums, bools, strings, binaries, comparable structs
map[string]Enemy[] by_kind;        // values: anything
by_kind["slime"].push(e);          // works: the updated slice is stored back
```

- Maps are refcounted references, like classes. Assigning one shares it, `clone(m)` makes a shallow copy, and `==` isn't defined on maps.
- A map is never null. A map variable or field you don't initialise starts out empty.
- Iteration follows insertion order, which keeps game logic deterministic.
- Removing keys while you iterate is safe. Adding keys while you iterate may skip or repeat entries.
- Reading `m[k]` for a missing key returns the zero value without inserting it, so for nested maps write the inner map back yourself: `map[string]int row = grid["a"]; row["b"] = 1; grid["a"] = row;`.
- Under the hood, each map is an open-addressing hash table over a flat key/value array, using FNV-1a for strings and splitmix64 for ints. Removed entries are squeezed out when the table grows.
- The two-variable `for` also works on slices and strings, giving the index and the element: `for (int i, Enemy e : enemies)`.

### Types as values

Any value can be passed as `Any`. `type_of` tells you what it is, so one function can handle every type: savers, editors, debug views, network messages.

```c
void show(Any obj) {
    Type t = type_of(obj);                 // null if obj is null
    print(t.name);
    for (TypeField f : t.fields) print(f.type, f.name, "=", f.get(obj));
}

TypeField hp = type_of(Player).field("hp");   // null if there is no such field
hp.set(player, 50);                           // player is a class; a wrong type is a runtime error

if (type_of(obj) == type_of(Player)) ...      // each type has one Type value
```

`type_of(x)` takes a value or a type name. `find_type("Player")` looks one up by name, with the module in front for imported types (`"enemies.Orc"`), and gives `null` if there is none.

| On a `Type t` | |
|---|---|
| `t.name`, `t.kind` | the name as written in code; a `TypeKind`: `Int Float Bool String Binary Rune Enum Slice Map Class Struct Interface Function Queue Type Array` |
| `t.size`, `t.len` | the packed size in bytes, for types made of plain numbers; the `N` of a `T[N]` |
| `t.fields`, `t.field(name)` | `TypeField`s of a class or struct in order (or the fields an interface requires), each with `name`, `type`, `tags`, `get(obj)`, `set(obj, value)`, and `replaced(obj, value)`, a copy with this field changed |
| `t.methods` | method names |
| `t.elem`, `t.key` | what a slice or map holds, and a map's key type; otherwise `null` |
| `t.members`, `t.values`, `t.descriptions` | an enum's names, their values, and the texts for people |
| `t.accepts(value)` | would `set` take this value? |
| `t.create()` | a new class or struct with every field at its default, or the default value of any other type |
| `t.from_items(Any[])`, `t.from_entries(Any[] keys, Any[] values)` | a new slice or map of this type, each value checked |

`items_of(x)` gives the elements of any slice, or the values of any map, as an `Any[]`. `keys_of(m)` gives a map's keys in the same order. `examples/lang/types/types.loki` uses all this to save and load any type.

- **Use `set` on classes, and `replaced` on structs.** Structs are values, and setting a field of a small one is a runtime error.
- **Enums and runes keep their type in an `Any`.** They print as their name or character there, `type_of(x)` tells their type, and `case int n:` doesn't match them. `int(x)` still gives the number.
- **To get a slice or map back out of an `Any`,** name its type first: `alias Ints = int[];`, then `Ints(x)`.
- **Methods can be listed but not called by name.** To call one on an unknown object, cast it to an interface that has the method.

### Functions as values

A function type is written like the head of a function: the result, then the parameters.

```c
signature void Tick(float dt);           // a function type with a name
signature bool Compare<T>(T a, T b);     // also generic: Compare<int>

int(int, int) add = plus;                // without a name: Ret(Types). A named function
void(float) step = player.update;        // a delegate: method + the object it's bound to
void(Player, float) upd = Player.update; // a method as a function taking the receiver first
int(int) twice = x => x * 2;             // a lambda
Tick nothing = null;                     // function values can be null

print(add(2, 3), twice(4));              // 5 8
upd(player, 0.016);                      // same as player.update(0.016)
```

Signatures of the same shape are the same type; the names of a signature and its parameters don't matter. An array of functions needs a `signature`, as `int[](int)` is a function that returns an array. `alias Fields = map[string]Any;` gives any other type a second name.

**Lambdas** are written `params => body`. Where the types are known (an argument, a field, a variable with a type, a `return`) they are left out:

```c
sort(scores, (a, b) => a > b);
int[] big = keep(scores, s => s > 100);             // one parameter needs no parentheses
each(scores, s => total.sum += s);                  // an assignment, where nothing is returned
on_click(() => { save(); close(); });               // after `=>`, a { always starts a block

auto less = bool(int a, int b) => a < b;            // nothing says the types here: Ret(Params) => body
auto parse = int!(string s) => { ... };             // may fail
```

A generic function works out its own types from the other arguments first and then from what the body gives: `map_slice(xs, x => "n" + string(x))` returns a `string[]`.

A lambda captures the enclosing variables it uses by value when it's created, and `this` too inside a method, so it can outlive the call that made it:

```c
int(int) make_adder(int n) { return x => x + n; }

int(int) add5 = make_adder(5);
print(add5(10));                          // 15
```

Captured variables are read-only copies. A captured class or map is still the same object, though, so to share mutable state, capture one and change its contents. Lambdas can nest, and an inner lambda captures through its parent.

**Behaviour in a field.** A function outside of a class can take a receiver: call its first parameter `this`, and bare names find the fields and methods, as in a method. A field for such a function is called like a method, and also counts as one when checking an interface. `Entity.update` is the type of that method of an interface, with the class that has the field as `this`:

```c
interface Entity { void update(float dt); }

class Walker {
    string name;
    float x, speed;
    Entity.update update;                 // here: void(Walker this, float dt)
}

void wander(Walker this, float dt) { x += speed * dt; }
void chase(Walker this, float dt)  { x += speed * 3.0 * dt; }
void freeze(Entity this, float dt) { }    // for anything that is an Entity

Walker ghost = {.name = "ghost", .speed = 10, .update = wander};
Walker hound = {.name = "hound", .speed = 10, .update = chase};
ghost.update(1.0);                        // calls wander(ghost, 1.0)
Entity[] pack = [ghost, hound];           // both are Entities: no wrapper methods
for (Entity e : pack) e.update(1.0);

ghost.update = freeze;                    // a Walker is an Entity
hound.update = (this, dt) => x -= speed * dt;
```

- `this` can be a class, a struct or an interface. In a lambda inside a method, its own `this` hides the outer one, and so do the fields of that.
- A field takes a function for its own class or for an interface which that satisfies, but not one of another class: `Zombie.update` doesn't fit a Walker. To share behaviour, write it for an interface with the fields it needs: `interface Mover { float x; float speed; }  void shamble(Mover this, float dt) { ... }`.
- `Walker` has to be a `class` here. The fields of a `struct` can't be changed through `this`.
- A field without `this` (`void(float) update`) is called with exactly its own arguments. That's the form to use for a delegate bound to something else.
- Outside of a class, `Entity.update` has the interface as `this`: `Entity.update act = freeze;  act(ghost, 1.0);`

Scripts from before this syntax have `fn(int) -> int`, `fn(int x) -> int { return x * 2; }` and `typedef int[] Ints;`. The compiler tells how to write each one now.

- Function values are refcounted references. Plain function references cost no allocation, while delegates and capturing lambdas are small objects.
- `==` compares identity.
- `print` shows `<function name>`.
- Cycles formed through captures (a button whose `on_click` lambda captures the button) are reclaimed by the cycle collector.
- Natives (`extern`s) are values too: `float(float) f = sqrt;`.
- Hosts can call a callback a script hands them with `loki.vm_call_value(vm, fn_value, args...)`.
- On hot reload, function values in globals are re-pointed at the new code by name. Lambdas are named by their position in the enclosing function, so moving them around can make a global that holds one fall back to its initialiser.

### Generators

A function with `yield` returns an `Iter<T>`: many values, worked out one at a time, when a loop asks for them.

```c
Iter<int> squares() {
    int n = 1;
    while (true) { yield n * n; n++; }     // stops here until the next one is wanted
}

for (int s : squares()) {
    if (s > 50) break;                     // so an endless one is fine
    print(s);
}
```

`return;` ends it early. `defer` runs at the end, and also when the loop leaves first. A comprehension and a query can read one too, and `std:iter` has the steps in between: `squares() |> iter.where(even) |> iter.take(5)`.

One that can fail returns a `TryIter<T>`. It may use `try`, and is looped over with `for (T x : try gen())`. Without a loop, `it.next()`, `it.value` and `it.close()` do the same by hand, for example one step in each frame. `doc/HOWTO/generators.md` has trees, files and more.

**Scripts that wait.** `std:coro` makes cutscenes, talks and enemies out of generators that yield what they wait for:

```c
coro.Script opening() {
    say("It is dark.");
    yield coro.wait(1.5);
    yield coro.until(() => door.open);
    yield coro.any([walk_to(door), pressed("skip")]);      // other scripts
}
scripts.start(opening());                                  // a coro.Group
scripts.step(dt);                                          // in tick() or frame()
```

`doc/HOWTO/coroutines.md` shows how, and `apps/heist` is a game made this way.

### spawn and MessageQueue

`spawn(f, state)` runs `f` on its own OS thread and returns a `MessageQueue` for talking to it. The function takes the other end of the queue and the state:

```c
void worker(MessageQueue io, Any state) {
    int limit = int(state);                // checked cast out of Any
    while (true) {
        Any msg = io.recv();               // waits; null once the parent lets go of its end
        if (msg == null) return;
        io.send(count_primes(int(msg)));
    }
}

MessageQueue q = spawn(worker, 100);
q.send(50000);
int primes = int(q.recv());
```

**Like a forked process.** The child runs in its own VM with its own heap. It shares the compiled code, but starts with a **copy** of the parent's globals and of `state`. Nothing the child does changes the parent's memory, and the reverse is true too. The only link between them is the queue. That's also why spawned functions really run in parallel while refcounting stays single-threaded and fast: no object is ever reachable from two threads.

**The queue** is a duplex channel guarded by a mutex and a condition variable:

| method | |
|---|---|
| `send(Any v) -> bool` | copies `v` to the other side; never waits. `false` if the other side is gone |
| `recv() -> Any` | waits for the next message; `null` when the other side has closed or gone and nothing is left |
| `try_recv() -> Any` | the next message, or `null` straight away. Use this, or `pending()`, in a game loop |
| `pending() -> int` | messages waiting |
| `close()` | this end won't send any more; the other side's `recv()` returns `null` once it has drained |
| `closed() -> bool` | the other side has closed or gone and nothing is left to receive |

- **What can travel:** messages can be any value. Ints, strings, slices, classes, structs, maps and function values (including closures and bound delegates) are deep-copied. Shared references and cycles inside one message stay shared. A `MessageQueue` can be sent too, giving channels of channels as in Go: the receiver gets a working end.
- **`Any`** is the built-in empty interface. Use `is` to test what arrived, and casts to get it out: `int(m)`, `Player(m)`, `string(m)`.
- **`spawn` also takes lambdas.** Their captures are copied in: `spawn((io, s) => { io.send(greeting); }, null)`.
- **Ending:** a worker ends when its function returns. A runtime error in a worker is printed to stderr, and its queue closes. A queue end is released like any other value when the last reference to it goes, so a parent that drops its queue makes the worker's `recv()` return `null`. `vm_destroy` waits for all workers, so **write workers to return when `recv()` gives `null`.**
- **Main-thread-only natives:** natives bound with `vm_bind(..., thread_safe = false)` raise an error if a spawned function calls them. All of `loki/sdl3` that touches the window, input or sound is bound that way, so workers compute and the main script draws.
- **Host side:** `loki.queue_send(vm, q, v)` and `loki.queue_try_recv(vm, q)` let the host use a queue the script gave it. The allocator passed to `vm_create` must be thread-safe (the default heap allocator is).
- **Hot reload:** workers keep running the code they were spawned with. Messages between old and new code are rejected with an error, so restart workers after a reload.

### Modules and import

Every file is a module, named after its file name. `import` makes another file's names available behind that name:

```c
import "enemies";            // ./enemies.loki, next to this file
import "ai/pathfinding";     // ./ai/pathfinding.loki  -> pathfinding.find(...)
import pf "ai/pathfinding";  // the same file, called pf here
import "std:vec2";           // vec2.loki from the std collection

enemies.Guard g = enemies.spawn(3, 4);   // functions, types and globals
enemies.wave += 1;
vec2.Vec2 p = vec2.of(1, 2);
if (g.state == enemies.State.Chasing) { ... }
```

- Inside a module, its own names need no prefix. A module sees its own names, the built-ins and the preludes (the standard functions and host libraries like SDL3). It doesn't see the names of the file that imported it. A module that needs another one imports it itself.
- Imports go at the top level, anywhere in the file. A path is relative to the importing file, and `.loki` is added if it's missing.
- A file is loaded once, however many files import it. Import cycles are allowed, because every module is compiled together. Global initialisers run with imported modules first.
- A local variable, field, global or function with the same name as an import hides the module in that scope.
- If the file name isn't a valid name (`my-utils.loki`) or is a reserved word (`map.loki`), give the import one: `import utils "my-utils";`. If two imported files share a file name, the names keep them apart.
- Names declared in a module are stored as `module.name`. Hosts use that form: `vm_call(vm, "enemies.spawn", ...)`, `vm_new_struct(vm, "vec2.Vec2")`. Names in the main script have no prefix. An `extern` declared in a module is namespaced too (`physics.raycast`); its native is looked up as `"physics.raycast"` first, then by its plain name, so one `vm_bind(vm, "raycast", ...)` serves either.
- Hosts and libraries can also register modules held in memory with `vm_add_module(vm, "name:module", source)`; scripts import them like files from a collection. `loki/sdl3` ships its API that way (`import "sdl:gpu";`). The name stays reserved: a script file called `gpu.loki` gets the internal name `gpu_2`, though scripts still import it as `gpu`.
- Hot reload covers every file: `vm_source_files(vm)` lists them, so a host can watch them all, as the runner and `examples/2d/sdl` do.

#### Collections: libraries of reusable modules

A collection is a named folder of modules, like Odin's `core:` and `vendor:`. `import "name:path";` loads `path.loki` from it:

```odin
loki.vm_add_collection(vm, "std", "std")          // Loki's own: std/strings, std/vec2, std/timer
loki.vm_add_collection(vm, "game", "assets/scripts/lib")
```

`std/` ships with Loki (see `std/README.md`): `strings` (split, join, trim, padding, replace), `slices` (find, any, all, reversed), `path` (paths as text), `set`, `queue` (also with priorities), `signal` (events), `vec2` and `vec3` (vectors), `spline` (smooth curves and tracks) and `timer` (repeating and one-shot timers). In folders: `life/` (animals, plants), `art/` (textures, sprites, fonts), `game/` (input, scenes, saves, maps, weather), `earth/` (real maps and places), `ui/` (forms, terminals), `audio/`, `2d/` and `3d/`. Share your own modules between games by keeping them in a folder and adding it as a collection, or with `-collection:name=dir` on the runner.

### Enums

```c
enum Mood { Calm, Angry = 5 "in a rage", Fleeing }   // Fleeing = 6

Mood m = Mood.Angry;
m = .Calm;                   // shorthand wherever the enum type is known
if (m == .Calm) print(m);    // prints "Calm"
int n = int(m);              // explicit conversions both ways
Mood back = Mood(6);
string s = string(m);        // "Calm"

Mood a = .Angry;
print(a.name, a.value, a.description);              // Angry 5 in a rage
Mood b = Mood.from_name("Calm") catch .Fleeing;     // checked: a Mood!, as is Mood.from_value(5)
for (Mood each : Mood.values) print(each);          // Mood.names and Mood.descriptions are string[]
```

Every member has a name, a value and a description. The description is the text after it; without one it is made from the name: `NeonCity` is "Neon City". It is the text to show to people, in a menu or a message, so there is no need for a function that turns an enum into words.

Enums are their own type. You can't mix them with ints or other enums without a conversion, and they support comparisons but not arithmetic. At runtime they're plain ints, so they cost nothing. `print` and `string()` show the member's name, which comes from a preallocated string, so no allocation.

### Tagged unions

Enums keep their numeric values and human descriptions. Use a union when a value must be one of several alternatives, some carrying typed data:

```c
union Action {
    Idle,
    Move(float x, float y),
    Say(string text)
}

Action action = Action.Move{.x = 3, .y = -1};
match! (action) {
    case .Idle:
        print("idle");
    case .Move p:
        print("moved to", p.x, p.y);       // p has generated payload type Action.Move
    case .Say p:
        print(p.text);
}
```

Construct a case as `UnionName.Variant{.field = value}`; an empty case uses `{}`. Each payload is a generated value struct with the declared fields. A payload binding (`case .Move p:`) is valid for one variant in that case; it is optional in an ordinary `match`. In `match!`, every variant must be covered, and every payload-bearing case must bind its payload. Guarded cases don't count toward exhaustive coverage; a `default:` skips the exhaustiveness check.

Unions are not enums: they have no numeric case values, descriptions, or built-in display-metadata convention. Consumers can define interfaces for the metadata they need; payload structs satisfy them structurally through matching fields and methods. Reflection exposes `Type.variants` as `TypeVariant[]` (`name` and payload `Type`); the union's internal tag/payload storage is not listed as ordinary fields. `loki:json` and `loki:pack` encode a union with `$variant` and `$payload` entries.

### Match and string matching

```c
match (line) {
    case "quit", "exit":                  // several values
        running = false;
    case ilike "go *" (dir):              // glob pattern, case-insensitive, with a capture
        walk(dir);
    case like "give * to *" (item, who):  // one capture per *, in order
        give(item, who);
    case like "[0-9]*":                   // character classes
        print("starts with a digit");
    case like "*?" if !muted:             // any case can have a guard
        print("a question");
    default:
        print("unknown:", line);
}

match (score) {
    case 90..100: grade = "A";            // inclusive ranges: ints, floats, enums, strings, chars ('a'..'z')
    case 75..89:  grade = "B";
    default:      grade = "C";
}
```

- Match works on `int`, `enum`, `string`, `float` and `bool`, and on the type of an interface or `Any`, as below. For unions, use `.Variant` cases.
- `match! (value) { ... }` on an enum or union is a compile error if a member/variant has no unguarded case and there is no `default`; union payload cases must bind their payload.
- Cases are tested top to bottom, and only the first match runs. There's no fallthrough, so you never need `break` at the end of a case.
- `break` leaves the match early. `continue` passes through it to the enclosing loop.
- Pattern syntax:
  - `*` matches any run of characters.
  - `?` matches exactly one character.
  - `[abc]`, `[a-z]` and `[^0-9]` (or `[!...]`) are character classes.
  - `\` escapes the next character.
- Stars match lazily with backtracking, so in `"give * to *"` the first capture stops at the first `" to "`.
- Captures are string locals scoped to their case. They're views into the subject string, so matching never allocates.
- `like` / `ilike` also work as plain expressions: `if (name ilike "*.png") ...`. They're contextual keywords, so you can still use them as variable names.

```c
match (enemy) {                          // enemy is an interface or an Any
    case Orc o: print("rage", o.rage);
    case Slime s if s.size > 3: print("a big slime");
    case Ghost: print("a ghost");
    default: print("something else");
}
```

### Statements and operators

`if/else`, `while`, `for (init; cond; post)`, `for (T x : seq)`, `for (int i : 0..5)` (0 to 4), `match`, `defer`, `break`, `continue`, `return`, `yield`.
Operators follow C precedence: `?:`, `??`, `||`, `&&`, `|`, `^`, `&`, `== !=`, `< <= > >=` and `is` and `like`/`ilike`, `<< >>`, `+ -`, `* / %`, and unary `- ! ~`.
Assignments (`= += -= *= /= %=`) and `++`/`--` are statements, not expressions.

### Pipes and queries

`x |> f(a)` is another way to write `f(x, a)`, so a chain reads from left to right: `raw |> lower |> truncate(20)`.

`from` starts a query. Each stage takes the rows of the one before:

```c
Enemy[] threats =
    from enemies as e
    |> where e.hp > 0 && e.kind != .Friend
    |> order e.dist, e.hp desc
    |> take 5;
```

The other stages are `join`, `left join`, `derive`, `group ... aggregate`, `distinct`, `skip`, `select`, `union`, `intersect` and `except`. `aggregate` has `count`, `sum`, `avg`, `min`, `max`, `count_distinct`, `stddev`, `variance`, `median`, `quantile` and `corr`. The same syntax queries SQLite, Postgres and columnar tables from `loki:data`. There the variables you use are sent as parameters, never pasted into the SQL, and the result is a `T!`. `doc/API/data/data.md` has every stage.

### Tests

```c
test "add" {
    assert(add(2, 3) == 5);
    assert(try parse_int("42") == 42);
}
```

`loki -test script.loki` runs them without opening a window.

---

## Memory model: refcounting

Ints, floats and bools are stored inline, and so are structs and `T[N]` arrays of plain numbers up to 8 bytes. Everything else is a heap object with a reference count: string bytes, array storage, maps, class instances and larger structs. A larger struct is shared until someone changes it, and only then copied.

- **Copying a value** (assignment, passing an argument, storing it in a field or array) adds a reference.
- **Overwriting or dropping one** removes a reference. When the count reaches zero, the object is freed immediately and its own references are released in turn.
- **Locals** are released when their block ends, and parameters when the function returns. Objects die exactly when the last variable, field or element holding them lets go. There are no pauses and no "eventually".
- **Globals** hold their references until they're overwritten or the VM is destroyed.
- **String literals** are immortal and owned by the loaded program, so they cost nothing to copy.

### Cycles

Plain refcounting can't free a group of objects that only reference each other, like a tree whose children point back at their parents. Loki includes a synchronous cycle collector based on Bacon and Rajan's trial-deletion algorithm:

1. Whenever an object's count drops but doesn't reach zero, it might now be the only way into a garbage cycle, so it's remembered as a candidate.
2. On collection, the collector subtracts every reference that comes from inside the candidates' subgraphs. Anything that falls to zero is only being kept alive by itself and gets freed. Everything else has its counts restored.

It only looks at candidates, never the whole heap. It runs:
- automatically between top-level `vm_call`s once 10,000 candidates have piled up (`vm.gc.threshold`)
- whenever the host calls `vm_collect(vm)`
- whenever a script calls `collect()`, which returns the number of objects freed

If you never build cycles, the collector never finds anything to do.

---

## Hot reload

Calling `vm_load` again (it re-reads every imported file) with new source swaps the program while the game keeps running. By default (`keep_globals = true`), every global whose name and type are unchanged keeps its current value and skips its initialiser. Class and struct layouts must match field for field, but methods and code can change freely. New globals get initialised, and globals whose type changed are re-initialised. Pass `keep_globals = false` for a clean restart. If the new source fails to compile, the old program keeps running.

---

## Bytecode

Every instruction is a fixed 12 bytes: `{op: u8, a: i32, b: i32}`. That keeps dispatch to one load and a `switch`. Every value is either inline or a reference, so there are no addresses or pointers in the bytecode:

- Locals are slot indices and globals are table indices, so there are no name lookups.
- Arithmetic is specialised by type (`Add_I`, `Add_F`, `Concat`, …). The VM never checks operand types.
- Field access is by index (`Field 2`, `Set_Field 2`).
- An assignment evaluates its target's container, then the value, then stores: `obj.hp -= 1` compiles to `Load obj · Dup · Field hp · Const 1 · Sub_I · Set_Field hp`.
- Slice updates (`Slice_Push`, `Slice_Pop`, …) take a slice header and produce a new one, which is stored back where it came from.
- Method calls pass the receiver as argument 0. `Call_Method` checks it for null, and `Call_Iface` looks the method up on the receiver's dynamic type.
- `Clear_Local` runs at the end of each block, which is what makes block-scoped release deterministic.

You can inspect the output:

```odin
fmt.println(loki.vm_disassemble(vm, "Vec2.length"))
```

---

## Host API

```odin
import loki "loki"

vm := loki.vm_create()
defer loki.vm_destroy(vm)

// Natives: declared in script as `extern float spawn(string kind, float x);`
loki.vm_bind(vm, "spawn", proc(vm: ^loki.VM, args: []loki.Value) -> loki.Value {
    kind := loki.as_string(args[0])   // args are borrowed
    x    := loki.as_float(args[1])
    return loki.float_value(42)       // the return value is handed over (owned)
})

if !loki.vm_load(vm, source, "game.loki") do fmt.eprintln(loki.vm_error(vm))

result, ok := loki.vm_call(vm, "update", loki.float_value(dt))
if !ok do fmt.eprintln(loki.vm_error(vm))
loki.vm_release(vm, result)            // you own results; no-op for ints/floats/bools

v, _ := loki.vm_get_global(vm, "score")   // borrowed
loki.vm_set_global(vm, "score", loki.int_value(0))

free_all(context.temp_allocator)     // once per frame: formatting uses the temp allocator
```

| Proc | Purpose |
|---|---|
| `vm_create(allocator)` / `vm_destroy` | lifetime; every runtime object uses the given allocator |
| `vm_bind(vm, name, proc, thread_safe = true)` | register a native; must come before `vm_load`. `thread_safe = false` keeps it out of spawned functions |
| `vm_add_prelude(vm, name, src)` | declarations every later script can use (how libraries publish their API) |
| `vm_add_collection(vm, name, dir)` | a folder of modules for `import "name:module";` |
| `vm_add_module(vm, "name:module", source)` | a module held in memory, imported like a file |
| `vm_add_extension(vm, {name, add, function, ready})` | declarations only for programs that need them: `add` is called, and may add preludes, modules and natives, when a script doesn't compile without it or defines the function named `function`; `ready` is called before the first run and returns why it can't, or `""` |
| `vm_extension(vm)` | the name of the extension the loaded program uses, or `""` |
| `vm_new_slice(vm, elem_type, items)` | build a `float[]`, `string[]`, ... from a native |
| `vm_source_files(vm)` | every file of the loaded program, for hot reload watchers |
| `vm.read_file` | how imports are read; replace it to load from an archive or memory |
| `vm_has_function(vm, name)` | does the program define it (`"module.name"` for a module's) |
| `vm_new_struct(vm, type)`, `struct_set(v, field, x)` | build and fill script classes and structs from natives |
| `vm_new_map(vm, "map[string]int")`, `map_get`, `map_set`, `map_count`, `map_iterate` | build, read and walk script maps from the host |
| `vm_load(vm, src, file, keep_globals)` | compile + load, or hot reload |
| `vm_call(vm, name, args..)` | call a script function; the result is owned by the caller |
| `vm_call_value(vm, fn, args..)` | call a function value (a callback the script gave you) |
| `queue_send(vm, q, v)`, `queue_try_recv(vm, q)` | use a `MessageQueue` from the host |
| `vm_release` / `vm_retain` | drop or add a reference to a value the host holds |
| `vm_get_global` / `vm_set_global` | read (borrowed) or write a global |
| `vm_copy_value(from, to, v)` | copy a value to a VM that runs another program; fails if that has no such type |
| `vm_collect(vm)` | run the cycle collector now; returns objects freed |
| `vm_string`, `vm_binary(vm, bytes)`, `int_value`, `float_value`, `bool_value` | make values |
| `as_int`, `as_float`, `as_bool`, `as_string`, `as_bytes`, `as_slice`, `struct_field` | read values (borrowed) |
| `is_int`, `is_float`, `is_bool`, `is_string`, `is_binary` | check a value's kind |
| `vm_fail(vm, kind, fmt, ..)` | what a native declared `T!` returns when it fails |
| `is_error(v)`, `error_message(v)`, `error_kind(v)` | did a `T!` function you called fail, and why |
| `error_instigator(v)`, `error_story(v)` | the error that led to it; all their messages, a line each |
| `vm_raise(vm, fmt, ..)` | raise a script runtime error from inside a native: for mistakes in the script |
| `vm_warnings(vm)` | the compiler's warnings from the last load |
| `vm_test_count(vm)`, `vm_run_test(vm, i)` | run the script's `test` blocks |
| `vm_disassemble(vm, name)` | bytecode listing |
| `vm.use_jit` | native code for functions that only compute with numbers. On by default (x86-64); set it to false before `vm_load` to compile nothing, or at any time to stop using it |
| `vm_jit_status(vm, name)` | whether a function runs as native code, or why not |
| `vm.print_proc` | redirect `print()` output, e.g. to an in-game console |

Runtime errors such as null references, out-of-range indexes, division by zero or a bad downcast unwind the call cleanly, releasing everything on the stack. They report `file:line: in func(): runtime error: …`, followed by the calls that led there, through `vm_error`.

Values returned to the host that contain string literals point into the loaded program, so release them before the next `vm_load`.

### Libraries

A library is a set of natives plus a prelude: `extern` declarations, and any classes, structs, enums or interfaces they use. Scripts loaded afterwards can use it without declaring anything:

```odin
loki.vm_bind(vm, "spawn", spawn_proc)
loki.vm_add_prelude(vm, "mygame", `
    class Enemy { string kind; float x, y; }
    extern Enemy spawn(string kind, float x, float y);
`)
```

Natives can build and fill script classes and structs with `vm_new_struct(vm, "Enemy")` and `struct_set(v, "x", loki.float_value(3))`. Because classes are references, a native can also fill in one the script passes to it. That's how `poll_event(Event e)` works.

### Standard library

- **Numbers:** `PI`, `TAU`, `sqrt pow abs sign floor ceil round min max clamp lerp move_toward remap wrap sin cos tan asin acos atan2 log log2 log10 exp is_nan is_inf` (float), `imin imax iabs` (int), `rand()` in [0,1), `rand_int(lo, hi)` inclusive, `rand_seed(n)`.
- **Text:** `str_find` (byte offset), `parse_int` and `parse_float` (both can fail), `upper`, `lower`, the character functions above, and UTF-8: `char(rune)`, `rune_count`, `runes`, `runes_to_string`, `rune_at`, `rune_size`, `utf8_valid`, `is_utf8(binary)`, `decode_utf8(binary)`.
- **Built-ins:** `print(...)` (any number of values of any type), `format("{:.2f} {}", x, name)`, `assert(cond, message)`, `sort(slice)`, `clone(x)`, `type_of(x)`, `sizeof(T)`, `from_bytes(type, binary)` and `collect()`.

More, written in Loki itself, is in the `std` collection (see Modules). `doc/API/runtime/core.md` has the full signatures.

---

## SDL3 library (`loki/sdl3`)

```odin
import loki      "loki"
import loki_sdl3 "loki/sdl3"

vm := loki.vm_create()
loki_sdl3.register(vm)        // before vm_load
defer loki_sdl3.shutdown()
```

It's built on Odin's `vendor:sdl3`, `vendor:sdl3/image` and `vendor:sdl3/ttf` (SDL 3.4). On Windows, `SDL3.dll`, `SDL3_image.dll` and `SDL3_ttf.dll` need to be next to your executable (`build.bat` copies them for the runner). On Linux and macOS, install SDL3, SDL3_image and SDL3_ttf from your package manager. 3D needs a Vulkan driver.

Scripts get a global API for the basics, and modules for everything else:

| | |
|---|---|
| global (no import) | window, events, keyboard and mouse basics, 2D drawing, textures, fonts, simple sounds |
| `import "sdl:input";` | relative mouse (mouse look), cursors, mouse capture, modifiers, key names for the user's layout, IME text area, touch |
| `import "sdl:gamepad";` | gamepads by slot 0..7: buttons, sticks and triggers (dead zone applied), rumble, LED, name |
| `import "sdl:audio";` | a mixer: any number of voices with volume, pitch, pan and looping, fades, pause, master volume, crossfading music |
| `import "sdl:desktop";` | clipboard, message boxes (with buttons), file and folder dialogs, fullscreen, window size, position, opacity and icon, display size, scale and refresh rate, open URL, platform, locale, battery |
| `import "sdl:files";` | read and write text files, list and find, make, remove, rename and copy, size and date, a per-user save folder |
| `import "sdl:gpu";` | SDL_GPU: SPIR-V shaders, pipelines, vertex and index buffers, uniforms, textures, render targets with MSAA, passes |
| `import "sdl:textures";` | textures from the recipes of `loki:texture` and `std:art/shiny`: `image`, `tile`, `chunk`, and `maps` (colour, normals and glow for 3D) |
| `import "sdl:g3d";` | 3D on sdl:gpu: cube, box, plane, sphere, cylinder, cone, capsule, ring, torus, OBJ and glTF files, your own meshes with a `Builder`; camera (perspective or ortho), sun, ambient, 8 point lights, fog; billboards; see-through things sorted; lit, unlit, textured, transparent and wireframe materials; normal maps, glow and reflections, only for materials that ask; soft shadows of the sun; lines and grids; `project()` for labels |
| `import "sdl:effects";` | dust, snow, rain, embers and sparks around the camera, and bloom, vignette, grading, grain and scanlines over the finished picture; all on the GPU |

Each module's source is its documentation: the declarations, with comments, are at the top of `loki/sdl3/<module>.odin`.

### The global API

| Area | API |
|---|---|
| Window | `window_open(title, w, h)`, `window_open_3d(title, w, h)`, `window_close()`, `window_title(s)`, `window_width()`, `window_height()`, `set_vsync(b)`, `show_cursor(b)`, `text_input(b)` |
| Input | `poll_event(Event e)`, `key_down(Key)`, `mouse_x()`, `mouse_y()`, `mouse_down(button)` |
| Time | `time()` (seconds since SDL started), `sleep(ms)` |
| Drawing | `set_color(r, g, b, a)`, `set_blend(Blend)`, `set_scale(sx, sy)`, `clear()`, `present()`, `draw_point`, `draw_line`, `draw_rect`, `fill_rect`, rounded rectangles, circles, triangles, gradients, `set_clip_rect` |
| Fonts | `load_font(path, size)` (TTF/OTF), `builtin_font()` (8×8, ASCII only), `add_fallback_font(f, fallback)`; a `Font` has `draw(s, x, y, color, alpha, scale)`, `center`, `right`, `width(s)`, `height(s)`, `line_height()`, `wrap(s, wide)`, `picture(s)`, `free()`, like a `font.Face` of `std:art/font` |
| Textures | `load_texture(path)` (PNG, JPG, BMP, …), `free_texture`, `draw_texture(t, x, y, w, h)`, `draw_texture_ex(t, sx, sy, sw, sh, x, y, w, h, angle, flip_x)`, `tint_texture`, `smooth_texture`; `create_canvas(w, h)` and `set_target(t)` draw into a texture |
| Sound | `load_sound(path)` (WAV, OGG), `free_sound`, `play_sound`, `stop_sound`, `sound_volume(s, gain)`, on the same mixer as `sdl:audio` |
| Types | `enum Key`, `enum EventType`, `class Event`, `enum Blend`, `class Texture { int id, w, h; }`, `class Sound` |

`poll_event` reports keys, mouse, text and IME composition, window resize and focus, dropped files, gamepads (`GamepadAdded/Removed/Down/Up/Axis`, with `Event.id` the pad and `Event.control` the button or axis), touch (`TouchDown/Up/Move`, in pixels, with pressure in `Event.value`) and finished file dialogs (`Dialog`).

```c
Event ev = {};

bool! init() {
    try window_open("Hello", 640, 480);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        switch (ev.type) {
            case .Quit:    return false;
            case .KeyDown: if (ev.key == Key.Escape) return false;
        }
    }
    set_color(20, 20, 30, 255);
    clear();
    set_color(255, 200, 0, 255);
    fill_rect(mouse_x() - 8, mouse_y() - 8, 16, 16);
    builtin_font().draw("hello from Loki", 10, 10);
    present();
    return true;
}
```

`window_open`, `load_texture`, `load_font` and `load_sound` can fail, so call them with `try` or `catch`. The global names are reserved while the library is registered, so a script can't declare its own `clear()` or `Key`. The modules' names aren't: they're behind their prefix.

**Text in any language:** SDL3_ttf shapes text with HarfBuzz, so Arabic and Hebrew (right to left), Hindi, Thai and other complex scripts render correctly, and it draws colour emoji. A font only covers the characters it contains, so chain fallbacks for the rest:

```c
Font ui    = try load_font("fonts/NotoSans-Regular.ttf", 18);
Font cjk   = try load_font("fonts/NotoSansJP-Regular.ttf", 18);
Font emoji = try load_font("fonts/NotoColorEmoji.ttf", 18);
add_fallback_font(ui, cjk);
add_fallback_font(ui, emoji);
ui.draw("Score: 100 点 🎉", 10, 10);
```

Loki doesn't ship font files. [`std:art/font`](doc/HOWTO/text-and-fonts.md#letters-made-by-code) makes letters by code instead: Western European ones, in any size, plain, with feet, all as wide or with an outline. The demos use a `font.ttf` in their folder if you put one there, and otherwise the built-in font.

### 3D

`window_open_3d` creates an SDL_GPU device (Vulkan, with SPIR-V shaders) and runs SDL's 2D renderer on that same device. 3D is drawn into render targets, which are GPU textures the 2D renderer can draw too, so the usual frame is: draw 3D into a target, draw the target with `draw_texture`, draw the HUD over it, `present()`. A target's `.texture` also works as a material, for mirrors, screens and minimaps.

```c
import "sdl:gpu";
import "sdl:g3d";

gpu.Target view;
g3d.Mesh box;

bool! init() {
    try window_open_3d("3D", 1280, 720);
    view = try gpu.window_target(4);          // 4x MSAA, follows the window size
    box = g3d.cube(1);
    return true;
}

bool frame(float dt) {
    // ... poll_event ...
    g3d.Camera cam = g3d.Camera{.x = 3, .y = 2, .z = 5};          // looks at the origin
    g3d.begin(view, cam, 20, 24, 32);                              // sky colour
    g3d.point_light(0, 2, 0, 255, 160, 80, 2, 6);
    g3d.draw(box, g3d.Transform{.y = 0.5, .yaw = time() * 45}, g3d.material(220, 120, 60));
    g3d.grid(10, 10, 80, 80, 90);
    g3d.end();

    clear();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    builtin_font().draw("2D on top", 10, 10);
    present();
    return true;
}
```

Fields left at zero mean sensible defaults (`Camera{}` has a 60° view, `Transform{}` has scale 1), and angles are in degrees. The coordinate system is right-handed with y up, and triangles are counter-clockwise from the front.

For your own shaders, `sdl:gpu` takes SPIR-V (see `tools/shaders`: compile scripts and SDL's binding rules). `gpu.bind`, `gpu.vertex_uniforms` and `gpu.draw` also work inside a `g3d.begin`/`g3d.end` pass, with `g3d.mvp(camera, target, transform)` providing the matrix, so custom effects mix with g3d's meshes and depth buffer. `examples/3d/scenes/scene.loki` does this with a rippling surface.

A pass's command buffer is submitted at `end()` (or at `present()` if a pass is left open), before the 2D renderer submits its frame. At `begin`, the 2D renderer is flushed first, so textures loaded this frame are on the GPU before 3D samples them.

### On the Odin side

`loki_sdl3` is one package in clear parts: `sdl3.odin` (setup, shared state and the host API), `core.odin` (the global API and events), `input.odin`, `gamepad.odin`, `audio.odin`, `desktop.odin`, `files.odin`, `gpu.odin`, `g3d.odin`, `gltf.odin` and `effects.odin`, plus `ui2d.odin` with shapes, clipping and canvases. Each file holds its module's Loki declarations and their natives side by side. Host procs:

| Proc | |
|---|---|
| `register(vm)` / `shutdown()` | add everything / release everything and quit SDL |
| `open_window(title, w, h, gpu = false)` | open the window from Odin (the script's `window_open` then returns true) |
| `window()`, `renderer()`, `gpu_device()` | the SDL objects, for drawing with SDL yourself next to the scripts |
| `window_is_open()` | for host main loops |
| `load_text_file(path)`, `file_modified(path)` | for loading and hot-reloading scripts |

`examples/2d/sdl/main.odin` is the smallest host, and `tools/loki` is a complete one: a script that hits a runtime error pauses until you fix and save it, without restarting the game.

---

## Dynamic Music & Synthesizer (`loki:audio`)

```odin
import loki_audio "loki/audio"

loki_audio.register(vm)       // before vm_load; the runner does this
defer loki_audio.shutdown()
```

```c
import "loki:audio";
```

An unlimited-track dynamic music handler and synthesizer (analog, FM, wavetables, plucked strings, wind instruments, drums, mallets, cymbals, motors, weather, voices and clouds of grains) supporting WAV/OGG samples & loops, Standard MIDI (`.mid`) files & inline MIDI snippets, vertical dynamic music layers with beat/bar-quantized transitions, analog resonant filtering, distortion, and stereo reverb. SDL only provides audio output and WAV decoding, and it mixes cleanly alongside `sdl:audio`.

| Part | What it does |
|---|---|
| Analog | three oscillators per timbre, each with its own level, pitch offset and detune: square with adjustable duty, saw, triangle, sine, pitched noise, or a wavetable from a `float[]`; square and saw are band-limited (PolyBLEP) |
| FM | four operators in eight algorithms, with `fm_epiano`, `fm_bass`, `fm_bell` and `fm_brass` ready to play |
| Strings | plucked or bowed strings by physical modelling (Karplus-Strong): guitars, harp, bass, koto |
| Percussion | struck skins, bars, plates and bells (`modal_kick`, `modal_marimba`), loose grains (`phisem_maraca`, `phisem_chimes`), hi-hats, ride and crash |
| Winds | flute, clarinet, sax, brass and ocarina by physical modelling (`pipe_flute`...) |
| Wavetables and grains | tables that morph, with up to seven voices in stereo (`wt_supersaw`, `wt_pad`), and any sample as a cloud of grains (`gran_cloud`, `gran_freeze`) |
| Motors | cars, trucks, bikes, electric motors, jets, propellers and helicopters that follow `throttle(track, speed, load)` |
| Weather | wind, rain, fire, streams, steam and surf, as strong as `throttle` says |
| Voices | a choir, a solo, a robot or a monster, singing the vowels that `vowel` picks |
| Envelopes | attack, decay, sustain and release, one for volume and one for the filter |
| Pitch | vibrato, arpeggio (each tick, like trackers), portamento (`slide`) |
| Filter | an analog-style 24 dB ladder low-pass, or 12 dB low-pass, band-pass and high-pass; cutoff in Hz, resonance, keyboard tracking |
| Distortion | per track (`drive`), and on the whole mix (`master`) |
| Reverb | a stereo Freeverb shared by all tracks, with a send level per instrument |
| Effects | on any track, bus or the whole mix, in any order: drive, EQ, compressor with side-chain, bitcrusher, tremolo, phaser, filter, width, delay, chorus, flanger, reverb, place in 3D (`fx_spatial`), pitch, shimmer, body, tape, transients, limiter, formants |
| Buses | `add_bus` or `route` let tracks play into another, to mix and process them together |
| Samples and MIDI | `load_sample` (WAV, OGG), `load_midi` (`.mid`, with its controllers, and a drum kit from `define_drum`), and `midi_snippet("C4:1/4 E4:1/4 G4:1/2")` |
| Music | named layers that stay in time with each other, `transition_to` another set on the next bar, and stingers on the next beat |
| Mix | pan, volume, fades, mute and solo per track, master volume, soft clipping |

```c
audio.Instrument bass = audio.analog_timbre();   // 3-osc detuned saws + sub square + ladder filter
bass.cutoff = 700;
bass.resonance = 0.6;
bass.drive = 0.4;
audio.set_instrument(2, bass);

audio.note(2, try audio.note_number("A2"), 1.0); // on the next tick
audio.note_at(audio.now() + 8, 2, 45, 0.8);      // 8 ticks later, sample-exact
audio.release(2);
```

**Timing.** The engine runs in SDL's audio callback and counts ticks & beats in samples. Its tick rate defaults to 60 a second, set with `set_tick_rate`, or with `set_bpm` / `set_music_bpm`. Every note, sample loop, MIDI event, quantized stinger, and tracker row lands sample-accurately regardless of frame rate.

**Tracker songs (unlimited patterns, rows, and channels):**

```c
audio.define(1, arp);
try audio.pattern(0, [
    "E-5 0     | A-3 1 40 a37 | A-2 2 | C-2 3",  // note, timbre, volume 0..64, arpeggio +3 +7
    ".         | .            | off   | .",      // "." nothing, "off" release
]);
audio.play_song([0, 1, 2, 3], 6, true);          // order, ticks per row, loop
audio.set_bpm(120, 4);                           // 4 rows a beat
```

A cell's instrument switches the channel's sound, so one channel can play kick, snare and hat (as `examples/audio/synth/song.loki` does). `song_position()`, `song_row()` and `level(ch)` drive displays and meters. Notes are MIDI numbers (60 = C4), and `note_number("F#3")` converts names. `doc/API/media/audio.md` has every call.

---

## Streams and text (`loki:io`)

```c
import "loki:io";        // built in: no library to register
```

**`io.BinaryIO`** is the interface for anything that moves bytes: a file, a socket, a pipe, a buffer. It only knows `binary`:

| `io.BinaryIO` | |
|---|---|
| `read(int count) -> binary!` | up to `count` bytes. It may give fewer at any time; empty means the end |
| `write(binary) -> void!` | all of it, after what was written before |
| `close()` | |

**`io.StringIO`** is a helper object that wraps any `BinaryIO` and turns it into UTF-8 text:

```c
io.StringIO t = io.text(file);
while (!t.at_end()) print(try t.read_line());   // without the line ending, \n or \r\n
try t.write("hp=");
try t.write_line("100");
```

It reads ahead, so after reading through a `StringIO`, don't read from the stream underneath. A character that arrives split between two reads is put back together.

| Also in `loki:io` | |
|---|---|
| `memory(binary) -> MemoryIO` | a `BinaryIO` in memory: `read` takes from the front what `write` added. `contents()` gives what is left. For building packets and save data, and for tests |
| `read_all(from) -> binary!` | everything left in a stream |
| `copy(from, to) -> void!` | the rest of one stream into another, in pieces |
| `join(binary[]) -> binary`, `find_byte(b, value, from) -> int` | fast helpers. Joining many pieces at once beats `+=` in a loop |

Code that saves or sends something should take an `io.BinaryIO`. The same function then works for a file, a socket and a `MemoryIO`.

---

## Saving and sending values (`loki:json`, `loki:pack`, `loki:toml`)

All three turn any value into data and back, guided by its type, with nothing to declare on your classes and structs. `loki:json` writes JSON text. `loki:pack` writes compact binary in the standard [MessagePack](https://msgpack.org) format, which most languages have a library for. `loki:toml` is for settings that people write themselves ([TOML](https://toml.io)): `Settings(try toml.decode(text, type_of(Settings)))`.

```c
import "loki:json";
import "loki:pack";

string text = json.encode(world);             // or encode_pretty(world)
world = World(try json.decode(text, type_of(World)));
                                              // bad data: "player.hp: expected a 'int', got text (line 4)"

try pack.write(file, world);                  // to any io.BinaryIO: a file, a socket, io.memory()
world = World(try pack.read(file, type_of(World)));
```

| | |
|---|---|
| `json.encode(v)`, `json.encode_pretty(v) -> string` | on one line, or indented |
| `json.decode(string, Type) -> Any!` | cast the result to the type you asked for |
| `json.write(to, v) -> void!`, `json.read(from, Type) -> Any!` | one value as the rest of a stream |
| `pack.encode(v) -> binary`, `pack.decode(binary, Type) -> Any!` | plain MessagePack |
| `pack.write(to, v) -> void!`, `pack.read(from, Type) -> Any!` | one value with its length in front (4 bytes, highest first), so any number can follow each other. The error is `.End` when there are no more |
| `pack.max_size` | `pack.read` refuses anything longer (256 MB unless you change it). Lower it for data from a network |

To send several JSON values over one stream, send lines: `encode` never contains a line break, so `io.text(s).write_line(json.encode(v))` pairs with `json.decode(try t.read_line(), ...)`.

**The same on every platform.** The format has no trace of the machine: byte order is fixed, ints are 64-bit, floats come back exactly, and text is UTF-8. Line endings and a byte order mark in edited JSON don't matter.

**Versions.** Fields and enum members are saved by name, so you can reorder them. On loading, unknown fields are ignored and missing ones keep their default. Renaming an enum member breaks old data, and so does renaming a field, unless you tag it `@rename("old_name")`. Fields tagged `@skip` are left out.

**What becomes what:**

- **A class or struct behind `Any` or another interface** is saved with its name as `"$type"`, and comes back as that type. Types from library modules (`fs.LocalFile`) are refused there, in both directions, so data can't create things like file handles.
- **Enums** are text, **runes** one-character text, and **binaries** base64 in JSON. Map keys are text in JSON, whatever their type.
- **`NaN` and infinity** are the texts `"NaN"`, `"Infinity"` and `"-Infinity"` in JSON, which has no numbers for them.
- **Function and `MessageQueue` fields** are left out, and are at their default after loading.
- **An object used in two places** comes back as two objects. One that contains itself, or anything nested more than 256 deep, is a runtime error in `encode`.

**Without a type.** `decode(data, null)` gives whatever is there: ints, floats, strings, bools, `null`, `json.Array` (`Any[]`) and `json.Object` (`map[string]Any`). A slice or map held in an `Any` also comes back as these.

JavaScript and some other JSON readers round ints beyond 2^53. Send those as strings if such a program reads them.

---

## The files of a program (`loki:app`)

```c
import "loki:app";

Texture hero = try load_texture(app.assets.path("hero.png"));     // in assets/ next to the script: only to read
try app.state.write_text("save.json", json.encode(game));         // in state/: what the program saves
string text = try app.system.read_text(sys.args()[0]);            // anywhere else
```

`assets` and `state` are found wherever the program is started, and neither can be left. `state` can begin as a copy of `assets/skeleton`. See [`loki:app`](doc/API/sys/app.md).

## Files and folders (`loki:fs`)

```odin
import loki_fs "loki/fs"

loki_fs.register(vm)          // before vm_load; the runner does this. Needs no SDL
```

Two interfaces, `fs.Path` and `fs.File`, stand between a script and wherever its files live. Code that takes an `fs.Path` works with any provider: local folders, a network protocol, or a sandboxed virtual filesystem. Local folders and zip archives are built in:

```c
import "loki:fs";
import "loki:io";

fs.Path saves = try fs.local("saves");             // .NotFound if it doesn't exist
fs.File f = try saves.create("slot1.txt", "rw");
try io.text(f).write("level=3");
for (fs.Path p : try saves.list("*.txt")) print(p.name, try io.text(try p.open("r")).read_all());
```

| `fs.Path` | |
|---|---|
| `type`, `name` | `fs.PathType.File` or `.Directory`; its own name, without the folder |
| `list(pattern) -> fs.Path[]!` | entries matching a `like` pattern (case matters), sorted; `""` or `"*"` for all |
| `mkdir(name) -> fs.Path!` | the new folder, or the one already there |
| `rmdir(name) -> fs.Path!` | removes an empty folder and returns the folder it was in |
| `create(name, mode) -> fs.File!` | makes the file if it's missing, and opens it. An existing file keeps its contents |
| `open(mode) -> fs.File!` | opens the file this path stands for |

| `fs.File` | |
|---|---|
| `type`, `name` | as above |
| `read(int count) -> binary!` | the next `count` bytes: fewer at the end of the file, then empty |
| `write(binary) -> void!` | the first call replaces the contents and later calls continue, so a loop can write a file in pieces. With `a` in the mode, every call adds to the end |
| `close()` | no more reading or writing |
| `delete() -> void!` | |

Zip archives (`.zip`, `.pak`) are a second provider: `fs.zip(path)` opens one, read-only unless you add `true`, `fs.zip_create(path)` makes one, and `fs.zip_bytes(binary)` reads one from memory.

A file is an `io.BinaryIO`, so it only deals in bytes. Wrap it with `io.text(file)` to read and write text (see `loki:io` above).

- **Modes** combine `r` (read), `w` (write, delete) and `a` (write at the end). Opening never empties a file. Local files aren't held open between calls, so a forgotten `close()` does no harm, but each call opens the file again: read in large pieces, or through `io.text`, which reads ahead.
- **Errors** are `.NotFound`, `.Exists`, `.Denied`, `.Invalid`, `.Closed` or `.Failed`.
- **Names** are single names. Separators, `..` and characters Windows can't store are refused, so the methods of a path don't name anything outside it. Links are followed, and any script can call `fs.local` on another folder, so this alone is not a sandbox.
- **Your own provider** is any two classes with these members; interfaces are duck-typed, so nothing has to be declared. Write it in Loki, or as a host library like `loki/fs/fs.odin`.

---

## Connections (`loki:net`)

```odin
import loki_net "loki/net"

loki_net.register(vm)         // before vm_load; the runner does this. Needs no SDL
defer loki_net.shutdown()     // before vm_destroy, which waits for spawned functions
```

TCP clients and servers, and TLS 1.3 clients. A `net.Connection` is an `io.BinaryIO`, so text, JSON and `loki:pack` work over it as they do on a file:

```c
import "loki:net";
import "loki:pack";

net.Connection c = try net.connect("localhost", 4000);
defer c.close();
try pack.write(c, Move{"ann", 1, 2});
Move answer = Move(try pack.read(c, type_of(Move)));        // waits for it

net.Listener server = try net.listen("localhost", 4000);    // "" instead accepts other computers too
net.Connection client = try server.accept();                // waits for a client
```

| | |
|---|---|
| `net.connect(host, port) -> net.Connection!` | gives up after 10 seconds |
| `net.connect_tls(host, port) -> net.Connection!` | the same over TLS 1.3, checked against the system's certificates |
| `net.listen(address, port) -> net.Listener!` | port 0 picks a free one |
| `net.Connection` | `address`, `port`, `is_tls`, `timeout` (ms, 0: none), `read`, `write`, `close`, `ready(ms)`, `finish()` |
| `net.Listener` | `address`, `port`, `accept()`, `ready(ms)`, `close()` |

- **Calls wait.** In a game loop ask `ready(0)` first, or let a spawned function wait. Connections and listeners can be sent to spawned functions, and closing one in another thread ends the wait.
- **Close what you open.** The other side only notices when you do. The runner closes what is left when the program ends.
- **No UDP,** and servers can't accept TLS.

`doc/API/net/net.md` lists every call and error, and `doc/HOWTO/networking.md` has a client, a server, and both ways to network a game. `loki:http`, `loki:nats`, `loki:redis` and `loki:mqtt` are built on these connections.

---

## More modules

`doc/API` has a page for each. These are part of every VM:

| | |
|---|---|
| [`loki:math`](doc/API/data/math.md) | noise (simplex, fractal, ridged, cellular, tileable), easing curves, angles, smoothing, and a random generator you can seed and save |
| [`loki:regex`](doc/API/data/regex.md) | find, replace and split with regular expressions |
| [`loki:encode`](doc/API/data/encode.md) | base64, hex, CSV, INI, CRC32, SHA-256, BLAKE2b |
| [`loki:compress`](doc/API/data/compress.md) | LZ4, zlib and gzip |
| [`loki:texture`](doc/API/media/texture.md) | pictures from recipes, without image files: single ones, seamless tiles, chunks of an endless plane. Ready-made recipes are in `std:art/shiny` |
| [`loki:vector`](doc/API/media/vector.md) | drawings of paths, curves, texts and gradients, sharp at any size, whose parts can be moved and clicked. Reads SVG |
| [`loki:stats`](doc/API/data/stats.md) | statistics of `float[]`: quantiles, histograms, line fits, and summaries that merge |
| [`loki:tokens`](doc/API/data/tokens.md) | a tokenizer for small languages of your own: say what comments, texts and symbols look like |
| [`loki:uuid`](doc/API/data/uuid.md) | UUIDs, version 4 and 7 |
| [`loki:argparse`](doc/API/sys/argparse.md) | command-line options, subcommands and `--help` |

These are host packages, registered like `loki_fs`. Both runners include them:

| | |
|---|---|
| [`loki:http`](doc/API/net/http.md) | HTTP and HTTPS requests, and WebSockets, as a client |
| [`loki:nats`](doc/API/net/nats.md), [`loki:redis`](doc/API/net/redis.md), [`loki:mqtt`](doc/API/net/mqtt.md) | clients for these message brokers and stores |
| [`loki:data`](doc/API/data/data.md) | SQLite, Postgres, and columnar tables for large amounts of data, both queried with `from` |
| [`loki:time`](doc/API/sys/time.md) | dates, times, durations, time zones, and display in the user's locale |
| [`loki:sys`](doc/API/sys/sys.md) | arguments, environment, standard streams, running other programs |
| [`loki:vm`](doc/API/runtime/vm.md) | running Loki scripts inside a script, each in its own VM: plugins, mods, `vm.exec(source)` |
| [the bastion](doc/API/runtime/bastion.md) | limiting what a script can do: `loki -bastion:root=game main.loki`, or a policy for a plugin |
| [`loki:term`](doc/API/sys/term.md) | colours, keys, tables, progress bars and menus in a terminal; [`std:ui/tui`](doc/API/std/ui.md#stduitui) has them with themes, [`std:ui/cells`](doc/API/std/ui.md#stduicells) runs games there, and [`std:ui/forms`](doc/API/std/ui.md#stduiforms) asks for the fields of a struct |
| [`loki:markdown`](doc/API/data/markdown.md) | Markdown to HTML, terminal text and other formats, or to a tree |
| [`loki:csg`](doc/API/media/csg.md) | solids built by cutting and joining, their meshes and collision, TrenchBroom `.map` levels, `.obj` and `.stl` files |
| [`loki:asm`](doc/API/runtime/asm.md) | x86-64 assembler, W^X JIT runner (`CodeBuf`), and standalone ELF64/PE64 emitter |
| [`loki:ui`, `loki:ui_themes`](doc/API/media/ui.md) | windows, buttons, sliders, tabs and text fields, with themes and replaceable drawing |
| [`loki:themes`](doc/API/media/themes.md) | the colours of 52 themes, for a terminal and for a window |

`loki:ui_sdl` draws `loki:ui` with SDL3: in 2D, over 3D, or on a surface inside a 3D scene.

---

## Limitations / ideas for next steps

- Captured variables are copies. Capture a class to share mutable state.
- Only the function that has the `yield` stops, not one that it calls: that has to be a generator too. `async` and `await` for files and connections don't exist yet.
- An iterator that is dropped before its end, without a loop or `close()`, doesn't run its `defer`s.
- `int[](int)` returns an `int[]`. Write a slice of functions through a signature: `signature int F(int x);  F[] fs;`.
- Patterns backtrack, so a pattern with many stars against a long string can be slow. That's fine for commands and file names.
- Character functions scan from the start of the string: `char_at`, `substr` and slice checks are O(n) in the string's length. That's fine for UI text, but loop with `for (string ch : s)` over long text instead of calling `char_at` in a loop.
- Freeing a very long chain of objects (for example a 100,000-node linked list) recurses once per node, as do the collector's traversals. That's fine for game-sized data, and an explicit work list would remove the limit.
- The value stack is fixed at 64K slots, with 256 slots of headroom per frame for expression temporaries.
- Interface dispatch looks methods up by name on each call. An inline cache per call site (type → func) would make it O(1).
- Module names can't be shadowed selectively: a local named like an import hides the whole module in that scope.
- `import` reads files when `vm_load` runs. For a game that ships scripts in an archive, set `vm.read_file`.
- One VM per thread at a time: the active collector is tracked in a thread-local variable.
