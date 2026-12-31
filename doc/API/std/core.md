# API — Standard Library Core (`std:*`)

Core utility modules written in Loki, in the [`std`](../../../std) folder. Call their functions with the module's name in front: `strings.trim(s)`. See also: [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](../media/audio.md).

| Module | Description |
|---|---|
| [`std:strings`](#stdstrings) | cutting, joining and padding text |
| [`std:slices`](#stdslices) | finding, reversing, shuffling |
| [`std:path`](#stdpath) | the text of file paths |
| [`std:set`](#stdset) | `Set<T>` |
| [`std:queue`](#stdqueue) | `Queue<T>`, `PriorityQueue<T>` |
| [`std:signal`](#stdsignal) | `Signal<T>`, for events |
| [`std:iter`](#stditer) | steps between a generator and a loop: `where`, `each`, `take`, `zip` |
| [`std:coro`](#stdcoro) | scripts that wait: cutscenes, talks, enemies |
| [`std:vec2`](#stdvec2) | 2D vectors |
| [`std:vec3`](#stdvec3) | 3D vectors |
| [`std:life/fauna`](#stdlifefauna) | procedural 3D animals & wildlife over `std:3d/rig` + `loki:sdf` (5 body plans, 25 presets with painted coats, LOD 0–2, behaviours) |
| [`std:life/fauna_genes`](#stdlifefauna_genes) | 192-bit 3-chromosome procedural genetics (`body`, `coat`, `behavior`) over `std:life/fauna` + `std:art/shiny` |
| [`std:life/foliage`](#stdlifefoliage) | procedural 3D L-system trees, plants, fronds & bark/leaf textures |
| [`std:spline`](#stdspline) | smooth curves through points: tracks, camera moves |
| [`std:game/actions`](#stdgameactions) | "jump", "fire", "move": named actions from keys, mouse and gamepad |
| [`std:art/sprites`](#stdartsprites) | pixel art from text, by code, and monsters, ships and items from a seed |
| [`std:game/procgen`](#stdgameprocgen) | maps from a seed: rooms and corridors, caves, mines; props and enemies with room between them |
| [`std:game/nav`](#stdgamenav) | routes on a grid, flows for crowds, who sees what |
| [`std:game/scene`](#stdgamescene) | title, game, pause, game over, with fades; menus for keys, mouse and gamepad |
| [`std:game/saves`](#stdgamesaves) | settings, high scores and saved games, in the user's folder |
| [`std:art/font`](#stdartfont) | letters made by code, in any size and weight, with outline and shadow |
| [`std:ui/cells`](#stduicells), [`std:ui/cells_ui`](#stduicells_ui) | a grid of letters and coloured squares: games and tools that run in a terminal and in a window |
| [`std:ui/vector_ui`](../media/vector.md#stduivector_ui) | shows a drawing of `loki:vector`, with zoom, looking around and clicks |
| [`std:earth/geo`, `std:earth/tiles`, `std:earth/terrain`, `std:earth/slippy`](../media/maps.md) | places on the earth; squares of web maps; how high the ground is; a map of the world to drag and zoom, with pins and tracks |
| [`std:earth/places`](../media/maps.md#stdearthplaces) | finds places by their names |
| [`std:earth/region`](../media/regions.md) | pieces of the real world for games, from files that `apps/geofetch` makes |
| [`std:ui/forms`](#stduiforms), [`std:ui/forms_ui`](#stduiforms_ui) | asks for the fields of a struct and checks them, in a terminal or a window |
| [`std:ui/tui`](#stduitui) | themed boxes, tables, menus and bars for the terminal |
| [`std:art/shiny`](#stdartshiny) | recipes for generated textures: stone, bricks, rust, neon |
| [`std:timer`](#stdtimer) | countdowns for games |
| [`std:tween`](#stdtween) | values that glide or bounce, a stop at a hit, slow motion, flashes |
| [`std:game/weather`](#stdgameweather) | the hour, seasons, sun and moon, weather and its colours; needs no window |

## `std:strings`

```c
import "std:strings";
```

| Signature | Notes |
|---|---|
| `string repeat(string s, int n)` | |
| `string pad_left(string s, int width, string fill = " ")` | padding on the left, up to `width` characters |
| `string pad_right(string s, int width, string fill = " ")` | |
| `string center(string s, int width, string fill = " ")` | |
| `string pad_int(int n, int width)` | leading zeros: `pad_int(7, 3)` is `"007"` |
| `bool starts_with(string s, string prefix)` | |
| `bool ends_with(string s, string suffix)` | |
| `bool contains(string s, string sub)` | |
| `int count(string s, string sub)` | without overlaps |
| `int find_last(string s, string sub)` | byte index of the last one, or -1 |
| `int find_from(string s, string sub, int from)` | byte index at or after `from`, or -1 |
| `string trim(string s)`, `trim_start(s)`, `trim_end(s)` | without spaces, tabs and newlines at both ends, or at one |
| `bool is_blank(string s)` | nothing but those |
| `string without_prefix(string s, string prefix)`, `without_suffix(s, suffix)` | `s` itself if it doesn't have it |
| `string before(string s, string sep)`, `after(s, sep)` | around the first `sep`. Without one: all of `s`, and `""` |
| `string capitalize(string s)` | first character in upper case |
| `string[] lines(string s)` | ends with `\n` or `\r\n`; both are left out |
| `string[] words(string s)` | however much space is between them |
| `string[] split(string s, string sep)` | |
| `Iter<string> each_line(string s)`, `each_word(s)`, `each_split(s, sep)` | the same as `lines`, `words` and `split`, one at a time: for [`std:iter`](#stditer), and for texts that aren't read to their end |
| `string join(string[] parts, string sep)` | |
| `string replace(string s, string from, string to)` | every `from` |

## `std:slices`

```c
import "std:slices";
```

None of these change the slice they are given. Filtering, mapping, sorting and grouping are in the language: comprehensions, `sort()` and queries.

| Signature | Notes |
|---|---|
| `int index_of<T>(T[] xs, T x)`, `bool contains(xs, x)` | -1 if it isn't there |
| `int find<T>(T[] xs, Pred<T> f)` | `Pred<T>` is `bool(T x)`. Index of the first that `f` is true for, or -1 |
| `bool any(xs, f)`, `bool all(xs, f)` | |
| `int min_by<T>(T[] xs, Score<T> score)`, `max_by(xs, score)` | `Score<T>` is `float(T x)`. Index of the lowest or highest, or -1 |
| `bool equal(a, b)` | the same values in the same order |
| `T[] copy(xs)`, `concat(a, b)`, `reversed(xs)` | |
| `T[] inserted(xs, int i, T x)` | with `x` at index `i` |
| `T[][] chunks(xs, int n)` | parts of `n`; the last may be shorter |
| `T[] shuffled(xs)` | the same order again after the same `rand_seed()` |

## `std:path`

```c
import "std:path";
```

Works on the text only and never looks at the disk; that is what [`loki:fs`](../sys/fs.md) is for. Both `/` and `\` are separators, and results have `/`, which every system understands.

| Signature | Notes |
|---|---|
| `string join(string a, string b, string c = "", string d = "")`, `join_all(string[] parts)` | normalised. What comes before an absolute part is dropped, empty parts are skipped |
| `string normalise(string p)` | without `.`, `..` and doubled separators where possible: `"a/./b/../c"` is `"a/c"`. What is left of `"a/.."` is `"."` |
| `string base(string p)`, `string dir(string p)` | `"b.txt"` and `"a"` of `"a/b.txt"`. `dir("b.txt")` is `"."` |
| `string ext(string p)`, `string stem(string p)` | `".gz"` and `"a.tar"` of `"x/a.tar.gz"`. `".profile"` has no extension |
| `string with_ext(string p, string extension)` | `with_ext("a.txt", ".md")` is `"a.md"` |
| `string[] parts(string p)` | the names, without the root |
| `bool is_absolute(string p)` | `/x`, `C:\x`, `\\server\share` |
| `string relative(string base_dir, string p)` | `relative("a/b", "a/c")` is `"../c"`. Both absolute or both relative |
| `bool is_inside(string base_dir, string p)` | by the names only: a link can still lead out. To keep a script in a folder, use a [bastion](../runtime/bastion.md) |

## `std:set`

```c
import "std:set";
set.Set<string> tags = set.of(["new", "red"]);
set.Set<int> none = set.Set<int>{};
```

`T` can be whatever can be a key of a map. A set is a class: a second variable is the same set.

| Method of `set.Set<T>` | Notes |
|---|---|
| `bool add(T x)`, `bool remove(T x)` | false if it was there already, or wasn't |
| `void add_all(T[] xs)`, `void clear()` | |
| `bool has(T x)`, `int len()` | |
| `T[] items()`, `Iter<T> iter()` | in the order they were added: as a slice, or one at a time |
| `Set<T> union(other)`, `intersect(other)`, `except(other)`, `copy()` | new sets |
| `bool equals(other)`, `is_subset(other)` | the order doesn't matter |

## `std:queue`

```c
import "std:queue";
queue.PriorityQueue<string> jobs = queue.PriorityQueue<string>{};
```

| Method of `queue.Queue<T>` | Notes |
|---|---|
| `void push(T x)`, `T pop()`, `T peek()`, `int len()`, `void clear()` | first in, first out. Taking from the front doesn't move the rest, as `remove(0)` of a slice does |

| Method of `queue.PriorityQueue<T>` | Notes |
|---|---|
| `void push(T x, float priority)` | |
| `T pop()`, `T peek()`, `float peek_priority()` | the lowest priority; of equals, the one that came first |
| `int len()`, `void clear()` | |

| Method of both | Notes |
|---|---|
| `T! try_pop()`, `T! try_peek()` | an error of kind `.End` if it is empty, where `pop` and `peek` are a runtime error |
| `Iter<T> drain()` | takes one after the other until there is none, also what is pushed in between |

## `std:signal`

```c
import "std:signal";
class Player { int hp; signal.Signal<int> hurt; }

void main() {
    Player p = Player{ .hp = 10, .hurt = signal.Signal<int>{} };
    int id = p.hurt.connect(amount => print("ouch", amount));
    p.hurt.emit(3);
    p.hurt.disconnect(id);
}
```

| Method of `signal.Signal<T>` | Notes |
|---|---|
| `int connect(Handler<T> f)` | `Handler<T>` is `void(T value)`: a function, a lambda or a bound method (`hud.on_hurt`). Gives the number for `disconnect` |
| `int once(Handler<T> f)` | only for the next `emit` |
| `bool disconnect(int id)`, `void clear()`, `int len()` | |
| `void emit(T value)` | calls them in the order they were connected |

A listener may connect and disconnect while it is called: one that is taken out isn't called any more, a new one hears from the next `emit`. For more than one value, make a struct of them. Between threads, use message queues.

## `std:iter`

Steps for an `Iter<T>`, which is what a [function with `yield`](../runtime/core.md#generators-yield) returns. They work out a value only when it is asked for, so they are fine with what never ends.

```c
import "std:iter";
Iter<int> numbers() { int n = 1; while (true) { yield n; n++; } }

void main() {
    auto odd_squares = numbers()
        |> iter.where(n => n % 2 == 1)
        |> iter.each(n => n * n);
    for (int n : odd_squares |> iter.take(5)) print(n);         // 1 9 25 49 81
}
```

`Pred<T>` is a function `bool f(T x)`, `Map<T, U>` one `U f(T x)`, and `Fold<T, U>` one `U f(U so_far, T x)`.

| Function | Gives |
|---|---|
| `Iter<T> of<T>(T[] all)` | the elements of a slice |
| `Iter<int> range(int lo, int hi, int step = 1)` | `lo`, `lo + step`, and so on, below `hi`; above it if `step` is negative |
| `Iter<T> where<T>(Iter<T> it, Pred<T> fits)` | those that fit |
| `Iter<U> each<T, U>(Iter<T> it, Map<T, U> f)` | what `f` makes of each |
| `Iter<T> take<T>(Iter<T> it, int n)`, `Iter<T> skip<T>(Iter<T> it, int n)` | the first `n`; all but the first `n` |
| `Iter<T> take_while<T>(Iter<T> it, Pred<T> fits)` | those before the first that doesn't fit |
| `Iter<T> chain<T>(Iter<T>[] all)` | one after the other |
| `Iter<Pair<A, B>> zip<A, B>(Iter<A> a, Iter<B> b)` | pairs with an `a` and a `b`, until one of the two ends |
| `Iter<T[]> chunks<T>(Iter<T> it, int n)` | slices of `n`; the last may be shorter |
| `Iter<T> flatten<T>(Iter<Iter<T>> all)`, `Iter<U> flat_map<T, U>(Iter<T> it, Iter<U>(T) f)` | all of those in each, and in what `f` makes of each |
| `T! first<T>(Iter<T> it)`, `T! find<T>(Iter<T> it, Pred<T> fits)`, `bool any<T>(Iter<T> it, Pred<T> fits)` | stop as soon as they know. An error of kind `.End` if there is none |
| `T[] all<T>(Iter<T> it)`, `int count<T>(Iter<T> it)` | read it to the end: as a slice, or only how many |
| `U fold<T, U>(Iter<T> it, U start, Fold<T, U> f)` | reads it to the end, into one value |

Each takes its source over: it goes on from where that is, and closes it at the end.

For a `TryIter<T>`, one that can fail, there are `try_where`, `try_each` (whose function can fail, too), `try_take`, `try_skip`, `try_all`, `try_count` and `try_fold`, and `try_of` makes one of an `Iter<T>`. An error of the source, or of the function, ends them and is passed on: `string[] odd = try iter.try_all(lines |> iter.try_where(fits));`

## `std:coro`

Functions that wait for seconds, for something to happen or for each other, and then go on. How to use it: [HOWTO — scripts that wait](../../HOWTO/coroutines.md). Example: `apps/heist`. It needs no window.

```c
import "std:coro";
coro.Group scripts = coro.group();
bool open = false;

coro.Script walk() { print("walks"); yield coro.wait(2); print("is there"); }
coro.Script opening() {
    yield coro.until(() => open);
    yield walk();
    yield coro.any([walk(), coro.wait(1)]);
}

void main() {
    scripts.start(opening());
    open = true;
    while (scripts.len() > 0) scripts.step(0.1);        // in a game: once in tick() or frame()
}
```

A `coro.Script` is an `Iter<coro.Wait>`: a [function with `yield`](../runtime/core.md#generators-yield) that yields what it waits for. `yield;` waits for the next step.

| To wait for | Notes |
|---|---|
| `Timer wait(float seconds)` | what is left of a step counts for the next wait, so times add up exactly |
| `Until until(Check fits, float most = 0)` | `Check` is `bool()`: asked once in each step. Gives up after `most` seconds, if that isn't 0, and is `timed_out` then |
| `Over over(float seconds, Step go)` | `Step` is `void(float how_far)`: calls `go` in each step with how far it is, above 0 up to 1. The 1 always comes |
| `All all(Wait[] parts)` | the last of them |
| `Any_Of any(Wait[] parts)` | the first of them: `int first` is its number. The others are cancelled |
| another `Script`, or a `Task` | to its end |
| `interface Wait { bool next(); void close(); }` | anything else that has these: `next` is called in each step for as long as it gives `true` |

| `Group`, from `group()` | Notes |
|---|---|
| `Task start(Wait what)` | it runs from the next step on |
| `void step(float dt)` | all of them, in the order they were started, each up to its next `yield` |
| `void clear()` | cancels all |
| `int len()` | how many are not done |

| `Task` | Notes |
|---|---|
| `void cancel()` | ends it and runs its `defer`s, the innermost script first. From inside the script: at its next `yield` |
| `bool done`, `cancelled`, `paused` | set `paused` yourself |
| `Task then(Action f)` | `Action` is `void()`: called at its end, not if it is cancelled. Gives the task itself |

| Other | Notes |
|---|---|
| `float delta()` | seconds since the script went on the last time |
| `Script caught(TryIter<Wait> script, OnError failed)` | `OnError` is `void(Error e)`. For a script that can fail: an error ends it and goes to `failed` |
| `Task task(Wait what)` | one without a group. It does nothing until something waits for it with `all` or `any`, or calls `run()` |

## `std:vec2`

```c
import "std:vec2";
```

| Signature | Notes |
|---|---|
| `Vec2 of(float x, float y)` | |
| `Vec2 zero()` | |
| `Vec2 from_angle(float radians)` | length 1 |
| `float distance(Vec2 a, Vec2 b)`, `float distance2(a, b)` | `distance2` is squared, and quicker to compare |
| `Vec2 lerp(Vec2 a, Vec2 b, float t)` | from `a` to `b` as `t` goes from 0 to 1 |
| `Vec2 move_toward(Vec2 cur, Vec2 target, float max_delta)` | without passing it |

`vec2.Vec2` has the fields `x` and `y`, and these methods. They return new vectors: `p = p.add(v)`.

| Method | Notes |
|---|---|
| `Vec2 add(Vec2 o)`, `Vec2 sub(Vec2 o)` | |
| `Vec2 scale(float k)`, `Vec2 negated()` | |
| `Vec2 mul(Vec2 o)` | by component |
| `Vec2 along(Vec2 dir, float k)` | `add(dir.scale(k))`: a step along a direction |
| `float dot(Vec2 o)` | |
| `float cross(Vec2 o)` | its sign tells which side `o` is on |
| `float length()`, `float length2()` | `length2` is squared |
| `float angle()` | radians |
| `Vec2 normalized()` | length 1 |
| `Vec2 limited(float longest)` | no longer than that |
| `Vec2 rotated(float radians)` | from x towards y |
| `Vec2 reflect(Vec2 normal)` | bounced off a surface. `normal` has length 1 |
| `string str()` | `"(1.0, 2.0)"` |

## `std:vec3`

```c
import "std:vec3";
```

Right-handed with y up, as in [`sdl:g3d`](../sdl/g3d.md). Angles are in radians.

| Signature | Notes |
|---|---|
| `Vec3 of(float x, float y, float z)` | |
| `Vec3 zero()`, `Vec3 one()` | |
| `Vec3 up()`, `Vec3 right()`, `Vec3 forward()` | y, x and -z: `forward` is where an unturned camera looks |
| `Vec3 from_angles(float yaw, float pitch)` | the direction of a `g3d.Transform` with these, but in radians. Length 1 |
| `float distance(Vec3 a, Vec3 b)`, `float distance2(a, b)` | `distance2` is squared, and quicker to compare |
| `Vec3 lerp(Vec3 a, Vec3 b, float t)` | |
| `Vec3 move_toward(Vec3 cur, Vec3 target, float max_delta)` | without passing it |

`vec3.Vec3` has the fields `x`, `y` and `z`. The methods return new vectors.

| Method | Notes |
|---|---|
| `Vec3 add(Vec3 o)`, `Vec3 sub(Vec3 o)`, `Vec3 scale(float k)`, `Vec3 negated()` | |
| `Vec3 mul(Vec3 o)` | by component |
| `Vec3 along(Vec3 dir, float k)` | `add(dir.scale(k))`: a step along a direction |
| `float dot(Vec3 o)`, `Vec3 cross(Vec3 o)` | `right.cross(forward)` is up, and `forward.cross(up)` is right |
| `float length()`, `float length2()` | `length2` is squared |
| `Vec3 normalized()` | length 1. The zero vector stays zero |
| `Vec3 limited(float longest)` | no longer than that |
| `Vec3 project(Vec3 o)` | the part that points along `o` |
| `Vec3 reject(Vec3 normal)` | the rest: flattened onto the plane with that normal |
| `Vec3 reflect(Vec3 normal)` | bounced off a surface. `normal` has length 1 |
| `Vec3 rotated(Vec3 axis, float radians)` | counter-clockwise as seen from the tip of `axis`, which has length 1 |
| `float angle_to(Vec3 o)` | 0 to `PI` |
| `string str()` | `"(1.0, 2.0, 3.0)"` |

## `std:spline`

```c
import "std:vec3";
import "std:spline";
```

How to use it: [HOWTO — tracks and curves](../../HOWTO/tracks-and-curves.md).

A `Curve` is smooth (Catmull-Rom) and goes through all of its points.

| Signature | Notes |
|---|---|
| `Curve closed(vec3.Vec3[] points)`, `Curve open(vec3.Vec3[] points)` | with or without a way back to the first point |
| `Path path(Curve c, int steps, Up up = .World)` | measures a curve and cuts it into equal steps |

| Method of `spline.Curve` | Notes |
|---|---|
| `vec3.Vec3 at(float t)` | `t` goes from 0 to 1. The points are equally far apart in `t`, not in distance |
| `vec3.Vec3 tangent(float t)` | the direction there, length 1 |
| `int segments()` | the pieces between points |

A `Path` works in distances: `at(10)` and `at(11)` are one unit apart, so things move along it steadily. It also knows which way is right and up. With `spline.Up.World`, up stays as near to y as it can, as for a road. With `spline.Up.Carried` it turns only as much as the path does, which loops and rollercoasters need.

| `spline.Path` | Notes |
|---|---|
| `Frame[] frames`, `float length`, `float spacing`, `bool is_closed` | |
| `Frame at(float distance)` | a closed path goes round again, an open one stops at its ends |
| `Near nearest(vec3.Vec3 p, int hint = -1)` | the place on the path nearest to a point. `hint` is the `index` it found last time: it then looks only near there, which is quicker and stays on the right part where a path crosses itself |
| `float gap(float from_distance, float to_distance)` | the short way round a closed path; negative is backwards |
| `float turn(int i)` | how sharply it turns at a frame, in radians per unit: right is positive. `1 / turn` is the radius |
| `float climb(int i)` | the same upwards: positive in a dip, negative over a crest |
| `void bank(float strength, float most, float smooth)` | leans it into its turns: `strength` radians for a `turn` of 1, at most `most`, evened out over `smooth` units |
| `void lean(int i, float radians)` | leans one frame to the right |
| `float place(float distance)`, `int index(float distance)` | the distance brought onto the path, and the frame before it |

| `spline.Frame` | Notes |
|---|---|
| `vec3.Vec3 pos`, `forward`, `right`, `up` | directions have length 1 |
| `vec3.Vec3 offset(float side, float height)` | a place beside it and above it |

`spline.Near` has `float distance`, `float side` (right of the path is positive), `float height` and `int index`.

## `std:game/actions`

```c
import "std:game/actions";
import "sdl:gamepad";           // for the names of its buttons
```

What the player wants, by name, whatever it is done with. How to use it: [HOWTO — 2D games](../../HOWTO/2d-games.md). It suits 3D games just as well.

| `Map`, from `map_of(int pad = 0)` | Notes |
|---|---|
| `void keys(string name, Key[] ks)`, `mouse_button(name, int b)`, `button(name, gamepad.Button b, float way = 1)` | what does it. Each call adds more. `way` -1: the left or upper end of an axis |
| `void axis(string name, Key[] less, Key[] more)`, `stick(name, gamepad.Axis a, float way = 1)` | from -1 to 1 |
| `void push(string name, gamepad.Axis a, float way = 1)` | a stick pushed one way, or a trigger, as a button |
| `void clear(string name)` | forgets what does it, to bind it anew |
| `void event(Event ev)` | every event of `poll_event`, so that a tap shorter than a frame counts |
| `void update(float dt)` | once in every tick, or in every frame |
| `bool down(string name)`, `pressed(name)`, `released(name)`, `float held(name)` | now; since the last update; for how many seconds |
| `float value(string name)`, `Vec2 direction(string x, string y)` | -1 to 1; two axes, no longer than 1 |
| `bool take(string name, float within = 0.12)` | pressed at most so many seconds ago? True once for each press |
| `string label(string name)` | what to press: `"Space"`, or `"South"` after the gamepad was used |
| `float dead` | a dead zone on top of that of `sdl:gamepad` (0) |
| `key`, `mouse`, `held_button`, `stick_at` | the functions it asks: replace them for tests, replays and computer players |

| `Grace`, from `grace(float time = 0.1)` | something that stays true a little longer than it is |
|---|---|
| `void update(bool now, float dt)`, `bool ok()`, `void spend()` | the ground just after the edge. `spend` when it is used |

## `std:art/sprites`

```c
import "std:art/sprites";
```

Pixel art without image files. How to use it: [HOWTO — sprites](../../HOWTO/sprites.md). Example: `examples/2d/sprites`. It needs no window; [`textures.of(s.image())`](../sdl/sdl3.md#generated-textures) makes a texture. Colours are `0xRRGGBB`.

| Signature | Notes |
|---|---|
| `Sprite text(string[] rows, int[] palette = PICO8)` | a character for each cell: `0`-`9`, `a`-`z` are places in the palette, all else is clear |
| `Sprite blank(int w, int h)` | to draw into |
| `Sprite monster(int seed, int size = 16)`, `monster_of(Monster kind, int seed, int size = 16)` | `Blob`, `Walker`, `Flyer`, `Crawler`, `Ghost` |
| `Sprite ship(int seed, int size = 16)` | from above, its nose up |
| `Sprite item(Item kind, int seed = 0, int size = 16)` | `Sword`, `Axe`, `Staff`, `Shield`, `Potion`, `Key`, `Gem`, `Ring`, `Coin`, `Heart`, `Scroll`, `Bomb`, `Star`, `Chest`, `Apple`, `Mushroom` |
| `Sheet sheet(Sprite[] all, int wide = 256)` | all in one picture: `image`, and `parts` with `x`, `y`, `w`, `h` in the same order |

| `Sprite` | Notes |
|---|---|
| `texture.Image image()`, `string[] rows()` | a picture; as `text` reads it |
| `int w`, `h`, `int[] cells`, `colors` | row by row, each a place in `colors` or `CLEAR` |
| `int[] flat` | colours that `shaded` leaves alone |
| `int color_at(int x, int y)`, `bool clear_at(x, y)`, `int at(x, y)` | `CLEAR` outside too |

| Draws into it | Notes |
|---|---|
| `void dot(int x, int y, int color)`, `over(x, y, color)` | `over`: only where something is. `CLEAR` rubs out |
| `void box(int x, int y, int bw, int bh, int color)`, `ellipse(cx, cy, rx, ry, color)`, `line(x1, y1, x2, y2, color, int thick = 1)`, `triangle(x1, y1, x2, y2, x3, y3, color)` | |
| `void stamp(Sprite s, int x, int y)`, `mirror()` | another one on top; the left half again on the right |

| Returns a new one | Notes |
|---|---|
| `Sprite shaded(float strength = 0.3, int depth = 0)` | light from the upper left. `depth`: cells from the edge to the plain colour, 0 by its size |
| `Sprite outlined(int color = INK)` | 2 wider and higher. With `CLEAR`, a dark tone of what is next to it |
| `Sprite flipped()`, `upended()`, `turned()` | left and right, top and bottom, a quarter clockwise |
| `Sprite scaled(int by)`, `padded(int by)`, `moved(int dx, int dy)`, `copy()` | |
| `Sprite swapped(int from, int to)`, `with_palette(int[] palette)`, `limited(int[] palette)` | one colour; all, place by place; each to the nearest one |
| `Sprite dyed(float turn)`, `silhouette(int color = 0xffffff)`, `recolored(ColorMap f)` | all hues turned, 0 to 1; one colour; your own |

`PICO8`, `SWEETIE` (16 colours each) and `POCKET` (4) are palettes. `hsv(h, s, v)`, `to_hsv(color)`, `hue_turned(color, turn)`, `tone(color, by)` (lighter up to 1, darker down to -1) and `nearest(palette, color)` are for colours.

## `std:game/procgen`

```c
import "std:game/procgen";
```

Maps made up from a seed. How to use it: [HOWTO — maps from a seed](../../HOWTO/maps-from-a-seed.md). Example: `examples/games/procgen`. It needs no window. The same seed and settings give the same map with every backend and on every system, and every open cell can be reached from every other.

| Signature | Notes |
|---|---|
| `Map rooms(int w, int h, int seed, Rooms like = dungeon())` | rooms and corridors (BSP) |
| `Map caves(int w, int h, int seed, Caves like = cave())` | caves (a cellular automaton) |
| `Map mines(int w, int h, int seed, Mines like = mine())` | passages (a drunken walk) |
| `Map of(string[] rows, int seed = 0)`, `blank(int w, int h, int seed = 0)` | drawn by hand; all rock |
| `Vec2[] points(float w, float h, float apart, int seed)` | points in a rectangle, none closer than `apart` to another and no large gaps (Poisson disk) |

| Settings | Notes |
|---|---|
| `Rooms`, from `dungeon()` | `int least` (4), `most` (11): cells along a side; `int wide` (1): corridors; `float loops` (0.25): more corridors than needed, for each room; `float doors` (0.6): how many of the places for one have a door |
| `Caves`, from `cave()` | `float fill` (0.45): rock before smoothing, 0.4 is wide and 0.5 tight; `int passes` (5): less is rougher; `int least` (20): smaller caves are filled in |
| `Mines`, from `mine()` | `float open` (0.3): how much is dug away; `float straight` (0.85): how often a digger goes on the same way; `int walk` (40): steps until the next one begins |

Change one with `with`: `procgen.cave() with { fill = 0.5 }`.

| `Map` | Notes |
|---|---|
| `int w`, `h`, `seed`, `int[] cells` | row by row, as characters: `WALL` is `#`, `FLOOR` is `.`, `DOOR` is `+`. The outermost are always `WALL` |
| `Spot start`, `goal` | far apart: in the middle of rooms, or anywhere in caves and mines |
| `Room[] places`, `Link[] links` | of `rooms` only: `x`, `y`, `w`, `h`, `center()`, `has(spot)`, `gap(room)`; and which two (`a`, `b`) have a corridor |
| `Spot[] scatter(string what, float apart, int most = all, bool(Spot) fits = null)` | cells of floor, none closer than `apart` to another. Each name has dice of its own |
| `int[] steps(Spot from)` | how far it is to each cell, as `cells`; -1 where there is no way |
| `int cell(int x, int y)`, `bool open(x, y)`, `void set(x, y, int cell)` | `WALL` outside |
| `int walls(int x, int y)` | how many of its four neighbours are rock: 3 is a dead end |
| `int room_at(Spot s)` | its place in `places`, or -1 |
| `string[] rows()` | as text, for `physics2d.tiles(level.rows(), 16)` or `print` |
| `void join(int least = 0)`, `place_ends()` | after you changed it: tunnels to what isn't connected; a new `start` and `goal` |

`Spot`: `int x`, `y`, `float away(Spot o)`, `int away2(Spot o)` (squared).

| Seeds | Notes |
|---|---|
| `int sub(int seed, string what)`, `math.Rng dice(int seed, string what)` | a seed, or dice, for one part of a game: the others stay as they were when it changes |
| `T pick<T>(T[] from, math.Rng r)`, `void shuffle<T>(T[] all, math.Rng r)`, `bool chance(math.Rng r, float p)` | |

An 80 by 80 map takes about 20 ms, one of 160 by 160 up to 200 ms.

## `std:game/nav`

```c
import "std:game/nav";
```

Finding the way on a grid of cells, and what can be seen from one. How to use it: [HOWTO — chasing, fleeing and seeing](../../HOWTO/finding-the-way.md). Example: `examples/games/nav`. It needs no window. Cells are the `Spot`s of [`std:game/procgen`](#stdgameprocgen).

| Makes a `Ground` | Notes |
|---|---|
| `Ground on(procgen.Map level, string solid = "#", string dark = "#+")` | `solid`: nobody walks there. `dark`: nobody sees through it |
| `Ground grid(int[] cells, int w, string solid = "#", string dark = "#+")` | also for `physics2d.Tiles`: `nav.grid(tiles.cells, tiles.w)` |
| `Ground text(string[] rows, string solid = "#", string dark = "#+")` | |

| `Ground` | Notes |
|---|---|
| `Spot[] route(Spot from, Spot to, int most = 0)` | the cheapest way (A*), the next step first, without `from`. Empty: no way, or none of at most `most` steps |
| `Flow flow(Spot to, int most = 0)`, `flow_to(Spot[] all, int most = 0)` | the way from everywhere to one place, or to the nearest of some |
| `Eyes eyes(int far)` | for somebody who sees that many cells |
| `bool sees(Spot a, Spot b)`, `Spot[] line(Spot a, Spot b)` | is nothing dark in between; the cells of a line, with both ends. The same from `b` to `a` |
| `bool eight` | slanted steps too, never past the corner of a wall. They cost 1.4 |
| `void price(int cell, int to)` | what a step onto all cells of a kind costs: 1, more for mud, 0 for a wall |
| `void change(Spot s, int to, bool is_dark)` | one cell: a door, a wall that breaks |
| `void enter(Spot s)`, `leave(s)`, `move(from, to)`, `bool taken(s)` | where somebody stands. `route` goes round them, `next` waits |
| `int w`, `h`, `int[] cost`, `bool[] dark`, `bool open(int x, int y)` | |

| `Flow` | Notes |
|---|---|
| `Spot next(Spot from)` | the next step; `from` itself if none is nearer and free |
| `Vec2 way(Vec2 pos, float size)` | a direction, 1 long, for what moves freely; `size` is that of a cell. 0 at the goal |
| `Iter<Spot> path(Spot from)` | the cells from there to the goal, with both, one after the other. It ends early where somebody stands in the way |
| `float distance(Spot s)` | in steps, -1 where there is no way |
| `void update(Spot to)`, `update_to(Spot[] all)` | after the goal has moved, or the ground has changed |
| `Flow fleeing()` | where to run from it |

| `Eyes` | Notes |
|---|---|
| `void look(Spot from)` | works out what is seen, walls too (symmetric shadow casting). After each step, and when a door opens |
| `bool sees(Spot s)`, `knows(Spot s)` | now; ever |
| `Iter<Spot> visible()` | all that is seen now |
| `bool[] now`, `known`, `int[] lit` | cell by cell; the places of those that are seen now |

On a cave of 80 by 80 cells: `route` across all of it takes 2 to 5 ms, a flow 7 ms, with `eight` 16 ms, `look` 0.03 ms, `next` 0.002 ms.

## `std:game/scene`

```c
import "std:game/scene";
```

Which part of a game is on, and menus. How to use it: [HOWTO — title, pause and menus](../../HOWTO/scenes-and-menus.md). Example: `apps/platformer`. Only drawing needs a window.

| `Stage<T>`, from `stage<T>(T first, Cover cover = .Fade)`, with an `enum` of yours for `T` | Notes |
|---|---|
| `bool update(float dt)` | true once when a new one comes on, and at the start: set it up then |
| `void go(T to)` | fades out, and in again. The same one: from its beginning |
| `void open(T top)`, `close()` | one on top of the other, without a fade |
| `T now`, `bool shows(T what)` | the one on top; also those below it |
| `bool leaving`, `float dark`, `age` | during a fade out; how much is covered, 0 to 1; seconds since `now` came on |
| `void draw()` | the fade. After everything else |
| `float seconds`, `Cover cover`, `int color`, `Vec2 eye` | of each half (0.35); `Fade`, `Iris`, `Wipe`; `0xRRGGBB`; where the iris closes, as a part of the window |

| `Menu`, from `menu(font.Font face, int pad = 0)` | Notes |
|---|---|
| `Entry add(string id, string text)` | to press |
| `Entry range(string id, string text, int value, int least, int most)` | a number |
| `Entry onoff(string id, string text, bool on)` | off or on |
| `Entry choice(string id, string text, string[] choices, int value = 0)` | one of several |
| `string update(float dt)` | the `id` that was pressed or changed, `"back"`, or `""` |
| `int value(string id)`, `bool on(string id)`, `Entry entry(string id)` | |
| `void open()` | before it shows again: the first entry, and keys that are down don't count until they are let go. The first `update` does it, if you don't |
| `void draw(float x, float y, float alpha = 1)`, `float height()` | `x`: the middle, `y`: the top of the first line |
| `bool moved`, `int at` | another entry was chosen in the last update; which one is, or -1 |
| `int color`, `chosen`, `grey`, `float line` | `0xRRGGBB`; pixels from one entry to the next |
| `actions.Map does` | its keys: "up", "down", "less", "more", "ok", "back", "click" |

`Entry`: `string id`, `text`, `int value`, `bool off` (grey, can't be chosen), `string[] choices`.

## `std:game/saves`

```c
import "std:game/saves";
```

Settings, high scores and saved games, as JSON files. How to use it: [HOWTO — file IO](../../HOWTO/file-io.md#settings-and-saved-games). Example: `apps/platformer`. It needs no window.

| `Store`, from `store(string studio, string game)` or `store_in(string dir)` | Notes |
|---|---|
| `T load<T>(string name, T fresh)` | what was saved. `fresh` if there is nothing or it is damaged; fields that the file lacks come from `fresh`, too, also in structs in it, but not entries of maps, as those may have been taken out |
| `bool save(string name, Any value)` | anything [`loki:json`](../sys/serial.md) can write. False if it couldn't |
| `bool has(string name)`, `int when(string name)` | when it was saved, in seconds since 1970, or 0 |
| `string[] names(string start = "")` | all that begin like this, sorted |
| `void remove(string name)` | |
| `string problem`, `dir` | what went wrong the last time, or `""`; the folder |

`store` uses the folder that the system has for this user and game. In [a bundle](../runtime/fenrir.md), which may not use that, it is `state` of the program, as `app.state` of [`loki:app`](../sys/app.md) (`dir` is then `state:/`). `store_in` uses any other folder. Names are letters, digits, `-` and `_`. The file before the last is kept as `.old`, and loaded if the newest is damaged; a damaged one is kept as `.bad`.

| `Scores`, from `scores(int most = 10, bool low = false)` | Notes |
|---|---|
| `int add(float value, string name = "")` | its place, 0 for the first, or -1 if it isn't among the best |
| `int place(float value)` | the same, without adding it |
| `Score[] all` | the best first: `float value`, `string name` |

`low`: the lowest is the best, as for times.

## `std:art/font`

```c
import "std:art/font";
```

A font of strokes, without a file. How to use it: [HOWTO — text and fonts](../../HOWTO/text-and-fonts.md#letters-made-by-code). Example: `examples/2d/fonts`. It knows ASCII, Latin-1, `€ Œ œ Ÿ`, the usual dashes and quotation marks, `…`, `•` and four arrows; anything else is a box. Only drawing needs a window.

| Signature | Notes |
|---|---|
| `Face face(float size, Look look = look(), string letters = "")` | `size` in pixels; a capital is 0.7 of it high. `letters`: only these, which is quicker |
| `Letters letters(Look look = look())` | the letters as lines, for the texts of [`loki:vector`](../media/vector.md). Without outline, shadow and `contrast` |
| `Look look()`, `Look rounded()` | the normal one, to change with `with`: round corners, lines as thick everywhere |
| `Look sans()` | for interfaces: squarer corners, level strokes a little thinner |
| `Look serif()` | for titles and stories: thin level strokes, and feet |
| `Look mono()` | for tables, code and grids: every letter is as wide, in cells twice as high as wide. It also has lines and blocks that join those in the next cell: `─│┌┐└┘├┤┬┴┼`, the same thick and double, `╭╮╰╯`, `▁` to `█`, `▏` to `▉`, `▀▐■` and `░▒▓` |

| `Font`, an interface | Notes |
|---|---|
| `draw`, `center`, `right`, `width`, `height`, `line_height`, `wrap`, `picture` | a `Face`, or a font of SDL: [`load_font` and `builtin_font`](../sdl/sdl3.md#fonts). `std:game/scene`, `std:2d/popups` and `loki:ui` take any of them |

| `Face` | Notes |
|---|---|
| `void draw(string s, float x, float y, int color = 0xffffff, float alpha = 1, float scale = 1)` | `x`, `y`: the top left of the first line. `\n` starts a new line. `scale` is for a letter that grows for a moment |
| `void center(...)`, `right(...)` | the same, with `x` in the middle or at the right end of each line |
| `float width(string s)`, `height(string s)`, `line_height()` | in pixels: the longest line; all lines; one line |
| `string wrap(string s, float wide)` | with line breaks |
| `Texture! picture(string s)` | one line, in white, without outline and shadow |
| `float size`, `capital`, `line`, `above` | how high a capital is; from one line to the next; from the top of a line to that of its capitals |
| `texture.Image image`, `map[int]Glyph glyphs` | the letters in white, and where each is, by code point. 0 is the box |
| `void free()` | gives its texture back |

| `Look`, a struct | Notes |
|---|---|
| `float weight` | how thick the strokes are, as a part of the size (0.1) |
| `float wide`, `round`, `slant` | 1 is normal; the corners, 0 to 1 (1); 0.2 leans to the right |
| `float gap`, `line` | between letters (0.1) and from line to line (1.3), as a part of the size |
| `float advance`, `bool slash_zero` | every letter takes this part of the size, and wide ones are squeezed (0: each its own); a line through the 0 |
| `float contrast` | how much thinner level strokes are than upright ones, 0 to 1 (0) |
| `float serif` | how far the feet reach (0: none) |
| `int outline`, `outline_color` | pixels around the letters; `0xRRGGBB` |
| `float shadow`, `int shadow_color` | pixels to the right and down |

All letters take about 0.03 seconds at a size of 18, 0.05 at 32 and 0.6 at 72 with an outline. Digits are all equally wide.

## `std:ui/cells`

A grid of letters and coloured squares, for games and tools that look like a terminal. The same program runs in a terminal, with `cells.play`, and in a window, with [`std:ui/cells_ui`](#stduicells_ui). How to use it: [HOWTO — a game on a grid](../../HOWTO/grid-games.md). Example: `examples/ui/cells`, with Snake and falling blocks.

```c
import "std:ui/cells";
```

| Signature | Notes |
|---|---|
| `Grid grid(int w, int h, int fg = 0xD0D0D0, int bg = 0x000000)` | in cells. All colours are `0xRRGGBB` |
| `void! play(Game game, int w, int h, int fps = 30)` | runs a game in the terminal until its `update` gives `false`, or on Ctrl+C. `.Invalid` if this isn't a terminal. Afterwards the screen is as it was, also after a runtime error |

| `Game`, an interface | Notes |
|---|---|
| `bool update(float dt, string[] keys)` | the keys pressed since the last time: `"Up"`, `"Down"`, `"Left"`, `"Right"`, `"Enter"`, `"Escape"`, `"Space"`, `"Backspace"`, `"Tab"`, `"Delete"`, `"Home"`, `"End"`, `"PageUp"`, `"PageDown"`, or a letter as it was typed: `"a"`, `"A"`. A key that is held comes again and again; when it is let go isn't known, as a terminal doesn't say it. `false`: the end |
| `void draw(Grid g)` | on an empty grid each time |

A cell is twice as high as wide. `pixel` colours half of one, which is a square: a grid of 40 x 20 has 40 x 40 pixels. What is outside of the grid is left out.

| `Grid` | Notes |
|---|---|
| `void put(int x, int y, rune letter, int color = KEEP, int back = KEEP)` | without `back`, what is behind it stays. Letters that need two cells (emoji, Chinese) become a `?` |
| `int text(int x, int y, string s, int color = KEEP, int back = KEEP)` | with line breaks; gives the `x` after the last letter |
| `void center(int y, string s, ...)`, `right(int x, int y, string s, ...)` | in the middle of the grid; so that it ends at `x` |
| `void fill(int x, int y, int wide, int high, int color)` | |
| `void box(int x, int y, int wide, int high, int color = KEEP, int back = KEEP, themes.Border style = Single)` | lines around a part of it |
| `void pixel(int x, int y, int color)`, `pixels(x, y, wide, high, color)` | `y` counts half cells |
| `int pixel_at(int x, int y)`, `rune at(int x, int y)`, `string row(int y)` | what is there, for games and tests |
| `void clear()`, `void theme(themes.Palette p)` | all empty; the colours of a theme of [`loki:themes`](../media/themes.md), from the next `clear` on |
| `int w`, `h`, `fg`, `bg` | |

`Screen` turns a grid into text for a terminal, `term.write(screen.show(g, term.width(), term.height()))`, and sends only the cells that changed. `play` does this for you.

## `std:ui/cells_ui`

Shows a grid of [`std:ui/cells`](#stduicells) in a window, with the letters of `font.mono()`. A module by itself, as it needs SDL3.

```c
import "std:ui/cells_ui";
```

| Signature | Notes |
|---|---|
| `Player! player(cells.Game game, int w, int h, string title, int high = 32, int fps = 30)` | opens a window if there is none, with cells `high` pixels high. Then `player.frame(dt)` in each frame, until it gives `false`. The window can have any size: the cells grow with it |
| `string key_name(Event e)` | the name that `Game.update` has for a key, or `""` |

| `View` | Notes |
|---|---|
| `void show(cells.Grid g)` | takes over the cells that changed |
| `void resize(int high)`, `void fit(int w, int h, float wide, float high)` | how high a cell is, in pixels; as large as there is room for `w` x `h` cells |
| `void draw(float x, float y)` | in the window |
| `ui.Rect widget(ui.Context ctx)` | between the other widgets of [`loki:ui`](../media/ui.md), with `ui_sdl.renderer_2d`. Gives the place it has |
| `int cell_w`, `cell_h`, `Texture texture`, `void free()` | |

## `std:ui/forms`

Asks for the fields of a struct, or for any list of values, in the terminal. How to use it: [HOWTO — forms](../../HOWTO/forms.md). Example: `examples/ui/forms`.

```c
import "std:ui/forms";
```

| Signature | Notes |
|---|---|
| `T! edit<T>(T value, string title = "")` | asks for the fields of a struct or class that are text, numbers, `bool` or an enum, and gives a changed copy. `.Closed` if it was left without OK, `.Invalid` without a terminal |
| `Form form_of<T>(T value, string title = "")`, `T answers<T>(Form f, T value)` | the two halves of `edit`: a form for it, and the copy with its answers |
| `Form form(string title)` | an empty one, to add fields to |

| Tag of a field | Notes |
|---|---|
| `@label("Players")`, `@help("...")` | instead of the name of the field; shown while it is asked for |
| `@range(2, 64)` | of a number, or how long a text is |
| `@needed`, `@secret`, `@skip` | not empty; shown as dots; not asked for |

| `Form` | Notes |
|---|---|
| `Form text(string name, string label, string value = "")`, `whole(...)`, `number(...)`, `toggle(...)` | adds a field for text, an `int`, a `float` or a `bool`, and gives the form, so that they can be written in a row |
| `Form choice(string name, string label, string[] choices, int value = 0)` | one of several |
| `Form needed()`, `range(float lo, float hi)`, `help(string text)`, `secret()`, `rule(Rule r)` | about the last field. A `Rule` is `string(string text)`: what is wrong, or `""` |
| `string text_of(string name)`, `int_of`, `float_of`, `bool is_on(name)`, `int chosen_of(name)` | the answers |
| `bool! run()` | shows it in the terminal and waits. `true`: left with OK |
| `bool done`, `accepted` | it was left; with OK |
| `bool check()`, `void accept()`, `void leave()` | looks at all fields; what OK does; what Cancel does |
| `Field field(string name)` | with `label`, `help`, `rule`, `problem`, `text`, ... |
| `themes.Palette look`, `string title`, `intro`, `ok`, `cancel` | the colours, from [`loki:themes`](../media/themes.md), what the frame says, text above the fields, and what the buttons say |

`string[] wrap(string s, int wide)` breaks a text into lines, and `string cut(string s, int n)` shortens it with a `…`.

A `Form` is a `Game` of [`std:ui/cells`](#stduicells): `update(dt, keys)` and `draw(grid)`.

## `std:ui/forms_ui`

The forms of [`std:ui/forms`](#stduiforms) in a window, with the widgets of [`loki:ui`](../media/ui.md). A module by itself, as it needs SDL3.

```c
import "std:ui/forms_ui";
```

| Signature | Notes |
|---|---|
| `bool draw(ui.Context ctx, forms.Form form)` | the fields and buttons, where the next widget would go. Call it in each frame. `true` when the form is done |
| `T! edit<T>(T value, string title = "")`, `bool! run(forms.Form form)` | as in `std:ui/forms`, for a program that doesn't draw frames of its own: opens a window if there is none, and waits |

## `std:ui/themes_ui`

Reusable painter and theme dropdown switcher for [`loki:ui`](../media/ui.md) apps, backed by [`loki:themes`](../media/themes.md) and `loki:ui_themes`. Picking a painter selects its paired palette and updates `ctx`; picking a theme keeps the chosen painter and updates `ctx`. No SDL dependency.

```c
import "std:ui/themes_ui";

themes_ui.Switcher look = themes_ui.switcher("adwaita_dark", "", t => t with { row_height = 26 });
look.apply(ctx);                     // in init()
// in frame():
if (look.draw(ctx)) { ... }          // stacked painter + theme dropdowns
if (look.draw_row(ctx, 26)) { ... }  // side-by-side in a toolbar
```

| Signature | Notes |
|---|---|
| `Switcher switcher(string want_theme = "adwaita_dark", string want_painter = "", Adjust tweak = null, string prefix = "themes_ui")` | builds a switcher with all 14 built-in painters and all 52 palettes; `tweak` (`ui.Theme(ui.Theme)`) adjusts every applied theme |
| `void add(Look look)` | appends a custom painter (`Look{.id, .name, .palette, .painter}`) to the painter dropdown |
| `void select(string want_theme = "", string want_painter = "")` | selects a theme and painter (empty or unknown `want_painter` picks the palette's matching painter) |
| `void apply(ui.Context ctx)` | calls `ctx.set_painter(...)` and `ctx.set_theme(...)` with `adjust` applied |
| `bool draw(ui.Context ctx)`, `bool draw_row(ui.Context ctx, float height = 0.0)` | renders stacked or 2-column painter + theme dropdowns and applies changes; returns `true` when either changed |
| `bool draw_painter(ui.Context ctx)`, `bool draw_theme(ui.Context ctx)` | renders just one of the two dropdowns |
| `string painter_id()`, `painter_name()`, `theme_id()`, `theme_name()` | current selection ids and labels (e.g. for saving to settings); `palette` and `base_theme` hold the active `themes.Palette` and unadjusted `ui.Theme` |
| `Look[] default_looks()`, `string painter_id_for(themes.Palette p)` | the built-in painter table and palette-to-painter lookup |

## `std:ui/tui`

Themed widgets for the terminal, in 24-bit colour, on top of [`loki:term`](../sys/term.md).

```c
import "std:ui/tui";

tui.Theme t = tui.gruvbox_dark();
print(tui.box(t, "Build complete.", "Loki"));
print(tui.table(t, ["Module", "State"], [["loki:term", tui.success(t, "READY")]]));
int i = tui.select(t, "Which one?", ["First", "Second"]);
```

The widgets return text, which can have several lines. `w = 0` is the width of the terminal.

| Signature | Notes |
|---|---|
| `string box(Theme t, string content, string title = "", int pad_x = 1, int min_width = 0)` | with a shadow if the theme has one |
| `string table(Theme t, string[] headers, string[][] rows)` | cells may have colours already |
| `string progress(Theme t, float fraction, int bar_width = 28, string label = "")` | 0 to 1 |
| `string rule(Theme t, string title = "", int w = 0)` | a line across |
| `string header_bar(Theme t, string left, string right = "", int w = 0)`, `status_bar(...)` | the first and the last line of a screen |
| `string menu(Theme t, string title, string[] choices, int selected, int min_width = 30)` | draws a menu |
| `int select(Theme t, string title, string[] choices, int initial = 0)` | shows one on the whole screen and waits: the index, or -1 for Esc |
| `string badge(Theme t, string s, BadgeKind kind = BadgeKind.Accent)` | `Accent`, `Success`, `Warning`, `Danger`, `Muted` |
| `string button(Theme t, string label, bool hovered = false, bool pressed = false, bool primary = false)` | a button to draw; `primary` is in the accent colour |
| `string text(Theme t, string s)`, `muted`, `accent`, `highlight`, `success`, `warning`, `danger` | text in a colour of the theme |
| `string paint(string s, Rgb fg, Rgb bg, bool bold = false, bool dim = false)` | in any colours: `tui.rgb(r, g, b)`, `tui.hex(0x83A598)` |
| `void fill_screen(Theme t)` | the background of the theme everywhere |

Themes: `apple2_green`, `plasma`, `amber`, `dos_blue`, `turbo_c`, `norton`, `c64`, `ibm3270`, `gruvbox_dark`, `gruvbox_light`, `linux_classic`, `everforest_dark`, `nord`, `catppuccin_mocha`, `catppuccin_latte`, `solarized_dark`, `solarized_light`, `tokyo_night`, `kanagawa`, `dracula`, `monokai`, `one_dark`, `rose_pine`, `vt100_white`, `eink_light`, `wordperfect`, `cga`, `cga_red_green`, `hercules`, `zx_spectrum`, `teletext`, `amstrad_cpc`, `gameboy`, and for people who don't see well `contrast_dark` and `contrast_light`. `all_themes()` has them all.

Their colours are in [`loki:themes`](../media/themes.md). `from_palette(themes.Palette p)` makes a theme from any of the 52 there, so also from those of windows: `tui.from_palette(try themes.by_name("Windows 95"))`.

The colours of buttons and fields are `surface`, `surface_hover` and `surface_active`, with `fg` on them (`pressed_fg` on the last), and `accent`, `accent_hover` and `accent_active`, with `accent_fg` on them. Change a theme with `with`:

```c
tui.Theme mine = tui.nord() with { accent = tui.hex(0x83A598), shadow = true };
```

Example: [`examples/cli/term/tui_themes_demo.loki`](../../../examples/cli/term/tui_themes_demo.loki) shows every theme.

## `std:art/shiny`

```c
import "std:art/shiny";
```

Recipes and pipeable combinators for [`loki:texture`](../media/texture.md). How to use them: [HOWTO — generated textures](../../HOWTO/generated-textures.md). Each returns a `texture.Recipe` that works as a picture, a tile or chunks of an endless plane. Colours are `0xRRGGBB`. `examples/2d/shiny` shows them all. In [maps](../sdl/sdl3.md#generated-textures) for 3D, `lava`, `stained_glass`, `circuits`, `neon_grid`, `windows`, `hologram`, `hex_armor`, `data_rain`, `starfield`, `nebula`, and `retro_grid` emit self-lit glow.

Nearly forty of them move when they are shown with [`textures.animate`](../sdl/sdl3.md#generated-textures) or `texture.frames`: water, lava, sludge and foam, `plasma` and its friends, neon, `circuits`, `hologram`, `data_rain`, screens and lamps, `starfield`, `nebula`, `warp_core`. `moving()` lists them. As still pictures they look as always.

### Ready-Made Recipes (6 Main Categories, 33 Sub-Categories)

| Category | Sub-Categories & Recipes |
|---|---|
| **Old School** (`oldschool`) | **`demoscene`**: `xor`, `plasma`, `moire`, `tunnel_rings`, `copper_bars` · **`pixel`**: `dithered`, `pixel_bricks`, `pixel_grass`, `pixel_stone`, `pixel_water`, `pixel_wood` · **`vector`**: `checker`, `retro_grid`, `synth_horizon`, `wire_hex` · **`arcade`**: `crt_phosphor`, `dot_matrix` |
| **Natural** (`natural`) | **`forest`**: `grass`, `foliage`, `bark`, `birch_bark`, `wood`, `dirt`, `forest_floor`, `moss`, `autumn_leaves` · **`snowy`**: `snow`, `packed_snow`, `tundra`, `ice`, `glacier`, `alpine_rock` · **`desert`**: `sand`, `dunes`, `red_sand`, `sandstone`, `cracked_clay`, `salt_flat` · **`scrubland`**: `scrub`, `savanna_grass`, `gravel`, `steppe_earth` · **`swamp`**: `mud`, `peat`, `duckweed`, `reed_bed`, `water` · **`jungle`**: `jungle_floor`, `bamboo`, `palm_bark`, `foliage` · **`coast`**: `wet_sand`, `pebble_beach`, `coral_reef`, `sea_foam`, `sand`, `water` · **`volcanic`**: `lava`, `basalt`, `obsidian`, `ash`, `magma_crust`, `stone` (+ `marble`, `scales`, `clouds`) · **`seabed`**: `sea_floor`, `reef_rock`, `coral_reef`, `kelp`, `caustic_water` · **`crystal_cave`**: `cave_floor`, `crystal`, `flowstone`, `glow_pool` · **`mushroom`**: `mycelium`, `mushroom_gills`, `spotted_caps`, `spore_slime` · **`canyon`**: `red_sand`, `strata`, `sandstone`, `cracked_clay`, `muddy_river` · **`geyser`**: `mineral_crust`, `travertine`, `salt_flat`, `hot_spring` · **`glowwood`**: `glow_moss`, `bark`, `light_roots`, `luminous_water` |
| **Built** (`built`) | **`masonry`**: `bricks`, `concrete`, `cobbles`, `limestone`, `terracotta`, `cinderblock` · **`roofing`**: `shingles`, `clay_tiles`, `thatch` · **`streets`**: `asphalt`, `road_stripes`, `sidewalk`, `pavers` · **`interiors`**: `planks`, `parquet`, `tiles`, `checker_tile`, `fabric`, `carpet`, `wallpaper`, `plaster`, `stained_glass` |
| **Industrial** (`industrial`) | **`metals`**: `metal`, `brushed_brass`, `galvanized`, `rust`, `corrugated`, `diamond_plate` · **`heavy`**: `panels`, `riveted_hull`, `hazard`, `caution_floor`, `pipes` · **`machinery`**: `vent_grate`, `mesh_fence`, `heat_sink`, `control_panel` · **`hazards`**: `oil_slick`, `toxic_sludge`, `slag` |
| **Cyberpunk** (`cyberpunk`) | **`neon_city`**: `neon_grid`, `windows`, `data_rain`, `billboard`, `wet_asphalt` · **`tech`**: `circuits`, `hologram`, `solar_panel`, `server_rack`, `motherboard` · **`armor`**: `carbon_fiber`, `hex_armor`, `energy_shield`, `chrome_hull` · **`space`**: `starfield`, `nebula`, `alien_hive`, `warp_core` |
| **Decals** (`decals`) | **`damage`**: `scorch_mark`, `crater`, `bullet_hole`, `crack_decal` · **`weather`**: `frost_edge`, `grime_streaks`, `water_puddle`, `moss_patch` · **`signage`**: `target_ring`, `hazard_badge` |

### Recipe Combinators (`Recipe -> Recipe`)

Pipe any recipe through combinators with `|>`: `shiny.bricks(4) |> shiny.mossy(0.4) |> shiny.wet(0.3)`.

| Signature | Notes |
|---|---|
| `mossy(Recipe r, float cover = 0.4, int seed = 0)` | adds raised, matte moss patches |
| `snowy(Recipe r, float cover = 0.45, int seed = 0)` | dusts the surface with sparkling snow |
| `wet(Recipe r, float cover = 0.4, int seed = 0)` | adds darkened, high-shine puddles (`dull < 0`) |
| `rusted(Recipe r, float wear = 0.45, int seed = 0)` | layers oxidized rust over any surface |
| `scorched(Recipe r, float amount = 0.5, int seed = 0)` | soot darkening + glowing ember cracks |
| `weathered(Recipe r, float age = 0.5, int seed = 0)` | grime, micro-cracks, and edge dulling |
| `tinted(Recipe r, int color, float amount = 0.35)` | multiplies a color tint onto the recipe |
| `posterize(Recipe r, int steps = 6, bool dither = true)` | quantizes all color layers for a crisp retro palette |

### Catalogs, Sub-Categories & `BiomeSet` Kits

| Signature | Notes |
|---|---|
| `string[] categories()` | `["oldschool", "natural", "built", "industrial", "cyberpunk", "decals"]` |
| `string[] subcategories(string main_cat)` | sub-category names for a main category (e.g. `"natural"` → 14 biomes) |
| `Named[] category(string name, int seed = 0)` | all recipes in any main category or sub-category (`Named` has `name`, `recipe`) |
| `texture.Recipe pick(string cat_or_sub, int seed = 0)` | deterministically picks a recipe from any category or sub-category |
| `Named[] moving(string name = "all", int seed = 0)` | those of a category, a sub-category or `"all"` that move |
| `Named[] all(int seed = 0)` | every unique recipe across all categories |
| `string[] biomes()` | `["forest", "snowy", "desert", "scrubland", "swamp", "jungle", "coast", "volcanic", "seabed", "crystal_cave", "mushroom", "canyon", "geyser", "glowwood"]` |
| `BiomeSet biome(string name, int seed = 0)` | matched 4-texture kit `{ name, ground, cliff, detail, liquid }` for any biome or theme (`oldschool`, `industrial`, `cyberpunk`, `urban`) |

### Layer Building Blocks

These return a `texture.Layer`, for recipes of your own:

| Signature | Notes |
|---|---|
| `clouded(int across, int[] colors, int octaves = 5)` | colours over noise |
| `speckled(int across, float amount)` | fine grain |
| `brushed(int down, float amount)` | long marks from left to right |
| `patches(int across, float cover, int seed = 0)` | a mask: the next layer shows only in patches |
| `cracked(int across, int color, float amount = 1)` | thin lines, cut into the surface |
| `grimy(int across, float amount)` | dirt and age |

## `std:timer`

```c
import "std:timer";
```

| Signature | Notes |
|---|---|
| `Timer every(float seconds)` | fires again and again |
| `Timer after(float seconds)` | fires once |

A timer doesn't call anything. Advance it yourself and act when `tick` says so: `if (spawn_clock.tick(dt)) add_enemy();`.

| Method of `timer.Timer` | Notes |
|---|---|
| `bool tick(float dt)` | moves it on by `dt` seconds. True when it fires |
| `void reset()` | starts over |
| `float progress()` | 0 at the start, 1 when it fires |
| `float remaining()` | seconds |

## `std:tween`

```c
import "std:tween";
```

What makes a game feel good. How to use it: [HOWTO — 2D games](../../HOWTO/2d-games.md#hits-that-are-felt). Example: `apps/platformer`. It needs no window. The result is the same at any frame rate.

| `Tween` | Notes |
|---|---|
| `Tween tween(float from, float to, float seconds, math.Ease curve = .QuadOut, float delay = 0)` | from one value to another. The curves are those of [`loki:math`](../data/math.md) |
| `Tween sway(float from, float to, float seconds, math.Ease curve = .SineInOut)` | there and back, again and again |
| `float update(float dt)`, `float value`, `bool done` | moves it on, and gives the value |
| `void go(float target, float time = 0)` | from where it is now to somewhere else. 0: as long as the last time |
| `void restart()` | with its delay |
| `float from`, `to`, `seconds`, `delay`, `math.Ease curve`, `bool loops`, `back` | may be changed. `back`: every other time the way back |

| `Spring`, from `spring(float at, float speed = 3, float bounce = 0.6)` | Notes |
|---|---|
| `float update(float dt)`, `float value`, `vel` | goes to `target`, past it, and settles |
| `float target` | may change at any time |
| `void kick(float far)` | a push that takes it about so far |
| `void set(float to)`, `bool still(float within = 0.001)` | there at once; whether it has settled |
| `float speed`, `bounce` | swings a second; 0 goes straight there, towards 1 it swings for long |

| `Clock`, from `clock()` | Notes |
|---|---|
| `float pass(float dt)` | how much of `dt` passes in the game: 0 while it stands still |
| `void stop(float seconds)` | stands still. The longest of several counts |
| `void slow(float times, float seconds)` | slow motion for so many real seconds, then back to full speed |
| `float alpha(float tick_alpha)`, `bool stopped()` | `alpha` is what to draw with, so that nothing trembles in a stop |
| `float now`, `void clear()` | seconds of the game; back to normal |

| `Flash`, from `flash(float seconds = 0.12)` | Notes |
|---|---|
| `void hit()`, `void update(float dt)`, `bool on()` | draw it in white while `on` |
| `float amount()`, `bool blinks(float times = 8)` | from 1 down to 0; on and off, so many times a second |

## `std:game/weather`

```c
import "std:vec3";
import "std:game/weather";
```

What time it is, where sun and moon are, and what the weather does. It needs no window. How to use it: [HOWTO — sky and weather](../../HOWTO/sky-and-weather.md). +x is east and -z north. Colours are `0xRRGGBB`.

| `Weather`, from `weather(Climate climate, int seed = 1)` | Notes |
|---|---|
| `bool update(float dt, Vec3 eye = vec3.zero())` | every frame. True when a new day begins |
| `void set(Kind k, bool at_once = false, float seconds = 5)` | turns to this weather and stays with it. `at_once`: as if it had been so for some time |
| `void free()` | lets it change by itself again |
| `Strike strike(Vec3 eye, float distance = 0)` | lightning, now. 0: somewhere |
| `void refresh()` | works `air` out again after you changed something |
| `Clock clock`, `Climate climate`, `Kind kind`, `bool changes` | |
| `Atmosphere air` | what one sees of it now |
| `float turning` | seconds that a change takes when it comes by itself (40) |
| `float temperature`, `wetness`, `puddles`, `snow_cover` | degrees Celsius, and 0 to 1 |
| `float flashes` | how bright lightning is, 0 to 1. 0: only bolts and thunder |
| `Strike[] strikes`, `thunder` | seen or still to be heard; those whose thunder came in this update |

`Kind` is `Clear`, `Cloudy`, `Overcast`, `Foggy`, `Rain`, `Storm`, `Snow`, `Sandstorm` or `Ash`.

| `Clock`, from `clock(float hour = 9, float day = 20, float day_minutes = 24, float latitude = 45, float year = 120)` | Notes |
|---|---|
| `float hour`, `day`, `year`, `latitude` | 0 to 24; days since spring began; days in a year; degrees |
| `float hour_seconds`, `bool paused` | how long an hour takes, and whether it stands still |
| `bool skip(float hours)` | on, or back. True when midnight has passed |
| `Season season()`, `float season_t()`, `float moon()`, `string text()` | `Spring`..`Winter`; 0 to 4; phase: 0 new, 0.5 full; `"06:30"` |
| `Vec3 sun_at(Clock c)`, `moon_at(c)` | directions to them |
| `float hour_at(Clock c, float height, bool evening = false)` | when the sun is so high (a sine: 0 at the horizon) |

| `Climate` | Notes |
|---|---|
| `temperate()`, `nordic()`, `desert()`, `tropical()`, `volcanic()`, `cyberpunk()`, `synthwave()`, `alien()` | to start from |
| `haze(string name, int color)` | air of one colour without a sky: under water, in a cave |
| `float warm`, `seasons`, `daily` | the middle of the year, and how much warmer it is in summer and in the afternoon |
| `float[] odds` | of each `Kind` |
| `Palette day`, `dusk`, `night` | `zenith`, `horizon` (and fog), `ground`, `sun`, `ambient`, `cloud`, `shade`, `sun_power`, `ambient_power` |
| `stars`, `nebula`, `nebula_color`, `sun_size`, `sun_glow`, `moon_size`, `moon`, `stripes`, `starry`, `closed` | |

| `Atmosphere`, a struct | Notes |
|---|---|
| `int zenith`, `horizon`, `ground`, `cloud`, `shade`, `sun`, `light`, `ambient`, `fog` | colours |
| `Vec3 light_dir`, `float light_power`, `ambient_power` | the light that casts shadows: of the sun or, at night, the moon |
| `float daylight`, `sun_height` | 0 by night to 1: lamps go on at about 0.3; a sine |
| `float clouds`, `fog_amount`, `rain`, `snow`, `dust`, `ash`, `wind`, `Vec3 wind_dir` | 0 to 1 |
| `float wetness`, `puddles`, `snow_cover`, `temperature`, `stars`, `moon_phase`, `flash` | |

`Atmosphere atmosphere(Clock c, Climate k, Mood m)` works one out for any moment, with `mood_of(Kind k)`. `mix(a, b, t)` and `shaded(color, t)` are for colours.

## `std:life/fauna`

```c
import "std:life/fauna";
```

Procedural 3D animal & wildlife generator built on `std:3d/rig` and `loki:sdf` (with smooth 4-bone LBS skinning and rigid accents) with zero SDL dependency. Generates seamless SDF `MeshData` parts (12 floats/vertex matching `g3d.mesh`), vertex-coloured with counter-shading, baked SDF AO, and procedural coat/scale/plumage patterns (`Solid`, `Dorsal`, `Striped`, `Spotted`, `Banded`, `Calico`, `Patched`, `Points`).

| API | Notes |
|---|---|
| `enum BodyPlan` | `Quadruped`, `Avian`, `Aquatic`, `Sprawling`, `Arthropod` |
| `enum Pattern`, `HornStyle`, `EarStyle`, `Behavior`, `Habitat` | traits, markings, biomes, and AI states |
| `Spec`, `Animal`, `Part`, `MeshData` | `Animal.sk` (`rig.Rig`), `Animal.parts`, `set_root`, `animate`, `total_triangles()` |
| `Animal build(Spec spec)` | SDF-sculpted body + smooth LBS skinning + CSG/rigid accents, deterministic `seed` and `lod` (`0`..`2`) |
| `SurfaceKind` & `surface_recipe(kind, seed)` | `Fur`, `Feathers`, `FishScales`, `ReptileSkin`, `Chitin`, `Wool` → matching `std:art/shiny` normal-map recipe |
| `Animal.deform_part(i)` & `Animal.free()` | returns deformed 12-float vertices for `g3d.update_mesh` and releases `sdf.Skin` handles |
| `texture.Recipe coat(Spec spec)` | the whole skin as one picture: surface, colours and markings. With `spec.coated = true` before `build`, the mesh keeps only belly and shade in its colours and wraps this picture once around (`Part.coated`); paint it with `textures.maps`. Without it the markings are colours of the corners, as coarse as the mesh |
| `HornStyle`, `float horn_size` | `Curved`, `Antler`, `Tusks`, `RhinoHorn`, `Triple`, `Crown`, `Cattle`, `Hooked` |
| 25 presets | `wolf`, `deer`, `bear`, `fox`, `horse`, `eagle`, `crow`, `robin`, `shark`, `trout`, `koi`, `lizard`, `crocodile`, `snake`, `beetle`, `ant`, `spider`, `cow`, `sheep`, `goat`, `chamois`, `ibex`, `boar`, `gull`, `duck` (+ `*_spec`, `preset_names()`, `from_name(name, seed, lod)`) |
| `habitat_species(Habitat, seed, lod)`, `spec_for_taxon(taxon, seed, lod)` | maps biomes and GBIF/iNaturalist family names (`Canidae`, `Cervidae`, `Accipitridae`, `Salmonidae`, etc.) |
| `string preset_for(string taxon)` | the preset that looks like a latin species, genus or family, `""` if none does. `spec_for_taxon` always gives one |
| `Agent agent(Animal, home, initial, seed)` | `update(dt, neighbors, threat, has_threat, ground)` — `Graze`, `Wander`, `Flock` (boids), `Swim`, `Perch`, `Flee` |

## `std:life/fauna_genes`

```c
import "std:life/fauna_genes";
```

192-bit 3-chromosome procedural genetics over `std:life/fauna` and `std:art/shiny` with zero SDL dependency. Every bit pattern decodes losslessly (`encode(decode(g)) == g`) to a valid animated 3D creature, material recipe, and AI temperament.

| API | Notes |
|---|---|
| `struct Genome { u64 body; u64 coat; u64 behavior; }` | 3 independent 64-bit chromosomes; swap freely (`g with { coat = other.coat }`) |
| `decode_body` / `encode_body`, `decode_coat` / `encode_coat`, `decode_behavior` / `encode_behavior`, `decode` / `encode` | lossless bit-exact gene access (`BodyGenes`, `CoatGenes`, `BehaviorGenes`, `Decoded`) |
| `to_hex` / `from_hex`, `to_codons` / `from_codons` | 48-hex-digit and 96-base ACGT serialization (with `u64_*` single-chromosome helpers) |
| `to_spec(g, lod, name)`, `from_spec(spec)`, `preset(name)`, `preset_names()`, `build(g, lod)` | bridges all 17 `std:life/fauna` species and arbitrary genomes into `fauna.Animal` |
| `surface_recipe(g, seed)`, `bump_strength(g)`, `texture_key(g)` | builds `std:art/shiny` normal-map recipes with scaling, gloss, and combinable effects (`wet`, `mossy`, `snowy`, `weathered`, `scorched`); `texture_key` caches identical maps |
| `spawn_agent(g, animal, home, seed)` | applies `behavior` genes (`speed_scale`, `turn_rate`, `boldness`, `aggression`, `cohesion`, `separation`, `roam_radius`, `fear_radius`, `rest_bias`, `glide_bias`, `preferred_gait`) onto `fauna.Agent` |
| `diet`, `circadian`, `preferred_habitat`, `vocal_pitch`, `thermal_pref`, `describe`, `describe_behavior` | ecological metadata and readable summaries |
| `random`, `random_for_habitat`, `crossover`, `crossover_point`, `mutate`, `mutate_bits`, `breed` | deterministic `math.Rng` variation with `lock_plan` and `exotic_surfaces` toggles |
| `bit_distance`, `similarity`, `compatible`, `evolve_generation(pop, score, rng, ...)` | Hamming distance (`0..192`), weighted phenotypic similarity (`0..1`), and elitist tournament evolution |

## `std:life/foliage`

```c
import "std:life/foliage";
```

Procedural 3D L-system trees, conifers, palms, willows, bushes, ferns, coral, mushrooms, cyberpunk wire-trees, vines, and lightning bolts with zero external assets. Pure Loki (no SDL dependency), so it runs in the VM, JIT, bundles, `loki-tp`, and background `spawn()` worker threads. How to use it: [HOWTO — foliage](../../HOWTO/foliage.md). Example: [`examples/3d/foliage/foliage.loki`](../../../examples/3d/foliage/foliage.loki).

Each generated `Plant` emits `MeshData` (`vertices` as 12 floats/vertex `x y z nx ny nz u v r g b a` and `indices`, ready for `g3d.mesh(p.wood.vertices, p.wood.indices)`), plus `segments`, `tips`, `colliders`, and bounding box metadata.

### Built-in Species & Generation

| Signature | Notes |
|---|---|
| `Plant oak(int seed = 1, int lod = 0)` | broad deciduous oak (`Clump` canopy) |
| `Plant birch(...)`, `pine(...)`, `palm(...)`, `willow(...)` | tall white-bark birch, whorled conifer, curved frond palm, drooping weeping willow |
| `Plant bush(...)`, `fern(...)`, `dead_tree(...)`, `coral(...)` | dense shrub, ground frond rosette, gnarled snag, branching reef coral |
| `Plant mushroom(...)`, `cyber_tree(...)`, `vine(...)`, `lightning(...)` | domed mushroom cluster (`Caps`), angular neon conduit tree (`Nodes`), leafy vine (`Cards`), jagged electric bolt |
| `string[] species_names()` | all 13 built-in species names |
| `Spec spec(string name)` | customizable `Spec` for any named species (`oak_spec()`, `pine_spec()`, etc. also available directly); the oak if there is none. `Spec! try_spec(string name)` fails with `.NotFound` instead |
| `Plant species(string name, int seed = 1, int lod = 0)` | generate any built-in species by name |
| `string expand(Spec spec, int seed = 1, int lod = 0)` | stochastic L-system string expansion (`max_symbols` capped) |
| `Plant generate(Spec spec, int seed = 1, int lod = 0)` | full 3D turtle + foliage geometry builder (`lod = 0` high, `1` medium, `2` low) |
| `Plant[] forest_variants(Spec spec, int count, int base_seed = 1, int lod = 0)` | generates `count` seeded variants for instanced forests |
| `Iter<Plant> forest_stream(Spec spec, int count, int base_seed = 1, int lod = 0)` | the same, one after the other: a loading screen can move on between two |
| `string to_obj(Plant p, string name = "")` | exports `wood` and `leaves` groups as Wavefront `.obj` text |

### `LeafStyle` & Procedural Texture Recipes

`enum LeafStyle`: `None`, `Clump` (low-poly puff clusters), `Cards` (double-sided crossed quads), `Fronds` (arching V-folded ribbons), `Nodes` (geometric crystal/energy tips), `Caps` (domed mushroom caps with underside gills).

| Signature | Notes |
|---|---|
| `texture.Recipe bark_recipe(int dark = 0x3A2516, int light = 0x6E4E34, int seed = 0)` | seamless vertical bark recipe for `wood` meshes |
| `texture.Recipe leaf_card_recipe(int dark = 0x225420, int light = 0x68AC38, int seed = 0)` | alpha-cutout organic leaf cluster for `LeafStyle.Cards` (`alpha == 0` outside edges for `g3d` cutout) |
| `texture.Recipe frond_recipe(int dark = 0x266624, int light = 0x6AB03A, int seed = 0)` | alpha-cutout serrated frond blade for `LeafStyle.Fronds` |

### Turtle Alphabet (for custom `Spec` rules)

`F` forward + wood tube segment (with tapering, tropism, gravity, and seamless cylindrical UVs) · `f` forward without wood · `+`/`-` yaw · `&`/`^` pitch · `\`/`/` roll · `|` turn 180° · `~` organic 3D wiggle · `[`/`]` push/pop branch stack · `!` shrink radius · `"` shrink step length · `L` emit foliage · `W` emit radial whorl.
