# API — `loki-tp` (Loki-to-Odin Transpiler)

`loki-tp` (`tools/loki-tp`) transpiles `.loki` scripts (plus all local and `std:`/`-collection:` imports) into a **single self-contained Odin source file** and compiles it to a native executable via `odin build` (LLVM).

- Uses Loki's real frontend (`loki.vm_load(..., run_init = false)`) for parsing, type checking, module loading, and `<T>` generic monomorphization.
- Runs forward CFG static type inference ([`analyze.odin`](../../tools/loki-tp/analyze.odin)) to emit **100% statically-typed Odin** (zero tagged `Value` boxing for concrete types) and a WebAssembly-style **Stackifier** pass ([`emit.odin`](../../tools/loki-tp/emit.odin)) to reconstruct native Odin labeled `for` loops and labeled blocks so LLVM optimizes and vectorizes hot loops cleanly.
- Generated `.odin` files depend only on Odin's `core:` library — no dependency on the `loki/` repo at compile or run time.

Source: [`tools/loki-tp/main.odin`](../../tools/loki-tp/main.odin), [`tools/loki-tp/analyze.odin`](../../tools/loki-tp/analyze.odin), [`tools/loki-tp/emit.odin`](../../tools/loki-tp/emit.odin), [`tools/loki-tp/runtime.odin`](../../tools/loki-tp/runtime.odin).

---

## Usage

```text
loki-tp [options] script.loki [-- script args...]
```

| Option | Description |
|---|---|
| `-o <path>` / `-o:<path>` | Output executable path (default: `<script>.exe` on Windows, `<script>` on POSIX), or `.odin` path with `-emit-odin` |
| `-emit-odin` | Emit the generated Odin source only (to stdout, or to `-o <path>`) without invoking `odin build` |
| `-keep-odin <path>` | Save the generated `.odin` source while also compiling the native binary |
| `-run` | Transpile, compile with Odin, and execute immediately (passing any trailing args to `sys.args()`) |
| `-O0` / `-O1` / `-O2` / `-O3` | Odin optimization level (`-o:none`, `-o:minimal`, `-o:size`, `-o:speed`; default: `-O3`) |
| `-debug` | Pass `-debug` to `odin build` |
| `-collection:name=dir` | Add an import collection (`import "name:module";`) |

---

## Examples

```sh
loki-tp examples/hello/hello.loki -o hello.exe        # transpile + compile with Odin (-o:speed)
loki-tp -run examples/hello/hello.loki                # transpile, compile, and run immediately
loki-tp -emit-odin bench/workloads/loops.loki         # inspect generated Odin source
loki-tp -keep-odin out.odin app.loki -o app.exe       # build exe and keep standalone out.odin
```

---

## Supported Feature Set

- **Types:** all sized scalars (`int`/`i64`, `i8`..`i32`, `u8`..`u64`, `float`/`f64`, `f32`), `bool`, `rune`, `enum` (with name formatting), `string` (UTF-8 + grapheme-safe slicing & iteration), `binary`, value `struct`s (`with { ... }`, `..base`, methods, structural `==`), reference `class`es (`null`, identity `==`, methods), fixed arrays `T[N]` (`[N]T`), dynamic slices `T[]` (shared views, `push`/`pop`/`remove`/`clear`/`clone`/`sort` including capturing comparators), insertion-ordered `map[K]V` (`for (k, v : m)`, `keys`/`values`/`remove`/`clear`/`clone`), `T!` results (`try`/`catch`/`defer`/`Error`), function values / bound methods / capturing closures, duck-typed `interface`s & `Any` (with automatic devirtualization when the concrete type is known, `is`, casts), and monomorphized `<T>` generics.
- **Built-ins & modules:** `print`, `format`, `assert`, `like`/`ilike` glob captures, full math prelude (`sqrt`, `sin`/`cos`/`tan`, `min`/`max`/`clamp`, `lerp`, `rand`, etc.), full UTF-8/grapheme `TEXT_PRELUDE`, `parse_int`/`parse_float`, `time`/`sleep`, `std:*` (`std:strings`, `std:vec2`, `std:timer`), `loki:io`, and `loki:sys` (`args`, `env`, `has_env`, `set_env`, `cwd`, `chdir`, `exit`).
- **Not supported by `loki-tp`** (use [`loki-c`](loki_c.md) bundle mode instead): `spawn`/`MessageQueue`, `from ... |> ...` query pipelines, `type_of` reflection, and host C/library modules (`sdl:*`, `loki:audio`, `loki:data`, `loki:net`/`http`, `loki:fs`, `loki:asm`, etc.).

---

## Speed and coverage

- [bench/latest.md](../../bench/latest.md): `loki-tp` timed against the JIT, `loki-c`, the interpreter and Python.
- [bench/features.md](../../bench/features.md): every tested feature, and the reason for those that don't work in `loki-tp` yet.
