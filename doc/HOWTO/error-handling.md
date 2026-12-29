# HOWTO — Error Handling

Loki has two kinds of failure, and they are handled differently:

- **Errors** are things that can go wrong in a correct program: a missing file, bad input, a dropped connection. A function that can fail returns `T!`, and the caller *must* handle it, or the script doesn't compile.
- **Runtime errors** are mistakes in the script: an index out of range, a `null` reference, a failed `assert`. They can't be caught. They stop the call and print every function it went through, so you can fix the code.

Use the first for anything the outside world can cause and the second for anything that means a bug.

The language reference is in [API — core](../API/runtime/core.md). Each example is a whole script. Run it with `loki name.loki`.

## Returning an Error

Put `!` after the return type. Then the function returns either a value or an `Error`, which you make with `error(kind, message)`:

```c
int! read_port(string text) {
    int p = parse_int(text) catch return error(.Invalid, "not a number: " + text);
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;                                   // a plain int is the success
}

void! check_name(string name) {                 // nothing to return, but it can fail
    if (name == "") return error("the name is empty");
}

void main() {
    print(read_port("8080") catch -1);           // 8080
    print(read_port("99999") catch -1);          // -1
    check_name("") catch (e) { print(e.kind, e.message); };   // Failed the name is empty
}
```

`Error` is a class with three fields:

| Field | What it is for |
|---|---|
| `ErrorKind kind` | something to test, so code can react to *what* went wrong |
| `string message` | something to show to a person |
| `Error instigator` | the error that led to this one, or `null`: see [Adding Context](#adding-context) |

The kinds are fixed:

| Kind | Meaning |
|---|---|
| `.Failed` | anything else (the kind `error("message")` gives) |
| `.NotFound` | no such file, key, host or record |
| `.Exists` | it is already there (a file, a port in use) |
| `.Denied` | not allowed |
| `.Invalid` | bad input: text that isn't a number, a damaged file |
| `.Closed` | the file or connection is closed |
| `.Timeout` | it took too long |
| `.Unreachable` | the other computer refused or can't be reached |
| `.End` | there is no more: the end of a stream |

`T!` is only allowed as a return type. A variable, field or parameter holds the `T` after the error has been dealt with, or an `Error` on its own.

## The Compiler Makes You Handle It

A `T!` can't be used as a `T`, and its result can't be thrown away:

```c
int x = parse_int(s) + 1;   // this may be an error ('int!'): write (try ...) to pass it on,
                            //   or (... catch value) to handle it
files.remove("old.txt");    // this may fail (it gives 'void!'), and the error would go
                            //   unnoticed: pass it on with `try`, or handle it with `catch (e) { ... }`
```

There are two ways to handle it: `try` passes it on, and `catch` deals with it here.

## `try`: Pass It On

`try f()` gives the value if `f` succeeded. If `f` failed, the function you are in returns the same error at once. So `try` only works in a function that itself returns `T!`:

```c
int! sum(string a, string b) {
    return try parse_int(a) + try parse_int(b);
}

void! main() {
    print(try sum("2", "3"));                   // 5
    print(try sum("2", "three"));               // main fails: error: 'three' is not a whole number
}
```

`try` can go anywhere in an expression, as many times as you like. Using it in a function that can't fail is a compile error that tells you what to change: "make that 'int!', or use `catch`".

Most of the time `try` is right: the function that knows what to do about a missing file is usually further up, often `main`.

## `catch`: Handle It Here

`catch` comes in four forms.

**A fallback value.** If it failed, use this instead:

```c
int port = read_port(text) catch 8080;
string name = files.read_text("name.txt") catch "player";
```

**A block that sees the error.** `(e)` names it. When a value is wanted, the block has to leave with `return`, `break` or `continue`, because there's no value to carry on with:

```c
fs.Path saves = fs.local("saves") catch (e) {
    print("no saves folder:", e.message);
    return;
};
```

As a statement, or for a `void!`, the block may simply end, and the program goes on after it:

```c
files.remove("cache.tmp") catch (e) { print("left it:", e.message); };
```

**A short leave.** `catch return`, `catch break` and `catch continue` leave without a block when you don't need the error:

```c
int total = 0;
for (string s : ["1", "x", "5"]) {
    int n = parse_int(s) catch continue;         // skip what isn't a number
    total += n;
}
```

**Another call that can fail.** The right side of `catch` may be a `T!` too, and then so is the whole. Chain alternatives and end with `catch value` or `try`:

```c
string config = files.read_text("config.json")
              catch files.read_text("default.json")
              catch "{}";
```

Note the `;` after a block: `x = f() catch (e) { ... };` is still one statement.

## Testing the Kind

Use `e.kind` when different failures need different handling. Show `e.message`, and test `e.kind`, never the message text:

```c
import "sdl:files";

string load_name() {
    return files.read_text("name.txt") catch (e) {
        if (e.kind == .NotFound) return "player";       // first run: that's fine
        print("can't read name.txt:", e.message);       // anything catch is worth saying
        return "player";
    };
}

void main() { print(load_name()); }
```

With many kinds, `switch` on it. `switch!` makes the compiler check that every kind has a case (or that there is a `default`):

```c
string advice(Error e) {
    switch! (e.kind) {
        case .NotFound:    return "check the name";
        case .Denied:      return "check the permissions";
        case .Timeout, .Unreachable: return "check the network, then try again";
        default:           return e.message;
    }
}
```

Streams use `.End` to say "there is no more", which isn't really a failure. Stop on it and report anything else:

```c
while (true) {
    Any v = pack.read(f, type_of(Score)) catch (e) {
        if (e.kind != .End) print("damaged file:", e.message);
        break;
    };
    // ...
}
```

## Adding Context

An error from deep down often says *what* failed but not *why you were doing it*. Catch it, and return a new one that names it as its instigator. `error(message, instigator)` takes over the instigator's kind; `error(kind, message, instigator)` sets another:

```c
import "sdl:files";
import "loki:json";

struct Settings { int volume; bool fullscreen; }

Settings! load_settings(string path) {
    string text = files.read_text(path) catch (e) {
        return error("loading settings", e);              // the same kind as e
    };
    Any v = json.decode(text, type_of(Settings)) catch (e) {
        return error(.Invalid, path + " is damaged", e);
    };
    return Settings(v);
}

void! main() {
    Settings s = load_settings("settings.json") catch (e) {
        print(e.message);                       // loading settings
        print(e.story());                       // that, and what caused it
        if (e.has(.NotFound)) print("using the defaults");
        return;
    };
    print(s.volume);
}
```

```
loading settings
loading settings
  caused by: settings.json: doesn't exist
using the defaults
```

An error can have a whole chain behind it. These look along it:

| | |
|---|---|
| `Error root()` | the error that started it, which is the error itself if it has no instigator |
| `bool has(ErrorKind kind)` | is this error, or one that led to it, of that kind? |
| `string story()` | all the messages, a line each. Also what is printed for an error that nobody handled |

The instigator may be `null`, so a function that takes an `Error` it might not get can pass it on as it is.

To pass an error on after looking at it, return it as it is: `catch (e) { log(e); return e; }`. Returning an `Error` from a `T!` function is a failure. An `Error` that is `null` can't be returned (it is a runtime error), so only return one you were given or made with `error(...)`.

## Keeping Errors

An `Error` is an ordinary value, so you can store it, for example to report every problem in a file instead of stopping at the first:

```c
void main() {
    Error[] problems;
    int[] numbers;
    for (string s : ["1", "two", "3", "four"]) {
        int n = parse_int(s) catch (e) { problems.push(e); continue; };
        numbers.push(n);
    }
    print(numbers);                             // [1, 3]
    for (Error e : problems) print("skipped:", e.message);
}
```

## Cleaning Up with `defer`

`defer` runs a statement when its block ends, *however* it ends: normally, by `return`, `break` or `continue`, or by a `try` that passes an error on. That's what makes `try` safe to use after opening something:

```c
import "loki:fs";
import "loki:io";

void! save(string text) {
    fs.Path dir = try fs.local(".");
    fs.File f = try dir.create("notes.txt", "w");
    defer f.close();                            // runs even if write fails
    try io.text(f).write(text);
}

void! main() { try save("hello"); }
```

Several `defer`s run in reverse order, the last first, so things are closed in the opposite order they were opened. A `defer` can't contain `return`, `break` or `continue`.

## Errors in Methods, Interfaces and Function Values

Methods, interface methods, lambdas and function types can all return `T!`, and work the same way:

```c
interface Store { string! fetch(string key); }

class MemoryStore {
    map[string]string data;
    string! fetch(string key) {
        if (!data.has(key)) return error(.NotFound, "no key " + key);
        return data[key];
    }
}

typedef fn(string) -> int! Parse;

void main() {
    Store s = MemoryStore{};
    print(s.fetch("hp") catch "none");           // none

    Parse doubled = fn(string t) -> int! { return try parse_int(t) * 2; };
    print(doubled("21") catch 0);                // 42
}
```

## Where Errors End Up

When nobody handles an error, it is passed up to the runner:

| Where | What happens |
|---|---|
| `main()` returns one (`void! main()`, `int! main()`) | `error: <message>` is printed, with a `caused by:` line for every instigator, and the exit code is 1 |
| `init()` returns one | `[loki] init() failed: <message>`, and the game doesn't start |
| `frame()` or `tick()` returns one (`bool! frame(float dt)`) | handled like a runtime error: the game pauses until you fix and save a file |
| a global's initializer | not allowed: `try` needs a caller to pass to, so use `catch` |

So in a small tool it's fine to `try` everything and let `main` report it.

## Runtime Errors

These are bugs, not conditions to handle: an index out of range, reading a field of `null`, dividing by zero, a bad cast, cutting a string in the middle of a character. They stop the call and print where it happened and every call that led there:

```c
int get(int[] xs, int i) { return xs[i]; }
int outer() { return get([1, 2, 3], 5); }
void main() { print(outer()); }
```

```
script.loki:1: in get(): runtime error: index 5 out of range (len 3)
  called from script.loki:2 in outer()
  called from script.loki:3 in main()
```

The call unwinds cleanly, releasing everything it held. From `main` the exit code is 1. In a game, the runner keeps the window open and pauses until you save a fix, then carries on with hot reload. In a spawned worker, the error is printed to stderr and the worker's queue closes.

**`assert`** raises one on purpose, for things that should never happen:

```c
void take_damage(int hp, int amount) {
    assert(amount >= 0, "damage can't be negative");
    // ...
}
```

A rule of thumb: if a caller could reasonably want to do something else when it happens, return an `Error`. If it means the code is wrong, `assert`.

## Avoiding `null` Errors

A `class` or `interface` variable can be `null`, and using it is a runtime error. Check with `if (x != null)`, or use the null-safe operators:

```c
class Player { string name; }

void main() {
    Player p = null;
    print(p?.name);                             // "" : ?. skips the access and gives the zero value
    Player who = p ?? Player{"nobody"};         // ?? : the left side unless it's null
    print(who.name);                            // nobody
}
```

Structs, numbers and strings are never `null`.

## Testing Error Paths

`test` blocks are `void!` functions, so `try` and `assert` both work in them. A test fails if an `assert` fails, a `try` passes an error out, or anything else raises a runtime error. Run them with `loki -test script.loki`:

```c
int! read_port(string text) {
    int p = try parse_int(text);
    if (p < 1 || p > 65535) return error(.Invalid, "port out of range");
    return p;
}

test "a good port" {
    assert(try read_port("80") == 80);
}

test "a bad port is Invalid" {
    read_port("0") catch (e) {
        assert(e.kind == .Invalid);
        return;                                 // failed as it should
    };
    assert(false, "read_port should have failed");
}

void main() {}
```

```
PASS  a good port
PASS  a bad port is Invalid
2/2 tests passed
```

The exit code is 1 if any test fails.

## For Host Authors

A native function (in Odin) reports failure in the same two ways. Declare it `T!` in its `extern` and return `loki.vm_fail(vm, .NotFound, "no file %s", path)` for an error the script should handle. Call `loki.vm_raise(vm, "...")` and return `{}` for a runtime error, when the script called it wrongly. From the host, `loki.is_error(v)`, `loki.error_message(v)`, `loki.error_kind(v)` and `loki.error_instigator(v)` read what a `T!` function returned, and `loki.error_story(v)` gives all the messages. See [API — core](../API/runtime/core.md) and the README's host section.

## Quick Reference

| You want to... | Write |
|---|---|
| say a function can fail | `int! f()`, `void! g()` |
| fail | `return error(.NotFound, "no " + name);` or `return error("message");` |
| pass an error on | `int x = try f();` |
| use a fallback | `int x = f() catch 0;` |
| try something else | `int x = f() catch g() catch 0;` |
| handle and leave | `int x = f() catch (e) { print(e.message); return; };` |
| skip in a loop | `int x = f() catch continue;` |
| handle a `void!` | `g() catch (e) { print(e.message); };` |
| react to the kind | `if (e.kind == .NotFound)`, `switch! (e.kind)` |
| add context | `catch (e) { return error("saving", e); }` |
| always clean up | `defer f.close();` |
| stop on a bug | `assert(cond, "message");` |
| avoid `null` | `x?.field`, `x ?? fallback` |
