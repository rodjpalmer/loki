# API — `loki-tp` (Loki-to-Odin Transpiler)

`loki-tp` (`tools/loki-tp`) transpiles `.loki` scripts (plus all local and `std:`/`-collection:` imports) into a **single Odin source file** and compiles it to a native executable via `odin build` (LLVM). It handles the whole language and every module, programs with a window (`frame()`) included.

- Uses Loki's real frontend (`loki.vm_load(..., run_init = false)`) for parsing, type checking, module loading, and `<T>` generic monomorphization.
- Runs forward CFG static type inference ([`loki/infer.odin`](../../../loki/infer.odin)) to emit **100% statically-typed Odin** (zero tagged `Value` boxing for concrete types) and a WebAssembly-style **Stackifier** pass ([`emit.odin`](../../../tools/loki-tp/emit.odin)) to reconstruct native Odin labeled `for` loops and labeled blocks so LLVM optimizes and vectorizes hot loops cleanly.
- The script itself always becomes Odin code; no bytecode runs. A script that calls no native module functions gives a file that depends only on Odin's `core:` library. One that does (`loki:json`, `loki:fs`, `sdl:*`, ...) is linked with those of Loki's own packages it needs: see [Modules](#modules).

Source: [`tools/loki-tp/main.odin`](../../../tools/loki-tp/main.odin), [`loki/infer.odin`](../../../loki/infer.odin), [`tools/loki-tp/emit.odin`](../../../tools/loki-tp/emit.odin), [`tools/loki-tp/query.odin`](../../../tools/loki-tp/query.odin), [`tools/loki-tp/load.odin`](../../../tools/loki-tp/load.odin), [`tools/loki-tp/runtime.odin`](../../../tools/loki-tp/runtime.odin), and the runtime that is copied into programs, [`tools/loki-tp/rt/`](../../../tools/loki-tp/rt).

---

## Usage

```text
loki-tp [options] script.loki [-- script args...]
loki-tp [options] folder [-- script args...]      # its script, see runner.md
```

| Option | Description |
|---|---|
| `-o <path>` / `-o:<path>` | Output executable path (default: `<script>.exe` on Windows, `<script>` on POSIX), or `.odin` path with `-emit-odin` |
| `-emit-odin` | Emit the generated Odin source only (to stdout, or to `-o <path>`) without invoking `odin build` |
| `-keep-odin <path>` | Save the generated `.odin` source while also compiling the native binary |
| `-test` | Make a program that runs the script's `test "..." { ... }` blocks, with the output and exit code of `loki -test` |
| `-run` | Transpile, compile with Odin, and execute immediately (passing any trailing args to `sys.args()`) |
| `-O0` / `-O1` / `-O2` / `-O3` | Odin optimization level (`-o:none`, `-o:minimal`, `-o:size`, `-o:speed`; default: `-O3`) |
| `-debug` | Pass `-debug` to `odin build` |
| `-collection:name=dir` | Add an import collection (`import "name:module";`) |
| `-loki:<dir>` | Where Loki's source is: the directory that has `loki/` in it. Only needed for scripts that use native module functions, and only if it is neither next to `loki-tp`, nor one folder up, nor the current directory |

---

## Examples

```sh
loki-tp examples/lang/hello/hello.loki -o hello.exe        # transpile + compile with Odin (-o:speed)
loki-tp -run examples/lang/hello/hello.loki                # transpile, compile, and run immediately
loki-tp -emit-odin bench/workloads/loops.loki         # inspect generated Odin source
loki-tp -keep-odin out.odin app.loki -o app.exe       # build exe and keep standalone out.odin
```

---

## What a script can define

As in the runners: `main()` (an `int` is the exit code, an error is printed and gives 1), or `frame(float dt)` with optional `init()`, `tick()` and `shutdown()` for a program with a window. The window loop is that of [`loki`](runner.md), without its reloading: a runtime error ends the program. With `-test`, only the test blocks run.

Everything in the language works, and [bench/features.md](../../../bench/features.md) tests it. Some things are different underneath:

- **Types:** a value whose type is known is a plain Odin value: `int` is an `i64`, a `struct` is a struct, a `T[]` holds the elements themselves. Interfaces and `Any` are a type number and a pointer, and calls through them are direct when the concrete type is known.
- **Queries and comprehensions** (`from ... |> ...`, `[x for x in xs]`) become loops. Queries on tables of `loki:data` go to that module.
- **Runtime errors** say the same as in the runners, with file, line and function (`app.loki:5: in half(): runtime error: integer division by zero`), and end the program with exit code 1. The "called from" lines of the runners are missing.
- **`==` on two `Any`** compares the type and the value, so equal strings are equal. The VM compares the references there: equal strings may differ, and `0` equals `false`.
- **`spawn`** starts a thread with its own memory. What goes through a `MessageQueue` is copied, and every spawned function has its own globals, as in the VM.

## Assets, state and `meta.toml`

```sh
loki-tp critter        # critter.exe, with critter/assets in it
```

`loki-tp` reads the folder of the script, whether you give it the folder or the script that belongs to it:

| | |
|---|---|
| `assets` | are packed into the executable, and [`app.assets`](../sys/app.md) reads them from there. Only if the program, or a module it imports, uses `loki:app` |
| `state` | is never packed. The program keeps it in the folder that the system has for this user, such as `%LOCALAPPDATA%\loki\ID\state`, as [a bundle](fenrir.md) does. If there is a folder `state` next to the executable, it uses that one: for a program on a USB stick. Put a copy of what is in `assets/skeleton` there, as only a state that the program makes itself begins with that. `ID` is `id` in `meta.toml`, or the name of the program. A program made with `-test` always uses `state` next to it |
| `name`, `version`, `author` | show in the properties of the executable. Windows only |
| `icon` | a PNG in the folder, best 256x256 or more and square: the icon of the executable and its window. Windows only |

A bundle and an executable share the state of an `id`: a player who changes from one to the other keeps the saved games.

- Unlike a bundle, an executable isn't locked: `app.system` is the whole computer, and `[bastion]` in `meta.toml` does nothing.
- With `-emit-odin -o critter.odin` the assets are in `critter.assets.zip` beside it, which the Odin compiler reads. Without `-o` there is no place for them.
- **DLLs** (Windows): a program that uses SDL3 gets `SDL3.dll`, `SDL3_image.dll` and `SDL3_ttf.dll` next to it, and those for WebP, TIFF and AVIF if there are such pictures in `assets`. `loki-tp` lists them. Give them away together with the executable, or it doesn't start.
- **The console** (Windows): a program with `frame()` that is started with a double click closes its console window, and shows a runtime error in a message box. Started from a terminal, it prints there as always.

## Memory

Memory is freed by a garbage collector instead of reference counts. Each thread has its own heap and collects after 64 MB of new objects, or as much as is in use if that is more. `collect()` does it at once and returns how many blocks were freed, not only those in cycles. The stack is searched conservatively: something that looks like a pointer keeps an object alive. With `-O0`, variables that are no longer used stay on the stack, so `collect()` may find less there.

## Modules

Native functions of modules are written for the VM's values. A program that calls some contains:

- the Loki packages it needs, and only those (a script that uses only `loki:json` has no networking in it), compiled from Loki's source, so `loki-tp` has to find that (`-loki:<dir>`);
- its own source and its imports, which are loaded at startup for their types. Paths in it are relative to the script: no directory names of your computer.

Each call converts the arguments, with all they refer to, and copies back what the function changed. That is slower than the call in the VM for large data, so pass a `binary` rather than a big `T[]` of objects in hot loops. `loki:io`, `loki:sys`, `time`, `sleep`, the math and the text functions need none of this.

Programs that use `sdl:*`, `loki:audio` or `frame()` need the SDL3 libraries next to them (Windows, where `loki-tp` puts them there) or installed, like `loki`. On Linux and macOS `loki-tp` itself does too, as it knows those modules; on Windows it runs without them. A `-O3` build with modules takes some 15 seconds; use `-O1` while trying things (about 3).

---

## Speed and coverage

- [bench/latest.md](../../../bench/latest.md): `loki-tp` timed against the JIT, the interpreter and Python.
- [bench/features.md](../../../bench/features.md): every tested feature.

## Tests

`bench/tests/loki_tp.sh [runner [loki-tp]]` (part of `bench/tests/run.sh`) builds programs and compares them with the runner: `bench/tests/loki_tp/semantics.loki` for the details that are easy to get wrong, and the test blocks of every `bench/tests/*.loki`. The runtime is an ordinary Odin package: `odin check tools/loki-tp/rt -no-entry-point`.
