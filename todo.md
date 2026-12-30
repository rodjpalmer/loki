# Loki: todo

Open work only. How things work is in [handover.md](handover.md), and what a new feature comes with is in [workflow.md](workflow.md). Designs that take more than a line are in the [notes](#notes) at the end.

## Priorities

Size: S is a session, M a few, L many.

| | What | Size | Waits for |
|---|---|:-:|---|
| **Next** | [Programs as folders](#programs-as-folders): `assets` and `state`, and locked executables | L | |
| | [Limits for scripts](#bastion): instructions, memory, time | M | |
| | [Small things in the language](#language): named arguments, labeled `break`, `do while`, `Any` | M | |
| **Later** | [More for games](#later-more-for-games): `std:rig`, `std:composer`, decals, debris | M each | a game that needs them |
| | [Speed, start and platforms](#vm-and-platforms): allocation, bytecode files, Linux | M each | |
| | [Tools](#tools): language server, debugger, `.lasm` | L | |
| | [`async` and `await`](#async): connections and files without threads | L | a program that needs it |
| | [Queries](#data-and-queries) and [libraries](#libraries) | S to M each | somebody who needs them |
| **Some day** | [Real places and animals](#real-places-and-animals): maps, plants and animals from open data | L | `std:rig` |

The zero-asset game kit is done: `examples/platformer`, `examples/roguelike` and `examples/dungeon` have no image or sound files.

## Later: more for games

For everything in the kit:

- One seed gives the same map, sprites and music on every run and system. Each part takes a sub-seed of its own: `procgen.sub(seed, "sprites")`.
- Modules are `std:`, in Loki, and only get what a game needs. Measure hot loops, as the JIT skips functions that touch arrays, structs or objects, and move what is too slow into Odin. What makes images returns `texture.Image` and doesn't need SDL.
- Use what is there first: `loki:math` (easing, `damp`, `Rng`, noise), `std:shiny`, `std:3d/foliage`, `std:nav`, `std:audio/score`, `std:queue`, `loki:csg`, and what the games in `examples/` already do.

- [ ] `std:rig`: people and animals of stiff parts that move with their parents. See the [notes](#stdrig).
- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. `tunes.loki` of the roguelike is a start, with four moods, and the dungeon uses it too; begin with one mood and listen before adding more.
- [ ] `std:sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets. The roguelike draws its own tiles.
- [ ] `std:procgen`, second part: Wave Function Collapse.
- [ ] Procedural rocks and buildings into `g3d.Builder` or `csg.Solid`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.
- [ ] Weather in saved games: save and restore a `weather.Weather` (clock, mood, wetness, snow, and where its dice are). `examples/daft` keeps only the hour.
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

A folder is a program: `loki critter` runs it, and `meta.toml` describes it (done). Next are its data, and what it may reach. The design:

`loki` is for developing and for tools (`-check`, `-test`): it trusts the developer and locks nothing by itself. `loki-c` and `loki-tp` make programs to give away: those are locked, unless `meta.toml` grants more.

| Filesystem | Sees | `loki critter` | an executable |
|---|---|---|---|
| assets | images, fonts, sounds, models: only to read | `critter/assets` | a zip inside it |
| state | settings, databases, saved games: to read and write | `critter/state` | the system's folder for the app, or `state` next to it if there is one |
| system | the whole computer | there | denied, unless granted |

- Assets and state are the same with and without the lock, so a program that only uses these two behaves the same everywhere. Neither can be left with `..` or a link.
- Paths as they are now (`fs.local`, `load_texture("a.png")`) belong to the system. When it is denied they give the error `.Denied`; the script still compiles and runs.
- Loaders take a path, and glTF files open others, so a manager gives paths that all loaders know: `load_texture(app.assets.path("hero.png"))`. The names (`import "loki:app"`, `app.assets`, `app.state`, `app.system`) are a proposal.
- `state` is made when it is first used, as a copy of `assets/skeleton`. It is never packed.

```toml
id = "rod.critter"                # names the folder for its state: never change it

[bastion]                         # what an executable may do besides; nothing: assets and state only
net = ["api.example.com:443"]
system = false                    # true: the whole computer
```

In steps:

- [ ] The three filesystems in `loki`, on the providers of `loki:fs`. A wrong case in the name of an asset (`Hero.PNG`) is an error on Windows too, as in a zip.
- [ ] Loaders read assets from memory: images, fonts, sounds, MIDI, models, maps, shaders.
- [ ] `loki-c` and `loki-tp` pack `assets`, and put `name`, `version`, `author` and `icon` from `meta.toml` in the executable.
- [ ] The lock in executables, from `[bastion]`. `loki-c` has the runner's bastion in it already; `loki-tp` has its own versions of some file and system calls, which need the same checks. The code of a program has to load from outside the folders that it sees: now a script has to be in the bastion's root.
- [ ] A locked program may open the files that the user names on the command line or picks in a dialog, so that `convert.exe photo.png` needs no grant.
- [ ] `loki -bastion critter`, to try a program as its executable will be. The `-bastion:` options stay.
- [ ] The builders and `loki -check` say what a program uses but isn't granted: "critter uses loki:http, but meta.toml grants no network".
- [ ] SDL3: both builders copy the DLLs that a program needs, later a static SDL3.
- [ ] Move `std:saves` and the examples to assets and state.

What is still open is how the lock of an executable works in detail. It limits what mistakes, damaged data and mods can do. It proves nothing to the user about the author, who could have built the program without it. For scripts of strangers there are `loki -bastion:...` and `loki:vm` with a policy: there the `meta.toml` comes with the script, so it may only ask.

## Bastion

The protected sandbox: [doc/API/runtime/bastion.md](doc/API/runtime/bastion.md). Limits that a host can set, for its own scripts as well as for protected ones:

- [ ] Instructions per call or frame, or an interrupt hook, to cap work and stop endless loops.
- [ ] Memory, size of files and responses, open handles and workers, time for a call and for sockets.

## VM and platforms

- [ ] Faster allocation in the VM: every object is a call to the system's heap, which is most of the time in programs that make many. Size classes per thread would help.
- [ ] Save compiled bytecode, to start faster or ship without source. Git has a start: `loki/native_image.odin` before the native compiler was removed (in `56f86d9`) wrote and read a whole `Program` by reflection.
- [ ] On Linux and macOS, load SDL3 only when a script uses it, as on Windows. Now it has to be installed for `loki` to start.

## Tools

- [ ] `loki -format`: one layout for all scripts, next to `-check` and `-test`. It has to keep comments, which the lexer drops now.
- [ ] [UI library (`loki:ui`)](#ui-library-lokiui): friction fixes, finished widgets (`textbox`, `dropdown`, windows, nav), overlays, and tool/inspector widgets.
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

- [ ] UDP game networking (`vendor:ENet`).
- [ ] Physics (`vendor:box2d`, `vendor:box3d`), as a module to opt in to.
- [ ] Atlas packing for sprites and glyphs (`vendor:stb/rect_pack`).
- [ ] glTF skeletal animation.
- [ ] XML in `loki:encode`.
- [ ] Signed or encrypted saves and asset packs (`core:crypto`, chacha20poly1305 and ed25519).
- [ ] Only if needed: curl (HTTP/2), ggpo (rollback netcode), AMQP or Kafka.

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

## UI library (`loki:ui`)

Remove friction and expand the existing skeleton across [loki/ui/ui.loki](loki/ui/ui.loki), [loki/ui/ui_themes.loki](loki/ui/ui_themes.loki), and [loki/ui/ui_sdl.loki](loki/ui/ui_sdl.loki):

- **Friction & boilerplate:**
  - Composable `Painter` overrides so customizing a few widgets doesn't require forwarding all 19 methods (pairs naturally with `Interface.method` callable fields).
  - Slimmer app/frame setup helper (combining `Renderer2D`/`GpuRenderer`, `Context`, `HostSync`, and event wiring).
  - First-class `std:font` support in `ui_sdl` so zero-asset UIs don't need `.ttf` files or fall back to raw 8×8 text.
  - Multi-button mouse support (right-click, middle-click) in `feed_mouse_button` / `Context`.
  - Global UI scale factor (`ctx.scale`) for HiDPI displays.
- **Finish existing skeletons:**
  - `textbox`: text selection (`Shift+Left/Right`, mouse drag-select, real `Ctrl+A`/`C`/`X` on selection) and horizontal scrolling for long text.
  - `dropdown`: keyboard navigation (`Up`/`Down`/`Return`), scrolling for long option lists, and eliminate the 1-frame selection lag.
  - Windows: edge resizing (not just the 16×16 corner grip), close button (`open` state), horizontal scrollbars, and optional auto-fit height.
  - Keyboard & gamepad navigation: add keyboard support to `header`, `tabs`, `dropdown`, and scrollable panels, plus gamepad D-pad/stick navigation.
  - `color_picker`: HSV square/wheel + hex input in addition to RGBA sliders.
  - 3D diegetic interaction: demonstrate raycast-to-UV clicking on the 3D monitor via `CanvasRenderer.feed_uv` in `examples/ui/ui_3d_demo.loki`.
- **New containers & widgets:**
  - Overlays: modal dialogs (`begin_modal`), right-click context menus (`begin_popup`), timed toast notifications, and delayed/multi-line tooltips.
  - App/tool chrome: menu bar (`begin_menubar` / `menu` / `menu_item`), resizable splitters (`hsplit` / `vsplit`), status bar helpers.
  - Data & inspector widgets: wrapped text (`text_wrapped`), multiline `textarea`, numeric drag/stepper (`drag_float`, `drag_int`, `vec2`/`vec3`), selectable **List / Table** (columns, sorting, virtual scrolling), and collapsible **Tree** nodes.
  - Custom draw slot: `Rect r = ctx.canvas(h)` returning an interactive rect + draw access for waveforms, minimaps, graphs, and custom editors.
