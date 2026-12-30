# API — `loki:vm`

Runs Loki inside Loki: each VM has its own program, globals and types. For scripts that are made or read while the program runs, for plugins and mods, and for code that must not bring the program down with it. Source of truth: [`loki/modules/vm.odin`](../../../loki/modules/vm.odin).

```c
import "loki:vm";

void! main() {
    print(try vm.exec("int main() { return 6 * 7; }"));       // 42

    vm.VM m = try vm.create(vm.Options{ .isolated = true });
    defer m.close();
    try m.load("int score = 0;  int add(int n) { score += n; return score; }");
    print(try m.call("add", [5]));                            // 5
    print(try m.call("add", [5]));                            // 10
}
```

How to use it: [HOWTO — plugins and scripts in scripts](../../HOWTO/plugins.md), [HOWTO — limit what a script can do](../../HOWTO/sandbox.md). Example: [`examples/runtime/plugins`](../../../examples/runtime/plugins/plugins.loki).

## Functions

| Signature | Notes |
|---|---|
| `Any! exec(string source, Options options = Options{})` | runs a whole script: loads it and gives what its `main()` returns, or `null` if that is nothing or there is no `main()` |
| `Any! exec_asm(string source, Options options = Options{})` | assembles and runs a `.lasm` VM bytecode program (trusted code only; returns `.Denied` if `isolated` or under `-bastion`) |
| `VM! create(Options options = Options{})` | an empty VM |

## `vm.Options`

| Field | Notes |
|---|---|
| `string name` | the script's name in messages; its imports are relative to it. Default: `"script"` |
| `bool isolated` | only modules that can't reach files, the network or the system: the core ones (`loki:io`, `loki:json`, `loki:math`...), `loki:markdown`, `loki:time`, `loki:ui`, `loki:themes` and `std:`. No other file can be imported |
| `string root` | a folder it can't leave: `/` in its paths. The same as a policy with only that, so it can do nothing else to the system either. Best one in the [state](../sys/app.md) of the program, `app.state.path("mods/a")`: that also works in a [bundle](fenrir.md), which may use no other folder. One in `assets` gives `.Invalid`, as those are only to read: put scripts like that in `assets/skeleton`. A plain path is relative to the caller's folder |
| `string policy` | what it may do to the system, as JSON: see [the bastion](bastion.md). Default: the same as the caller. It can only take away from that |
| `bool capture` | keep what the script prints for `output()` instead of printing it |

## `vm.VM`

| Method | Notes |
|---|---|
| `void! load(string source)` | compiles the source and runs its global initialisers. Loading again replaces the program and keeps globals with the same name and type, as hot reload does. If it doesn't compile, the old program stays |
| `void! load_asm(string source)` | assembles and verifies `.lasm` VM bytecode into the VM (unstable, trusted code only; returns `.Denied` if `isolated` or under `-bastion`) |
| `string disassemble_asm(string name = "")` | emits re-assemblable `.lasm` for the loaded program (or one function) |
| `Any! call(string name, Any[] args)` | calls a function. What it returns has to be cast: `int(try m.call("f", []))` |
| `bool has(string name)` | does the program have this function? |
| `Any! get(string name)`, `void! set(string name, Any value)` | read and write a global |
| `string output()` | what it printed since the last call, with `capture` |
| `void close()` | frees it. A VM that is never closed lives until the program ends |

## Errors

| Kind | When |
|---|---|
| `Invalid` | the source doesn't compile, or a value can't be passed (see below) |
| `NotFound` | no such function or global |
| `Failed` | a runtime error in the script; the message has its file, line and calls |
| any | a function that returns `T!` returned this error |

Using a closed VM, or one that is in the middle of another call, is a runtime error in the calling script.

## Values

What goes in or out is copied, so the two sides never share an object. Numbers, strings, binaries, slices, maps, enums, structs and classes can pass, also inside each other. A struct, class or enum passes if both programs declare one with the same name and fields; otherwise the call gives an `Invalid` error. Functions and `MessageQueue`s can't pass.

## Limits

- An isolated script still shares the process: it can loop for ever, or use up the memory. There is no limit on running time yet.
- A script that isn't isolated and has no policy can do everything the program can, and `sys.exit()` ends the whole program.
- VMs can be nested 8 deep.
- `exec` and `call` don't run the frame loop of a script with `frame()`; call its functions yourself.
- In a spawned function you can make VMs, but those can't use what only the main script may, such as a window.
