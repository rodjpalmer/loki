# API — `loki-c` (Standalone Executables)

`loki-c` (`tools/loki-c`) makes a standalone executable from a `.loki` script: a copy of the runner, `loki`, with the script and everything it imports appended. It takes the whole language and every module, needs no `.loki` files, `std/` folder or Loki where it runs, and needs no Odin or linker to build.

- It runs as with `loki`: bytecode, and the [JIT](../../JIT.md) for functions that only compute with numbers. So it is as fast as `loki`, not faster.
- The source is in the executable, where anybody can read it.
- It works on every system that `loki` does.

For machine code there is [`loki-tp`](loki_tp.md), by way of Odin: much faster programs, but building them needs Odin and takes some seconds.

Source: [`tools/loki-c/main.odin`](../../../tools/loki-c/main.odin) and [`loki/bundle.odin`](../../../loki/bundle.odin).

---

## Usage

```text
loki-c [options] script.loki
loki-c [options] folder           # its script, see the runner
```

For a [folder](runner.md#folders) the executable is called after the folder.

| Option | Description |
|---|---|
| `-o <path>` / `-o:<path>` | Output executable path (default: `<script>.exe` on Windows, `<script>` on POSIX, where that of a folder next to you goes inside it). Never overwrites the script or the runner |
| `-stub:<path>` | The runner to put in the executable (default: `loki` in the current folder, next to `loki-c`, one folder up, or in `bin/`) |
| `-collection:name=dir` | Add an import collection (`import "name:module";`) |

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

---

## Tests

`bench/tests/loki_c.sh [runner [loki-c]]` (part of `bench/tests/run.sh`) builds executables and compares what they do with the runner. [What works where](../../../bench/features.md) lists the features and programs that are tested.
