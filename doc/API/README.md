# Loki API Reference

Reference documentation for the Loki language, runtime, standard library, and built-in modules.

## [Runtime & Toolchain](runtime/)
| Page | Covers |
|---|---|
| [core.md](runtime/core.md) | Language builtins, types, operators, queries |
| [vm.md](runtime/vm.md) | Embedding & running scripts in child VMs (`loki:vm`) |
| [runner.md](runtime/runner.md) | CLI flags, game loop hooks, `-test`, `-check`, `-format` |
| [bastion.md](runtime/bastion.md) | Sandbox policies & permissions |
| [asm.md](runtime/asm.md) | x86-64 assembler & JIT code buffers (`loki:asm`) |
| [lasm.md](runtime/lasm.md) | `.lasm` VM bytecode assembler, verifier, and `-dis-asm` |
| [fenrir.md](runtime/fenrir.md) | Bundles: a program in one file, which runs locked (`loki -bundle`) |
| [loki_tp.md](runtime/loki_tp.md) | Loki-to-Odin transpiler (`tools/loki-tp`) |

## [System, I/O & CLI](sys/)
| Page | Covers |
|---|---|
| [app.md](sys/app.md) | The files of a program: assets, state and the system (`loki:app`) |
| [fs.md](sys/fs.md) | Files, directories, paths (`loki:fs`) |
| [io.md](sys/io.md) | Streams, stdin/stdout, readers/writers (`loki:io`) |
| [sys.md](sys/sys.md) | Environment, args, processes (`loki:sys`) |
| [time.md](sys/time.md) | Clocks, dates, sleep, timers (`loki:time`) |
| [term.md](sys/term.md) | Terminal control, ANSI, raw input (`loki:term`) |
| [argparse.md](sys/argparse.md) | CLI argument parsing (`loki:argparse`) |
| [serial.md](sys/serial.md) | Saving values: `loki:json`, `loki:pack` and `loki:toml` |

## [Data, Text & Math](data/)
| Page | Covers |
|---|---|
| [data.md](data/data.md) | SQLite, Postgres, columnar tables & queries (`loki:data`) |
| [encode.md](data/encode.md) | Base64, hex, URL, JSON/binary encoding (`loki:encode`) |
| [compress.md](data/compress.md) | Compression & decompression (`loki:compress`) |
| [regex.md](data/regex.md) | Regular expressions (`loki:regex`) |
| [tokens.md](data/tokens.md) | A tokenizer for small languages of your own (`loki:tokens`) |
| [markdown.md](data/markdown.md) | Markdown parsing & rendering (`loki:markdown`) |
| [uuid.md](data/uuid.md) | UUID generation (`loki:uuid`) |
| [math.md](data/math.md) | Math functions, noise, PRNGs (`loki:math`) |
| [stats.md](data/stats.md) | Descriptive statistics (`loki:stats`) |

## [Networking & Messaging](net/)
| Page | Covers |
|---|---|
| [net.md](net/net.md) | TCP & UDP sockets (`loki:net`) |
| [http.md](net/http.md) | HTTP client & server (`loki:http`) |
| [mqtt.md](net/mqtt.md) | MQTT messaging (`loki:mqtt`) |
| [nats.md](net/nats.md) | NATS messaging (`loki:nats`) |
| [redis.md](net/redis.md) | Redis client (`loki:redis`) |

## [Audio, Procedural Graphics & UI](media/)
| Page | Covers |
|---|---|
| [audio.md](media/audio.md) | Synthesizers, samplers, trackers & FX (`loki:audio`) |
| [regions.md](media/regions.md) | Pieces of the real world for games, and the `.chunk` files that hold them (`std:earth/region`) |
| [vector.md](media/vector.md) | Shapes that stay sharp, in a tree you can change and click (`loki:vector`) |
| [texture.md](media/texture.md) | Procedural texture generation (`loki:texture`) |
| [csg.md](media/csg.md) | 3D CSG modeling & Quake/TrenchBroom maps (`loki:csg`) |
| [sdf.md](media/sdf.md) | 3D Signed Distance Fields, Surface Nets & 4-bone skinning (`loki:sdf`) |
| [ui.md](media/ui.md) | Pluggable 2D/3D widget library (`loki:ui`) |
| [themes.md](media/themes.md) | The colours of 52 themes, for terminals and windows (`loki:themes`) |

## [SDL3 Plugin](sdl/)
| Page | Covers |
|---|---|
| [sdl3.md](sdl/sdl3.md) | Core 2D window, renderer, shapes & textures |
| [g3d.md](sdl/g3d.md) | 3D meshes, lighting, shadows, sky, water (`sdl:g3d`) |
| [gpu.md](sdl/gpu.md) | Low-level GPU buffers & compute/render shaders (`sdl:gpu`) |
| [effects.md](sdl/effects.md) | Post-processing & screen effects (`sdl:effects`) |
| [input.md](sdl/input.md) | Keyboard & mouse input (`sdl:input`) |
| [gamepad.md](sdl/gamepad.md) | Gamepad input & rumble (`sdl:gamepad`) |
| [desktop.md](sdl/desktop.md) | Display modes, fullscreen, clipboard (`sdl:desktop`) |
| [files.md](sdl/files.md) | Native file dialogs & paths (`sdl:files`) |
| [audio.md](sdl/audio.md) | SDL audio playback (`sdl:audio`) |

## [Standard Library (`std:*`)](std/)
| Page | Covers |
|---|---|
| [core.md](std/core.md) | `strings`, `slices`, `path`, `set`, `queue`, `signal`, `iter`, `coro`, `vec2`, `vec3`, `spline`, `timer`, `tween` |
| [life.md](std/life.md) | `std:life/fauna`, `genes`, `fauna_genes`, `humanoid`, `humanoid_genes`, `alien`, `alien_genes`, `texture_genes`, `flora_genes`, `building_genes`, `biome`, `tufts`, `foliage` |
| [art.md](std/art.md) | `std:art/shiny`, `color`, `sprites`, `font` |
| [game.md](std/game.md) | `std:game/actions`, `scene`, `saves`, `procgen`, `nav`, `weather` |
| [earth.md](std/earth.md) | `std:earth/geo`, `tiles`, `terrain`, `places`, `slippy`, `nature` |
| [ui.md](std/ui.md) | `std:ui/forms`, `forms_ui`, `cells`, `cells_ui`, `tui`, `themes_ui` |
| [2d.md](std/2d.md) | `std:2d/physics2d`, `camera2d`, `particles2d`, `popups` |
| [3d.md](std/3d.md) | `std:3d/camera3d`, `player3d`, `grid3d`, `shooter3d`, `weapons`, `groundcover`, `water`, `sky`, `world`, `rig` |
| [audio.md](std/audio.md) | `std:audio/mixer`, `sfx`, `score`, `gm`, `vis` |
