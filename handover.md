# Loki: handover

What Loki is, how it is built, and what to know before changing it. What is left to do is in [todo.md](todo.md); what each new feature has to come with is [below](#with-every-new-feature); finished work is in the git history.

## Overview and how to resume

Loki is a small, statically typed scripting language with C syntax, written in Odin: about 70,000 lines of Odin and 28,000 of Loki, tests and examples included. It has a bytecode VM with an x86-64 numeric JIT, SDL3 libraries for games (2D, 3D, input, sound), a synthesizer, a widget library, and headless libraries for files, networking, data and terminals. Scripts run in `loki`, are packed with their assets into a `.fenrir` file that `loki` runs locked, or are translated to Odin and compiled by `loki-tp`.

1. Read this file and [README.md](README.md), the reference for users. The pages in `doc/API/` cover each module.
2. Odin is on the PATH. `build.bat` (or `build.sh`) builds everything into `bin/`. To leave that alone, build elsewhere: `odin build tools/loki -o:speed -out:<dir>\loki.exe` (about half a minute). A `loki.exe` built that way needs `bin` on the PATH for the SDL3 DLLs, even for scripts that don't use SDL3: only `build.bat` passes the linker flags that load them late.
3. Check changes with the one entry point in `bench/`. `test` is for every change; `features` takes minutes, and is only run now and then, when asked for (keep `bench/features.md` if it changed):

   ```
   uv run --python 3.15 --no-project bench test        # regression tests
   uv run --python 3.15 --no-project bench features    # what works in which implementation
   uv run --python 3.15 --no-project bench speed       # benchmarks; needs a quiet machine
   uv run --python 3.15 --no-project bench fuzz        # JIT against interpreter
   ```

4. Windows, GPU output and live sound need the user to look and listen. Without a sound device, `audio.set_offline(true)` with `render_offline` tests the synth.

Not yet confirmed by eye or ear: glTF loading on a real GPU, the sound of `apps/speed`, `noise_fly` and `daft`, live playback of `examples/synth/song.loki`, OGG playback, and the Lode Runner fix for false "caught" deaths.

## With every new feature

Also check the docs and features that are there already, and improve them.

- `doc/API`: always.
- `doc/HOWTO`: for a higher-level feature that uses several parts of the API.
- `examples`: for a higher-level feature.
- Tests, where they make sense, and run them.
- This file.
- [ai.md](ai.md): it is for small local models that see only that file, so keep it short and exact, with the current syntax and examples to copy.
- The VS Code plugin: rebuild it with `tools/vscode-loki/build-vsix.ps1`.
- Both backends: the VM (bytecode) and `loki-tp` (the Odin transpiler).

The features table (`bench features`) isn't part of this.

## Repository layout

```
loki/                  package loki: the language
  lexer.odin           tokens, keywords, UTF-8, raw strings, 0b literals, shebang
  parser.odin          fat-node AST, typed tables, |> pipes, queries, comprehensions
  program.odin         Op enum, Func, Program, type tables, Query_Plan table
  compiler.odin        type checker + bytecode emitter (single pass)
  generator.odin       functions with `yield`: the frame class, and loops over iterators
  query.odin           Query_Plan IR + in-memory slice query execution engine
  query_compile.odin   query pipeline & QExpr compiler (slices + SQL/columnar backends)
  jit.odin             automatic x86-64 numeric VM JIT compiler (see doc/JIT.md)
  infer.odin           what can be reached, and the type of every stack slot: for loki-tp
  vm.odin              stack VM, full stack tracebacks, format, assert, sort, queries
  value.odin           values, refcounting, cycle collector, formatting
  reflect.odin         Type / TypeField runtime reflection
  io.odin              loki:io (BinaryIO, StringIO, MemoryIO)
  serial.odin          loki:json and loki:pack (cross-platform)
  toml.odin            loki:toml, and folder_script: the script of a folder (meta.toml)
  uuid.odin            loki:uuid (v4, v7, parse/format)
  stats.odin           running statistics of queries; copied into loki-tp's programs too
  stats_mod.odin       loki:stats (arrays, mergeable Summary)
  texture_mod.odin     loki:texture (recipes of layers to RGBA pixels; painted by threads)
  math_mod.odin        loki:math (OpenSimplex2, ridged/billow/warp, Worley, tileable, noise_grid2, Ease, angles, damp/smoothstep, Rng)
  compress.odin        loki:compress (LZ4, zlib, gzip)
  encode.odin          loki:encode (base64, hex, CSV, INI, CRC32, FNV64, SHA256, BLAKE2b)
  regex.odin           loki:regex (core:text/regex with cached compilation)
  argparse.odin        loki:argparse (Python-style CLI argument parser, pure Loki)
  map.odin             ordered hash maps
  match.odin           like/ilike glob matching per grapheme
  text.odin            grapheme helpers, TEXT_PRELUDE
  spawn.odin           spawn, worker threads, MessageQueue, message encoding
  module.odin          import: loader, paths, collections, in-memory modules
  bundle.odin          .fenrir bundles: write, open, and load a program from one
  host.odin            value conversion for programs made by loki-tp
  extension.odin       declarations added only to programs that need them (SDL3)
  bastion.odin         the gate for everything that reaches the system (vm.bastion, vm_guard), owners of handles
  mount.odin           assets and state: paths that start with "assets:/" and "state:/"
  pack.odin            assets in a zip file, and vm_file_read/stat/list, which read those and real files
  root.odin            a folder as the whole disk: real and shown paths (with root_windows.odin, root_other.odin)
  api.odin             host API, PRELUDE (Error/ErrorKind, math, rand_seed), hot reload
  asm/                 package loki_asm: loki:asm (x86-64 assembler, 8/16/32/64-bit + SIB + SSE2, W^X JIT with Win64/SysV ABI, ELF64/PE64)
    asm.odin encoder.odin parser.odin jit.odin jit_windows.odin jit_posix.odin binary.odin
  bastion/bastion.odin package loki_bastion: policies for vm.bastion (JSON profiles, host rules)
  data/                package loki_data: loki:data (SQL engines + ClickHouse/Arrow columnar)
    data.odin sql.odin sql_query.odin sqlite.odin sqlite_guard.odin column.odin
  postgres/            package loki_postgres: an engine of loki:data over loki/net (net/stream.odin)
  fs/                  package loki_fs: loki:fs (Path/File interfaces, local + zip/pak providers)
    fs.odin zip.odin
  net/                 package loki_net: loki:net (TCP+TLS 1.3), loki:http (+WebSockets), loki:nats, loki:redis, loki:mqtt
    net.odin net_windows.odin net_posix.odin http.odin nats.odin redis.odin mqtt.odin
    tls.odin stream.odin (what loki_postgres uses)
  modules/             package loki_modules: registers everything below for the runner, SDL3 as an extension; the frame clock
    modules.odin clock.odin vm.odin
  repl/repl.odin       package loki_repl: interactive Python-style REPL (hot-reload backed)
  sys/sys.odin         package loki_sys: loki:sys (args, env, cwd, stdio BinaryIO, exec)
  term/                package loki_term: loki:term (ANSI colors, TUI widgets, raw keys)
    term.odin term_windows.odin term_posix.odin
  time/                package loki_time: loki:time (Date/Time/DateTime/TimeSpan/TZ + OS locales)
    time.odin locale_windows.odin locale_posix.odin
  sdl3/                package loki_sdl3 (2D + vector/clip/canvas, 3D GPU + 2D overlay + glTF, OGG/WAV audio, input, desktop, files)
    sdl3.odin core.odin ui2d.odin input.odin gamepad.odin audio.odin
    desktop.odin files.odin gpu.odin g3d.odin gltf.odin effects.odin
    shaders/*.vert|frag (+ .spv, embedded with #load): mesh (g3d), surface (g3d materials with effects),
    copies, water, sky (a panorama), heavens (a sky worked out), particles, screen, bloom_down, bloom_up, finish (sdl:effects). Recompile with tools/shaders
  csg/                 package loki_csg: loki:csg. core.odin (primitives, hull, transforms), boolean.odin (cuts, joining pieces,
                       closing cracks), collide.odin (rays, balls and walking against a Solid), map.odin (.map files and their
                       collision), export.odin (meshes, .obj, .stl), module.odin
  markdown/markdown.odin package loki_markdown: loki:markdown (vendor:commonmark AST, HTML/XML/LaTeX/man/plain/ANSI)
  ui/                  package loki_ui: loki:ui, loki:themes, loki:ui_themes, loki:ui_sdl (pluggable immediate-mode widgets, GTK/microui layouts, separate Painter draw plugins, 2D/Canvas/GPU renderers)
    ui.odin ui.loki themes.loki ui_themes.loki ui_sdl.loki
  audio/               package loki_audio: loki:audio (dynamic music handler, WAV/OGG loops, SMF/snippet MIDI, synth: 3-osc analog, 4-op FM, strings, percussion, motors, weather, voices, winds, wavetables, grains; FX and buses)
    synth.odin dsp.odin fm_ks.odin percussion.odin living.odin synths_ext.odin fx.odin fx_ext.odin sample.odin midi.odin music.odin
std/                   std collection: strings slices path set queue signal iter coro vec2 vec3 spline timer actions scene saves tween font sprites procgen nav shiny weather; audio/ (mixer sfx score); 2d/ (camera2d physics2d particles2d popups); 3d/ (camera3d player3d shooter3d weapons grid3d foliage groundcover water sky world) (.loki)
tools/loki/main.odin   full runner (loki.exe) with SDL3, synth, clock, -test, script args, bundles; bundle.odin beside it makes them (-bundle), ask.odin and ask.loki ask the user what they may do
tools/loki-tp/         Loki-to-Odin transpiler & LLVM native compiler (loki-tp.exe; see doc/API/runtime/loki_tp.md); rt/ is its runtime
tools/shaders/         compile.bat / compile.sh (GLSL -> SPIR-V), README
tools/vscode-loki/     VS Code extension (grammar, icons, snippets); build-vsix.ps1 packages it
doc/API/ & doc/HOWTO/  API references and guides (plus doc/JIT.md)
bench/                 everything that checks or measures; __main__.py is the entry point
  tests/               regression tests: run.sh runs the .loki files with and without the JIT, tls/, runner.sh, bastion.sh, fenrir.sh and loki_tp.sh
  features.py          every feature and program in every implementation -> features.md
  run.py               benchmarks against Python -> latest.md
  fuzz.py              random programs, JIT against interpreter
bin/                   build output: the three programs and the SDL3 DLLs (not in git)
apps/                  whole programs: noise_fly, speed, daft, dungeon, roguelike, platformer, loderunner, heist, tracker
examples/              patterns: hello, sdl, sprites, procgen, nav, sfx, particles, fonts, 3d, sky, csg, shiny, foliage, shooter, effects, synth, ui, asm, files, saving, types, chat, cli, data, mqtt_data, generators, pathfinding, cells, forms, words, permissions, plugins, sandbox
build.bat / build.sh   build the three programs into bin/; build.bat copies the SDL3 DLLs there via `odin root`
README.md              user-facing reference
handover.md todo.md
```

Largest files, in lines: `compiler.odin` (4,500), `audio/synth.odin` (3,400), `data/column.odin` (2,150), `sdl3/g3d.odin` (2,150), `vm.odin` (2,000), `jit.odin` (1,850), `parser.odin` (1,850), `asm/parser.odin` (1,600), `value.odin` (1,500), `api.odin` (1,450), `serial.odin` (1,300), `sdl3/gpu.odin` (1,250).

## The language

Loki is statically typed with C syntax; the README’s Language section is the full reference. The points below are the ones a new session needs to get right.

**Types.** `int` (`i64`), `i8`, `i16`, `i32`, `u8`, `u16`, `u32`, `u64`, `float` (`f64`), `f32`, `bool`, `string` (immutable UTF-8 view; raw multiline `` `...` `` strings supported), `binary` (immutable byte view), `rune` (code point), `T[]` (refcounted array behind a view; contiguous raw byte storage `Array_Obj.raw` for POD `struct`s, POD `T[N]`, and narrow/unsigned scalars), `T[N]` (fixed-size value array — e.g. `f32[4]`, `u8[16]`, `f32[4][4]`; embeds inline in POD `struct`s, packs inline in `Value` when ≤ 8B, flat CoW `Pod_Obj` when > 8B, CoW `Struct_Obj` for non-POD elements; never `null`, structural `==`/`!=`, map-key eligible, `a[lo:hi]` produces a `T[]` slice), `map[K]V` (insertion-ordered; keys include `int`/`i8`..`u64`, `float`/`f32`, `enum`, `rune`, `bool`, `string`, `binary`, and comparable value `struct`s / `T[N]`), `class` (heap reference, default `null`, identity `==`, mutable methods, recursive fields allowed), `struct` (value type: **≤ 8B pure-POD structs pack 100% inline in `Value`** with zero heap allocs, **> 8B pure-POD structs use flat CoW `Pod_Obj` byte buffers**, structs with ref fields use CoW `Struct_Obj`; never `null`, zero-initialized default, structural `==`/`!=`, read-only `this` in methods, no recursive self-containment, `expr with { field = val }` and `Type{ ..base, field = val }` copy-update sugar, `sizeof(T)`, `binary(pod_or_slice)`, `from_bytes(type_of(T), bin)`), `interface` (duck-typed, default `null`), `MessageQueue`, `Any`, `Type` (a type as a value; `TypeKind` distinguishes `.Class`, `.Struct`, and `.Array`; `Type.size` / `Type.len` / `Type.from_bytes`), `T!` (result type: `T` or `Error`, handled with `try`/`catch`), parameterized table types (`data.Table<T>`, `data.ColumnTable<T>`, `data.Batch<T>`), `void`, plus `enum`, `alias`, and function types `bool(int, float)`, `signature bool F(int a, float b);` and `Interface.method` (`Type.has_this`: the first parameter is the receiver). Binary integer literals (`0b1010_0101`), hex (`0xFF`), and full 64-bit unsigned literals (`0xFFFFFFFFFFFFFFFF`) are supported. Untyped literals adapt and range-check to any sized scalar; only `int` converts to `float` implicitly; everything else uses explicit casts (`i8(x)`..`u64(x)`, `f32(x)`, `f64(x)`, `int(x)`, `float(x)`, `bool(x)`, `string(x)`, `binary(x)`, `T[](x)`, `T[N](x)`).

**Built-ins & query language.** `format(tmpl, ...)` (`{}`/`{:.2f}`/`{:03d}`/`{:<8}`/`{:X}` and `%s`/`%d`/`%f`/`%x`/`%v`), `assert(cond[, msg])`, `sort(slice[, cmp])` (stable in-place merge sort), `const float PI`/`TAU`, `asin`/`acos`/`log`/`log2`/`log10`/`exp`/`sign`/`move_toward`/`remap`/`wrap`/`is_nan`/`is_inf`, `rand_seed(int)`. Trailing default parameter values on functions and methods (`void f(int a, int b = 10)`), struct field tags (`@skip`, `@rename("...")`, `@range(...)` exposed on `TypeField` and honored by `loki:json`/`loki:pack`), null-safety operators (`?.` field/method short-circuit, `??` null coalescing), and top-level `test "name" { ... }` blocks (returning `void!`, run via `loki -test`). Left-to-right `|>` function pipes, `[expr for x in xs if cond]` list comprehensions, and unified `from ... |> ...` query pipelines (`where`, `[left] join`, `derive`, `group`/`aggregate`/`bucket`, `distinct`, `order`, `skip`/`take`, `select`, `union`/`intersect`/`except`, `to_batch`) over slices, SQLite tables, and columnar tables/batches. Runtime errors include full call-stack tracebacks.

**Enums, interfaces, and switch.** `enum Mode { Title, Playing }` with `.Member` shorthand where the type is known. `switch` has no fallthrough, comma lists (`case .Z, .Q:`), ranges, guards, `like`/`ilike` glob patterns with zero-copy captures (`case like "give * to *" (item, who):`, matched per grapheme), and **type cases** on `interface` and `Any` (`case Orc o:` / `case Slime s if s.size > 3:` / `case Ghost:`). `if (e is Orc o)` binds `o` in the `then` branch. `switch! (enum_val)` enforces compile-time exhaustiveness when there is no `default:`. `continue` inside a switch inside a loop continues the loop.

**Statements.** `const` declarations (read-only globals & locals; `const` globals re-run their initializer on hot reload), `defer` (LIFO cleanup on block exit, `return` after capturing return value, `try` error propagation, `break`, and `continue`), `if/else`, `while`, `for (;;)`, `for (int i : lo..hi)` (half-open range), `for (T x : seq)`, `for (int i, T x : seq)`, `for (K k, V v : map)`, `for (string ch : s)` (graphemes), `for (rune r : s)` (code points), `for (T x : iterator)`, `for (T x : try iterator)`. `yield;` is `yield null;`. A function with `yield` returns `Iter<T>`, or `TryIter<T>` if it can fail. Assignments and `++` are statements, not expressions. C operator precedence plus `?.`, `??`, `is`, `like`, `ilike`, `|>`.

**Reserved words:** class struct interface extern null if else catch while for return break continue true false auto this is make enum switch case default map fn typedef spawn import try const defer yield. Using one as a name gives “‘X’ is a reserved word”. (Contextual keywords: `with` before `{`, query stage words, `like`/`ilike`, and top-level `test "..." { ... }`, `signature` and `alias`, so existing variable names like `with`, `from`, `order`, and `test` keep working.)

**Names a host or library adds** (preludes) are global and can’t be redeclared: the error says which library declared it. Module names (`gpu.`, `synth.`) are behind their prefix.

## Implementation

Source goes through four stages: lexer, parser (fat-node AST), a single-pass type checker that emits bytecode, and a stack VM. All of a program’s memory (AST, types, bytecode, constants) lives in one arena, freed with the program.

*Diagram: Scripts compile once to bytecode; hosts add natives and modules (compile pipeline · 6 stages, host inputs)*

The host feeds preludes and in-memory modules to the parser and binds natives the VM calls; libraries (`loki_sdl3`, `loki_audio`) are hosts’ helpers that do both.

**Build** (`api.odin: build_program`, run inside `build_program_in_arena`): tokenize the preludes (`PRELUDE` math/string natives, `TEXT_PRELUDE`, each `vm_add_prelude` library), load the main script and its imports through `module.odin` (dependencies first), collect every declared type name, parse preludes then modules with `parse_module`, register prelude type names in `prog.prelude_names`, then `compile_program`.

**Callables.** Function types are named the way they are written (`func_type_name`; the names are also keys). `fn` and `typedef` are only reserved to say how to write the old syntax now (`old_fn`, `old_typedef` in parser.odin). A function value for `Entity this` fits a `Walker this` (`func_fits`), which costs nothing in the VM; `loki-tp` puts a function in between (`emit_adapters`, `emit_binders`).

**Compiler passes** (`compiler.odin: compile_program`): types (with `Type.is_value` separating `struct` vs `class`), enums, aliases and signatures (resolved when first needed: `resolve_alias`); fields (plus recursive value-struct cycle check and POD/fixed-array layout computation) and methods; functions and externs (each extern binds a native: first by its qualified name, then by its plain name); globals into `__init` in order; then function bodies (lambdas compile where they appear; one without types takes them from the wanted type, or in a generic call from the other arguments: `compile_generic_lambda`). Lvalue kinds: Local, Global, Field, Iface\_Field, Index, Index\_Local, Map\_Index, Value\_Field, Value\_Index (recursive CoW write-back for value struct fields and fixed array elements).

**Generators** (`generator.odin`). A function with `yield` becomes ordinary bytecode, so the VM, the JIT and `loki-tp` know nothing about them. For `f` the compiler makes a class `f$iter` with `value`, `state_<hash>`, `closing`, a field `v<n>` for each slot that is alive at some `yield` and `c<n>` for each capture; `f` itself only makes one. `next()` jumps to a dispatcher at its end, which fills the slots again and jumps behind the `yield` it stopped at. State 0 is done or running, 1 is the start, 2 and up are the `yield`s. `close()` sets `closing` and calls `next()`, which then leaves through the waiting `defer`s. What lies on the stack in the middle of an expression can't be saved, which is why `yield` isn't allowed in a `catch` there. The hash in `state_<hash>` covers the function's source and the types of its fields: after a hot reload a changed function has another class layout, so a global that holds one is initialised again instead of going on at the wrong place. `Iter<T>` and `TryIter<T>` are plain interfaces in `PRELUDE`; `compile_for_each_iter` loops over anything that fits them. Comprehensions and queries read an iterator into a slice first (`__all`, `__try_all`). A step costs about 170 ns in the VM and 3 ns in `loki-tp`.

**Bytecode.** Fixed 12-byte instructions, `Instr{op: u8, a: i32, b: i32}`, about 145 opcodes in `program.odin` (including zero-refcount primitive local/const/inc, direct local-slice index fast paths, unsigned/narrow scalar ops `Div_U`/`Mod_U`/`Shr_U`/`Lt_U`..`Ge_U`/`U2F`/`F2U`/`Narrow`, value-struct `Set_Val_Field`/`Copy_Struct`/`Eq_Val`/`Ne_Val`, and fixed-array `Make_Fixed_Array`/`Set_Val_Index`/`Fixed_To_Slice`). Names and types are resolved at compile time; only interface dispatch looks things up at runtime. The VM dispatch loop uses targeted `#no_bounds_check` on internal code/stack indexing while keeping all script-level bounds and null checks intact.

**VM** (`vm.odin`). 64K-value stack, 1,024 frames (each can carry a closure), `execute`, `invoke`, `call_native` (refuses non-thread-safe natives on worker VMs), `unwind` on errors. Context allocator inside calls is the VM’s.

**Numeric JIT** (`jit.odin`, see [doc/JIT.md](doc/JIT.md)). On x86-64, pure-compute functions operating only on `int`, `float`, `bool`, sized scalars (`i8`..`u64`, `f32`), `rune`, enums, scalar global reads, `sqrt`/`abs`, and other JIT-eligible functions are compiled transparently to native machine code (enabled by default, toggled via `-jit` / `-no-jit` or `vm.use_jit`). Divide-by-zero, failed `assert`, or deep recursion falls back to the interpreter so errors and tracebacks match identically. Separate from the script-facing [`loki:asm`](doc/API/runtime/asm.md) package.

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

**Std collection** (`std/`): `strings` (repeat, pad\_left/right, pad\_int, starts\_with, ends\_with, contains, find\_from, trim, split, lines, words, join, replace...), `slices`, `path` (text only, `/` in results), `set` (`Set<T>` over a map), `queue` (`Queue<T>`, `PriorityQueue<T>`: a binary heap that keeps the order of equals), `signal` (`Signal<T>`; `connect` makes a new slice, so `emit` can go on through the old one), `coro` (a `Task` has a stack of `Level`s, what waits for what, and `run` asks the last one; `left_over` is the global that says how much of the step is left, and each wait takes its part of it, which is why times are exact; `all` and `any` give each part the same start and keep the least or the most that is left), `vec2` (Vec2 with add/sub/scale/dot/length/angle/normalized/rotated/reflect/str; of, zero, from\_angle, distance, lerp, move\_toward), `vec3` (the same with cross/project/reject and rotation around an axis; the axes of g3d), `spline` (`Curve`: Catmull-Rom; `Path`: a curve in equal steps with a `Frame` at each, `nearest` with a hint, `turn`, `bank`; `Up.Carried` hands up on from step to step and shares out the twist a closed curve ends with), `camera3d` (a `Shot` is a value that a preset makes; a `Rig` keeps eye and target relative to `anchor`, so fast things never outrun it, glides when `kind` changes, and cuts where following would go through the middle), `player3d` (`Walker`, `Pilot`, `Racer`; every setting in `can` at 0 is off. A `Walker` takes fixed steps of 1/120 s and evens out `place()`/`eye()`; the other two take whole steps of at most that a frame, as their turning is seen too. A `Mover` tells only its last contact, so stairs and the edges of steps are helped along in `Walker.go`), `shiny` (recipes for `loki:texture`), `foliage` (stochastic 3D L-system trees, fronds, coral, mushrooms, vines, lightning, 6 `LeafStyle`s, LODs, colliders, `.obj` export, and alpha-cutout bark/leaf recipes; pure Loki, zero SDL dependency), `groundcover` (`Shape`s of blades with normals that point up and both windings, so that they need no pipeline of their own; `Cover` keeps square pieces of land around the eye, a `g3d.Copies` for each kind of plant, uploaded when first drawn, so all but `draw` works without a window), `water` (`Sheet`s of water with the depth in u, in pieces around the eye like those of `groundcover`; `height_at` is the same formula as `surface` in `water.frag` and the one in `water.vert`: change all three), `mixer` (tracks 0 to 15 of `loki:audio` have fixed uses, buses first: `mix_prepare` sorts by depth, so a bus may have a lower number than what plays into it; `ducking` and `lid` are the two effects on a bus; games count their tracks from `FIRST`, never from 16), `timer` (Timer with tick/reset/progress/remaining; every, after). `tui`: themed terminal widgets that return text, over `loki:term`; a theme is a `Theme` struct.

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
| Binding | `vm_bind(vm, name, proc, thread_safe = true)`, `vm_add_prelude`, `vm_add_module`, `vm_add_collection`, `vm_add_extension`, `vm.read_file` (replaceable), `vm.print_proc` |
| Calling | `vm_call(vm, name, args..)`, `vm_call_value(vm, fn_value, args..)`, `vm_has_function`, `vm_test_count`, `vm_run_test`, `vm_get_global`, `vm_set_global`, `vm_copy_value`, `vm_type_name`, `vm_format_value`, `vm_list_globals`, `vm_list_functions`, `vm_list_types` |
| Values | `int_value`, `float_value`, `bool_value`, `vm_string`, `as_int`, `as_float`, `as_bool`, `as_string`, `as_slice`, `is_int`, `is_float`, `is_bool`, `is_string`, `vm_retain`, `vm_release` |
| Structs, slices, maps | `vm_new_struct(vm, "vec2.Vec2")`, `struct_field`, `struct_set` (takes the reference), `vm_new_slice(vm, "float", items)` (takes ownership; null if the program has no such slice type), `vm_new_map`, `map_get`, `map_set`, `map_count`, `map_iterate` |
| Threads | `queue_send`, `queue_try_recv`, `vm_spawn` |
| Files | `vm_source_files(vm)` (main script + imports, for watchers), `vm_source_path` (where one really is) |
| Limits | `vm_set_root`, `vm_set_bastion`, `vm_guard`, `vm_guard_path`, `vm_path`, `vm_allows`, `owner_make`, `vm_may_use`; `loki_bastion.apply`, `deny_all` |

Ownership: values passed to natives are borrowed; values returned are owned by the caller; `struct_set` takes a reference (retain a borrowed value first, as `g3d.textured` does). Natives raise script errors with `loki.vm_raise(vm, fmt, args..)` and return `{}`. Inside a native, `context.allocator` is the VM’s.

## SDL3 library (loki/sdl3)

`loki_sdl3.register(vm)` adds a global 2D API plus nine in-memory modules; it’s built on Odin’s `vendor:sdl3`, `vendor:sdl3/image` and `vendor:sdl3/ttf` (SDL 3.4). Each file holds its module’s Loki declarations (a backtick string) next to the natives that implement them; natives for module `x` are bound as `"x.name"`.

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
| `g3d.odin`, `gltf.odin` | `sdl:g3d` | meshes (cube, box, plane, sphere, cylinder, cone, capsule, ring, torus, OBJ, custom, `Builder` (written in Loki, in the module's source), glTF 2.0 / `.glb` via `vendor:cgltf` with materials & embedded/external textures), camera, sun/ambient/8 point lights, fog, materials (lit, unlit, textured, transparent, wireframe), lines, grid, `project`, `mvp`/`view_projection`/`model_matrix`; `billboard`, `sort`/`sorted`; normal and glow maps, reflections, `begin_mirror`, `environment`, `begin_shadow`/`shadows` |
| `effects.odin` | `sdl:effects` | stateless GPU particles (`particles`, `burst`), post-processing (`apply`) |

**Events.** `Event` fields: `type, key, repeat, button, x, y, dx, dy, text, w, h, id, control, value`. `EventType`: None, Quit, KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, MouseWheel, Text, Resized, TextEditing, GamepadAdded, GamepadRemoved, GamepadDown, GamepadUp, GamepadAxis, TouchDown, TouchUp, TouchMove, FileDropped, FocusGained, FocusLost, Dialog. The Odin `Ev` enum in `core.odin` must stay in the same order.

**3D design.** `window_open_3d` creates an `SDL_GPUDevice` with SPIR-V only (Vulkan) and the 2D renderer on it via `SDL_CreateGPURenderer`. 3D draws into render targets: GPU textures (R8G8B8A8, sampler + colour target) wrapped as renderer textures through `SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER`, so `draw_texture(target.texture, ...)` composites them under or over 2D, and a target can be a material. A pass acquires its own command buffer and submits at `end()` (or at `present()` if left open), before the renderer submits at `present`; `begin` calls `SDL_FlushRenderer` first so textures loaded this frame are uploaded. Uploads use their own command buffers, submitted immediately, with cycling for updates. Depth format: D24, else D32F, else D16. `gpu.window_target(msaa)` follows the window’s pixel size.

**g3d conventions.** Right-handed, y up, camera looks down −z, depth 0..1, column-major matrices, triangles counter-clockwise in front (cull back). Angles in degrees; the front of a Transform is −z, and `facing` finds the angles for a direction. Zero struct fields mean defaults (fov 60, near 0.1, far 1000, scale 1, alpha 0 = opaque). Built-in mesh vertex: 12 floats (pos3, normal3, uv2, rgba4). Uniforms: vertex set 1 `Object{mvp, model, normal}`; fragment set 3 binding 0 `Scene` (sun, ambient, camera, fog, 8 point lights; 368 bytes std140), binding 1 `Material{color, params}`; sampler set 2 binding 0. Pipelines: solid, alpha (no depth write), wireframe, lines. Lines collect during the pass and draw at `end` via `g3d_flush`.

**Many copies.** `g3d.draw_copies` is `draw_mesh` with another vertex shader (`copies.vert`), a second vertex buffer (`Pipeline_Kind.instanced`: how many of the last attributes belong to a copy) and `Copies_UBO`; the fragment shaders are the same ones, so all materials work. `copies_pipeline` makes such a twin of a pipeline when it is first needed. `wind`, `press` and the eye for `fade` outlive a pass, so that shadows and mirrors agree with the picture. `Material.cut` is `params.w` of both fragment shaders; glTF materials with `alphaMode: MASK` set it.

**Billboards and sorting.** Every draw call becomes a `Drawing`; `submit_drawing` sends it, or keeps it in `g3d.held` if it is see-through and `sort()` is on. `draw_held` sorts by depth in the view (stable, so equals stay in call order), and also runs before a mesh, texture or buffer of a waiting one is freed. `Material.blend` only picks the alpha pipeline for a texture; no shader knows of it. A billboard is a cached unit quad for each part of a picture (`g3d.boards`, at most 4096), with normals that lean to its sides, and a model matrix from the camera's axes. In a shadow pass it faces the sun; when lit, the place where shadows are looked up is moved towards the sun by its width, or it would shade itself.

**Dungeons.** `std:3d/grid3d` steps through the cells for rays (a DDA) and pushes a round body out of the cells around it, so neither needs meshes. `pieces` makes one mesh for each kind and skin; dark corners are vertex colours. `lamps_near` counts lamps out of sight as three cells farther, fades with `lit`, and never gives more than `most`: `sdl:g3d` has 8 lights and drops the rest.

**Effects in 3D.** Nothing changes for a game that doesn't use them: `draw_mesh` asks `surface_of` whether a material has a normal map, a glow map, `glow` or `reflect`; only then it takes the `surface_*` pipelines (same `mesh.vert`, `surface.frag` with 6 samplers and a third uniform buffer, `Surface_UBO`), made at first use. The light in `surface.frag` is that of `mesh.frag`: change both. Normal maps need no tangents (they come from the derivatives of place and uv). `begin_mirror` reflects the view about the plane, mirrors the projection in x so that the winding stays (the shader samples with x turned), and puts the near plane on the mirror, with pipelines that clip there (`g3d.cuts`; SDL's default flattens what is in front of the near plane onto it) (Lengyel's oblique projection, for depth 0..1). `effects.odin`: `particles.vert` computes every particle from its instance number and the time, with no buffers; drift is reduced to 0..4 boxes in f64, as speeds are quarters. `apply` keeps an output target and six bloom targets for each target it is given (`effects.posts`, by the target's texture id), freed with it by `effects_forget`. Shadows: `shadow_target` is a target whose depth can be sampled (`Target_Data.shadow`); `begin_shadow` opens a pass in it with an orthographic view along the sun, moved in whole pixels so that edges don't crawl, and keeps the matrix in the target. In that pass (`g3d.casting`) `draw_mesh` uses only the solid pipeline and skips what is see-through. `shadows` sends all lit materials of a pass through `surface.frag`, which compares 12 turned samples of 4 pixels each, along the plane of the surface (so that slopes don't shade themselves). Water (`draw_water`): a pipeline of its own, `water.vert`/`water.frag`, blended, seen from both sides; the vertex shader makes only the four long waves, ripples, rings (`splash`, the last 8) and foam are in the fragment shader. `coat` and `wet` go through `surface.frag` like shadows do: `surface_of` sends every lit material there while one is on, less what its `bare` keeps off, and `g3d_open` resets both. One map, no cascades: a large world has shadows only near the camera. Proposed next: cascades, and lamps that cast shadows.

**2D games.** `std:2d/physics2d` moves boxes along x and then y, each time only as far as `Tiles.free_x`/`free_y` say, so speed never matters and there are no seams between tiles. `SKIN` (0.001) is what still counts as touching: compare with it, not with 0. Blocks move first (`go`), then `Body.move` carries the body with the one it stands on, lets others push it, and moves it. `Grid` reports a pair only in the first cell that both share, so nothing comes twice. `std:actions` asks its four source functions once in `update`; `event` only adds the taps that were over before it. `sdl:gamepad` already applies a dead zone, so `Map.dead` is 0. `std:2d/camera2d` keeps `pos` (without the shaking) and the one of the last update, and `begin` makes a `View` between the two: everything on the screen goes through a `View`, and a parallax layer is just another one. `std:sprites` keeps cells as places in `colors`; its generators paint the left half with shapes, `mirror`, then `shaded`, then the face, then `outlined`. Each takes its dice from the seed and a salt of its own: another call to the dice in one of them changes all its later pictures, and with them the seeds people have chosen. `std:audio/sfx` renders each `Sound` once at 24 kHz (70 ms for all 17, with or without the JIT) and plays it as a sample; its three tracks in `mixer.POOL` only differ in their bus, as samples overlap on one track. The first two of the pool are the default of `std:3d/shooter3d`. Its clock is `audio.now()` at 60 ticks a second: a tracker song with another tempo stretches `gap`. In `std:2d/particles2d` each `Effect` keeps its own particles in one `Bit[]` of plain structs, so what they share is worked out once. Update and draw together take about 1.2 microseconds for each. `std:tween`: a `Spring` is the exact solution for any `dt`, not a step of an integration, so it can't blow up. `Clock.pass` gives 0 in a stop: skip the tick then, and draw with `Clock.alpha`, or what is drawn between two ticks trembles. `std:font`: `LETTERS` has the strokes as text on a grid of 12 units for a capital; `trace` puts their points on whole pixels, rounds the soft corners and keeps for each pixel how far it is from the nearest stroke, so that weight and outline are only two thresholds on the same numbers. Accented letters are put together in `read_strokes`. `std:scene`: `Stage<T>` holds only values of the game's own enum, no functions, so that a reload of the script finds it as it was. A `Menu` has its own `actions.Map`; `open` runs it once without looking, so that a key that is still down isn't a press. `std:saves` writes `.new`, renames the last file to `.old`, then `.new` to its name, so that one of them is always whole; `filled` puts the fields that a file lacks into its JSON, from the default, before it is decoded to its type. `std:procgen`: every part takes dice of its own (`dice(seed, name)`), so settings of the corridors don't move the rooms; the pieces of `rooms` leave 3 cells of rock between two rooms, enough for a corridor with a bend that touches neither. `Builder.way_between` tries some corridors and takes the one with the least `cost`. `caves` needs `join`, a search from the largest cave through the rock; `mines` hang together by themselves. No `sin`, `cos` or noise in it, so that all systems agree: the test pins checksums, and whoever changes an algorithm changes the levels of all games with it. `std:nav`: costs are whole numbers times 10 (14 for a slanted step), so a slice for each cost does as the queue of `route` and of `Flow.spread`; that is almost three times as quick as `std:queue`, with the same result. A flow is searched from the goal, so a step costs what the cell that it leads *to* costs. `fleeing` starts `spread` from all cells at once, with 1.2 times the way that is missing to the farthest. `Eyes.row` is symmetric shadow casting with whole numbers: only floor whose middle is in view counts, so what one sees, sees them; the test checks that.

**Sky and weather.** `heavens.frag` works the sky out for each pixel from a `g3d.Sky` (`Heavens_UBO`): `draw_sky` in a pass, `paint_sky` as a 512x256 panorama for reflections. Painting it with `loki:texture` instead took 4 ms at that size, and clouds couldn't move. `std:weather` decides everything (`Mood` moves towards `mood_of(kind)`, `atmosphere` turns clock, climate and mood into colours and light) and has two `Rng`, so that a strike never changes the weather. The light goes from sun to moon by way of 0, and is never lower than makes shadows of a sensible length. `std:3d/sky` puts it into `g3d`; `std:3d/world` only orders the passes, and is the one that calls `mixer.update` once `hear()` was called. The games change `now.air` between `update` and `render` where they need another light (`speed`).

**Teardown order** (`close_window`): end any pass, `g3d_release`, `effects_release`, free targets (destroying their wrapper textures), pipelines, buffers, shaders, samplers; then all remaining textures; then text engine, renderer, GPU device, window.

## Dynamic Music & Synthesizer (`loki:audio`)

`loki_audio.register(vm)` adds the in-memory module `loki:audio` (package `loki_audio`, internal key `loki_audio` so it never collides with `sdl:audio` even if both are imported, split across `loki/audio/`: `dsp.odin`, `fm_ks.odin`, `percussion.odin`, `living.odin`, `synths_ext.odin`, `fx.odin`, `fx_ext.odin`, `sample.odin`, `midi.odin`, `music.odin`, `synth.odin`); SDL only provides the 48 kHz stereo f32 audio output stream and WAV decoding (OGG via `vendor:stb/vorbis`, zero extra DLLs).

**Engine.** Unlimited dynamic tracks, timbres, polyphonic synth voices, samples, MIDI clips, vertical music layers, and tracker patterns — zero fixed channel/timbre caps. Rendered at 48 kHz stereo f32 in an SDL audio-stream callback (`OpenAudioDeviceStream`) guarded by one `sync.Mutex` per 512-frame block (never call SDL while holding it: the audio thread holds the device's lock while it waits for ours), plus deterministic `set_offline(true)` + `render_offline(frames)` for headless testing/bouncing.

**3-Oscillator Synth DSP (`dsp.odin`):** each timbre has **3 independent oscillators** (`osc1`/`osc2`/`osc3`: PolyBLEP Square with duty, PolyBLEP Saw, Triangle, Sine, 15-bit LFSR Noise, or 256-point wavetable, each with `level`, `semi` offset, and `detune` in cents), amp ADSR, **2× oversampled 4-pole 24 dB/oct nonlinear analog ladder filter (`LowPass24`)** plus 2-pole SVF (`LowPass12`, `BandPass`, `HighPass`), dedicated filter ADSR + keyboard tracking, vibrato/mod-wheel/pitch-bend/portamento/arpeggio, asymmetric warm analog distortion (`drive`), equal-power pan, per-track mute/solo/fade/filter/reverb overrides, and shared stereo Freeverb (8 combs + 4 allpasses per side) + master drive + soft clip.

**Other engines.** `Timbre.mode` (`SynthMode`) picks what `synth_voice_sample` renders before the shared filter, drive, pan and reverb: `fm_ks.odin` has 4-operator FM (8 algorithms) and Karplus-Strong strings (delay lines pooled in `Synth.ks_lines`); `percussion.odin` has Modal (8 damped resonators struck by a mallet), Particle (PhISEM grains) and Cymbal (six oscillators through allpasses, pooled in `cym_lines`). `living.odin` has Motor, Air and Voice, which go on until released: `living_voice_render` steps the amp ADSR and hands them the track's `speed`, `load` and `vowel`; their state (`Flow`) is pooled in `Synth.flows`, and slow things such as filter settings are only worked out every `CONTROL` samples. `synths_ext.odin` has Pipe, Wavetable (stereo unison) and Granular. A pipe is a loop: `pipe_tune` works out what its filters delay, every 32 samples, and shortens the bore by that, so a change to a filter in the loop belongs there too. The gain of the loop has to be below 1 without breath, or a note never ends, and DC is kept out of it. Presets peak at about 0.3, so games turn `volume` down. A mallet's contact is at most 0.7 periods long (`modal_start`): at 1.5 periods it would cancel the fundamental, and leave the note to the random part of the strike.

**Mixing.** `render` sums the voices and samples of each track, then goes through the tracks in `mix_order`: each before the bus (`Track.out`) it plays into, worked out by `mix_prepare` once a block. A track's effects (`fx.odin`; `Fx_Node`, on the track or the master) come before its volume. The shared reverb is sent what comes out of them: `send_ratio` follows how much of the track its voices asked to send, as they may differ. A bus is given both the sound and the send of its tracks. Bypassing fades (`Fx_Node.amount`) and then clears the slot's memory. An effect runs on silence too, so a track that has some costs time even when nothing plays.

**One tick.** `note` queues an event for the next tick, so what is called right after it must wait too: `release` is an event, `release_note` and `slide` add one when `note_waits`. A voice released before its first sample (`fresh`) lets go once its attack is over, or an envelope still at 0 would make it silent. `bench/tests/audio.loki` covers this, the presets, tuning and loudness, `audio_fx.loki` the effects and buses, `audio_living.loki` motors, weather and voices, and `audio_winds.loki` pipes, wavetables, grains and the effects of `fx_ext.odin`, all offline.

**Wave Samples & Loops (`sample.odin`):** `load_sample` (`.wav` / `.ogg`), `load_sample_bytes`, `sample_from_floats`, custom loop points (`set_loop_region`), fractional pitch-interpolated playback (`play_sample`, `play_sample_at`, `stop_sample`, `set_sample_volume`, `set_sample_pitch`) routed through track mixer, drive, and reverb.

**Standard MIDI & Inline Snippets (`midi.odin`):** pure-Odin SMF Format 0 & 1 parser (`load_midi`, `load_midi_bytes`) supporting VLQ, running status, Tempo Map, Note On/Off, Program Change, Pitch Bend, and CC 1/7/10/64/74/91; inline text `midi_snippet("C4:1/4 (E4,G4):1/2@0.9 r:1/4", bpm)` parser; programmatic `midi_new`/`midi_add_note`/`midi_add_cc`; polyphonic sample-accurate `play_midi` with per-channel track remapping (`midi_map_channel`).

**Dynamic Music Handler (`music.odin`):** global musical transport (`set_music_bpm`, `music_beat`, `music_bar`), unlimited phase-synced named vertical layers (`add_sample_layer`, `add_midi_layer`, `set_layer_volume`, `set_layer_state`, `remove_layer`), and `Quantize` (`.Immediate`, `.Beat`, `.Bar`) stingers (`play_stinger`, `play_midi_stinger`) and scene crossfades (`transition_to`). Backwards-compatible unlimited-channel tracker song player (`pattern`, `play_song`) preserved for `examples/synth/song.loki`.

## Streams (loki:io)

`loki/io.odin`, registered by `vm_create` in every VM and written in Loki apart from `join` and `find_byte`. Layering decided by the user: `BinaryIO` is the low-level interface for anything that moves bytes (files, sockets, serialisation), and `StringIO` is a helper object wrapping any `BinaryIO` for text. New stream types implement only `BinaryIO`. `MemoryIO` is an in-memory one. `stream(from, to, bufsiz)` moves everything from one to the other; without a size its buffer starts at 64 KB and doubles up to 1 MB while the source keeps filling it (`next_bufsiz`), because files gain from more and sockets don't.

## Serialisation (loki:json, loki:pack, loki:toml)

`loki/serial.odin`, registered by `vm_create`. Requirement from the user: it must work across platforms. One encoder walks a value along its static type and writes either format; each format has a small parser into `Data_Node`s, and one builder (`dec_value`) makes typed values from them. `loki:pack` is standard MessagePack; `pack.write` adds a 4-byte big-endian length. All multi-byte numbers go through shifts (`put_be`, `pack_be`): never `transmute` or copy memory into the output. Structs in interface positions carry `"$type"`; types of in-memory modules (`Program.library_keys`) can't be named by data. `decode` and `read` return `Any!`, so bad input is an `Error`, never a runtime error.

`loki:toml` (`loki/toml.odin`) is a third parser into `Data_Node`s, strict TOML 1.0; for tables, `Data_Node.i` says how they came to be (`IMPLICIT`, `HEADER`, `DOTTED`, `CLOSED`), which decides what may be added to them. It was compared with Python's `tomllib` on 60,000 damaged documents. `encode` packs the value first and writes the nodes of that. `folder_script` in the same file is what `loki` and `loki-tp` use for a folder: `main` in its `meta.toml`, or the script with its name.

## The files of a program (loki:app)

`app.assets`, `app.state` and `app.system` (`loki/fs/app.odin`) only put a start before a name: `assets:/`, `state:/` or nothing. `vm_path` and `vm_real_path` (`loki/mount.odin`) turn that into a real path, so all natives that use `vm_guard_path` or `vm_path` take such paths, also without a root or bastion. A new native that opens files needs one of these for that too. `vm.mounts` has the real folders; the host sets them (`vm_set_app_dir`), and spawned functions get them. `loki` does so only without `-bastion:` rules, and guests of `loki:vm` never have them. `fs` objects keep the start in their path (`vm_shown_like`). SQLite opens them by itself (`sqlite_connect`); behind a bastion its guard knows both folders, also in `ATTACH`.

Assets can also be in a zip file (`loki/pack.odin`, `vm_set_app_pack`). `vm_path` then gives `assets:/x` itself instead of a real path, so whoever opens it as a file finds nothing: natives read with `vm_file_read`, `vm_file_stat`, `vm_file_list` and in pieces with `vm_file_read_at`, and SDL gets a stream from `open_io` (`sdl3.odin`), which owns its bytes, as a font reads from it later. cgltf reads through callbacks (`gltf_open`), a database goes to SQLite with `sqlite3_deserialize`, and a zip in the zip stays in memory (`vm_file_keep`). `vm_path_from` checks names in models. Several VMs and threads share a `Pack`. That is what a bundle has; `bench/tests/fenrir.sh` runs every loader with assets in a folder and in a bundle. 300 damaged zips gave errors and no crash.

`bench/tests/app` is run by `runner.sh` and `loki_tp.sh`. The plan from here is in todo.md, "Programs as folders".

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

- **`loki:data`** (`loki/data/`, package `loki_data`): SQL engines, of which SQLite3 is built in via `core:dynlib` (prefers `sqlite3.dll`, auto-falls back to Windows' built-in `winsqlite3.dll`, or system `libsqlite3`) + ClickHouse/Arrow-style high-frequency columnar engine (`ColumnTable<T>`, `Batch<T>` with 4,096-row granule min/max zone maps, delta+LZ4 persistence, vectorized hash joins/bucketing/aggregation, LTTB downsampling, and `pack_f32` -> `gpu.vertex_buffer_bytes`). Both register as `vm_register_query_backend` backends for `from ... |> ...`. See [doc/API/data/data.md](doc/API/data/data.md). Rows are never looped over in the VM: a query runs in Odin on whole columns, or becomes one parameterized SQL statement in which captured variables are bound, not pasted in.
- **SQL engines** (`loki/data/sql.odin`): `DB`, `Stmt`, `Table` and the query compiler (`sql_query.odin`) only know the `Engine` interface; what differs in SQL is in its `Dialect`, mostly templates with `{a}` and `{b}`. Queries must mean the same as on slices, and where a database disagrees the dialect says otherwise or SQLite gets a function of ours (`loki_like`, `loki_floor`, `loki_quantile`...). Each database has its own mutex, held while the engine works; `db_mu` only guards the tables of handles and is taken after it, never before. `loki_postgres` speaks the wire protocol itself, results as text and read whole; status comes from `ReadyForQuery`, because `BEGIN` in a transaction isn't an error there. `bench/tests/sql.loki` runs the same queries on slices, columns and SQL and compares; `bench postgres` does so on a real server, with logins and TLS.
- **Statistics**: `loki/stats.odin` has the accumulators for slices, columns and SQLite; `loki-tp` copies the file into programs, as it does with `match.odin`. `quantile`'s `q` is a parameter of the query (`param_idx`), not a column expression, since Postgres needs one per group.
- **Generated textures** (todo item "Shiny"): `loki:texture` flattens a `Recipe` in Loki to 35 numbers a layer (`TEXTURE_NUMBERS`; the order is shared by `paint` and `Texture_Layer`) for one native `texture.render`. Every pattern lives on whole cells whose random values are hashes of the cell's number: a tile wraps the numbers, chunks go on counting (i64 cell + f32 place), so new patterns tile and join by themselves if they ask `wrapped` for each cell. Relief is lit from heights with a border of one pixel, so chunks agree. `std:shiny` has the presets, `sdl:textures` (in `gpu.odin`) the SDL side. Mipmaps are a second GPU texture beside the renderer's (`gpu.mipmaps`), filled in `fill_mipmaps` after a present, since SDL's renderer holds uploads back until then: a new texture has them from its second frame. The examples ship no image files: `daft` (its atlas is put together in `blocks.dress`), `noise_fly`, `loderunner` (a style for each level), `speed` (nearly white textures under vertex colours), `sdl/game` and `3d/scene` all paint their own. `tile_maps` and its kin give colour, normals (from the heights; alpha is the shine that `dull` leaves) and `glow` in one render, three pictures in a row (`texture_maps`); an ordinary picture ignores `glow` and `dull`. **Motion** (`move_x/y`, `churn`, `pulse`, `Recipe.time`): `texture_move` turns the time into shifts and phases before painting, in whole steps so that loops close (`texture_steps`); at time 0 everything is bit for bit the still picture. Noise churns by turning its slopes (`Directions`, worked out once a layer), random places by going round, random values by a triangle wave with half of them going down, which keeps the brightness. `textures.Animation` is a flipbook of such frames; with `later` one thread of the module (`painter`) paints for all animations, each with one frame on order, so freeing one leaves no work behind.
- **Core zero-DLL utility modules** (registered by `vm_create`): `loki:stats` (`float[]` statistics, and `Summary`, whose quantiles come from a DDSketch: logarithmic bins of 2%, so merging is adding counts), `loki:uuid` (v4/v7), `loki:math` (OpenSimplex2 `noise1`..`4`/`01`, `fbm2`/`3`, `ridged2`/`3`, `billow2`/`3`, `warp2`/`3`, 2D/3D `worley`/`WorleySample`, seamless `tileable_noise2`/`tileable_fbm2`, packed `f32[]` `noise_grid2`, 31 `Ease` curves, deterministic `Rng` with `next_range`/`next_gaussian`), `loki:compress` (LZ4/zlib/gzip compress & decompress), `loki:encode` (base64, base64url, hex, CSV, INI, CRC32, FNV64, SHA-256, BLAKE2b), `loki:regex` (`core:text/regex` with mutex-guarded compiled cache, `compile`, `is_match`, `find`, `find_all`, `replace`/`replace_all`, `split`), and `loki:argparse` (Python-style CLI argument parser with flags, counts, typed options, choices, positionals, variadic `rest`, subcommands, `--` separator, and auto `--help`/`--version`).
- **`loki:markdown`** (`loki/markdown/`, package `loki_markdown`, registered by the runner): CommonMark parser, AST (`Node` with `headings()`, `links()`, `plain_text()`), and multi-format renderers (`to_html`, `to_xml`, `to_latex`, `to_man`, `format`, `to_plain`, `to_ansi`) via statically-linked `vendor:commonmark` (zero extra DLLs).
- **`loki:term`** (`loki/term/`, package `loki_term`, registered by the runner): ANSI 16/256/TrueColor RGB styling (respecting `NO_COLOR`/`FORCE_COLOR`/TTY, enabling VT100 + UTF-8 on Windows), terminal size/cursor/alt-screen control, raw key input (`read_key`), `strip_ansi`/`visible_width`, and TUI widgets (`box`, `rule`, `table`, `progress_bar`, `spinner_frame`, `confirm`, `select`).
- **`loki:fs` zip/pak provider** (`loki/fs/zip.odin`): `fs.zip(path, writable = false)`, `fs.zip_create(path)`, and `fs.zip_bytes(binary)` implement `fs.Path` and `fs.File` over `.zip`/`.pak` archives via `core:archive/zip`.
- **`loki:time`** (`loki/time/`, package `loki_time`): `Date`, `Time`, `DateTime`, `TimeSpan`, `TimeZone` (UTC, local, IANA names, fixed offsets), ISO 8601 / RFC 3339 parsing, custom format tokens, and native OS locale display (`locale_windows.odin` using Win32 `GetDateFormatEx`/`GetTimeFormatEx`/`GetLocaleInfoEx`, `locale_posix.odin` fallback).
- **`std:cells`**: `Grid` is data; `Screen.show` (terminal) and `cells_ui.View.show` (a canvas texture) each compare it with a copy of the last one and draw only what changed. `pixel` is the `▀` of a cell: its colour, and the one behind it. A game gets only presses, since a terminal has no more. `term.full_screen` sets `loki.console_restore`; whoever prints an error or ends the program calls `loki.restore_console()` first (the runner, `sys.exit`, and `_loki_restore_console` in programs of `loki-tp`), as `defer` doesn't run after a runtime error. On Windows `os_wait_key` throws away events that `os_read_key` would skip, or that would wait. The size of the terminal and `wait_key` on Linux and macOS are only compiled, not tried.
- **Files that the user hands over** (`vm_give`, `is_given` in `loki/bastion.odin`): a `Bastion` with `takes_files` keeps a list, checked before its rules for `.Fs_Stat`, `.Fs_Open` and `.Fs_Mutate`, never for imports. The runner sets it for bundles and gives the arguments; `poll_event` gives what dialogs and drops bring. Bastions inside or around it are still asked. `absolute_path` (`root.odin`) also works for a file that doesn't exist yet: on Linux and macOS `os.get_absolute_path` fails there. A dialog drops names with a line break, as `Event.text` has one path per line.
- **Asking for permissions** (`tools/loki/ask.odin`): `loki.meta_asks` reads `[bastion]` of a bundle's `meta.toml`, and the answers go into its `loki_bastion.Profile` before `apply`. The form (`ask.loki`, `ask_ui.loki`) runs in a VM of its own with the `std` embedded in `loki`, never that of the bundle, and is gone before the program's VM is made. Everything from the bundle is hostile: hosts are plain ASCII and shortened from the front, other texts go through `clean`. An answer is a file `<id>/allowed/<SHA-256 of the bundle>.txt`, and only lines that the bundle asks for count. `has_desktop` decides about a window; with SDL's `dummy` driver it says no, or tests would wait for ever.
- **`std:forms`**: a `Form` is a `cells.Game`; `forms_ui.draw` shows the same fields with widgets, and shares the checks. `TypeField.replaced` (`__field_replaced`) makes the changed copy, as `set` can't change a packed struct, and would change what other values share. A secret field in a window is a text box of dots: `uncovered` works out from the caret what was typed.
- **Fonts**: `Font` of the SDL prelude (`load_font`, `builtin_font`; `id` 0 is the built-in one) and `font.Face` have the same methods, and x, y is the top left of the line for both. Code in Loki takes the interface `font.Font` (or `ui.Font`, a part of it) and never calls `draw_text` or `draw_string`, which stay for scripts that want the layer below. `draw_rows` (`loki/sdl3/core.odin`) puts the colour, scale and clip rectangle of the renderer back. Words are measured with `_advance` in `loki:ui`, not `width`, which has no gap after the last letter.
- **`std:font`, contrast and feet**: `trace` makes level strokes thinner and moves them outward by `Point.side`, so that they end where upright ones do. Feet are level strokes from `with_serifs`; `side` comes from the y of a line that letters stand on (0, 4, 12, 16).
- **`std:font`, `mono()`**: `advance` squeezes a letter by its strokes before they are drawn, so the lines stay as thick. `WIDER` has other strokes for `I l i j r 1`, and `SHAPES` the lines and blocks, drawn as pixels to the edge of the cell (`Drawn.ink`).
- **`loki:themes`** (`loki/ui/themes.loki`, registered with `loki:ui`): palettes only. It is built in because `loki:ui_themes` can't import `std:`. A palette has the values of the terminal; a function in `ui_themes.loki` is `from_palette(...) with {...}`, where the `with` has the sizes and the colours that differ in a window. A new theme: a palette and a line in `all()`, then if needed a function in `std/tui.loki` or `ui_themes.loki` (and a line in its `by_name` and `painter_for`). `bench/tests/themes.loki` checks that it can be read.
- **`loki:vm`** (`loki/modules/vm.odin`): VMs inside a script. It lives in `loki_modules` because a guest that isn't isolated gets every module. `vm_copy_value` moves values between two programs: the message encoding of `spawn` copies them, then `migrate_value(across = true)` maps their types by name and layout without adding types to the target, which running workers may be reading. A guest's `user_data` points to its `Guest`. `std` is embedded for guests that are isolated or in a bundle.
- **The bastion** (`loki/bastion.odin`, `loki/root.odin`, `loki/bastion/`; see [doc/API/runtime/bastion.md](doc/API/runtime/bastion.md)): `vm.bastion == nil` is the raw system. Otherwise `native_call`, which the VM, the JIT and `loki-tp`'s host calls all go through, asks it about natives marked with `vm_guard` or `vm_guard_path`, and gives them real paths. **Every new native that reaches the system needs one of those, or a call of `vm_path`/`vm_allows`; nothing checks that it has one**, so add a line to `bench/tests/bastion/escape.loki` as well. Bastions form a chain (`outer`), are shared by threads, and compare paths in the root of the VM they were set on. Handles are numbers that a script can make up, so databases, tables, connections and guests have an `Owner`. SQLite gets a VFS of its own for each guarded database (`sqlite_guard.odin`), because SQL and journals name files too.
- **`loki:sys`** (`loki/sys/`, package `loki_sys`, registered by the runner): `args()`, `env`/`has_env`/`set_env`, `cwd`/`chdir`, `exit`, `stdin`/`stdout`/`stderr` (`io.BinaryIO`), and `exec`. Runners pass args after `script.loki` (or `--`) to `sys.args()`, and lexer skips optional UTF-8 BOM + leading `#!` shebang lines.
- **`sdl:audio` OGG support:** `vendor:stb/vorbis` wired into `sound_load` (decodes `.ogg` alongside `.wav`, zero extra DLLs).

## Runner, build and tooling

**Runners & compiler:**
- **`loki.exe`** (`tools/loki/main.odin`): the only runner. `loki_modules.register` adds every module; the runner adds `std`, boots a bundle if it carries one, then loads the script and runs `-check`, `-test`, `-dis:fn`, `frame(float dt)` (game mode with hot reload) or `main()`. Without a script, or with `-i`, it starts the REPL (`loki/repl/repl.odin`).
- **Extensions** (`loki/extension.odin`): SDL3 is not registered at the start. `vm_load` compiles without it first; if that fails, or the script defines `frame()`, it tries each extension in turn (`time`: just `time()` and `sleep()`; `sdl`: SDL3, `loki:audio`, `loki:ui_sdl`, the frame clock) and keeps the first that compiles. If none does, `build_extended` picks the error of the one the script was written for. This also works at the prompt, in bundles and on hot reload. `loki-tp` has its own version, as it goes on to drop every module a program doesn't use.
- **Bundles** (`loki/bundle.odin`, `tools/loki/bundle.odin`; see [doc/API/runtime/fenrir.md](doc/API/runtime/fenrir.md)): `loki -bundle` compiles the program with an import hook that keeps every source it reads, and writes these with `assets` and `meta.toml` as a zip. Names in it start at the folder that all of them share, so imports from `../` work. Running one puts the sources in memory (`vm_load_bundle`; `@std/x` for collections), so nothing on the disk is imported, gives the rest of the zip to `vm_set_app_pack`, and applies the bastion unless the user allowed `system`. There is source in it and no bytecode, as the VM trusts bytecode. `loki-tp` uses the same `Bundle` for its host VM, without a file. What `vm_load` hands to a hook is in the compiler's arena: clone what you keep.
- **`loki-tp.exe`** (`tools/loki-tp/`: `main.odin`, `analyze.odin`, `emit.odin`, `query.odin`, `load.odin`, `runtime.odin`, `rt/`; see [doc/API/runtime/loki_tp.md](doc/API/runtime/loki_tp.md)): Loki-to-Odin transpiler + LLVM native compiler for the whole language, all modules, `frame()` programs and test blocks, using Loki's real frontend, forward CFG type inference, and Stackifier structured loop/block reconstruction (`-emit-odin`, `-keep-odin`, `-run`, `-test`, `-O0..-O3`, `-debug`, `-loki:dir`). How it fits together:
  - `load.odin` loads the script, first without SDL3, then with it if that fails or it has `frame()`. If the script calls native module functions, it is loaded once more with only the modules it needs, from virtual paths (`@app/`, `@col/`).
  - `loki/infer.odin` (`analyze.odin` only gives it shorter names) finds the reachable functions and the type of every stack slot. The compiler helps with `Func.type_hints` (where a null or a concrete value becomes a class or interface).
  - `emit.odin` and `query.odin` write the code. `\x01` in emitted text stands for the place in the script and becomes an index into `_loki_sites`, for error messages. Types, functions and sites are described in tables at the end of the file, which drive printing, comparing, messages, and the conversion for native calls.
  - `rt/` is the runtime, a normal Odin package (`odin check tools/loki-tp/rt -no-entry-point`); `runtime.odin` copies what is below the `//---` marker of each file. `rt/gc.odin` is a conservative mark and sweep heap per thread. `rt/host.odin` calls native functions: it loads the embedded source with `run_init = false`, so types and functions have the same numbers, and converts values both ways through `loki/host.odin`. No bytecode runs.
  - A new opcode needs a case in `tp_step` (infer) and `emit_ins_raw` (emit). A new native function needs nothing. A new module goes into the lists in `load.odin`.

- `frame(float dt)` present: game mode. Optional `init()` (false aborts), `tick()` at a fixed rate, `shutdown()`. Hot reload of every source file; a runtime error pauses until a fix is saved.
- otherwise `main()`: called once, an `int` result is the exit code.

Options (`-fps` and `-tick` are `loki.exe` only): `-fps:N` (cap; vsync off while capped, paced with `SDL_DelayPrecise`, resync if more than 4 periods behind), `-tick:N` (default 60), `-collection:name=dir`, `-bastion:...` (see The bastion), `-check` (compile only), `-test` (run all `test "..." { ... }` blocks), `-repl` / `-i`, `-jit` / `-no-jit` (toggle automatic x86-64 numeric JIT, on by default), `-dis:function` (bytecode + JIT compile status/reason). Fixed-tick loop: an accumulator of real dt, at most 8 ticks per frame (more drops the backlog), `tick_alpha` = leftover / step. Script globals from the runner: `set_fps(int)`, `set_tick_rate(int)`, `tick_alpha()`, `ticks()`, `fps()`. Scripts that use them only run under the runner.

**Build.** `build.bat` (Windows) builds `loki.exe` (`tools\loki`) and `loki-tp.exe` (`tools\loki-tp`) with `-o:speed` (extra flags are passed on, so `-debug` works, but a second `-o:` fails with “Previous flag set”), finds Odin with `odin root`, and xcopies `SDL3.dll`, `vendor\sdl3\image\*.dll` and `vendor\sdl3\ttf\*.dll` into `bin\`. The DLLs are linked with `/DELAYLOAD`, so they are loaded at the first SDL call; `sdl_ready` in `loki/modules` checks for them first, because a missing one would then crash. `build.sh` builds `bin/loki` and `bin/loki-tp` with `-o:speed`. `loki-tp` looks for `std` and for Loki's source next to itself, one folder up, and in the current folder, so it works from `bin/`.

**Other hosts.** `examples/sdl/main.odin` is the smallest SDL host with hot reload.

**Solids** (`loki:csg`): a boolean makes a BSP tree of each solid, which is a flat array and only answers "inside or outside" (no depth limit: a ball gives a chain as long as it has faces). `sift` cuts the faces of one by the tree of the other, with a `Rule` for faces in the same plane. A face of which all pieces survive comes back whole, and `join` merges neighbours in one plane if material, colour, normals and texture mapping agree and the result is convex. This removes corners that neighbours may still have, so `seal` puts them back when a mesh or file is made; `triangulate` then avoids flat triangles. `Solid_Data.boxes` is a tree of boxes for collision, made on first use. Solids and maps stay at one place in memory and belong to the thread that made them (`same_thread`), so spawned functions can make their own. `bench/tests/csg.loki` checks volume, closedness, triangle counts and collision; `bench/tests/csg_map.loki` checks the files it writes and `.map` files: loading, stairs, triggers.

**VS Code extension** (`tools/vscode-loki`, version 0.4.9; `build-vsix.ps1` makes `loki-language-0.4.9.vsix`): TextMate grammar `source.loki` (full syntax including `class`/`struct`/`with`, sized scalars `i8`..`u64`/`f32`/`f64`, `sizeof`/`from_bytes`, generics `<T>`, `T!`, `const`, `defer`, `yield`, `try`, `catch`, `switch!`, `test`, `@tag` annotations, `?.`/`??`, `|>` pipes & `from` query stages, raw backtick strings, `0b` binary literals, `#!` shebangs, `import` collections, types, enums, method calls, ternaries), dark/light `.loki` SVG file icons + 128×128 extension icon, language configuration (incl. backtick pairs), and snippets (incl. `loki:audio`, `trycatch`, `test`, `defer`, `query`, `switch!`, `typeswitch`). Install: `code --install-extension loki-language-0.4.9.vsix`.

**Shaders** (`tools/shaders`): `compile.bat` / `compile.sh` compile every `.vert`/`.frag` in a folder with `glslc` or `glslangValidator` (Vulkan SDK). SDL SPIR-V binding rules: vertex samplers set 0, vertex uniforms set 1, fragment samplers set 2, fragment uniforms set 3; entry point `main`.

**Apps** (`apps/`): whole games and tools, to play and to give away. **Examples** (`examples/`): small programs that each show how something is done, and viewers for the modules of std. A new game goes to `apps`, a new pattern to `examples`. An app has a `meta.toml` with an `id`, finds its files with `loki:app` or `std:saves`, and has to work as a folder, as a bundle (`loki -bundle apps/heist`) and with `loki-tp`.

| App | Run with | Shows |
| --- | --- | --- |
| `loderunner/` | runner | 3 levels, each with its own walls and backdrop (`dress`), digging, guards, `tuning()`. Title, pause and end are `Place`s of `std:scene`; `Mode` says what goes on in the game. `draw_people` makes the runner and the guards from text (`std:sprites`), one row of `poses` for each of the `CLOTHES` |
| `platformer/platformer.loki` | runner | 2D platformer with shooting on `std:actions`, `std:2d/physics2d`, `std:2d/camera2d`, `std:sprites`, `std:audio/sfx`, `std:2d/particles2d`, `std:font`, `std:tween`, `std:2d/popups`, `std:scene` and `std:saves`. `levels.loki`: the levels as text. `play.loki`: the rules, without a window; it reports what happened as `news`, and its tests search each level for a way out with the real movement (`way_out`), so a changed level or jump that can't be done fails. `platformer.loki`: window, keys, drawing (`paint` puts all sprites in one sheet: the hero from text, and monsters by seed for each level), and `show`, which turns the news into sounds, particles, popups and stops. Title, pause and end are `Place`s of a `scene.Stage`: `enter` sets each up, `choose` does what its menu says, `run` is the game. `tunes.loki`: a tune for each level as chords and melodies in text (`Tune`), and `compose`, which works out the bass, the arpeggio and the second voice from the chords; its tests check that the melodies fit the chords and that every part is heard |
| `roguelike/roguelike.loki` | runner | The Crown Below: turn-based, eight floors, on `std:procgen` and `std:nav`. `rules.loki`: everything without a window. `act` takes a `Want` and leaves `news`; each turn has dice of its own (`dice(seed, turn)`), so `Saved` needs no state of them, and a floor is built again from the seed. All monsters follow one `Flow`; who finds the way blocked asks `route`. `explore` is a flow to the edge of what is known, for the player's Tab and for `bot`, which plays whole games in the tests; `STATISTICS` prints how far it gets (it wins about 1 in 5), which is how the monsters were weighed. `roguelike.loki`: tiles, monsters and things in one sheet, light by `tint_texture`, movement between turns from `was` to `at` in `STEP` seconds. `tunes.loki`: music from the seed in four moods |
| `dungeon/dungeon.loki` | runner | Emberdeep: first person, six floors, on `std:procgen`, `std:nav`, `std:3d/grid3d`, `player3d`, `shooter3d`, `weapons` and `world` (`indoors`). `rules.loki`: everything without a window; `update(input, dt)` leaves `news`. All weapons are presets of `shooter3d` with other numbers, for monsters too (`theirs`, a second `System` whose target is the hero). A `Bot` plays it in the tests and is how it was weighed: of eight games it wins seven on easy, three on normal and none on hard. Monsters are billboards that move by code (`draw_foe`); music is `../roguelike/tunes.loki` |
| `speed/speed.loki` | runner | anti-gravity racer: `track` (std:spline), a chase camera (`std:3d/camera3d`), effects (`scene.fancy`, in the menu: normal maps, reflections, shadows, GPU sparks, bloom) in the frame of `std:3d/world`, whose sun sets while you race (`scene.set_sky`), `race` (the simulation in track space, fixed 120 Hz steps, with `test` blocks that run whole races), `scene`, `hud` (`text` draws with two faces of `std:font`), `speed.loki` (a `Stage` of `std:scene`, imported as `stages` because the game has a `scene` of its own; `race.phase` is the state of the simulation, which also runs behind the title), `sound` (a turbine and wind that follow the ship through `throttle`, the nearest rival with a flanger, weapons; has tests), `band` (two tunes of 64 bars in `std:audio/score`, one a race, on tracks `MUSIC` up; a bus ducked by the BOOM track and muffled in a pause) |
| `noise_fly/noise_fly.loki` | runner | endless 3D flight (a `player3d.Pilot`; the autopilot keeps the height itself) over four worlds, with `meadow.loki` for what grows on the ground of each land, `waters.loki` for its lakes and sea and for what the weather leaves on it, chunks built by spawned functions. `terrain.loki` makes shapes, a mesh for each material slot of a chunk; `look.loki` has the materials (`specs`), what reflects, lamps, what floats in the air, and grading. `skies.loki` has the `world.World`: a climate, hour and first weather for each land; `fly.loki` gives its passes (`draw_pass`, `draw_low`, `draw_clear`, `draw_air`). `sets.loki` (no graphics, has tests) gives each sub-category of `std:shiny` a land, sky, weather and liquid, and deals its recipes to the material slots; `look.wear_set` makes them; what moves has loops, shown by `look.move`. What stands on natural land is a `terrain.Plant` in the config (so the worker knows it): `sets.plant_of` picks it, `sets.plant_skins` says what wood and leaves are made of, `Grove` builds it with its colliders. The city is planned by `terrain.city_lot`, which the map and the rings ask too; `Builder` makes each `Lot`. `prefabs.loki` (no graphics, has tests) carves the big things with `loki:csg`: a `near` and a `far` mesh and the Solid to crash into. Each thread makes its own on first use (`get`). Which stands where is a `terrain.Place`, that follows from the seed alone (`place_in`), so that `opening_near` can hang sky rings in openings before a chunk is built; `slot_of` gives a prefab's material its slot in each world. A new prefab needs a row in `prefabs.table()`, a `case` in `shape` and a place in `old_place`, `wild_place`, `iron_place` or `city_place`. A new sub-category needs a row in `sets.table()`; its `haze` gives a land air of its own (seabed, cave). `F` switches the effects, `[` `]` the sets. Title, pause and wreck are `Place`s of a `Stage` (`stages`, `enter`, `choose`): behind the title the autopilot flies, and in a pause `step_dt` is 0. `sound.loki` (has tests) has wind, the ship, weather and what lies below (`set_place`), rings and explosions. `band.loki` (has tests) has the music: tunes in `std:audio/score` for three worlds with a `hire_*` for the instruments and effects of each, and on natural land chords and phrases made up as it goes, where `land_of` gives each set its own melody instrument, beat and echo. A chunk is only drawn in the land it was made for (`Chunk.theme`), as slot numbers mean other things in another |
| `daft/daft.loki` | runner | voxel sandbox. On foot it is a `player3d.Walker` with a mover of its own, `through_blocks`; flying is the game's. `blocks.loki` (no graphics, has tests) has the block types and the atlas: the game's own tiles, or any sub-category of `std:shiny` dealt to the blocks by `deal`. `daft.wear` swaps only the atlas, so the world stays; `blocks.painter` paints the other frames of its loop in a thread (`Easel`). `world.loki` has terrain, meshes, and the blocks as text for saving (`pack`). `daft.bring(slot)` loads or makes a world and `keep` saves it with the player and the hour (`Saved`, in `std:saves`): on F5, on leaving, and when the window closes. The mouse is caught only while `captured()`. `sfx.loki` (has tests) has a sound for each `Material`, `material_of` a block, and `update(dt, Place)`: wind, water, crickets, an echo in caves, a low-pass under water. `skies.loki` has the running day, the weather and the climate for each set of textures. `tunes.loki` (has tests) has the piano pieces for each time of day, and the pauses between them |
| `heist/heist.loki` | runner | The Night Shift: a small game of sneaking on `std:coro`. `night.loki`: the story, the talks and the guards as scripts, without a window, with a bot that wins it in the tests. `heist.loki` draws what they say |
| `tracker/tracker.loki` | runner | a tracker: 8 tracks, 8 patterns of 64 bars, all presets (`presets.loki`) and effects (`fx_panel.loki`); `model.loki` plays, saves and loads |

**Shared assets.** `assets/` in the root is a store for whoever writes a program, not for programs: they see only their own `assets/`, so copy the files over (with their licence, such as `assets/fonts/OFL.txt`), and only those in use. Git ignores the store, so a fresh clone doesn't have it; the copies in `apps/NAME/assets/` are committed.

**Examples.** Each folder, of an app too, runs by its name (`loki examples/hello`): keep the script named after the folder, or say `main` in a `meta.toml` where a folder has several programs. People and small models copy from the examples, so they use the newest syntax: `switch` on `ev.key`, `with`, `for (int i, T x : xs)`, comprehensions, and one table of structs (functions as fields too) rather than lists side by side. An example that grows gets a second file. [ai.md](ai.md) says which one to read for what: keep that table right when a folder comes or goes.

| Example | Run with | Shows |
| --- | --- | --- |
| `hello/` | runner | `main()` mode, local module, std |
| `sdl/sdl.loki` | runner or `odin run examples/sdl` | dodge game, 2D, with planets and a night sky from recipes. The smallest whole game on `std:scene`, `std:actions`, `std:saves` and the others; all of it runs in `frame`, as `examples/sdl/main.odin` calls no `tick` |
| `particles/particles.loki` | runner | every `Kind` of `std:2d/particles2d` in a cell, and as a trail behind the mouse |
| `cells/cells.loki`, `cells/window.loki` | runner | Snake, falling blocks and a menu as `cells.Game`s, in the terminal and in a window |
| `forms/forms.loki`, `forms/window.loki` | runner | one form for a struct, in the terminal and in a window |
| `fonts/fonts.loki` | runner | specimen of `std:font`: type a text, and change its `Look` with the arrow keys |
| `sfx/sfx.loki` | runner | sound board of `std:audio/sfx`: a row for each kind, a column for each seed |
| `sprites/sprites.loki` | runner | gallery of `std:sprites`: monsters, ships, items and what can be done with one; pointing at a sprite shows its call |
| `procgen/procgen.loki` | runner | viewer for `std:procgen`: rooms, caves, mines and points, their settings, distances from the start, what is scattered; shows the call |
| `nav/nav.loki` | runner | sixty rats in a dark dungeon follow one flow of `std:nav`, or flee; `Eyes` for what is lit and remembered; the route to the mouse; arrows for the flow |
| `3d/scene.loki` | runner | g3d scene, custom wave shader in the same pass, HUD, gamepad, panned sounds, hum loop |
| `3d/playground.loki` | runner | the `Walker`, `Pilot` and `Racer` of `std:3d/player3d` in one landscape (keys 1-4), with the basics, everything or something else (B); arguments pick them. A meadow with `std:3d/groundcover`, a lake with `std:3d/water`, snow (N) and rain (M). The land and what `player3d.World` asks about it are in `playground_land.loki` |
| `3d/shore.loki` | runner | a bay with boats for `std:3d/water` (1-5: which water) and `g3d.coat`/`wet` (6-9, R); arguments pick them |
| `sky/sky.loki` | runner | an island under `std:3d/sky`, in the frame of `std:3d/world`: keys for the hour, month, climate, weather, lightning and indoors; arguments pick them (`temperate storm 21`) |
| `3d/cameras.loki` | runner | every preset of `std:3d/camera3d` under a key, with walls and clicking on the ground; an argument picks the first |
| `csg/csg.loki` | runner | a `.map` level to walk through with a `player3d.Walker` (keys 1-4: basic, first person, third person, Quake), with a jump pad, and a monument made with `loki:csg` that `E` exports |
| `shiny/shiny.loki` | runner | gallery of `std:shiny`: pictures, a repeated tile, an endless plane in chunks |
| `foliage/foliage.loki` | runner | interactive 3D studio for all 13 `std:3d/foliage` L-system species, LOD & leaf-style overrides, alpha-cutout textures, trunk colliders, mixed instanced forest grove, and `.obj` export; the grove is a module, `grove.loki` |
| `shooter/shooter.loki` | runner | interactive 3D weapon range for `std:3d/shooter3d` + `std:3d/weapons` on `std:3d/world` + `std:3d/player3d` + `loki:csg`: animated Left/Center/Right 3D viewmodels (`H`), recoil/reload/switch/bob, all 27 presets + custom one-line weapon; the arena and its dummies are a module, `range.loki` |
| `effects/effects.loki` | runner | a street at night with every effect of `g3d` materials and `sdl:effects`, and a key to switch each off |
| `files`, `saving`, `types`, `chat`, `cli`, `data` | runner | files, serialisation, reflection, networking, terminal UI, queries |
| `generators/generators.loki` | runner | `yield`: primes, permutations, the lines of a file (`TryIter`), a sort step by step |
| `pathfinding/` | runner | A* with `std:queue`, `std:set` and `std:signal` |
| `mqtt_data/mqtt_data.loki` | runner | JSON from an MQTT broker into a columnar table |
| `words/words.loki` | runner, bundle | a tool that uses the files named as arguments, also when it is locked |
| `permissions/permissions.loki` | runner, bundle | `[bastion]` in `meta.toml`: a program that asks for a server and works without |
| `sandbox/sandbox.loki` | runner | the bastion: two mods with a policy, one tries to get out |
| `plugins/plugins.loki` | runner | `loki:vm`: isolated plugins, one that doesn't compile, one that fails |
| `synth/song.loki` | runner | 4-bar tracker song, keyboard on A..K, drive 1/2, reverb 3/4, Tab cycles fps cap, meters in `tick()` |
| `synth/fm_strings.loki`, `synth/percussion.loki` | runner | the FM and string presets, and the drums, mallets, shakers and cymbals: a groove on Space, and the presets on the keys; `piano.loki` is the keyboard that three of these share |
| `synth/fx_rack.loki`, `synth/living.loki` | runner | eleven effects, switched by keys; motors, weather and voices on a bus that thunder ducks |
| `synth/soundscape.loki` | runner | winds, wavetables and grains, with shimmer, tape, formants and sound that moves around the listener |
| `ui/ui_demo.loki` | runner | 2D widget gallery, Z-ordered windows, live draw plugin & theme switcher, custom `NeonPainter`, JSON theme round-trip |
| `ui/ui_3d_demo.loki` | runner | 3D scene showcasing all 3 pluggable UI renderers: 2D HUD, direct batched `sdl:gpu`, and diegetic 3D `CanvasRenderer` panel |
| `asm/asm.loki` | runner | x86-64 assembly, reusable W^X `CodeBuf` (Fibonacci + SSE2 distance), and ELF64/PE64 emission |

## Verification, risks and Odin pitfalls


The compiler can't see a mismatch between an `extern` declaration in a module's Loki source and its native: both the name and the number of arguments have to be checked by hand.

**Known risks, most likely first:**

1. 3D on other GPUs and drivers (it works on Windows with an AMD Radeon): wrapping target textures with `SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER` (STATIC access, ABGR8888), and submission ordering between pass command buffers and the GPU renderer. Winding: if meshes look inside out, flip `front_face` in `gpu.odin` `pipeline_variant`.
2. `loki:audio` and the runner clock: verified offline DSP rendering & compilation; live playback feel still worth a quick listen, as are the levels of the new instruments in `noise_fly`, `daft` and `speed`: and their new music: they were set by measuring.
3. Audio: `audio_update` only runs on `poll_event`/`present`; a script that never calls either never recycles voices.
4. `vm_new_slice` returns null when the program has no slice type of that element; natives returning `float[]`/`string[]` rely on the module declaring one.
5. g3d sorts see-through things by the middle of their meshes, and only after `sort()`: large ones that go through each other still come out wrong, as do particles and beams of `sdl:effects`, which are drawn when they are called.
6. `==` on two `Any` values (`same_ref` in `loki/vm.odin`) compares raw bits, so equal strings can differ and `0 == false` is true.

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

## Decisions and preferences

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
| Error causes | `error(kind, message, instigator)`; the instigator may be `null`. The compiler and `error_instigator` rely on the order of `Error`'s fields |
| Failures | return `T!` (`vm_fail` with an `ErrorKind`) for anything outside the script: OS, GPU, I/O, network, bad data. `vm_raise` only for bugs in the script: null or freed handles, bad indices, calls in the wrong order. Per-frame drawing calls stay `void` |
| Streams | `BinaryIO` is the low level interface; text goes through `StringIO` on top |
| Backends | two: the bytecode VM with its numeric JIT, and `loki-tp`. A native compiler of our own (`loki-c -native`) was removed on 2026-12-30: too much code to maintain; it is in git up to `56f86d9` |
| Giving programs away | `.fenrir`, run locked by `loki`, or a native executable from `loki-tp`. `loki-c`, which put the scripts behind a copy of `loki`, was removed on 2026-12-30: virus scanners took its executables for malware, and nothing locked them |
| Left out on purpose | operator overloading and metatables, class inheritance, implicit truthiness, multiple return values |

**Working preferences.** The user is on Windows (PowerShell, `C:\Users\bwarf\Code\loki`), and now has Claude edit, build and test in the repository directly, instead of exchanging `loki.zip` files and pasted errors. They like complete features in one go (code, example, README, grammar), and asking first only when a choice really matters.
