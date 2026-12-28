# Loki language: design and handover

Updated Dec 28, 2026 · @rod

## Overview and how to resume

Loki is a small, statically typed, C-syntax scripting language for games, written in Odin, with an SDL3 library (2D, 3D on SDL\_GPU, input, gamepads, audio, desktop, files), a dynamic music engine and synthesizer, a pluggable widget library (`loki:ui`), an x86-64 assembler/JIT library (`loki:asm`), an automatic x86-64 numeric VM JIT (`loki/jit.odin`), a module system, two standalone runners (`loki.exe`, and `loki-cli.exe` without SDL3), and a standalone binary compiler (`loki-c.exe`). The project is about 41,900 lines of Odin and 7,400 of Loki. The early versions were written without an Odin compiler; it is now built and tested directly on the user's machine.

**Where things stand:**

- **Compiled and verified on Windows (Odin + SDL 3.4):** `build.bat` builds `loki.exe`, `loki-cli.exe`, and `loki-c.exe` (`-o:speed`) cleanly with zero errors/warnings. The core language (including lightweight compile-time monomorphized generics `<T>` / `<A, B>` for `class`, `struct`, `interface`, functions, and methods with type inference, full sized scalars `i8`..`i64`/`u8`..`u64`/`f32`/`f64`, fixed-size value arrays `T[N]` embeddable inline in POD structs, `class` reference types vs value-type `struct`s with automatic ≤ 8B zero-alloc inline packing, > 8B flat POD byte buffers, contiguous byte-backed POD/narrow-scalar slices, `sizeof()`/`binary()`/`from_bytes()`, structural `==`, map-key support, `with { ... }` / `..base` copy-update sugar, slice/array casts `T[](x)`/`T[N](x)`, `T!` results, `try`/`catch`, `const`, `defer`, trailing default parameter values, `?.`/`??` null-safety, smart `is` binding, type `switch`, `@tag` field annotations, `test "..." { ... }` blocks, `|>` pipes, comprehensions, `from ... |> ...` query pipelines, `format`, `assert`, `sort`, raw strings, `0b` literals, range loops, `switch!`, compiler warnings, full call-stack tracebacks, and the automatic x86-64 numeric VM JIT in `loki/jit.odin`), the regression suite (`tests/*.loki`, 7 files / 36 tests via `tests/run.sh`), the benchmark & JIT fuzz suite (`bench/`), all headless examples (`hello`, `files`, `saving`, `types`, `chat`, `data_demo`, `cli_demo`, `asm/jit_demo`), and all zero-DLL libraries (`loki:asm`, `loki:data`, `loki:markdown`, `loki:ui`/`loki:ui_themes`, `loki:uuid`, `loki:math`, `loki:compress`, `loki:encode`, `loki:regex`, `loki:argparse`, `loki:term`, `loki:time`, `loki:fs` local + zip/pak, `loki:net` TCP+TLS 1.3, `loki:http`+WebSockets, `loki:nats`, `loki:redis`, `loki:mqtt`, `loki:sys`) compile and run cleanly on both `loki.exe` and zero-DLL `loki-cli.exe`. Every runner example in `examples/` passes `.\loki.exe -check`, and `loki-c.exe` builds both full-Loki standalone executables and `-native` x86-64 PE64/ELF64 binaries.
- **Written and compile-checked, awaiting interactive GPU/audio verification by the user:** `examples/3d/scene.loki` and `g3d.load_gltf` / `load_gltf_mesh` (`vendor:cgltf`) on a real GPU, `examples/synth/song.loki` live audio playback, OGG Vorbis audio playback (`vendor:stb/vorbis` in `sdl:audio`), and the Lode Runner fix for false "caught" deaths.
- **Companion design docs in repo root:** [Loki language todo.md](Loki%20language%20todo.md), [Loki language data.md](Loki%20language%20data.md), and [Loki language assembler.md](Loki%20language%20assembler.md). Full API reference lives in `doc/API/`, plus [doc/JIT.md](doc/JIT.md) and [bench/README.md](bench/README.md).

**To resume in a new session:**

1. Work directly in the repository, `C:\Users\bwarf\Code\loki` (Windows, PowerShell). Read this doc and `README.md` (the user-facing reference, about 1,250 lines), then the `doc/API` pages and source files the task needs.
2. Odin is on the PATH, so build and test changes here. `build.bat` builds `loki.exe`, `loki-cli.exe`, `loki-c.exe`, and `loki-tp.exe` at the repository root. To leave those alone, build to another folder: `odin build tools/loki-cli -o:speed -out:<dir>\loki-cli.exe` (about half a minute). A `loki.exe` built elsewhere needs the repository root on the PATH, for the SDL3 DLLs.
3. Check changes with `tests/run.sh` (runs all `tests/*.loki` with `-jit` and `-no-jit`), `loki -check` on every example, and `loki-cli` on the headless ones (`hello`, `files`, `saving`, `types`, `chat`, `data`, `cli`, `asm`). These are independent, so run them in parallel.
4. Windows, GPU output and live sound need the user to look and listen. `audio.set_offline(true)` with `render_offline` tests the synth without a sound device.
5. `uv` is available on the machine for running `bench/run.py` and `bench/fuzz.py` (see `bench/README.md`); Git Bash also has Perl.

## Repository layout

```
loki/                  package loki: the language
  lexer.odin           tokens, keywords, UTF-8, raw strings, 0b literals, shebang
  parser.odin          fat-node AST, typed tables, |> pipes, queries, comprehensions
  program.odin         Op enum, Func, Program, type tables, Query_Plan table
  compiler.odin        type checker + bytecode emitter (single pass)
  query.odin           Query_Plan IR + in-memory slice query execution engine
  query_compile.odin   query pipeline & QExpr compiler (slices + SQL/columnar backends)
  jit.odin             automatic x86-64 numeric VM JIT compiler (see doc/JIT.md)
  vm.odin              stack VM, full stack tracebacks, format, assert, sort, queries
  value.odin           values, refcounting, cycle collector, formatting
  reflect.odin         Type / TypeField runtime reflection
  io.odin              loki:io (BinaryIO, StringIO, MemoryIO)
  serial.odin          loki:json and loki:pack (cross-platform)
  uuid.odin            loki:uuid (v4, v7, parse/format)
  math_mod.odin        loki:math (OpenSimplex2, ridged/billow/warp, Worley, tileable, noise_grid2, Ease, Rng)
  compress.odin        loki:compress (LZ4, zlib, gzip)
  encode.odin          loki:encode (base64, hex, CSV, INI, CRC32, FNV64, SHA256, BLAKE2b)
  regex.odin           loki:regex (core:text/regex with cached compilation)
  argparse.odin        loki:argparse (Python-style CLI argument parser, pure Loki)
  map.odin             ordered hash maps
  match.odin           like/ilike glob matching per grapheme
  text.odin            grapheme helpers, TEXT_PRELUDE
  spawn.odin           spawn, worker threads, MessageQueue, message encoding
  module.odin          import: loader, paths, collections, in-memory modules
  bundle.odin          LOKIBIN1 self-extracting standalone executable bundle format (with bundle_windows.odin)
  api.odin             host API, PRELUDE (Error/ErrorKind, math, rand_seed), hot reload
  asm/                 package loki_asm: loki:asm (x86-64 assembler, 8/16/32/64-bit + SIB + SSE2, W^X JIT with Win64/SysV ABI, ELF64/PE64)
    asm.odin encoder.odin parser.odin jit.odin jit_windows.odin jit_posix.odin binary.odin
  data/                package loki_data: loki:data (SQLite dynlib + ClickHouse/Arrow columnar)
    data.odin sqlite.odin column.odin
  fs/                  package loki_fs: loki:fs (Path/File interfaces, local + zip/pak providers)
    fs.odin zip.odin
  net/                 package loki_net: loki:net (TCP+TLS 1.3), loki:http (+WebSockets), loki:nats, loki:redis, loki:mqtt
    net.odin net_windows.odin net_posix.odin http.odin nats.odin redis.odin mqtt.odin
  repl/repl.odin       package loki_repl: interactive Python-style REPL (hot-reload backed)
  sys/sys.odin         package loki_sys: loki:sys (args, env, cwd, stdio BinaryIO, exec)
  term/                package loki_term: loki:term (ANSI colors, TUI widgets, raw keys)
    term.odin term_windows.odin term_posix.odin
  time/                package loki_time: loki:time (Date/Time/DateTime/TimeSpan/TZ + OS locales)
    time.odin locale_windows.odin locale_posix.odin
  sdl3/                package loki_sdl3 (2D + vector/clip/canvas, 3D GPU + 2D overlay + glTF, OGG/WAV audio, input, desktop, files)
    sdl3.odin core.odin ui2d.odin input.odin gamepad.odin audio.odin
    desktop.odin files.odin gpu.odin g3d.odin gltf.odin
    shaders/mesh.vert|frag (+ .spv, embedded with #load)
  markdown/markdown.odin package loki_markdown: loki:markdown (vendor:commonmark AST, HTML/XML/LaTeX/man/plain/ANSI)
  ui/                  package loki_ui: loki:ui, loki:ui_themes, loki:ui_sdl (pluggable immediate-mode widgets, GTK/microui layouts, separate Painter draw plugins, 2D/Canvas/GPU renderers)
    ui.odin ui.loki ui_themes.loki ui_sdl.loki
  audio/               package loki_audio: loki:audio (dynamic music handler, WAV/OGG loops, SMF/snippet MIDI, unlimited 3-osc analog synth)
    synth.odin dsp.odin sample.odin midi.odin music.odin
std/                   std collection: strings.loki vec2.loki timer.loki
tools/loki/main.odin   full runner (loki.exe) with SDL3, synth, clock, -test, script args, embedded bundle boot
tools/loki-cli/main.odin headless zero-DLL runner (loki-cli.exe) for CLI/servers/tests, embedded bundle boot
tools/loki-c/          standalone binary compiler (loki-c.exe): full-Loki executables + -native x86-64 AOT (PE64/ELF64)
tools/loki-tp/         Loki-to-Odin transpiler & LLVM native compiler (loki-tp.exe; see doc/API/loki_tp.md); rt/ is its runtime
tools/shaders/         compile.bat / compile.sh (GLSL -> SPIR-V), README
tools/vscode-loki/     VS Code extension (grammar, icons, snippets), 0.3.2 vsix
doc/API/ & doc/HOWTO/  API references and guides (plus doc/JIT.md)
tests/                 regression test suites (tests/run.sh runs all with -jit and -no-jit, and loki_c.sh and loki_tp.sh)
bench/                 JIT vs bundle vs native vs interpreter vs Python benchmarks & JIT fuzzer
examples/              demo, hello, sdl, loderunner, 3d, synth, ui, asm, noise_fly, files, saving, types, chat, cli, data, mqtt_data
build.bat / build.sh   build loki, loki-cli and loki-c; build.bat copies SDL3 DLLs via `odin root`
README.md              user-facing reference
Loki language *.md     handover, todo, data, and assembler design documents
```

Largest files, in lines: `compiler.odin` (4,500), `data/column.odin` (2,130), `audio/synth.odin` (1,960), `parser.odin` (1,850), `vm.odin` (1,770), `value.odin` (1,480), `data/sqlite.odin` (1,360), `api.odin` (1,350), `serial.odin` (1,260), `query_compile.odin` (1,050), `sdl3/gpu.odin` (990).

## The language

Loki is statically typed with C syntax; the README’s Language section is the full reference. The points below are the ones a new session needs to get right.

**Types.** `int` (`i64`), `i8`, `i16`, `i32`, `u8`, `u16`, `u32`, `u64`, `float` (`f64`), `f32`, `bool`, `string` (immutable UTF-8 view; raw multiline `` `...` `` strings supported), `binary` (immutable byte view), `rune` (code point), `T[]` (refcounted array behind a view; contiguous raw byte storage `Array_Obj.raw` for POD `struct`s, POD `T[N]`, and narrow/unsigned scalars), `T[N]` (fixed-size value array — e.g. `f32[4]`, `u8[16]`, `f32[4][4]`; embeds inline in POD `struct`s, packs inline in `Value` when ≤ 8B, flat CoW `Pod_Obj` when > 8B, CoW `Struct_Obj` for non-POD elements; never `null`, structural `==`/`!=`, map-key eligible, `a[lo:hi]` produces a `T[]` slice), `map[K]V` (insertion-ordered; keys include `int`/`i8`..`u64`, `float`/`f32`, `enum`, `rune`, `bool`, `string`, `binary`, and comparable value `struct`s / `T[N]`), `class` (heap reference, default `null`, identity `==`, mutable methods, recursive fields allowed), `struct` (value type: **≤ 8B pure-POD structs pack 100% inline in `Value`** with zero heap allocs, **> 8B pure-POD structs use flat CoW `Pod_Obj` byte buffers**, structs with ref fields use CoW `Struct_Obj`; never `null`, zero-initialized default, structural `==`/`!=`, read-only `this` in methods, no recursive self-containment, `expr with { field = val }` and `Type{ ..base, field = val }` copy-update sugar, `sizeof(T)`, `binary(pod_or_slice)`, `from_bytes(type_of(T), bin)`), `interface` (duck-typed, default `null`), `MessageQueue`, `Any`, `Type` (a type as a value; `TypeKind` distinguishes `.Class`, `.Struct`, and `.Array`; `Type.size` / `Type.len` / `Type.from_bytes`), `T!` (result type: `T` or `Error`, handled with `try`/`catch`), parameterized table types (`data.Table<T>`, `data.ColumnTable<T>`, `data.Batch<T>`), `void`, plus `enum`, `typedef` and function types `fn(int, float) -> bool`. Binary integer literals (`0b1010_0101`), hex (`0xFF`), and full 64-bit unsigned literals (`0xFFFFFFFFFFFFFFFF`) are supported. Untyped literals adapt and range-check to any sized scalar; only `int` converts to `float` implicitly; everything else uses explicit casts (`i8(x)`..`u64(x)`, `f32(x)`, `f64(x)`, `int(x)`, `float(x)`, `bool(x)`, `string(x)`, `binary(x)`, `T[](x)`, `T[N](x)`).

**Built-ins & query language.** `format(tmpl, ...)` (`{}`/`{:.2f}`/`{:X}` and `%s`/`%d`/`%f`/`%x`/`%v`), `assert(cond[, msg])`, `sort(slice[, cmp])` (stable in-place merge sort), `const float PI`/`TAU`, `asin`/`acos`/`log`/`log2`/`log10`/`exp`/`sign`/`move_toward`/`remap`/`wrap`/`is_nan`/`is_inf`, `rand_seed(int)`. Trailing default parameter values on functions and methods (`void f(int a, int b = 10)`), struct field tags (`@skip`, `@rename("...")`, `@range(...)` exposed on `TypeField` and honored by `loki:json`/`loki:pack`), null-safety operators (`?.` field/method short-circuit, `??` null coalescing), and top-level `test "name" { ... }` blocks (returning `void!`, run via `loki -test`). Left-to-right `|>` function pipes, `[expr for x in xs if cond]` list comprehensions, and unified `from ... |> ...` query pipelines (`where`, `[left] join`, `derive`, `group`/`aggregate`/`bucket`, `distinct`, `order`, `skip`/`take`, `select`, `union`/`intersect`/`except`, `to_batch`) over slices, SQLite tables, and columnar tables/batches. Runtime errors include full call-stack tracebacks.

**Enums, interfaces, and switch.** `enum Mode { Title, Playing }` with `.Member` shorthand where the type is known. `switch` has no fallthrough, comma lists (`case .Z, .Q:`), ranges, guards, `like`/`ilike` glob patterns with zero-copy captures (`case like "give * to *" (item, who):`, matched per grapheme), and **type cases** on `interface` and `Any` (`case Orc o:` / `case Slime s if s.size > 3:` / `case Ghost:`). `if (e is Orc o)` binds `o` in the `then` branch. `switch! (enum_val)` enforces compile-time exhaustiveness when there is no `default:`. `continue` inside a switch inside a loop continues the loop.

**Statements.** `const` declarations (read-only globals & locals; `const` globals re-run their initializer on hot reload), `defer` (LIFO cleanup on block exit, `return` after capturing return value, `try` error propagation, `break`, and `continue`), `if/else`, `while`, `for (;;)`, `for (int i : lo..hi)` (half-open range), `for (T x : seq)`, `for (int i, T x : seq)`, `for (K k, V v : map)`, `for (string ch : s)` (graphemes), `for (rune r : s)` (code points). Assignments and `++` are statements, not expressions. C operator precedence plus `?.`, `??`, `is`, `like`, `ilike`, `|>`.

**Reserved words:** class struct interface extern null if else catch while for return break continue true false auto this is make enum switch case default map fn typedef spawn import try const defer. Using one as a name gives “‘X’ is a reserved word”. (Contextual keywords: `with` before `{`, query stage words, `like`/`ilike`, and top-level `test "..." { ... }` so existing variable names like `with`, `from`, `order`, and `test` keep working.)

**Names a host or library adds** (preludes) are global and can’t be redeclared: the error says which library declared it. Module names (`gpu.`, `synth.`) are behind their prefix.

## Implementation

Source goes through four stages: lexer, parser (fat-node AST), a single-pass type checker that emits bytecode, and a stack VM. All of a program’s memory (AST, types, bytecode, constants) lives in one arena, freed with the program.

*Diagram: Scripts compile once to bytecode; hosts add natives and modules (compile pipeline · 6 stages, host inputs)*

The host feeds preludes and in-memory modules to the parser and binds natives the VM calls; libraries (`loki_sdl3`, `loki_audio`) are hosts’ helpers that do both.

**Build** (`api.odin: build_program`, run inside `build_program_in_arena`): tokenize the preludes (`PRELUDE` math/string natives, `TEXT_PRELUDE`, each `vm_add_prelude` library), load the main script and its imports through `module.odin` (dependencies first), collect every declared type name, parse preludes then modules with `parse_module`, register prelude type names in `prog.prelude_names`, then `compile_program`.

**Compiler passes** (`compiler.odin: compile_program`): types (with `Type.is_value` separating `struct` vs `class`), enums, typedefs; fields (plus recursive value-struct cycle check and POD/fixed-array layout computation) and methods; functions and externs (each extern binds a native: first by its qualified name, then by its plain name); globals into `__init` in order; then function bodies (lambdas compile where they appear). Lvalue kinds: Local, Global, Field, Iface\_Field, Index, Index\_Local, Map\_Index, Value\_Field, Value\_Index (recursive CoW write-back for value struct fields and fixed array elements).

**Bytecode.** Fixed 12-byte instructions, `Instr{op: u8, a: i32, b: i32}`, about 145 opcodes in `program.odin` (including zero-refcount primitive local/const/inc, direct local-slice index fast paths, unsigned/narrow scalar ops `Div_U`/`Mod_U`/`Shr_U`/`Lt_U`..`Ge_U`/`U2F`/`F2U`/`Narrow`, value-struct `Set_Val_Field`/`Copy_Struct`/`Eq_Val`/`Ne_Val`, and fixed-array `Make_Fixed_Array`/`Set_Val_Index`/`Fixed_To_Slice`). Names and types are resolved at compile time; only interface dispatch looks things up at runtime. The VM dispatch loop uses targeted `#no_bounds_check` on internal code/stack indexing while keeping all script-level bounds and null checks intact.

**VM** (`vm.odin`). 64K-value stack, 1,024 frames (each can carry a closure), `execute`, `invoke`, `call_native` (refuses non-thread-safe natives on worker VMs), `unwind` on errors. Context allocator inside calls is the VM’s.

**Numeric JIT** (`jit.odin`, see [doc/JIT.md](doc/JIT.md)). On x86-64, pure-compute functions operating only on `int`, `float`, `bool`, sized scalars (`i8`..`u64`, `f32`), `rune`, enums, scalar global reads, `sqrt`/`abs`, and other JIT-eligible functions are compiled transparently to native machine code (enabled by default, toggled via `-jit` / `-no-jit` or `vm.use_jit`). Divide-by-zero, failed `assert`, or deep recursion falls back to the interpreter so errors and tracebacks match identically. Separate from the script-facing [`loki:asm`](doc/API/asm.md) package.

**Values** (`value.odin`). Tagged: Nil, Int, UInt, Float, Bool, Str, Slice, Struct, Packed (inline ≤ 8B POD struct), Pod (> 8B flat POD byte struct), Map, Func, Queue, Bin, Type, Err. A `binary` (Bin) uses a `Str_Obj` like a string, so `binary(s)` and `string(b)` only change the tag (`To_Bin`, `To_Str`, which checks UTF-8); `To_Bin` also extracts raw little-endian bytes from `.Packed`, `.Pod`, and packed `Array_Obj.raw` slices. Heap objects (`Str_Obj`, `Array_Obj`, `Struct_Obj`, `Pod_Obj`, `Map_Obj`, `Func_Obj`, `Queue_Obj`) share a header: `rc`, `kind`, `color`, `buffered`. `rc < 0` means immortal (string constants, plain function references).

**Types as values** (`reflect.odin`). A `Type` value (kind Type) is a bare `^Type` into the program, not refcounted: workers get its index, hot reload re-points it by name. The compiler maps `t.name` / `t.field(x)` to the natives `__type_name` / `__type_field`, so adding a member means adding a native there. `type_of` uses the static type unless it is an interface. `Own_Slice` gives an empty slice an array when it becomes an interface value, so it keeps its element type. Enums and runes are untagged ints at runtime, so an `Any` can't tell them from `int`.

**Memory.** Refcounting everywhere, freed at once; a synchronous Bacon-Rajan trial-deletion cycle collector over candidates only, run between top-level calls past 10,000 candidates, on `vm_collect`, or by the script’s `collect()`. The collector state is thread-local (`current_gc`).

**Maps** (`map.odin`): open addressing, insertion-ordered, flat key/value array, rebuild on growth; `has`, `get(k, default)`, `remove`, `clear`, `keys`, `values`.

**Matching** (`match.odin`): glob per grapheme (`*`, `?`, classes), case folding for `ilike`, captures as zero-copy views.

## Modules and imports

Every file is a module named after its file stem; `import` makes another file’s names available behind that name, and declarations inside a module are stored qualified as `key.name`.

```c
import "enemies";            // ./enemies.loki next to this file -> enemies.spawn()
import pf "ai/pathfinding";  // alias pf
import "std:vec2";           // collection std -> vec2.Vec2, vec2.of()
import "sdl:gpu";            // in-memory module registered by loki_sdl3
```

**Rules.**

- Inside a module its own names need no prefix. A module sees its own names, built-in types and preludes, never the importing file’s names. The main script’s key is `""`, so its names are unqualified.
- Paths are relative to the importing file; `.loki` is appended. A file loads once (deduped by normalised path); cycles are allowed (all modules compile together); global initialisers run dependencies first (DFS post-order).
- A key clash between two files gets a suffix (`util_2`). A stem that isn’t an identifier, or is a reserved word, needs an explicit alias. A local, field, global or function with the alias’s name hides the module in that scope.
- `extern` in a module is qualified too (`physics.raycast`); the native is looked up by qualified name first, then plain name. `Func_Decl.native` keeps the plain name.
- Hosts call module functions and make module types by qualified name: `vm_call(vm, "enemies.spawn")`, `vm_new_struct(vm, "vec2.Vec2")`.

**Collections.** `vm_add_collection(vm, "std", "std")`; then `import "std:x"` loads `std/x.loki`. The runner finds `std` in `./std`, next to the exe, or one folder up; `-collection:name=dir` adds more.

**In-memory modules.** `vm_add_module(vm, "sdl:gpu", source)` registers a module held in memory, imported like a collection file. Its key (`gpu`) is reserved before loading, so a user file of the same name becomes `gpu_2` and natives can always build `gpu.Target`. Inside an in-memory module, `import "gpu"` means the same collection (`sdl:gpu`). They’re excluded from `vm_source_files` (nothing to watch).

**Implementation.** `module.odin`: `Module{key, path, dir, source, toks, aliases, is_prelude, virtual, state}`, the `Loader` (DFS, `resolve_import`, `virtual_key`), own path helpers (no `core:os` paths), `collect_type_names`, and `default_read_file` using `core:c/libc` because `core:os` changed its API between Odin versions; hosts may replace `vm.read_file`. The parser resolves `alias.Type` and bare type names to full names (`type_full`, `qualified_type_at`, `type_name_len`); the compiler resolves values with `find_func` / `find_global` / `find_type` (own module first, then `prelude_names`) and `module_key` for `alias.x`.

**Std collection** (`std/`): `strings` (repeat, pad\_left/right, pad\_int, starts\_with, ends\_with, contains, find\_from, trim, split, join, replace), `vec2` (Vec2 with add/sub/scale/dot/length/angle/normalized/str; of, zero, from\_angle, distance, lerp), `timer` (Timer with tick/reset/progress/remaining; every, after).

## Concurrency, text and hot reload

**spawn and MessageQueue** (`spawn.odin`). `spawn(worker, state)` forks a function with signature `(MessageQueue io, Any state)` onto its own OS thread with its own VM; globals are fork-copied. A `MessageQueue` is one end of a channel (mutex + condition variable, refs per side). Messages are serialised with object ids so sharing and cycles survive, and each message starts with a program pointer; `decode_and_free` rejects messages from a different program (after hot reload). Programs are refcounted (`program_retain` / `program_release`) so workers keep theirs alive. Natives carry a `thread_safe` flag; `call_native` refuses unsafe ones on workers. All SDL window/draw/input/sound natives are main-thread only (`bind_main`); `time`, `sleep`, `sdl:files` and pure helpers are thread-safe.

**Text** (`text.odin`, lexer). Strings are UTF-8 the way Odin does it. Source is validated as UTF-8; escapes `\x`, `\u`, `\U` and rune literals. `s.len` and `s[i]` are bytes; a “character” is a grapheme cluster (`utf8.decode_grapheme_iterate`). Slicing checks boundaries, so emoji and combining marks can’t be cut in half. `TEXT_PRELUDE`: `char_count`, `chars`, `char_at`, `substr`, `truncate`, `reverse`, `text_width`, `is_char_boundary`. `like` matching is per grapheme. Rendering uses SDL3\_ttf with HarfBuzz and fallback fonts.

**Hot reload.** `vm_load(vm, source, file, keep_globals)` builds a new program; on success globals migrate by name and type (`migrate_value`, `remap_type`), function references are remapped by name (`func_ref_in`), and the old program is released when no worker holds it. A program that fails to compile leaves the running one untouched. The runner and `examples/sdl` reload when any file in `vm_source_files` changes; after a runtime error the runner pauses (window stays responsive) until a file is fixed and saved.

## Host API

A host creates a VM, binds natives and libraries, loads a script, and calls into it; everything is in `api.odin`, `module.odin` and `spawn.odin`.

```odin
vm := loki.vm_create()                 // registers stdlib + text natives
defer loki.vm_destroy(vm)              // releases, collects, joins workers
loki.vm_bind(vm, "draw_text", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { ... }, thread_safe = false)
loki.vm_add_prelude(vm, "mylib", MYLIB_DECLS)   // global declarations
loki.vm_add_module(vm, "mylib:physics", SRC)    // or a namespaced module
loki.vm_add_collection(vm, "std", "std")
if !loki.vm_load(vm, source, "game.loki") do fmt.eprintln(loki.vm_error(vm))
r, ok := loki.vm_call(vm, "update", loki.float_value(dt))
```

| Group | Procs |
| --- | --- |
| VM | `vm_create`, `vm_destroy`, `vm_load(vm, src, file, keep_globals = true)`, `vm_error`, `vm_warnings`, `vm_collect`, `vm_disassemble(vm, fn)` |
| Binding | `vm_bind(vm, name, proc, thread_safe = true)`, `vm_add_prelude`, `vm_add_module`, `vm_add_collection`, `vm.read_file` (replaceable), `vm.print_proc` |
| Calling | `vm_call(vm, name, args..)`, `vm_call_value(vm, fn_value, args..)`, `vm_has_function`, `vm_test_count`, `vm_run_test`, `vm_get_global`, `vm_set_global`, `vm_format_value`, `vm_list_globals`, `vm_list_functions`, `vm_list_types` |
| Values | `int_value`, `float_value`, `bool_value`, `vm_string`, `as_int`, `as_float`, `as_bool`, `as_string`, `as_slice`, `is_int`, `is_float`, `is_bool`, `is_string`, `vm_retain`, `vm_release` |
| Structs, slices, maps | `vm_new_struct(vm, "vec2.Vec2")`, `struct_field`, `struct_set` (takes the reference), `vm_new_slice(vm, "float", items)` (takes ownership; null if the program has no such slice type), `vm_new_map`, `map_get`, `map_set`, `map_count`, `map_iterate` |
| Threads | `queue_send`, `queue_try_recv`, `vm_spawn` |
| Files | `vm_source_files(vm)` (main script + imports, for watchers) |

Ownership: values passed to natives are borrowed; values returned are owned by the caller; `struct_set` takes a reference (retain a borrowed value first, as `g3d.textured` does). Natives raise script errors with `loki.vm_raise(vm, fmt, args..)` and return `{}`. Inside a native, `context.allocator` is the VM’s.

## SDL3 library (loki/sdl3)

`loki_sdl3.register(vm)` adds a global 2D API plus seven in-memory modules; it’s built on Odin’s `vendor:sdl3`, `vendor:sdl3/image` and `vendor:sdl3/ttf` (SDL 3.4). Each file holds its module’s Loki declarations (a backtick string) next to the natives that implement them; natives for module `x` are bound as `"x.name"`.

| File | Script API | Notes |
| --- | --- | --- |
| `sdl3.odin` | none | `register`, `shutdown`, host procs `window()`, `renderer()`, `gpu_device()`, `open_window(title, w, h, gpu)`, `window_is_open`, `load_text_file`, `file_modified`; shared state, `init_sdl`, `create_window`, `close_window`, value helpers (`field_f`, `floats_of`, `new_handle`, `new_string_slice` ...) |
| `core.odin` | global | window (`window_open`, `window_open_3d`), events (`poll_event`), keyboard/mouse basics, time, 2D drawing, fonts (TTF + fallbacks), textures, simple sounds (on the mixer) |
| `input.odin` | `sdl:input` | relative mouse, cursors, capture, modifiers, key names, IME text area, touch fingers |
| `gamepad.odin` | `sdl:gamepad` | slots 0..7 opened on GAMEPAD\_ADDED, buttons, axes with dead zone, rumble, LED, name |
| `audio.odin` | `sdl:audio` | 48 voices, each an SDL\_AudioStream bound to one device (SDL mixes); WAV converted to stereo f32; volume, pitch (frequency ratio), pan (pre-baked buffer), loop, fades, pause, music crossfade; `audio_update` runs on every poll\_event/present |
| `desktop.odin` | `sdl:desktop` | clipboard, message boxes (with buttons), async file/folder dialogs (result arrives as a `Dialog` event), fullscreen, window size/position/opacity/icon, display info, open URL, platform, locale, battery |
| `files.odin` | `sdl:files` | read/write text, list/find (GlobDirectory), make\_dir, remove, rename, copy, size, modified, save\_dir, base\_dir; thread-safe |
| `gpu.odin` | `sdl:gpu` | SPIR-V shaders, pipelines (variants per MSAA sample count), vertex/index buffers, render targets (colour + MSAA + depth), passes, uniforms, textures, draw calls |
| `g3d.odin`, `gltf.odin` | `sdl:g3d` | meshes (cube, box, plane, sphere, cylinder, OBJ, custom, glTF 2.0 / `.glb` via `vendor:cgltf` with materials & embedded/external textures), camera, sun/ambient/8 point lights, fog, materials (lit, unlit, textured, transparent, wireframe), lines, grid, `project`, `mvp`/`view_projection`/`model_matrix` |

**Events.** `Event` fields: `type, key, repeat, button, x, y, dx, dy, text, w, h, id, control, value`. `EventType`: None, Quit, KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, MouseWheel, Text, Resized, TextEditing, GamepadAdded, GamepadRemoved, GamepadDown, GamepadUp, GamepadAxis, TouchDown, TouchUp, TouchMove, FileDropped, FocusGained, FocusLost, Dialog. The Odin `Ev` enum in `core.odin` must stay in the same order.

**3D design.** `window_open_3d` creates an `SDL_GPUDevice` with SPIR-V only (Vulkan) and the 2D renderer on it via `SDL_CreateGPURenderer`. 3D draws into render targets: GPU textures (R8G8B8A8, sampler + colour target) wrapped as renderer textures through `SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER`, so `draw_texture(target.texture, ...)` composites them under or over 2D, and a target can be a material. A pass acquires its own command buffer and submits at `end()` (or at `present()` if left open), before the renderer submits at `present`; `begin` calls `SDL_FlushRenderer` first so textures loaded this frame are uploaded. Uploads use their own command buffers, submitted immediately, with cycling for updates. Depth format: D24, else D32F, else D16. `gpu.window_target(msaa)` follows the window’s pixel size.

**g3d conventions.** Right-handed, y up, camera looks down −z, depth 0..1, column-major matrices, triangles counter-clockwise in front (cull back). Angles in degrees. Zero struct fields mean defaults (fov 60, near 0.1, far 1000, scale 1, alpha 0 = opaque). Built-in mesh vertex: 12 floats (pos3, normal3, uv2, rgba4). Uniforms: vertex set 1 `Object{mvp, model, normal}`; fragment set 3 binding 0 `Scene` (sun, ambient, camera, fog, 8 point lights; 368 bytes std140), binding 1 `Material{color, params}`; sampler set 2 binding 0. Pipelines: solid, alpha (no depth write), wireframe, lines. Lines collect during the pass and draw at `end` via `g3d_flush`.

**Teardown order** (`close_window`): end any pass, `g3d_release`, free targets (destroying their wrapper textures), pipelines, buffers, shaders, samplers; then all remaining textures; then text engine, renderer, GPU device, window.

## Dynamic Music & Synthesizer (`loki:audio`)

`loki_audio.register(vm)` adds the in-memory module `loki:audio` (package `loki_audio`, internal key `loki_audio` so it never collides with `sdl:audio` even if both are imported, split across `loki/audio/`: `dsp.odin`, `sample.odin`, `midi.odin`, `music.odin`, `synth.odin`); SDL only provides the 48 kHz stereo f32 audio output stream and WAV decoding (OGG via `vendor:stb/vorbis`, zero extra DLLs).

**Engine.** Unlimited dynamic tracks, timbres, polyphonic synth voices, samples, MIDI clips, vertical music layers, and tracker patterns — zero fixed channel/timbre caps. Rendered at 48 kHz stereo f32 in an SDL audio-stream callback (`OpenAudioDeviceStream`) guarded by one `sync.Mutex` per 512-frame block, plus deterministic `set_offline(true)` + `render_offline(frames)` for headless testing/bouncing.

**3-Oscillator Synth DSP (`dsp.odin`):** each timbre has **3 independent oscillators** (`osc1`/`osc2`/`osc3`: PolyBLEP Square with duty, PolyBLEP Saw, Triangle, Sine, 15-bit LFSR Noise, or 256-point wavetable, each with `level`, `semi` offset, and `detune` in cents), amp ADSR, **2× oversampled 4-pole 24 dB/oct nonlinear analog ladder filter (`LowPass24`)** plus 2-pole SVF (`LowPass12`, `BandPass`, `HighPass`), dedicated filter ADSR + keyboard tracking, vibrato/mod-wheel/pitch-bend/portamento/arpeggio, asymmetric warm analog distortion (`drive`), equal-power pan, per-track mute/solo/fade/filter/reverb overrides, and shared stereo Freeverb (8 combs + 4 allpasses per side) + master drive + soft clip.

**Wave Samples & Loops (`sample.odin`):** `load_sample` (`.wav` / `.ogg`), `load_sample_bytes`, `sample_from_floats`, custom loop points (`set_loop_region`), fractional pitch-interpolated playback (`play_sample`, `play_sample_at`, `stop_sample`, `set_sample_volume`, `set_sample_pitch`) routed through track mixer, drive, and reverb.

**Standard MIDI & Inline Snippets (`midi.odin`):** pure-Odin SMF Format 0 & 1 parser (`load_midi`, `load_midi_bytes`) supporting VLQ, running status, Tempo Map, Note On/Off, Program Change, Pitch Bend, and CC 1/7/10/64/74/91; inline text `midi_snippet("C4:1/4 (E4,G4):1/2@0.9 r:1/4", bpm)` parser; programmatic `midi_new`/`midi_add_note`/`midi_add_cc`; polyphonic sample-accurate `play_midi` with per-channel track remapping (`midi_map_channel`).

**Dynamic Music Handler (`music.odin`):** global musical transport (`set_music_bpm`, `music_beat`, `music_bar`), unlimited phase-synced named vertical layers (`add_sample_layer`, `add_midi_layer`, `set_layer_volume`, `set_layer_state`, `remove_layer`), and `Quantize` (`.Immediate`, `.Beat`, `.Bar`) stingers (`play_stinger`, `play_midi_stinger`) and scene crossfades (`transition_to`). Backwards-compatible unlimited-channel tracker song player (`pattern`, `play_song`) preserved for `examples/synth/song.loki`.

## Streams (loki:io)

`loki/io.odin`, registered by `vm_create` in every VM and written in Loki apart from `join` and `find_byte`. Layering decided by the user: `BinaryIO` is the low-level interface for anything that moves bytes (files, sockets, serialisation), and `StringIO` is a helper object wrapping any `BinaryIO` for text. New stream types implement only `BinaryIO`. `MemoryIO` is an in-memory one.

## Serialisation (loki:json, loki:pack)

`loki/serial.odin`, registered by `vm_create`. Requirement from the user: it must work across platforms. One encoder walks a value along its static type and writes either format; each format has a small parser into `Data_Node`s, and one builder (`dec_value`) makes typed values from them. `loki:pack` is standard MessagePack; `pack.write` adds a 4-byte big-endian length. All multi-byte numbers go through shifts (`put_be`, `pack_be`): never `transmute` or copy memory into the output. Structs in interface positions carry `"$type"`; types of in-memory modules (`Program.library_keys`) can't be named by data. `decode` and `read` return `Any!`, so bad input is an `Error`, never a runtime error.

## Filesystem (loki:fs)

`loki_fs.register(vm)` adds the in-memory module `loki:fs` (package `loki_fs`, `loki/fs/fs.odin`, `core:os` only, no SDL). It declares the `fs.Path` and `fs.File` interfaces that every provider implements (local, network, virtual) and the local provider: `fs.local(path)` returns an `fs.LocalPath`. `LocalPath` and `LocalFile` are Loki classes whose methods call Odin natives with `this`; the methods return `T!`, and natives report failure with `vm_fail`. The README section is the contract a new provider must follow. `fs.File` is an `io.BinaryIO` plus `type`, `name` and `delete`; it has no text calls by design. The read position, "already replaced" and closed flags live in the `LocalFile` object, since no OS handle stays open. `name` was added to the user's original interface sketch.

## Networking & Messaging (`loki:net`, `loki:http`, `loki:nats`, `loki:redis`, `loki:mqtt`)

`loki_net.register(vm)` adds `loki:net` (package `loki_net`, `loki/net/`, on `core:net` + `core:crypto/tls` + `core:crypto/cert_store`, no SDL, zero extra DLLs) along with four pure-Loki protocol clients layered directly on `net.Connection` (`io.BinaryIO`):
- **`loki:net`** (`net.odin`): `net.connect` (TCP), `net.connect_tls(host, port, insecure = false)` (TLS 1.3 with OS root certificate verification), and `net.listen`. Both TCP and TLS `Connection`s share the same `io.BinaryIO` interface.
- **`loki:http`** (`http.odin`): HTTP/1.1 + HTTPS client (`get`, `post`, `post_json`, `put`, `del`, `request` with chunked decoding & redirect following) plus RFC 6455 WebSocket (`ws://` / `wss://`) client (`ws_connect`, masked frames, auto-pong, fragmentation).
- **`loki:nats`** (`nats.odin`): NATS pub/sub, queue groups, `PING`/`PONG` keepalive, and `_INBOX.*` `request()` over TCP or TLS.
- **`loki:redis`** (`redis.odin`): Redis / Valkey RESP2 client (raw `cmd`, KV, lists, pub/sub, and Redis Streams `xadd`/`xread`) over TCP or TLS.
- **`loki:mqtt`** (`mqtt.odin`): MQTT 3.1.1 client (`connect`, `publish` QoS 0/1 with `PUBACK`, `subscribe`/`unsubscribe`, `next_message`, `ping`, `disconnect`) over TCP or TLS.

- **Handles.** Script objects hold a number naming an entry in one mutex-guarded table for the whole process, so a copy sent to a worker is the same connection. Numbers are never reused. An entry counts the calls using it, and the last one closes the OS socket, so `close()` is safe while another thread waits.
- **Waiting.** Sockets are non-blocking. Waiting calls poll in slices of at most 100 ms and check the entry's `closed` flag. `shutdown()` sets that flag everywhere, so it must run before `vm_destroy`, which joins the workers.
- **Platform code.** `net_windows.odin` and `net_posix.odin` hold only what `core:net` lacks: poll, and a connect with a time limit. The posix file has been type-checked for Linux, macOS and FreeBSD but never run.

## Data, Utilities & System (`loki:data`, `loki:uuid`, `loki:math`, `loki:compress`, `loki:encode`, `loki:regex`, `loki:time`, `loki:sys`)

- **`loki:data`** (`loki/data/`, package `loki_data`): SQLite3 via `core:dynlib` (prefers `sqlite3.dll`, auto-falls back to Windows' built-in `winsqlite3.dll`, or system `libsqlite3`) + ClickHouse/Arrow-style high-frequency columnar engine (`ColumnTable<T>`, `Batch<T>` with 4,096-row granule min/max zone maps, delta+LZ4 persistence, vectorized hash joins/bucketing/aggregation, LTTB downsampling, and `pack_f32` -> `gpu.vertex_buffer_bytes`). Both register as `vm_register_query_backend` backends for `from ... |> ...`. See [Loki language data.md](Loki%20language%20data.md) and `doc/API/data.md`.
- **Core zero-DLL utility modules** (registered by `vm_create`): `loki:uuid` (v4/v7), `loki:math` (OpenSimplex2 `noise1`..`4`/`01`, `fbm2`/`3`, `ridged2`/`3`, `billow2`/`3`, `warp2`/`3`, 2D/3D `worley`/`WorleySample`, seamless `tileable_noise2`/`tileable_fbm2`, packed `f32[]` `noise_grid2`, 31 `Ease` curves, deterministic `Rng` with `next_range`/`next_gaussian`), `loki:compress` (LZ4/zlib/gzip compress & decompress), `loki:encode` (base64, base64url, hex, CSV, INI, CRC32, FNV64, SHA-256, BLAKE2b), `loki:regex` (`core:text/regex` with mutex-guarded compiled cache, `compile`, `is_match`, `find`, `find_all`, `replace`/`replace_all`, `split`), and `loki:argparse` (Python-style CLI argument parser with flags, counts, typed options, choices, positionals, variadic `rest`, subcommands, `--` separator, and auto `--help`/`--version`).
- **`loki:markdown`** (`loki/markdown/`, package `loki_markdown`, registered by both runners): CommonMark parser, AST (`Node` with `headings()`, `links()`, `plain_text()`), and multi-format renderers (`to_html`, `to_xml`, `to_latex`, `to_man`, `format`, `to_plain`, `to_ansi`) via statically-linked `vendor:commonmark` (zero extra DLLs).
- **`loki:term`** (`loki/term/`, package `loki_term`, registered by both runners): ANSI 16/256/TrueColor RGB styling (respecting `NO_COLOR`/`FORCE_COLOR`/TTY, enabling VT100 + UTF-8 on Windows), terminal size/cursor/alt-screen control, raw key input (`read_key`), `strip_ansi`/`visible_width`, and TUI widgets (`box`, `rule`, `table`, `progress_bar`, `spinner_frame`, `confirm`, `select`).
- **`loki:fs` zip/pak provider** (`loki/fs/zip.odin`): `fs.zip(path, writable = false)`, `fs.zip_create(path)`, and `fs.zip_bytes(binary)` implement `fs.Path` and `fs.File` over `.zip`/`.pak` archives via `core:archive/zip`.
- **`loki:time`** (`loki/time/`, package `loki_time`): `Date`, `Time`, `DateTime`, `TimeSpan`, `TimeZone` (UTC, local, IANA names, fixed offsets), ISO 8601 / RFC 3339 parsing, custom format tokens, and native OS locale display (`locale_windows.odin` using Win32 `GetDateFormatEx`/`GetTimeFormatEx`/`GetLocaleInfoEx`, `locale_posix.odin` fallback).
- **`loki:sys`** (`loki/sys/`, package `loki_sys`, registered by both runners): `args()`, `env`/`has_env`/`set_env`, `cwd`/`chdir`, `exit`, `stdin`/`stdout`/`stderr` (`io.BinaryIO`), and `exec`. Runners pass args after `script.loki` (or `--`) to `sys.args()`, and lexer skips optional UTF-8 BOM + leading `#!` shebang lines.
- **`sdl:audio` OGG support:** `vendor:stb/vorbis` wired into `sound_load` (decodes `.ogg` alongside `.wav`, zero extra DLLs).

## Runner, build and tooling

**Runners & compiler:**
- **`loki.exe`** (`tools/loki/main.odin`): registers `loki_sdl3`, `loki_audio`, `loki_asm`, `loki_fs`, `loki_markdown`, `loki_net`, `loki_sys`, `loki_term`, `loki_time`, `loki_ui` (+ `register_sdl`), `loki_data`, and its own clock prelude, adds the `std` collection, supports self-extracting `LOKIBIN1` bundle boot, loads the script, then runs `-check`, `-test`, `-repl`, `-dis:fn`, `frame(float dt)` (game mode with hot reload), or `main()`.
- **`loki-cli.exe`** (`tools/loki-cli/main.odin`): headless, **zero-DLL** runner registering all core + non-SDL host modules (`loki:asm`, `loki:fs`, `loki:markdown`, `loki:net` + `http`/`nats`/`redis`/`mqtt`, `loki:sys`, `loki:term`, `loki:time`, `loki:ui`/`loki:ui_themes`, `loki:data`, `std:`) with no SDL3/audio DLLs and no SDL prelude globals. Supports self-extracting `LOKIBIN1` bundle boot. Running with no script enters the interactive Python-style REPL (`loki/repl/repl.odin`), and `-i script.loki` runs `main()` then drops into the REPL with live state. Also supports `-check`, `-test`, `-jit`/`-no-jit`, `-dis:function`, `-collection:name=dir`, `#!` shebangs, and script args.
- **`loki-c.exe`** (`tools/loki-c/main.odin`, `native.odin`; see [doc/API/loki_c.md](doc/API/loki_c.md)): standalone binary compiler with two modes: (1) default full-Loki standalone binary appending a CRC32-verified `LOKIBIN1` bundle of the entry script and all resolved imports onto `loki-cli` or `loki` (`-gui`, auto-detected); (2) `-native` direct bytecode-to-x86-64 AOT compiler sharing `loki/jit.odin`'s register-allocating codegen pass and emitting tiny (~2 KB) zero-VM PE64/ELF64 binaries via `loki/asm` (`-target:pe64|elf64`, `-emit-asm`, `-run`).
- **`loki-tp.exe`** (`tools/loki-tp/`: `main.odin`, `analyze.odin`, `emit.odin`, `query.odin`, `load.odin`, `runtime.odin`, `rt/`; see [doc/API/loki_tp.md](doc/API/loki_tp.md)): Loki-to-Odin transpiler + LLVM native compiler for the whole language, all modules, `frame()` programs and test blocks, using Loki's real frontend, forward CFG type inference, and Stackifier structured loop/block reconstruction (`-emit-odin`, `-keep-odin`, `-run`, `-test`, `-O0..-O3`, `-debug`, `-loki:dir`). How it fits together:
  - `load.odin` loads the script, first with the modules of `loki-cli`, then with those of `loki` if that fails or it has `frame()`. If the script calls native module functions, it is loaded once more with only the modules it needs, from virtual paths (`@app/`, `@col/`).
  - `analyze.odin` finds the reachable functions and the type of every stack slot. The compiler helps with `Func.type_hints` (where a null or a concrete value becomes a class or interface).
  - `emit.odin` and `query.odin` write the code. `\x01` in emitted text stands for the place in the script and becomes an index into `_loki_sites`, for error messages. Types, functions and sites are described in tables at the end of the file, which drive printing, comparing, messages, and the conversion for native calls.
  - `rt/` is the runtime, a normal Odin package (`odin check tools/loki-tp/rt -no-entry-point`); `runtime.odin` copies what is below the `//---` marker of each file. `rt/gc.odin` is a conservative mark and sweep heap per thread. `rt/host.odin` calls native functions: it loads the embedded source with `run_init = false`, so types and functions have the same numbers, and converts values both ways through `loki/host.odin`. No bytecode runs.
  - A new opcode needs a case in `tp_step` (analyze) and `emit_ins_raw` (emit). A new native function needs nothing. A new module goes into the lists in `load.odin`.

- `frame(float dt)` present: game mode. Optional `init()` (false aborts), `tick()` at a fixed rate, `shutdown()`. Hot reload of every source file; a runtime error pauses until a fix is saved.
- otherwise `main()`: called once, an `int` result is the exit code.

Options (`-fps` and `-tick` are `loki.exe` only): `-fps:N` (cap; vsync off while capped, paced with `SDL_DelayPrecise`, resync if more than 4 periods behind), `-tick:N` (default 60), `-collection:name=dir`, `-check` (compile only), `-test` (run all `test "..." { ... }` blocks), `-repl` / `-i`, `-jit` / `-no-jit` (toggle automatic x86-64 numeric JIT, on by default), `-dis:function` (bytecode + JIT compile status/reason). Fixed-tick loop: an accumulator of real dt, at most 8 ticks per frame (more drops the backlog), `tick_alpha` = leftover / step. Script globals from the runner: `set_fps(int)`, `set_tick_rate(int)`, `tick_alpha()`, `ticks()`, `fps()`. Scripts that use them only run under the runner.

**Build.** `build.bat` (Windows) builds `loki.exe` (`tools\loki`), zero-DLL `loki-cli.exe` (`tools\loki-cli`), `loki-c.exe` (`tools\loki-c`), and `loki-tp.exe` (`tools\loki-tp`) with `-o:speed` (extra flags are passed on, so `-debug` works, but a second `-o:` fails with “Previous flag set”), finds Odin with `odin root`, and xcopies `SDL3.dll`, `vendor\sdl3\image\*.dll` and `vendor\sdl3\ttf\*.dll` next to `loki.exe` (missing DLLs make Windows exit silently with code -1073741515). `build.sh` builds `bin/loki`, `bin/loki-cli`, `bin/loki-c`, and `bin/loki-tp` with `-o:speed`. Output can’t be `-out:loki` at the repo root because the `loki/` package folder exists.

**Other hosts.** `examples/demo/main.odin` is a console host with its own natives (`draw_text(string, int, int)`, `delta_time`) that calls `update`/`command`; it’s run with `odin run examples/demo` and can’t run under the runner (its `draw_text` clashes with the SDL prelude). `examples/sdl/main.odin` is the smallest SDL host with hot reload.

**VS Code extension** (`tools/vscode-loki`, version 0.3.2, packaged as `loki-language-0.3.2.vsix`): TextMate grammar `source.loki` (full syntax including `class`/`struct`/`with`, sized scalars `i8`..`u64`/`f32`/`f64`, `sizeof`/`from_bytes`, generics `<T>`, `T!`, `const`, `defer`, `try`, `catch`, `switch!`, `test`, `@tag` annotations, `?.`/`??`, `|>` pipes & `from` query stages, raw backtick strings, `0b` binary literals, `#!` shebangs, `import` collections, types, enums, method calls, ternaries), dark/light `.loki` SVG file icons + 128×128 extension icon, language configuration (incl. backtick pairs), and snippets (incl. `loki:audio`, `trycatch`, `test`, `defer`, `query`, `switch!`, `typeswitch`). Install: `code --install-extension loki-language-0.3.2.vsix`.

**Shaders** (`tools/shaders`): `compile.bat` / `compile.sh` compile every `.vert`/`.frag` in a folder with `glslc` or `glslangValidator` (Vulkan SDK). SDL SPIR-V binding rules: vertex samplers set 0, vertex uniforms set 1, fragment samplers set 2, fragment uniforms set 3; entry point `main`.

**Examples.**

| Example | Run with | Shows |
| --- | --- | --- |
| `demo/` | `odin run examples/demo` | language tour, hot reload to `game_v2.loki`, `loot.loki` module, std imports, spawn |
| `hello/` | runner | `main()` mode, local module, std |
| `sdl/game.loki` | runner or `odin run examples/sdl` | dodge game, 2D |
| `loderunner/` | runner | 3 levels, digging, guards, `tuning()`, uses `std:strings` |
| `3d/scene.loki` | runner | g3d scene, custom wave shader in the same pass, HUD, gamepad, panned sounds, hum loop |
| `noise_fly/fly.loki` | runner | endless 3D noise landscape, chunks built by spawned functions |
| `files`, `saving`, `types`, `chat`, `cli`, `data` | either runner | files, serialisation, reflection, networking, terminal UI, queries |
| `mqtt_data/mqtt_data.loki` | either runner | JSON from an MQTT broker into a columnar table |
| `synth/song.loki` | runner | 4-bar tracker song, keyboard on A..K, drive 1/2, reverb 3/4, Tab cycles fps cap, meters in `tick()` |
| `ui/ui_demo.loki` | runner | 2D widget gallery, Z-ordered windows, live draw plugin & theme switcher, custom `NeonPainter`, JSON theme round-trip |
| `ui/ui_3d_demo.loki` | runner | 3D scene showcasing all 3 pluggable UI renderers: 2D HUD, direct batched `sdl:gpu`, and diegetic 3D `CanvasRenderer` panel |
| `asm/jit_demo.loki` | `loki-cli` or runner | x86-64 assembly, reusable W^X `CodeBuf` (Fibonacci + SSE2 distance), and ELF64/PE64 emission |

## Verification, risks and Odin pitfalls

Build and run first (see “To resume in a new session”). As of Dec 28, 2026 `loki.exe`, `loki-cli.exe`, `loki-c.exe`, and `loki-tp.exe` all build cleanly (`-o:speed`), all 16 runner examples pass `-check`, all 7 regression suites in `tests/*.loki` (36 tests) pass, and the headless examples run cleanly. `loki-tp` passes all 47 probes of `bench/features.py` and `tests/loki_tp.sh`. Windows Defender sometimes quarantines small executables that `tests/loki_c.sh` builds (a false alarm; `mutual.exe`, `built.exe`), which then shows as a failure. Known flaw: `==` on two `Any` values (`same_ref` in `loki/vm.odin`) compares raw bits, so equal strings can differ and `0 == false`.

**Static checks from before a compiler was available.** The scripts are gone and the counts are from that time. The compiler now covers the SDL calls and opcodes, but it can't see a mismatch between an `extern` declaration and its native:

- **SDL calls:** every `SDL.`/`TTF.`/`IMG.` call exists in Odin’s `vendor/sdl3` and no call with a result is used as a bare statement (the foreign blocks are `require_results`). Result: 0 problems in `loki/sdl3`, `loki/audio`, `tools/loki`.
- **Natives vs declarations:** every `extern` in each module’s Loki source has a native bound under `module.name` and vice versa (177 in sdl3, 28 in synth), and no native reads an argument index past its parameter count.
- **Module declarations:** every type an extern or field uses exists in that module, the prelude, or an imported module.
- **Opcode coverage:** the VM’s dispatch switch handles every `Op` (111 at the last count).
- **Bracket balance** across all `.odin` and `.loki` files; **grammar** tokenising of all examples.
- **Lode Runner levels:** a Python BFS solver (local-hole model plus dead-end check) proved all three levels solvable.
- **Synth:** pattern/note parser modelled in Python against the song’s rows; the C render above.

**Known risks, most likely first:**

1. 3D on a real GPU: wrapping target textures with `SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER` (STATIC access, ABGR8888), and submission ordering between pass command buffers and the GPU renderer. Winding: if meshes look inside out, flip `front_face` in `gpu.odin` `pipeline_variant`.
2. `loki:audio` and the runner clock: verified offline DSP rendering & compilation; live playback feel still worth a quick listen.
3. Audio: `audio_update` only runs on `poll_event`/`present`; a script that never calls either never recycles voices.
4. `vm_new_slice` returns null when the program has no slice type of that element; natives returning `float[]`/`string[]` rely on the module declaring one.
5. g3d draws a transparent object in call order; no sorting.

**Odin pitfalls met in this project:**

- A non-`#partial` switch over an enum must list every case; `case:` doesn’t count.
- SDL foreign procs are `require_results`: write `_ = SDL.X(...)`.
- No implicit enum selectors in ternaries: write `Op.X if c else Op.Y`.
- `key in map` inside a `for` header is parsed as a range loop: use `for ...; true; ... { if !(key in m) do break }`.
- `context.allocator` set in a proc only lasts for that proc.
- `core:os` changed its file API between versions (`read_entire_file` returns bool in old, Error in new): use `core:c/libc` or SDL for files.
- Avoid `for x in a do if c do y` chains; use braces.
- Untyped compound literals in binary expressions (`v + {0, 1, 0}`) don’t infer: write `Vec3{...}`.
- Allocate long-lived data with an explicit allocator (`runtime.heap_allocator()`) when it’s freed from another context (audio callback, shutdown).

## Decisions, preferences and open items

**How the project got here** (in order): C-syntax scripting language with duck-typed interfaces and sized slices; a stack/`fixed` memory model, replaced by full refcounting at the user’s request; bytecode VM; enums and `switch` with string matching; renamed “Ember” → “fu” → “Loki” (to match Odin); SDL3 library; maps; function pointers, delegates and self-binding function fields; `spawn` with a Go-style `MessageQueue`; explicit UTF-8 strings “the way Odin does”, safe with emoji and other languages; a Lode Runner clone (to compare with what a local Qwen model produced); VS Code extension; `import` with filename namespaces, collections and `std`; the generic runner; `build.bat` with DLL copying; SDL3 3D (SDL\_GPU, Vulkan, SPIR-V) plus the rest of SDL3 as modules; frame cap and fixed tick; `loki:synth` (later upgraded and cleanly renamed to `loki:audio` with 3-osc timbres, samples, MIDI, and dynamic music); `T!` error handling (`try`/`catch`); `loki:data` (SQLite + Arrow/ClickHouse columnar + `from ... |> ...` query pipelines); `class` vs value `struct` (`with`, sized scalars, packed POD, `T[N]`, lightweight `<T>` generics); `loki-cli` + REPL + `loki:argparse`/`loki:term`/`loki:markdown`; pluggable `loki:ui`; `loki:asm` x86-64 assembler/W^X JIT/ELF64/PE64; automatic x86-64 numeric VM JIT (`loki/jit.odin`); and `tools/loki-c` standalone binary & `-native` AOT compiler.

**Decisions the user made:**

| Topic | Choice |
| --- | --- |
| Memory | refcounting everywhere, no stack/fixed model |
| Strings | UTF-8, Odin-style; graphemes for “characters” |
| Language name | Loki; files `.loki`; scope `source.loki` |
| 3D layer | both: thin `sdl:gpu` and high-level `sdl:g3d` |
| Shaders | precompiled SPIR-V, built-ins embedded, compile scripts for users |
| SDL3 scope | gamepads, audio mixing, mouse/touch/text input, desktop and files |
| Clean API | both the script API (modules) and the Odin side (one file per area) |
| Audio engine name | `loki:audio`, not `sdl:synth` (“SDL doesn’t provide this”; uses internal module key `loki_audio` so it never collides with `sdl:audio`) |
| Synth effects | add distortion and reverb |

**Working preferences.** The user is on Windows (PowerShell, `C:\Users\bwarf\Code\loki`), and now has Claude edit, build and test in the repository directly, instead of exchanging `loki.zip` files and pasted errors. They like complete features in one go (code, example, README, grammar), and asking first only when a choice really matters.

**Open items:**

- [ ] Optional Lode Runner follow-up: stop guards climbing out into a player standing on their head.
- [ ] Optional: sort transparent g3d draws back to front.
- [x] Optional: a `.loki` file icon and `loki:audio` snippets in the VS Code extension (now 0.3.2).
- [x] Optional: OGG music, through `vendor:stb/vorbis`.
