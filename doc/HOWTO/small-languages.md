# HOWTO — A Small Language of Your Own

Level scripts, a console in a game, formulas in a settings file: a small language is a page or two of code. [`loki:tokens`](../API/data/tokens.md) cuts the text up. You write one function for each thing the language has.

`examples/lang/turtle/turtle.loki` is a whole one: a turtle that draws in the terminal, with loops, names and shapes of your own.

## Say What It Is Like

```c
import "loki:tokens";

tokens.Rules rules = tokens.rules(["spawn", "wait"]) with { line_comments = ["#"] };
tokens.Reader r = try tokens.read("spawn bat 3   # at once\nwait 1.5", rules);
```

The first list has the words that mean something in the language, so that nobody can use them as a name. A second list can name the symbols, such as `"=="`. Without it each sign is one by itself.

## One Function for Each Thing

Look at the next token, and decide:

```c
void! run(tokens.Reader r) {
    while (!r.done()) {
        if (r.accept("spawn")) {
            string what = (try r.word()).text;
            int count = (try r.take(.Int)).whole;
            print("spawn", count, what);
        } else if (r.accept("wait")) {
            print("wait", r.peek().kind == .Float ? r.next().number : (try r.take(.Int)).number);
        } else {
            try r.fail("expected spawn or wait");
        }
    }
}
```

A mistake gets a message that says where, without more work: `2:6: expected Int, not 'soon'`.

## Sums

`1 + 2 * 3` is a sum of products, and a product is made of values. So there are three functions, each of which calls the next, and `*` goes before `+` by itself:

```c
float! sum(tokens.Reader r) {
    float a = try product(r);
    while (true) {
        if (r.accept("+")) a += try product(r);
        else if (r.accept("-")) a -= try product(r);
        else return a;
    }
}

float! product(tokens.Reader r) {
    float a = try value(r);
    while (true) {
        if (r.accept("*")) a *= try value(r);
        else if (r.accept("/")) a /= try value(r);
        else return a;
    }
}

float! value(tokens.Reader r) {
    if (r.accept("-")) return -(try value(r));
    if (r.accept("(")) { float a = try sum(r); try r.expect(")"); return a; }
    if (r.peek().kind == .Float) return r.next().number;
    return (try r.take(.Int)).number;
}
```

For names, look in a `map[string]float` in `value`.

## Loops

The simplest way is to run the language while reading it, as above. To do a part again, keep `r.at` where it starts and set it back:

```c
int body = r.at;
for (int i : 0..times) { r.at = body; try block(r); }
```

That is all the turtle does. If a script runs in every frame, read it once into objects of your own instead, such as a `Step[]`, and run those.

## Lines

If the end of a line ends a command, ask for it: `tokens.rules() with { newlines = true }`. Then `.Newline` tokens come between the others, but none for empty lines.
