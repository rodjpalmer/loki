# Daft — 3D Voxel Sandbox in Pure Loki

A lightweight Minecraft-style 3D voxel game written entirely in Loki using `loki.exe` and its built-in SDL3 3D (`sdl:g3d`, `sdl:gpu`, `sdl:input`), `loki:math`, `loki:texture`, `loki:audio` and `loki:compress` modules, with `std:game/scene`, `std:game/actions`, `std:art/font` and `std:game/saves` for its menus, gamepad, letters and saved worlds.

## Run

From the repository root:

```sh
loki apps/daft/daft.loki
loki apps/daft/daft.loki neon_city     # dressed in a texture set
```

## Features

- **Procedural 96 × 48 × 96 voxel world** (6 × 6 chunks) with rolling hills, snowy peaks, sandy beaches, translucent water, shallow caves, oak trees, a glowing spawn lantern, and a starter cabin.
- **A 128 × 128 texture atlas painted at startup** from recipes of `loki:texture` and `std:art/shiny` (16 tiles: grass, dirt, stone, cobblestone, sand, oak log, leaves, planks, brick, water, bedrock, glowstone, snow) — no image files.
- **33 more looks**: every sub-category of `std:art/shiny` (demoscene, forest, volcanic, masonry, neon_city, damage and so on) can dress the blocks, with each of its textures on some block. What glows in a texture shines at night, and glowstone gives light of its colour. The world stays as it is.
- **Water, lava, neon and screens move**: a loop of 24 atlases, painted in another thread by `loki:texture` after the first one is on the blocks.
- **Face-culled chunk meshing with smooth corner Ambient Occlusion (AO)** and instant single-chunk remeshing when breaking or placing blocks.
- **First-person AABB physics** (walk, sprint, jump, swim with underwater fog/tint, and toggleable Fly mode), exact 3D DDA block raycasting, and a 3D target wireframe.
- **Day / Sunset / Night sky & lighting** with dynamic `g3d.point_light`s from nearby Glowstone blocks.
- **Procedural sound effects** via `loki:audio`: every material, wind on the hills, water nearby, crickets at night, echoes in caves, and muffled ears under water
- **Optional quiet piano music**: pieces for day, sunset and night with long pauses between them (`M`)
- **Nine places for worlds**, chosen on the title. A world is saved when you leave it, with where you were, the hour and your blocks, in the folder that the system has for such files (`AppData\Roaming\Loki\Daft` on Windows).
- **Title, pause and settings** for music, sound and effects, with keys, mouse or gamepad.

## Controls

| Input | Action |
|---|---|
| Mouse | Look around |
| `W` `A` `S` `D` | Move |
| `Space` | Jump (or ascend in Fly mode; double-tap `Space` to toggle Fly) |
| `Ctrl` | Crouch; slide while sprinting; dive |
| `Shift` | Sprint (or descend in Fly mode) |
| `F` | Toggle Fly / Walk mode |
| Left click (hold) | Break block |
| Right click (hold) | Place selected block |
| Middle click / `Q` | Pick block under crosshair |
| `1`–`9` / Mouse wheel | Select hotbar block |
| `[` / `]` | Last / next textures: the 33 sub-categories of `std:art/shiny`, then the game's own |
| `PageUp` / `PageDown` | Last / next main category of textures |
| `T` | On to morning, noon, sunset or night |
| `N` | Another weather |
| `V` | Effects on / off |
| `M` | Toggle ambient music |
| `G` | Toggle wireframe |
| `H` | Hide / show the line at the top |
| `F5` / `F9` | Save the world / back to how it was saved |
| `R` | Respawn at center |
| `P` / `Tab` / `Esc` | Pause and settings |
| Gamepad | Sticks move and look, South jumps, triggers dig and place, shoulders change the block, West picks one, North flies, East crouches, Start pauses |
