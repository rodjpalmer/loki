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
| Features (54) | 54 | 54 | 54 | 14 | 54 |
| Programs (36) | 29 | 29 | 16 | 1 | 29 |

## Numbers

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `enum`, `rune` | yes | compiled | yes | yes | yes |
| `float`: arithmetic, `%`, NaN | yes | compiled | yes | yes | yes |
| `int`: arithmetic, bits, wrapping | yes | compiled | yes | yes | yes |
| `sqrt abs min max clamp sign imin imax iabs` | yes | compiled | yes | yes | yes |
| `sin cos pow floor round lerp ...` | yes | yes | yes | no | yes |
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
| `binary` | yes | yes | yes | no | yes |
| `format` | yes | yes | yes | no | yes |
| `print` | yes | yes | yes | no | yes |
| `switch` on strings, `like` with captures | yes | yes | yes | no | yes |
| strings: join, slice, compare, search | yes | yes | yes | no | yes |
| characters: `char_count`, `for (string ch : s)` | yes | yes | yes | no | yes |

## Collections

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `[x * 2 for x in a if x > 1]` | yes | yes | yes | no | yes |
| `T[N]` | yes | yes | yes | no | yes |
| `map[K]V` | yes | yes | yes | no | yes |
| `x \|> f(a)` | yes | compiled | yes | yes | yes |
| `from ... \|> where ... \|> order ...` | yes | yes | yes | no | yes |
| count_distinct, stddev, variance, median, quantile and corr | yes | yes | yes | no | yes |
| `T[]`: push, pop, views, `for` | yes | yes | yes | no | yes |
| `sort`, also with a function | yes | yes | yes | no | yes |

## Types

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `class`: references, methods, `null`, `?.`, `??` | yes | yes | yes | no | yes |
| generic classes and structs | yes | yes | yes | no | yes |
| interfaces, `is`, `Any` | yes | yes | yes | no | yes |
| function values, delegates, captures | yes | yes | yes | no | yes |
| `type_of`, fields, `clone` | yes | yes | yes | no | yes |
| `struct`: values, methods, `with` | yes | yes | yes | no | yes |

## Errors and tests

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `assert` with a message | yes | yes | yes | no | yes |
| errors with an instigator | yes | yes | yes | no | yes |
| `T!`, `try`, `catch` | yes | yes | yes | no | yes |
| runtime errors with file and line | yes | compiled | yes | yes | yes |

## Runtime

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| reclaiming reference cycles | yes | yes | yes | no | yes |
| `spawn` and `MessageQueue` | yes | yes | yes | no | yes |

## Modules

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `import` of a file | yes | compiled | yes | yes | yes |
| the `std:` collection | yes | yes | yes | no | yes |
| generic classes of `std:`: set, signal and queue, and `std:path`, `std:slices` | yes | yes | yes | no | yes |
| `loki:asm` | yes | yes | yes | no | yes |
| what `vm.Options.policy` lets a guest do (the bastion) | yes | yes | yes | no | yes |
| `loki:data` tables | yes | yes | yes | no | yes |
| `loki:data` SQL tables (SQLite) | yes | yes | yes | no | yes |
| `loki:encode`, `loki:compress` | yes | yes | yes | no | yes |
| `loki:io`, `loki:fs` | yes | yes | yes | no | yes |
| `loki:json` | yes | yes | yes | no | yes |
| `loki:net` | yes | yes | yes | no | yes |
| `loki:regex` | yes | yes | yes | no | yes |
| `loki:stats` | yes | yes | yes | no | yes |
| `loki:sys` | yes | yes | yes | no | yes |
| `loki:time` | yes | yes | yes | no | yes |
| `loki:vm` | yes | yes | yes | no | yes |

## Examples

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `examples/3d/scene.loki` (needs a GPU) | loads | loads | loads | no | loads |
| `examples/asm/jit_demo.loki` | yes | yes | yes | no | yes |
| `examples/chat/chat.loki` | yes | yes | yes | no | yes |
| `examples/cli/cli_demo.loki` | yes | yes | yes | no | yes |
| `examples/daft/daft.loki` (needs a GPU) | loads | loads | loads | no | loads |
| `examples/data/data_demo.loki` | yes | yes | yes | no | yes |
| `examples/data/latency.loki` | yes | yes | yes | no | yes |
| `examples/files/files.loki` | yes | yes | yes | no | yes |
| `examples/hello/hello.loki` | yes | yes | yes | no | yes |
| `examples/loderunner/loderunner.loki` | yes | yes | yes | no | yes |
| `examples/mqtt_data/mqtt_data.loki` (needs an MQTT broker) | loads | loads | loads | no | loads |
| `examples/noise_fly/fly.loki` (needs a GPU) | loads | loads | loads | no | loads |
| `examples/plugins/plugins.loki` | yes | yes | yes | no | yes |
| `examples/sandbox/sandbox.loki` | yes | yes | yes | no | yes |
| `examples/saving/saving.loki` | yes | yes | yes | no | yes |
| `examples/sdl/game.loki` | yes | yes | yes | no | yes |
| `examples/synth/song.loki` | yes | yes | yes | no | yes |
| `examples/types/types.loki` | yes | yes | yes | no | yes |
| `examples/ui/ui_3d_demo.loki` (needs a GPU) | loads | loads | loads | no | loads |
| `examples/ui/ui_demo.loki` | yes | yes | yes | no | yes |

## Tests

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `bench/tests/argparse.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/asm.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/io.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/jit.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/loki_c/native.loki` | yes | yes | yes | yes | yes |
| `bench/tests/postgres.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/query_nan.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/regex.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/serial.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/slices.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/sql.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/stats.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/std.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |
| `bench/tests/tls/handshake.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | no | loads |
| `bench/tests/tls/timeouts.loki` (needs a TLS server; `bench/tests/run.sh` runs it) | loads | loads | loads | no | loads |
| `bench/tests/vm.loki` (with `-test`, which `loki-c` doesn't have) | yes | yes | loads | no | yes |

## Why not

The first error of everything that says `no`, and what it stops.

**Native**

- native function 'sin' is not available in -native mode: `sin cos pow floor round lerp ...`
- function 'probe' (line 3): unsupported (Make_Array): `binary`; `[x * 2 for x in a if x > 1]`; `T[]`: push, pop, views, `for`; `sort`, also with a function
- function 'probe' uses non-scalar constant (Str): `format`; `print`; `switch` on strings, `like` with captures; `map[K]V`; `from ... |> where ... |> order ...`; count_distinct, stddev, variance, median, quantile and corr; `class`: references, methods, `null`, `?.`, `??`; `assert` with a message; generic classes of `std:`: set, signal and queue, and `std:path`, `std:slices`
- native function 'str_find' is not available in -native mode: strings: join, slice, compare, search
- native function 'char_count' is not available in -native mode: characters: `char_count`, `for (string ch : s)`
- function 'probe' (line 4): unsupported (Make_Fixed_Array): `T[N]`
- function 'probe' (line 9): not a number or bool (Zero): generic classes and structs
- function 'probe' (line 13): unsupported (Make_Struct): interfaces, `is`, `Any`
- function 'probe' uses non-scalar constant (Func): function values, delegates, captures; `spawn` and `MessageQueue`
- native function '__type_name' is not available in -native mode: `type_of`, fields, `clone`
- function 'probe' (line 7): unsupported (Make_Struct): `struct`: values, methods, `with`
- function 'probe' (line 10): unsupported (Jmp_Ok): errors with an instigator
- native function 'parse_int' is not available in -native mode: `T!`, `try`, `catch`
- function 'probe' (line 6): unsupported (Collect): reclaiming reference cycles
- native function 'chars' is not available in -native mode: the `std:` collection; `examples/hello/hello.loki`
- no module `loki:asm`: `loki:asm`; `examples/asm/jit_demo.loki`; `bench/tests/asm.loki`
- no module `loki:vm`: what `vm.Options.policy` lets a guest do (the bastion); `loki:vm`; `bench/tests/vm.loki`
- no module `loki:data`: `loki:data` tables; `loki:data` SQL tables (SQLite); `examples/data/data_demo.loki`; `examples/data/latency.loki`; `bench/tests/postgres.loki`; `bench/tests/sql.loki`; `bench/tests/stats.loki`
- native function 'encode.hex_encode' is not available in -native mode: `loki:encode`, `loki:compress`
- no module `loki:fs`: `loki:io`, `loki:fs`; `examples/files/files.loki`; `examples/plugins/plugins.loki`; `examples/sandbox/sandbox.loki`; `examples/saving/saving.loki`; `bench/tests/io.loki`
- native function 'json.encode' is not available in -native mode: `loki:json`
- no module `loki:net`: `loki:net`; `examples/chat/chat.loki`; `bench/tests/tls/handshake.loki`; `bench/tests/tls/timeouts.loki`
- native function 'regex.compile' is not available in -native mode: `loki:regex`
- native function 'stats.mean' is not available in -native mode: `loki:stats`
- no module `loki:sys`: `loki:sys`; `examples/cli/cli_demo.loki`
- no module `loki:time`: `loki:time`
- no module `sdl:gpu`: `examples/3d/scene.loki`; `examples/daft/daft.loki`; `examples/noise_fly/fly.loki`; `examples/ui/ui_3d_demo.loki`
- loderunner.loki:97: expected a declaration, got 'Event': `examples/loderunner/loderunner.loki`
- no module `loki:mqtt`: `examples/mqtt_data/mqtt_data.loki`
- game.loki:62: expected a declaration, got 'Event': `examples/sdl/game.loki`
- no module `loki:audio`: `examples/synth/song.loki`
- unsupported main() return type '' (use int, bool, or void): `examples/types/types.loki`
- no module `loki:ui`: `examples/ui/ui_demo.loki`
- script must define main(): `bench/tests/argparse.loki`; `bench/tests/jit.loki`; `bench/tests/query_nan.loki`; `bench/tests/regex.loki`; `bench/tests/serial.loki`; `bench/tests/slices.loki`; `bench/tests/std.loki`
