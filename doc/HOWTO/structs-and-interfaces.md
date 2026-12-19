# HOWTO — Structs and Interfaces

Structs hold data and the methods that work on it. Interfaces let one function work with many structs. The full syntax is in [API — core language](../API/core.md).

Each example is a whole script. Run it with `loki name.loki`.

## Structs

```c
struct Player {
    string name;
    float x, y;
    int hp;                                 // 0 until you set it

    void move(float dx, float dy) {         // methods see the fields directly
        x += dx;
        y += dy;
    }
}

void main() {
    Player p1 = Player{.name = "Hero", .hp = 100};    // x and y are 0
    Player p2 = p1;                         // the same player, not a copy
    p2.move(10, 0);
    print(p1.x);                            // 10.0

    Player p3 = clone(p1);                  // a copy
    p3.move(5, 0);
    print(p1.x, p3.x);                      // 10.0 15.0
    print(p1 == p2, p1 == p3);              // true false
}
```

A struct variable you don't set is `null`, and using it is a runtime error. `clone` copies one level: a struct inside the struct is still shared.

## Interfaces

An interface lists members. Every struct that has them fits, without saying so.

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

## Finding Out What It Is

`is` tests a value, and a cast in the form `Type(value)` gets it out.

```c
interface Shape { float area(); }
struct Circle { float radius; float area() { return 3.14159 * radius * radius; } }
struct Rock { int weight; }

void describe(Any thing) {                      // Any accepts every value
    if (thing is Circle) print("a circle of radius", Circle(thing).radius);
    else if (thing is Shape) print("some shape of area", Shape(thing).area());
    else print("not a shape:", type_of(thing).name);
}

void main() {
    describe(Circle{2});
    describe(Rock{10});
    describe(42);
}
```

A cast to the wrong type is a runtime error, so test first.
