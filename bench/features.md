# What works where

Written by `bench/features.py`; don't edit. It is also what the next run is compared with. How it works: [README.md](README.md#features).

- **Interpreter**, **JIT**: `loki -no-jit` and `-jit`
- **Bundle**, **Native**: executables from `loki-c` and `loki-c -native`
- **loki-tp**: executables from `loki-tp`, by way of Odin

`yes`: runs and gives the right result. `compiled`: also, and the JIT turns the probe itself into native code. `loads`: compiles, but can't be run here. `no`: see [Why not](#why-not).

## Summary

How many work:

| | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| Features (62) | 62 | 62 | 62 | 62 | 62 |
| Programs (72) | 59 | 59 | 24 | 59 | 59 |

## Numbers

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `enum`, `rune` | yes | compiled | yes | yes | yes |
| `float`: arithmetic, `%`, NaN | yes | compiled | yes | yes | yes |
| `int`: arithmetic, bits, wrapping | yes | compiled | yes | yes | yes |
| `sqrt abs min max clamp sign imin imax iabs` | yes | compiled | yes | yes | yes |
| `sin cos pow floor round lerp ...` | yes | yes | yes | yes | yes |
| `i8`..`u64`, `f32` | yes | compiled | yes | yes | yes |

## Control flow

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `defer` | yes | yes | yes | yes | yes |
| functions: recursion, default parameters | yes | compiled | yes | yes | yes |
| generic functions on numbers | yes | compiled | yes | yes | yes |
| reading and writing globals, `const` | yes | yes | yes | yes | yes |
| `for`, `while`, ranges, `break`, `continue` | yes | compiled | yes | yes | yes |
| `switch` on numbers and enums, ranges | yes | compiled | yes | yes | yes |

## Text and bytes

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `binary` | yes | yes | yes | yes | yes |
| `format` | yes | yes | yes | yes | yes |
| `print` | yes | yes | yes | yes | yes |
| `switch` on strings, `like` with captures | yes | yes | yes | yes | yes |
| strings: join, slice, compare, search | yes | yes | yes | yes | yes |
| characters: `char_count`, `for (string ch : s)` | yes | yes | yes | yes | yes |

## Collections

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `[x * 2 for x in a if x > 1]` | yes | yes | yes | yes | yes |
| `T[N]` | yes | yes | yes | yes | yes |
| `map[K]V` | yes | yes | yes | yes | yes |
| `x \|> f(a)` | yes | compiled | yes | yes | yes |
| `from ... \|> where ... \|> order ...` | yes | yes | yes | yes | yes |
| count_distinct, stddev, variance, median, quantile and corr | yes | yes | yes | yes | yes |
| `T[]`: push, pop, views, `for` | yes | yes | yes | yes | yes |
| `sort`, also with a function | yes | yes | yes | yes | yes |

## Types

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `class`: references, methods, `null`, `?.`, `??` | yes | yes | yes | yes | yes |
| generic classes and structs | yes | yes | yes | yes | yes |
| interfaces, `is`, `Any` | yes | yes | yes | yes | yes |
| function values, delegates, captures | yes | yes | yes | yes | yes |
| `type_of`, fields, `clone` | yes | yes | yes | yes | yes |
| `struct`: values, methods, `with` | yes | yes | yes | yes | yes |

## Errors and tests

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `assert` with a message | yes | yes | yes | yes | yes |
| errors with an instigator | yes | yes | yes | yes | yes |
| `T!`, `try`, `catch` | yes | yes | yes | yes | yes |
| runtime errors with file and line | yes | compiled | yes | yes | yes |

## Runtime

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| reclaiming reference cycles | yes | yes | yes | yes | yes |
| `spawn` and `MessageQueue` | yes | yes | yes | yes | yes |

## Modules

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `import` of a file | yes | compiled | yes | yes | yes |
| the `std:` collection | yes | yes | yes | yes | yes |
| 3D cameras: `std:3d/camera3d`, on `sdl:g3d` | yes | yes | yes | yes | yes |
| generated plants: `std:3d/foliage` | yes | yes | yes | yes | yes |
| generic classes of `std:`: set, signal and queue, and `std:path`, `std:slices` | yes | yes | yes | yes | yes |
| 3D movement: `std:3d/player3d`, on foot, flying and racing | yes | yes | yes | yes | yes |
| music as text: `std:audio/score`, on `loki:audio` | yes | yes | yes | yes | yes |
| vectors and curves of `std:`: vec2, vec3 and spline | yes | yes | yes | yes | yes |
| `loki:asm` | yes | yes | yes | yes | yes |
| what `vm.Options.policy` lets a guest do (the bastion) | yes | yes | yes | yes | yes |
| solids, cuts and collision: `loki:csg` | yes | yes | yes | yes | yes |
| `loki:data` tables | yes | yes | yes | yes | yes |
| `loki:data` SQL tables (SQLite) | yes | yes | yes | yes | yes |
| `loki:encode`, `loki:compress` | yes | yes | yes | yes | yes |
| `loki:io`, `loki:fs` | yes | yes | yes | yes | yes |
| `loki:json` | yes | yes | yes | yes | yes |
| `loki:math`: noise, easing, angles, smoothing, `Rng` | yes | yes | yes | yes | yes |
| `loki:net` | yes | yes | yes | yes | yes |
| `loki:regex` | yes | yes | yes | yes | yes |
| `loki:stats` | yes | yes | yes | yes | yes |
| `loki:sys` | yes | yes | yes | yes | yes |
| `loki:texture` and `std:shiny` | yes | yes | yes | yes | yes |
| `loki:time` | yes | yes | yes | yes | yes |
| `loki:vm` | yes | yes | yes | yes | yes |

## Examples

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `examples/3d/cameras.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/3d/playground.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/3d/scene.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/asm/jit_demo.loki` | yes | yes | yes | yes | yes |
| `examples/chat/chat.loki` | yes | yes | yes | yes | yes |
| `examples/cli/cli_demo.loki` | yes | yes | yes | yes | yes |
| `examples/csg/arena.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/daft/blocks.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/daft/daft.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/daft/sfx.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/daft/tunes.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/data/data_demo.loki` | yes | yes | yes | yes | yes |
| `examples/data/latency.loki` | yes | yes | yes | yes | yes |
| `examples/effects/effects.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/files/files.loki` | yes | yes | yes | yes | yes |
| `examples/foliage/foliage.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/hello/hello.loki` | yes | yes | yes | yes | yes |
| `examples/loderunner/loderunner.loki` | yes | yes | yes | yes | yes |
| `examples/mqtt_data/mqtt_data.loki` (needs an MQTT broker) | loads | loads | loads | loads | loads |
| `examples/noise_fly/band.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/noise_fly/fly.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/noise_fly/prefabs.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/noise_fly/sets.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/noise_fly/sound.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/pathfinding/pathfinding.loki` | yes | yes | yes | yes | yes |
| `examples/plugins/plugins.loki` | yes | yes | yes | yes | yes |
| `examples/sandbox/sandbox.loki` | yes | yes | yes | yes | yes |
| `examples/saving/saving.loki` | yes | yes | yes | yes | yes |
| `examples/sdl/game.loki` | yes | yes | yes | yes | yes |
| `examples/shiny/shiny.loki` | yes | yes | yes | yes | yes |
| `examples/speed/band.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/speed/race.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/speed/sound.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `examples/speed/speed.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/synth/fm_strings.loki` | yes | yes | yes | yes | yes |
| `examples/synth/fx_rack.loki` | yes | yes | yes | yes | yes |
| `examples/synth/living.loki` | yes | yes | yes | yes | yes |
| `examples/synth/percussion.loki` | yes | yes | yes | yes | yes |
| `examples/synth/song.loki` | yes | yes | yes | yes | yes |
| `examples/synth/soundscape.loki` | yes | yes | yes | yes | yes |
| `examples/tracker/tracker.loki` | yes | yes | yes | yes | yes |
| `examples/types/types.loki` | yes | yes | yes | yes | yes |
| `examples/ui/ui_3d_demo.loki` (needs a GPU) | loads | loads | loads | loads | loads |
| `examples/ui/ui_demo.loki` | yes | yes | yes | yes | yes |

## Tests

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `bench/tests/argparse.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/asm.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/audio.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/audio_fx.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/audio_living.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/audio_winds.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/camera3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/csg.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/csg_map.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/foliage.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/geometry.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/io.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/jit.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/loki_c/native.loki` | yes | yes | yes | yes | yes |
| `bench/tests/player3d.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/postgres.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/query_nan.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/regex.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/score.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/serial.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/slices.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/sql.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/stats.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/std.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/texture.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |
| `bench/tests/tls/handshake.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | loads | loads |
| `bench/tests/tls/timeouts.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | loads | loads |
| `bench/tests/vm.loki` (with `-test`, which bundles don't have) | yes | yes | loads | yes | yes |

## Why not

The first error of everything that says `no`, and what it stops.
