# HOWTO — Classes, Structs, and Interfaces

Loki separates **reference types (`class`)** from **value types (`struct`)**, like C# and Swift. Interfaces let one function work with any `class` or `struct` that has the required members. The full syntax is in [API — core language](../API/runtime/core.md).

Each example is a whole script. Run it with `loki name.loki`.

## Classes (Reference Types)

Use `class` for entities, stateful handles, and mutable objects shared by reference:

```c
class Player {
    string name;
    float x, y;
    int hp;                                 // 0 until you set it

    void move(float dx, float dy) {         // methods see and mutate fields directly
        x += dx;
        y += dy;
    }
}

void main() {
    Player p1 = Player{.name = "Hero", .hp = 100};    // x and y are 0
    Player p2 = p1;                         // the same player, not a copy
    p2.move(10, 0);
    print(p1.x);                            // 10.0

    Player p3 = clone(p1);                  // shallow copy
    Player p4 = p1 with { name = "Copy" };  // shallow copy with field overrides
    p3.move(5, 0);
    print(p1.x, p3.x);                      // 10.0 15.0
    print(p1 == p2, p1 == p3);              // true false (reference identity)
}
```

A `class` variable you don't set is `null`, and using it is a runtime error. `clone` copies one level: a `class` field inside a `class` is still shared.

## Structs (Value Types)

Use `struct` for plain data (vectors, colors, dates, coordinates, table rows):

```c
struct Vec2 {
    float x, y;

    float length() { return sqrt(x * x + y * y); }
    Vec2 scaled(float s) { return this with { x = x * s, y = y * s }; }
}

void main() {
    Vec2 a = Vec2{3, 4};
    Vec2 b = a;                             // independent value (copy-on-write)
    b.x = 10;
    print(a.x, b.x);                        // 3.0 10.0
    print(a == Vec2{3, 4}, a == b);         // true false (structural equality)

    // Copy-with sugar & spread literals
    Vec2 c = a with { y = 20 };             // Vec2{3, 20}
    Vec2 d = Vec2{ ..a, .x = 99 };          // Vec2{99, 4}

    // Comparable value structs work directly as map keys!
    map[Vec2]string tiles = {Vec2{0, 0}: "grass", Vec2{1, 0}: "water"};
    print(tiles[Vec2{0, 0}]);               // grass
}
```

Key rules for value `struct`s:
- **Never `null`**: an uninitialized `struct` starts zero-initialized (`Vec2{0, 0}`), never `null`.
- **Immutable `this` in methods**: mutating `this` inside a `struct` method is a compile error; return a new value using `this with { ... }` (or use `class` for mutable methods).
- **Direct field assignment**: `v.x = 10`, `v.x += 5`, `pts[i].x = 10`, and `player.pos.x = 10` all work via copy-on-write (zero allocations when unaliased, never mutating aliases).
- **Value equality (`==` / `!=`)**: compares fields recursively.
- **Zero-alloc inline packing, fixed-size arrays (`T[N]`), & contiguous byte slices**: pure-POD `struct`s and fixed arrays up to 8 bytes (e.g., `struct Color16 { u16 r, g, b, a; }` = 8B, `u16[4]` = 8B, `struct Vec2f { f32 x, y; }` = 8B) live 100% inline inside a VM `Value` with zero heap allocation. Larger POD types — including fixed-size arrays embedded inline inside structs like `struct Transform { f32[3] pos; f32[4] rot; f32[3] scale; }` (40B) or `struct Hash128 { u8[16] bytes; }` (16B) — and slices of them (`Transform[]`, `Vertex[]`, `f32[4][]`) store elements in contiguous little-endian byte buffers; use `sizeof(Transform)`, `binary(transforms)`, and `Transform[](try from_bytes(type_of(Transform[]), raw))` for zero-marshaling GPU/network/file interop.

## Interfaces

An interface lists members. Every `class` or `struct` that has them fits, without saying so.

```c
interface Shape { float area(); }

struct Circle {
    float radius;
    float area() { return 3.14159 * radius * radius; }
}

struct Rect {
    float w, h;
    float area() { return w * h; }
}

void print_area(Shape s) { print("area:", s.area()); }

void main() {
    print_area(Circle{5});
    print_area(Rect{10, 20});

    Shape[] all = [Circle{1}, Rect{2, 3}];      // a mixed list
    float total = 0;
    for (Shape s : all) total += s.area();
    print("total:", total);
}
```

Types and parameters must match exactly. If a member is missing, the compiler says which one.

A method of an interface can have default values. A call through the interface uses these, whatever the class says:

```c
interface Label { void draw(string s, int color = 0xffffff); }

void greet(Label l) { l.draw("hello"); }        // in white
```

## Lightweight Generics (`<T>`)

Classes, value structs, interfaces, functions, and methods can declare type parameters in `<...>`. Generics are monomorphized at compile time (zero runtime overhead), so `struct Pair<u16, u16>` still packs inline into 4 bytes with zero heap allocation.

```c
class Pool<T> {
    T[] items;
    void add(T item) { items.push(item); }
    T get(int i) { return items[i]; }
}

struct Pair<A, B> {
    A first;
    B second;
    Pair<B, A> swap() { return Pair<B, A>{second, first}; }
}

T first<T>(T[] xs) { return xs[0]; }
Pair<A, B> make_pair<A, B>(A a, B b) { return Pair<A, B>{a, b}; }

void main() {
    Pool<int> p = Pool<int>{};
    p.add(42);
    auto pr = make_pair("hp", 100);     // inferred as Pair<string, int>
    int x = first([10, 20, 30]);        // inferred as first<int>
    auto swapped = pr.swap();           // Pair<int, string>{100, "hp"}
}
```

## Finding Out What It Is

`is` tests a value (with optional smart binding `if (thing is Circle c)`), and a cast in the form `Type(value)` gets it out.

```c
interface Shape { float area(); }
struct Circle { float radius; float area() { return 3.14159 * radius * radius; } }
struct Rock { int weight; }

void describe(Any thing) {                      // Any accepts every value
    if (thing is Circle c) print("a circle of radius", c.radius);
    else if (thing is Shape s) print("some shape of area", s.area());
    else print("not a shape:", type_of(thing).name);
}

void main() {
    describe(Circle{2});
    describe(Rock{10});
    describe(42);
}
```

A cast to the wrong type is a runtime error, so test first.
