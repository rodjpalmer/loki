# API — `loki-c` (Standalone Binary Compiler)

`loki-c` (`tools/loki-c`) compiles `.loki` scripts into standalone native executables with two modes:

1. **Full-Loki standalone binary (default):** Validates and bundles your script plus every imported local module and `std:`/`-collection:` file into a single self-contained executable (`LOKIBIN1` CRC32-verified trailer appended to `loki-cli` or `loki`). Zero `.loki` files or `std/` folder needed at runtime — supports **100% of Loki** (classes, structs, generics, `spawn`, `loki:data`, `loki:net`/`http`/`tls`, `loki:ui`, `loki:audio`, `sdl:g3d`, etc.).
2. **Direct native x86-64 binary (`-native`):** Compiles pure-compute Loki bytecode directly to x86-64 machine code via [`loki/asm`](asm.md) and emits a tiny (~1.5–4 KB) **zero-VM** standalone Windows PE64 `.exe` or Linux ELF64 binary.

Source: [`tools/loki-c/main.odin`](../../tools/loki-c/main.odin), [`tools/loki-c/native.odin`](../../tools/loki-c/native.odin), [`loki/bundle.odin`](../../loki/bundle.odin).

---

## Usage

```text
loki-c [options] script.loki
```

| Option | Description |
|---|---|
| `-o <path>` / `-o:<path>` | Output executable path (default: `<script>.exe` on Windows, `<script>` on POSIX) |
| `-gui` | Bundle with the full SDL3/audio/UI runtime stub (`loki.exe` / `loki`). Auto-detected automatically if the script imports `sdl:*`, `loki:audio`, `loki:ui_sdl`, calls `window_open*`, or defines `frame()` |
| `-stub:<path>` | Override the runtime stub executable path (standalone bundle mode) |
| `-collection:name=dir` | Add an import collection (`import "name:module";`) |
| `-native` | Compile directly to zero-VM x86-64 machine code via `loki/asm` |
| `-target:pe64\|elf64` | Output executable format for `-native` (default: `pe64` on Windows, `elf64` on POSIX) |
| `-emit-asm` | Print generated Intel-syntax x86-64 assembly (`-native` mode) |
| `-run` | Assemble and run `-native` output immediately in memory via W^X JIT |

---

## Examples

### Full-Loki standalone CLI / server binary (zero DLLs)
```sh
loki-c examples/hello/hello.loki -o hello.exe
./hello.exe
```
All command-line arguments passed to `./hello.exe` are forwarded directly to `sys.args()` in [`loki:sys`](sys.md) (no runner flags interfere with your app's own flags).

### Full-Loki standalone GUI / 3D / game binary
```sh
loki-c examples/ui/ui_demo.loki -o ui_demo.exe
```
`-gui` is auto-detected; place the SDL3 DLLs next to the output `.exe` on Windows (same as `loki.exe`).

### Direct native x86-64 zero-VM binary (`-native`)
```sh
loki-c -native math.loki -o math.exe              # tiny standalone Windows PE64 (~2 KB)
loki-c -native -target:elf64 math.loki -o math    # tiny standalone Linux ELF64
loki-c -native -emit-asm math.loki                # inspect generated x86-64 assembly
loki-c -native -run math.loki                     # compile & execute via W^X JIT
```

### Supported `-native` subset
- Scalar types: `int`/`i64`, `i8`, `i16`, `i32`, `u8`, `u16`, `u32`, `u64`, `float`/`f64`, `f32`, `bool`, `enum`, `rune`.
- Locals, writable globals (`section .data`), `__init`, recursion, cross-module calls, monomorphized scalar generics, `if`/`else`, `while`, `for` (including `lo..hi`), `switch`, `?:`, bitwise/shift/narrowing ops, SSE2 floating point (with IEEE-754 NaN-safe comparisons), `assert(cond)`, and pure math builtins (`sqrt`, `abs`, `min`, `max`, `clamp`, `sign`, `imin`, `imax`, `iabs`).
- `main()` returns `int`, `bool`, or `void`; its return value becomes the executable's process exit code (`0` for `void`).
- Scripts using heap/refcounted features (`string`, `class`, `slice`, `map`, `spawn`, `print`, `loki:*`/`sdl:*` modules) are diagnosed clearly in `-native` mode — simply omit `-native` to build a full-Loki standalone binary.
