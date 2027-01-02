# Loki: todo

Open work only. How things work, and what a new feature comes with, is in [handover.md](handover.md). Designs that take more than a line are in the [notes](#notes) at the end.

## Priorities

Size: S is a session, M a few, L many.

| | What | Size | Waits for |
|---|---|:-:|---|
| **Next** | [Prefab refactor](#prefab-refactor): separate procedural factories, optional genetics and TOML instances | L | |
| **Next** | [General MIDI](#general-midi): the sounds by ear, and files that `apps/midi` can't play well yet | M | someone to listen |
| | [Real places](#real-places-and-animals): fly over real ground, meshes of roads and buildings, more data | M each | |
| | [Random biomes](#random-biomes): textures, plants, animals and sky of a world from three numbers | L, in parts of M | what is [to decide](#to-decide) |
| | [Programs as folders](#programs-as-folders): one file without DLLs from `loki-tp` | L | |
| | [Limits for scripts](#bastion): instructions, memory, time | M | |
| | [Small things in the language](#language): named arguments, labeled `break`, `do while`, `Any` | M | |
| **Later** | [More for games](#later-more-for-games): `std:composer`, decals, debris | M each | a game that needs them |
| | [Synth improvements](#synth-improvements): unified ADSR across all 12 modes, curved envelopes, pitch ADSR, live `track_adsr`, MIDI CC 72/73/75, tracker sliders | M | |
| | [OpenTelemetry](#opentelemetry): opt-in OTLP tracing for Loki programs, then structured logs and metrics | M | a collector and first instrumented app |
| | [Speed, start and platforms](#vm-and-platforms): allocation, bytecode files, Linux | M each | |
| | [Tools](#tools): language server, debugger (`.lasm` & VS Code extension done) | L | |
| | [`async` and `await`](#async): connections and files without threads | L | a program that needs it |
| | [Queries](#data-and-queries) and [libraries](#libraries) | S to M each | somebody who needs them |
| | [2D vector scene graph and SVG](#2d-vector-scene-graph-and-svg): markers, patterns, masks and filters of SVG, and faster large pictures | M each | |
| | [Network](#network): `https` servers that we can't reach, connections that stay open | S to M | |
| **Some day** | [Cross-platform](#cross-platform): Android, iOS, and console targets via Odin + `loki-tp` + SDL3 | L | `loki-tp` static SDL3 & multi-format shaders |

The zero-asset game kit is done: `apps/platformer`, `apps/roguelike` and `apps/dungeon` have no image or sound files.

## Prefab refactor

The current design, progress and compatibility constraints are in
[refactor.md](refactor.md). The user has authorized breaking old APIs to make
the boundaries clean. Keep this checklist and the detailed status there current
as each part is actually completed.

- [x] Alien vertical slice: all 13 TOML instances and experimental starting
  genomes, `std:3d/alien`, optional fauna genetics, example, tests and docs.
  VM/JIT, non-JIT, native and embedded-VM tests pass. The example currently
  reads stock from the repository root; portable data packaging remains open.
- [x] Human vertical slice: separate model and genetics, convert and compare
  ten TOML examples, share fauna validation, and give Explorer its own nomad
  asset. VM, no-JIT, native, bundled strict-bastion and embedded-VM tests pass.
- [ ] Apply the same fauna conventions to animals, birds, insects and fish
  without duplicating their shared generators. The fauna and breeding
  examples load packaged TOML and taxonomy is in optional demo policy, but
  the legacy named code has moved to `std:prefab/fauna/stock` for biome and
  Explorer; replace that duplicate catalog with explicitly supplied TOML.
- [ ] Keep basic land/water/air traits available where useful; leave specific
  biome/habitat catalogs and species selection to optional world assembly.
  Do not reinterpret legacy genome affinity bits without a migration.
- [x] Move the existing whole-world biome assembler to optional
  `std:demo/biome` and update its app and example imports.
- [ ] Keep genetics usable without prefabs. Consider separating model-specific
  phenotype/agent adapters from the reusable genetic operations.
- [ ] Carry the optional prefab `[genetics]` system declaration into the other
  domains; consumers must explicitly handle or reject the declared system.
- [x] Consolidate shared `std:art/color` RGB/RGBA types and helpers before
  refactoring textures; validate UI, isolated VMs and native builds.
- [x] Show every core texture primitive directly, migrate named materials to
  usage-grouped TOML prefabs, and refactor the Shiny viewer to browse them.
- [x] Move Shiny's biome kits and legacy world catalogs to `std:demo/biomes`
  and migrate their consumers without making them core texture dependencies.
- [ ] Visually review the new material standards and viewer; improve them as
  needed. Investigate native `loki-tp -test` game entrypoints and implement
  genuinely independent ORM/AO/height maps before presenting PBR maps.
- [ ] Restore the older UI, theme and form test suites blocked by the
  pre-existing `loki:term` `switch!` parser error.
- [ ] Separate plants, buildings and textures into reusable factories and
  optional domain genetics, with named instances in TOML. Building and texture
  named genomes have moved to TOML. Flora named genomes and the flora example
  use `prefab/flora`; core flora genetics no longer has named presets, and
  foliage named lookup has moved out of the low-level module. The building
  constructor is now independent in `std:3d/building`; texture construction
  is independent in `std:art/texture_surface`. Cultural ways and
  habitat policy still need to leave `building_genes`.
- [ ] Define asset replacement contracts and explicit optional-data packaging
  for app assets, bundles, workers and native executables. The app-owned asset
  contract is documented in `refactor.md`; worker/VM provisioning remains open.
- [ ] Include shared prefab TOML files in bundles alongside imported Loki modules.
  Explorer currently reads them from `std/prefab` and its bundle will not have them.
- [ ] Audit the other procedural domains and app-specific factories; separate
  app policy from reusable systems without requiring prefab stock.
- [ ] Stabilize genome compatibility once the new patterns settle.

## General MIDI

The aim: a player for any `.mid` file from the web, on our own synth. Done: channels, controllers, bend range, drum kits and `midi_seek` in `loki:audio`; 128 programs and seven kits in `std:audio/gm`; the sound board `examples/audio/gm`; the player `apps/midi`.

**1. The sounds, by ear.** Levels and pitch are measured, but nobody has listened yet.

- [ ] Go through `examples/audio/gm` family by family, and mend what sounds wrong. The ones to doubt first: grand piano, solo violin and cello, choir; the two distorted guitars (30, 31) are new and want a listen too. After a change, measure the loudness again (`LEVELS`).
- [ ] Keep the measuring as a script in `bench/`: it renders every program and drum, prints loudness, pitch and brightness, and writes `LEVELS` and `DRUM_LEVELS`. So far it was a throwaway.
- [ ] Listen to what plays the "Analog" wavetable, as it lost its constant part: `wt_supersaw` in the tracker and in `std:3d/shooter3d`.
- [ ] What the engine lacks for better ones, each only if the ear asks for it:
  - a hammer or pick noise at the start of a note, as a second layer: piano, xylophone
  - chords that share one distortion, as on a real amplifier: now each note has its own
  - a tremolo of the volume in an `Instrument`: tremolo strings and vibraphone make do with vibrato
  - the body of a violin or acoustic guitar in the instrument itself; now it is only an effect of a track (`fx_body`)
  - a hand clap of several bursts, and a cymbal that swells backwards
  - a slower, turning speaker for the organs

**2. The player, `apps/midi`.** Done, with pause, speed, transposing, notes, lyrics and markers in the engine. Left:

- [ ] Notes that are held when you pause or jump don't come back: `midi_seek` and `midi_pause` could start them again.
- [ ] Remember what was changed for a song: its instruments, volumes and speed.
- [ ] Repeat a part of a song, from bar to bar, for practice.
- [ ] A keyboard for each channel as another view, and notes that fall onto one.

**3. More of the files out there.**

- [ ] Read every file of a big, mixed collection: no crash, no note that hangs, and how long the slowest takes. `bench/tests/midi.loki` only damages one small file.
- [ ] Not read yet: time in SMPTE frames, and format 2, whose tracks are songs of their own but play at once now.
- [ ] Controllers without effect: portamento (5, 65, 84), sostenuto and soft pedal (66, 67), attack and release (72, 73), bank select (0, 32), pressure on one key.
- [ ] Roland GS and Yamaha XG, which many files are made for: their banks have more sounds, and a system message can make another channel the drums. `midi_drums` does it by hand.
- [ ] A limit on voices, with the quietest going first. There is none, so a dense file can take more than one core on a slow machine.

**4. Files by address.**

- [ ] A small HTTP client on `loki:net`, which has sockets and TLS: GET, redirects, a limit on size and time. Useful far beyond this, so a module of its own. Under `-bastion` it asks, like the rest of `loki:net`.
- [ ] Then the player opens a link. What comes from the web is untrusted, so the collection in 3 is tested first.

**Ideas.**

- [ ] A live MIDI keyboard as input, on Windows through `winmm`. The sound board can already be played on the computer keyboard.
- [ ] `std:composer` on these 128 instruments, so that a mood picks its band by name.
- [ ] Games that take a `.mid` as their music, with layers that `audio.add_midi_layer` fades.
- [ ] The tracker: programs of `gm` among its presets, and a `.mid` opened as a song.
- [ ] SoundFonts (`.sf2`), for people who want sampled instruments. It goes against "no samples", so only as an extra.

## Synth improvements

**1. Done:** one envelope type (`Adsr_Spec`, `Adsr_State`) with `hold`, a curved attack when `exponential`, the filter released in every mode, `make_instrument_value` complete, and `amp_env` for the modes that die away by themselves. The fields of `Instrument` stay flat. `cabinet` puts a guitar amplifier around the drive.

**2. Unified ADSR across all modes & modulation (`loki/audio/dsp.odin`, `fm_ks.odin`, `percussion.odin`, `synths_ext.odin`, `sample.odin`).**

- [ ] Add optional Pitch ADSR (`pitch_env` in semitones + pitch envelope parameters inheriting or overriding amp ADSR) across all modes.
- [ ] Optionally wire `Adsr_State` into sample voice playback (`loki/audio/sample.odin`), mapping `fade_in`/`fade_out` onto it cleanly.

**3. Script API, MIDI & tracker (`loki/audio/synth.odin`, `loki/audio/midi.odin`, `apps/tracker/`).**

- [ ] Add live per-track ADSR override `track_adsr(track, attack, decay, sustain, release)` (negative value = inherit instrument's own), matching `track_filter`, `drive`, `vibrato`, and `track_reverb`.
- [ ] Implement MIDI CC 73 (Attack), CC 75 (Decay), and CC 72 (Release) in `loki/audio/midi.odin` (centered at `64` = `1.0x` with exponential scaling like CC 74 Brightness, reset on CC 121 and `midi_channel_reset`, applied in `voice_start`/`voice_release`).
- [ ] Add per-track A/D/S/R override sliders, reset-to-preset button, optional envelope curve preview, and `.lkt` persistence in `apps/tracker/model.loki` and `apps/tracker/tracker.loki`.

**4. Tests & docs.**

- [ ] Add offline render tests (`audio.set_offline(true)` / `render_offline`) in `bench/tests/audio.loki` and `bench/tests/midi.loki` covering `track_adsr`, Pitch ADSR, and MIDI CC 72/73/75; verify VM, JIT, and `loki-tp` via `bench test`.
- [ ] Update `doc/API/media/audio.md`, `doc/HOWTO/music-synth.md`, `ai.md`, and `handover.md`.

**5. External visualization plugins.**

- [ ] External visualization plugins (`loki:vm`): dynamically load third-party `.loki` `vis.Visualizer` scripts from a folder in a sandboxed child VM (like `examples/runtime/plugins/`) without disk/network access.

**Open questions:**

- **Scope:** Full set (unified core + all 12 modes + Pitch ADSR + `track_adsr` + MIDI CC 72/73/75 + tracker sliders) or a narrower subset (e.g. engine-only without tracker UI, Pitch ADSR, or sample ADSR)?

## Later: more for games

For everything in the kit:

- One seed gives the same map, sprites and music on every run and system. Each part takes a sub-seed of its own: `procgen.sub(seed, "sprites")`.
- Modules are `std:`, in Loki, and only get what a game needs. Measure hot loops, as the JIT skips functions that touch arrays, structs or objects, and move what is too slow into Odin. What makes images returns `texture.Image` and doesn't need SDL.
- Use what is there first: `loki:math` (easing, `damp`, `Rng`, noise), `std:art/shiny`, `std:life/foliage`, `std:game/nav`, `std:audio/score`, `std:queue`, `loki:csg`, and what the games in `apps/` already do.

- [x] `std:3d/rig`: people and animals of stiff parts that move with their parents. See the [notes](#std3drig).
- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. `tunes.loki` of the roguelike is a start, with four moods, and the dungeon uses it too; begin with one mood and listen before adding more.
- [ ] `std:art/sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets. The roguelike draws its own tiles.
- [ ] `std:game/procgen`, second part: Wave Function Collapse.
- [ ] People of `std:life/humanoid_genes` in the villages of `std:demo/biome` and `apps/explorer`, dressed after the culture of the houses.
- [x] Procedural building construction into `csg.Solid` via
  `std:3d/building`, without requiring genetic or prefab inputs.
- [x] Procedural rocks into reusable `std:3d/rocks` CSG builders, with optional
  named starting points in `std/prefab/rocks`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.
- [ ] Weather in saved games: save and restore a `weather.Weather` (clock, mood, wetness, snow, and where its dice are). `apps/daft` keeps only the hour.
- [ ] Rain and snow that stay out from under roofs: `std:3d/sky` only knows `flakes`, so a game has to say when the player is inside.
- [ ] `examples/3d/csg/csg.loki` on `std:3d/world`, if it suits it.
- [ ] `std:stage2d`: `camera2d`, `actions`, `mixer` and `scene` in one, if 2D games want what `std:3d/world` is for 3D.
- [ ] Lode Runner: stop guards climbing out of a hole into a player standing on their head.

## Language

- [ ] `async` and `await`, in the [notes](#async).
- [ ] Named arguments.
- [ ] Labeled `break` and `continue`, and `do { ... } while`.
- [ ] `match` and `if` as expressions.
- [ ] Tagged unions plus a full rename of dispatch: `switch`/`switch!` become `match`/`match!`. Proposed design and migration are in [Tagged unions and `match`](#tagged-unions-and-match).
- [ ] Tuples / anonymous value structs (`(int, bool)` + destructuring), in the [notes](#tuples).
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

- [ ] `loki-tp -test` on a script with `init()` and `frame()` does not build (`Undeclared name: _loki_script_init`): the loop of the window is written out though the test build has no such functions. `loki -test` runs them.
- [ ] `loki-tp` links SDL3 into the executable, so that no DLLs go with it. Needs static libraries of SDL3, SDL3_image and SDL3_ttf, which Odin doesn't come with.
- [ ] Open `.fenrir` files with a double click on Linux and macOS too, and give them an icon. Windows: `loki -associate`.

Still open:

- Another bundle can claim the `id` of one that the user has, and get at its state. `loki` has to notice that, and a new version of the same program has to keep working.
- Limits for time and memory ([Bastion](#bastion)), which matter more once people run the bundles of strangers.
- Perhaps later: a lock that an author puts on an executable of `loki-tp`, against mistakes, damaged data and mods. `loki-tp` has its own versions of some file and system calls, which would need the same checks.

## Bastion

The protected sandbox: [doc/API/runtime/bastion.md](doc/API/runtime/bastion.md). Limits that a host can set, for its own scripts as well as for protected ones:

- [ ] Instructions per call or frame, or an interrupt hook, to cap work and stop endless loops.
- [ ] Memory, size of files and responses, open handles and workers, time for a call and for sockets.

## Network

- [ ] TLS 1.2, for servers that have nothing newer, such as `api.inaturalist.org` and `nginx.org`: Odin's `core:crypto/tls` only speaks 1.3. Better to wait for Odin, or use the TLS of the system, than to write it here.
- [ ] `loki/net/tls13` is a copy of `core:crypto/tls` with two small changes (see its README). Report them to Odin, and delete the copy when they are in.
- [ ] `loki:http` opens a new connection for each request, which is most of the wait for a tile of `std:earth/slippy`. Keep them open.

## OpenTelemetry

Simple, opt-in OpenTelemetry support with OTLP/HTTP JSON. The first useful result is a `std:otel` module that sends nested traces from a Loki app to a local collector; full SDK compatibility is not the goal.

- [ ] Add `std:otel` with `otel.configure(...)`, `otel.tracer(...)`, `otel.start_span(...)`, `otel.end_span(...)`, and `otel.log(...)`.
- [ ] Use `loki:http`, `loki:json`, `loki:time`, `loki:uuid`, and `loki:sys`; do not add Protobuf for the first implementation.
- [ ] Support `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_EXPORTER_OTLP_HEADERS`, `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES`, and `OTEL_SDK_DISABLED`.
- [ ] Default to `http://localhost:4318`, export traces to `/v1/traces`, and disable exports when no endpoint is configured or the SDK is disabled.
- [ ] Encode OTLP JSON traces with resource attributes, scope spans, 32-character hexadecimal trace IDs, 16-character hexadecimal span IDs, Unix-nanosecond timestamps, status, and primitive attributes.
- [ ] Export asynchronously in a spawned worker, with batching, queue limits, and non-fatal reporting of collector failures.
- [ ] Keep trace context explicit as `TraceContext` values passed through `MessageQueue` messages. Do not rely on shared thread-local state.
- [ ] Instrument GeoFetch first: place search, key calculation, each builder request, chunk assembly, cache hit/miss, export outcome, and complete region-build duration.
- [ ] Instrument the shared external-request path in `apps/geofetch/build.loki`, including HTTP method, host, status, duration, builder, and error kind; never export secrets or payload contents.
- [ ] Add optional runner resource metadata: Loki version, JIT or TP mode, host OS, service name, script or bundle identity, and hot reload count.
- [ ] Add network hosts from the OTLP endpoint to application `[bastion]` policies and bundle prompts.
- [ ] Keep export failures caught and non-fatal; never let telemetry interrupt an app frame or region build.
- [ ] Add tests for ID formatting, OTLP JSON shape, resource merging, parent-child spans, disabled export, batching, queue overflow, headers, endpoint parsing, and a fake local collector.
- [ ] Add a GeoFetch test that verifies one complete region-build trace and that every span closes.
- [ ] Add counters and histograms only after tracing is stable.
- [ ] Optionally add a disk queue for offline delivery later.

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

## Random biomes

Three `u64`s are a whole living world: ground, rock, water, plants, animals and sky that belong together. The full design, with all genes, rules and tests, is in [doc/plan-biomes.md](doc/plan-biomes.md). In this order, each step with its tests:

- [x] **`std:life/genes`**, and `std:life/fauna_genes` on top of it: a chromosome is a struct with tags. See [the page](doc/API/std/life.md#stdlifegenes).
- [x] **`std:life/texture_genes`**: sixteen families, `random`, `breed`; named genomes are optional prefab data. See [the page](doc/API/std/life.md#stdlifetexture_genes).
- [x] **`std:life/flora_genes`**: sixteen kinds, large ones for `foliage` and small ones for `groundcover`. See [the page](doc/API/std/life.md#stdlifeflora_genes).
- [x] **`std:life/building_genes`**: sixteen uses in 32 cultures, from huts to cathedrals, with `loki:csg`. See [the page](doc/API/std/life.md#stdlifebuilding_genes).
- [x] **`std:demo/biome`**: a kit of land, water, plants, animals, weather and a town; nineteen presets, `Atlas`, and a code to share. See [the page](doc/API/std/life.md#stddemobiome).
- [x] **`examples/3d/biome`**: a world to walk through; keys for a new one, mutate, breed, copy and paste the code.
- [x] **`apps/explorer`** (it was `noise_fly`): random biomes as a world. `B` a new one, `K` copies its code, `L` goes to a copied one, `loki apps/explorer biome savanna`.
- [x] **On the ground**: `X` in `apps/explorer` goes from flying to walking (first and third person), a car and a boat.
- [ ] **More on the ground**: doors and rooms in the houses, somebody to meet, a figure of one's own (three numbers), a crouch and a jump of the figure, a car and a boat to choose, other traffic, waves on the lakes of real land, bridges, a finer texture for roads, and a figure that is made in another thread (it takes 0.4 s the first time).
- [x] **Real places**: `std:earth/nature` reads observations from a region of `apps/geofetch`; Explorer's `nature_biome` adapter makes its kit. `apps/explorer` shows it over real land, and `K` copies the code of a random biome *like* the Zugspitze.
- [ ] **Houses of the place** (S to M): walls and roofs of real houses in the style of their country. Selectable regional house starting points are now in `std/prefab/building/houses.toml`; consumers choose an appropriate one. Applying them to real mapped buildings remains to be done.

Meshes and textures cost, not genes: make them when they are needed, in spawned functions, with a coarse stand-in first, shared by key, and with poses made ahead (moving the bones of every bird took 15 ms a frame).

## Tools

- [x] Format Document and format on save in VS Code, through `loki -format -` (plus `-check`, `-symbols`, CodeLens, disassembly, `.lasm` support, and tasks). See the [notes](#formatting-in-vs-code).
- [ ] Language server, debugger with breakpoints, profiler.
- [x] `.lasm`, an assembler for the VM's bytecode, for testing opcodes, trying out other small frontends and inspecting compiler output. See the [notes](#lasm) and [doc/API/runtime/lasm.md](doc/API/runtime/lasm.md).

## Data and queries

- [ ] Window functions: `derive { rank = row_number() over (partition by a order by b desc) }`.
- [ ] A query as a value, `Query<T>`, so that a filter can be a function and be built upon.
- [ ] Changes as last stages on a database table: `insert`, `update { ... }`, `delete`.
- [ ] Column storage chosen per field with a `@tag` (`f32`, `i32`, `u16`, `u8`).
- [ ] Mutable tables in columns for live entities (ECS archetypes), next to the present append-only ones.
- [ ] Arrow C Data Interface, for exchange with DuckDB, Polars and Python without copying. The structs are there, export and import aren't.
- [ ] A small Datalog module for graphs and rules (`reachable(a, b)`), apart from the `|>` syntax.

## Libraries

- [ ] More kinds of fields for `std:ui/forms`. See the [notes](#forms).
- [ ] UDP game networking (`vendor:ENet`).
- [ ] Physics (`vendor:box2d`, `vendor:box3d`), as a module to opt in to.
- [ ] Atlas packing for sprites and glyphs (`vendor:stb/rect_pack`).
- [ ] glTF skeletal animation.
- [ ] XML in `loki:encode`.
- [ ] Signed or encrypted saves and asset packs (`core:crypto`, chacha20poly1305 and ed25519).
- [ ] Only if needed: curl (HTTP/2), ggpo (rollback netcode), AMQP or Kafka.

## 2D vector scene graph and SVG

Done: `loki:vector` with its SVG reader, and `std:ui/vector_ui`. See [the page](doc/API/media/vector.md). Only if needed:

- [ ] SVG: `<marker>` (arrow heads), `<pattern>`, `<image>` with a picture inside, `<mask>`, text on a path, `<filter>` (blur and shadow).
- [ ] Drawing in bands on several threads, for large pictures that change in every frame; redrawing only the part that changed.

## Standard library modernization

Audit of all 44 `std/` modules against Loki's newer core language features (`match!`, `type_of(Enum).values`, `Iter<T>`/`TryIter<T>`/`yield`, `signature`, value `struct`s + `with { ... }` + 8-byte inline POD map keys, `is T x`, `defer`, multi-case `match`, and comprehensions). It is done but for two small things, and the examples and apps have had the same pass. Nobody outside of this repository uses `std` yet, so a change may break an API if it updates every caller in `apps`, `examples`, `std` and `bench`.

#### When the file is open anyway

- [ ] `std/life/foliage.loki` `Spec` and `std/life/tufts.loki` `Plant`: `class` → `struct`. They are settings, and `b = a` shares them now.
- [ ] `std/art/sprites.loki`: `struct Hsv { float h, s, v; }` in place of the `float[]` of `to_hsv`.

#### Already clean (do not churn) & design constraints

- Already idiomatic: `std/path.loki`, `std/timer.loki`, `std/tween.loki`, `std/vec2.loki`, `std/vec3.loki`, `std/ui/cells_ui.loki`, `std/art/font.loki`, `std/2d/camera2d.loki`, `std/2d/popups.loki`, `std/audio/mixer.loki`, `std/audio/score.loki`, `std/3d/sky.loki`.
- Do not force `Interface.method` + `this`-param functions onto `std/` callbacks (they close over external game state, not fields on the callback holder; `signature` is the right abstraction).
- Keep as `class`: `signal.Listener<T>` (re-entrant `disconnect`), `weapons.ModelSpec` (nullable when unarmed), `world.Scene` (one that was never set is an error, not an empty picture), `player3d.World` (shared mutable reference), `water.Sheet` (nulled after GPU upload), `popups.Popup` (mutated in place by `tally`).
- Measured, and slower than what is there: an `Iter<int>` in `physics2d.Grid.pairs` (by 20 to 60%), and `strings.lines` by way of `each_line`. A generator is for what may stop early or never ends, not for inner loops.
- `strings.without_prefix` keeps its way through `binary`: a slice would fail where the prefix ends inside a character, as in "e" and "é" of two runes.
- A struct with text or slices in it costs as much to make as a class: both are on the heap. `shiny.Named` and the meshes of `foliage` stay classes.
- Keep `-1` search sentinels (`strings.find_from`, `slices.index_of`), non-throwing `saves.load`/`save`, and permissive separator chars in `std/audio/score.loki`.

## To decide

- [ ] **Random biomes,** before `std:demo/biome` starts:
  1. Does a biome make its species from its three numbers, or list them? Suggested: make them, with pins for what a game wants fixed. A list would allow breeding one species inside a world, but the world becomes a file.
  2. How strange is random by default? Suggested: mostly believable, one in five alien, and a setting.

- [ ] `order` in queries: `nulls first` or `nulls last`.

---

# Notes

## Procedural systems and prefabs

The inventory, boundaries and staged migration are in [refactor.md](refactor.md). Nature's dependency on biome is separated; the next planned implementation slice is the shooter. The user wants to investigate the existing textures implementation separately before refactoring textures.

## PBR 3D materials

Done (`sdl:g3d`, `std:art/shiny`, glTF 2.0 loading, `loki/sdl3/shaders/surface.frag`, `bench/tests/pbr.loki`, `examples/3d/pbr/pbr.loki`):

- Opt-in `pbr` materials preserve every existing legacy and old-school `g3d.Material` default.
- `mapped_pbr(albedo, orm, normal, ao, height, emissive)` exposes a modern GGX surface path.
- The surface shader reads ORM (AO/roughness/metallic), normal, optional AO, height and emissive maps.
- Direct sun/point-light GGX, IBL-style environment reflection, clearcoat, emissive and ACES tone mapping are available only to PBR materials.
- glTF 2.0 base colour, metallic/roughness factors and textures, normal maps, occlusion maps and emissive maps feed PBR fields.
- Legacy 2D textures, old-school 3D materials, nearest filtering and posterization remain unchanged.
- Added nullable PBR companion maps to `loki:texture.Maps` and `sdl:textures.Maps`.
- Added realistic/PBR recipe alternatives: `real_stone`, `real_bricks`, `real_wood`, `real_metal`, `real_fabric`, `real_soil`, `real_concrete`, `real_marble`, `real_plaster`, and `real_forest_floor`.
- Added `P` mode switching and PBR map previews to `examples/2d/shiny/shiny.loki`.

Next:

- [ ] Generate physically distinct ORM, independent AO and height/emissive pixels from `loki:texture` recipe fields rather than companion-map fallbacks.
- [ ] Add displacement/tessellation or view-space parallax for `height_map`.
- [ ] Add PBR-specific IBL panorama prefiltering and split-sum environment mip levels.
- [ ] Add SSAO/GTAO, TAA and optional subsurface/anisotropy/cloth/sheen extensions.

## `std:3d/rig`

Done (`std/3d/rig.loki`, `g3d.draw_matrix` / `g3d.draw_model_matrix`, `bench/tests/rig.loki`, `examples/3d/rig/rig.loki`):

- `Quat`, column-major `Mat4` (`float[16]`), `Pose`, `Bone`, `Rig` with zero-alloc world matrix slices and `part_matrix` for stiff parts.
- Analytical 2-bone IK (`solve_ik_2bone`, `plant_foot`), `look_at`/`look_at_chain`, volume-preserving `squash_stretch`, `breathe`, and `apply_recoil`.
- Body-plan presets & procedural gaits: `humanoid`, `quadruped` (Walk/Trot/Gallop), `avian` (flap/glide), `serpent` (fish/snake wave), and `insect` (alternating tripod gait). Unblocks `std:life/fauna`.

## Tagged unions and `match`

This replaces ordinary dispatch and exhaustive enum dispatch with one keyword family. It does not add `match` as a second syntax parallel to `switch`; `switch` and `switch!` stop being Loki keywords and are renamed repository-wide.

- Ordinary `match (value) { ... }`:

```loki
match (kind) {
    case .Idle:
        stop();
    case .Move:
        walk();
    case .Attack:
        strike();
}
```

- Exhaustive `match! (value) { ... }`:

```loki
match! (action) {
    case .Idle:
        stop();
    case .Move p:
        move(p.x, p.y);
    case .Attack p:
        hit(p.target);
}
```

`match!` is exhaustive for enums and tagged unions. Adding a variant is a compile-time failure until every exhaustive match is updated. Ordinary `match` may omit cases and may remain an expression or statement by the existing expression design.

Enums keep their existing meaning and behavior: numeric member values, descriptions, and enum reflection such as `.values` remain unchanged. Use enums for named values; use unions for closed alternatives that may carry payloads. Union cases do not need enum-style descriptions or numeric values, and unions impose no built-in display-metadata scheme. A consumer that needs particular metadata defines an interface with the appropriate hooks; payload classes or structs can satisfy that interface as needed. Metadata is therefore chosen by the consumer and the payload types, not prescribed by the union.

### Union syntax

```loki
union Action {
    Idle,
    Move(float x, float y),
    Attack(int target),
}
```

This is a tagged value type whose cases may be empty or carry typed payloads. It should remain a value type unless a payload is a heap-owned type, with variant and payload layout decided at compile time.

Construction candidates:

```loki
Action.Move{.x = 3.0, .y = -1.0}
Action.Attack{.target = 42}
Action.Idle{}
```

Payload binding in `case` is proposed to use a named variant struct:

```loki
case .Move p:
case .Attack p:
```

If a variant has no payload, `case .Idle:` remains enough. The syntax checker should reject payload binding for payload-free variants and missing bindings for payload-bearing variants in exhaustive `match!`.

Payload names and variant names are never inferred by runtime reflection. A payload is only accessible after the compiler proves the current variant, not through an unchecked `Move.p` field access.

### Representation

- Add a tagged-union type in `loki/value.odin`, `loki/type.odin`/the compiler type table, reflection, serialization and runtime type information.
- Store the variant tag first and a compact value payload in an inline POD layout where the payload fits, following existing struct packing rules.
- Heap-owned payloads are reference-counted normally. Slices and strings inside variants remain slices with existing lifetime rules.
- No union method dispatch or virtual table is implied.
- A union can contain structs and may be recursive only through a class or an already-supported indirection, avoiding accidental infinite inline layouts.
- `match!` should preserve definite value/type narrowing for payload access. Ordinary `match` uses the same narrowing within each case.
- `is T x` remains useful for interfaces and can also test union variants if the existing design supports it.
- `union` should have no implicit conversion to a payload or to `Any`. A caller must match it explicitly.

### Runtime and backends

- One union tag and a payload slot, rather than a heap `class` for every instance.
- Numeric-only union cases remain JIT-compatible where the layout is fixed and the active payload is statically narrow.
- Heap payload reference counts and deallocation are integrated with Loki's existing refcount/Cycle Collector.
- `loki-tp` lowers unions to tagged Odin structs or generated discriminated structs; match arms lower to Odin `switch`.
- `.lasm`, bytecode, reflection, JSON/MessagePack, `loki:vm`, debugger and disassembly expose the variant tag and typed payload.
- Add `union`/`variant` information to hover, diagnostics and the language server once available.

### Full `match`/`match!` rename

The implementation is a rename, not an alias period:

- Rename lexer and parser tokens for `switch` and `switch!` to `match` and `match!`.
- Rename AST switch nodes to match nodes.
- Rename compiler diagnostics, formatter internals and code folding to match terminology.
- Rename all `switch`/`switch!` uses in Loki source, std, examples, apps, bench, docs, tools and tests.
- Update syntax highlighting and snippets in `tools/vscode-loki`.
- Remove `switch` and `switch!` from the grammar and reserved-keyword set. There is no compatibility alias unless a later migration mode is explicitly proposed.
- Update `handover.md`, README language examples, API docs and `-format` tests.
- Update every test that counts or disassembles switch opcodes/AST names.

### Weapon-system migration

The first migration target is [std/3d/shooter3d.loki](std/3d/shooter3d.loki) and [std/3d/weapons.loki](std/3d/weapons.loki):

- Replace `VisualKind` enum dispatch with a tagged union for projectile visual payloads.
- Replace `w.name` string checks in thrown-projectile rendering with a `ThrownKind` union:
  `SlingStone`, `Spear`, `Javelin`, `ThrowingAxe`, `Boomerang`, `WarHammer`.
- Replace `WeaponView` string/name/model inference with a tagged union:
  `Primitive(Part[] parts)`, `SDF(SDFModel model)`, `CSG(CSGModel model)`, `Custom(CustomDraw draw)`.
- Replace render switches for rocket, glob, shard, bolt, sphere, ring and thrown projectiles with exhaustive `match!`.
- Preserve compatibility only through source migration and the public catalog API; do not add runtime `switch` aliases.

### Tests

- Parser/formatter tests for ordinary and exhaustive match.
- Enum match and `match!` exhaustiveness tests, including preservation of existing enum values and descriptions.
- Union construction, payload narrowing and payload binding tests.
- Inline-layout, heap payload, nested union and recursive-layout rejection tests.
- Reflection, JSON/MessagePack, disassembly and `loki-tp` round trips.
- VS Code highlighting/snippet/format checks.
- Repository-wide grep proving no `switch` or `switch!` syntax remains.
- Shooter tests proving every projectile visual and every weapon view variant is exhaustive.

## Async

Single-threaded functions that pause and go on (unlike `spawn`, which starts an OS thread). Generators, `Iter<T>` with `yield`, are done: `loki/generator.odin` turns a function into a state machine in ordinary bytecode, so all backends have it, with `defer` run on completion, on an error and on `close()`. Scripts that wait, `std:coro`, are a module on top of that. What is left:

- **`async` / `await` (`Task<T>` + `loki:async`):**
  - `async T` / `async T!` returns `Task<T>` / `Task<T!>`; `await` suspends and yields `T` / `T!`, composing cleanly with `try await` and `await f() catch fallback`.
  - Structured combinators: `task.all`, `task.race`, `task.timeout`.
  - Non-blocking integration with `loki:net`, `loki:http`, `loki:mqtt`, `loki:nats`, `loki:redis`, `loki:time`, plus `await q.recv_async()` to bridge `spawn()` worker `MessageQueue`s into `frame(dt)` without polling.
  - Standalone `async void! main()` runs an automatic event loop in `loki`; embedded/SDL scripts drive it via `loop.poll(dt)`.

## Formatting in VS Code

The formatter is done; only the plugin (`tools/vscode-loki`) is missing. It has a grammar and snippets but no code, so Format Document (Shift+Alt+F) does nothing for Loki.

- **What `loki` does already:** `loki -format -` reads the script from standard input and writes it laid out to standard output, with the line endings it came with. If it can't, it writes nothing there, exits with 1, and says why on standard error: `loki: input: 1:11: this text never ends`, with line and column from 1.
- **The code:** one plain `extension.js`, without Node packages or a build step. It calls `vscode.languages.registerDocumentFormattingEditProvider("loki", ...)`, starts `loki -format -` with `child_process.spawn` (no shell), writes `document.getText()` to it as UTF-8, and returns one edit for the whole text, or none if nothing changed. Format Document, `editor.formatOnSave` and unsaved files then work by themselves. Stop the process when VS Code cancels, and after a few seconds.
- **Which `loki`:** a setting `loki.path`; if it is empty, `bin/loki.exe` (`bin/loki` elsewhere) in the workspace folder, then `loki` on the PATH. If there is none, say so once and name the setting.
- **Errors:** never touch the text. Show the message in the status bar or as a diagnostic at its line and column, not in a pop-up: with format on save, half-written scripts are normal.
- **Format on save** stays the user's choice. Put `"[loki]": { "editor.formatOnSave": true, "editor.defaultFormatter": "<publisher>.<name>" }` in the plugin's readme, and perhaps in this repository's `.vscode/settings.json`.
- **`package.json`:** `"main": "./extension.js"`, `"activationEvents": ["onLanguage:loki"]`, the setting under `contributes.configuration` (`"scope": "machine-overridable"`), and `capabilities.untrustedWorkspaces` as `"limited"`: a folder that isn't trusted must not choose which program runs, neither with `loki.path` nor with its own `bin/loki.exe`. New version number.
- **`build-vsix.ps1`** lists everything by hand: add `extension.js` to `$files` and `.js` (`application/javascript`) to `$contentTypes`. It also calls the plugin a web extension (`__web_extension`, `ExtensionKind` `ui,workspace,web`), which can't start programs: make that `workspace`. Check `.vscodeignore` too.
- **Try:** a script with `\r\n`, one with `\n`, one with letters like `é`, an unsaved one, one with an error (stays as it is), format on save, and no `loki` to be found. A second format changes nothing.
- **Until then**, a task that runs `bin/loki.exe -format ${file}`, with a key binding to `workbench.action.tasks.runTask`, does the same for saved files.
- **Later:** the same process with `-check` could show compile errors in the editor, a first step to the language server.

## `.lasm`

- One mnemonic per `Op`, with labels and names in place of numbers, and packed operands written out (`cmp_s <=`, `glob_match "pat" item 2 ci`, `call_field Type.f 2 self`). No optimizer, no registers.
- What `vm_disassemble` prints should assemble back into the same program.
- Unstable and for trusted code only: the VM trusts the compiler, and wrong bytecode breaks memory safety. A second full language should target the AST instead.
- Order: assembler into a `Program` with `vm_load_asm(vm, source, file)`; `-dis-asm`; then a verifier (operand bounds, jump targets, stack depth at every merge, coarse value kinds, every path returns).
- The full draft of the syntax: `git show 4b591c6:"Loki language assembler.md"`.

## Real places and animals

Real places as game worlds that work offline, from open data. Done: `std:earth/geo`, `std:earth/tiles`, `std:earth/terrain`, `std:earth/places` and `std:earth/slippy`, with `apps/atlas`; the files of [`std:earth/region`](doc/API/media/regions.md) with heights, land cover, water, streams, roads, buildings, places, trees, hedges, plants, climate, rock and a picture from space, and `apps/geofetch`, which makes them. Next, in this order:

0. [ ] **Real land faster.** `sdl:g3d` skips what is off screen and draws cheaper since December 2026 (Torndirrup: 30 to 21 ms a frame). It is draw calls that cost, about 2,000 a frame there, not pixels: half the pixels save 2 ms, no MSAA 1 ms, no shadows 1 to 2 ms, so baking light isn't worth it. Left, the best first:
   - **Water in few pieces.** Every square of land draws its own (`horizon.draw_water`, `draw_stand_water`, `draw_lakes`): over 700 draw calls by the sea. Join those of a level into one mesh for each far tile.
   - **A cheaper mirror.** It draws all the far land again, 5 to 8 ms. Only near land and big shapes in it, and no mirror at all when no water is in the picture (`find_lake` only looks at the chunks).
   - **Far land baked into blocks.** `horizon.stands` has a mesh for each square of 64 units, up to 600. The worker could join 4x4 of them, and keep the finished meshes in `state`, so that a second visit loads at once.
   - **Animals as copies:** `growth.draw_herds` has a draw call for each animal; one `g3d.copies` for each pose and herd instead. 1 to 2 ms in random biomes.
   - `gpu_texture_of` asks SDL for a property for every texture of every draw call; it could be remembered with the texture.
1. [ ] **More for real land in `apps/explorer`,** which has any region of `std:earth/region` at 5 m a unit: bridges by the `level` of a road, roofs by their kind, sounds of the place (cow bells, birds by their kind, towns), a page to choose and fetch a place in the game itself, `lights` in towns at night.
2. [ ] **Roads, houses and water as meshes, for every game:** `apps/explorer/settle.loki` builds them for its own chunks. What a second game needs too goes into a module of `std`.
3. [ ] **From plants to models:** families choose presets of `std:life/foliage` (`Pinaceae`: pine, `Arecaceae`: palm), the kinds of `cover` a set of `std:art/shiny`. Birds, frogs and insects by region for the sounds: the layer `animals` has them.
4. [ ] **More builders in `apps/geofetch`:**
   - `canopy`, how high the trees stand, from Meta and WRI (1 m). Its files have no tiles and no smaller versions, so find out first what a chunk costs.
   - better heights of single countries (`AU` ELVIS, `US` 3DEP, `GB` LiDAR, `NZ` LINZ, `JP` GSI), when a second country needs it.
   - others that are free and were tried: soil (SoilGrids), lights at night (NASA GIBS), airports with runways (OurAirports), earthquakes (USGS), articles about places (Wikipedia).
5. [ ] Heights for buildings that have none on OpenStreetMap, which are most.

Every source has its credit and its hosts, and a bundle asks for those hosts in `meta.toml`.

#### Procedural organic animals (`std:life/fauna` + `loki:sdf` + `std:art/shiny`)

Done (`loki/sdf/`, `std/art/shiny.loki`, `std/3d/rig.loki`, `std/life/fauna.loki`, `g3d.update_mesh`, `bench/tests/sdf.loki`, `bench/tests/fauna.loki`, `examples/3d/fauna/fauna.loki`, `examples/3d/rig/rig.loki`):

- **`loki:sdf`:** zero-SDL 3D Signed Distance Fields (`sphere`, `ellipsoid`, `box`, tapered `capsule`, `cylinder`, `torus`, `plane`, `mirror_x`, `smooth_union`/`subtract`/`intersect`, `onion`, `paint_grad`), Surface Nets meshing with Newton projection, 4-tap analytic normals, baked 3-tap AO, triplanar UVs, and native 4-bone LBS (`bind_skin` + `deform`).
- **Organic `std:art/shiny` normal-map recipes:** `fur`, `feathers`, `fish_scales`, `reptile_skin`, `chitin` and `wool` wired via `fauna.surface_recipe(...)` and `textures.maps(...)`.
- **`std:life/fauna`:** 5 biological body plans (`Quadruped`, `Avian`, `Aquatic`, `Sprawling`, `Arthropod`), 25 presets, LOD 0–2, coats as one picture around the body (`coat`), seamless SDF bodies smoothly skinned to `std:3d/rig` skeletons, habitat/taxonomy mapping, and `Agent` behaviours (`Graze`, `Wander`, `Flock`, `Swim`, `Perch`, `Flee`).
- **`std:life/fauna_genes`:** 192-bit 3-chromosome value struct (`body`, `coat`, `behavior` `u64`s) over `std:life/fauna` + `std:art/shiny` with lossless encode/decode, hex & ACGT codon serialization, combinable texture effects (`wet`, `mossy`, `snowy`, `weathered`, `scorched`), chromosome swapping, breeding, mutation, similarity, elitist tournament evolution, and live AI trait tuning.

## Forms

`std:ui/forms` and `std:ui/forms_ui` are done, for text, numbers, toggles and choices. Left, for when something needs them:

- text with several lines, tables of rows, a Markdown note between fields, and forms with pages
- fields inside of a field that is a struct itself

## Tuples

Anonymous value structs (`(int, bool)` / `tuple<A, B, ...>`) with destructuring. Considered as a sidetrack during `.lasm` / Mini-Go work — useful eventually, but lower priority than tagged unions.

- **Where they earn their keep:**
  - Multiple return values + destructuring (`(int, bool) lookup(...)`, `int q, int r = divmod(a, b)`) without throwaway `DivResult` / `HitResult` structs.
  - Zero-allocation composite map keys (`map[(i32, i32)]Tile` for grid games, reusing existing `<= 8`-byte inline POD struct packing).
  - Cleaner generic combinators such as `iter.zip` returning `(A, B)`.
- **Why they are heavier than they look in Loki:**
  - Parser ambiguity with `(a, b) => expr` lambdas and `(expr)` grouping in `loki/parser.odin` and `loki/format.odin`.
  - Cross-cutting touch points across `compiler.odin`, `infer.odin`, `reflect.odin`, `serial.odin`, `loki:vm`'s `vm_copy_value`, and `tools/loki-tp/` (Odin has multi-return procedures rather than first-class tuple values, so `loki-tp` must still emit generated structs under the hood).
- **Recommended design if full tuples are tackled:**
  - **No new VM `Type_Kind` or opcodes** — lower `(A, B)` as compiler sugar to a canonical monomorphized value `struct` (`__tuple_2<A, B>` with `_0`, `_1`), inheriting inline POD layout automatically, paired with destructuring assignment (`(a, b) = ...`).
  - Meanwhile, `T!` already covers `(T, error)` and generic value structs (`struct Pair<A, B> { A a; B b; }`) cover most ad-hoc cases; `examples/lang/minigo/compile.loki` lowers Go multi-returns directly to generated `.lasm` value structs (`__tup_*`).
- **Alternative 1 — Odin/Go-style multi-return (recommended over full tuples if return ergonomics is the main goal):**
  - Syntax: `(int, string, bool) f(...)` with `return a, b, c;` and call-site `int a, string b, bool c = f();` (plus `_` discard).
  - 100% compile-time type & arity checked (`loki -check` catches swaps and missing values).
  - Zero heap allocation even when returning strings/slices: `Ret` takes a count `a = N` (default `1`) leaving `N` values directly on the VM stack for the caller to `store_local`, keeping numeric multi-returns JIT-friendly.
  - Avoids `(a, b)` vs `(a, b) =>` lambda parser ambiguity and adds no new `Type_Kind` in `reflect.odin`, `serial.odin`, or `loki:vm`.
  - Maps 1:1 to Odin's native multi-return procedures (`-> (i64, string, bool)`) in `tools/loki-tp/` with no synthesized structs.
  - Trade-off: doesn't provide composite map keys (`map[(i32, i32)]Tile`) or `Iter<(A, B)>`, where a 1-line inline POD `struct` already works.
- **Alternative 2 — Destructuring `Any[]` (`int a, string b = f()` over `Any[]`):**
  - Saves cast boilerplate at the call site, but stays runtime-checked only (no compile-time arity/type safety).
  - Still allocates an `Array_Obj` on the heap, keeps both caller and callee out of the JIT, and isn't a value/map key.
- **Generic `Pair<A, B>` note:**
  - `struct Pair<A, B>` works today as a static, inline-packable pair/HList (no `Any`; `Pair<i32, i32>` packs in 8 bytes), though fixed type depth prevents arbitrary-length `length`/`reverse` without variadic generics.
  - Recursive/dynamic Lisp-style `cons`/`car`/`cdr` lists require a `class` (`class Cons<T>` for typed lists, or `class Pair<Any, Any>` for full dotted pairs/S-expressions).

