# Loki: todo

Open work only. Finished items are removed; how things work is in [handover.md](handover.md), and [workflow.md](workflow.md) says what a new feature comes with.

## Priority: Zero-asset procedural game kit

Building blocks for small scripted 2D and 3D games without external assets: maps, pictures, sounds and music are all made by code. Each step ends with a playable game of a few hundred lines in `examples/`, and a module only gets what that game needs.

For all steps:

- **One seed** gives the same map, sprites and music again, on every run and system. Derive independent sub-seeds per subsystem (`map`, `sprites`, `sfx`, `music`) so tuning one generator never scrambles the others.
- **Modules are `std:`, in Loki.** Pure-Loki image generators (`std:sprites`, generated font) stay SDL-free by returning `texture.Image`, which `textures.of(img)` already uploads. The JIT skips functions that touch arrays, structs or objects, so measure hot loops (cells, particles, broadphase) and move what is too slow into Odin.
- **Use what is there:** `loki:math` (31 `Ease` curves, `damp`, `Rng`, noise), `std:shiny`, `std:foliage`, `std:camera3d`, `std:player3d`, `std:score`, `std:queue`, `loki:csg`, and what `noise_fly`, `speed` and `examples/pathfinding` already do.

### Step 1a: a playable 2D arcade game (core loop)

A small platformer with shooting: it needs all six modules, where a space shooter would do without tile maps, coyote time and parallax. In this order, with the game growing alongside.

- [ ] `std:actions`: named actions (`"jump"`, `"fire"`, `"move_x"`) bound to keys, mouse and `sdl:gamepad` with dead zones; coyote time and jump buffering for 2D games (a `player3d.Walker` has its own).
- [ ] `std:physics2d`: circles, boxes and tile maps: sweep and slide, a spatial hash to find pairs, 2D raycast.
- [ ] `std:camera2d`: smooth follow, look-ahead, zoom, bounds, screen to world and back, parallax layers, shake.
- [ ] `std:sprites`, first part: sprites from string grids (as in PICO-8) and symmetric ships, monsters and items by seed, with outlines, shading and palette swaps; returns `texture.Image` (no SDL dependency).
- [ ] `std:sfx`: arcade sounds in one call (`jump`, `laser`, `coin`, `hit`, `explosion`, `powerup`, `blip`, `footstep`) on `loki:audio`, each varied slightly by seed, with per-sound cooldown / voice capping so rapid hits don't clip. Plays on the tracks that `std:mixer` keeps for it (`mixer.POOL`).
- [ ] `std:particles2d`: bursts, trails and rings, with colour and size over their life, gravity and drag.

### Step 1b: 2D polish, framing and readable text (on the same arcade game)

- [ ] `std:tween`: springs, hitstop, flash on hit, damage and score popups. The easing curves are those of `loki:math`.
- [ ] Generated font (`std:font`): a font of strokes (ASCII + Latin-1), drawn crisply at the size asked for, with outline and drop-shadow, as a `texture.Image` atlas, next to the built-in 8x8 ASCII-only `draw_text` and without shipping `.ttf` files. Not SDF: that needs a shader of its own, and 2D drawing has none.
- [ ] `std:scene`: title, game, pause and game over, with fades, and a simple menu for keys, mouse and gamepad. Small; high scores and save slots go into a helper of their own over `loki:json`. Scripted sequences wait for [coroutines](#coroutines-generators-and-async).

### Step 2: a roguelike

- [ ] `std:procgen`, first part: rooms and corridors (BSP), caves (cellular automata), mines (drunken walk), and scattering props and enemies with minimum spacing (Poisson disk).
- [ ] `std:nav`: A* on grids (from `examples/pathfinding`), flow fields for many enemies, field of view and line of sight.

### Step 3: a first-person dungeon on the same maps

Uses existing `std:player3d`, `std:camera3d` and `std:foliage`.

- [ ] Grid to 3D: floors, walls, ceilings, doors, pillars and lights from a tile grid, as `g3d.Mesh` with colliders and UVs. `g3d` has 8 point lights at a time, so pick the nearest.
- [ ] Billboards in `sdl:g3d`: camera-facing quads showing one frame of a sprite sheet, with both **cylindrical (Y-locked)** mode for upright enemies/pickups/plants and **spherical** mode for explosions/flares. Cut-outs write depth and cast shadows in the solid pass; `Material.cut` keeps their edges right with mipmaps.
- [ ] Sort transparent `sdl:g3d` draws back to front: needed for see-through billboards (smoke, soft explosions, ghosts, halos) and glass. Only a material's own alpha below 255 blends now; one with a soft texture has to be able to ask for it.

### Later, when a game needs them

- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. Start with one mood and listen, before `ambient`, `explore`, `combat` and `boss`.
- [ ] `std:rig`: characters and animals of several stiff parts that move with their parents, without glTF skinning.
  - A tree of bones that gives each part its place in the world. A `Transform` can't hold a turned child of a stretched parent, so `g3d.draw` may have to take a matrix.
  - For people: walk and run cycles, breathing, recoil, squash and stretch, 2-bone IK that plants feet on the ground, a head that looks at things.
  - Then for the [animals](#procedural-csg-animals-stdfauna), a gait for each body plan: walk, trot and gallop with the spine, flapping and gliding, the wave of fish and snakes, the tripod of insects.
- [ ] `std:sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets.
- [ ] `std:procgen`, second part: Wave Function Collapse.
- [ ] Procedural rocks and buildings into `g3d.Builder` or `csg.Solid`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.

## Sky and weather: what is left

- [ ] Save and restore a `weather.Weather` (clock, mood, wetness, snow, and where its dice are), for games with save files; `examples/daft` begins at 9:30 again.
- [ ] Rain and snow that stay out from under roofs: `std:sky` only knows `flakes`, so a game has to say when the player is inside.
- [ ] `examples/csg/arena.loki` and the dungeon of Step 3 on `std:world`, if it suits them.
- [ ] Later: `std:stage2d`, if 2D games want the same convenience: `camera2d`, `actions`, `mixer` and `scene`, apart from `std:world`.

## Real-world GIS, ecology & procedural fauna

Turn real-world open geospatial and biodiversity data into offline, zero-asset game worlds, complete with procedural flora, soundscapes, and rigged CSG wildlife.

After the kit above: the animals need `std:rig`, and spawning them needs `std:procgen`.

### Data pipeline & country-by-country providers (`std:geo` / `tools/loki-geo`)

- [ ] **Global backbone (works anywhere on Earth):**
  - Elevation: AWS Open Terrain Tiles (Terrarium PNGs) / Copernicus GLO-30 (~30 m global DEM).
  - Vectors: OpenStreetMap (Overpass API, or static PMTiles / Overture Maps) for roads, waterways, parks, trails, POIs, and building footprints/levels.
  - Land cover: ESA WorldCover (10 m global classification) mapped to a fixed game biome enum (`Water`, `Forest`, `Scrub`, `Grass`, `Desert`, `Snow`, `Urban`, `Wetland`, `Rock`) feeding `std:shiny.biome(...)`.
  - Biodiversity: GBIF and iNaturalist REST APIs queried by bounding box for ranked local flora & fauna species.
- [ ] **Country provider registry (ISO-3166) over 4 shared protocol adapters:**
  - Build 4 reusable adapters: XYZ/Slippy raster tiles, OGC API Features / WFS (GeoJSON), ArcGIS REST FeatureServer, and Darwin Core / ALA JSON.
  - Add declarative per-country configs (e.g. `AU` ELVIS + Atlas of Living Australia, `US` USGS 3DEP, `GB` DEFRA LiDAR + OS OpenData + NBN Atlas, `NZ` LINZ, `EU` INSPIRE, `JP` GSI) with per-layer priority and automatic fallback to `GLOBAL`.
  - Each provider declares its `loki:bastion` host allowlist and required attribution string (`© OpenStreetMap contributors`, `CC BY 4.0`, etc.).
  - Request `EPSG:4326` server-side (`srsName` / `outSR`) and project to local tangent-plane meters `(x, z)` in Loki so no external projection library (`PROJ`) is needed.
- [ ] **Offline Region Packs (`.zip` / `loki:data` cache):**
  - Fetch and normalize a bounding box once into a self-contained pack (`heightmap` `f32[]`, `landcover` `u8[]`, local-meter `vectors` for `g3d.Builder` / `loki:csg` extrusion, ranked `ecology` table, and `meta.json` with credits). Games load the cached pack offline at 60 FPS and never hit live APIs per frame.
- [ ] **Taxonomy → procedural flora & bio-soundscapes:**
  - Map botanical families/genera from `ecology` to `std:foliage` presets and regional palettes (`Pinaceae` → `pine`, `Fagaceae` → `oak`, `Arecaceae` → `palm`, `Polypodiopsida` → `fern`, `Myrtaceae` → eucalyptus-tuned tall trees).
  - Map local birds, frogs, and insects to `loki:audio` ambient bio-soundscapes.

### Procedural CSG animals (`std:fauna`)

- [ ] **CSG body-plan generator (`std:fauna` over `loki:csg`):**
  - Approximate real animals from taxonomic traits (size, proportions, limb count, neck/tail/ear/horn/beak/wing/fin flags, coat/plumage palette and markings via `std:shiny` or vertex gradients) using a small set of parametric biological body plans: **quadruped** (mammal), **biped / avian** (bird), **aquatic** (fish/marine), **sprawling** (reptile/amphibian), and **arthropod** (insect/spider).
  - Build smooth organic body segments (`torso`, `neck`, `head`, `limbs`, `wings`, `tail`) with `csg.hull` (bridging joint spheres/capsules), `csg.frustum`, `csg.linear_extrude`, and `csg.sphere`, split into rigid per-bone `MeshData` parts so each limb animates independently (with LOD simplification for distant herds/flocks).
- [ ] **Ecological spawning & wildlife behaviours:**
  - Seed spawn tables from the Region Pack's `ecology` abundance and `landcover` habitat, with lightweight behaviours (graze, flock/boids, swim, perch, flee).

## Language and VM

- [ ] Tagged unions, enums with data: `Idle`, `Move(float x, float y)`, `Attack(int target)`.
- [ ] `switch` and `if` as expressions.
- [ ] Named arguments.
- [ ] Labeled `break` and `continue`, and `do { ... } while`.
- [ ] Enums and runes keep their type inside an `Any`; now they print and compare as numbers.
- [ ] `==` on two `Any` values compares the values; now equal strings can differ and `0 == false` is true.
- [ ] Save compiled bytecode, to start faster or ship without source where there is no `loki-c -native` (ARM). `loki/native_image.odin` already writes and reads a whole `Program`.
- [ ] Faster allocation in the VM and `loki-c -native`: every object is a call to the system's heap, which is most of the time in programs that make many. Size classes per thread would help both.
- [ ] Run `loki-c -native` on Linux: its code is meant to work there, but has only run on Windows.
- [ ] Doc comments (`///`), for hover text and generated API pages.

## Coroutines, generators, and async

Single-threaded pause/resume functions (unlike `spawn`, which starts an OS thread), unified under one **stackless state-machine lowering** pass in the compiler so they work identically across the VM, JIT, `loki-c`, and `loki-tp` (Odin transpiler), with deterministic `defer` unwinding on completion, `try` error exit, or early `close()` / `cancel()`.

- [ ] **Phase 1 — Generators (`Iter<T>` + `yield`):**
  - Compiler lowers functions returning `Iter<T>` (or `Iter<T>!`) into a state-machine class holding live locals + state index, exposing `next() -> bool`, `value: T`, and `close()`.
  - Direct integration with `for (T x : gen())`, comprehensions, and `from gen() |> ...` query pipelines.
  - Breaking out of `for` or calling `g.close()` runs active `defer` blocks in LIFO order.
- [ ] **Phase 2 — Frame / game coroutines (`coro`, `wait`, `until`, `CoroGroup`):**
  - Cooperative scripts for cutscenes, dialogue, tweens, and AI driven explicitly from `frame(float dt)` / `tick()` via `scripts.step(dt)` (no hidden global runtime).
  - Supports `yield;` (next frame), `yield wait(seconds);`, `yield until(pred);`, and nested `yield sub_coro();`.
  - Cancellation (`handle.cancel()`, `scripts.clear()`) unwinds suspended frames and runs active `defer` blocks.
- [ ] **Phase 3 — `async` / `await` (`Task<T>` + `loki:async`):**
  - `async T` / `async T!` returns `Task<T>` / `Task<T!>`; `await` suspends and yields `T` / `T!`, composing cleanly with `try await` and `await f() catch fallback`.
  - Structured combinators: `task.all`, `task.race`, `task.timeout`.
  - Non-blocking integration with `loki:net`, `loki:http`, `loki:mqtt`, `loki:nats`, `loki:redis`, `loki:time`, plus `await q.recv_async()` to bridge `spawn()` worker `MessageQueue`s into `frame(dt)` without polling.
  - Standalone `async void! main()` runs an automatic event loop in `loki`; embedded/SDL scripts drive it via `loop.poll(dt)`.
- [ ] To decide: stackless state-machine lowering (recommended — works in `loki-tp`, tiny per-coro footprint, clean hot reload) vs. stackful VM fibers (avoids function coloring for nested helper calls, but harder in `loki-tp` and hot reload).

## Bastion (protected sandbox)

What there is: [doc/API/bastion.md](doc/API/bastion.md). Still open:

- [ ] Limits that a host can set, for its own scripts as well as for protected ones:
  - Instructions per call or frame, or an interrupt hook, to cap work and stop endless loops.
  - Memory, size of files and responses, open handles and workers, time for a call and for sockets.

## Libraries

- [ ] UDP game networking (`vendor:ENet`).
- [ ] Physics (`vendor:box2d`, `vendor:box3d`), as a module to opt in to.
- [ ] Atlas packing for sprites and glyphs (`vendor:stb/rect_pack`).
- [ ] glTF skeletal animation.
- [ ] XML in `loki:encode`.
- [ ] Signed or encrypted saves and asset packs (`core:crypto`, chacha20poly1305 and ed25519).
- [ ] Only if needed: curl (HTTP/2), ggpo (rollback netcode), AMQP or Kafka.

## Data and queries

- [ ] Window functions: `derive { rank = row_number() over (partition by a order by b desc) }`.
- [ ] A query as a value, `Query<T>`, so that a filter can be a function and be built upon.
- [ ] Changes as last stages on a database table: `insert`, `update { ... }`, `delete`.
- [ ] Column storage chosen per field with a `@tag` (`f32`, `i32`, `u16`, `u8`).
- [ ] Mutable tables in columns for live entities (ECS archetypes), next to the present append-only ones.
- [ ] Arrow C Data Interface, for exchange with DuckDB, Polars and Python without copying. The structs are there, export and import aren't.
- [ ] A small Datalog module for graphs and rules (`reachable(a, b)`), apart from the `|>` syntax.
- [ ] To decide: `nulls first` or `nulls last` in `order`.

## Games

- [ ] Lode Runner: stop guards climbing out of a hole into a player standing on their head.

## Tools

- [ ] On Linux and macOS, load SDL3 only when a script uses it, as on Windows. Now it has to be installed for `loki` to start.
- [ ] Debugger with breakpoints, profiler, language server.
- [ ] **`.lasm`, an assembler for the VM's bytecode**, for testing opcodes, trying out other small frontends and inspecting compiler output. What was settled:
  - One mnemonic per `Op`, with labels and names in place of numbers, and packed operands written out (`cmp_s <=`, `glob_match "pat" item 2 ci`, `call_field Type.f 2 self`). No optimizer, no registers.
  - What `vm_disassemble` prints should assemble back into the same program.
  - Unstable and for trusted code only: the VM trusts the compiler, and wrong bytecode breaks memory safety. A second full language should target the AST instead.
  - Order: assembler into a `Program` with `vm_load_asm(vm, source, file)`; `-dis-asm`; then a verifier (operand bounds, jump targets, stack depth at every merge, coarse value kinds, every path returns).
  - To decide: whether it can import `.loki` modules, and whether local types are required.
  - The full draft of the syntax: `git show 4b591c6:"Loki language assembler.md"`.
