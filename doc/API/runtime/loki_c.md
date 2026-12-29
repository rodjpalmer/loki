# API — `loki-c` (Standalone Binary Compiler)

`loki-c` (`tools/loki-c`) compiles `.loki` scripts into standalone executables, in one of two ways. Both take the whole language and every module, need no `.loki` files, `std/` folder or Loki where they run, and need no Odin or linker to build:

| | Bundle (default) | Machine code (`-native`) |
|---|---|---|
| What is in it | the runner, `loki`, and the scripts | the runner, and every function that can be reached as x86-64 code |
| How it runs | bytecode, and the [JIT](../../JIT.md) for functions that only compute with numbers | no bytecode: only machine code, and the runtime for memory and modules |
| Speed | that of `loki` | the same for pure arithmetic, and faster for everything else: see [the benchmarks](../../../bench/latest.md) |
| The source | is in it | isn't: only names, types and line numbers, for error messages |
| Runs on | every system that `loki` does | x86-64 |

For the fastest programs there is [`loki-tp`](loki_tp.md), which needs Odin to build them.

Source: [`tools/loki-c/main.odin`](../../../tools/loki-c/main.odin), [`tools/loki-c/native.odin`](../../../tools/loki-c/native.odin), [`loki/bundle.odin`](../../../loki/bundle.odin), [`loki/native.odin`](../../../loki/native.odin), [`loki/native_run.odin`](../../../loki/native_run.odin), [`loki/native_amd64.odin`](../../../loki/native_amd64.odin), [`loki/native_image.odin`](../../../loki/native_image.odin), [`loki/infer.odin`](../../../loki/infer.odin) and [`loki/jit.odin`](../../../loki/jit.odin).

---

## Usage

```text
loki-c [options] script.loki
```

| Option | Description |
|---|---|
| `-o <path>` / `-o:<path>` | Output executable path (default: `<script>.exe` on Windows, `<script>` on POSIX). Never overwrites the script or the runner |
| `-stub:<path>` | The runner to put in the executable (default: `loki` in the current folder, next to `loki-c`, one folder up, or in `bin/`) |
| `-collection:name=dir` | Add an import collection (`import "name:module";`) |
| `-native` | Compile to x86-64 machine code instead of bundling the scripts |
| `-test` | With `-native`: the executable runs the script's `test "..." { ... }` blocks, as `loki -test` does |
| `-target:pe64\|elf64` | With `-native`: build for Windows or Linux (default: this system). For another one, `-stub` must name that system's `loki`, of the same version, unless the script only computes with numbers |
| `-emit-asm` | With `-native`: print the machine code |
| `-run` | With `-native`: run `main()` right away, in memory. Without `-o` it writes no file |

Compiling runs no script code: global initialisers run when the executable starts.

---

## Examples

### A tool or server
```sh
loki-c examples/hello/hello.loki -o hello.exe
./hello.exe
```
All command-line arguments passed to `./hello.exe` are forwarded directly to `sys.args()` in [`loki:sys`](../sys/sys.md) (no runner flags interfere with your app's own flags).

### A game or other program with a window
```sh
loki-c examples/ui/ui_demo.loki -o ui_demo.exe
```
On Windows, put the SDL3 DLLs next to the executable, as for `loki.exe`. `loki-c` says "uses SDL3" when a script needs them; other executables need no DLLs.

### Machine code (`-native`)
```sh
loki-c -native examples/hello/hello.loki -o hello.exe
loki-c -native -test bench/tests/std.loki -o std_test.exe    # its test blocks
loki-c -native -run math.loki                                # compile and run, without a file
loki-c -native -target:elf64 -stub:linux/loki app.loki -o app
```

## How `-native` works

- **The program is the same.** It prints what `loki` prints, with the same error messages, tracebacks and exit codes. `main()`, `frame()` with the rest of the [game mode](runner.md), `spawn` and every module work.
- **Speed.** Numbers and bools are in registers; strings, arrays, maps and objects are the VM's own, with the same reference counting. Reading fields, elements and globals and calling functions is done by the machine code itself; the rest calls the runtime. Programs that mostly allocate gain the least.
- **Every function is compiled** that `main()`, `frame()`, a global or a test can reach. The host can't call others: it gets an error that says so.
- **Its own runner.** The executable only starts with the version of `loki` that was used as its stub. That is the one inside it, so this only matters when you give `-stub` yourself.
- **Recursion** may use 512 KB of the machine's stack and the VM's 64K values, which is usually deeper than the 1,024 calls that `loki` allows. Beyond that it is the same `call stack overflow` error.
- Files of a collection are named after it in tracebacks (`std/strings.loki`), and not by where they were on your computer.
- There is no hot reload, as there is no source.
- So far it has only been run on Windows. The code and the `elf64` output are meant for Linux as well, but that is untested, except for the tiny kind's file format.

### Tiny executables

A script that only uses numbers needs no runtime at all, and becomes an executable of 2 to 4 KB, written by [`loki/asm`](asm.md) for either system. `loki-c` does this by itself when it can:

- Types: `int`, `float`, `bool`, all sized numbers, enums and `rune`, as locals, parameters and globals.
- All control flow and operators, functions (also generic ones and those of other modules), `assert(cond)`, and `sqrt`, `abs`, `min`, `max`, `clamp`, `sign`, `imin`, `imax` and `iabs`.
- `main()` returns `int`, `bool` or `void`; the result is the exit code. There is no `print`, which needs the runtime, but `-run` shows the result.
- Runtime errors print the first line of what `loki` prints, without the calls that led there, and give exit code 1.

[What works where](../../../bench/features.md) lists the features and programs that are tested.

---

## Tests

`bench/tests/loki_c.sh [runner [loki-c]]` (part of `bench/tests/run.sh`) builds executables of all kinds, among them every test script with `-native -test`, and compares what they do with the runner. `bench/fuzz.py --native` does so with random programs.
