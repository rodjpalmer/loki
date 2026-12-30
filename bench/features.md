# What works where

Written by `bench/features.py`; don't edit. It is also what the next run is compared with. How it works: [README.md](README.md#features).

- **Interpreter**, **JIT**: `loki -no-jit` and `-jit`
- **Bundle**: executables from `loki-c`
- **loki-tp**: executables from `loki-tp`, by way of Odin

`yes`: runs and gives the right result. `compiled`: also, and the JIT turns the probe itself into native code. `loads`: compiles, but can't be run here. `no`: see [Why not](#why-not).

## Summary

How many work:

| | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| Features (87) | 87 | 87 | 87 | 87 |
| Programs (125) | 108 | 108 | 36 | 108 |

## Numbers

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `enum`, `rune` | yes | compiled | yes | yes |
| `float`: arithmetic, `%`, NaN | yes | compiled | yes | yes |
| `int`: arithmetic, bits, wrapping | yes | compiled | yes | yes |
| `sqrt abs min max clamp sign imin imax iabs` | yes | compiled | yes | yes |
| `sin cos pow floor round lerp ...` | yes | yes | yes | yes |
| `i8`..`u64`, `f32` | yes | compiled | yes | yes |

## Control flow

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `defer` | yes | yes | yes | yes |
| functions: recursion, default parameters | yes | compiled | yes | yes |
| generators with `yield`, `Iter<T>`, `TryIter<T>`, and `std:iter` | yes | yes | yes | yes |
| generic functions on numbers | yes | compiled | yes | yes |
| reading and writing globals, `const` | yes | yes | yes | yes |
| `for`, `while`, ranges, `break`, `continue` | yes | compiled | yes | yes |
| `switch` on numbers and enums, ranges | yes | compiled | yes | yes |

## Text and bytes

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `binary` | yes | yes | yes | yes |
| `format` | yes | yes | yes | yes |
| `print` | yes | yes | yes | yes |
| `switch` on strings, `like` with captures | yes | yes | yes | yes |
| strings: join, slice, compare, search | yes | yes | yes | yes |
| characters: `char_count`, `for (string ch : s)` | yes | yes | yes | yes |

## Collections

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `[x * 2 for x in a if x > 1]` | yes | yes | yes | yes |
| `T[N]` | yes | yes | yes | yes |
| `map[K]V` | yes | yes | yes | yes |
| `x \|> f(a)` | yes | compiled | yes | yes |
| `from ... \|> where ... \|> order ...` | yes | yes | yes | yes |
| count_distinct, stddev, variance, median, quantile and corr | yes | yes | yes | yes |
| `T[]`: push, pop, views, `for` | yes | yes | yes | yes |
| `sort`, also with a function | yes | yes | yes | yes |

## Types

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `=>` lambdas, `signature`, `alias`, `Interface.method` fields and `this` parameters | yes | yes | yes | yes |
| `class`: references, methods, `null`, `?.`, `??` | yes | yes | yes | yes |
| generic classes and structs | yes | yes | yes | yes |
| interfaces, `is`, `Any` | yes | yes | yes | yes |
| function values, delegates, captures | yes | yes | yes | yes |
| `type_of`, fields, `clone` | yes | yes | yes | yes |
| `struct`: values, methods, `with` | yes | yes | yes | yes |

## Errors and tests

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `assert` with a message | yes | yes | yes | yes |
| errors with an instigator | yes | yes | yes | yes |
| `T!`, `try`, `catch` | yes | yes | yes | yes |
| runtime errors with file and line | yes | compiled | yes | yes |

## Runtime

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| reclaiming reference cycles | yes | yes | yes | yes |
| `spawn` and `MessageQueue` | yes | yes | yes | yes |

## Modules

| Feature | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `import` of a file | yes | compiled | yes | yes |
| the `std:` collection | yes | yes | yes | yes |
| named actions from keys, mouse and gamepad: `std:actions` | yes | yes | yes | yes |
| the camera of a 2D game: `std:2d/camera2d` | yes | yes | yes | yes |
| 3D cameras: `std:3d/camera3d`, on `sdl:g3d` | yes | yes | yes | yes |
| scripts that wait: `std:coro`, and `yield;` | yes | yes | yes | yes |
| generated plants: `std:3d/foliage` | yes | yes | yes | yes |
| a font made by code, in any size and weight: `std:font` | yes | yes | yes | yes |
| a map as rooms in 3D, with doors and lamps: `std:3d/grid3d` | yes | yes | yes | yes |
| ground cover: `std:3d/groundcover`, grass and reeds as `g3d.Copies` | yes | yes | yes | yes |
| buses and shared tracks: `std:audio/mixer` | yes | yes | yes | yes |
| generic classes of `std:`: set, signal and queue, and `std:path`, `std:slices` | yes | yes | yes | yes |
| routes, flows for crowds, and sight on a grid: `std:nav` | yes | yes | yes | yes |
| bursts, trails and rings for 2D games: `std:2d/particles2d` | yes | yes | yes | yes |
| boxes, circles and tiles to bump into: `std:2d/physics2d` | yes | yes | yes | yes |
| 3D movement: `std:3d/player3d`, on foot, flying and racing | yes | yes | yes | yes |
| numbers that rise and fade, for 2D games: `std:2d/popups` | yes | yes | yes | yes |
| maps from a seed, rooms, caves and mines: `std:procgen` | yes | yes | yes | yes |
| settings, high scores and saved games: `std:saves` | yes | yes | yes | yes |
| scenes with fades, and menus: `std:scene` | yes | yes | yes | yes |
| music as text: `std:audio/score`, on `loki:audio` | yes | yes | yes | yes |
| arcade sounds from recipes: `std:audio/sfx` | yes | yes | yes | yes |
| a sky from the weather, and its sounds: `std:3d/sky` | yes | yes | yes | yes |
| pixel art from text and from seeds: `std:sprites` | yes | yes | yes | yes |
| tweens, springs, hitstop and flashes for games: `std:tween` | yes | yes | yes | yes |
| vectors and curves of `std:`: vec2, vec3 and spline | yes | yes | yes | yes |
| water: `std:3d/water`, surfaces that know their depth | yes | yes | yes | yes |
| time, sun, moon and weather: `std:weather` | yes | yes | yes | yes |
| the frame of a 3D game: `std:3d/world` | yes | yes | yes | yes |
| `loki:app` | yes | yes | yes | yes |
| `loki:asm` | yes | yes | yes | yes |
| what `vm.Options.policy` lets a guest do (the bastion) | yes | yes | yes | yes |
| solids, cuts and collision: `loki:csg` | yes | yes | yes | yes |
| `loki:data` tables | yes | yes | yes | yes |
| `loki:data` SQL tables (SQLite) | yes | yes | yes | yes |
| `loki:encode`, `loki:compress` | yes | yes | yes | yes |
| `loki:io`, `loki:fs` | yes | yes | yes | yes |
| `loki:json` | yes | yes | yes | yes |
| `loki:math`: noise, easing, angles, smoothing, `Rng` | yes | yes | yes | yes |
| `loki:net` | yes | yes | yes | yes |
| `loki:regex` | yes | yes | yes | yes |
| `loki:stats` | yes | yes | yes | yes |
| `loki:sys` | yes | yes | yes | yes |
| `loki:texture` and `std:shiny` | yes | yes | yes | yes |
| `loki:time` | yes | yes | yes | yes |
| `loki:toml` | yes | yes | yes | yes |
| `loki:vm` | yes | yes | yes | yes |

## Examples

| Program | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `examples/3d/cameras.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/3d/playground.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/3d/scene.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/3d/shore.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/asm/asm.loki` | yes | yes | yes | yes |
| `examples/chat/chat.loki` | yes | yes | yes | yes |
| `examples/cli/cli.loki` | yes | yes | yes | yes |
| `examples/cli/tui_themes_demo.loki` | yes | yes | yes | yes |
| `examples/csg/csg.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/daft/blocks.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/daft/daft.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/daft/sfx.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/daft/skies.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/daft/tunes.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/data/data_demo.loki` | yes | yes | yes | yes |
| `examples/data/latency.loki` | yes | yes | yes | yes |
| `examples/dungeon/dungeon.loki` | no | no | no | no |
| `examples/dungeon/rules.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/effects/effects.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/files/files.loki` | yes | yes | yes | yes |
| `examples/foliage/foliage.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/fonts/fonts.loki` | yes | yes | yes | yes |
| `examples/generators/generators.loki` | yes | yes | yes | yes |
| `examples/heist/heist.loki` | yes | yes | yes | yes |
| `examples/heist/night.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/hello/hello.loki` | yes | yes | yes | yes |
| `examples/loderunner/loderunner.loki` | yes | yes | yes | yes |
| `examples/mqtt_data/mqtt_data.loki` (needs an MQTT broker) | loads | loads | loads | loads |
| `examples/nav/nav.loki` | yes | yes | yes | yes |
| `examples/noise_fly/band.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/meadow.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/noise_fly.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/noise_fly/prefabs.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/sets.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/skies.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/sound.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/noise_fly/waters.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/particles/particles.loki` | yes | yes | yes | yes |
| `examples/pathfinding/pathfinding.loki` | yes | yes | yes | yes |
| `examples/platformer/platformer.loki` | yes | yes | yes | yes |
| `examples/platformer/play.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/platformer/tunes.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/plugins/plugins.loki` | yes | yes | yes | yes |
| `examples/procgen/procgen.loki` | yes | yes | yes | yes |
| `examples/roguelike/roguelike.loki` | yes | yes | yes | yes |
| `examples/roguelike/rules.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/roguelike/tunes.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/sandbox/sandbox.loki` | yes | yes | yes | yes |
| `examples/saving/saving.loki` | yes | yes | yes | yes |
| `examples/sdl/sdl.loki` | yes | yes | yes | yes |
| `examples/sfx/sfx.loki` | yes | yes | yes | yes |
| `examples/shiny/shiny.loki` | yes | yes | yes | yes |
| `examples/shooter/shooter.loki` | no | no | no | no |
| `examples/sky/sky.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/speed/band.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/speed/race.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/speed/sound.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `examples/speed/speed.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/sprites/sprites.loki` | yes | yes | yes | yes |
| `examples/synth/fm_strings.loki` | yes | yes | yes | yes |
| `examples/synth/fx_rack.loki` | yes | yes | yes | yes |
| `examples/synth/living.loki` | yes | yes | yes | yes |
| `examples/synth/percussion.loki` | yes | yes | yes | yes |
| `examples/synth/song.loki` | yes | yes | yes | yes |
| `examples/synth/soundscape.loki` | yes | yes | yes | yes |
| `examples/tracker/tracker.loki` | yes | yes | yes | yes |
| `examples/types/types.loki` | yes | yes | yes | yes |
| `examples/ui/ui_3d_demo.loki` (needs a GPU) | loads | loads | loads | loads |
| `examples/ui/ui_demo.loki` | yes | yes | yes | yes |

## Tests

| Program | Interpreter | JIT | Bundle | loki-tp |
|---|:-:|:-:|:-:|:-:|
| `bench/tests/actions.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/argparse.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/asm.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/audio.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/audio_fx.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/audio_living.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/audio_winds.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/callables.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/camera2d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/camera3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/coro.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/csg.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/csg_map.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/foliage.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/font.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/generators.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/geometry.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/grid3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/groundcover.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/io.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/iter.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/jit.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/loki_tp/numbers.loki` | yes | yes | yes | yes |
| `bench/tests/loki_tp/receivers.loki` | yes | yes | yes | yes |
| `bench/tests/mixer.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/nav.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/particles2d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/physics2d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/player3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/popups.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/postgres.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/procgen.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/query_nan.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/regex.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/saves.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/scene.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/score.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/serial.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/sfx.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/shooter3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/sky.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/slices.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/sprites.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/sql.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/stats.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/std.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/texture.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/tls/handshake.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | loads |
| `bench/tests/tls/timeouts.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | loads |
| `bench/tests/toml.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/tui.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/tween.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/vm.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/water.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/weapons.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |
| `bench/tests/weather.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes |

## Why not

The first error of everything that says `no`, and what it stops.

**Interpreter**

- [loki] init() failed: can't open a 3D window: No supported SDL_GPU backend found!: `examples/dungeon/dungeon.loki`; `examples/shooter/shooter.loki`

**Bundle**

- builds, but the interpreter can't run it to compare with: `examples/dungeon/dungeon.loki`; `examples/shooter/shooter.loki`

**loki-tp**

- builds, but the interpreter can't run it to compare with: `examples/dungeon/dungeon.loki`; `examples/shooter/shooter.loki`
