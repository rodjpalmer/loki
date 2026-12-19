# Loki language: todo and roadmap

Dec 19, 2026 · companion to [Loki language design and handover.md](Loki%20language%20design%20and%20handover.md)

## 1. Finish the `T!` (`Result`) refactor

Core language support (`T!`, `Error`, `ErrorKind`, `try`, `else (e)`, `error(...)`, `vm_fail`) is in place and already used across `loki/api.odin` (`parse_int`, `parse_float`), `loki/io.odin`, `loki/serial.odin` (`loki:json`, `loki:pack`), `loki/fs/fs.odin`, `loki/net/net.odin`, `loki/sdl3/files.odin`, `loki/sdl3/audio.odin` (`load`), `loki/sdl3/core.odin` (`window_open`, `window_open_3d`), `loki/sdl3/desktop.odin` (`set_icon`, `open_url`), `loki/sdl3/gpu.odin` (`load_shader`), and `loki/sdl3/g3d.odin` (`load_obj`).

**Convention to keep consistent:**
- **Return `T!` (`vm_fail` with `ErrorKind`)** for external, OS, GPU, I/O, network, or data-format failures.
- **Use `vm_raise`** only for script bugs (null/freed handles, out-of-range indices, wrong lifecycle call such as drawing outside a pass).

**Remaining sites to review/convert:**
- [x] `loki/sdl3/gpu.odin`: `create_pipeline`, `create_target`, `window_target`, and `resize_target` converted to `T!` (`vm_fail` on `SDL.GetError()`); `begin` kept `void` for per-frame ergonomics.
- [x] `loki/sdl3/g3d.odin`: audited (`load_obj` already `Mesh!`; per-frame `begin`/`draw` kept `void`).
- [x] `loki/synth/synth.odin`: `note_number` (`int!`) and `pattern` (`void!`) converted to `T!` on bad input; live `note`/`play_song` kept `void`.
- [x] Audit `loki/sdl3/core.odin`, `loki/sdl3/desktop.odin`, `doc/API/*.md`, and all runner examples (`3d/scene`, `chat`, `files`, `loderunner`, `saving`, `sdl/game`, `synth/song`, `types` all pass `-check` and console examples run cleanly).

## 2. Open items carried over from handover

- [ ] Build and run `examples/3d/scene.loki` on a real GPU; verify `SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER` wrapping, command buffer submission order, and triangle winding (`front_face` in `gpu.odin`).
- [ ] Build and run `examples/synth/song.loki`; confirm `loki:synth` and the runner clock (`-fps` / `-tick`) compile cleanly and sound right.
- [ ] Confirm the Lode Runner fix (guards dropping into a hole no longer trigger false "caught" deaths).
- [ ] Optional Lode Runner follow-up: stop guards climbing out of a hole into a player standing on their head.
- [ ] Optional: sort transparent `sdl:g3d` draws back to front.
- [ ] Optional: add a `.loki` file icon and `loki:synth` snippets to `tools/vscode-loki` (currently v0.2.0).
- [ ] Optional: OGG Vorbis music streaming (see `vendor:stb/vorbis` below).

## 3. Candidate features from Odin `core:` (zero extra DLLs, cross-platform)

All packages below were confirmed present in the local Odin installation (`odin root`).

- [ ] **Compression** — `core:compress/zlib`, `gzip`, `lz4`, `deflate`
  - Pairs directly with `loki:pack` and `io.BinaryIO` for save files, tilemaps, replays, and network packets. Corrupt streams return `T!`.
- [ ] **Archive-backed `fs` provider** — `core:archive/zip` (and/or `tar`)
  - Implement `fs.Path` / `fs.File` over a `.zip`/`.pak` archive so games load assets with the same API as local folders.
- [ ] **Game math & seedable RNG** — `core:math/noise`, `core:math/ease`, `core:math/rand`
  - Expose Perlin/Simplex noise, standard easing functions, and a seedable RNG for deterministic levels and replays.
- [ ] **Encodings** — `core:encoding/base64`, `hex`, `ini`, `csv`, `xml`
  - `base64`/`hex` for `binary` interop; `ini`/`csv`/`xml` for configs, localization tables, and Tiled `.tmx` maps.
- [ ] **`loki:uuid` (UUID support)** — `core:encoding/uuid` (tiny, ~100–200 lines)
  - Expose `v4()` (random), `v7()` (time-ordered, sortable), optional `v8_hash()`, `parse(string) -> UUID!`, `to_string()`, `to_bytes()` / `from_bytes(binary) -> UUID!`, `version()`, and `time_v7()` (pairs cleanly with `loki:time`, saves, and entity/network IDs). Zero DLLs, thread-safe.
- [ ] **Hashing & checksums** — `core:hash`, `core:crypto/sha2`, `blake2b`, `hmac`
  - Save integrity checksums, cache keys, and deterministic hashing.
- [ ] **TLS for `loki:net`** — `core:crypto/tls`, `core:crypto/cert_store`
  - Upgrade TCP connections in `loki:net` to TLS/HTTPS without pulling in OpenSSL DLLs. (Optional later: `core:crypto/chacha20poly1305` / `ed25519` for encrypted saves or signed asset packs.)
- [ ] **Regex** — `core:text/regex`
  - Complement grapheme `like`/`ilike` globs when scripts need full regex; invalid patterns return `T!`.
- [ ] **`loki:time` (Date, Time, DateTime, TimeSpan + locale display)** — `core:time/datetime`, `timezone`, `iso8601`, `rfc3339`
  - **Scope 1 (small, ~1–2 days):** `Date`, `Time`, `DateTime`, `TimeSpan`, `TimeZone` (local + IANA/TZif), `now()`, arithmetic, validation (`T!` on invalid dates/timezones/parses), ISO 8601 / RFC 3339 wire formats, custom format tokens, thread-safe.
  - **Scope 2 (medium, ~3–5 days total):** thin `time_windows.odin` / `time_posix.odin` layer (matching `loki/net/`) using `GetDateFormatEx` / `GetTimeFormatEx` / `GetLocaleInfoEx` on Windows and `newlocale` / `strftime_l` / `nl_langinfo_l` on POSIX for localized display formatting, month/weekday names, and 12h/24h preference (keep parsing/serialization strictly ISO 8601 / RFC 3339; skip full CLDR/ICU tables unless non-Gregorian calendars or localized freeform parsing are needed).
- [ ] **Path helpers** — `core:path/slashpath`, `core:path/filepath`
  - Cross-platform path joining, normalization, and extension utilities for `loki:fs` and `loki/module.odin`.

## 4. Candidate features from Odin `vendor:` (confirmed in local install)

Keep heavy or specialized bindings as separate opt-in packages (matching `loki/fs`, `loki/net`, `loki/synth`) so minimal hosts stay small.

- [ ] **OGG Vorbis streaming** — `vendor:stb/vorbis`
  - Zero extra DLLs; decodes stereo `f32` directly into `sdl:audio`'s `SDL_AudioStream`. Closes the handover's music-streaming item.
- [ ] **UDP / game networking** — `vendor:ENet`
  - Fills the gap left by TCP-only `loki:net` with reliable/unreliable channels, fragmentation, and low-latency state sync.
- [ ] **glTF 2.0 / `.glb` loading** — `vendor:cgltf`
  - Upgrades `sdl:g3d` beyond `.obj`: materials, embedded textures, node hierarchies, and a path toward skeletal animation.
- [ ] **2D / 3D physics** — `vendor:box2d` (and `vendor:box3d`)
  - Rigid bodies, joints, raycasts, and collision events as an opt-in module.
- [ ] **Immediate-mode debug / tool UI** — `vendor:microui`
  - Lightweight panels, inspectors, and live tuning UIs rendered through `sdl3`.
- [ ] **Atlas packing** — `vendor:stb/rect_pack`
  - Runtime sprite/glyph atlas packing for 2D/UI tooling.
- [ ] **Markdown parsing** — `vendor:commonmark`
  - Formatted in-game help, dialogue, or documentation UIs.
- [ ] **HTTP/HTTPS client** — `vendor:curl`
  - Simpler than implementing HTTP on top of `loki:net` + `core:crypto/tls`, though it adds a Windows DLL to ship.
- [ ] **Rollback netcode** — `vendor:ggpo`
  - Niche, for fighting/arcade multiplayer if ever needed.
- [x] **`loki:sqlite` / `loki:data` (SQLite3 + high-frequency ClickHouse/Arrow columnar engine + query language)**
  - Implemented in `loki/data/` (`import "loki:data"`) with dynamic `core:dynlib` SQLite loading (`sqlite3.dll` → Windows built-in `winsqlite3.dll`), Arrow-aligned columnar segments with 4,096-row zone maps + delta/LZ4 persistence + LTTB downsampling + `pack_f32` → `gpu.vertex_buffer_bytes()`, and unified `from ... |> ...` + comprehension syntax. See [doc/API/data.md](doc/API/data.md).

## 5. Language, VM, and tooling gaps (vs. Lua / GDScript)

Loki already covers static typing, duck-typed interfaces, `enum` + pattern-matching `switch` (with grapheme `like`/`ilike`), explicit `T!` results with `try`/`else (e)`, OS-thread `spawn` + `MessageQueue`, and hot reload. The main gaps remaining:

### High impact
- [x] **Full call-stack tracebacks** — `vm_raise` in `loki/vm.odin` now appends full caller frame tracebacks (`called from file:line in func()`).
- [ ] **Coroutines / `yield` / `await`** — lightweight single-threaded frame-stepped pauses for cutscenes, dialogue, AI behaviors, and async waits (distinct from OS-thread `spawn`).
- [ ] **`defer`** — deterministic cleanup (`file.close()`, `conn.close()`, `gpu.end()`) on early returns and `try` error propagation.
- [x] **String formatting** — built-in `format(tmpl, ...)` supporting both `{}` / `{:.2f}` / `{:X}` and `%s`/`%d`/`%f`/`%x`/`%v` (including enum names & runes).
- [ ] **`const` / read-only constants** — avoid storing fixed constants as mutable globals (also avoids hot-reload state-preservation surprises).
- [x] **Built-in `sort(slice)` / `sort(slice, cmp)`** — stable in-place merge sort for primitive slices and arbitrary `T[]` with `fn(T, T) -> bool`.
- [x] **`assert(cond)` / `assert(cond, msg)`** — invariant checks raising runtime errors with full call-stack tracebacks.
- [ ] **Debugger / profiler / LSP** — step debugging, breakpoints, and autocomplete/go-to-definition beyond the TextMate grammar.

### Medium priority
- [ ] **Default parameter values & named arguments** — reduces `foo` / `foo_ex` overloads (especially in `sdl3`).
- [x] **Missing math constants & helpers** — `PI`, `TAU`, `asin`, `acos`, `log`, `log2`, `log10`, `exp`, `sign`, `move_toward`, `remap`, `wrap`, `is_nan`, `is_inf`, plus `rand_seed(int)`.
- [ ] **Instruction-budget / interrupt hook** — lets embedding hosts cap per-frame work or abort infinite loops (sandboxing, like Lua's `debug.sethook`).
- [ ] **Enum / `Any` formatting & runtime tag awareness** — enums and runes are untagged ints at runtime, so `print(mode)` prints a number rather than the member name.
- [ ] **Labeled `break`/`continue` and `do { ... } while`** — minor ergonomics for nested grid loops.
- [ ] **Bytecode serialization / caching** — optional compiled script output for shipping without source or faster startup.
- [ ] **Watch out for slice-parameter `push` footgun** — document/consider ergonomics for helpers mutating caller slices (currently value headers require returning the slice).

### Deliberate non-goals (skip copying from Lua / GDScript)
- Metatables / operator overloading (hurts readability and VM speed; keep explicit methods + interfaces).
- Dynamic class inheritance / `extends` (structs + interfaces + self-binding function fields cover polymorphism).
- Implicit truthiness / dynamic typing (explicit `bool` and static typing are strengths).
- General multiple return values (`T!` + structs cover most use cases cleanly).

## 6. Modern language features to consider (TS / Kotlin / Swift / C# / Rust / Odin / Zig / Luau)

### High fit, smaller compiler lift
- [x] **Raw / multiline strings (`` `...` ``)** — verbatim multiline strings in `loki/lexer.odin` (CRLF normalized to LF).
- [x] **Exhaustive `enum` `switch` checking** — opt-in `switch! (e) { ... }` checks all enum members are covered when there is no `default:` (keeps `switch (ev.type)` backwards compatible).
- [ ] **Null-safety operators (`?.`, `??`)** — reduce guard boilerplate and null derefs for Loki's nullable reference structs/interfaces.
- [ ] **Smart `is` binding & type `switch`** — e.g., `if (e is Orc orc)` and `switch (e) { case Orc orc: ... }` to avoid redundant casts on `interface` and `Any`.
- [x] **Range loops (`for (int i : lo..hi)`)** — half-open `[lo, hi)` integer range loops reusing `.DotDot`.
- [ ] **Struct field tags / annotations** — e.g., `@skip`, `@rename("hp")`, `@range(0, 100)` integrated with `Type` reflection, `loki:json` / `loki:pack`, and debug/tuning UIs.
- [ ] **Built-in `test "..." { ... }` blocks** — run module/stdlib tests via `loki -test` without opening a window.
- [x] **Binary literals (`0b1010`)** — binary integer literals with `_` digit separators in `loki/lexer.odin`.

### High impact, bigger design lift
- [ ] **Tagged unions / enums with data** — e.g., `Idle`, `Move(float x, float y)`, `Attack(int target)` for events, AI states, network messages, and dialogue commands; pairs naturally with `switch`.
- [ ] **Lightweight generics** — user-defined generic functions/structs (`Pool<T>`, `Set<T>`, `RingBuffer<T>`, `Signal<T>`) alongside existing built-ins (`T[]`, `map[K]V`, `T!`).
- [ ] **Expression-oriented `switch` (and `if`)** — composes cleanly with exhaustiveness checking.
- [ ] **Value-type structs** — small copy-by-value structs (`Vec2`, `Vec3`, `Rect`, `Color`) to reduce heap churn and aliasing surprises in tight game loops.

### Better as `std` / conventions (not new keywords)
- [ ] **Signals / observers** — lightweight `Signal` helper over bound delegates and closures (and typed via generics later).
- [ ] **Sets** — `Set` helper or `map[K]void` convention for visited grids, tags, and unique IDs.
- [ ] **Doc comments (`///`)** — convention for future LSP hover docs and generated API docs.

## 7. General-purpose / CLI scripting support

Loki's VM is not frame-based — `main()` mode already exists in `tools/loki/main.odin`. What is missing for everyday CLI and automation scripts:

- [ ] **`loki:sys` (or `loki:os`) module** — command-line `args()`, `env(name)` / `set_env`, `cwd()` / `chdir()`, `exit(code)`, `stdin` / `stdout` / `stderr` as `io.BinaryIO` streams, and subprocess execution (`exec`).
- [ ] **Script argument passthrough in runner** — allow `loki script.loki -- arg1 arg2` (or trailing args after the script path; currently `tools/loki/main.odin` rejects extra positional arguments).
- [ ] **Optional headless runner (zero DLLs)** — a lightweight host (`loki-cli` or build target) registering `loki`, `loki:fs`, `loki:net`, and `loki:sys` without `loki_sdl3`/`loki_synth` DLLs or SDL's global prelude names (`draw_text`, `time`, `sleep`, etc.).
- [ ] **CLI polish** — skip leading `#!` shebang lines in the lexer for Unix executable scripts, and optionally add a simple REPL when run with no script.

*(Also note the separate `.lasm` bytecode assembler exploration in [Loki language assembler.md](Loki%20language%20assembler.md).)*

## 8. Suggested order

1. **Finish the `T!` audit** across `loki/sdl3/gpu.odin`, `loki/sdl3/g3d.odin`, and `loki/synth/synth.odin`, and verify `3d` / `synth` / Lode Runner on Windows.
2. **Quick, high-leverage language wins:** full call-stack tracebacks in `vm_raise`, `format()`/`sprintf()`, `assert()`, missing math constants/helpers, `sort(slice, cmp)`, raw/multiline strings, `0b` literals, range loops, and exhaustive `enum` `switch` checking.
3. **Low-hanging, zero-DLL library wins:** `vendor:stb/vorbis` (closes an existing open item), `loki:uuid`, `core:math/noise` + `core:math/ease` + seedable `rand`, `core:compress/*` + `core:encoding/base64`/`hex`, and `loki:sys` + CLI arg passthrough (plus optional headless runner).
4. **Core language ergonomics:** `const`, `defer`, default parameter values, `?.`/`??`, smart `is` binding, field tags, and `test` blocks; later coroutines/`yield`, instruction-budget hook, tagged unions, generics, expression `switch`, and value structs.
5. **Architecture showcases:** `core:archive/zip` as an `fs.Path`/`fs.File` provider, and `vendor:cgltf` in `sdl:g3d`.
6. **Opt-in modules & tooling as needed:** `loki:sqlite`, `ENet`, `box2d`/`box3d`, `microui`, `crypto/tls`, `text/regex`, `loki:time`, `.lasm` assembler/verifier, and LSP/debugger.
