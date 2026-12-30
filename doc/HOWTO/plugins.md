# HOWTO — Plugins and Scripts in Scripts

[`loki:vm`](../API/runtime/vm.md) runs a script inside another. Each gets a VM of its own, so it can't see your variables, and its mistakes come back as `Error`s instead of stopping you.

Every example is a whole script. Run it with `loki name.loki`. A larger one is in [`examples/runtime/plugins`](../../examples/runtime/plugins/plugins.loki).

## Run a Piece of Code

`vm.exec` loads a script, runs its `main()`, and gives you the result as an `Any`:

```c
import "loki:vm";

float! calculate(string formula) {
    return float(try vm.exec("float main() { return " + formula + "; }", vm.Options{ .isolated = true }));
}

void main() {
    print(calculate("sqrt(2.0) * 10.0") catch 0.0);          // 14.142136
    calculate("1 +") catch (e) { print(e.message); };        // script:1: expected an expression...
}
```

Text that comes from someone else belongs in an *isolated* VM, as here. It can compute, but it can't import a module that reaches your files, the network or other programs.

## Keep One Around

For more than one call, make a VM, load the script once, and call its functions. Its globals live as long as it does:

```c
import "loki:vm";

void! main() {
    vm.VM bot = try vm.create(vm.Options{ .name = "bot", .isolated = true });
    defer bot.close();
    try bot.load(`
        int seen = 0;
        string reply(string text) {
            seen += 1;
            if (text ilike "hello*") return "hi!";
            return format("message {}", seen);
        }
    `);
    for (string s : ["Hello there", "bye"]) print(string(try bot.call("reply", [s])));
}
```

```
hi!
message 2
```

`name` is what error messages call the script. `bot.has("reply")` tells you if a plugin has a function before you call it.

## Pass Your Own Types

Values are copied on the way in and out. A struct or class passes if both scripts declare it the same way:

```c
import "loki:vm";

struct Shot { string weapon; int damage; }

void! main() {
    vm.VM armour = try vm.create();
    defer armour.close();
    try armour.load(`
        struct Shot { string weapon; int damage; }
        Shot on_shot(Shot s) { return s with { damage = s.damage / 2 }; }
    `);
    Any result = try armour.call("on_shot", [Shot{"crossbow", 12}]);
    if (result is Shot s) print(s.damage);                    // 6
}
```

Changing a class object in the plugin doesn't change yours: return it, as above.

## Survive Its Mistakes

Compile errors come from `load`, runtime errors from `call`, both as an `Error`:

```c
import "loki:vm";

void! main() {
    vm.VM m = try vm.create(vm.Options{ .name = "mod.loki" });
    defer m.close();
    m.load("void f() { oops(); }") catch (e) { print("can't load it:", e.message); };
    try m.load("int zero = 0; int f(int n) { return n / zero; }");
    m.call("f", [1]) catch (e) { print("it failed:", e.message); };
    try m.set("zero", 4);
    print(try m.call("f", [100]));                            // 25: it still works
}
```

A plugin that needs some files or hosts, but not everything, gets a policy: see [Limit What a Script Can Do](sandbox.md#limit-a-plugin).

Two things a plugin can still do to you, isolated or not: loop for ever, and use up the memory.

## Catch What It Prints

With `.capture = true` its output goes to `output()` instead of the screen:

```c
import "loki:vm";

void! main() {
    vm.VM m = try vm.create(vm.Options{ .capture = true });
    defer m.close();
    try m.load("void hello(string who) { print(\"hello\", who); }");
    try m.call("hello", ["you"]);
    print("it said:", m.output());                            // it said: hello you
}
```

## Reload It

`load` on a VM that has a program replaces the code and keeps the globals whose name and type stay the same. If the new source doesn't compile, the old one keeps running. Watch the file's modification time and call `load` again to let people edit plugins while your program runs.
