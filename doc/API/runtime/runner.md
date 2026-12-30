# API — Runner

`loki` runs any script: games, tools, servers and tests, or an interactive prompt without one. `loki -bundle` makes [one file](fenrir.md) of a program, and [`loki-tp`](loki_tp.md) an executable. Source of truth: [`tools/loki/main.odin`](../../../tools/loki/main.odin), and [`loki/modules/`](../../../loki/modules/) for what scripts can import.

How to use it: [HOWTO — a window and the frame loop](../../HOWTO/window-and-loop.md).

## A Game

A script with `frame` is a game.

| Define | Notes |
|---|---|
| `bool frame(float dt)` | called every frame, with the seconds since the last one. Return `false` to end |
| `bool init()` or `bool! init()` | optional: called once, first. Return `false` or an error to stop there |
| `void tick()` | optional: called at a fixed rate, 60 times a second by default |
| `void shutdown()` | optional: called last |

The runner doesn't open a window: call `window_open` in `init`. Saving the script or a file it imports reloads the code while it runs, and globals keep their values.

## A Program

A script without `frame` is a program: `main()` is called once (may return `void`, `int`, `void!`, or `int!`). If it returns an `int`, that is the exit code; an unhandled `Error` prints the message and exits with code 1. A leading `#!` shebang line on line 1 is skipped automatically.

## Folders

`loki -init critter` makes a new one:

```text
critter/
    critter.loki     main() says hello. With -init -game: a window, and a square that the arrow keys move
    meta.toml        name, version, author and id
    assets/          empty, for the files that come with the program
```

- The name can be a path, such as `apps/critter`, or `.` for the folder you are in. The folder has to be new or empty, except for files like `.git`: nothing is overwritten.
- The last part of the path names the program, so it has to be a file name on every system: not `a:b` or `con`.
- `author` and the first half of `id` are your user name on this computer. Change them, if you want to, before you give the program away. Later `id` has to stay: with another one, its players lose what they saved.
- In a git repository, a `.gitignore` in the folder leaves out `state`, unless the repository already does.


`loki critter` runs the script of the folder `critter`, and `loki .` that of the folder you are in. That is

1. the script that `main` names in `critter/meta.toml`, or else
2. `critter/critter.loki`.

`loki -bundle` and [`loki-tp`](loki_tp.md) take a folder in the same way, and name what they make after it. `loki critter.fenrir` runs [a bundle](fenrir.md).

`meta.toml` is optional. It describes the program in [TOML](../sys/serial.md#lokitoml):

```toml
main = "scene.loki"     # only if the script isn't named after the folder
name = "3D scene"
version = "1.2"
```

| Key | |
|---|---|
| `main` | the script, in this folder or one below it |
| `id` | names the folder for the state of its [bundle](fenrir.md#making-one), such as `"rod.critter"` |
| `[bastion]` | what its bundle [asks the user for](fenrir.md#asking-for-more): the network, the clipboard... |
| `name`, `version`, `author` | texts. [`loki-tp`](loki_tp.md#assets-state-and-metatoml) puts them in the executable |
| `icon` | a PNG in this folder, such as `"icon.png"`, for the executable of `loki-tp` |

Other keys are free to use and do nothing.

Next to the script a program can have the folders `assets` and `state`, which [`loki:app`](../sys/app.md) finds wherever `loki` was started. Other paths in a script, apart from imports, start at the folder that `loki` was started in.

## Built-in Modules

Every script can import:
- Core modules (available in every VM): [`loki:io`](../sys/io.md), [`loki:json`, `loki:pack` & `loki:toml`](../sys/serial.md), [`loki:uuid`](../data/uuid.md), [`loki:tokens`](../data/tokens.md), [`loki:vector`](../media/vector.md), [`loki:math`](../data/math.md), [`loki:stats`](../data/stats.md), [`loki:texture`](../media/texture.md), [`loki:compress`](../data/compress.md), [`loki:encode`](../data/encode.md), [`loki:regex`](../data/regex.md), [`loki:argparse`](../sys/argparse.md).
- System modules: [`loki:app`](../sys/app.md) (assets and state), [`loki:asm`](asm.md) (x86-64 assembler, W^X JIT, ELF64/PE64), [`loki:csg`](../media/csg.md) (solids, `.map` levels), [`loki:sdf`](../media/sdf.md) (3D SDFs, Surface Nets & skinning), [`loki:fs`](../sys/fs.md) (local + zip/pak), [`loki:markdown`](../data/markdown.md), [`loki:net`](../net/net.md) (TCP + TLS 1.3), [`loki:http`](../net/http.md) (HTTP/HTTPS + WebSockets), [`loki:nats`](../net/nats.md), [`loki:redis`](../net/redis.md), [`loki:mqtt`](../net/mqtt.md), [`loki:sys`](../sys/sys.md), [`loki:term`](../sys/term.md), [`loki:vm`](vm.md) (scripts in their own VM), [`loki:time`](../sys/time.md), [`loki:ui` & `loki:ui_themes`](../media/ui.md), [`loki:themes`](../media/themes.md), [`loki:data`](../data/data.md), and the `std:` collection ([`std`](../std/core.md)).
- Graphics and sound, on SDL3: [`loki:audio`](../media/audio.md), [`loki:ui_sdl`](../media/ui.md), and `sdl:*` ([`sdl3`](../sdl/sdl3.md), [`sdl:audio`](../sdl/audio.md), [`sdl:gpu`](../sdl/gpu.md), [`sdl:g3d`](../sdl/g3d.md), [`sdl:effects`](../sdl/effects.md), [`sdl:textures`](../sdl/sdl3.md#generated-textures), [`sdl:input`](../sdl/input.md), [`sdl:gamepad`](../sdl/gamepad.md), [`sdl:desktop`](../sdl/desktop.md), [`sdl:files`](../sdl/files.md)).

### SDL3 is loaded when it is needed

A script gets SDL3, its global names (`window_open`, `draw_text`, `time`...) and the functions below only if it

- defines `frame()`,
- imports `sdl:*`, `loki:audio` or `loki:ui_sdl`, itself or through a module, or
- calls something that only SDL3 has.

Any other script runs without the SDL3 DLLs and may use those names for its own things. `time()`, `sleep(ms)` and `sdl_available()`, which says whether the script has SDL3, work either way. If a DLL is missing on Windows, a script that needs it stops before it starts, with a message. On Linux and macOS SDL3 has to be installed, unless the runner was built with `-define:LOKI_SDL=false`: then scripts can't use it.

## Functions

For games and other scripts with SDL3:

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
| `-bastion:strict`, `-bastion:root=DIR`, ... | limit what the script can do to the system: files only in one folder, chosen hosts, nothing else. See [the bastion](bastion.md) |
| `-bastion` | run a script or folder [as its bundle would](fenrir.md#trying-one): locked, and telling what was denied |
| `-state:DIR` | the folder for [`app.state`](../sys/app.md), instead of `state` next to the script |
| `-init` | make the [folder](#folders) of a new program, and don't run it. `-init -game`: one with a window |
| `-bundle` | make [`critter.fenrir`](fenrir.md) of the script or folder, and don't run it. `-o:FILE` names the file |
| `-associate` | Windows: open `.fenrir` files with this `loki` [on a double click](fenrir.md#with-a-double-click). `-associate:off` undoes it |
| `-ask` | ask again what [a bundle](fenrir.md#the-question), or a folder with `-bastion`, may do, instead of using the remembered answer |
| `-check` | compile only, and report errors. Runs no script code. With a `meta.toml`, also tells what the program uses [but doesn't ask for](fenrir.md#asking-for-more) |
| `-format` | [lay out](#layout) scripts, and run nothing. After it come files and folders; none means the folder you are in |
| `-format:check` | change nothing, but name the scripts that `-format` would change. Exit code `1` if there are any |
| `-test` | run all top-level `test "..." { ... }` blocks and exit (`0` if all pass, `1` if any fail) |
| `-i` / `-repl` | start the interactive Python-style Loki REPL (with a script, runs `main()` first and keeps all live state). Also what `loki` does without a script |
| `-jit` / `-no-jit` | run functions that only compute with numbers as native code (default), or interpret everything. See [JIT](../../JIT.md) |
| `-dis:function` | print a function's bytecode, and whether the JIT compiles it (or why not) |

## Layout

`loki -format` gives all scripts one layout:

```text
loki -format                    every .loki file in this folder and those below it
loki -format critter a.loki     that folder, and that file
loki -format:check std          only tells what would change, for a build server or before a commit
loki -format -                  from the standard input to the standard output, for editors
```

- Four spaces for each level. `{` stands behind what it belongs to, and `else` and `catch` behind the `}`.
- One space around operators and after commas, none inside `(` and `[`, and at most one empty line.
- What you lined up stays lined up: columns of fields, tables of numbers, comments behind the code.
- Where a long line is broken stays your choice, and so is `{ a }` or `{a}` in a literal.

It only changes the space between things, and moves a `{`, `else` or `catch` that has a line to itself. It then reads its own result and compares: if anything other than the layout differs, it reports that and leaves the file alone. Comments, line endings (`\n` or `\r\n`) and a `#!` line stay as they are. A script that has a syntax error in its texts or comments is left alone too. Folders that start with a `.` are skipped.

## Interactive REPL

Running `loki` with no script (or `loki -i script.loki`) starts a stateful, hot-reload-backed REPL with:
- Auto-printed expressions (including `T!` results), persistent `import`s, variables, `class`es, `struct`s, `enum`s, functions (with redefinition), multiline `{`/`(`/`[`/`` ` `` continuation, and Up/Down command history with cursor editing.
- Meta-commands: `:help`, `:vars`, `:funcs`, `:types`, `:imports`, `:source`, `:load <file>`, `:dis <function>`, `:clear`, `:reset`, `:quit`.

Runner options go before the script path. Arguments after the script path (optionally separated by `--`) are passed to the script via `sys.args()` in [`loki:sys`](../sys/sys.md):

```text
loki [options] [script.loki or folder [-- script args...]]
```
