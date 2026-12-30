# Loki: todo

Open work only. How things work, and what a new feature comes with, is in [handover.md](handover.md). Designs that take more than a line are in the [notes](#notes) at the end.

## Priorities

Size: S is a session, M a few, L many.

| | What | Size | Waits for |
|---|---|:-:|---|
| **Next** | [Programs as folders](#programs-as-folders): assets in `loki-tp`, and trying a folder locked | L | |
| | [Limits for scripts](#bastion): instructions, memory, time | M | |
| | [Small things in the language](#language): named arguments, labeled `break`, `do while`, `Any` | M | |
| | [Standard library modernization](#standard-library-modernization): bugs, `switch!`, lazy `Iter<T>`, `signature`, POD keys across `std/` | M | |
| **Later** | [More for games](#later-more-for-games): `std:rig`, `std:composer`, decals, debris | M each | a game that needs them |
| | [Speed, start and platforms](#vm-and-platforms): allocation, bytecode files, Linux | M each | |
| | [Tools](#tools): language server, debugger, `.lasm` | L | |
| | [`async` and `await`](#async): connections and files without threads | L | a program that needs it |
| | [Queries](#data-and-queries) and [libraries](#libraries) | S to M each | somebody who needs them |
| **Some day** | [Real places and animals](#real-places-and-animals): maps, plants and animals from open data | L | `std:rig` |
| | [Cross-platform](#cross-platform): Android, iOS, and console targets via Odin + `loki-tp` + SDL3 | L | `loki-tp` static SDL3 & multi-format shaders |

The zero-asset game kit is done: `apps/platformer`, `apps/roguelike` and `apps/dungeon` have no image or sound files.

## Later: more for games

For everything in the kit:

- One seed gives the same map, sprites and music on every run and system. Each part takes a sub-seed of its own: `procgen.sub(seed, "sprites")`.
- Modules are `std:`, in Loki, and only get what a game needs. Measure hot loops, as the JIT skips functions that touch arrays, structs or objects, and move what is too slow into Odin. What makes images returns `texture.Image` and doesn't need SDL.
- Use what is there first: `loki:math` (easing, `damp`, `Rng`, noise), `std:shiny`, `std:3d/foliage`, `std:nav`, `std:audio/score`, `std:queue`, `loki:csg`, and what the games in `apps/` already do.

- [ ] `std:rig`: people and animals of stiff parts that move with their parents. See the [notes](#stdrig).
- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. `tunes.loki` of the roguelike is a start, with four moods, and the dungeon uses it too; begin with one mood and listen before adding more.
- [ ] `std:sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets. The roguelike draws its own tiles.
- [ ] `std:procgen`, second part: Wave Function Collapse.
- [ ] Procedural rocks and buildings into `g3d.Builder` or `csg.Solid`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.
- [ ] Weather in saved games: save and restore a `weather.Weather` (clock, mood, wetness, snow, and where its dice are). `apps/daft` keeps only the hour.
- [ ] Rain and snow that stay out from under roofs: `std:3d/sky` only knows `flakes`, so a game has to say when the player is inside.
- [ ] `examples/csg/csg.loki` on `std:3d/world`, if it suits it.
- [ ] `std:stage2d`: `camera2d`, `actions`, `mixer` and `scene` in one, if 2D games want what `std:3d/world` is for 3D.
- [ ] Lode Runner: stop guards climbing out of a hole into a player standing on their head.

## Language

- [ ] `async` and `await`, in the [notes](#async).
- [ ] Named arguments.
- [ ] Labeled `break` and `continue`, and `do { ... } while`.
- [ ] `switch` and `if` as expressions.
- [ ] Tagged unions, enums with data: `Idle`, `Move(float x, float y)`, `Attack(int target)`.
- [ ] `==` on two `Any` values compares the values; now equal strings can differ and `0 == false` is true.
- [ ] Enums and runes keep their type inside an `Any`; now they print and compare as numbers.
- [ ] Perhaps: extension methods, so that `w.wander(0.1)` finds a free function with `Walker this` that is in no field. They got messy in C#: it is hard to see where a method comes from, and a method added to a class silently wins over them.
- [ ] Doc comments (`///`), for hover text and generated API pages.

## Programs as folders

A folder is a program: `loki critter` runs it, `meta.toml` describes it, and `loki:app` has its assets and state ([doc/API/sys/app.md](doc/API/sys/app.md)). `loki -bundle` makes a `.fenrir` of it, which runs locked ([doc/API/runtime/fenrir.md](doc/API/runtime/fenrir.md)). The design, of which the steps below are missing:

| | Made with | Is | Locked in the bastion |
|---|---|---|---|
| `critter/` | | the folder of the developer, who is trusted | no |
| `critter.fenrir` | `loki -bundle critter` | a zip of the scripts, `assets` and `meta.toml`, for whoever has `loki`: the same file for every system | yes, always |
| `critter.exe` | `loki-tp critter` | one native program that needs nothing else, as far as DLLs allow | no: trusted like any other program |

The user trusts `loki`, which keeps the lock, and not the author of a bundle.

A bundle has source, not bytecode. The VM trusts its bytecode, so bytecode changed by hand could read and write memory that isn't its own, and the bastion can't stop that. It would need a verifier of every instruction. Source also still works when the bytecode of a newer `loki` changes.

Every program has three filesystems:

| | Sees | `critter/` | `critter.fenrir` | `critter.exe` |
|---|---|---|---|---|
| assets | images, fonts, sounds, models: only to read | `critter/assets` | in the zip | in the executable |
| state | settings, databases, saved games: to read and write | `critter/state` | the system's folder for the app | the same, or `state` next to it if there is one |
| system | the whole computer | there | denied, unless the user allows it | there |

- Assets and state are the same with and without the lock, so a program that only uses these two behaves the same everywhere. Neither can be left with `..` or a link.
- Paths as they are now (`fs.local`, `load_texture("a.png")`) belong to the system. When it is denied they give the error `.Denied`; the script still compiles and runs.
- Loaders take a path, and glTF files open others, so a manager gives paths that all loaders know: `load_texture(app.assets.path("hero.png"))`.
- `state` is made when it is first used, as a copy of `assets/skeleton`. It is never packed.
- `meta.toml` comes with the bundle, so it can only ask. `loki` shows what it asks for, and the user decides.

```toml
id = "rod.critter"                # names the folder for its state: never change it

[bastion]                         # what a bundle asks for besides assets and state
net = ["api.example.com:443"]
system = false                    # true: the whole computer
```

Asking is done ([the question](doc/API/runtime/fenrir.md#the-question)). An answer belongs to the exact file, so every new version asks again. Bundles that are signed by their author could keep it.

In steps:

- [ ] `loki-tp` packs `assets`, and puts `name`, `version`, `author` and `icon` from `meta.toml` in the executable. It copies the DLLs that a program needs, later a static SDL3.
- [ ] `loki -bastion critter`, to try a folder as its bundle will run. The `-bastion:` options stay.
- [ ] `loki -bundle` and `loki -check` say what a program uses but doesn't ask for: "critter uses loki:http, but meta.toml asks for no network".
- [ ] Move the examples to assets and state. The apps are: `std:saves` uses the state in a bundle, and the folder of the studio elsewhere.
- [ ] Open `.fenrir` files with a double click.

Still open:

- Another bundle can claim the `id` of one that the user has, and get at its state. `loki` has to notice that, and a new version of the same program has to keep working.
- Limits for time and memory ([Bastion](#bastion)), which matter more once people run the bundles of strangers.
- Perhaps later: a lock that an author puts on an executable of `loki-tp`, against mistakes, damaged data and mods. `loki-tp` has its own versions of some file and system calls, which would need the same checks.

## Bastion

The protected sandbox: [doc/API/runtime/bastion.md](doc/API/runtime/bastion.md). Limits that a host can set, for its own scripts as well as for protected ones:

- [ ] Instructions per call or frame, or an interrupt hook, to cap work and stop endless loops.
- [ ] Memory, size of files and responses, open handles and workers, time for a call and for sockets.

## VM and platforms

- [ ] Faster allocation in the VM: every object is a call to the system's heap, which is most of the time in programs that make many. Size classes per thread would help.
- [ ] Save compiled bytecode, to start faster. Only for files that `loki` made itself: see [why bundles have source](#programs-as-folders). Git has a start: `loki/native_image.odin` before the native compiler was removed (in `56f86d9`) wrote and read a whole `Program` by reflection.
- [ ] On Linux and macOS, load SDL3 only when a script uses it, as on Windows. Now it has to be installed for `loki` to start.

## Cross-platform

Running Loki apps beyond Windows, Linux, and macOS via **Odin (LLVM AOT via `loki-tp`) + SDL3**.

**What Loki already has:**
- `loki-tp` compiles ahead of time to native Odin (no W^X JIT required on iOS or consoles; `loki/jit.odin` already gates the VM JIT to `ODIN_ARCH == .amd64`).
- `init()` / `frame(dt)` / `shutdown()` maps cleanly onto SDL3's mobile callback lifecycle (`SDL_AppInit`, `SDL_AppEvent`, `SDL_AppIterate`, `SDL_AppQuit`).
- `loki/sdl3/core.odin` already exposes `TouchDown`/`TouchUp`/`TouchMove` and `sdl:gamepad`, and `loki:app` (`assets` vs `state`) matches sandboxed mobile/console storage.

**Platform feasibility:**

| Platform | Odin compiler | SDL3 support | Graphics / shaders | Verdict |
|---|---|---|---|---|
| Android | `arm64` via LLVM + NDK | Official (no Java glue needed) | Vulkan (SPIR-V) / GLES | **Most practical first target** — matches Loki's existing SPIR-V shaders |
| iOS | `arm64` via LLVM + Obj-C interop | Official | Metal (needs MSL) | **Very doable** — requires AOT + MSL shaders + callback main loop |
| Xbox Series X/S | `amd64` Windows-like ABI (GDK) | Official GDK backend (NDA) | D3D12 (needs DXIL) | **Easiest console** — same CPU/ABI family as Windows, needs ID@Xbox/GDK NDA |
| Nintendo Switch | `arm64` `.o` via LLVM (no `core:os`) | NDA-only SDL3 port | Vulkan (SPIR-V) | **Moderate-hard** — shaders carry over, needs `.o` linking + SDK/libc shims |
| PlayStation (PS4/PS5) | `amd64` `.o` via LLVM (no `core:os`) | NDA-only | Proprietary AGC/GNM | **Hardest** — no Vulkan/DX12, requires Sony Clang toolchain + custom OS shims |

*(Console constraint is NDA licensing: Nintendo, Sony, and Microsoft keep console SDKs closed, so no open-source toolchain ships out-of-the-box console targets.)*

**Work needed:**
- [ ] **Multi-format shaders in `loki/sdl3/gpu.odin` and `tools/shaders/`:** currently hardcoded to `format = {.SPIRV}`. Add MSL (iOS/macOS Metal) and DXIL (Xbox/D3D12) output/loading via `spirv-cross` or `SDL_shadercross`.
- [ ] **SDL3 callback main loop in `tools/loki-tp/rt/game.odin`:** emit `SDL_AppInit`, `SDL_AppEvent`, `SDL_AppIterate`, and `SDL_AppQuit` on mobile targets instead of a blocking frame loop.
- [ ] **Static SDL3 linking in `loki-tp`:** link `libSDL3.a` / `XCFramework` instead of loose DLLs and Windows `/DELAYLOAD`.
- [ ] **Target-aware module filtering & storage shims in `loki-tp`:** exclude desktop-only modules (`loki:term`, `loki:asm`, `sys.exec`, desktop file dialogs) on mobile/console targets, and map `loki:app` `assets`/`state` to Android APK assets / iOS bundle & sandbox directories.
- [ ] **Rollout order:** Android (`arm64` + NDK + Vulkan) → iOS (`arm64` + Metal/MSL + callbacks) → consoles under NDA (Xbox GDK → Switch → PS5).

**Cross-compilation from Windows + WSL2:**

Odin's LLVM backend emits code for all targets; the practical hurdle is the linker, C sysroot, and SDL3 libraries.

| Target | Difficulty | Workflow |
|---|---|---|
| Windows (`amd64`) | Done | Native `build.bat` (MSVC + Odin's bundled SDL3 DLLs) |
| Linux (`amd64`, incl. Steam Deck) | Easy | Build natively inside WSL2 Ubuntu via `./build.sh` (keep a separate clone on WSL ext4, not `/mnt/c/...`, for 5–10× faster Odin/LLVM builds; compile SDL3/image/ttf via CMake if apt lacks SDL3; WSLg runs GUI apps and `bench test`, with `lavapipe`/`dzn` for 3D smoke tests; headless works via `./build.sh -define:LOKI_SDL=false`) |
| Android (`arm64`) | Medium | Works from Windows or WSL2 using the Android NDK (`arm64-v8a` sysroot + Clang linker); build SDL3/image/ttf once with CMake + NDK, compile Odin for `arm64`, wrap in a thin Gradle/APK shell |
| Linux (`arm64`, e.g. Raspberry Pi) | Medium | `aarch64-linux-gnu` sysroot + cross-built SDL3 in WSL2, or an `arm64` Docker/QEMU container running `./build.sh` |
| macOS (`arm64` / `amd64`) | Hard locally | Avoid `osxcross` SDK/framework friction; build on GitHub Actions `macos-latest` (`brew install odin sdl3 sdl3_image sdl3_ttf && ./build.sh`) |
| iOS (`arm64`) | Not practical locally | Requires Xcode, Apple SDK frameworks, and code signing/provisioning — use macOS CI |

- **`loki-tp` cross-build path:** `loki-tp -emit-odin` already outputs a single portable `.odin` file that can be compiled natively in WSL2, Docker, or CI without maintaining cross-linkers inside `loki-tp`.
- **Linux SDL note:** `build.sh` links SDL3 eagerly (no Windows `/DELAYLOAD`), so full WSL2 builds need SDL3, SDL3_image, and SDL3_ttf installed first.
- [ ] Verify Linux `amd64` build & `bench test` inside WSL2 Ubuntu (and document SDL3 source-build steps if needed).
- [ ] Prototype an Android NDK (`arm64-v8a`) `loki-tp` + SDL3 Vulkan proof-of-concept build.
- [ ] Add a GitHub Actions `macos-latest` workflow for macOS (and later iOS) builds.

## Tools

- [ ] `loki -format`: one layout for all scripts, next to `-check` and `-test`. It has to keep comments, which the lexer drops now.
- [ ] Language server, debugger with breakpoints, profiler.
- [ ] `.lasm`, an assembler for the VM's bytecode, for testing opcodes, trying out other small frontends and inspecting compiler output. See the [notes](#lasm).

## Data and queries

- [ ] Window functions: `derive { rank = row_number() over (partition by a order by b desc) }`.
- [ ] A query as a value, `Query<T>`, so that a filter can be a function and be built upon.
- [ ] Changes as last stages on a database table: `insert`, `update { ... }`, `delete`.
- [ ] Column storage chosen per field with a `@tag` (`f32`, `i32`, `u16`, `u8`).
- [ ] Mutable tables in columns for live entities (ECS archetypes), next to the present append-only ones.
- [ ] Arrow C Data Interface, for exchange with DuckDB, Polars and Python without copying. The structs are there, export and import aren't.
- [ ] A small Datalog module for graphs and rules (`reachable(a, b)`), apart from the `|>` syntax.

## Libraries

- [ ] More kinds of fields for `std:forms`. See the [notes](#forms).
- [ ] UDP game networking (`vendor:ENet`).
- [ ] Physics (`vendor:box2d`, `vendor:box3d`), as a module to opt in to.
- [ ] Atlas packing for sprites and glyphs (`vendor:stb/rect_pack`).
- [ ] glTF skeletal animation.
- [ ] XML in `loki:encode`.
- [ ] Signed or encrypted saves and asset packs (`core:crypto`, chacha20poly1305 and ed25519).
- [ ] Only if needed: curl (HTTP/2), ggpo (rollback netcode), AMQP or Kafka.

## Standard library modernization

Audit of all 44 `std/` modules against Loki's newer core language features (`switch!`, `type_of(Enum).values`, `Iter<T>`/`TryIter<T>`/`yield`, `signature`, value `struct`s + `with { ... }` + 8-byte inline POD map keys, `is T x`, `defer`, multi-case `switch`, and comprehensions). 29 modules have concrete upgrades organized into 5 waves. Waves 1–4 are **100% backwards-compatible**; Wave 5 is opt-in `class` → `struct` (zero repo callers null-check them, though external `== null` checks would break).

#### Wave 1 — Bug fixes, leaks & fragile enum bounds (6 files, backwards-compatible)

- [ ] `std/audio/sfx.loki`:
  - Fix `varied()` (L111–130): `s.from = s.from * pitch;` mutates `s.from` *before* `s.from == s.to` is checked on the next line, giving constant-pitch sounds (`.Coin`, `.Heal`, `.Blip`) an unintended pitch sweep. Rewrite with `s with { ... }` to read original `s.from`/`s.to` and remove 10 imperative mutations.
  - Use `switch! (kind)` in `sound()` (L69–108); keep `switch (s.wave)` (L189) as plain `switch` (external `audio.Wave` enum).
  - Replace hardcoded `Kind.Win` bound in `init()` (L285) with `for (int k : type_of(Kind).values) of(Kind(k));`.
  - Comprehension in `Clip.play()` (L244–246): `voices = [v for v in voices if audio.sample_playing(v)];`.
- [ ] `std/forms_ui.loki`:
  - Fix GPU texture leak in `run()` (L94): `font.Face f = font.face(17); defer f.free();` so modal forms opened inside an existing window don't leak a texture on exit.
  - Add `defer ctx.pop_id();` in `draw()` (L24) and remove unused `import "loki:themes";` (L13).
  - Cross-module `switch! (f.kind)` in `field()` (L56–68) covering `.Toggle`, `.Choice`, and `case .Text, .Int, .Float:` so new `forms.Kind` variants fail to compile here instead of falling into a textbox.
- [ ] `std/saves.loki`:
  - Fix `filled()` (L78–85): replace `text[0] != '{'` (breaks on leading whitespace/newlines and ignores nested structs) with `if (a is Fields have)` / `if (b is Fields defaults)` + recursive `merge_missing(have, defaults)`.
  - Comprehension in `Store.names()` (L61–66): `[strings.without_suffix(f, ".json") for f in found]`.
- [ ] `std/cells.loki`:
  - Replace fragile ordinal indexing `LINES[int(style)]` (L84–94, L129) on cross-module `themes.Border` with `switch! (style)` returning `struct _BoxChars { rune h, v, tl, tr, bl, br; }`, eliminating magic indices and OOB/reorder risk.
- [ ] `std/2d/particles2d.loki`:
  - Replace hardcoded `Kind.Explosion` bound in `particles()` (L286 — OOB crash risk in `Particles.effect(k)` if `Kind` grows) with `for (int _ : type_of(Kind).values) p.places.push(-1);`.
  - Use `switch! (kind)` in `look()` (L55) and `switch! (look.shape)` in `Effect.draw()` (L190). (Keep `Particles.burst()` at L259 as plain `switch`.)
- [ ] `std/3d/grid3d.loki`:
  - Replace `["wall", "floor", "ceiling", "post", "door"][int(w)]` in `name_of()` (L41 — allocates a 5-element `string[]` on every raycast hit) with `switch! (w)`.
  - Replace linear `Maker` search in `pieces()` (L100, L329–352) with a local `struct PieceKey { What what; int skin; }` + `map[PieceKey]Maker`, removing transient `Grid.makers`.

#### Wave 2 — Lazy `Iter<T>` / `TryIter<T>` streaming & zero-alloc data structures (9 files, backwards-compatible)

- [ ] `std/iter.loki`:
  - Add generic `signature`s: `Pred<T>`, `Map<T, U>`, `Fold<U, T>`.
  - Add `TryIter<T>` pipeline support: `try_of<T>`, `try_where<T>`, `try_each<T, U>`, `try_take<T>`, `try_skip<T>`, `try_all<T>` (`T[]!`), `try_count<T>` (`int!`), `try_fold<T, U>` (`U!`).
  - Add short-circuiting sinks & flattening: `T! first<T>(Iter<T>)`, `T! find<T>(Iter<T>, Pred<T>)`, `bool any<T>(Iter<T>, Pred<T>)`, `Iter<U> flat_map<T, U>(...)`, `Iter<T> flatten<T>(Iter<Iter<T>>)`.
- [ ] `std/strings.loki`:
  - O(1) `capitalize()` (L95–98) via `for (string ch : s) return upper(ch) + s[ch.len:]; return s;` instead of allocating `chars(s)`.
  - Add lazy `Iter<string>` generators (`each_line`, `each_split`, `each_word`); rewrite `lines()` (L120–124) as `[l for l in each_line(s)]` to eliminate the 3-pass `split(replace(...))` allocation storm.
  - Default `string fill = " "` on `pad_left`/`pad_right`/`center` (L19, L25, L31) for `|>` pipe ergonomics.
  - Direct UTF-8 slicing in `without_prefix`/`without_suffix` (L91–92), dropping the unnecessary `binary` round-trip.
- [ ] `std/set.loki`:
  - Add lazy `Iter<T> iter() { for (T x, bool _ : entries) yield x; }`.
  - Iterate `entries` directly inside `is_subset`, `union`, `intersect`, `except`, and `copy` — eliminates 1–2 intermediate `T[]` slice allocations per call and enables O(1) short-circuit in `is_subset`.
- [ ] `std/queue.loki`:
  - Add `Iter<T> drain()` and fallible `T! try_pop()` / `T! try_peek()` (`error(.End, "queue is empty")`) on both `Queue<T>` and `PriorityQueue<T>` (keep existing `pop()`/`peek()` unchanged).
  - Simplify `Queue.pop` compaction (L25–30) with `items = head == items.len ? [] : [x for x in items[head:]]; head = 0;`.
- [ ] `std/2d/physics2d.loki`:
  - Add lazy zero-alloc `Grid.near(Box)` (`Iter<int>`) and `Grid.each_pair()` (`Iter<Pair>`), and rewrite `Grid.pairs()` (L412–427) internally to use `near()` — eliminates $N$ temporary `int[]` allocations and $N$ sorts per tick while preserving `at()`'s sorted `int[]`.
- [ ] `std/nav.loki`:
  - Zero-alloc early-exit `Ground.sees()` (L169–173): run canonicalized Bresenham stepping directly with immediate `return false` instead of allocating 1–2 `Spot[]` slices via `line()`.
  - Add lazy generators: `Ground.ray(Spot a, Spot b)`, `Eyes.visible()`, and `Flow.path(Spot from)`.
- [ ] `std/procgen.loki`:
  - Add `signature bool SpotFits(Spot s);` for `Map.scatter` (L129) and additive lazy `Map.scattered(...)` (`Iter<Spot>`). Keep Bridson `points()` eager (stopping early via `iter.take` clumps around the seed).
- [ ] `std/3d/groundcover.loki` & `std/3d/water.loki`:
  - Replace `map[string]Piece` + `format("{} {}", cx, cz)` chunk keys with an 8-byte inline POD `struct Cell { i32 cx, cz; }` (`map[Cell]Piece`) — zero heap allocation and zero refcounting across chunk-lookup loops (verified: zero repo callers index `.pieces["..."]`).
  - Drop `max_int` in `groundcover.loki` (L447) for built-in `imax`. Keep `water.Sheet` as `class` (nulled after GPU upload).

#### Wave 3 — Exhaustive `switch!`, multi-case `switch`, `with { ... }` & hot-loop cleanups (12 files, backwards-compatible)

- [ ] `std/forms.loki`: convert all 6 `forms.Kind` dispatch sites (`Field.found`, `Field.value`, `Field.typed`, `Form.press`, `Form.field_at`, `answers<T>`) to `switch! (kind)`.
- [ ] `std/tui.loki`: convert `from_palette` (`themes.Border`, L74–81), `badge` (`BadgeKind`, L198–204), and `_glyphs` (`term.BoxStyle`, L223–229) to `switch!` with explicit `.Single`/`.Accent` cases; drop `_rep` (L232) for `strings.repeat`; use comprehension `[term.visible_width(h) for h in headers]` in `table` (L334).
- [ ] `std/scene.loki`: `switch!` on `Cover` (`Stage.draw`, L93) and `Kind` (`Menu.press`, `Menu.shown`, `Menu.widest`, L224–279); add `signature vec2.Vec2 Pointer();` for `Menu.pointer` (L145); replace `under[under.len - 1]; under.remove(...)` with `under.pop()` in `Stage.close` (L60).
- [ ] `std/actions.loki`: `switch! (i.kind)` in `Map.strength` (L109) and `Map.label` (L142); add named `signature`s (`KeySource`, `MouseSource`, `ButtonSource`, `AxisSource`) for `Map`'s 4 input-source fields (L49–52).
- [ ] `std/weather.loki`: `switch! (k)` in `mood_of` (L84); rewrite `nordic`, `desert`, `tropical`, and `haze` (L130–152, L193–201) with declarative `with { ... }`; use `format("{:02d}:{:02d}", ...)` in `Clock.text()` (L47) and drop `two()`.
- [ ] `std/sprites.loki`: `switch! (kind)` in `monster_of` (L331) and `item` (L516); use `type_of(Monster).values` in `monster()` (L314) instead of hardcoded `next_int(0, 4)`; add `signature int PixelMap(int x, int y);` and `signature int ColorMap(int color);` for `remade` (L103) and `recolored` (L148).
- [ ] `std/spline.loki`: `switch! (up)` in `path()` (L275–283 — also avoids unused `vec3.up().reject(f.forward)` work in `.Carried` mode).
- [ ] `std/shiny.loki`: collapse 55+ chained `if (k == ... || k == ...)` branches across `subcategories()` (L1545), `biome()` (L1562), and `category()` (L1630) into multi-case `switch (lower(name))`; replace 10-line loop in `posterize()` (L112–122) with a comprehension.
- [ ] `std/3d/shooter3d.loki`: `switch!` on all 4 enums (`FireMode`, `VisualKind`, `TrailKind`, `SoundKind`) across 6 sites (`fire_from` L1484, `draw_solid` L2033, `draw_glow` projectiles L2094 & traces L2143, `_weapon_patch` L2258, `play_fire` L2359); `signature float Ground(float x, float z);` on `on_ground` (L264); comprehension pruning for `traces`/`shockwaves`/`bursts`/`lights` in `System.update` (L1690–1725); `for (int i, Projectile pr : ...)` in `Renderer`; multi-case `switch` in `has_alt_preset` (L1301). Optional additive `Weapon! try_preset(string name)`.
- [ ] `std/3d/weapons.loki`: `switch!` on `Hand` (`_hand_sign` L200, `hand_name` L209, `next_hand` L218), `PartShape` & `PartRole` (`Renderer.draw` L1179, L1226), and cross-module `shooter3d.VisualKind` (`for_weapon` L765–774); multi-case arms in `for_weapon` (L734–762). Keep `ModelSpec` as `class` (nullable for unarmed state).
- [ ] `std/3d/player3d.loki`: named `signature`s (`Ground`, `ScalarField`, `VectorField`, `Zone`) for `World`'s 7 callback fields (L69–75) and `on_land` (L106) — keep `World` as `class` (shared live reference); `switch! (gait)` with multi-case arms in `Walker.one_step` (L320–328); rewrite `first_person`, `third_person`, `arena`, `full_flight`, `full_race` (L191–218, L907–916, L1173–1182) with `with { ... }`.
- [ ] `std/3d/foliage.loki`: `switch! (spec.leaf_style)` in `_emit_foliage` (L691–769); replace 120-line ASCII magic-number turtle interpreter (L841–962) with `for (rune ch : prog)` + multi-case `switch (ch)` using rune literals; fix 6× per-vertex `bmin = bmin with { ... }` copies in `_MeshAcc.add_vert` (L212–217) & `generate` (L980–985) using direct CoW field assignment; add lazy `Iter<Plant> forest_stream(...)` (L1599–1606); drop `_imax`/`_imin`/`_join_chunks`/`_join_all` for built-in `imax`/`imin` and `strings.join`. Optional additive `Spec! try_spec(string name)`.

#### Wave 4 — Named `signature` polish (4 files, backwards-compatible)

- [ ] `std/slices.loki`: `signature bool Pred<T>(T x);`, `signature float Score<T>(T x);`.
- [ ] `std/signal.loki`: `signature void Handler<T>(T value);` (keep `Listener<T>` as `class` — required for re-entrant `disconnect()`).
- [ ] `std/coro.loki`: `signature bool Check();`, `Step(float t)`, `Action()`, `OnError(Error e)`.
- [ ] `std/3d/camera3d.loki`: `signature float Sight(vec3.Vec3 from, vec3.Vec3 to);`, `signature float Ground(float x, float z);`.

#### Wave 5 — Opt-in value `struct` conversions (5 files)

Zero callers in `apps/`, `examples/` or `std/` null-check or alias-mutate these, though external `== null` checks would become compile errors.

- [ ] `std/shiny.loki`: `class Named` → `struct Named` (saves ~100+ heap allocs per `all()`/`category()` call).
- [ ] `std/3d/foliage.loki`: `class Spec`, `MeshData`, `Plant` → `struct` (prevents null-deref and accidental shared-preset mutation).
- [ ] `std/3d/groundcover.loki`: `class Plant` → `struct Plant` (pure 9-field preset container).
- [ ] `std/3d/world.loki`: `class Scene` → `struct Scene` (prevents null-deref on uninitialized `world.Scene`) + `heard?.stop()`.
- [ ] `std/sprites.loki`: additive `struct Hsv { float h, s, v; }` + `Hsv hsv_of(int color)` used internally by `hue_turned` (leaving `to_hsv` intact for `apps/heist/heist.loki`).

#### Already clean (do not churn) & design constraints

- Already idiomatic: `std/path.loki`, `std/timer.loki`, `std/tween.loki`, `std/vec2.loki`, `std/vec3.loki`, `std/cells_ui.loki`, `std/font.loki`, `std/2d/camera2d.loki`, `std/2d/popups.loki`, `std/audio/mixer.loki`, `std/audio/score.loki`, `std/3d/sky.loki`.
- Do not force `Interface.method` + `this`-param functions onto `std/` callbacks (they close over external game state, not fields on the callback holder; `signature` is the right abstraction).
- Keep as `class`: `signal.Listener<T>` (re-entrant `disconnect`), `weapons.ModelSpec` (nullable when unarmed), `player3d.World` (shared mutable reference), `water.Sheet` (nulled after GPU upload), `popups.Popup` (mutated in place by `tally`).
- Keep `-1` search sentinels (`strings.find_from`, `slices.index_of`), non-throwing `saves.load`/`save`, and permissive separator chars in `std/audio/score.loki`.

#### Verification checklist

- Run affected `bench/tests/*.loki` suites with both JIT and `-no-jit`.
- Add targeted unit tests for `sfx.varied` (constant-pitch `.Coin`), `saves.filled` (leading whitespace + nested struct defaults), and Wave 2 lazy `Iter<T>`/`TryIter<T>`/`try_pop`/POD-key paths.
- Run `.\bin\loki.exe -check` across `apps/**/*.loki` and `examples/**/*.loki` to verify zero caller regressions.
- Update `doc/API/std/*.md` for new public APIs added in Wave 2.
- Spot-check `loki-tp` compilation on modules using `TryIter<T>`, `switch!`, and POD `struct Cell` map keys.

## To decide

- [ ] `order` in queries: `nulls first` or `nulls last`.
- [ ] `.lasm`: whether it can import `.loki` modules, and whether local types are required.

---

# Notes

## `std:rig`

- A tree of bones that gives each part its place in the world, without glTF skinning. A `Transform` can't hold a turned child of a stretched parent, so `g3d.draw` may have to take a matrix.
- For people: walk and run cycles, breathing, recoil, squash and stretch, 2-bone IK that plants feet on the ground, a head that looks at things.
- Then for the [animals](#procedural-csg-animals-stdfauna), a gait for each body plan: walk, trot and gallop with the spine, flapping and gliding, the wave of fish and snakes, the tripod of insects.

## Async

Single-threaded functions that pause and go on (unlike `spawn`, which starts an OS thread). Generators, `Iter<T>` with `yield`, are done: `loki/generator.odin` turns a function into a state machine in ordinary bytecode, so all backends have it, with `defer` run on completion, on an error and on `close()`. Scripts that wait, `std:coro`, are a module on top of that. What is left:

- **`async` / `await` (`Task<T>` + `loki:async`):**
  - `async T` / `async T!` returns `Task<T>` / `Task<T!>`; `await` suspends and yields `T` / `T!`, composing cleanly with `try await` and `await f() catch fallback`.
  - Structured combinators: `task.all`, `task.race`, `task.timeout`.
  - Non-blocking integration with `loki:net`, `loki:http`, `loki:mqtt`, `loki:nats`, `loki:redis`, `loki:time`, plus `await q.recv_async()` to bridge `spawn()` worker `MessageQueue`s into `frame(dt)` without polling.
  - Standalone `async void! main()` runs an automatic event loop in `loki`; embedded/SDL scripts drive it via `loop.poll(dt)`.

## `.lasm`

- One mnemonic per `Op`, with labels and names in place of numbers, and packed operands written out (`cmp_s <=`, `glob_match "pat" item 2 ci`, `call_field Type.f 2 self`). No optimizer, no registers.
- What `vm_disassemble` prints should assemble back into the same program.
- Unstable and for trusted code only: the VM trusts the compiler, and wrong bytecode breaks memory safety. A second full language should target the AST instead.
- Order: assembler into a `Program` with `vm_load_asm(vm, source, file)`; `-dis-asm`; then a verifier (operand bounds, jump targets, stack depth at every merge, coarse value kinds, every path returns).
- The full draft of the syntax: `git show 4b591c6:"Loki language assembler.md"`.

## Real places and animals

Turn real-world open geospatial and biodiversity data into offline, zero-asset game worlds, complete with procedural flora, soundscapes, and rigged CSG wildlife.

#### Data pipeline & country-by-country providers (`std:geo` / `tools/loki-geo`)

- **Global backbone (works anywhere on Earth):**
  - Elevation: AWS Open Terrain Tiles (Terrarium PNGs) / Copernicus GLO-30 (~30 m global DEM).
  - Vectors: OpenStreetMap (Overpass API, or static PMTiles / Overture Maps) for roads, waterways, parks, trails, POIs, and building footprints/levels.
  - Land cover: ESA WorldCover (10 m global classification) mapped to a fixed game biome enum (`Water`, `Forest`, `Scrub`, `Grass`, `Desert`, `Snow`, `Urban`, `Wetland`, `Rock`) feeding `std:shiny.biome(...)`.
  - Biodiversity: GBIF and iNaturalist REST APIs queried by bounding box for ranked local flora & fauna species.
- **Country provider registry (ISO-3166) over 4 shared protocol adapters:**
  - Build 4 reusable adapters: XYZ/Slippy raster tiles, OGC API Features / WFS (GeoJSON), ArcGIS REST FeatureServer, and Darwin Core / ALA JSON.
  - Add declarative per-country configs (e.g. `AU` ELVIS + Atlas of Living Australia, `US` USGS 3DEP, `GB` DEFRA LiDAR + OS OpenData + NBN Atlas, `NZ` LINZ, `EU` INSPIRE, `JP` GSI) with per-layer priority and automatic fallback to `GLOBAL`.
  - Each provider declares its `loki:bastion` host allowlist and required attribution string (`© OpenStreetMap contributors`, `CC BY 4.0`, etc.).
  - Request `EPSG:4326` server-side (`srsName` / `outSR`) and project to local tangent-plane meters `(x, z)` in Loki so no external projection library (`PROJ`) is needed.
- **Offline Region Packs (`.zip` / `loki:data` cache):**
  - Fetch and normalize a bounding box once into a self-contained pack (`heightmap` `f32[]`, `landcover` `u8[]`, local-meter `vectors` for `g3d.Builder` / `loki:csg` extrusion, ranked `ecology` table, and `meta.json` with credits). Games load the cached pack offline at 60 FPS and never hit live APIs per frame.
- **Taxonomy → procedural flora & bio-soundscapes:**
  - Map botanical families/genera from `ecology` to `std:3d/foliage` presets and regional palettes (`Pinaceae` → `pine`, `Fagaceae` → `oak`, `Arecaceae` → `palm`, `Polypodiopsida` → `fern`, `Myrtaceae` → eucalyptus-tuned tall trees).
  - Map local birds, frogs, and insects to `loki:audio` ambient bio-soundscapes.

#### Procedural CSG animals (`std:fauna`)

- **CSG body-plan generator (`std:fauna` over `loki:csg`):**
  - Approximate real animals from taxonomic traits (size, proportions, limb count, neck/tail/ear/horn/beak/wing/fin flags, coat/plumage palette and markings via `std:shiny` or vertex gradients) using a small set of parametric biological body plans: **quadruped** (mammal), **biped / avian** (bird), **aquatic** (fish/marine), **sprawling** (reptile/amphibian), and **arthropod** (insect/spider).
  - Build smooth organic body segments (`torso`, `neck`, `head`, `limbs`, `wings`, `tail`) with `csg.hull` (bridging joint spheres/capsules), `csg.frustum`, `csg.linear_extrude`, and `csg.sphere`, split into rigid per-bone `MeshData` parts so each limb animates independently (with LOD simplification for distant herds/flocks).
- **Ecological spawning & wildlife behaviours:**
  - Seed spawn tables from the Region Pack's `ecology` abundance and `landcover` habitat, with lightweight behaviours (graze, flock/boids, swim, perch, flee).

## Forms

`std:forms` and `std:forms_ui` are done, for text, numbers, toggles and choices. Left, for when something needs them:

- text with several lines, tables of rows, a Markdown note between fields, and forms with pages
- fields inside of a field that is a struct itself

