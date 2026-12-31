# API — Standard Library Core (`std:*`)

What every kind of program uses, written in Loki, in the [`std`](../../../std) folder. Call the functions with the module's name in front: `strings.trim(s)`; with a folder, it is the last part: `import "std:art/font";`, then `font.face(24)`.

See also: [Life (`std:life/*`)](life.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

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
| [`std:spline`](#stdspline) | smooth curves through points: tracks, camera moves |
| [`std:timer`](#stdtimer) | countdowns for games |
| [`std:tween`](#stdtween) | values that glide or bounce, a stop at a hit, slow motion, flashes |
| [`std:lasm`](../runtime/lasm.md) | makes bytecode of the VM as text (`.lasm`) |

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
