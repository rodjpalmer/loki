# HOWTO — Generators

A function with `yield` gives many values, one at a time. It stops at each `yield` and goes on from there when the next value is wanted, with all its variables as they were. That suits what is long, endless or slow, and whatever is easy to write as a loop but awkward to stop in the middle.

`examples/generators/generators.loki` has primes without end, a function that goes into itself, the lines of a file, and a sort that can be watched.

## The First One

```c
Iter<int> countdown(int from) {
    for (int i = from; i > 0; i--) yield i;
}

void main() {
    for (int n : countdown(3)) print(n);        // 3 2 1
    for (int i, int n : countdown(3)) print(i, n);
}
```

A function that gives `T`s with `yield` returns an `Iter<T>`. `return;` ends it early.

**Calling it runs nothing yet.** The body starts when the loop asks for the first value, and it never works out more than is asked for. So it can go on for ever, if the loop leaves with `break`.

## Steps in Between

[`std:iter`](../API/std/core.md#stditer) has functions that take an iterator and give another one:

```c
import "std:iter";

Iter<int> numbers() { int n = 1; while (true) { yield n; n++; } }

void main() {
    auto odd_squares = numbers()
        |> iter.where(fn(int n) -> bool { return n % 2 == 1; })
        |> iter.each(fn(int n) -> int { return n * n; });
    for (int n : odd_squares |> iter.take(5)) print(n);         // 1 9 25 49 81

    int[] first = iter.all(numbers() |> iter.take(3));          // a slice
    int[] doubled = [n * 2 for n in countdown(3)];
    print(first, doubled);
}
Iter<int> countdown(int from) { for (int i = from; i > 0; i--) yield i; }
```

Your own are as short: `Iter<T> twice<T>(Iter<T> it) { for (T x : it) { yield x; yield x; } }`.

A comprehension, and a query (`from numbers() as n |> ...`), read the iterator to its end before they start. In front of one that has no end, put `iter.take`.

For work that waits, like a cutscene or a guard on patrol, see [scripts that wait](coroutines.md).

## Trees and Other Things That Contain Themselves

```c
class Node {
    string name;
    Node[] inside;

    Iter<Node> all() {
        yield this;
        for (Node n : inside) for (Node deeper : n.all()) yield deeper;
    }
}
```

The caller writes one loop, and can stop it anywhere. A value from `n` levels down goes through `n` loops, which is fine for a scene or a folder. For very deep trees keep a slice of what is left to do instead.

## Files and Other Things to Close

`defer` works as it does elsewhere. It runs when the function comes to its end, and also when the loop leaves early, by `break`, `return` or an error:

```c
import "loki:fs";
import "loki:io";

TryIter<string> lines(fs.Path path) {
    fs.File f = try path.open("r");
    defer f.close();
    io.StringIO text = io.text(f);
    while (true) {
        string line = text.read_line() catch (e) {
            if (e.kind == .End) return;
            return e;
        };
        yield line;
    }
}

int! count_todos(fs.Path path) {
    int n = 0;
    for (string line : try lines(path)) if (line like "*TODO*") n++;
    return n;
}
```

This one can fail, so it returns a `TryIter<T>`. In it, `try` and `return error(...)` end it with an error. As the body only starts with the loop, making it can't fail, but each step can. That is what the `try` in the loop stands for: it passes on the error of any step.

## By Hand

A loop isn't always what you need. In a game, take one step in each frame:

```c
Iter<int[]> sorting(int[] a) {
    for (int i : 0..a.len) for (int j = 0; j + 1 < a.len - i; j++) {
        if (a[j] <= a[j + 1]) continue;
        int t = a[j]; a[j] = a[j + 1]; a[j + 1] = t;
        yield a;
    }
}

Iter<int[]> work = sorting([5, 2, 4, 1, 3]);

bool frame(float dt) {
    if (!work.next()) return false;             // done
    print(work.value);
    return true;
}
```

| | |
|---|---|
| `bool next()` | goes to the next value; `false` if there is none. `bool!` for a `TryIter` |
| `T value` | where it is. Only after a `next()` that gave `true` |
| `void close()` | ends it here, and runs the `defer`s that are waiting |

A loop closes its iterator when it ends, however it ends. **If you call `next()` yourself and stop before the end, call `close()`**, or a `defer` in it never runs. If there is no `defer`, you needn't care.

`Iter<T>` is an interface, so a class of your own with these three members can be looped over too.

## If Something Is Wrong

- **Nothing happens.** The function was called, but nobody asked for a value: it needs a loop, or `next()`.
- **The second loop over it is empty.** An iterator can be gone through once. Call the function again for a new one, or keep a slice.
- **All the slices that you kept look the same.** `yield a` hands over the array that the function goes on working with, as `sorting` does above. If the caller keeps them, make a new one for each `yield`: `slices.copy(a)`, or start with `a = []` as `iter.chunks` does.
- **`yield` in a helper function doesn't work.** Only the function that has the `yield` stops. Make the helper a generator too, and go through it: `for (T x : helper()) yield x;`.
- **It starts again after a hot reload.** One in a global goes on, unless its own function has changed: then the global is made anew.

A step costs about 0.2 microseconds in `loki`, less in what `loki-c -native` and `loki-tp` make. For millions of numbers in an inner loop, a plain loop is still much quicker.
