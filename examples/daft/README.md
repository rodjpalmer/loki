# Daft — 3D Voxel Sandbox in Pure Loki

A lightweight Minecraft-style 3D voxel game written entirely in Loki using `loki.exe` and its built-in SDL3 3D (`sdl:g3d`, `sdl:gpu`, `sdl:input`), `loki:math`, `loki:texture`, `loki:audio`, `loki:fs`, and `loki:compress` modules.

## Run

From the repository root:

```sh
loki examples/daft/daft.loki
loki examples/daft/daft.loki neon_city     # dressed in a texture set
```

## Features

- **Procedural 96 × 48 × 96 voxel world** (6 × 6 chunks) with rolling hills, snowy peaks, sandy beaches, translucent water, shallow caves, oak trees, a glowing spawn lantern, and a starter cabin.
- **A 128 × 128 texture atlas painted at startup** from recipes of `loki:texture` and `std:shiny` (16 tiles: grass, dirt, stone, cobblestone, sand, oak log, leaves, planks, brick, water, bedrock, glowstone, snow) — no image files.
- **33 more looks**: every sub-category of `std:shiny` (demoscene, forest, volcanic, masonry, neon_city, damage and so on) can dress the blocks, with each of its textures on some block. What glows in a texture shines at night, and glowstone gives light of its colour. The world stays as it is.
- **Water, lava, neon and screens move**: a loop of 24 atlases, painted in another thread by `loki:texture` after the first one is on the blocks.
- **Face-culled chunk meshing with smooth corner Ambient Occlusion (AO)** and instant single-chunk remeshing when breaking or placing blocks.
- **First-person AABB physics** (walk, sprint, jump, swim with underwater fog/tint, and toggleable Fly mode), exact 3D DDA block raycasting, and a 3D target wireframe.
- **Day / Sunset / Night sky & lighting** with dynamic `g3d.point_light`s from nearby Glowstone blocks.
- **Procedural sound effects** via `loki:audio`: every material, wind on the hills, water nearby, crickets at night, echoes in caves, and muffled ears under water
- **Optional quiet piano music**: pieces for day, sunset and night with long pauses between them (`M`)
- **LZ4 world save/load** (`F5` / `F9`).

## Controls

| Input | Action |
|---|---|
| Click window | Capture mouse / resume |
| Mouse | Look around |
| `W` `A` `S` `D` | Move |
| `Space` | Jump (or ascend in Fly mode; double-tap `Space` to toggle Fly) |
| `Shift` | Sprint (or descend in Fly mode) |
| `F` | Toggle Fly / Walk mode |
| Left click (hold) | Break block |
| Right click (hold) | Place selected block |
| Middle click / `Q` | Pick block under crosshair |
| `1`–`9` / Mouse wheel | Select hotbar block |
| `[` / `]` | Last / next textures: the 33 sub-categories of `std:shiny`, then the game's own |
| `PageUp` / `PageDown` | Last / next main category of textures |
| `T` | Cycle Day / Sunset / Night |
| `M` | Toggle ambient music |
| `G` | Toggle wireframe |
| `H` | Toggle top controls hint |
| `F5` / `F9` | Save / load world (`examples/daft/daft_world.lz4`) |
| `R` | Respawn at center |
| `Tab` / `Esc` | Release mouse (`Esc` while paused quits) |
