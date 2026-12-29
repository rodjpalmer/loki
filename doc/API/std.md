# API — Standard Library (`std`)

Small modules written in Loki, in the [`std`](../../std) folder. Call their functions with the module's name in front: `strings.trim(s)`. Example: [`examples/pathfinding`](../../examples/pathfinding/pathfinding.loki) uses `queue`, `set`, `signal` and `strings`.

| | |
|---|---|
| [`std:strings`](#stdstrings) | cutting, joining and padding text |
| [`std:slices`](#stdslices) | finding, reversing, shuffling |
| [`std:path`](#stdpath) | the text of file paths |
| [`std:set`](#stdset) | `Set<T>` |
| [`std:queue`](#stdqueue) | `Queue<T>`, `PriorityQueue<T>` |
| [`std:signal`](#stdsignal) | `Signal<T>`, for events |
| [`std:vec2`](#stdvec2) | 2D vectors |
| [`std:vec3`](#stdvec3) | 3D vectors |
| [`std:spline`](#stdspline) | smooth curves through points: tracks, camera moves |
| [`std:shiny`](#stdshiny) | recipes for generated textures: stone, bricks, rust, neon |
| [`std:timer`](#stdtimer) | countdowns for games |

## `std:strings`

```c
import "std:strings";
```

| Signature | Notes |
|---|---|
| `string repeat(string s, int n)` | |
| `string pad_left(string s, int width, string fill)` | padding on the left, up to `width` characters |
| `string pad_right(string s, int width, string fill)` | |
| `string center(string s, int width, string fill)` | |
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
| `int find<T>(T[] xs, fn(T) -> bool f)` | index of the first that `f` is true for, or -1 |
| `bool any(xs, f)`, `bool all(xs, f)` | |
| `int min_by<T>(T[] xs, fn(T) -> float score)`, `max_by(xs, score)` | index of the lowest or highest, or -1 |
| `bool equal(a, b)` | the same values in the same order |
| `T[] copy(xs)`, `concat(a, b)`, `reversed(xs)` | |
| `T[] inserted(xs, int i, T x)` | with `x` at index `i` |
| `T[][] chunks(xs, int n)` | parts of `n`; the last may be shorter |
| `T[] shuffled(xs)` | the same order again after the same `rand_seed()` |

## `std:path`

```c
import "std:path";
```

Works on the text only and never looks at the disk; that is what [`loki:fs`](fs.md) is for. Both `/` and `\` are separators, and results have `/`, which every system understands.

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
| `bool is_inside(string base_dir, string p)` | by the names only: a link can still lead out. To keep a script in a folder, use a [bastion](bastion.md) |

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
| `T[] items()` | in the order they were added |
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

`pop` and `peek` of an empty queue are a runtime error.

## `std:signal`

```c
import "std:signal";
class Player { int hp; signal.Signal<int> hurt; }

void main() {
    Player p = Player{ .hp = 10, .hurt = signal.Signal<int>{} };
    int id = p.hurt.connect(fn(int amount) { print("ouch", amount); });
    p.hurt.emit(3);
    p.hurt.disconnect(id);
}
```

| Method of `signal.Signal<T>` | Notes |
|---|---|
| `int connect(fn(T) f)` | a function, a lambda or a bound method (`hud.on_hurt`). Gives the number for `disconnect` |
| `int once(fn(T) f)` | only for the next `emit` |
| `bool disconnect(int id)`, `void clear()`, `int len()` | |
| `void emit(T value)` | calls them in the order they were connected |

A listener may connect and disconnect while it is called: one that is taken out isn't called any more, a new one hears from the next `emit`. For more than one value, make a struct of them. Between threads, use message queues.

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

Right-handed with y up, as in [`sdl:g3d`](sdl_g3d.md). Angles are in radians.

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

How to use it: [HOWTO — tracks and curves](../HOWTO/tracks-and-curves.md).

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

## `std:shiny`

```c
import "std:shiny";
```

Recipes for [`loki:texture`](texture.md). How to use them: [HOWTO — generated textures](../HOWTO/generated-textures.md). Each returns a `texture.Recipe` that works as a picture, a tile or chunks of an endless plane. Colours are `0xRRGGBB`. `examples/shiny` shows them all. In [maps](sdl3.md#generated-textures) for 3D, `lava`, `circuits`, `neon_grid`, `windows` and `hologram` shine by themselves.

| Signature | Notes |
|---|---|
| `checker(int across = 8, int light, int dark)`, `xor()`, `plasma()` | old tricks |
| `dithered(int top, int bottom, int steps = 6)` | from one colour to another in few steps. Repeats only sideways |
| `stone(int seed = 0)`, `cobbles`, `wood`, `grass`, `dirt`, `sand`, `snow`, `lava`, `water` | all with the same parameter |
| `marble(int seed = 0, int vein)` | |
| `planks(int seed = 0, int boards = 6)` | |
| `clouds(int seed = 0, float cover = 0.5)` | see-through between the clouds |
| `bricks(int seed = 0, int across = 4)`, `concrete(int seed = 0)`, `tiles(int seed = 0, int across = 6, int color)` | |
| `metal(int seed = 0, int color)`, `panels(int seed = 0, int across = 2, int color)` | brushed metal; plates of it with rivets |
| `rust(int seed = 0, float wear = 0.5, int paint)` | `wear`: how much paint has gone, 0 to 1 |
| `hazard(int seed = 0, int stripes = 4)` | worn warning stripes |
| `circuits(int seed = 0, int light)`, `neon_grid(int line, int ground, int across = 8)`, `windows(int seed = 0, int across = 8, int down = 16)` | |
| `hologram(int seed = 0, int light)` | see-through lines |
| `Named[] all(int seed = 0)` | every recipe, each with `string name` and `texture.Recipe recipe` |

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
