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
| `float distance(Vec2 a, Vec2 b)` | |
| `Vec2 lerp(Vec2 a, Vec2 b, float t)` | from `a` to `b` as `t` goes from 0 to 1 |

`vec2.Vec2` has the fields `x` and `y`, and these methods. They return new vectors: `p = p.add(v)`.

| Method | Notes |
|---|---|
| `Vec2 add(Vec2 o)`, `Vec2 sub(Vec2 o)` | |
| `Vec2 scale(float k)` | |
| `float dot(Vec2 o)` | |
| `float length()` | |
| `float angle()` | radians |
| `Vec2 normalized()` | length 1 |
| `string str()` | `"(1.0, 2.0)"` |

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
