# Loki: todo

Open work only. Finished items are removed; how things work is in [handover.md](handover.md), and [workflow.md](workflow.md) says what a new feature comes with.

## Priorities, in order

1. **Bastion (protected sandbox).** Expand the root jail into a capability-based sandbox where every system call routes through a pluggable `Bastion` interface that enforces safe rules (fail-closed, inherited by `spawn` and nested VMs). See [Bastion](#bastion-protected-sandbox) below.
2. **`io.stream(from, to, bufsiz)`** between two `BinaryIO`s, with helpers to pick an efficient `bufsiz`.
3. **Query language.** Engines beyond SQLite (Postgres and others), pluggable; in-memory statistics across queries, like numpy and ClickHouse.
4. **Flesh out the `std` library.**

`loki-c -native` is left out of new features for now: it will be redone the way `loki-tp` was.

## Language and VM

- [ ] Tagged unions, enums with data: `Idle`, `Move(float x, float y)`, `Attack(int target)`.
- [ ] `switch` and `if` as expressions.
- [ ] Named arguments.
- [ ] Labeled `break` and `continue`, and `do { ... } while`.
- [ ] Instruction budget or interrupt hook, so a host can cap work per frame and stop endless loops.
- [ ] Enums and runes keep their type inside an `Any`; now they print and compare as numbers.
- [ ] `==` on two `Any` values compares the values; now equal strings can differ and `0 == false` is true.
- [ ] Save compiled bytecode, to ship without source or start faster.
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
  - Standalone `async void! main()` runs an automatic event loop in `loki-cli`; embedded/SDL scripts drive it via `loop.poll(dt)`.
- [ ] To decide: stackless state-machine lowering (recommended — works in `loki-tp`, tiny per-coro footprint, clean hot reload) vs. stackful VM fibers (avoids function coloring for nested helper calls, but harder in `loki-tp` and hot reload).

## Bastion (protected sandbox)

All host/OS-touching operations route through a single pluggable `Bastion` interface attached to the `VM` (`vm.bastion`), returning `ErrorKind.Denied` when a rule rejects an action. Policies are **fail-closed**, **monotonically narrowed** (a child `spawn` worker or nested VM inherits the parent's policy and can only tighten it, never loosen it), and audit-loggable.

- [ ] **Pluggable `Bastion` interface (Odin core):**
  - Single gatekeeper vtable covering: `fs_open` / `fs_stat` / `fs_mutate`, `import_resolve`, `net_connect` / `net_listen`, `proc_exec`, `env_read` / `env_write`, `sys_chdir`, `jit_asm`, `clipboard` / `desktop`, and `spawn_worker`.
  - Built-in policy implementations: `AllowAll` (default unjailed dev mode), `DenyAll` (pure compute), `RulePolicy` (declarative capability rules / JSON profile), and custom host callbacks for embedding apps (virtualization, prompting, audit trails).
  - Runner CLI flags (`-bastion:strict`, `-bastion:root=DIR`, `-bastion:policy=FILE`, `-bastion:allow-net=...`, `-bastion:allow-env=...`).
- [ ] **Complete syscall coverage (no bypasses):**
  - **Filesystem & paths:** root-jailed canonical path resolution (blocking `..` and symlink escapes, RO vs. RW path grants) applied uniformly across `loki:fs`, `import`, `loki:data` (SQLite + columnar files), `sdl:files` / `sdl3` asset loaders (`load_texture`, `load_font`, `load_sound`), and `loki:asm` binary writers.
  - **Process & environment:** gate `sys.exec`, `sys.chdir`, `sys.env` / `sys.set_env` (allowlist or virtualized env so host secrets aren't exposed), `sys.exit`, and `sdl:desktop` (clipboard, open URL).
  - **Network:** host/port/CIDR allowlists and bind restrictions across `loki:net`, `loki:http`, `loki:mqtt`, `loki:nats`, `loki:redis` (blocking loopback/LAN/cloud-metadata ranges by default).
  - **Native execution & concurrency:** deny `loki:asm` JIT (`run`/`compile`/`load`) by default under Bastion; propagate Bastion policy automatically into `spawn()` workers and nested VMs.
- [ ] **Resource limits (optional enforcement hooks):**
  - Instruction/step budget per call/frame, memory/allocation ceiling, max file/response sizes, max open handles/workers, and wall-clock/socket timeouts.

## Libraries

- [ ] Path helpers: join, normalise, extension (`core:path/slashpath`, `core:path/filepath`).
- [ ] `std`: a generic `Set<T>`, and a typed `Signal` over delegates and closures.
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

- [ ] Sort transparent `sdl:g3d` draws back to front.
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
