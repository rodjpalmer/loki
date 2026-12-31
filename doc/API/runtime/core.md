# API — Core Language

Loki is a statically typed scripting language with C syntax. This page covers the built-in types, the syntax, and the functions every script has without an import. The README's Language section has more detail.

## Built-in Types

| Type | Description | Starts as |
|---|---|---|
| `int` / `i64`, `i8`, `i16`, `i32` | signed integers (64, 8, 16, 32-bit; `int` is an alias for `i64`) | `0` |
| `u8`, `u16`, `u32`, `u64` | unsigned integers (8, 16, 32, 64-bit) | `0` |
| `float` / `f64`, `f32` | IEEE-754 floating point (64-bit / 32-bit; `float` is an alias for `f64`) | `0.0` |
| `bool` | `true` or `false` | `false` |
| `string` | immutable UTF-8 text | `""` |
| `binary` | immutable bytes | empty |
| `rune` | a Unicode code point, `'é'` | `0` |
| `T[]` | a slice: a view of an array (contiguous raw bytes for POD structs & narrow/unsigned scalars) | empty |
| `T[N]` | fixed-size value array (`f32[4]`, `u8[16]`, `f32[4][4]`; embeds inline inside POD `struct`s, ≤ 8B inline in `Value`, never `null`, structural `==`; `a[:]` and `a[1:3]` give a slice with a **copy**) | `N` zeroed elements |
| `map[K]V` | a hash map that keeps insertion order | empty |
| a `class` | a heap-allocated reference (nullable, identity `==`) | `null` |
| a `struct` | a value type (copy-on-write, structural `==`, never `null`) | zeroed fields |
| an `interface` | a reference to anything with the right members | `null` |
| `Iter<T>`, `TryIter<T>` | many `T`s, one at a time: see [generators](#generators-yield) | `null` |
| `MessageQueue` | one end of a channel to a spawned function | `null` |
| `Any` | any value | `null` |
| `Type` | a type as a value | `null` |
| `T!` | a function return type: either a `T` or an `Error` | |
| `void` | no value; for functions only | |

## Errors (`T!`)

Functions that can fail return `T!` (or `void!`). Callers must handle the error with `try` (pass it on) or `catch` (provide a fallback or block):

```c
enum ErrorKind { Failed, NotFound, Exists, Denied, Invalid, Closed, Timeout, Unreachable, End }
class Error {
    ErrorKind kind;
    string message;
    Error instigator;             // the error that led to this one, or null
    Error root();                 // the first of that chain
    bool has(ErrorKind kind);     // is any error of the chain of that kind?
    string story();               // all the messages, a line each
}

int! read_port(string text) {
    int p = try parse_int(text);
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;
}

int port = read_port(raw) catch 8080;
```

| Make one with | |
|---|---|
| `error(message)` | kind `Failed` |
| `error(kind, message)` | |
| `error(message, instigator)` | the instigator's kind, or `Failed` if it is `null` |
| `error(kind, message, instigator)` | |

Runtime errors (`assert`, null dereference, bounds check) include a full call-stack traceback (`called from file:line in func()`).

How to use it: [HOWTO — error handling](../../HOWTO/error-handling.md).

### Literals

- **Raw / multiline strings:** backtick strings `` `line 1\nline 2` `` preserve characters verbatim (no escape processing; CRLF normalized to LF).
- **Binary & hex integers:** `0b1010_0101`, `0xFF_80`, `1_000_000`.

### Conversions

Only `int` (`i64`) becomes `float` (`f64`) implicitly; untyped numeric literals (`255`, `-128`, `1.5`, `0xFFFF`) automatically adapt and range-check to any sized integer or float type. Explicit conversions work across all numeric types (`i8(x)`..`u64(x)`, `f32(x)`, `f64(x)`, `int(x)`, `float(x)`, `bool(x)`, `string(x)`, `binary(x)`) and slice casts (`Vertex[](any_val)`).

## Declarations

The type comes first. `auto` takes it from the value. Prefix with `const` to make a global or local read-only (reassignment is a compile error, and `const` globals re-evaluate on hot reload instead of keeping stale values). Functions have no keyword in front and may have trailing default parameter values.

```c
int lives = 3;
const int MAX_LIVES = 5;
auto title = "Loki";
int[] scores = [10, 20, 30];
map[string]int stock = {"sword": 1, "potion": 3};

int add(int a, int b = 1) { return a + b; }

void greet(string who = "world") { print("hello", who); }
```

## Classes, Structs, `with`, and Field Tags

Loki separates **reference types (`class`)** from **value types (`struct`)**:

```c
// Value type: copy-on-write, never null, structural ==, map-key eligible.
struct Vec2 {
    float x, y;
    float length() { return sqrt(x * x + y * y); }          // fields are in scope
    Vec2 scaled(float s) { return this with { x = x * s, y = y * s }; }
}

// Reference type: shared by assignment, nullable, identity ==, mutable methods.
class Player {
    @rename("hp")
    @range(0, 100)
    int health;

    @skip
    string cached_label;

    Vec2 pos;
    void move(float dx, float dy = 0.0) { pos.x += dx; pos.y += dy; }
}

void main() {
    Vec2 a = Vec2{3, 4};                // positional
    Vec2 b = {.y = 1, .x = 2};          // named (leading dot optional: { x = 2, y = 1 })
    Vec2 c = a;                         // independent value (copy-on-write)
    c.x = 10;                           // does not change a
    Vec2 d = a with { y = 9 };          // copy-with sugar -> Vec2{3, 9}
    Vec2 e = Vec2{ ..a, .x = 7 };       // spread literal  -> Vec2{7, 4}
    print(a == Vec2{3, 4}, a == c);     // true false (structural equality)

    Player p1 = Player{.health = 100};
    Player p2 = p1;                     // same object as p1
    Player p3 = clone(p1);              // shallow copy
    Player p4 = p1 with { health = 50 };// shallow copy with field overrides
    print(p1 == p2, p1 == p3);          // true false (reference identity)
}
```

- **`class`**: heap reference, default `null`, `==` compares identity, methods can mutate `this` fields directly, recursive fields allowed (`class Node { Node next; }`).
- **`struct`**: value type (never `null`, zero-initialized default, structural `==`/`!=`, usable as `map[K]V` keys when comparable, no recursive self-containment, read-only `this` inside methods — return a modified copy with `this with { field = val }`). Direct field writes on mutable variables/fields/slices/maps (`v.x = 10`, `pts[i].x += 1`, `player.pos.x = 5`) work seamlessly.
  - **Automatic packed memory layouts & fixed-size arrays (`T[N]`):** pure-scalar/POD `struct`s and fixed arrays (`T[N]`) with packed size ≤ 8 bytes (e.g. `Color8 { u8 r, g, b, a; }` = 4B, `Color16 { u16 r, g, b, a; }` = 8B, `u16[4]` = 8B, `f32[2]` = 8B) are stored **100% inline** inside a VM `Value` with **zero heap allocation and zero refcounting**. Larger POD `struct`s and fixed arrays (e.g. `f32[4]` = 16B, `u8[16]` = 16B, `f32[4][4]` = 64B, `struct Transform { f32[3] pos; f32[4] rot; f32[3] scale; }` = 40B) use flat CoW byte buffers and embed inline inside outer POD `struct`s; slices of POD `struct`s, POD fixed arrays (`f32[4][]`), or narrow/unsigned scalars (`Vertex[]`, `Color16[]`, `f32[]`, `u16[]`) are backed by contiguous raw byte arrays. Slicing a fixed array (`q[:]` or `q[1:3]`) produces a `T[]` slice.
  - **Raw byte interop (`sizeof`, `binary`, `from_bytes`):** `sizeof(T)` returns the packed byte size at compile time (`sizeof(Color16) == 8`, `sizeof(Vertex) == 24`); `binary(v)` converts any POD `struct` or packed slice (or sub-slice) directly into little-endian bytes for `sdl:gpu`, `loki:net`, or `loki:fs`; `from_bytes(type_of(T), bin)` / `type_of(T[]).from_bytes(bin)` unpacks bytes back with size validation (returning `Any!`).
- **`with` & `..base` spread**: `expr with { field = val, ... }` (accepts `field = val` or `.field = val`) and `Type{ ..base, field = val }` work on both `struct` and `class`.
- **Field tags**: `@tag` or `@tag(arg)` metadata annotations before any `class` or `struct` field are exposed via reflection (`TypeField.tags`, `has_tag`, `tag`) and honored by `loki:json` and `loki:pack` (`@skip`, `@rename("wire_name")`).
- **Lightweight generics (`<T>`, `<A, B>`):** compile-time monomorphized generic `class`es (`Pool<T>`, `Set<T>`, `RingBuffer<T>`, `Signal<T>`), value `struct`s (`Pair<A, B>`, `Box<T>` — automatically inheriting ≤ 8B inline POD packing, flat POD layouts, and packed slices), `interface`s (`Getter<T>`), top-level functions (`T first<T>(T[] xs)`, `U[] map_slice<T, U>(T[] xs, U(T) f)`), and generic methods (`Box<U> map_to<U>(U(T) f)`). Generic functions and methods support both explicit type arguments (`first<int>(xs)`) and automatic type inference from call arguments (`first(xs)`, `make_pair("hp", 100)`). Nested generics (`Pool<Pair<int, string>>`, `Box<Box<Box<int>>>`) work without extra spaces.

## Null Safety (`?.`, `??`)

- **`a ?? b`** (null coalescing; `a` must be a type that can be `null`): evaluates `a`; if non-null, returns `a` without evaluating `b`; if `null`, evaluates and returns `b`.
- **`x?.field` / `x?.method(args)`** (null-conditional access): if `x` is `null`, short-circuits without evaluating arguments and yields `null` (for reference types) or the field/return type's zero value (for value types; no-op for `void` methods).

```c
Node next = node?.next ?? Node{.label = "none"};   // ?? needs a type that can be null
string label = node?.next?.label;                 // "" if node or next is null
node?.bump(1);
```

## Interfaces

```c
interface Shape { float area(); }

struct Circle { float r; float area() { return PI * r * r; } }

void show(Shape s) {
    print(s.area());
    if (s is Circle c) print("radius", c.r);            // smart `is` binding
}
```

The parameters of its methods can have default values, `void draw(string s, int color = 0);`, which a call through the interface uses.

Any `class` or `struct` with the required members fits. Nothing is declared on the type.

## Defer

`defer stmt;` or `defer { ... }` schedules cleanup to run in **LIFO** order when the enclosing scope exits — whether via normal block end, `return` (after evaluating any return expression), `try` error propagation, `break`, or `continue`. `return`, `break`, and `continue` are not allowed inside a `defer`.

```c
void! save_data(fs.File f, string text) {
    defer f.close();
    try io.StringIO{f}.write_line(text);
}
```

## Slices and Maps

| | |
|---|---|
| `a.len`, `a[0]`, `a[1:3]` | length, element, a view of part (no copy) |
| `a.push(x)`, `a.pop()`, `a.remove(i)`, `a.clear()` | |
| `make(int[], 10)` | ten zeroed elements |
| `m[k]`, `m[k] = v` | a missing key reads as the zero value |
| `m.has(k)`, `m.get(k, default)`, `m.remove(k)`, `m.clear()` | |
| `m.len`, `m.keys()`, `m.values()` | |

Pushing to (or popping/removing/clearing) a slice parameter doesn't change the caller's slice (the compiler emits a warning if the mutated parameter isn't returned or stored). Return it instead: `list = add_item(list, x);`, or store the slice on a `class`.

For strings, `s.len` and `s[i]` count bytes. Use the text functions below for characters.

## Functions as Values

```c
signature int Change(int x);                    // a function type with a name; also Compare<T>(T a, T b)

Change adder(int n) {
    return x => x + n;                          // a lambda; captures are copies
}

void main() {
    Change add5 = adder(5);
    print(add5(10));
    int(int, int) smaller = (a, b) => a < b ? a : b;
}
```

| | |
|---|---|
| `signature Ret Name(Params);` | names a function type; types of the same shape are the same |
| `Ret(Types)` | a function type without a name; an array of them needs a `signature` |
| `(a, b) => body`, `x => body`, `() => body` | a lambda, with the types from the argument, field, variable or `return` it is for |
| `Ret(Params) => body` | a lambda where nothing else says the types: `auto less = bool(int a, int b) => a < b;` |
| `Ret f(Type this, ...)` | a function with a receiver: a class, struct or interface. Bare names find its members |
| `Interface.method` | the type of that method. As a field, `this` is the class with the field, and the field counts as the method |
| `alias Name = Type;` | a second name for any type |

The body of a lambda is an expression, an assignment (where nothing is returned) or a `{ block }`. Functions and bound methods (`player.update`) are values too.

```c
interface Entity { void update(float dt); }
class Walker { float x, speed; Entity.update update; }

void wander(Walker this, float dt) { x += speed * dt; }
void freeze(Entity this, float dt) { }          // fits any class that is an Entity

Walker w = {.speed = 10, .update = wander};
w.update(0.1);                                  // passes w as `this`
w.update = (this, dt) => x += speed * dt * 3;
```

A field whose function has no `this` gets only its own arguments.

## Enums and Switch

```c
enum Mood { Calm, Angry = 5 "in a rage", Fleeing }

void act(Mood m, string line) {
    switch (m) {
        case .Calm, .Fleeing: print("no fight");
        default: print("fight:", m);
    }
    switch (line) {
        case like "give * to *" (item, who): print(who, "gets", item);
        case ilike "quit*": print("bye");
    }
}
```

Every member of an enum has a name, a value and a description:

| | |
|---|---|
| `Name = value "description"` | both parts may be left out: the value is then one more than that of the member before, and the description is the words of the name: `NeonCity` is "Neon City", `CRTScreen` "CRT Screen", `leaf_litter` "leaf litter" |
| `string m.name` | `"Angry"`: what `string(m)`, `print` and files say. A value that no member has gives `"Mood(7)"` |
| `int m.value` | `5`, as `int(m)` |
| `string m.description` | `"in a rage"`: what to show to people |
| `Mood! Mood.from_name(string)`, `Mood! Mood.from_value(int)` | checked, `.NotFound` if no member has it. `Mood(5)` isn't checked |
| `Mood.values`, `Mood.names`, `Mood.descriptions` | `Mood[]`, `string[]`, `string[]`: new lists in the order of the enum, for loops and menus |

In an `Any` an enum or a rune keeps its type: it prints as its name or character, `case Mood m:` matches it and `case int n:` doesn't, and `int(x)` gives the number.

There is no fallthrough. Cases can also be ranges (`case 90..100:`) and have guards (`case like "*?" if !muted:`). `like` matches case exactly, `ilike` ignores it.

Use `switch! (enum_val) { ... }` to require **exhaustive** handling of every enum member at compile time (when there is no `default:`).

On an `interface` or `Any` value, `switch` supports **type cases** with optional variable binding and guards:

```c
switch (enemy) {
    case Orc o: print("orc rage", o.rage);
    case Slime s if s.size > 3: print("big slime");
    case Ghost: print("ghost");
    default: print("unknown");
}
```

## Loops

```c
void loops(int[] list, map[string]int stock, string text) {
    for (int i = 0; i < 3; i++) print(i);
    for (int i : 0..5) print(i);                    // half-open range [0, 5)
    for (int x : list) print(x);                    // elements
    for (int i, int x : list) print(i, x);          // index and element
    for (string k, int v : stock) print(k, v);      // keys and values
    for (string ch : text) print(ch);               // characters
    for (rune r : text) print(r);                   // code points
    while (list.len > 0) list.pop();
}
```

An `Iter<T>` can be looped over like a slice: `for (T x : it)`, `for (int i, T x : it)`.

## Generators (`yield`)

A function with `yield` returns an `Iter<T>`. Each `yield x;` hands over a value and stops there; the function goes on when the next one is asked for.

```c
Iter<int> squares() {
    int n = 1;
    while (true) { yield n * n; n++; }
}

void main() {
    for (int s : squares()) {
        if (s > 50) break;
        print(s);
    }
}
```

`Iter<T>` and `TryIter<T>` are interfaces, so a class of your own with the same members will do too:

| Member | Notes |
|---|---|
| `bool next()` | goes to the next value; `false` at the end, and from then on. In a `TryIter<T>` it is `bool!` |
| `T value` | the value, after a `next()` that gave `true` |
| `void close()` | ends it, and runs the `defer`s that are waiting |

- Calling the function runs nothing. It starts with the first `next()`.
- `yield;` without a value is `yield null;`, for a `T` that can be `null`. `return;` ends it. Functions, methods, generic ones and lambdas can all have `yield`.
- A loop goes on from where the iterator is, and closes it however the loop ends. If you call `next()` yourself and stop early, call `close()`: an iterator that is only dropped frees its memory, but its `defer`s don't run.
- **`TryIter<T>`** is for those that can fail. In one, `try` and `return error(...)` end it with an error. Loop over it with `for (T x : try gen())`, which passes on an error of any step, and so needs a function that returns `T!`. A plain `Iter<T>` can't use `try`.
- A [comprehension or query](#pipes-comprehensions-and-queries) reads an iterator to its end before it starts.
- `yield` can't be in a `defer`, or in a `catch` block in the middle of an expression. `T x = f() catch (e) { yield y; ... };` is fine.
- After a hot reload, one in a global goes on if its function hasn't changed. Otherwise the global is made anew.

[`std:iter`](../std/core.md#stditer) has steps to put in between, and the [HOWTO](../../HOWTO/generators.md) has trees, files and work spread over frames. [`std:coro`](../std/core.md#stdcoro) makes scripts of generators that wait: cutscenes, talks, guards on patrol.

## Types as Values

`type_of(x)` takes a value or a type expression (`Player`, `Vertex[]`, `f32[4]`, `u16[]`) and gives a `Type`, with `name`, `kind` (`TypeKind` includes `.Class`, `.Struct`, and `.Array`), `size` (packed byte size for POD types), `len` (element count `N` for `T[N]`), `fields`, `field(name)`, `methods`, `elem`, `key`, `members`, `values`, `descriptions`, `accepts(v)`, `create()`, `from_items(items)`, `from_entries(keys, values)` and `from_bytes(binary)`.

| Signature | Notes |
|---|---|
| `int sizeof(T)` | compile-time packed byte size of any scalar or POD `struct` |
| `Any! from_bytes(Type t, binary data)` | unpacks little-endian bytes into a POD type or packed slice (`T[]`), returning `.Invalid` on size mismatch |
| `Type find_type(string name)` | null if there is none |
| `Any[] items_of(Any v)` | a slice's elements, or a map's values |
| `Any[] keys_of(Any map_value)` | in the same order |

A `TypeField` has `name`, `type`, `tags` (`map[string]string`), `has_tag(key)`, `tag(key, fallback = "")`, `get(obj)`, `set(obj, value)`, and `replaced(obj, value)`: a copy with this field changed, for structs too.

## Built-in Tests

Top-level `test "description" { ... }` blocks compile as `void!` test functions (so both `assert(...)` and `try` work inside them) and are run with `loki -test script.loki`:

```c
test "math basics" {
    assert(add(2, 3) == 5);
    int n = try parse_int("42");
    assert(n == 42);
}
```

## Spawned Functions

`spawn(f, state)` runs `void f(MessageQueue q, Any state)` in its own thread and returns the other end of the queue. The function gets copies: nothing is shared except the queue.

| `MessageQueue` method | Notes |
|---|---|
| `bool send(Any v)` | never waits. False if the other side is gone |
| `Any recv()` | waits. null when the other side is gone and nothing is left |
| `Any try_recv()` | the next message, or null straight away |
| `int pending()` | messages waiting |
| `void close()` | this end won't send any more |
| `bool closed()` | the other side is gone and nothing is left |

## Pipes, Comprehensions, and Queries

- **Function pipe (`|>`):** `raw |> trim |> lower |> replace("-", "_")` desugars left-to-right (`x |> f(a)` → `f(x, a)`).
- **List comprehension:** `[e.name for e in enemies if e.hp > 0]` and `[x * 2 for x in nums]`. A bare name that is a field of the item and also a variable, a field of `this` or a function outside is an error: `[l with { steps = steps } for l in layers]` doesn't say which `steps` it means. Give the variable another name, or write `l.steps` or `this.steps`.
- **Query pipelines (`from ... |> ...`):** `where`, `[left] join ... on`, `derive`, `group ... aggregate`, `distinct [by]`, `order`, `skip`, `take`, `select`, `union [all]` / `intersect` / `except`, and `to_batch` — works over slices (`T[]`), `Iter<T>`, `data.Table<T>`, `data.ColumnTable<T>`, and `data.Batch<T>`. See [`loki:data`](../data/data.md).

## Global Functions

`print(...)` writes its arguments with spaces between them. `format(tmpl, ...)` formats a string supporting both `{}` / `{:.2f}` / `{:X}` and `%s`/`%d`/`%f`/`%x`/`%v` (including enum names and runes); see [below](#format). `assert(cond)` / `assert(cond, msg)` checks invariants and raises a runtime error with a full stack trace on failure. `sort(slice)` sorts primitive slices in place; `sort(slice, cmp)` performs a stable in-place sort using `bool(T, T)`. `clone(x)` copies a struct or map. `collect()` frees reference cycles now and returns how many objects that was.

### format

After the `:` comes `[side][+][0][width][.digits][kind]`, each of them optional:

| Part | Meaning |
|---|---|
| side | `<` left, `>` right, `^` in the middle. Without it numbers go to the right, everything else to the left |
| `+` | a sign also for numbers above 0 |
| `0` | zeros in front of a number instead of spaces |
| width | at least so many characters. What is longer isn't cut |
| `.digits` | after the point |
| kind | `d` a whole number, `f` with digits after the point, `x` and `X` hexadecimal, `%` times 100 and a percent sign |

```c
format("{:02d}:{:02d}", 7, 5)          // "07:05"
format("{:<8}|{:>8}|{:^8}", "a", "b", "c")  // "a       |       b|   c    "
format("{:8.2f}|{:+d}|{:.0%}", 3.14159, 5, 0.25)   // "    3.14|+5|25%"
format("#{:02X}{:02X}{:02X}", 255, 0, 10)          // "#FF000A"
```

`%5d`, `%-5d`, `%05d` and `%.2f` do the same as in C. `{{`, `}}` and `%%` are the characters themselves.

### Numbers

Constants: `const float PI`, `const float TAU`.

| Signature | Notes |
|---|---|
| `float sqrt(float x)`, `float pow(float x, float y)`, `float abs(float x)`, `float sign(float x)` | |
| `float sin(float x)`, `float cos(float x)`, `float tan(float x)`, `float asin(float x)`, `float acos(float x)`, `float atan2(float y, float x)` | radians |
| `float log(float x)`, `float log2(float x)`, `float log10(float x)`, `float exp(float x)` | |
| `float floor(float x)`, `float ceil(float x)`, `float round(float x)` | |
| `float min(float a, float b)`, `float max(float a, float b)`, `float clamp(float x, float lo, float hi)` | |
| `float lerp(float a, float b, float t)`, `float move_toward(float cur, float target, float max_delta)` | |
| `float remap(float x, float in_lo, float in_hi, float out_lo, float out_hi)`, `float wrap(float x, float lo, float hi)` | |
| `bool is_nan(float x)`, `bool is_inf(float x)` | |
| `int imin(int a, int b)`, `int imax(int a, int b)`, `int iabs(int x)` | the same for ints |
| `float rand()`, `int rand_int(int lo, int hi)`, `void rand_seed(int seed)` | random numbers (for per-instance PRNGs see [`loki:math`](../data/math.md)) |

### Text, in characters

A character is what a reader sees: an emoji made of several code points is one.

| Signature | Notes |
|---|---|
| `int char_count(string s)` | |
| `string[] chars(string s)` | |
| `string char_at(string s, int n)` | the nth character |
| `string substr(string s, int first, int count)` | |
| `string truncate(string s, int n)` | the first `n` characters |
| `string reverse(string s)` | |
| `int text_width(string s)` | in terminal cells, not pixels. For pixels ask the font: `f.width(s)`, see [sdl3.md](../sdl/sdl3.md#fonts) |
| `bool is_char_boundary(string s, int byte_offset)` | is it safe to slice here? |
| `string upper(string s)`, `string lower(string s)` | |
| `int str_find(string s, string sub)` | byte index, or -1 |
| `int! parse_int(string s)`, `float! parse_float(string s)` | `.Invalid` on bad text |

### Code points and bytes

| Signature | Notes |
|---|---|
| `string char(rune r)`, `int rune_size(rune r)` | one code point as text; its length in bytes |
| `int rune_count(string s)`, `rune[] runes(string s)`, `string runes_to_string(rune[] rs)` | |
| `rune rune_at(string s, int byte_index)` | |
| `bool utf8_valid(string s)`, `bool is_utf8(binary b)` | |
| `string decode_utf8(binary b)` | never fails: bad bytes become U+FFFD |

## Reserved Words

`class`, `struct`, `interface`, `extern`, `null`, `if`, `else`, `catch`, `while`, `for`, `return`, `break`, `continue`, `true`, `false`, `auto`, `this`, `is`, `make`, `enum`, `switch`, `case`, `default`, `map`, `spawn`, `import`, `try`, `const`, `defer`, `yield`. (Contextual keywords: `with` before `{`, `like`/`ilike`, `from`, `test`, and `signature` and `alias` at the start of a declaration.) `fn` and `typedef`, from older scripts, stay reserved.
