# Loki: todo

Open work only. How things work, and what a new feature comes with, is in [handover.md](handover.md). Designs that take more than a line are in the [notes](#notes) at the end.

## Priorities

Size: S is a session, M a few, L many.

| | What | Size | Waits for |
|---|---|:-:|---|
| **Next** | [Programs as folders](#programs-as-folders): asking for permissions, and assets in `loki-tp` | L | |
| | [Limits for scripts](#bastion): instructions, memory, time | M | |
| | [Small things in the language](#language): named arguments, labeled `break`, `do while`, `Any` | M | |
| | [Forms](#forms): `std:forms` and `std:forms_ui` | M | |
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

In steps:

- [ ] Asking the user for what `[bastion]` wants, and remembering the answer. Until then the user allows it with `-bastion:` options. Without a terminal or a window to ask in, the answer is no.
- [ ] `loki-tp` packs `assets`, and puts `name`, `version`, `author` and `icon` from `meta.toml` in the executable. It copies the DLLs that a program needs, later a static SDL3.
- [ ] A locked program may open the files that the user names on the command line or picks in a dialog, so that `loki convert.fenrir photo.png` needs no permission.
- [ ] `loki -bastion critter`, to try a folder as its bundle will run. The `-bastion:` options stay.
- [ ] `loki -bundle` and `loki -check` say what a program uses but doesn't ask for: "critter uses loki:http, but meta.toml asks for no network".
- [ ] Move `std:saves` and the examples to assets and state. In a bundle `std:saves` is denied now, as it uses `files.save_dir()`.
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

- [ ] `std:font`: `sans()` and `serif()` next to `rounded()` and `mono()`. See the [notes](#fonts).
- [ ] `loki:ui`: a second font, so that code in Markdown and `ctx.terminal` can use `font.mono()` between normal text. Their rows are 3 pixels higher than the font, so the lines of boxes don't join yet.
- [ ] `std:forms`: a form for a struct, in a terminal or a window. See the [notes](#forms).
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

## Fonts

Two more looks for `std:font`, from the same strokes. `rounded()` (the default, unchanged) and `mono()` are done.

- **`font.sans()`:** `round = 0.65`, level strokes a little thinner than upright ones (`contrast = 0.15`), and letters slightly closer together.
- **`font.serif()`:** `contrast = 0.42`, and feet on the ends of the strokes (`serif = 0.55`).
- **New fields of `Look`** are 0 or `false` in `rounded()`, so that `font.look() == font.rounded()` and no game changes.
- **`contrast`** belongs in `Drawn.line`, from the direction of each piece: `dot` there already makes a piece thicker by itself, so a thinner one is a negative `dot`. Thin strokes have to stay whole pixels, at least one, and as odd or even as the pen, or the sharp edges are lost: the test "the size is what it says, and edges are sharp" only looks at `H`, so add letters with level strokes such as `E`.
- **`serif`** only on letters, not on `!`, `"`, `/` and `|`, and not on closed strokes (`O`, `0` start and end at the top). The ends of strokes aren't enough: in `E`, `B`, `D`, `F` and `L` the foot of the stem is a corner in the middle of a stroke, while the same corner in `b` has none. It may need a mark in the table of strokes.
- **With `mono()`:** `face` squeezes a letter with `narrow` before `trace`, from the widest point of its strokes. Feet that `trace` adds are not in that width, so a serif in a cell needs room for them. `WIDER` has strokes with feet for `I l i j r 1`: don't add them twice.
- **Lines and blocks** (`SHAPES`, `shape`) are pixels in `Drawn.ink`, not strokes: `contrast` and `serif` don't touch them.
- **To look at it:** `examples/fonts` could show the looks by name.

## Forms

Forms that work in a terminal and in a window, with the themes of `loki:themes`.

#### `std:forms`

- **Two modules.** `std:forms` has the fields, the checks and the terminal version (`std:tui`). `std:forms_ui` draws the same form with `loki:ui`. They can't be one: importing `loki:ui_sdl` makes a script need SDL3, also when it only wants the terminal.
- **Which one runs.** A script that imports `std:forms_ui` gets the window, and others the terminal. `sdl_available()` says whether the script has SDL3, not whether a window is open.
- **On `std:cells`.** A form in the terminal is drawn on a `cells.Grid`, which sends only what changed, so typing doesn't flicker.
- **In a window** a form is drawn in each frame, `form.draw(ctx)`, and says when it is done, as `frame()` can't wait. `run()`, which waits, is for the terminal and for programs that have no window yet.
- **First `forms.edit`:** `ServerConfig cfg = try forms.edit(ServerConfig{});` makes the fields from `type_of(T)` and the tags `@rename`, `@range` and `@skip`, checks them, and returns the struct. The builder, `forms.form("Title").text(...).toggle(...).run()`, makes the same list of fields.
- **First fields:** text, `int` and `float` with a range, toggle, choice (enums), and an error next to each field. Later, when something needs them: several lines, tables, markdown, pages.
- Without a terminal or a window to ask in, `edit` and `run` return an error.
- A good first user is the question that `loki` asks when a [bundle](#programs-as-folders) wants more than its assets and state.
