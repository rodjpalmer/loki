# Loki language: todo and roadmap

Updated Dec 28, 2026 · companion to [Loki language design and handover.md](Loki%20language%20design%20and%20handover.md)


## 0. Priorities

- unify odin and odin-cli with ability to import modules like sdl at runtime
- vm_exec(src) .. run odin vm inside odin.
- unified odin can now be root jailed into a subdirectory, using a new fs implementation
- errors can inherit from each other  - error(code,message,instigator) which can be nullable 
- refactor project so that
  * all dll's and exe's go into a new bin/ folder
  * move test into bench directory, build an entry point 
  * simplify the 4 Loki Language documents into handover.md and todo.md - remove all done items from both of these
  * io command stream(from_binary_io,to_binary_io, bufsiz) ideally some helpers to get an efficient bufsiz to work with for that transfer.
- query language - pluggable engines beyond sqlite (postgres, blah)
- 

## 1. The `T!` refactor (done)

Core language support (`T!`, `Error`, `ErrorKind`, `try`, `catch (e)`, `error(...)`, `vm_fail`) is in place and already used across `loki/api.odin` (`parse_int`, `parse_float`), `loki/io.odin`, `loki/serial.odin` (`loki:json`, `loki:pack`), `loki/fs/fs.odin`, `loki/net/net.odin`, `loki/sdl3/files.odin`, `loki/sdl3/audio.odin` (`load`), `loki/sdl3/core.odin` (`window_open`, `window_open_3d`), `loki/sdl3/desktop.odin` (`set_icon`, `open_url`), `loki/sdl3/gpu.odin` (`load_shader`), and `loki/sdl3/g3d.odin` (`load_obj`).

**Convention to keep consistent:**
- **Return `T!` (`vm_fail` with `ErrorKind`)** for external, OS, GPU, I/O, network, or data-format failures.
- **Use `vm_raise`** only for script bugs (null/freed handles, out-of-range indices, wrong lifecycle call such as drawing outside a pass).

**Sites reviewed and converted:**
- [x] `loki/sdl3/gpu.odin`: `create_pipeline`, `create_target`, `window_target`, and `resize_target` converted to `T!` (`vm_fail` on `SDL.GetError()`); `begin` kept `void` for per-frame ergonomics.
- [x] `loki/sdl3/g3d.odin`: audited (`load_obj` already `Mesh!`; per-frame `begin`/`draw` kept `void`).
- [x] `loki/audio/synth.odin`: `note_number` (`int!`) and `pattern` (`void!`) converted to `T!` on bad input; live `note`/`play_song` kept `void`.
- [x] Audit `loki/sdl3/core.odin`, `loki/sdl3/desktop.odin`, `doc/API/*.md`, and all runner examples (`3d/scene`, `chat`, `files`, `loderunner`, `saving`, `sdl/game`, `synth/song`, `types` all pass `-check` and console examples run cleanly).

## 2. Open items carried over from handover

- [ ] Optional Lode Runner follow-up: stop guards climbing out of a hole into a player standing on their head.
- [ ] Optional: sort transparent `sdl:g3d` draws back to front.
- [x] Optional: add a `.loki` file icon and `loki:audio` snippets to `tools/vscode-loki` (updated to v0.4.0 with dark/light SVG `.loki` file icons, extension icon, full grammar coverage for `class`/`struct`/`with`, generics `<T>` (including nested generics), fixed arrays `T[N]`, sized scalars `i8`..`u64`/`f32`/`f64`, `sizeof`/`from_bytes`, `T!`, `const`, `defer`, `?.`/`??`, `@tag`, `switch!`, `test`, `|>`/`from ... as`/`join ... on`/`order ... asc|desc` queries and aggregates, raw strings, `0b` literals, `#!` shebangs, and snippets for `loki:audio`, `loki:ui`, `sdl:g3d`, `loki:asm`, `loki:math`, `loki:markdown`, `loki:data`, generics, and POD structs, packaged as `loki-language-0.4.0.vsix` via `build-vsix.ps1`).
- [x] Optional: OGG Vorbis music streaming (implemented via `vendor:stb/vorbis` in `loki/sdl3/audio.odin`, zero extra DLLs).

## 3. Candidate features from Odin `core:` (zero extra DLLs, cross-platform)

All packages below were confirmed present in the local Odin installation (`odin root`).

- [x] **Compression** — `loki:compress` (`loki/compress.odin`, `core:compress/lz4`, `core:compress/deflate`): `lz4_compress`/`decompress`, `zlib_compress`/`decompress`, `gzip_compress`/`decompress`, returning `binary!`.
- [x] **Archive-backed `fs` provider** — `loki/fs/zip.odin` (`core:archive/zip`): `fs.zip(path, writable = false)`, `fs.zip_create(path)`, and `fs.zip_bytes(binary)` implement `fs.Path` and `fs.File` over `.zip`/`.pak` archives (and in-memory zip blobs).
- [x] **Game math, procedural noise suite, & seedable RNG** — `loki:math` (`loki/math_mod.odin`, `core:math/noise`, `core:math/ease`): `noise1`/`2`/`3`/`4`, `noise2_01`/`noise3_01`, `fbm2`/`3`, `ridged2`/`3`, `billow2`/`3`, `warp2`/`3`, 2D/3D `worley2`/`worley2_sample`/`worley3` (`Euclidean`/`Manhattan`/`Chebyshev`, `F1`/`F2`/`F2MinusF1`/`CellValue`), seamless `tileable_noise2`/`tileable_fbm2`, native packed `f32[]` `noise_grid2`, `ease(Ease, t)`, and deterministic serializable `math.Rng` (`rng(seed)`, `next_range`, `next_gaussian`).
- [x] **Encodings** — `loki:encode` (`loki/encode.odin`): `base64_encode`/`decode`, `base64_url_encode`/`decode`, `hex_encode`/`decode`, `csv_parse`/`encode`, `ini_parse` (XML still optional).
- [x] **`loki:uuid` (UUID support)** — `loki/uuid.odin` (`core:encoding/uuid`): `v4()`, `v7()`, `nil_uuid()`, `parse(string) -> UUID!`, `from_bytes(binary) -> UUID!`, `to_string()`, `version()`, `time_ms()`, `equals()`.
- [x] **Hashing & checksums** — included in `loki:encode`: `crc32`, `fnv64`, `sha256`/`sha256_hex`, `blake2b`/`blake2b_hex` (`core:hash`, `core:crypto/hash`).
- [x] **TLS, HTTP/WebSockets & Messaging Queues** — `loki/net/` (`core:crypto/tls`, `core:crypto/cert_store`, zero DLLs):
  - `net.connect_tls(host, port, insecure = false)` upgrades `loki:net` with TLS 1.3 and OS certificate store verification.
  - **`loki:http`** (`loki/net/http.odin`): HTTP/1.1 + HTTPS client (`get`, `post`, `post_json`, `put`, `del`, chunked decoding, redirects) and RFC 6455 WebSocket (`ws://`/`wss://`) client (unlocks AWS SQS, GCP Pub/Sub, ClickHouse HTTP, REST APIs, and live browser dashboards).
  - **`loki:nats`** (`loki/net/nats.odin`): NATS Core pub/sub, queue groups, and `_INBOX.*` request-reply over TCP/TLS.
  - **`loki:redis`** (`loki/net/redis.odin`): Redis / Valkey RESP2 client (KV, lists, pub/sub, and Redis Streams `XADD`/`XREAD`) over TCP/TLS.
  - **`loki:mqtt`** (`loki/net/mqtt.odin`): MQTT 3.1.1 client (QoS 0/1, pub/sub, keepalive ping) over TCP/TLS.
  - *(Optional later: `core:crypto/chacha20poly1305` / `ed25519` for encrypted saves or signed asset packs; `librdkafka` / AMQP only if needed.)*
- [x] **Regex** — `loki:regex` (`loki/regex.odin`, `core:text/regex`, zero DLLs, thread-safe): `compile`, `is_match`, `find`, `find_all`, `replace`, `replace_all`, `split`, flags `i`/`m`/`u`/`x`, returning `T!` on bad patterns/flags.
- [x] **`loki:time` (Date, Time, DateTime, TimeSpan + locale display)** — `loki/time/` (`time.odin`, `locale_windows.odin`, `locale_posix.odin`, zero DLLs, thread-safe): `Date`, `Time`, `DateTime`, `TimeSpan`, `TimeZone` (UTC, local, IANA, fixed offsets), ISO 8601 / RFC 3339 parsing, custom format tokens, and native OS locale display (`format_locale`, `system_locale`, `month_names`, `weekday_names`, `uses_24h_clock`).
- [ ] **Path helpers** — `core:path/slashpath`, `core:path/filepath`
  - Cross-platform path joining, normalization, and extension utilities for `loki:fs` and `loki/module.odin`.

## 4. Candidate features from Odin `vendor:` (confirmed in local install)

Keep heavy or specialized bindings as separate opt-in packages (matching `loki/fs`, `loki/net`, `loki/audio`) so minimal hosts stay small.

- [x] **OGG Vorbis decoding** — `vendor:stb/vorbis` wired into `loki/sdl3/audio.odin` (`audio.load` / `load_sound` support `.ogg` alongside `.wav`, zero extra DLLs).
- [ ] **UDP / game networking** — `vendor:ENet`
  - Fills the gap left by TCP-only `loki:net` with reliable/unreliable channels, fragmentation, and low-latency state sync.
- [x] **glTF 2.0 / `.glb` loading** — `loki/sdl3/gltf.odin` (`vendor:cgltf`): `g3d.load_gltf_mesh`, `g3d.load_gltf`, `g3d.draw_model`, `g3d.free_model`, preserving node world transforms, PBR base colors, and embedded/external textures (skeletal animation still optional).
- [ ] **2D / 3D physics** — `vendor:box2d` (and `vendor:box3d`)
  - Rigid bodies, joints, raycasts, and collision events as an opt-in module.
- [x] **Immediate-mode / pluggable widget UI** — `loki:ui`, `loki:ui_themes`, `loki:ui_sdl` (`loki/ui/`, inspired by `microui` + GTK): Z-ordered windows, GTK containers (`vbox`/`hbox`/`panel`/`tabs`/`header`), microui rows/columns, value-struct `Theme` (`with` + JSON), separate pluggable `Painter` draw plugins (`ModernPainter`, `ClassicPainter`, `MinimalPainter`, or user plugins), and 3 pluggable SDL3 renderers (`Renderer2D`, offscreen `CanvasRenderer` for 3D diegetic panels, and batched MSAA `GpuRenderer`). See [doc/API/ui.md](doc/API/ui.md).
- [ ] **Atlas packing** — `vendor:stb/rect_pack`
  - Runtime sprite/glyph atlas packing for 2D/UI tooling.
- [x] **Markdown parsing & rendering** — `loki:markdown` (`loki/markdown/markdown.odin`, statically-linked `vendor:commonmark`, zero extra DLLs, registered in both `loki` and `loki-cli`): `to_html` (safe/unsafe + smart punctuation), `to_xml`, `to_latex`, `to_man`, `format`, `to_plain`, styled terminal `to_ansi(md, width, color)`, and full AST `parse(md) -> Node` (`headings()`, `links()`, `plain_text()`). See [doc/API/markdown.md](doc/API/markdown.md).
- [ ] **HTTP/HTTPS client (cURL)** — `vendor:curl` *(mostly superseded by zero-DLL `loki:http` on `loki:net` + `core:crypto/tls`; only needed if HTTP/2 or exotic curl features are required)*.
- [ ] **Rollback netcode** — `vendor:ggpo`
  - Niche, for fighting/arcade multiplayer if ever needed.
- [x] **`loki:sqlite` / `loki:data` (SQLite3 + high-frequency ClickHouse/Arrow columnar engine + query language)**
  - Implemented in `loki/data/` (`import "loki:data"`) with dynamic `core:dynlib` SQLite loading (`sqlite3.dll` → Windows built-in `winsqlite3.dll`), Arrow-aligned columnar segments with 4,096-row zone maps + delta/LZ4 persistence + LTTB downsampling + `pack_f32` → `gpu.vertex_buffer_bytes()`, and unified `from ... |> ...` + comprehension syntax. See [doc/API/data.md](doc/API/data.md).

## 5. Language, VM, and tooling gaps (vs. Lua / GDScript)

Loki already covers static typing, duck-typed interfaces, `enum` + pattern-matching `switch` (with grapheme `like`/`ilike`), explicit `T!` results with `try`/`catch (e)`, OS-thread `spawn` + `MessageQueue`, and hot reload. The main gaps remaining:

### High impact
- [x] **Full call-stack tracebacks** — `vm_raise` in `loki/vm.odin` now appends full caller frame tracebacks (`called from file:line in func()`).
- [ ] **Coroutines / `yield` / `await`** — lightweight single-threaded frame-stepped pauses for cutscenes, dialogue, AI behaviors, and async waits (distinct from OS-thread `spawn`).
- [x] **`defer`** — LIFO scope cleanup (`file.close()`, `conn.close()`, `gpu.end()`) on block exit, `return` (after capturing return expression), `try` error propagation, `break`, and `continue`.
- [x] **String formatting** — built-in `format(tmpl, ...)` supporting both `{}` / `{:.2f}` / `{:X}` and `%s`/`%d`/`%f`/`%x`/`%v` (including enum names & runes).
- [x] **`const` / read-only constants** — read-only globals & locals (`PI`/`TAU` now `const`); reassigning is a compile error and `const` globals re-run their initializer on hot reload instead of keeping stale values.
- [x] **Built-in `sort(slice)` / `sort(slice, cmp)`** — stable in-place merge sort for primitive slices and arbitrary `T[]` with `fn(T, T) -> bool`.
- [x] **`assert(cond)` / `assert(cond, msg)`** — invariant checks raising runtime errors with full call-stack tracebacks.
- [ ] **Debugger / profiler / LSP** — step debugging, breakpoints, and autocomplete/go-to-definition beyond the TextMate grammar.

### Medium priority
- [x] **Default parameter values** *(named arguments still open)* — trailing default parameter expressions on functions and methods (evaluated in the callee's module scope).
- [x] **Missing math constants & helpers** — `PI`, `TAU`, `asin`, `acos`, `log`, `log2`, `log10`, `exp`, `sign`, `move_toward`, `remap`, `wrap`, `is_nan`, `is_inf`, plus `rand_seed(int)`.
- [ ] **Instruction-budget / interrupt hook** — lets embedding hosts cap per-frame work or abort infinite loops (sandboxing, like Lua's `debug.sethook`).
- [ ] **Enum / `Any` formatting & runtime tag awareness** — enums and runes are untagged ints at runtime. `print(mode)` shows the member name where the type is known, but an enum held in an `Any` (or printed through reflection) shows a number.
- [ ] **Labeled `break`/`continue` and `do { ... } while`** — minor ergonomics for nested grid loops.
- [ ] **Bytecode serialization / caching** — optional compiled script output for shipping without source or faster startup.
- [x] **Watch out for slice-parameter `push` footgun** — compiler warning channel (`prog.warnings` / `vm_warnings`) added; warns whenever a function or lambda calls `.push`/`.pop`/`.remove`/`.clear` on a slice parameter without returning or storing the updated slice header.

### Deliberate non-goals (skip copying from Lua / GDScript)
- Metatables / operator overloading (hurts readability and VM speed; keep explicit methods + interfaces).
- Dynamic class inheritance / `extends` (structs + interfaces + self-binding function fields cover polymorphism).
- Implicit truthiness / dynamic typing (explicit `bool` and static typing are strengths).
- General multiple return values (`T!` + structs cover most use cases cleanly).

## 6. Modern language features to consider (TS / Kotlin / Swift / C# / Rust / Odin / Zig / Luau)

### High fit, smaller compiler lift
- [x] **Raw / multiline strings (`` `...` ``)** — verbatim multiline strings in `loki/lexer.odin` (CRLF normalized to LF).
- [x] **Exhaustive `enum` `switch` checking** — opt-in `switch! (e) { ... }` checks all enum members are covered when there is no `default:` (keeps `switch (ev.type)` backwards compatible).
- [x] **Null-safety operators (`?.`, `??`)** — short-circuiting null-conditional field/method access (`?.`) and null coalescing (`??`) for nullable structs and interfaces.
- [x] **Smart `is` binding & type `switch`** — `if (e is Orc orc)` and `switch (e) { case Orc orc: ... case Slime s if s.size > 3: ... case Ghost: ... }` on `interface` and `Any`.
- [x] **Range loops (`for (int i : lo..hi)`)** — half-open `[lo, hi)` integer range loops reusing `.DotDot`.
- [x] **Struct field tags / annotations** — `@skip`, `@rename("hp")`, `@range(0, 100)`, etc., exposed on `TypeField` (`tags`, `has_tag`, `tag`) and honored by `loki:json` & `loki:pack` (`@skip`, `@rename`).
- [x] **Built-in `test "..." { ... }` blocks** — top-level `void!` test blocks run via `loki -test <script>` (and host `vm_test_count`/`vm_run_test`) without opening a window.
- [x] **Binary literals (`0b1010`)** — binary integer literals with `_` digit separators in `loki/lexer.odin`.

### High impact, bigger design lift
- [ ] **Tagged unions / enums with data** — e.g., `Idle`, `Move(float x, float y)`, `Attack(int target)` for events, AI states, network messages, and dialogue commands; pairs naturally with `switch`.
- [x] **Lightweight generics (`<T>`, `<A, B>`)** — compile-time monomorphized generic `class`es (`Pool<T>`, `Set<T>`, `RingBuffer<T>`, `Signal<T>`, self-referential `Node<T>`), value `struct`s (`Pair<A, B>`, `Box<T>` — automatically inheriting ≤ 8B zero-alloc inline POD packing, flat POD buffers, and packed slices), generic `interface`s (`Getter<T>`), generic top-level functions (`first<T>`, `filter<T>`, `map_slice<T, U>`, `make_pair<A, B>`, `T!` returns, default args), and generic methods (`Box<T>.map_to<U>`). Supports nested `>>`/`>>>` closing brackets, cross-module generics, `typedef`, reflection/`is`/`switch`/`json`/`pack`/`spawn`, explicit `<...>` calls AND automatic structural type-argument inference, plus nesting-depth & cycle guards. Zero VM runtime overhead.
- [ ] **Expression-oriented `switch` (and `if`)** — composes cleanly with exhaustiveness checking.
- [x] **Value-type structs (`struct`), reference classes (`class`), `with` update syntax, sized scalars (`i8`..`u64`, `f32`/`f64`), fixed-size arrays (`T[N]`), & packed POD memory layouts** — existing reference types renamed to `class` (nullable, identity `==`, mutable methods, recursive fields); new `struct` is a value type (never `null`, zero-initialized default, structural `==`/`!=`, comparable `struct` map keys, read-only `this` inside methods, recursive cycle check, and `expr with { x = 10 }` / `Type{ ..base, .x = 10 }` copy-update sugar). Added full sized scalars (`i8`/`i16`/`i32`/`i64`, `u8`/`u16`/`u32`/`u64`, `f32`/`f64`), fixed-size value arrays `T[N]` (e.g. `f32[4]`, `u8[16]`, `f32[4][4]`, embeddable inline inside POD `struct`s like `Transform` = 40B or `Hash128` = 16B, slicing `a[lo:hi]` -> `T[]`), automatic **≤ 8-byte zero-alloc inline packed `struct`s & `T[N]`** (e.g. `Color16 { u16 r, g, b, a; }` = 8B, `u16[4]` = 8B inline in `Value`), **> 8-byte flat POD `Pod_Obj` byte buffers** (e.g. `Vertex` = 24B, `f32[4]` = 16B), **contiguous byte-backed POD/narrow-scalar slices** (`Array_Obj.raw`), `sizeof(T)`, `binary(pod_or_slice)`, `from_bytes(type_of(T), bin)`, `Type.size`/`Type.len`/`TypeKind.Array`, and slice/array casts `T[](x)`/`T[N](x)`. Pure-data stdlib types (`std:vec2`, `loki:time`, `loki:uuid.UUID`, `loki:term` `Style`/`Key`) are value `struct`s; stateful/nullable types are `class`es; `TypeKind` distinguishes `.Class`, `.Struct`, and `.Array`.

### Better as `std` / conventions (not new keywords)
- [ ] **Signals / observers** — lightweight `Signal` helper over bound delegates and closures (typed, now that generics are in).
- [ ] **Sets** — a generic `Set<T>` in `std`, or a `map[K]bool` convention, for visited grids, tags, and unique IDs.
- [ ] **Doc comments (`///`)** — convention for future LSP hover docs and generated API docs.

## 7. General-purpose / CLI scripting support

Loki's VM is not frame-based — `main()` mode already exists in `tools/loki/main.odin`. What everyday CLI and automation scripts needed, all done:

- [x] **`loki:sys` module** — `loki/sys/sys.odin` (`args`, `env`, `has_env`, `set_env`, `cwd`, `chdir`, `exit`, `stdin`/`stdout`/`stderr` implementing `io.BinaryIO`, and `exec`).
- [x] **Script argument passthrough in runner** — `tools/loki/main.odin` passes arguments after `script.loki` (or `--`) to `sys.args()`.
- [x] **Headless runner (zero DLLs)** — `tools/loki-cli/main.odin` (`loki-cli.exe` / `bin/loki-cli`) registering core modules + `loki:fs`, `loki:net`, `loki:sys`, `loki:time`, `loki:data`, and `std:` with zero external DLLs and no SDL prelude globals. Built alongside `loki` by `build.bat` / `build.sh`.
- [x] **CLI polish** — UTF-8 BOM + `#!` shebang skipping in `loki/lexer.odin`, Python-style **`loki:argparse`** (`loki/argparse.odin`), ANSI/TrueColor/TUI **`loki:term`** (`loki/term/`) with boxes, tables, rules, progress bars, spinners, prompts, and arrow-key `select` menus (plus `examples/cli/cli_demo.loki`), and Python-style interactive **REPL** (`loki/repl/repl.odin`, default no-args mode & `-i script.loki` in `loki-cli`, plus `loki -repl`).

*(Also note the separate `.lasm` bytecode assembler exploration in [Loki language assembler.md](Loki%20language%20assembler.md).)*

## 8. Suggested order

1. ~~**Finish the `T!` audit**~~ *(done — `gpu.odin`, `g3d.odin`, `synth.odin`, `doc/API/*.md`, and all runner examples updated and checked).*
2. ~~**Quick, high-leverage language wins**~~ *(done — full call-stack tracebacks, `format()`, `assert()`, `PI`/`TAU`/math helpers/`rand_seed`, `sort(slice[, cmp])`, raw `` `...` `` strings, `0b` literals, `lo..hi` range loops, exhaustive `switch!`).*
3. ~~**Low-hanging, zero-DLL library wins**~~ *(done — `vendor:stb/vorbis` OGG audio, `loki:uuid`, `loki:math`, `loki:compress`, `loki:encode`, `loki:sys` + CLI arg passthrough + `#!` shebang, and the headless `loki-cli` runner).*
4. ~~**Core language ergonomics (batch 1)**~~ *(done — `const`, `defer`, trailing default parameter values, `?.`/`??`, smart `is` binding & type `switch`, struct `@tag` annotations wired to reflection/`loki:json`/`loki:pack`, and `test "..." { ... }` + `loki -test`).*
   - *Bigger language features still open for later:* coroutines/`yield`, named arguments, instruction-budget hook, tagged unions, and expression `switch`.
5. ~~**Architecture showcases & CLI polish**~~ *(done — `loki:fs` zip/pak `Path`/`File` provider via `core:archive/zip`, `loki:regex` via `core:text/regex`, `loki:time` Scope 1 + Scope 2 with Win32/POSIX locale formatting, `sdl:g3d` glTF 2.0 / `.glb` loader via `vendor:cgltf`, zero-DLL headless `loki-cli` runner + interactive REPL (`loki/repl`), UTF-8 BOM + `#!` shebang support, `loki:argparse`, `loki:term` ANSI/TrueColor/TUI, and VS Code extension v0.3.2).*
- [x] **Automatic x86-64 Numeric VM JIT (`loki/jit.odin`)** — transparent x86-64 JIT compiler enabled by default (`-jit` / `-no-jit`, `vm.use_jit`) for pure-compute scalar/SSE2/enum/rune functions (16×–42× faster than the interpreter and 17×–66× faster than Python 3.15 on numeric workloads), with automatic interpreter fallback on divide-by-zero, failed `assert`, or deep recursion so errors and tracebacks match identically. Includes `-dis:fn` JIT status/rejection reporting, `tests/jit.loki`, `bench/run.py`, `bench/fuzz.py`, and [doc/JIT.md](doc/JIT.md).
- [x] **Pluggable themable UI widget library (`loki:ui`, `loki:ui_themes`, `loki:ui_sdl`)** — pure-Loki immediate-mode core inspired by `microui` (Z-ordered floating windows, deferred command-buffer replay, rows/columns) & GTK (`vbox`/`hbox`/`panel`/`tabs`/`header`, value-struct `Theme` with `with` updates & JSON load/save, separate pluggable `Painter` draw plugins: `ModernPainter`, `ClassicPainter`, `MinimalPainter`, or user-written plugins), backed by new SDL3 2D/GPU primitives (`set_clip_rect`, `fill_rounded_rect`/`draw_rounded_rect`, `fill_circle`/`draw_circle`, `fill_triangle`, `fill_gradient_rect`, `create_canvas`/`set_target`, `render_text_texture`, and batched `gpu.begin_2d`/`ui_*`/`end_2d` + `gpu.scissor`). Ships 3 pluggable SDL3 renderers (`Renderer2D` for 2D & 2D HUD over 3D, `CanvasRenderer` for offscreen `Texture` / diegetic 3D panels, and `GpuRenderer` for direct MSAA `sdl:gpu` overlays) + `examples/ui/ui_demo.loki` & `examples/ui/ui_3d_demo.loki`.
- [x] **x86-64 Assembler, W^X JIT Runner, & ELF64/PE64 Emitter (`loki/asm`, `import "loki:asm"`)** — ported from `tmp/py_mini_c/asm.py` into reusable Odin package `loki_asm` and exposed as `loki:asm` in both `loki.exe` and `loki-cli.exe` (zero DLLs). Full `asm.py` byte-level parity plus 8/16/32/64-bit sub-registers, SIB scaled-index `[base + index*scale ± disp]`, RIP-relative `[rip + label]`, unsigned jumps/`setcc`/`cmovcc`, indirect `call`/`jmp`, SSE2 `xmm0`–`xmm15` scalar f64/f32 arithmetic & conversions, `section .text` (RX) / `section .data` (writable RW), `dw`/`dd`/`dq` (including float literals)/`align` (≤4096)/`resb`, reusable W^X `CodeBuf` with monotonic non-reused handles & native Win64/SysV C ABI calls (`call_args`, `call_f64`), and 16-byte aligned standalone Linux ELF64 (`chmod 0755` on POSIX) + Windows PE64 `.exe` emitters (`elf64`/`pe64`/`elf64_src`/`pe64_src`). See [doc/API/asm.md](doc/API/asm.md) & `examples/asm/jit_demo.loki`.
- [x] **Standalone Binary Compiler (`tools/loki-c`, `loki-c.exe`)** — compiles `.loki` scripts into standalone native executables in two modes: (1) default full-Loki standalone binary bundling script + all resolved local/`std:`/`-collection:` imports into a CRC32-verified `LOKIBIN1` trailer on `loki-cli` or `loki` (`-gui`, auto-detected), requiring zero `.loki` source files at runtime and supporting 100% of Loki; (2) `-native` direct bytecode→x86-64 AOT compiler sharing `loki/jit.odin`'s register-allocating codegen pass and emitting tiny (~2 KB) zero-VM Windows PE64 `.exe` or Linux ELF64 binaries via `loki/asm` (`-target:pe64|elf64`, `-emit-asm`, `-run`) for pure-compute scalar/SSE2/global/recursive Loki scripts. Built alongside `loki` and `loki-cli` by `build.bat` / `build.sh`. See [doc/API/loki_c.md](doc/API/loki_c.md).
- [x] **Loki-to-Odin Transpiler (`tools/loki-tp`, `loki-tp.exe`)** — transpiles `.loki` scripts (plus local/`std:` imports) into a single self-contained `core:`-only Odin source file using Loki's real frontend, forward CFG static type inference, and a WebAssembly-style Stackifier pass (emitting native Odin labeled `for` loops & labeled blocks for full LLVM optimization), then compiles via `odin build -o:speed` (`-emit-odin`, `-keep-odin`, `-run`, `-O0..-O3`, `-debug`). Supports scalars, value `struct`s (`with`, sized fields, `T[N]`), `class`es, slices (`remove`, closure `sort`), insertion-ordered `map`s, UTF-8 graphemes, `like`/`ilike`, `T!`/`try`/`catch`, `defer`, closures, static/dynamic `interface`s, and monomorphized `<T>` generics. Built by `build.bat` / `build.sh`. See [doc/API/loki_tp.md](doc/API/loki_tp.md).
6. **Next up — Opt-in modules, bigger language features, & tooling as needed:** `ENet`, `box2d`/`box3d`, `.lasm` assembler/verifier, coroutines/`yield`, instruction-budget hook, tagged unions, expression `switch`, and LSP/debugger. *(TLS 1.3, `loki:http`+WebSockets, `loki:nats`, `loki:redis`, `loki:mqtt`, `class` vs value `struct` + `with`, sized scalars + packed POD + `T[N]`, lightweight `<T>` generics, `loki:markdown`, `loki:audio` dynamic music/3-osc synth, `loki:ui`/`loki:ui_themes`/`loki:ui_sdl`, `loki:asm`, and `tools/loki-c` are now done!)*
