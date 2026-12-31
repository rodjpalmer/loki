# Loki Programming Language — AI Quick Reference

**Loki** is a statically typed, C-syntax scripting language.
**Rules for generating Loki code:**
1. Follow the exact syntax below — **never** guess C, C++, C#, Go, Python, Rust, or JS syntax.
2. Put all executable code inside `void main()` / `void! main()` (CLI) or `bool! init()` + `bool frame(float dt)` (apps/games) — **no top-level statements**.
3. If a function uses `try`, its return type **must** end with `!` (`void!`, `int!`, `bool!`).
4. Always verify with `loki -check script.loki` (and `loki -test script.loki` if tests exist) and fix all errors.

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
| `switch` or `string[] NAMES` to turn an enum into words | `e.name`, `e.description`: write the words in the enum |
| Calling `T!` function without `try`/`catch` | Must handle every `T!` return with `try` or `catch` |
| `struct Node { Node next; }` or `my_struct == null` | `struct` is a non-null value type; use `class` for references, `null`, or recursion |
| `this.x = 5;` inside a `struct` method | `this` is read-only in `struct` methods: return `this with { x = 5 };` (use `class` to mutate) |
| `switch (x) { case 1: a(); break; }` | `switch` **never falls through** (no `break` needed; multi-match: `case 1, 2:`) |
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
| 3D people: presets, random ones, a village | `examples/3d/humanoid/humanoid.loki` (small); `std/life/humanoid.loki`, `std/life/humanoid_genes.loki` |
| 3D aliens: eleven body plans from genomes, a hive of them | `examples/3d/alien/alien.loki` (small); `std/life/alien.loki`, `std/life/alien_genes.loki` |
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
```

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

// Switch (NO fallthrough; multi-value, ranges, globs, type cases)
switch! (st) {                            // `switch!` enforces exhaustive enum cases
    case .Idle, .Run: print("ground");
    case .Jump:       print("air");
}
switch (line) {
    case like "give * to *" (item, who): print(who, item); // glob (`ilike` ignores case)
    case "quit": return;
    default: print("unknown");
}
switch (any_or_iface) {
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

## 9. Modules Cheat Sheet

Always import with `import "collection:path";` — access via the **last segment** (or alias with `import alias "collection:path";`).

### `std:` Core & Shared Game Modules

Folders: `std:life/` (`fauna`, `genes`, `fauna_genes`, `humanoid`, `humanoid_genes`, `alien`, `alien_genes`, `texture_genes`, `flora_genes`, `building_genes`, `biome`, `tufts`, `foliage`), `std:art/` (`shiny`, `color`, `sprites`, `font`), `std:game/` (`actions`, `scene`, `saves`, `procgen`, `nav`, `weather`), `std:earth/` (`geo`, `tiles`, `terrain`, `places`, `region`, `nature`, `slippy`), `std:ui/` (`forms`, `forms_ui`, `cells`, `cells_ui`, `tui`, `themes_ui`, `vector_ui`), `std:audio/`, `std:2d/`, `std:3d/`. Only `strings`, `slices`, `path`, `set`, `queue`, `signal`, `iter`, `coro`, `vec2`, `vec3`, `spline`, `timer`, `tween`, `lasm` are without a folder.

| Import | Prefix | Key API |
|---|---|---|
| `std:strings` | `strings.` | `trim`, `split`, `join`, `replace`, `starts_with`, `ends_with`, `contains`, `lines`, `words`, `pad_left`, `pad_right`, `pad_int`, `before`, `after` |
| `std:slices` | `slices.` | `index_of`, `contains`, `find`, `any`, `all`, `min_by`, `max_by`, `copy`, `concat`, `reversed`, `chunks`, `shuffled` |
| `std:path` | `path.` | `join`, `normalise`, `base`, `dir`, `ext`, `stem`, `with_ext`, `parts`, `is_absolute`, `relative`, `is_inside` |
| `std:set` / `std:queue` / `std:signal` | `set.` / `queue.` / `signal.` | `Set<T>`, `Queue<T>`, `PriorityQueue<T>`, `Signal<T>` |
| `std:iter` | `iter.` | Lazy `Iter<T>` steps: `of`, `range`, `where`, `each`, `take`, `skip`, `take_while`, `chain`, `zip`, `chunks`; sinks: `all`, `count`, `fold`, `any`, and with an error if there is none: `try iter.first(it)`, `try iter.find(it, x => x > 5)`; `flat_map`. For a `TryIter<T>`: `try_where`, `try_each`, `try_all`... |
| `std:coro` | `coro.` | Coroutine scripts (`coro.Script`): `wait(s)`, `until(cond)`, `over(s, void(float))`, `all([..])`, `any([..])`, `group()` (`start`/`step`/`clear`) |
| `std:vec2` / `std:vec3` / `std:spline` | `vec2.` / `vec3.` / `spline.` | 2D/3D vectors and smooth Catmull-Rom paths (`spline.closed`, `spline.path`) |
| `std:game/actions` | `actions.` | Input mapping: `map_of()`, `keys("jump", [.Space])`, `button("jump", .South)`, `update(dt)`, `pressed("jump")`, `down("jump")`, `value(...)` |
| `std:art/color` | `color.` | Colours as `0xRRGGBB`: `color.mix(a, b, t)`, `scaled(c, k)`, `tone(c, by)`, `turned(c, degrees)`, `nearest(palette, c)`, `name_of(c)`, `red(c)`/`green(c)`/`blue(c)`. As floats: `color.hsv(degrees, s, v)`, `color.rgb(r, g, b)`, `color.hex(c)`, then `.mix`, `.scaled`, `.packed()`. Don't name a parameter `color` where you use the module |
| `std:art/sprites` | `sprites.` | Procedural pixel art: `text(rows)`, `monster(seed)`, `ship(seed)`, `item(.Key)`, `.shaded().outlined()`, `sheet(all)` → `textures.of(s.image())` |
| `std:art/font` | `font.` | Procedural font (no `.ttf`): `f = font.face(24)`, `font.face(24, font.serif())`, also `font.sans()`, `font.mono()` (fixed width), `font.look() with { outline = 2 }`. Same methods as the fonts of SDL; `font.Font` is any of them, and `scene.menu(f)`, `pops.face = f`, `ui_sdl.renderer_2d(f)` take any |
| `std:ui/tui` | `tui.` | Terminal widgets: `t = tui.nord()`, `print(tui.box(t, text, "Title"))`, `tui.table(t, heads, rows)`, `tui.progress(t, 0.5)`, `tui.select(t, "Which?", choices)` |
| `std:ui/cells` | `cells.` | Grid games, terminal and window: a class with `bool update(float dt, string[] keys)` (`"Up"`, `"Space"`, `"a"`; false = end) and `void draw(cells.Grid g)` (`g.text(x, y, "hi", 0xFFFFFF)`, `g.put(x, y, '@')`, `g.fill`, `g.box`, `g.pixel`). Terminal: `void! main() { try cells.play(Walk{}, 40, 20); }` |
| `std:ui/cells_ui` | `cells_ui.` | The same in a window: `player = try cells_ui.player(Walk{}, 40, 20, "Title");` in `init`, `return player.frame(dt);` in `frame` |
| `std:ui/forms` | `forms.` | Asks for the fields of a struct in the terminal: `Server s = try forms.edit(Server{ .port = 7777 });`. Tags: `@label("Players")`, `@help("...")`, `@range(1, 64)`, `@needed`, `@secret`, `@skip`. In a window: `import "std:ui/forms_ui"; forms_ui.edit(...)` |
| `std:ui/themes_ui` | `themes_ui.` | Painter + theme dropdown switcher for `loki:ui` apps: `look = themes_ui.switcher("adwaita_dark");`, `look.apply(ctx);`, `look.draw(ctx)` / `look.draw_row(ctx, 26)` (no SDL needed) |
| `loki:themes` | `themes.` | Colours only (ints `0xRRGGBB`): `p = try themes.by_name("Nord")`, `p.bg`, `p.fg`, `p.accent`, `themes.all()`; then `tui.from_palette(p)` or `ui_themes.from_palette(p)` |
| `std:art/shiny` | `shiny.` | Procedural texture recipes for `loki:texture` (stone, brick, wood, rust, neon, biomes) |
| `std:game/procgen` | `procgen.` | Seeded maps: `rooms(w, h, seed)`, `caves`, `mines`, `m.start`, `m.goal`, `m.open(x, y)`, `m.rows()`, `m.scatter(tag, n)` |
| `std:game/nav` | `nav.` | Grid pathfinding: `g = nav.on(level)`, `g.route(from, to)`, `g.flow(target)`, `g.eyes(range)`, `g.sees(a, b)` |
| `std:game/scene` | `scene.` | `Stage<Place>` (`go`, `open`, `close`, `update`, `draw`) and `Menu` (`add`, `range`, `choice`, `onoff`, `update`, `draw`) |
| `std:game/saves` | `saves.` | `store("Studio", "Game")` (`load(key, default)`, `save(key, val)`), `scores(10)`. Works in a bundle too |
| `std:tween` / `std:timer` | `tween.` / `timer.` | `tween(from, to, s, .BackOut)`, `spring(at)`, `clock()` (`stop`/`slow`), countdown timers |
| `std:game/weather` | `weather.` | Time of day, seasons, weather state (`weather.temperate()`, `now.set(.Storm)`) |

### `std:2d/*`, `std:3d/*`, `std:audio/*` Subfolder Modules
| Import | Prefix | Key API |
|---|---|---|
| `std:2d/physics2d` | `physics2d.` | `world(tiles(rows, 16))`, `body(x, y, w, h)`, `hero.move(land, dt)`, `hero.ground`, `ray_box`, `grid` |
| `std:2d/camera2d` | `camera2d.` | `side_on(200)`, `cam.update(pos, vel, dt)`, `v = cam.begin(w, h, tick_alpha())`, `cam.layer(0.3)` |
| `std:2d/particles2d` | `particles2d.` | `particles()`, `burst(.Explosion, pos)`, `spray(.Sparks, at, normal)`, `update(dt)`, `draw(view, alpha)` |
| `std:2d/popups` | `popups.` | Rising damage/score numbers: `popups()`, `add("-3", pos, 0xff6060)` |
| `std:3d/world` | `world.` | 3D game scaffold: `w = try world.open("Game", 1280, 720, weather.temperate())`, `w.update(dt, cam)`, `w.render(cam, world.Scene{.solid = draw})` |
| `std:3d/camera3d` | `camera3d.` | `rig.update(camera3d.chase(pos, fwd, up), dt)` (first-person, chase, orbit, fly, iso) |
| `std:3d/player3d` | `player3d.` | `walker(first_person(), on_map(level), pos)`, `hero.update(player3d.Walk{.ahead = 1}, dt)` |
| `std:3d/grid3d` | `grid3d.` | 3D dungeons from `procgen.Map`: `place = grid3d.on(level)`, `place.pieces()`, `place.update(dt, [pos])` |
| `std:3d/shooter3d` / `std:3d/weapons` | `shooter3d.` / `weapons.` | Hitscan/beam/projectile 3D weapons + animated first-person viewmodels with ADS zoom |
| `std:3d/sky` / `std:3d/water` | `sky.` / `water.` | Dynamic sky/rain/lightning (`above.apply()`, `above.draw_weather()`); wave/depth water (`water.surface(...)`) |
| `std:life/foliage` / `std:3d/groundcover` | `foliage.` / `groundcover.` | Procedural L-system trees (`foliage.oak(seed)`); instanced grass/flowers (`groundcover.cover(height)`) |
| `std:life/fauna_genes` | `fauna_genes.` | Animals from 3 `u64`s: `g = fauna_genes.preset("wolf")` or `random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `a = fauna_genes.build(g)` (a `fauna.Animal`), `to_hex(g)`, `describe(g)` |
| `std:life/humanoid` | `humanoid.` | 3D people: `h = humanoid.from_name("guard")` (10 presets: `preset_names()`) or `humanoid.build(humanoid.Spec{...})`; `h.animate(phase, speed, time)`; draw each of `h.parts` (`skinned`: `g3d.update_mesh` with `h.deform_part(i)`; else the matrix of its `bone`); `surface(part, h.spec)` is its texture; `agent(h, home)` wanders |
| `std:life/humanoid_genes` | `humanoid_genes.` | People from 3 `u64`s: `g = humanoid_genes.preset("guard")` or `random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `h = humanoid_genes.build(g)` (a `humanoid.Human`), `to_hex(g)`, `describe(g)` |
| `std:life/alien` | `alien.` | 3D alien lifeforms: `a = alien.from_name("spider")` (13 presets: `preset_names()`) or `alien.build(alien.Spec{...})`; eleven body plans (grey, saurian, beast, arachnid, serpent, wyvern, medusa, ooze, crystal golem, starfish, treant); `a.animate(phase, speed, time)`; draw each of `a.parts` as for `humanoid`; `surface(part, a.spec)` is its texture; `agent(a, home)` wanders, hovers or oozes |
| `std:life/alien_genes` | `alien_genes.` | Aliens from 3 `u64`s: `g = alien_genes.preset("spider")` or `random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `a = alien_genes.build(g)` (an `alien.Alien`), `to_hex(g)`, `describe(g)`, `evolve_generation(...)` |
| `std:life/texture_genes` | `texture_genes.` | Textures from 3 `u64`s: `g = texture_genes.random(rng)` or `preset("lava")`, `breed(a, b, rng)`, `mutate(g, rng)`, `texture.tile(texture_genes.recipe(g), 256)`, `to_hex(g)`, `describe(g)` |
| `std:life/flora_genes` | `flora_genes.` | Plants from 3 `u64`s: `g = flora_genes.random(rng)` or `preset("oak")` (by latin name: `preset(flora_genes.preset_for("Picea abies"))`), `foliage.Plant p = flora_genes.build(g, seed)`, `g3d.mesh(p.wood.vertices, p.wood.indices)`, the same for `p.leaves`; `cover.add(flora_genes.to_cover(g))` for the ground |
| `std:life/building_genes` | `building_genes.` | Buildings from 3 `u64`s: `g = building_genes.random(rng)`, `preset("castle")` or `plain(.House, .Japanese)`; `building_genes.Building b = building_genes.build(g)`; `for (csg.MeshData m : b.parts) g3d.mesh(m.vertices, m.indices)` with the texture `building_genes.skin(m.material)`; `neighbour(g, rng)` for more of the same town |
| `std:life/biome` | `biome.` | A world from 3 `u64`s: `biome.Kit k = biome.kit(biome.random(rng))` or `biome.preset("savanna")`; `k.height(x, z)` (water at 0, `k.liquid` may be `null`), `k.land(x, z, size, cells)` (4 meshes, an entry may be `null`), `k.trees_in(cx, cz)`, `k.herds_in(cx, cz)`, `k.trees[i].genome`, `k.animals[i].genome`, `k.weather`, `k.town` (may be `null`); `biome.to_code(g)`, `biome.from_code(s)` |
| `std:life/genes` | `genes.` | Genes of your own: `struct Leaf { @bits(4) int size; @bits(5) @wheel int hue; @bits(3) @choice int kind; ... }` (64 bits), `const genes.Locus[] LEAF = genes.table(type_of(Leaf));`, `genes.cross(LEAF, a, b, rng)`, `genes.mutate(LEAF, c, rng, genes.Drift{ .rate = 0.1 })`, `genes.decode<Leaf>(LEAF, c)` |
| `std:audio/mixer` | `mixer.` | Buses: `mixer.init()`, `audio.route(TR, mixer.SFX)`, `mixer.update(dt)` (own tracks from `mixer.FIRST`) |
| `std:audio/gm` | `gm.` | General MIDI: `gm.play(clip)` plays any `.mid` from `audio.load_midi(path)`; `gm.program(n)` gives one of 128 instruments (from 0), `gm.name(n)` its name |
| `std:audio/sfx` / `std:audio/score` | `sfx.` / `score.` | One-call arcade SFX (`sfx.init()`, `sfx.play(.Jump)`); text-based music sequencer (`score.`) |
| `std:audio/vis` | `vis.` | Theme-aware audio visualizers & switcher: `r = vis.rack();`, `r.update(dt, beat, levels);`, `r.draw(x, y, w, h, pal);`, `r.draw_dropdown(ctx)` (over `audio.waveform`/`spectrum`/`peaks`/`tap`) |

### `loki:*` & `sdl:*` Built-in Modules
| Import | Prefix | Key API |
|---|---|---|
| `loki:app` | `app.` | Program files: `app.assets.path("hero.png")` (read-only, `assets/` next to script), `app.state.write_text(name, s)` / `read_text(name)` / `exists(name)` (`state/`), `.list("levels/*.txt")`; `app.system` = any path |
| `loki:fs` / `loki:io` | `fs.` / `io.` | `fs.local(path)`, `p.open("r")`, `p.create(name, "w")`, `io.text(f).read_all()` / `write_line(s)` |
| `loki:json` / `loki:pack` / `loki:toml` | `json.` / `pack.` / `toml.` | `encode(v)`, `json.encode_pretty(v)`, `T(try json.decode(text, type_of(T)))` |
| `loki:data` / `loki:stats` | `data.` / `stats.` | `data.open(path)` (SQLite), `data.column_table(...)`; `stats.mean`, `median`, `stddev`, `corr`, `histogram` |
| `loki:math` | `math.` | `noise2`, `fbm2`, `worley2`, `ease(.QuadOut, t)`, `rng(seed)` (`next_int`, `next_float`, `next_range`) |
| `loki:vector` | `vector.` | Sharp shapes in a tree: `s = vector.scene(400, 300, 0xffffff)`; `n = s.root.rect(x, y, w, h)` / `circle(x, y, r)` / `path("M0 0 L9 9")` / `line(x1, y1, x2, y2, width, color)` / `text(str, x, y, size, font.letters())` / `group(x, y)`; `n.fill = 0xff0000; n.stroke = 0; n.width = 2; n.angle = 45;`, no fill: `vector.NONE`; `s.image(w, h)` gives a `texture.Image` (`textures.of(img)` shows it), `s.pick(x, y)` the node there; `s = try vector.load_svg(text, font.letters())`, `s.find("id")`. In a window: `std:ui/vector_ui`: `v = vector_ui.view(s)`, per frame `v.feed(e)` for each event, `v.show(x, y, w, h)` (or `v.widget(ctx, height)` in `loki:ui`), then `v.clicked`, `v.hovered`, `v.moved` (node or null); wheel zooms, drag pans, `v.can_move = true` drags nodes |
| `std:earth/slippy` / `std:earth/geo` | `slippy.` / `geo.` | Web map: `v = slippy.view(tiles.streets(), "my-app/1.0 (mail)")` (`import "std:earth/tiles"`; or `outdoors()`, `from_space()`), `v.go(geo.Place{lat, lon}, 12)`; per frame `v.feed(e)` for each event, `v.show(x, y, w, h, dt)`; then `v.clicked`, `v.mouse` (Place), `v.clicked_pin`; `v.pins.push(slippy.Pin{.at = p, .name = "A", .color = 0xff0000})`; `slippy.read_gpx(text)`; `v.close()` at the end. `geo.distance(a, b)` in metres, `geo.written(p)` |
| `std:earth/terrain` | `terrain.` | Real heights, no window: `land = terrain.open("my-app/1.0 (mail)")`; `try land.height(geo.Place{47.42, 10.98})` in metres; `terrain.climb(try land.profile(way))` (`up`, `down`); `g = try land.grid(place, 8000, 257)`, `g.at(x, z)`; `land.close()` |
| `std:earth/region` | `region.` | Real world from files, no network: `r = try region.open("zugspitze")` (folder in assets, made by `loki apps/geofetch -- 47.42,10.98 --size 20 --out FOLDER`); metres, x east, z south: `r.height(x, z)`; `for (region.Chunk c : r.around(x, z, 3000))`; `t = try c.things("roads")` (also `buildings`, `water`, `streams`, `cover`, `places`), `t.count`, `t.kind(i)`, `r.line(c, t, i, 0)` = x, z, x, z..., `t.number(i, "width")` (NaN: unknown), `t.text(i, "name")`; `region.painted(try c.things("cover"), 256, 256)`; show `r.credits()` |
| `std:earth/nature` | `nature.` | What grows in a region: `k = nature.kit(r)` is a `biome.Kit` with the real species (`k.trees[i].genome`, `.name` latin, `.tall` metres), `k.animals`, `k.weather`; `biome.kit(biome.genome_at(nature.site(r)))` is an invented land like it |
| `std:earth/places` | `places.` | `try places.find("Paris", "my-app/1.0 (mail)")`: `.name`, `.at` (Place), waits for the network |
| `loki:tokens` | `tokens.` | Mini languages: `tokens.Reader r = try tokens.read(src, tokens.rules(["let"], ["=", "+"]));`, then `r.accept("let")`, `try r.expect("=")`, `(try r.word()).text`, `(try r.take(.Int)).whole`, `r.done()`, `try r.fail("expected x")` |
| `loki:time` / `loki:uuid` | `time.` / `uuid.` | `time.now()`, `time.date(y, m, d)`, `.format(...)`, `.to_iso()`; `uuid.v4()`, `uuid.v7()` |
| `loki:encode` / `loki:compress` / `loki:regex` | `encode.` / `compress.` / `regex.` | `base64_*`, `hex_*`, `csv_*`, `sha256_hex`; `gzip_*`, `lz4_*`; `regex.compile(pat)` |
| `loki:sys` / `loki:argparse` / `loki:term` | `sys.` / `argparse.` / `term.` | `sys.args()`, `sys.env(k)`, `sys.exec(cmd)`; CLI parser; ANSI terminal control |
| `loki:http` / `loki:net` | `http.` / `net.` | `http.get(url)`, `http.post_json(url, v)`, `http.ws_connect(url)`; TCP/TLS (`loki:mqtt`, `nats`, `redis`) |
| `loki:audio` / `loki:texture` / `loki:csg` | `audio.` / `texture.` / `csg.` | Multi-track synth/FX, `.mid` files (`load_midi`, `play_midi(clip)`; `define(program, inst)`, `define_drum(key, inst)` say how they sound; channel 9 is drums; envelope `attack, hold, decay, sustain, release`, for strings, drums and FM only with `amp_env = true`; distorted guitar: `gm.program(30)`; `midi_notes(clip)`, `midi_pause(player)`, `midi_seek(player, beat)`); procedural textures; 3D CSG solids & TrenchBroom `.map` loader |
| `loki:ui` / `loki:ui_themes` / `loki:ui_sdl` | `ui.` / `ui_themes.` / `ui_sdl.` | Immediate-mode themed widgets (`ui.create`, `begin`/`end`, `begin_window`, `button`, `slider`, `textbox`) |
| `loki:vm` / `loki:asm` / `loki:markdown` | `vm.` / `asm.` / `markdown.` | Sandboxed child VMs; inline x86-64 JIT assembler; Markdown HTML/ANSI |
| `sdl:gpu` / `sdl:g3d` / `sdl:textures` | `gpu.` / `g3d.` / `textures.` | `gpu.window_target(4)`; 3D meshes/lighting/billboards/coats, what is off screen is skipped, `g3d.stats().drawn` counts draw calls; `textures.of(img)` |
| `sdl:effects` / `sdl:input` / `sdl:gamepad` | `effects.` / `input.` / `gamepad.` | Post-FX/particles; keyboard/mouse/cursor helpers; gamepad axes/buttons/rumble |
| `sdl:audio` / `sdl:desktop` / `sdl:files` | `audio.` / `desktop.` / `files.` | SDL audio; fullscreen/clipboard; native file dialogs |

---

## 10. Verified Starter Templates (Copy & Adapt)

### Template A: CLI Script (Files + JSON + `T!` + `test`)
```c
import "loki:fs";
import "loki:io";
import "loki:json";

struct Config {
    string name;
    int    port;
}

void! save_config(string folder, string file, Config cfg) {
    auto dir = try fs.local(folder);
    auto f = try dir.create(file, "w");
    defer f.close();
    try io.text(f).write(json.encode_pretty(cfg));
}

Config! load_config(string path) {
    auto p = try fs.local(path);
    auto f = try p.open("r");
    defer f.close();
    string raw = try io.text(f).read_all();
    return Config(try json.decode(raw, type_of(Config)));
}

void! main() {
    Config c = Config{.name = "demo", .port = 8080};
    string encoded = json.encode(c);
    Config decoded = Config(try json.decode(encoded, type_of(Config)));
    print(format("Loaded {} on port {}", decoded.name, decoded.port));
}

test "round-trip json" {
    Config c = Config{.name = "api", .port = 9000};
    Config out = Config(try json.decode(json.encode(c), type_of(Config)));
    assert(out == c);
}
```

### Template B: Data Query Pipeline & Stats
```c
import "loki:stats";

struct Score {
    string team;
    float  points;
}

void main() {
    Score[] rows = [
        Score{.team = "Red",  .points = 12.0},
        Score{.team = "Blue", .points = 25.0},
        Score{.team = "Red",  .points = 18.0},
        Score{.team = "Blue", .points = 31.0},
    ];

    float[] pts = from rows as r
        |> where r.points >= 15.0
        |> order r.points desc
        |> select r.points;

    print(format("filtered={} mean={:.2f}", pts.len, stats.mean(pts)));
}
```

### Template C: Zero-Asset 2D Game (`std:art/sprites` + `std:art/font` + `std:game/actions`)
```c
import "sdl:textures";
import "std:game/actions";
import "std:art/font";
import "std:art/sprites";

Event ev = {};
actions.Map does;
Texture hero_tex;
font.Face hud_font;
float px = 400.0;
float py = 300.0;

bool! init() {
    try window_open("Loki 2D", 800, 600);
    does = actions.map_of();
    does.axis("x", [.A, .Left], [.D, .Right]);
    does.axis("y", [.W, .Up], [.S, .Down]);
    sprites.Sprite s = sprites.ship(7, 16);
    hero_tex = try textures.of(s.image());
    smooth_texture(hero_tex, false);
    hud_font = font.face(22, font.look() with { outline = 2 });
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        does.event(ev);
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
    }
    does.update(dt);
    px = clamp(px + does.value("x") * 260.0 * dt, 32.0, float(window_width()) - 32.0);
    py = clamp(py + does.value("y") * 260.0 * dt, 32.0, float(window_height()) - 32.0);

    set_color(18, 22, 32, 255);
    clear();
    draw_texture(hero_tex, px - 32.0, py - 32.0, 64.0, 64.0);
    hud_font.draw("WASD / Arrows to fly, Esc to quit", 16.0, 16.0, 0xE6EBF5);
    present();
    return true;
}
```

### Template D: 3D App (`sdl:g3d` + `sdl:gpu`)
```c
import "sdl:gpu";
import "sdl:g3d";

gpu.Target   view;
g3d.Mesh     cube;
g3d.Material mat;
Event        ev = {};
float        angle = 0.0;

bool! init() {
    try window_open_3d("Loki 3D", 960, 600);
    view = try gpu.window_target(4);
    cube = g3d.box(1.5, 1.5, 1.5);
    mat  = g3d.material(230, 130, 75);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
    }
    angle += dt * 45.0;

    g3d.Camera cam = g3d.Camera{.x = 0.0, .y = 2.0, .z = 5.0, .tx = 0.0, .ty = 0.0, .tz = 0.0, .fov = 60.0};
    g3d.begin(view, cam, 16, 20, 34);
    g3d.sun(-0.4, -1.0, -0.3, 255, 245, 225, 1.0);
    g3d.ambient(70, 80, 100, 0.8);
    g3d.draw(cube, g3d.Transform{.yaw = angle, .pitch = angle * 0.5, .scale = 1.0}, mat);
    g3d.end();

    clear();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}

void shutdown() {
    if (cube != null) g3d.free_mesh(cube);
}
```

### Template E: Themed UI App (`loki:ui` + `loki:ui_themes` + `loki:ui_sdl`)
```c
import "loki:ui";
import "loki:ui_themes";
import "loki:ui_sdl";

ui.Context ctx;
ui_sdl.HostSync host = ui_sdl.HostSync{};
Event ev = {};
int clicks = 0;
float volume = 0.7;

bool! init() {
    try window_open("Loki UI", 800, 500);
    ctx = ui.create(ui_sdl.renderer_2d(), ui_themes.modern_painter(), ui_themes.adwaita_dark());
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape && !ctx.wants_text_input)) return false;
        ui_sdl.feed_event(ctx, ev);
    }
    set_color(20, 24, 32, 255);
    clear();

    ctx.begin(float(window_width()), float(window_height()), dt);
    if (ctx.begin_window("main", "Controls", ui.rect(24, 24, 320, 220))) {
        if (ctx.button("Click Me", ui.Variant.Primary)) clicks += 1;
        ctx.label(format("Clicks: {}", clicks));
        volume = ctx.slider("Volume", volume, 0.0, 1.0, "{:.0%}");
        ctx.end_window();
    }
    ctx.end();
    host.sync(ctx);
    present();
    return true;
}
```

### Template F: A Program in a Folder (rules with tests, a window, a saved best)
`apps/critter/meta.toml`
```toml
name = "Critter"
version = "1.0"
id = "me.critter"
```
`apps/critter/rules.loki`
```c
// No window and no keys in here, so that it can be tested
const float WIDTH = 640;

class Game {
    float x;
    int   points;

    void step(float way, float dt) {
        x += way * 200 * dt;
        if (x >= WIDTH) { x = 0; points++; }
        x = max(x, 0);
    }
}

test "a point for each crossing" {
    Game g = Game{};
    for (int i : 0..240) g.step(1, 1.0 / 60);
    assert(g.points == 1, string(g.points));
}
```
`apps/critter/critter.loki`
```c
import "std:art/font";
import "std:game/saves";
import "rules.loki";

rules.Game  game = rules.Game{};
saves.Store store;
font.Face   small;
Event       ev = {};
int         best;

bool! init() {
    try window_open("Critter", 640, 360);
    small = font.face(20);
    store = saves.store("Me", "Critter");
    best = store.load("best", 0);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type != .KeyDown) continue;
        switch (ev.key) {
            case .Escape: return false;
            case .R:      game = rules.Game{};
        }
    }
    game.step((key_down(.Right) ? 1.0 : 0.0) - (key_down(.Left) ? 1.0 : 0.0), dt);
    if (game.points > best) { best = game.points; store.save("best", best); }

    set_color(20, 24, 36, 255);
    clear();
    set_color(255, 190, 80, 255);
    fill_circle(game.x, 200, 16);
    small.draw(format("{} points, best {}", game.points, best), 12, 10, 0xFFFFFF);
    present();
    return true;
}
```
