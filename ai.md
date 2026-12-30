# Loki Programming Language — AI Quick Reference

**Loki** is a statically typed, C-syntax scripting language. Read the rules below first, then copy the patterns from the examples. Never guess C, Go, Python, Rust, or JS syntax when writing Loki.

---

## 1. Critical Rules (Avoid Common Mistakes)

| Do NOT write | Write this in Loki |
|---|---|
| `let x = 1;`, `var x = 1;`, `x := 1;` | `int x = 1;` or `auto x = 1;` (`const int X = 1;` for constants) |
| `func add(a, b)`, `def add(a, b):`, `fn add(int a)` | `int add(int a, int b) { ... }` (return type first; `fn` is **only** for lambdas and function types) |
| `int arr[4];` | `int[4] arr;` (fixed-size value array) or `int[] arr;` (dynamic slice) |
| `new Player()` | `Player{}` or `Player{.hp = 100}` (no `new` keyword) |
| `a.length`, `a.size()`, `a.append(x)` | `a.len`, `a.push(x)`, `a.pop()`, `a.remove(i)`, `a.clear()` |
| `try { f(); } catch (e) {}` or `throw` | `auto v = try f();` or `auto v = f() catch fallback;` or `f() catch (e) { ... };` |
| `struct Node { Node next; }` or `my_struct == null` | Use `class` for references/nullable/mutable methods; `struct` is a non-null value type |
| `this.x = 5;` inside a `struct` method | Inside `struct` methods `this` is read-only: return `this with { x = 5 };` (use `class` for mutable `this`) |
| `void add(int[] xs, int x) { xs.push(x); }` | Slice headers are passed by value — **return the slice**: `int[] add(int[] xs, int x) { xs.push(x); return xs; }` |
| `switch (x) { case 1: a(); break; }` | `switch` **never falls through**; `break` is not needed (and multiple values use `case 1, 2:`) |
| `#include <stdio.h>` or `import fs;` | `import "loki:fs";` (always double-quoted string + `;`; access via last segment `fs.local(...)`) |
| `printf("%d\n", x)` or `f"{x}"` | `print("x =", x);` or `format("x = {:.2f}", x)` |
| `fs.read_file("a.txt")` | `auto p = try fs.local("a.txt"); auto f = try p.open("r"); defer f.close(); string s = try io.text(f).read_all();` |
| `import "sdl";` for 2D window/drawing | 2D SDL3 functions (`window_open`, `poll_event`, `clear`, `present`, `fill_rect`, `key_down`) need **no import** |

---

## 2. Entry Points & CLI

- **Program script:** define `void main()`, `int main()`, `void! main()`, or `int! main()`.
- **Game / interactive app (`loki`):** define `bool frame(float dt)` (return `false` to quit). Optional hooks: `bool init()` (or `bool! init()`), `void tick()` (fixed 60 Hz), `void shutdown()`.
- **Always validate syntax & types with:**
  - `loki -check script.loki` (compile-check only; zero execution)
  - `loki -test script.loki` (run all `test "name" { ... }` blocks)
  - `loki script.loki [-- args...]` (run script or interactive SDL3/3D/UI app)
  - `loki -bastion:root=DIR script.loki` (sandboxed execution)
  - `loki-c script.loki -o app.exe` (standalone executable: the runner with the scripts inside)
  - `loki-tp script.loki -o app.exe` (transpile to native binary via Odin)

---

## 3. Core Types & Declarations

```c
// Primitives (zero-initialized by default)
int   a = 42;            // alias for i64 (signed 64-bit). Also: i8, i16, i32, i64
u8    b = 255;           // unsigned: u8, u16, u32, u64
float c = 3.14;          // alias for f64. Also: f32, f64
bool  d = true;          // true | false
string s = "hello";      // immutable UTF-8 text; raw multiline: `line 1\nline 2`
binary bin = binary("hi"); // immutable byte sequence
rune  r = 'é';           // Unicode code point

// Numeric literals: 1_000_000, 0xFF_80, 0b1010_0101
// Implicit conversion: ONLY int -> float. All other numeric casts are explicit: f32(c), int(c), u8(a).

// Containers
int[]          nums = [1, 2, 3];             // dynamic slice (make(int[], 10) for 10 zeros)
f32[4]         quat = [0.0, 0.0, 0.0, 1.0];  // fixed-size value array (slicing quat[:] gives f32[])
map[string]int bag  = {"gold": 50};          // insertion-ordered hash map

// Constants & type inference
const int MAX_HP = 100;
auto label = "Loki";

// Functions & trailing default parameters
int add(int x, int y = 1) { return x + y; }

// Lambdas & function types (capture by value)
typedef fn(int) -> int IntOp;
IntOp mul2 = fn(int x) -> int { return x * 2; };
```

---

## 4. `class` vs `struct`, `with`, Generics & Interfaces

```c
// VALUE TYPE: copy-on-write, never null, structural ==, usable as map key, read-only `this` in methods.
struct Vec2 {
    float x, y;
    float len() { return sqrt(x * x + y * y); }
    Vec2 scaled(float k) { return this with { x = x * k, y = y * k }; }
}

// REFERENCE TYPE: heap-allocated, nullable (default null), identity ==, mutable methods.
class Player {
    @rename("hp")            // field tag honored by loki:json / loki:pack (also @skip)
    int health = 100;
    Vec2 pos;

    void move(float dx, float dy) {
        this.pos.x += dx;    // `this.` is optional inside methods
        this.pos.y += dy;
    }
}

// Literals, `with`, and `..spread`
Vec2 v1 = Vec2{3.0, 4.0};                 // positional
Vec2 v2 = Vec2{.y = 1.0, .x = 2.0};       // named (leading dot optional: { x = 2.0, y = 1.0 })
Vec2 v3 = v1 with { y = 9.0 };            // copy with field overrides (works on struct & class)
Vec2 v4 = Vec2{ ..v1, .x = 7.0 };         // spread copy

// POD raw bytes (for GPU/network/binary files)
int sz = sizeof(Vec2);                    // compile-time byte size
binary raw = binary(v1);                  // little-endian bytes (also works on packed POD slices)
Vec2 back = Vec2(try from_bytes(type_of(Vec2), raw));

// Compile-time generics (class, struct, interface, functions, methods)
struct Pair<A, B> { A first; B second; }
class Pool<T> {
    T[] items;
    void add(T x) { this.items.push(x); }
}
T first<T>(T[] xs) { return xs[0]; }      // inferred at call site: first([10, 20])

// Duck-typed interfaces (no `implements` keyword)
interface Area { float area(); }
void show(Area a) {
    print(a.area());
    if (a is Vec2 v) print(v.x);          // smart `is` type check + binding
}

// Enums
enum State { Idle, Run = 2, Jump }
State st = .Idle;                         // shorthand when type is known, or State.Idle
```

---

## 5. Control Flow, Error Handling (`T!`) & Null Safety

```c
// Loops
for (int i = 0; i < 10; i++) { ... }
for (int i : 0..10) { ... }               // half-open [0, 10)
for (int x : nums) { ... }                // slice elements
for (int i, int x : nums) { ... }         // index and element
for (string k, int v : bag) { ... }       // map keys and values (insertion order)
for (string ch : s) { ... }               // grapheme characters (use `rune r` for code points)
while (cond) { ... }
for (T x : gen()) { ... }                 // Iter<T>: what a function with `yield` returns

// Generators: run step by step, only as far as the loop asks (endless is fine)
Iter<int> evens() { int n = 0; while (true) { yield n; n += 2; } }
TryIter<string> lines(fs.Path p) { ... }  // may use `try`, `return error(...)`; NOT `Iter<T>!`
for (string l : try lines(p)) { ... }     // each step can fail: needs a T! function
Iter<int> it = evens();                   // by hand: nothing has run yet
if (it.next()) print(it.value);
it.close();                               // needed if you stop early and it has a `defer`

// Scripts that wait (`import "std:coro";`): cutscenes, AI. `yield` is needed before every wait
coro.Script intro() { yield coro.wait(1.5); yield walk_to(door); yield; /* next step */ }
coro.Group scripts = coro.group();        // scripts.start(intro()); then scripts.step(dt) each frame

// Switch (NO fallthrough; supports multiple cases, ranges, glob matching, type cases)
switch! (st) {                            // `switch!` enforces exhaustive enum handling
    case .Idle, .Run: print("ground");
    case .Jump:       print("air");
}
switch (line) {
    case like "give * to *" (item, who): print(who, item); // case-sensitive glob (`ilike` ignores case)
    case "quit": return;
    default: print("unknown");
}
switch (any_or_iface) {
    case Player p if p.health > 0: print(p.health);
    default: print("other");
}

// Error handling: functions that can fail return T! (or void!)
// ErrorKind: .Failed, .NotFound, .Exists, .Denied, .Invalid, .Closed, .Timeout, .Unreachable, .End
int! parse_port(string text) {
    int p = try parse_int(text);          // propagates Error to caller (caller must return T!)
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;
}
int p1 = parse_port("8080") catch 80;     // fallback expression
int p2 = parse_port("bad") catch (e) {    // block handler (`e.kind`, `e.message`)
    print("err:", e.message);
    return 80;
};

// Defer (runs in LIFO order on block exit, return, try-error, break, or continue)
defer f.close();
defer { cleanup(); }

// Null safety (on nullable types: class, interface, Any, MessageQueue)
Player who = maybe_player ?? Player{};    // null coalescing
int hp = maybe_player?.health;            // null-conditional (returns 0 / "" / null if receiver is null)
```

---

## 6. Slices, Maps, Pipes, Comprehensions & Queries

```c
// Slice operations
int[] a = [3, 1, 2];
a.push(4);                // append
int last = a.pop();       // remove & return last
a.remove(0);              // remove at index
a.clear();
int[] sub = a[1:3];       // view slice (no copy)
int[] zeros = make(int[], 8);
sort(a);                  // in-place ascending sort
sort(a, fn(int x, int y) -> bool { return x > y; }); // custom comparator

// Map operations
map[string]int m = {"a": 1};
m["b"] = 2;
bool ok = m.has("a");
int  v  = m.get("missing", -1);
m.remove("a");
string[] ks = m.keys();
int[]    vs = m.values();

// Function pipe (`|>`): x |> f(a) == f(x, a)
string clean = "  Hi-There  " |> strings.trim |> lower;

// List comprehension
int[] evens = [x * 2 for x in nums if x % 2 == 0];

// Unified query pipeline (works on T[], data.Table<T>, data.ColumnTable<T>, data.Batch<T>)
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
// Spawn runs a function in an OS thread; values sent over MessageQueue are copied (no shared memory)
void worker(MessageQueue io, Any init_state) {
    while (true) {
        Any msg = io.recv();              // blocks; returns null when parent closes
        if (msg == null) break;
        io.send(int(msg) * 2);
    }
}
MessageQueue q = spawn(worker, null);
q.send(21);
int ans = int(q.recv());                  // 42 (use q.try_recv() for non-blocking poll)
q.close();

// Built-in tests (run with `loki -test file.loki`; body is `void!` so `try` works)
test "addition works" {
    assert(add(2, 3) == 5, "expected 5");
}
```

---

## 8. Built-in Globals (No Import Needed)

- **General:** `print(...)`, `format(tmpl, ...)` (`{}` / `{:.2f}` / `{:03d}` / `{:X}`), `assert(cond [, msg])`, `sort(xs [, cmp])`, `error(ErrorKind, msg)`, `clone(x)`, `collect()`, `make(T[], n)`, `spawn(fn, state)`, `sizeof(T)`, `from_bytes(Type, binary)`, `type_of(T_or_val)`, `find_type(name)`, `items_of(v)`, `keys_of(m)`
- **Math:** `PI`, `TAU`, `sqrt`, `pow`, `abs`, `sign`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan2`, `log`, `log2`, `log10`, `exp`, `floor`, `ceil`, `round`, `min`, `max`, `clamp`, `lerp`, `move_toward`, `remap`, `wrap`, `is_nan`, `is_inf`, `imin`, `imax`, `iabs`, `rand()`, `rand_int(lo, hi)`, `rand_seed(seed)`
- **Text & UTF-8:** `char_count`, `chars`, `char_at`, `substr(s, first, count)`, `truncate`, `reverse`, `text_width`, `is_char_boundary`, `upper`, `lower`, `str_find(s, sub)`, `parse_int(s)` (`int!`), `parse_float(s)` (`float!`), `char(rune)`, `rune_count`, `runes`, `runes_to_string`, `rune_at`, `utf8_valid`, `is_utf8`, `decode_utf8`

---

## 9. Standard Modules Cheat Sheet

Import with `import "collection:module";` (call via `module.func(...)`, or alias with `import alias "collection:module";`).

### `std:` Modules (Pure Loki)
- `std:strings` — `trim`, `split`, `join`, `replace`, `starts_with`, `ends_with`, `contains`, `lines`, `words`, `pad_left`, `pad_right`, `pad_int`, `before`, `after`
- `std:slices` — `index_of`, `contains`, `find`, `any`, `all`, `min_by`, `max_by`, `copy`, `concat`, `reversed`, `chunks`, `shuffled`
- `std:path` — `join`, `normalise`, `base`, `dir`, `ext`, `stem`, `with_ext`, `parts`, `is_absolute`, `relative`, `is_inside`
- `std:set` (`Set<T>`), `std:queue` (`Queue<T>`, `PriorityQueue<T>`), `std:signal` (`Signal<T>`), `std:iter` (lazy steps on `Iter<T>`: `of`, `range`, `where`, `each`, `take`, `skip`, `take_while`, `chain`, `zip`, `chunks`; `all`, `count`, `fold` read to the end), `std:coro` (scripts that wait: `wait`, `until`, `over(seconds, fn(float))`, `all([..])`, `any([..])` with `.first`, `group()` with `start`/`step`/`clear`, `Task` with `cancel`/`done`/`paused`), `std:vec2`, `std:vec3`, `std:spline`, `std:3d/camera3d` (cameras for `sdl:g3d`: `rig.update(camera3d.chase(pos, forward, up), dt)`), `std:3d/player3d` (movement on foot, in the air and on the road: `player3d.walker(player3d.first_person(), player3d.on_map(level), pos)`, then `hero.update(player3d.Walk{.ahead = 1}, dt)`; settings at 0 are off), `std:actions` (named actions: `does = actions.map_of(); does.keys("jump", [.Space]); does.button("jump", .South); does.update(dt); does.pressed("jump")`, and `value`, `take`, `label`), `std:2d/physics2d` (2D boxes, circles and tile maps, y down: `land = physics2d.world(physics2d.tiles(rows, 16)); hero = physics2d.body(x, y, w, h); hero.vel.y += 900 * dt; hero.move(land, dt); hero.ground`, and `ray_box`, `roll`, `grid`), `std:2d/camera2d` (`cam = camera2d.side_on(200); cam.update(pos, vel, dt); v = cam.begin(window_width(), window_height(), tick_alpha()); b = v.box(hero.box); far = cam.layer(0.3)`), `std:sprites` (pixel art: `sprites.text([".8.", "888"]).shaded().outlined()`, `sprites.monster(seed)`, `ship(seed)`, `item(.Key)`; `tex = try textures.of(s.image()); smooth_texture(tex, false);`, many in one with `sprites.sheet(all)`), `std:shiny` (recipes for `loki:texture`), `std:3d/groundcover` (meadows: `Cover c = groundcover.cover(height); c.add(groundcover.grass()); c.update(eye); c.draw();`), `std:3d/water` (lakes and seas: `Surface s = water.surface(height, level, water.lake()); s.update(eye); s.draw(time);`), `std:3d/grid3d` (rooms in 3D from a `procgen.Map`: `place = grid3d.on(level)`; `for (grid3d.Piece p : place.pieces()) g3d.mesh(p.vertices, p.indices)`; `player3d.on_grid(place)`, `shooter3d.on_grid(place)`, `place.at(spot)`, `place.update(dt, [hero.pos])` for the doors, `place.lamps_near(eye, 5, dt)`), `std:3d/foliage` (generated trees and plants as meshes: `foliage.oak(seed)`), `std:weather` (hour, seasons, weather, no window: `now.set(.Storm); now.air.daylight`), `std:3d/sky` (shows it: `above.update(dt, eye)`, in the pass `above.apply()` first and `above.draw_weather()` last), `std:3d/world` (the frame of a 3D game: `w = try world.open("Game", 1280, 720, weather.temperate()); w.update(dt, cam); w.render(cam, world.Scene{.solid = draw_solid});`), `std:audio/mixer` (buses: `mixer.init(); audio.route(TR, mixer.SFX); mixer.update(dt);`, own tracks from `mixer.FIRST` on), `std:procgen` (maps from a seed, no window: `procgen.Map m = procgen.rooms(64, 40, seed)`, `caves`, `mines`, settings `procgen.cave() with { fill = 0.5 }`; `m.start`, `m.goal`, `m.open(x, y)`, `m.rows()` for `physics2d.tiles`, `m.scatter("rats", 6)`, `m.steps(m.start)`; `procgen.points(w, h, apart, seed)`), `std:nav` (on a grid, no window: `nav.Ground g = nav.on(level)`; `g.route(from, to)` gives `procgen.Spot[]`, the next step first; for crowds `nav.Flow f = g.flow(hero)`, `f.next(rat)`, `f.way(pos, 16)`, `f.update(hero)`, `f.fleeing()`; `nav.Eyes e = g.eyes(8); e.look(hero); e.sees(spot); e.knows(spot)`; `g.sees(a, b)`, `g.line(a, b)`), `std:scene` (`scene.Stage<Place> stage = scene.stage<Place>(.Title)`; `if (stage.update(dt)) enter(stage.now)`, `stage.go(.Game)`, `open(.Pause)`, `close()`, `stage.draw()` last; `scene.Menu m = scene.menu(face)`, `m.add("play", "Play")`, `switch (m.update(dt)) { case "play": ... }`), `std:saves` (`saves.Store st = saves.store("Studio", "Game")`, `Settings s = st.load("settings", Settings{.music = 8})`, `st.save("settings", s)`; `saves.scores(10).add(points, "ANNA")` gives the place or -1), `std:font` (letters without a file: `font.Face f = font.face(24, font.look() with { outline = 2 })`, then `f.draw(s, x, y, 0xffffff)`, `f.center`, `f.right`, `f.width`, `f.wrap`; make each face once), `std:tween` (`tween.tween(from, to, seconds, .BackOut).update(dt)`, `tween.spring(at)` with `target` and `kick`, `tween.clock()` with `stop`, `slow`, `pass(dt)`, `std:2d/popups`: `popups.popups().add("-3", pos, 0xff6060)`), `std:2d/particles2d` (2D: `fx = particles2d.particles(); fx.burst(.Explosion, pos); fx.spray(.Sparks, hit.at, hit.normal); fx.update(dt); fx.draw(view, tick_alpha())`), `std:audio/sfx` (arcade sounds: after `mixer.init()` call `sfx.init()`, then `sfx.play(.Jump)`, `sfx.play_at(.Explosion, pos, view)`, `sfx.clip(sfx.sound(.Laser, seed)).play()`), `std:audio/score` (music as text for `loki:audio`), `std:timer`

### `loki:` Core & System Modules
- `loki:fs` — `fs.local(path)` (`LocalPath!`), `fs.zip(path)` / `fs.zip_create(path)`; `Path` methods: `list(pattern)`, `mkdir(name)`, `rmdir(name)`, `create(name, mode)`, `open(mode)`; `File` methods: `read(n)`, `write(binary)`, `close()`, `delete()`. (`mode`: `"r"`, `"w"`, `"a"`)
- `loki:io` — `io.text(file)` (`StringIO`: `read_line()`, `read_all()`, `write(s)`, `write_line(s)`), `io.memory(bin)`, `io.read_all(bin_io)`, `io.stream(from, to, bufsiz = 0)`, `io.copy(from, to)`
- `loki:json` — `json.encode(v)`, `json.encode_pretty(v)`, `T(try json.decode(text, type_of(T)))`, `json.write(io, v)`, `json.read(io, type_of(T))`
- `loki:pack` — MessagePack binary serialization with the same API as `loki:json`
- `loki:math` — OpenSimplex2/Worley noise (`noise2`, `fbm2`, `ridged2`, `billow2`, `warp2`, `worley2`, `tileable_fbm2`, `noise_grid2`), `math.ease(.QuadOut, t)`, seedable `math.rng(seed)` (`next_int`, `next_float`, `next_range`)
- `loki:texture` — pictures from recipes, without image files: `texture.Recipe` of layers, ready-made ones in `std:shiny`; `sdl:textures` makes them drawable
- `loki:csg` — solids: `csg.box`, `csg.sphere`, `csg.union`, `csg.difference`, `csg.to_mesh_data(s)` (for `g3d.mesh`), collision (`csg.raycast_solid`, `csg.slide_solid`), TrenchBroom levels (`csg.load_map(path)`)
- `loki:stats` — numpy-like `float[]` stats (`mean`, `stddev`, `median`, `quantile`, `describe`, `histogram`, `corr`, `fit`, `cumsum`, `rolling_mean`, `zscores`, `linspace`)
- `loki:data` — `data.open(path_or_memory)` (`DB!`: `create_table(name, type_of(T))`, `table(name, type_of(T))`, `exec(sql)`, `begin/commit/rollback`), `data.column_table(name, type_of(T))` / `load_column_table(path, type_of(T))`
- `loki:time` — `time.now()`, `time.today()`, `time.date(y, m, d)`, `time.parse_date(iso)`, `time.from_seconds(s)`, `.format(...)`, `.to_iso()`
- `loki:uuid` — `uuid.v4()`, `uuid.v7()`, `uuid.parse(s)`
- `loki:encode` — `base64_encode/decode`, `hex_encode/decode`, `csv_parse/encode`, `ini_parse`, `crc32`, `sha256_hex`, `blake2b_hex`
- `loki:compress` — `gzip_compress/decompress`, `lz4_compress/decompress`
- `loki:regex` — `regex.compile(pat)` (`is_match`, `find`, `find_all`, `replace`)
- `loki:sys` — `sys.args()`, `sys.env(name)`, `sys.has_env(name)`, `sys.cwd()`, `sys.chdir(p)`, `sys.exec(cmd_slice)`, `sys.exit(code)`, `sys.stdin()/stdout()/stderr()`
- `loki:argparse` — `argparse.parser(prog, desc, ver)` (`flag`, `option`, `int_option`, `positional`, `parse(sys.args())`)
- `loki:term` — ANSI terminal colors, cursor, raw keys, alternate screen
- `loki:http` — `http.get(url)`, `http.post_json(url, payload)`, `http.request(...)`, `http.ws_connect(url)`
- `loki:net` — TCP/TLS sockets (`net.connect`, `net.listen`), plus `loki:mqtt`, `loki:nats`, `loki:redis`
- `loki:markdown` — `markdown.to_html(md)`, `markdown.to_ansi(md, width)`, `markdown.parse(md)`
- `loki:audio` — Multi-track 3-oscillator synth, filters, reverb, tracker patterns, WAV/OGG/MIDI playback (`audio.instrument`, `audio.set_instrument`, `audio.note`, `audio.release`, `audio.reverb`)
- `loki:ui` + `loki:ui_themes` + `loki:ui_sdl` — Immediate-mode themed widget UI (`ui.create`, `begin`/`end`, `begin_window`/`end_window`, `button`, `slider`, `toggle`, `textbox`, `dropdown`, `header`)
- `loki:vm` — Run nested/sandboxed Loki scripts (`vm.exec(src, vm.Options{.isolated = true})`, `vm.create(...)`)
- `loki:asm` — Inline x86-64 assembler, W^X JIT (`asm.compile`, `buf.call_args`), and ELF64/PE64 emitter

### SDL3 Graphics & Input (`loki` runner)
- **Built-in 2D globals (no import):** `window_open(title, w, h)`, `window_open_3d(title, w, h)`, `window_width()`, `window_height()`, `poll_event(ev)`, `key_down(Key.A)`, `mouse_x()`, `mouse_y()`, `mouse_down(1)`, `set_color(r, g, b, a)`, `clear()`, `present()`, `fill_rect(x, y, w, h)`, `draw_rect(...)`, `fill_rounded_rect(...)`, `fill_circle(x, y, r)`, `draw_line(x1, y1, x2, y2)`, `draw_text(s, x, y)`, `load_font(path, pt)`, `draw_string(font, s, x, y)`, `load_texture(path)`, `draw_texture(tex, x, y, w, h)`, `create_canvas(w, h)`, `set_target(tex_or_null)`
- **Modules:** `sdl:gpu` (`gpu.window_target(msaa)`), `sdl:g3d` (`g3d.Camera`, `g3d.Transform`, `g3d.material`, `g3d.box`/`sphere`/`plane`/`mesh`, `g3d.begin`/`sun`/`ambient`/`fog`/`draw`/`line`/`end`; sprites that face the camera: `g3d.billboard(g3d.Board{.x = 2, .h = 1.6}, g3d.textured(tex))`; see-through things after the solid ones, between `g3d.sort()` and `g3d.sorted()`; weather on everything: `g3d.coat(g3d.snow(0.8))`, `g3d.wet(0.7, 0.5)`), `sdl:textures` (`textures.image`, `textures.tile`, `textures.maps`), `sdl:effects` (`effects.particles`, `effects.apply`), `sdl:gamepad`, `sdl:input`, `sdl:audio`, `sdl:desktop`, `sdl:files`

---

## 10. Verified Starter Templates

### Template A: CLI Script (Files + JSON + Error Handling + Test)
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

### Template C: 2D SDL3 Interactive App
```c
Event ev = {};
float px = 400.0;
float py = 300.0;

bool! init() {
    try window_open("Loki 2D", 800, 600);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        switch (ev.type) {
            case .Quit: return false;
            case .KeyDown: if (ev.key == .Escape) return false;
        }
    }
    float spd = 260.0 * dt;
    if (key_down(Key.A) || key_down(Key.Left))  px -= spd;
    if (key_down(Key.D) || key_down(Key.Right)) px += spd;
    if (key_down(Key.W) || key_down(Key.Up))    py -= spd;
    if (key_down(Key.S) || key_down(Key.Down))  py += spd;

    set_color(18, 22, 32, 255);
    clear();
    set_color(245, 185, 75, 255);
    fill_circle(px, py, 24.0);
    set_color(230, 235, 245, 255);
    draw_text("WASD to move, Esc to quit", 16.0, 16.0);
    present();
    return true;
}
```

### Template D: 3D SDL3 App (`sdl:g3d` + `sdl:gpu`)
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
