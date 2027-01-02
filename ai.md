# Loki Programming Language — AI Quick Reference

**Loki** is a statically typed, C-syntax scripting language.
**For small local models:** Sections 1–8 are the core language and coding rules. The optional module/API index and project templates are in [ai-recipes.md](ai-recipes.md); use only the relevant parts.

**Code-generation rules:**
1. Copy Loki syntax from this file or a named example; **never** substitute syntax from C, C++, C#, Go, Python, Rust, or JS.
2. Do not invent module names, functions, fields, or parameter order. If an API is not shown here, check its `doc/API/` page or a named example; if neither is available, ask rather than guess.
3. Put entry-point logic in `main()` for scripts or `init()`/`frame()` for apps. Declarations and tests may be top-level; do not write free-standing top-level statements.
4. `try f()` propagates failure, so its containing function returns `T!` (or `void!`). A call handled with `catch` does not require a fallible containing function.
5. Prefer the smallest complete change. Verify with `loki -check script.loki` and, when tests exist, `loki -test script.loki`; fix errors rather than guessing at syntax.

---

## 1. Critical Pitfalls (Do NOT Write → Write This)

| Do NOT write (WRONG) | Write this in Loki (CORRECT) |
|---|---|
| `let x = 1;`, `var x = 1;`, `x := 1;` | `int x = 1;` or `auto x = 1;` (`const int X = 1;` for constants) |
| `double`, `long`, `char`, `uint`, `str` | `float` (`f64`), `int` (`i64`), `rune`, `u64`, `string` |
| `None`, `nil`, `True`, `False` | `null`, `true`, `false` |
| `func f(a)`, `def f(a):`, `fn f(int a) -> int` | `int f(int a) { return a; }` (return type first, no keyword) |
| `typedef fn(int) -> int Op;` / `fn(int x) -> int { ... }` | `signature int Op(int x);` / `x => x + 1` or `int(int x) => x + 1` |
| `int arr[4];` | `int[4] arr;` (fixed-size value array) or `int[] arr;` (dynamic slice) |
| `new Player()` | `Player{}` or `Player{.hp = 100}` (no `new` keyword) |
| `class Player { int hp = 100; }` | Fields have no defaults: `class Player { int hp; }` and `Player{.hp = 100}` |
| `class Enemy extends Entity` | No inheritance — use composition + duck-typed `interface` |
| `for (int x in nums)` | `for (int x : nums)` (`:` in `for` loops; `in` is ONLY in `[x for x in nums]`) |
| `"score: " + score` | `"score: " + string(score)` or `format("score: {}", score)` (no implicit int→string) |
| `printf("%d\n", x)` or `f"{x}"` | `print("x =", x);` or `format("x = {:.2f}", x)` |
| `a.length`, `a.size()`, `a.append(x)` | `a.len`, `a.push(x)`, `a.pop()`, `a.remove(i)`, `a.clear()` |
| `void add(int[] xs, int x) { xs.push(x); }` | Slice headers pass by value — **return it**: `int[] add(int[] xs, int x) { xs.push(x); return xs; }` |
| `try { f(); } catch (e) {}` or `throw err;` | `auto v = try f();` or `auto v = f() catch fallback;` or `return error(.Invalid, "msg");` |
| `match` or `string[] NAMES` to turn an enum into words | `e.name`, `e.description`: write the words in the enum |
| Calling `T!` function without `try`/`catch` | Must handle every `T!` return with `try` or `catch` |
| `struct Node { Node next; }` or `my_struct == null` | `struct` is a non-null value type; use `class` for references, `null`, or recursion |
| `this.x = 5;` inside a `struct` method | `this` is read-only in `struct` methods: return `this with { x = 5 };` (use `class` to mutate) |
| `match (x) { case 1: a(); break; }` | `match` **never falls through** (no `break` needed; multi-match: `case 1, 2:`) |
| `#include <stdio.h>` or `import fs;` | `import "loki:fs";` (double-quoted string + `;`; prefix is the last path segment: `fs.`) |
| `import "std:physics2d";`, `import "std:font";` | Subfolder modules need the full path: `import "std:2d/physics2d";`, `import "std:art/font";` (still accessed as `physics2d.`, `font.`) |
| `fs.read_file("a.txt")` | `string s = try app.state.read_text("a.txt");` (`import "loki:app";`), or for any path: `auto p = try fs.local("a.txt"); auto f = try p.open("r"); defer f.close(); string s = try io.text(f).read_all();` |
| `import "sdl";` for 2D drawing | 2D SDL3 globals (`window_open`, `poll_event`, `clear`, `present`, `fill_rect`, `key_down`) need **no import** |
| `load_texture("hero.png")` in zero-asset games | Generate art/fonts/audio with `std:art/sprites`, `std:art/font`, `std:art/shiny`, `std:audio/sfx` |

---

## 2. Entry Points & CLI

- **CLI / script:** `void main()`, `int main()`, `void! main()`, or `int! main()`.
- **Game / interactive app:** `bool frame(float dt)` (return `false` to quit). Optional: `bool init()` / `bool! init()`, `void tick()` (fixed 60 Hz), `void shutdown()`. Keep cross-frame state in top-level variables.
- **Commands:**
  - `loki -init apps/critter` — **start every new program with this**: makes the folder with `critter.loki`, `meta.toml`, `assets/`, and it runs. `loki -init -game apps/critter`: with a window, `init()` and `frame()`. The folder must not exist yet
  - `loki -check script.loki` — type-check only (fast, no execution)
  - `loki -format script.loki` — fix indentation and spacing (also a folder; changes only the layout)
  - `loki -test script.loki` — run all `test "name" { ... }` blocks
  - `loki script.loki [-- args...]` — run script or SDL3 app
  - `loki critter` — run a folder: `main` in `critter/meta.toml`, else `critter/critter.loki` (also `loki -check critter`, `loki -test critter`, `loki-tp critter`). See "Programs as Folders" below
  - `loki -bastion:root=DIR script.loki` — sandboxed execution
  - `loki -bastion critter` — run a folder locked, as its bundle would run. Prints `[bastion] denied ...` for what a bundle may not do. Try this before `-bundle`. `loki -check critter` prints `note: ...` with the lines to add to `[bastion]` in `meta.toml`
  - `loki -bundle critter` — make `critter.fenrir`, one file with scripts and `assets/`; `loki critter.fenrir` runs it locked: only `app.assets`, `app.state` and files that the user names as arguments, picks in a dialog or drops work; other files and the network give `.Denied`, unless `meta.toml` asks and the user says yes: `[bastion]` with `net = ["host:443"]`, `listen`, `clipboard = true`, `desktop`, `system`, `why = "..."`
  - `loki-tp script.loki -o app.exe` — build standalone binary. For a folder: `loki-tp critter -o out/critter.exe`, with `critter/assets` packed in it and the SDL3 DLLs put next to it
  - If `python` is unavailable, use `uv run --offline --python 3.15 --no-project python` for Python commands.

### Programs as Folders: `apps/` and `examples/`

| Folder | What is in it | Put yours here when |
|---|---|---|
| `apps/NAME/` | complete games and tools | it is a program to use or play |
| `examples/NAME/` | small programs that each show one pattern | it shows how to do one thing |

```text
apps/critter/
  critter.loki    the program: has the folder's name, and main() or frame()
  rules.loki      a module of it: import "rules.loki"; then rules.step(...)
  meta.toml       name = "Critter"   version = "1.0"   id = "me.critter"   icon = "icon.png"
  assets/         files that come with it, read only:  app.assets.path("map.txt")
  state/          files that it writes, made by itself: app.state.write_text("save.txt", s)
```

- Make it with `loki -init apps/critter` (or `-init -game`), then edit `critter.loki`. Don't write `meta.toml` by hand.
- Run from the root of the repository: `loki apps/critter`. Arguments for the program: `loki apps/critter -- a b`.
- Keep the rules in a module that has no window, and test them: `loki -test apps/critter` also runs the tests of its modules.
- Write paths with `app.assets` and `app.state` only. Never `"apps/critter/..."`: a bundle has no such folder.
- `assets/` in the root of the repository holds files to share (now: `assets/fonts/`, Noto Sans with symbols and emoji). No program can load from it: **copy** the files that you need, and their licence, into `apps/NAME/assets/`, then use `app.assets.path("NotoSans-Regular.ttf")`. Copy only what is used: a bundle packs all of it.
- Before you write something new, read the nearest program and copy its shape:

| To make | Read |
|---|---|
| 2D game with levels, title, pause | `apps/platformer/` (`play.loki` rules, `levels.loki` levels as text, `platformer.loki` window) |
| 2D game in one file | `examples/2d/sdl/sdl.loki`, `apps/loderunner/loderunner.loki` |
| cards, dragging with the mouse, undo, a toolbar | `apps/solitaire/solitaire.loki` |
| turns, maps from a seed, a saved game | `apps/roguelike/` (`rules.loki`), `examples/data/saving/`, `examples/games/procgen/` |
| first-person 3D game | `apps/dungeon/`, `examples/3d/shooter/` |
| 3D racing or flying | `apps/speed/`, `examples/3d/scenes/playground.loki` |
| 3D scene, water, sky, trees | `examples/3d/scenes/scene.loki`, `examples/3d/scenes/shore.loki`, `examples/3d/sky/`, `examples/3d/foliage/` |
| cutscenes, guards, things that wait | `apps/heist/night.loki` |
| grid game, terminal and window | `examples/ui/cells/` |
| music and synth sounds | `apps/tracker/`, `examples/audio/synth/song.loki`; sound effects: `examples/audio/sfx/`; 128 instruments: `examples/audio/gm/` |
| map of the world, places, GPX | `apps/atlas/` |
| the real world as files for a game | `apps/geofetch/` (`preview.loki` reads every layer); a game in them: `apps/explorer/country.loki`, `settle.loki`; its animals: `wildlife.loki` |
| walk, drive, sail and fly in one game world, with solid houses, trees, roads and water | `apps/explorer/travel.loki` |
| a random biome as a game world: chunks from a thread, trees as copies, animals in poses | `examples/3d/biome/biome.loki` (small); `apps/explorer/wilds.loki`, `growth.loki` |
| 3D people: TOML examples, random ones, a village | `examples/3d/humanoid/humanoid.loki` (small); `std/3d/humanoid.loki`, `std/life/humanoid_genes.loki` |
| 3D aliens: eleven body plans from genomes, a hive of them | `examples/3d/alien/alien.loki`; `std/3d/alien.loki`, `std/life/alien_genes.loki` |
| play or show `.mid` files | `apps/midi/` (`song.loki` reads one: channels, bars, lyrics; `midi.loki` window) |
| windows with buttons and sliders | `examples/ui/widgets/ui_demo.loki` |
| command-line tool | `examples/cli/term/cli.loki`, `examples/cli/words/` |
| files, JSON, SQL and columns | `examples/data/files/`, `examples/data/saving/`, `examples/data/queries/` |
| network, MQTT | `examples/net/chat/`, `examples/net/mqtt_data/` |
| plugins in their own VM | `examples/runtime/plugins/` |

`apps/daft/` and `apps/explorer/` are big (2,800 and 11,300 lines): open them only for one question at a time.

---

## 3. Core Types, Functions & Lambdas

```c
// Primitives (always zero-initialized)
int    a = 42;             // i64; also i8, i16, i32, i64
u8     b = 255;            // unsigned: u8, u16, u32, u64
float  c = 3.14;           // f64; also f32, f64
bool   d = true;           // true | false
string s = "hello";        // immutable UTF-8; raw multiline: `line 1\nline 2`
binary bin = binary("hi"); // immutable byte sequence
rune   r = 'é';            // Unicode code point

// Numeric literals: 1_000_000, 0xFF_80, 0b1010_0101
// Implicit cast: ONLY int -> float. All others are explicit: f32(c), int(c), u8(a), string(a).

// Containers
int[]          nums = [1, 2, 3];             // dynamic slice (make(int[], 10) for 10 zeros)
f32[4]         quat = [0.0, 0.0, 0.0, 1.0];  // fixed-size value array. quat[:] gives f32[], but a COPY: a function that fills it changes nothing here
map[string]int bag  = {"gold": 50};          // insertion-ordered hash map

// Constants & inference
const int MAX_HP = 100;
auto label = "Loki";

// Functions (trailing default arguments allowed)
int add(int x, int y = 1) { return x + y; }

// Signatures, function types, aliases, and lambdas (captures are read-only value copies)
signature int IntOp(int x);                  // named function type (also generic: Compare<T>(T a, T b))
IntOp mul2 = x => x * 2;                     // inferred from target (arg, field, var, return)
auto less = bool(int a, int b) => a < b;     // explicit when no target: Ret(Params) => expr
void(int) show = n => { print(n); };         // unnamed type: Ret(Types); `{` after `=>` is always a block
alias Fields = map[string]Any;               // type alias

// Callable behaviour in a field (`this` as first parameter of a free function)
interface Entity { void update(float dt); }
class Walker { float x, speed; Entity.update update; }      // field satisfies Entity.update
void wander(Walker this, float dt) { x += speed * dt; }     // bare names access fields
Walker w = {.speed = 10, .update = wander};                 // w.update(0.1) passes w as `this`
```

---

## 4. `class` vs `struct`, `with`, Generics, Interfaces & Enums

```c
// VALUE TYPE: copy-on-write, never null, structural ==, map-key eligible, read-only `this` in methods.
struct Vec2 {
    float x, y;
    float len() { return sqrt(x * x + y * y); }
    Vec2 scaled(float k) { return this with { x = x * k, y = y * k }; }
}

// REFERENCE TYPE: heap-allocated, nullable (default null), identity ==, mutable methods.
class Player {
    @rename("hp")            // field tag for loki:json / loki:pack (also @skip)
    int health;              // no defaults for fields: 0, "", false, null until a literal sets them
    Vec2 pos;
    void move(float dx, float dy) { pos.x += dx; pos.y += dy; }
}

// Literals, `with`, and `..spread`
Vec2 v1 = Vec2{3.0, 4.0};                 // positional
Vec2 v2 = Vec2{.y = 1.0, .x = 2.0};       // named (leading dot optional: { x = 2.0, y = 1.0 })
Vec2 v3 = v1 with { y = 9.0 };            // copy with overrides (works on struct & class)
Vec2 v4 = Vec2{ ..v1, .x = 7.0 };         // spread copy

// POD raw bytes (for GPU / net / binary files)
int sz = sizeof(Vec2);
binary raw = binary(v1);
Vec2 back = Vec2(try from_bytes(type_of(Vec2), raw));

// Generics (class, struct, interface, functions, methods)
struct Pair<A, B> { A first; B second; }
class Pool<T> { T[] items; void add(T x) { items.push(x); } }
T first<T>(T[] xs) { return xs[0]; }      // inferred: first([10, 20])

// Duck-typed interfaces (no `implements` keyword)
interface Area { float area(); }          // its parameters may have defaults: void draw(string s, int color = 0);
void show(Area a) {
    print(a.area());
    if (a is Vec2 v) print(v.x);          // smart `is` check + binding
}

// Enums
enum State { Idle, Run = 2 "On the run", Jump }    // name, value, description: the last two may be left out
State st = .Run;                          // shorthand when type is known, or State.Idle
print(st.name, st.value, st.description); // Run 2 On the run. Description by default: NeonCity -> "Neon City"
State s2 = State.from_name("Jump") catch .Idle;    // State!; also State.from_value(2). State(2) is unchecked
for (State s : State.values) print(s);    // also State.names, State.descriptions (string[], for menus)

// Tagged unions are separate from enums; they have no enum values or descriptions.
union Action { Idle, Move(float x, float y), Say(string text) }
Action a = Action.Move{.x = 3, .y = -1};  // each payload variant has named typed fields
match! (a) {                              // every variant; payload cases bind the payload
    case .Idle: print("idle");
    case .Move p: print(p.x, p.y);        // p has generated value type Action.Move
    case .Say p: print(p.text);
}
```

`union Name { Empty, Variant(Type field, ...) }` defines alternatives; construct with `Name.Variant{.field = value}`. Use `case .Variant payload:` to bind a non-empty payload; a payload binding is one variant per case. `match!` requires all variants, and requires payload bindings for non-empty variants; `default:` makes it non-exhaustive. Payload records can satisfy consumer-defined structural interfaces; the union defines no standard metadata fields. Reflection uses `Type.variants` (`TypeVariant.name` and `.payload`), not enum descriptions.

---

## 5. Control Flow, Generators, Error Handling (`T!`) & Null Safety

```c
// Loops (ALWAYS `:` in for-each loops)
for (int i = 0; i < 10; i++) { ... }
for (int i : 0..10) { ... }               // half-open [0, 10)
for (int x : nums) { ... }                // slice elements
for (int i, int x : nums) { ... }         // index and element
for (string k, int v : bag) { ... }       // map keys and values (insertion order)
for (string ch : s) { ... }               // grapheme characters (`rune r` for code points)
while (cond) { ... }

// Generators (`yield` -> Iter<T> or TryIter<T>)
Iter<int> evens() { int n = 0; while (true) { yield n; n += 2; } }
for (int n : evens()) { if (n > 10) break; print(n); }
// Fallible generator returns `TryIter<T>` (NOT `Iter<T>!`), looped with: for (string l : try lines(p)) { ... }

// Match (NO fallthrough; multi-value, ranges, globs, type cases)
match! (st) {                            // `match!` enforces exhaustive enum or union cases
    case .Idle, .Run: print("ground");
    case .Jump:       print("air");
}
match (line) {
    case like "give * to *" (item, who): print(who, item); // glob (`ilike` ignores case)
    case "quit": return;
    default: print("unknown");
}
match (any_or_iface) {
    case Player p if p.health > 0: print(p.health);
    default: print("other");
}

// Error handling: fallible functions return T! (or void!)
// ErrorKind: .Failed, .NotFound, .Exists, .Denied, .Invalid, .Closed, .Timeout, .Unreachable, .End
int! parse_port(string text) {
    int p = try parse_int(text);          // propagates Error (caller must return T!)
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;
}
int p1 = parse_port("8080") catch 80;     // fallback expression
int p2 = parse_port("bad") catch (e) {    // block handler (`e.kind`, `e.message`)
    print("err:", e.message);
    return 80;
};

// Defer (LIFO cleanup on scope exit, return, try-error, break, continue)
defer f.close();
defer { cleanup(); }

// Null safety (on nullable types: class, interface, Any, MessageQueue)
Player who = maybe_player ?? Player{};    // null coalescing
int hp = maybe_player?.health;            // null-conditional (yields zero value if null)
```

---

## 6. Slices, Maps, Pipes, Comprehensions & Queries

```c
// Slices
int[] a = [3, 1, 2];
a.push(4);                // append
int last = a.pop();       // remove & return last
a.remove(0);              // remove at index
a.clear();
int[] sub = a[1:3];       // view slice (no copy)
int[] zeros = make(int[], 8);
sort(a);                  // ascending in-place
sort(a, (x, y) => x > y); // custom comparator

// Maps
map[string]int m = {"a": 1};
m["b"] = 2;
bool ok = m.has("a");
int  v  = m.get("missing", -1);
m.remove("a");
string[] ks = m.keys();
int[]    vs = m.values();

// Function pipe (`|>`): x |> f(a) == f(x, a)
string clean = "  Hi-There  " |> strings.trim |> lower;

// List comprehension (uses `in`)
int[] doubled = [x * 2 for x in nums if x % 2 == 0];
// Items with a field `kind` and a variable `kind`: a bare `kind` is a compile error. Write i.kind, and name the variable differently
Item[] same = [i for i in items if i.kind == wanted];

// Query pipeline (works on T[], Iter<T>, data.Table<T>, data.ColumnTable<T>, data.Batch<T>)
// Stages: where | [left] join src [as b] on cond | derive { k = expr }
//         | group keys... aggregate { k = agg } | aggregate { ... } | distinct [by ...]
//         | order expr [asc|desc] | skip n | take n | select expr | union [all] | intersect | except | to_batch
// Aggregates: count(), count_distinct(x), sum(x), avg(x), min(x), max(x), stddev(x), variance(x), median(x), quantile(x, q), corr(x, y)
auto top = from scores as s
    |> where s.points >= 50
    |> order s.points desc
    |> take 5
    |> select s.name;
```

---

## 7. Concurrency (`spawn`) & Built-in Tests (`test`)

```c
// OS-thread worker; MessageQueue copies values (no shared memory)
void worker(MessageQueue q, Any init_state) {
    while (true) {
        Any msg = q.recv();               // blocks; null when parent closes
        if (msg == null) break;
        q.send(int(msg) * 2);
    }
}
MessageQueue q = spawn(worker, null);
q.send(21);
int ans = int(q.recv());                  // 42 (use q.try_recv() to poll)
q.close();

// Tests (`loki -test file.loki`; body is `void!` so `try` works)
test "addition works" {
    assert(add(2, 3) == 5, "expected 5");
}
```

---

## 8. Built-in Globals (No Import Needed)

- **General:** `print(...)`, `format(tmpl, ...)` (`{}` / `{:.2f}` / `{:03d}` / `{:8}` / `{:>8}` / `{:^8}` / `{:02X}` / `{:.0%}`), `assert(cond [, msg])`, `sort(xs [, cmp])`, `error(ErrorKind, msg)`, `clone(x)`, `collect()`, `make(T[], n)`, `spawn(func, state)`, `sizeof(T)`, `from_bytes(Type, binary)`, `type_of(T_or_val)`, `find_type(name)`, `items_of(v)`, `keys_of(m)`
- **Math:** `PI`, `TAU`, `sqrt`, `pow`, `abs`, `sign`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan2`, `log`, `log2`, `log10`, `exp`, `floor`, `ceil`, `round`, `min`, `max`, `clamp`, `lerp`, `move_toward`, `remap`, `wrap`, `is_nan`, `is_inf`, `imin`, `imax`, `iabs`, `rand()`, `rand_int(lo, hi)`, `rand_seed(seed)`
- **Text & UTF-8:** `char_count`, `chars`, `char_at`, `substr(s, first, count)`, `truncate`, `reverse`, `text_width`, `is_char_boundary`, `upper`, `lower`, `str_find(s, sub)`, `parse_int(s)` (`int!`), `parse_float(s)` (`float!`), `char(rune)`, `rune_count`, `runes`, `runes_to_string`, `rune_at`, `utf8_valid`, `is_utf8`, `decode_utf8`
- **2D SDL3 (in `loki` runner, no import):** `window_open(title, w, h)`, `window_open_3d(title, w, h)`, `window_width()`, `window_height()`, `poll_event(ev)`, `key_down(Key.A)`, `mouse_x()`, `mouse_y()`, `mouse_down(1)`, `set_color(r, g, b, a)`, `clear()`, `present()`, `fill_rect(x, y, w, h)`, `draw_rect(...)`, `fill_rounded_rect(...)`, `fill_circle(x, y, r)`, `draw_line(x1, y1, x2, y2)`, fonts: `f = builtin_font()` (8x8, ASCII) or `try load_font(path, size)`, then `f.draw(s, x, y, 0xffffff, alpha, scale)`, `f.center`, `f.right`, `f.width(s)`, `f.line_height()`, `f.wrap(s, wide)` (x, y = top left of the line), `load_texture(path)`, `draw_texture(tex, x, y, w, h)`, `smooth_texture(tex, bool)`, `create_canvas(w, h)`, `set_target(tex_or_null)`

---

## Optional module and project examples

The module API index and full starter templates are in [ai-recipes.md](ai-recipes.md). Include only the relevant parts when a task needs a module or project template.
