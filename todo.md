# Loki: todo

Open work only. Finished items are removed; how things work is in [handover.md](handover.md), and [workflow.md](workflow.md) says what a new feature comes with.

## Priority: Zero-asset procedural game kit

Building blocks for small scripted 2D and 3D games without external assets: maps, pictures, sounds and music are all made by code. Each step ends with a playable game of a few hundred lines in `examples/`, and a module only gets what that game needs.

For all steps:

- **One seed** gives the same map, sprites and music again, on every run and system.
- **Modules are `std:`, in Loki.** The JIT skips functions that touch arrays or objects, so measure what works on many cells or particles, and move what is too slow into Odin.
- **Use what is there:** `loki:math` (31 `Ease` curves, `damp`, `Rng`, noise), `std:shiny`, `std:score`, `std:queue`, `loki:csg`, and what `noise_fly`, `speed` and `examples/pathfinding` already do.

### Step 1: a 2D arcade game

- [ ] `std:actions`: named actions (`"jump"`, `"fire"`, `"move_x"`) bound to keys, mouse and `sdl:gamepad` with dead zones; coyote time and jump buffering.
- [ ] `std:physics2d`: circles, boxes and tile maps: sweep and slide, a spatial hash to find pairs, 2D raycast.
- [ ] `std:camera2d`: smooth follow, look-ahead, zoom, bounds, screen to world and back, parallax layers, shake.
- [ ] `std:tween`: springs, hitstop, flash on hit, damage and score popups. The curves are those of `loki:math`.
- [ ] `std:sfx`: arcade sounds in one call (`jump`, `laser`, `coin`, `hit`, `explosion`, `powerup`, `blip`, `footstep`) on `loki:audio`, each a little different by seed.
- [ ] `std:sprites`, first part: sprites from string grids (as in PICO-8), and symmetric ships, monsters and items by seed, with outlines, shading and palette swaps.
- [ ] A generated font that looks good at any size: now there is only the built-in 8x8 one, ASCII only, and Loki ships no font files.
- [ ] `std:scene`: title, game, pause and game over, with fades, and a simple menu for keys, mouse and gamepad. Small; high scores and save slots go into a helper of their own over `loki:json`.

### Step 2: a roguelike

- [ ] `std:procgen`, first part: rooms and corridors (BSP), caves (cellular automata), mines (drunken walk), and scattering props and enemies with some distance between them (Poisson disk).
- [ ] `std:nav`: A* on grids (from `examples/pathfinding`), flow fields for many enemies, field of view and line of sight.
- [ ] `std:particles2d`: bursts, trails and rings, with colour and size over their life, gravity and drag.

### Step 3: a first-person dungeon on the same maps

- [ ] `std:camera3d`: camera presets that return a `g3d.Camera`: first person, third-person follow, racing chase (leans with the track, look-back), flying chase and cockpit (banking, kept above the ground), orbit, isometric and top-down (`ortho`), side-on, fixed or along a path, free fly. All share blending from one preset to another, shake, field of view that widens with speed, and staying out of walls. Start by moving the cameras of `speed` and `noise_fly` onto it, then `daft` and `csg/arena`.
- [ ] `std:player3d`: first-person movement in the style of Quake: ground and air acceleration, air control, bunny hopping, stairs, crouch (with a check for headroom before standing up), slide and double jump, all as settings; late and early jumps as in `std:actions`. It collides through `loki:csg` or a function of the game's own, as `daft` has a block world. Try it in `csg/arena` and `daft`. Flying and racing physics stay in their games.
- [ ] Grid to 3D: floors, walls, ceilings, doors, pillars and lights from a tile grid, as `g3d.Mesh` with colliders and UVs. `g3d` has 8 point lights at a time, so pick the nearest.
- [ ] Sort transparent `sdl:g3d` draws back to front. Billboards need it.
- [ ] Billboards in `sdl:g3d`: quads that face the camera, showing one frame of a sprite sheet, for enemies, pickups, plants and explosions.
- [ ] `std:sky`: panoramas for `g3d.environment()`: day to night with sun and clouds, stars and nebulae, alien moons. Starts from the skies of `noise_fly` and `speed`.

### Later, when a game needs them

- [ ] `std:composer`: loops of bass, chords, arpeggios and drums by seed, as `audio.MidiClip` layers. Start with one mood and listen, before `ambient`, `explore`, `combat` and `boss`.
- [ ] `std:rig`: characters of several parts that move with their parents; walk and run cycles, breathing, recoil, squash and stretch, 2-bone IK. A `Transform` can't hold a turned child of a stretched parent, so `g3d.draw` may have to take a matrix.
- [ ] `std:sprites`, second part: animation by code (idle, walk, flap, explosion) and tilesets.
- [ ] `std:procgen`, second part: Wave Function Collapse.
- [ ] Trees (recursive, L-systems), rocks and buildings into `g3d.Builder` or `csg.Solid`. Starts from the plants and prefabs of `noise_fly`.
- [ ] Decals for scorch marks and bullet holes. Projecting them needs work in `sdl:g3d`.
- [ ] Bouncing debris (grenades, casings, gibs) against `csg.Map`.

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
