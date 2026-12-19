# API — Standard Library (`std`)

Three small modules written in Loki, in the [`std`](../../std) folder. Call their functions with the module's name in front: `strings.trim(s)`.

## `std:strings`

```c
import "std:strings";
```

| Signature | Notes |
|---|---|
| `string repeat(string s, int n)` | |
| `string pad_left(string s, int width, string fill)` | padding on the left, up to `width` characters |
| `string pad_right(string s, int width, string fill)` | |
| `string pad_int(int n, int width)` | leading zeros: `pad_int(7, 3)` is `"007"` |
| `bool starts_with(string s, string prefix)` | |
| `bool ends_with(string s, string suffix)` | |
| `bool contains(string s, string sub)` | |
| `int find_from(string s, string sub, int from)` | byte index at or after `from`, or -1 |
| `string trim(string s)` | without spaces, tabs and newlines at both ends |
| `string[] split(string s, string sep)` | |
| `string join(string[] parts, string sep)` | |
| `string replace(string s, string from, string to)` | every `from` |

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
