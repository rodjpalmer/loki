# API — Runner

`loki.exe` runs any script. What the script defines decides how. Source of truth: [`tools/loki/main.odin`](../../tools/loki/main.odin).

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

A script without `frame` is a program: `main()` is called once. If it returns an `int`, that is the exit code.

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
| `-dis:function` | print a function's bytecode |

Options can go before or after the script.
