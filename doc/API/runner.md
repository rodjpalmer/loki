# API — Runner

`loki.exe` runs any script (games and CLI programs). `loki-cli.exe` is the **headless, zero-DLL** runner for CLI tools, servers, data jobs, and tests — it omits SDL3 and `loki:audio` (so it needs no external DLLs and adds no SDL global prelude names such as `draw_text` or `time`). `loki-c.exe` compiles scripts into standalone executables (see [`loki-c`](loki_c.md)). Source of truth: [`tools/loki/main.odin`](../../tools/loki/main.odin), [`tools/loki-cli/main.odin`](../../tools/loki-cli/main.odin), and [`tools/loki-c/main.odin`](../../tools/loki-c/main.odin).

How to use it: [HOWTO — a window and the frame loop](../HOWTO/window-and-loop.md).

## A Game

A script with `frame` is a game.

| Define | Notes |
|---|---|
| `bool frame(float dt)` | called every frame, with the seconds since the last one. Return `false` to end |
| `bool init()` | optional: called once, first. Return `false` to stop there |
| `void tick()` | optional: called at a fixed rate, 60 times a second by default |
| `void shutdown()` | optional: called last |

The runner doesn't open a window: call `window_open` in `init`. Saving the script or a file it imports reloads the code while it runs, and globals keep their values.

## A Program

A script without `frame` is a program: `main()` is called once (may return `void`, `int`, `void!`, or `int!`). If it returns an `int`, that is the exit code; an unhandled `Error` prints the message and exits with code 1. A leading `#!` shebang line on line 1 is skipped automatically.

## Built-in Modules Registered by the Runners

Every script run under `loki.exe` or `loki-cli.exe` can import:
- Core modules (available in every VM): [`loki:io`](io.md), [`loki:json` & `loki:pack`](serial.md), [`loki:uuid`](uuid.md), [`loki:math`](math.md), [`loki:compress`](compress.md), [`loki:encode`](encode.md), [`loki:regex`](regex.md), [`loki:argparse`](argparse.md).
- Headless host modules (both `loki.exe` and `loki-cli.exe`): [`loki:asm`](asm.md) (x86-64 assembler, W^X JIT, ELF64/PE64), [`loki:fs`](fs.md) (local + zip/pak), [`loki:markdown`](markdown.md), [`loki:net`](net.md) (TCP + TLS 1.3), [`loki:http`](http.md) (HTTP/HTTPS + WebSockets), [`loki:nats`](nats.md), [`loki:redis`](redis.md), [`loki:mqtt`](mqtt.md), [`loki:sys`](sys.md), [`loki:term`](term.md), [`loki:time`](time.md), [`loki:ui` & `loki:ui_themes`](ui.md), [`loki:data`](data.md), and the `std:` collection ([`std`](std.md)).
- Graphics & audio modules (`loki.exe` only): [`loki:audio`](audio.md), [`loki:ui_sdl`](ui.md), and `sdl:*` ([`sdl3`](sdl3.md), [`sdl:audio`](sdl_audio.md), [`sdl:gpu`](sdl_gpu.md), [`sdl:g3d`](sdl_g3d.md), [`sdl:input`](sdl_input.md), [`sdl:gamepad`](sdl_gamepad.md), [`sdl:desktop`](sdl_desktop.md), [`sdl:files`](sdl_files.md)).

## Functions

| Signature | Notes |
|---|---|
| `void set_fps(int fps)` | at most this many frames a second. `0`: back to vsync |
| `void set_tick_rate(int hz)` | how often `tick` runs |
| `float tick_alpha()` | 0..1: how far this frame is between two ticks |
| `int ticks()` | `tick` calls so far |
| `float fps()` | measured frames a second |

## Options

| Option | Notes |
|---|---|
| `-fps:N` | at most N frames a second. Default: vsync |
| `-tick:N` | call `tick` N times a second. Default: 60 |
| `-collection:name=dir` | add an import collection: `import "name:module";` |
| `-check` | compile only, and report errors |
| `-test` | run all top-level `test "..." { ... }` blocks and exit (`0` if all pass, `1` if any fail) |
| `-i` / `-repl` | start the interactive Python-style Loki REPL (with `loki-cli`, running with no script enters the REPL automatically; with a script, runs `main()` first and keeps all live state) |
| `-jit` / `-no-jit` | run functions that only compute with numbers as native code (default), or interpret everything. See [JIT](../JIT.md) |
| `-dis:function` | print a function's bytecode, and whether the JIT compiles it (or why not) |

## Interactive REPL (`loki-cli` / `loki -repl`)

Running `loki-cli` with no script (or `loki-cli -i script.loki`, or `loki -repl`) launches a stateful, hot-reload-backed REPL with:
- Auto-printed expressions (including `T!` results), persistent `import`s, variables, `class`es, `struct`s, `enum`s, functions (with redefinition), multiline `{`/`(`/`[`/`` ` `` continuation, and Up/Down command history with cursor editing.
- Meta-commands: `:help`, `:vars`, `:funcs`, `:types`, `:imports`, `:source`, `:load <file>`, `:dis <fn>`, `:clear`, `:reset`, `:quit`.

Runner options go before the script path. Arguments after the script path (optionally separated by `--`) are passed to the script via `sys.args()` in [`loki:sys`](sys.md):

```text
loki [options] script.loki [-- script args...]
```
