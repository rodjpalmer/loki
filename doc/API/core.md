# API — Core Language

Loki is a statically typed scripting language with C syntax. This page covers the built-in types, the syntax, and the functions every script has without an import. The README's Language section has more detail.

## Built-in Types

| Type | Description | Starts as |
|---|---|---|
| `int` | 64-bit signed integer | `0` |
| `float` | 64-bit floating point | `0.0` |
| `bool` | `true` or `false` | `false` |
| `string` | immutable UTF-8 text | `""` |
| `binary` | immutable bytes | empty |
| `rune` | a Unicode code point, `'é'` | `0` |
| `T[]` | a slice: a view of an array | empty |
| `map[K]V` | a hash map that keeps insertion order | empty |
| a `struct` | a reference | `null` |
| an `interface` | a reference to anything with the right members | `null` |
| `MessageQueue` | one end of a channel to a spawned function | `null` |
| `Any` | any value | `null` |
| `Type` | a type as a value | `null` |
| `void` | no value; for functions only | |

### Conversions

Only `int` becomes `float` by itself. Everything else is written out: `int(x)`, `float(x)`, `bool(x)`, `string(x)`, `binary(x)`.

## Declarations

The type comes first. `auto` takes it from the value. Functions have no keyword in front.

```c
int lives = 3;
auto title = "Loki";
int[] scores = [10, 20, 30];
map[string]int stock = {"sword": 1, "potion": 3};

int add(int a, int b) { return a + b; }

void greet(string who) { print("hello", who); }
```

## Structs

```c
struct Vec2 {
    float x, y;
    float length() { return sqrt(x * x + y * y); }      // fields are in scope
    void move(float dx, float dy) { x += dx; y += dy; }
}

void main() {
    Vec2 a = Vec2{3, 4};            // in order
    Vec2 b = {.y = 1, .x = 2};      // by name, type from the declaration
    Vec2 c = a;                     // the same object as a
    Vec2 d = clone(a);              // a copy
    print(a == c, a == d, a.length(), b.x, d.x);
}
```

Structs are references: `==` asks whether two are the same object. `clone` is shallow. `this` is available inside methods.

## Interfaces

```c
interface Shape { float area(); }

struct Circle { float r; float area() { return 3.14159 * r * r; } }

void show(Shape s) {
    print(s.area());
    if (s is Circle) print("radius", Circle(s).r);      // test, then cast
}
```

Any struct with the members fits. Nothing is declared on the struct.

## Slices and Maps

| | |
|---|---|
| `a.len`, `a[0]`, `a[1:3]` | length, element, a view of part (no copy) |
| `a.push(x)`, `a.pop()`, `a.remove(i)`, `a.clear()` | |
| `make(int[], 10)` | ten zeroed elements |
| `m[k]`, `m[k] = v` | a missing key reads as the zero value |
| `m.has(k)`, `m.get(k, default)`, `m.remove(k)`, `m.clear()` | |
| `m.len`, `m.keys()`, `m.values()` | |

Pushing to a slice parameter doesn't change the caller's slice. Return it instead: `list = add_item(list, x);`.

For strings, `s.len` and `s[i]` count bytes. Use the text functions below for characters.

## Functions as Values

```c
typedef fn(int) -> int Change;

Change adder(int n) {
    return fn(int x) -> int { return x + n; };      // a lambda; captures are copies
}

void main() {
    Change add5 = adder(5);
    print(add5(10));
}
```

`fn` is only for lambdas and function types. Functions and bound methods (`player.update`) can be stored the same way.

## Enums and Switch

```c
enum Mood { Calm, Angry = 5, Fleeing }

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

There is no fallthrough. Cases can also be ranges (`case 90..100:`) and have guards (`case like "*?" if !muted:`). `like` matches case exactly, `ilike` ignores it.

## Loops

```c
void loops(int[] list, map[string]int stock, string text) {
    for (int i = 0; i < 3; i++) print(i);
    for (int x : list) print(x);                    // elements
    for (int i, int x : list) print(i, x);          // index and element
    for (string k, int v : stock) print(k, v);      // keys and values
    for (string ch : text) print(ch);               // characters
    for (rune r : text) print(r);                   // code points
    while (list.len > 0) list.pop();
}
```

## Types as Values

`type_of(x)` takes a value or a type name and gives a `Type`, with `name`, `kind`, `fields`, `field(name)`, `methods`, `elem`, `key`, `members`, `values`, `accepts(v)`, `create()`, `from_items(items)` and `from_entries(keys, values)`.

| Signature | Notes |
|---|---|
| `Type find_type(string name)` | null if there is none |
| `Any[] items_of(Any v)` | a slice's elements, or a map's values |
| `Any[] keys_of(Any map_value)` | in the same order |

A `TypeField` has `name`, `type`, `get(obj)` and `set(obj, value)`.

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

## Global Functions

`print(...)` writes its arguments with spaces between them. `clone(x)` copies a struct or map. `collect()` frees reference cycles now and returns how many objects that was.

### Numbers

| Signature | Notes |
|---|---|
| `float sqrt(float x)`, `float pow(float x, float y)`, `float abs(float x)` | |
| `float sin(float x)`, `float cos(float x)`, `float tan(float x)`, `float atan2(float y, float x)` | radians |
| `float floor(float x)`, `float ceil(float x)`, `float round(float x)` | |
| `float min(float a, float b)`, `float max(float a, float b)`, `float clamp(float x, float lo, float hi)` | |
| `float lerp(float a, float b, float t)` | from `a` to `b` as `t` goes from 0 to 1 |
| `int imin(int a, int b)`, `int imax(int a, int b)`, `int iabs(int x)` | the same for ints |
| `float rand()`, `int rand_int(int lo, int hi)` | random numbers |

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
| `int text_width(string s)` | in terminal cells, not pixels. For pixels see `string_width` in [sdl3.md](sdl3.md) |
| `bool is_char_boundary(string s, int byte_offset)` | is it safe to slice here? |
| `string upper(string s)`, `string lower(string s)` | |
| `int str_find(string s, string sub)` | byte index, or -1 |
| `int parse_int(string s)`, `float parse_float(string s)` | |

### Code points and bytes

| Signature | Notes |
|---|---|
| `string char(rune r)`, `int rune_size(rune r)` | one code point as text; its length in bytes |
| `int rune_count(string s)`, `rune[] runes(string s)`, `string runes_to_string(rune[] rs)` | |
| `rune rune_at(string s, int byte_index)` | |
| `bool utf8_valid(string s)`, `bool is_utf8(binary b)` | |
| `string decode_utf8(binary b)` | never fails: bad bytes become U+FFFD |

## Reserved Words

`struct`, `interface`, `extern`, `null`, `if`, `else`, `while`, `for`, `return`, `break`, `continue`, `true`, `false`, `auto`, `this`, `is`, `make`, `enum`, `switch`, `case`, `default`, `map`, `fn`, `typedef`, `spawn`, `import`.
