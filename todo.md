# Loki: todo

Open work only. Finished items are removed; how things work is in [handover.md](handover.md), and [workflow.md](workflow.md) says what a new feature comes with.

## Priority: Zero-asset procedural game kit

Building blocks for small scripted 2D and 3D games without external assets: maps, pictures, sounds and music are all made by code. Each step ends with a playable game of a few hundred lines in `examples/`, and a module only gets what that game needs.

For all steps:

- **One seed** gives the same map, sprites and music again, on every run and system. Derive independent sub-seeds per subsystem (`map`, `sprites`, `sfx`, `music`) so tuning one generator never scrambles the others.
- **Modules are `std:`, in Loki.** Pure-Loki image generators (`std:sprites`, generated font) stay SDL-free by returning `texture.Image`, which `textures.of(img)` already uploads. The JIT skips functions that touch arrays, structs or objects, so measure hot loops (cells, particles, broadphase) and move what is too slow into Odin.
- **Use what is there:** `loki:math` (31 `Ease` curves, `damp`, `Rng`, noise), `std:shiny`, `std:foliage`, `std:camera3d`, `std:player3d`, `std:score`, `std:queue`, `loki:csg`, and what `noise_fly`, `speed` and `examples/pathfinding` already do.

### Step 1a: a playable 2D arcade game (core loop)

- [ ] `std:actions`: named actions (`"jump"`, `"fire"`, `"move_x"`) bound to keys, mouse and `sdl:gamepad` with dead zones; coyote time and jump buffering for 2D games (a `player3d.Walker` has its own).
- [ ] `std:physics2d`: circles, boxes and tile maps: sweep and slide, a spatial hash to find pairs, 2D raycast.
- [ ] `std:camera2d`: smooth follow, look-ahead, zoom, bounds, screen to world and back, parallax layers, shake.
- [ ] `std:mixer`: buses and the engine's reserved tracks, first, as `std:sfx` plays on them. Specified [below](#stdmixer--buses-and-reserved-tracks-pure-loki-over-lokiaudio).
- [ ] `std:sfx`: arcade sounds in one call (`jump`, `laser`, `coin`, `hit`, `explosion`, `powerup`, `blip`, `footstep`) on `loki:audio`, each varied slightly by seed, with per-sound cooldown / voice capping so rapid hits don't clip.
- [ ] `std:sprites`, first part: sprites from string grids (as in PICO-8) and symmetric ships, monsters and items by seed, with outlines, shading and palette swaps; returns `texture.Image` (no SDL dependency).
- [ ] `std:particles2d`: bursts, trails and rings, with colour and size over their life, gravity and drag.

### Step 1b: 2D polish, framing and readable text (on the same arcade game)

- [ ] `std:tween`: springs, hitstop, flash on hit, damage and score popups. The easing curves are those of `loki:math`.
- [ ] Generated font (`std:font`): a font of strokes (ASCII + Latin-1), drawn crisply at the size asked for, with outline and drop-shadow, as a `texture.Image` atlas, next to the built-in 8x8 ASCII-only `draw_text` and without shipping `.ttf` files. Not SDF: that needs a shader of its own, and 2D drawing has none.
- [ ] `std:scene`: title, game, pause and game over, with fades, and a simple menu for keys, mouse and gamepad. Small; high scores and save slots go into a helper of their own over `loki:json`.

### Step 2: a roguelike

- [ ] `std:procgen`, first part: rooms and corridors (BSP), caves (cellular automata), mines (drunken walk), and scattering props and enemies with minimum spacing (Poisson disk).
- [ ] `std:nav`: A* on grids (from `examples/pathfinding`), flow fields for many enemies, field of view and line of sight.

### Step 3: a first-person dungeon on the same maps

Uses existing `std:player3d`, `std:camera3d` and `std:foliage`.

- [ ] Grid to 3D: floors, walls, ceilings, doors, pillars and lights from a tile grid, as `g3d.Mesh` with colliders and UVs. `g3d` has 8 point lights at a time, so pick the nearest.
- [ ] Billboards in `sdl:g3d`: camera-facing quads showing one frame of a sprite sheet, with both **cylindrical (Y-locked)** mode for upright enemies/pickups/plants and **spherical** mode for explosions/flares. Cut-outs write depth and cast shadows in the solid pass; `Material.cut` keeps their edges right with mipmaps.
- [ ] Sort transparent `sdl:g3d` draws back to front: needed for see-through billboards (smoke, soft explosions, ghosts, halos) and glass. Only a material's own alpha below 255 blends now; one with a soft texture has to be able to ask for it.
- [ ] `std:weather` + `std:sky`: day and night, seasons, weather, storms and lightning. Specified in [Sky, weather, storms & audio mixer](#sky-weather-storms--audio-mixer-stdsky--stdmixer) below.

### Later, when a game needs them

- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. Start with one mood and listen, before `ambient`, `explore`, `combat` and `boss`.
- [ ] `std:rig`: characters of several parts that move with their parents; walk and run cycles, breathing, recoil, squash and stretch, 2-bone IK. A `Transform` can't hold a turned child of a stretched parent, so `g3d.draw` may have to take a matrix.
- [ ] `std:sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets.
- [ ] `std:procgen`, second part: Wave Function Collapse.
- [ ] Procedural rocks and buildings into `g3d.Builder` or `csg.Solid`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.

## Sky, weather, storms & audio mixer (`std:sky` + `std:mixer`)

Standardised audio routing so `std:` modules never collide on track numbers, paired with a full day/night, seasonal, weather, and storm/lightning atmosphere engine built on `loki:texture`, `sdl:g3d`, `sdl:effects`, `std:foliage`, and `loki:audio`.

Build it in this order, each part usable and tested by itself:

1. `std:mixer`. `std:sfx` of Step 1a needs it too, so it comes first of all.
2. `std:weather`: the clock, sun and moon. `std:sky`: the panorama and the light.
3. Weather that changes, with fog, rain, snow, and wetness and snow cover that stay a while.
4. Storms: lightning, thunder and gusts, and `sky.Audio`.
5. Seasons, temperature and the other climates.
6. `std:world`, once two examples share enough to take out.

### `std:mixer` — Buses and reserved tracks (pure Loki over `loki:audio`)

The first tracks belong to the engine, at fixed numbers, and a game numbers its own after them. Nothing has to be allocated in the right order, and `loki:audio` mixes a bus that has a lower number than what plays into it already.

| Tracks | Constants | Use |
|---|---|---|
| 0-4 | `MUSIC`, `AMBIENCE`, `SFX`, `LOUD`, `UI` | the buses |
| 5-7 | `WIND`, `RAIN`, `THUNDER` | `std:sky` |
| 8-15 | `POOL` and up | `std:sfx`: quick sounds that overlap |
| 16 and up | `FIRST` | the game's own: `const int TR_SHIP = mixer.FIRST;` |

Games count from `mixer.FIRST`, so more can be reserved later without breaking them. It is opt-in: a program that doesn't import `std:mixer` counts from 0 as ever.

- [ ] **`mixer.init()`** makes the buses and routes 5-15 into them. `MUSIC` is the soundtrack; `AMBIENCE` wind, rain, surf, insects; `SFX` footsteps, weapons, impacts; `LOUD` thunder and explosions, which can duck `MUSIC` and `AMBIENCE` (`audio.fx_comp` with `sidechain_track = LOUD`); `UI` menu sounds, never ducked, paused or muffled.
- [ ] A game's own tracks are routed with `audio.route(TR_SHIP, mixer.SFX)`; those made while it runs come from `audio.add_track()`. No names to look up and no allocator.
- [ ] **Music that starts at track 0:** `audio.play_midi` has `base_track = 0` unless told otherwise, and `audio.play_song` always takes tracks 0 and up.
  - `int play(audio.MidiClip clip, ...)`: starts at a free track from `FIRST` on, and routes all the clip's tracks to `MUSIC`.
  - `base_track = 0` as a new last parameter of `audio.play_song`, in `loki/audio/synth.odin`.
- [ ] **For the whole mix:**
  - `void set_indoors(float amount)` (0..1): sweeps a low-pass on `AMBIENCE` (18000 to 650 Hz), and optionally `LOUD`, and turns it down a little, for caves, buildings and under water.
  - `void set_paused(bool paused)`: muffles `MUSIC` and `AMBIENCE`; `UI` stays clear.
  - `void set_listener(vec3.Vec3 pos, vec3.Vec3 forward)`: works out the yaw and pitch that `audio.set_listener` takes. There is no roll, so no `up`.
  - Volume, fade and mute of a bus are `audio.channel_volume`, `fade_track` and `mute_track`: no wrappers.
- [ ] Move `noise_fly`, `speed` and `daft` to it: `mixer.FIRST` added to their track constants, and their own main buses replaced.

### `std:weather` + `std:sky` — Day/night, seasons, weather, storms & equirectangular panoramas

Two modules, as a module that imports `sdl:g3d` needs SDL3 wherever it is used:

- **`std:weather`**: clock, sun and moon, seasons, weather, surface memory, strikes, the `Atmosphere`, and the recipe of the sky. No SDL: testable without a window, the same for the same seed, and can be saved.
- **`std:sky`**: the `Sky` that paints, lights and draws all that with `sdl:g3d` and `sdl:effects`, and the optional `sky.Audio` over `std:mixer`.

- [ ] **Timing & astronomical `Clock`:**
  - `struct Clock`: `float hour` (`0..24`), `float day` (`0..year_days`, continuous), `float year_days` (default `120.0`, 30 days/season; `365.0` for real-scale), `float latitude` (degrees, default `45.0`), `float seconds_per_hour` (**default `60.0`** → 1 real min = 1 game hour = 24 real min/day = 60× speed), `bool paused`, `int total_days`.
  - Helpers on `Clock`: `set_hour_seconds(float sec)`, `set_day_minutes(float mins)`, `set_time_scale(float mult)`, `pause()`, `resume()`, `advance_hours(float h)`, `advance_days(float d)`, `bool advance(float dt)` (wraps `hour` → `day` → `year_days`, returns `true` on midnight rollover for daily game hooks).
  - `enum Season { Spring, Summer, Autumn, Winter }` with continuous `season_t` (`0..4`) for smooth transitions.
  - True solar declination $\delta = 23.44^\circ \sin(2\pi \cdot \text{day} / \text{year\_days})$ so summer days arc higher/longer and winter days arc lower/shorter (and arctic latitudes support midnight sun / polar night).
  - 29.5-day synodic `moon_phase` (`0..1`) driving moon azimuth/elevation, night ambient/moonlight strength, and painted moon phase.
- [ ] **Weather state machine, `Climate` presets & physical persistence:**
  - `enum WeatherKind { Clear, PartlyCloudy, Overcast, Foggy, Rain, Storm, Snow, Sandstorm, Ash }`.
  - `struct Climate` presets: `temperate()`, `nordic()`, `desert()`, `tropical()`, `volcanic()`, `cyberpunk()`, `synthwave()` (lifted from `examples/speed/scene.loki`), and `alien()`.
  - Seeded Markov transition model (`math.Rng` with derived sub-seeds) blending smoothly between weather states over `transition_sec` (default `25..60 s`), with manual override `set_weather(WeatherKind k, bool instant = false)`.
  - Temperature model from season + diurnal curve + cloud cover; when `temperature <= 0 °C`, `Rain`/`Storm` automatically convert into `Snow`/blizzard.
  - **Persistent physical surface memory:**
    - `wetness` (`0..1`) and `puddles` (`0..1`): rise during `Rain`/`Storm`, evaporate gradually when clear and warm → drives `g3d.wet(wetness, puddles)`.
    - `snow_cover` (`0..1`): accumulates during `Snow`, melts gradually when `temperature > 0 °C` → drives `g3d.coat(...)`.
- [ ] **Resolved per-frame `Atmosphere` snapshot (plain value `struct`):**
  - Palette: `zenith`, `horizon`, `ground`, `cloud`, `sun_color`, `moon_color`, `fog_color`, `ambient_color`.
  - Lighting: `sun_dir`, `sun_elevation`, `sun_intensity`, `moon_dir`, `moon_intensity`, `shadow_dir` (smooth sun→moon handoff, pitch-clamped above horizon so shadow maps never stretch).
  - Air & surface: `fog_start`, `fog_end`, `cloud_cover`, `stars`, `daylight` (`0..1`, for turning streetlamps/windows on at dusk), `wind_dir`, `wind_strength`, `wetness`, `puddles`, `snow_cover`, `temperature`, `rain_amount`, `snow_amount`, `dust_amount`.
- [ ] **Proper storms & 3D lightning:**
  - `struct LightningStrike`: `vec3.Vec3 pos`, `float distance` (`60..350 m`), `float intensity` (`0.5..1.0`), `float age`, `float duration` (`0.14..0.22 s`), `int bolt_variant`, `float thunder_delay` (`distance / 343.0` s), `bool thunder_fired`, `bool cloud_to_ground`.
  - `float flashes` (`0..1`, default 1) softens the flashes or, at 0, leaves them out, for players who are sensitive to them. Bolts and thunder stay. At most three flashes a second at any setting.
  - Multi-pulse **sheet-lightning flash** (`0.06 s` spike → brief dip → `0.12 s` restrike) temporarily boosting `ambient`, `sky`, and directional flash lighting off wet ground/puddles.
  - **3D lightning bolts:** cache 3–4 `std:foliage.lightning(seed)` meshes inside `Sky`, place at `strike.pos` on cloud-to-ground strikes, draw with `unlit = true, glow = 2.5` (triggers `sdl:effects` bloom).
  - **Driving rain & gusting wind:** `effects.rain(count)` scaled by `rain_amount`, slanted by `wind_dir * wind_strength * 14.0` with `stretch = 0.08`; periodic wind gusts drive `g3d.wind(...)` so `std:groundcover` grass/reeds whip realistically; optional nearby `g3d.splash(...)` raindrop ripples on water.
- [ ] **Equirectangular panorama generator (`weather.recipe`) & flicker-free `Sky` driver:**
  - Pure `texture.Recipe recipe(Atmosphere at, Climate c, float cloud_time)` building zenith→horizon (`fog_color`)→nadir gradient, sun/moon aureole & disc, `stars * (1 - cloud_cover)` + optional nebula, and wind-drifting `Noise`/`Billow` clouds.
  - **Never paint on the main thread.** A simple sky (three layers) takes about 4 ms at 512x256 and 15 ms at 1024x512, before it is uploaded, and with time that always moves it would be painted several times a second. Paint in a spawned thread, as the `Easel` of `examples/daft` does, and only upload in the frame. To decide: a sky shader in `sdl:g3d` instead, which costs nothing on the CPU and lets clouds move every frame, but reflections still need a picture.
  - Two textures (`sky_picture` / `sky_next`, as in `examples/noise_fly/look.loki`): paint when the colours, sun, clouds or stars have changed enough to see, and swap on the frame after the upload, when the mipmaps are ready. `512x256` by default, `1024x512` for a crisp one.
  - One-call `g3d` + `sdl:effects` hooks:
    - `Atmosphere! update(float dt)` — advances clock, weather, surface memory and strikes, and asks for a new panorama when it is needed.
    - `void apply(bool fancy = true, bool surfaces = true)` — calls `g3d.environment`, `g3d.sun`, `g3d.ambient`, `g3d.fog`, and (when `surfaces`) `g3d.wet` + snow `g3d.coat` + `g3d.wind`.
    - `void draw_bolts()` — draws active 3D lightning bolts inside the `g3d` pass.
    - `void draw_weather(float time)` — emits wind-tilted GPU `effects.rain` / `snow` / `dust` / `embers`.
    - `void free()` — frees cached panorama & bolt meshes.
- [ ] **Optional `sky.Audio` bridge over `std:mixer`:**
  - `sky.Audio attach_audio()` sets up the three tracks that `std:mixer` keeps for it: `mixer.WIND` (`audio.air_wind()`), `mixer.RAIN` (`audio.air_rain()`), and `mixer.THUNDER` (spatialised `fx_spatial` + `fx_reverb` + `fx_filter`).
  - `void update_audio(sky.Audio a, Atmosphere at, float dt)` smoothly drives `audio.throttle` on wind & rain from `wind_strength` and `rain_amount`, counts down `LightningStrike.thunder_delay`, and fires **distance-scaled thunder** (close = sharp crack + heavy sub-boom + long reverb; far = low-passed rolling rumble, panned to the bolt's 3D position).
- [ ] **Verification & showcase:**
  - Headless tests (`bench/tests/mixer.loki`, `bench/tests/weather.loki`) verifying clock rollover (24 min/day default + custom scales), seasonal sun elevation delta, temperature→snow crossover, wetness/snow accumulation & decay, speed-of-sound thunder delay, the fixed tracks and buses, and panorama recipe generation across VM, `loki-c`, and `loki-tp`.
  - Interactive 3D demo (`examples/sky/sky.loki`) combining `std:sky`, `std:mixer`, `std:foliage`, `std:groundcover`, and `std:water` with live time-lapse scrubbing, season/climate/weather hotkeys, indoor-muffle toggle, and manual lightning strike trigger.

### `std:world` — Optional thin 3D scaffolding harness (pure Loki, built after `std:sky` + `std:mixer`)

Thin wiring glue (~150–200 lines) that removes the repeated 60–80 lines of 3D frame plumbing across FPS, dungeon, and open-world games — **not** a monolithic engine. Extract from the shared boilerplate of `examples/sky`, `csg/arena`, and the Step 3 dungeon.

- [ ] **Strict independence rule:** `std:weather`, `std:sky`, `std:mixer`, `std:camera3d`, `std:player3d`, `std:groundcover`, `std:water`, `std:foliage`, and `std:actions` never import `std:world`. Every field on `world.World` (`sky`, `rig`, `player`, `actions`, `view`, `shadow`, `post`, `fancy`) stays public so any game can tweak or bypass individual pieces. No forced ECS, scene graph, or locked main loop.
- [ ] **Setup & configuration:**
  - `World! open(string title, int w, int h, weather.Climate climate, int seed = 1)`: opens the 3D window, creates MSAA `view` + `shadow_map` (`g3d.shadow_target`), initializes `std:mixer` + `std:sky` + `sky.Audio`, and creates a `camera3d.Rig`.
  - `void use_player(player3d.WalkSpec spec, player3d.Collider col, vec3.Vec3 start)` (or `Pilot`/`Racer` / free-camera mode when omitted), plus optional `ground` height callback for `camera3d.Rig` clearance and `std:groundcover`.
- [ ] **Two-call frame loop:**
  - `void! update(float dt)`: advances `sky` + `sky.Audio`, steps `player` + `camera3d.Rig`, syncs `mixer.set_listener(...)` to the active camera, and updates `g3d.wind(...)` (and optional `groundcover.Cover`).
  - `void render(world.Scene scene)`, with one function for each kind of thing, as they have to be drawn in this order: `solid` (land, buildings, whoever casts shadows), `cutouts` (grass, no shadows; optional) and `see_through` (water, glass; optional).
    - Shadow pass: `solid`, with `sky.shadow_dir`.
    - Mirror pass, only when `mirror_height` is set: `g3d.begin_mirror`, `sky.apply`, `solid`. Needed for water that reflects the scene; without it water reflects the sky.
    - The picture: `g3d.begin`, `sky.apply`, `solid`, `cutouts`, `see_through`, `sky.draw_bolts`, `sky.draw_weather`, `g3d.end`.
    - Then `effects.Post` if there is one, and the picture to the window. The game draws its HUD and calls `present()`.
  - `void free()`: cleanly releases `view`, `shadow`, the mirror, `sky`, and audio resources.
- [ ] Keep 2D separate: if 2D games later want the same convenience, build a separate tiny `std:stage2d` (`camera2d` + `actions` + `mixer` + `scene`) rather than mixing 2D and 3D into `std:world`.

## Real-world GIS, ecology & procedural fauna

Turn real-world open geospatial and biodiversity data into offline, zero-asset game worlds, complete with procedural flora, soundscapes, and rigged CSG wildlife.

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

### Procedural CSG animals & articulated rigging (`std:fauna` + `std:rig`)

- [ ] **CSG body-plan generator (`std:fauna` over `loki:csg`):**
  - Approximate real animals from taxonomic traits (size, proportions, limb count, neck/tail/ear/horn/beak/wing/fin flags, coat/plumage palette and markings via `std:shiny` or vertex gradients) using a small set of parametric biological body plans: **quadruped** (mammal), **biped / avian** (bird), **aquatic** (fish/marine), **sprawling** (reptile/amphibian), and **arthropod** (insect/spider).
  - Build smooth organic body segments (`torso`, `neck`, `head`, `limbs`, `wings`, `tail`) with `csg.hull` (bridging joint spheres/capsules), `csg.frustum`, `csg.linear_extrude`, and `csg.sphere`, split into rigid per-bone `MeshData` parts so each limb animates independently (with LOD simplification for distant herds/flocks).
- [ ] **Articulated rig & procedural animal locomotion (`std:rig`):**
  - Hierarchical parent-child bone tree outputting world transforms (or 4x4 matrices to `sdl:g3d` if non-uniform parent scale is used) so multi-part CSG animals pose cleanly without `.gltf` skinning.
  - Procedural gait & motion controllers per body plan: quadruped walk/trot/gallop with spine pitch, bird wing-flap/glide/hop, fish/snake sinusoidal spine wave, insect tripod gait, plus 2-bone limb IK to plant feet onto `heightmap` terrain, look-at head tracking, and idle breathing/tail sway.
- [ ] **Ecological spawning & wildlife behaviours:**
  - Seed spawn tables from the Region Pack's `ecology` abundance and `landcover` habitat, with lightweight behaviours (graze, flock/boids, swim, perch, flee).

## Language and VM

- [ ] Tagged unions, enums with data: `Idle`, `Move(float x, float y)`, `Attack(int target)`.
- [ ] `switch` and `if` as expressions.
- [ ] Named arguments.
- [ ] Labeled `break` and `continue`, and `do { ... } while`.
- [ ] Instruction budget or interrupt hook, so a host can cap work per frame and stop endless loops.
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

- [ ] **Resource limits (optional enforcement hooks):**
  - Instruction/step budget per call/frame, memory/allocation ceiling, max file/response sizes, max open handles/workers, and wall-clock/socket timeouts.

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
