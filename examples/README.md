# examples - small programs that show one pattern each

Run any folder from the repository root with `loki examples/<category>/<name>`:

```text
loki examples/3d/scenes
loki examples/audio/gm
loki examples/ui/widgets
```

## Categories

| Folder | What's in it |
|---|---|
| `lang/` | `hello`, `types`, `generators`, `turtle`, `minigo`, `asm` — core language, reflection/types, `yield` iterators, mini languages with `loki:tokens` (`minigo` compiles to `.lasm`), inline x86-64 JIT |
| `2d/` | `sdl`, `vector`, `svg`, `sprites`, `fonts`, `particles`, `shiny`, `texture_genes` — 2D SDL3 + Odin host starter, procedural pixel art, fonts, particles, textures |
| `games/` | `procgen`, `nav`, `pathfinding` — seeded maps, flow fields/sightlines, A* pathfinding |
| `3d/` | `scenes`, `csg`, `foliage`, `flora`, `buildings`, `biome`, `rig`, `fauna`, `humanoid`, `alien`, `genetics`, `sky`, `effects`, `shooter` — `sdl:gpu`/`sdl:g3d`, CSG & `.map`, L-system trees, bone rigs/IK, procedural wildlife, SDF people and aliens from genomes, 3-chromosome breeding/evolution, sky/weather, post-FX, 3D weapons |
| `audio/` | `synth`, `gm`, `sfx` — `loki:audio` synths/FX, General MIDI soundboard, arcade SFX |
| `ui/` | `widgets`, `forms`, `cells` — immediate-mode GUI & themes, struct forms, grid games (terminal & window) |
| `cli/` | `term`, `words` — `loki:argparse`/`loki:term` CLI & TUI theme switcher, CLI word tool |
| `data/` | `files`, `saving`, `queries` — `loki:fs`/`loki:app`, saved games, SQL/columnar queries |
| `net/` | `chat`, `mqtt_data` — TCP chat, MQTT + columnar/query pipeline |
| `runtime/` | `plugins`, `sandbox`, `permissions` — child VMs (`loki:vm`), `loki:bastion`, `.fenrir` permissions |

Complete games and tools live in [`apps/`](../apps/).
