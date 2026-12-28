# What works where

Written by `bench/features.py`; don't edit. It is also what the next run is compared with. How it works: [README.md](README.md#features).

- **Interpreter**, **JIT**: `loki-cli -no-jit` and `-jit` (`loki` for programs with a window)
- **Bundle**, **Native**: executables from `loki-c` and `loki-c -native`
- **loki-tp**: executables from `loki-tp`, by way of Odin

`yes`: runs and gives the right result. `compiled`: also, and the JIT turns the probe itself into native code. `loads`: compiles, but can't be run here. `no`: see [Why not](#why-not).

## Summary

How many work:

| | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| Features (47) | 47 | 47 | 47 | 14 | 29 |
| Programs (27) | 20 | 20 | 14 | 1 | 2 |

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
| `binary` | yes | yes | yes | no | no |
| `format` | yes | yes | yes | no | yes |
| `print` | yes | yes | yes | no | no |
| `switch` on strings, `like` with captures | yes | yes | yes | no | yes |
| strings: join, slice, compare, search | yes | yes | yes | no | yes |
| characters: `char_count`, `for (string ch : s)` | yes | yes | yes | no | yes |

## Collections

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `[x * 2 for x in a if x > 1]` | yes | yes | yes | no | no |
| `T[N]` | yes | yes | yes | no | yes |
| `map[K]V` | yes | yes | yes | no | yes |
| `x \|> f(a)` | yes | compiled | yes | yes | yes |
| `from ... \|> where ... \|> order ...` | yes | yes | yes | no | no |
| `T[]`: push, pop, views, `for` | yes | yes | yes | no | yes |
| `sort`, also with a function | yes | yes | yes | no | yes |

## Types

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `class`: references, methods, `null`, `?.`, `??` | yes | yes | yes | no | no |
| generic classes and structs | yes | yes | yes | no | yes |
| interfaces, `is`, `Any` | yes | yes | yes | no | yes |
| function values, delegates, captures | yes | yes | yes | no | yes |
| `type_of`, fields, `clone` | yes | yes | yes | no | no |
| `struct`: values, methods, `with` | yes | yes | yes | no | yes |

## Errors and tests

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `assert` with a message | yes | yes | yes | no | yes |
| `T!`, `try`, `catch` | yes | yes | yes | no | yes |
| runtime errors with file and line | yes | compiled | yes | yes | no |

## Runtime

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| reclaiming reference cycles | yes | yes | yes | no | no |
| `spawn` and `MessageQueue` | yes | yes | yes | no | no |

## Modules

| Feature | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `import` of a file | yes | compiled | yes | yes | yes |
| the `std:` collection | yes | yes | yes | no | yes |
| `loki:asm` | yes | yes | yes | no | no |
| `loki:data` tables | yes | yes | yes | no | no |
| `loki:encode`, `loki:compress` | yes | yes | yes | no | no |
| `loki:io`, `loki:fs` | yes | yes | yes | no | no |
| `loki:json` | yes | yes | yes | no | no |
| `loki:net` | yes | yes | yes | no | no |
| `loki:regex` | yes | yes | yes | no | no |
| `loki:sys` | yes | yes | yes | no | no |
| `loki:time` | yes | yes | yes | no | no |

## Examples

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `examples/3d/scene.loki` (needs a GPU) | loads | loads | loads | no | no |
| `examples/asm/jit_demo.loki` | yes | yes | yes | no | no |
| `examples/chat/chat.loki` | yes | yes | yes | no | no |
| `examples/cli/cli_demo.loki` | yes | yes | yes | no | no |
| `examples/daft/daft.loki` | no | no | yes | no | no |
| `examples/data/data_demo.loki` | yes | yes | yes | no | no |
| `examples/files/files.loki` | yes | yes | yes | no | no |
| `examples/hello/hello.loki` | yes | yes | yes | no | yes |
| `examples/loderunner/loderunner.loki` | yes | yes | yes | no | no |
| `examples/mqtt_data/mqtt_data.loki` (needs an MQTT broker) | loads | loads | loads | no | no |
| `examples/noise_fly/fly.loki` (needs a GPU) | loads | loads | loads | no | no |
| `examples/saving/saving.loki` | yes | yes | yes | no | no |
| `examples/sdl/game.loki` | yes | yes | yes | no | no |
| `examples/synth/song.loki` | yes | yes | yes | no | no |
| `examples/types/types.loki` | yes | yes | yes | no | no |
| `examples/ui/ui_3d_demo.loki` (needs a GPU) | loads | loads | loads | no | no |
| `examples/ui/ui_demo.loki` | yes | yes | yes | no | no |

## Tests

| Program | Interpreter | JIT | Bundle | Native | loki-tp |
|---|:-:|:-:|:-:|:-:|:-:|
| `tests/argparse.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/asm.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/jit.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/loki_c/native.loki` | yes | yes | yes | yes | yes |
| `tests/query_nan.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/regex.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/serial.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/slices.loki` (`-test` only works in the runners) | yes | yes | loads | no | no |
| `tests/tls/handshake.loki` (needs a TLS server; `tests/run.sh` runs it) | loads | loads | loads | no | no |
| `tests/tls/timeouts.loki` (needs a TLS server; `tests/run.sh` runs it) | loads | loads | loads | no | no |

## Why not

The first error of everything that says `no`, and what it stops.

**Interpreter**

- could not open 3D window: can't open a 3D window: No supported SDL_GPU backend found!: `examples/daft/daft.loki`

**Native**

- native function 'sin' is not available in -native mode: `sin cos pow floor round lerp ...`
- function 'probe' (line 3): unsupported (Make_Array): `binary`; `[x * 2 for x in a if x > 1]`; `T[]`: push, pop, views, `for`; `sort`, also with a function
- function 'probe' uses non-scalar constant (Str): `format`; `print`; `switch` on strings, `like` with captures; `map[K]V`; `from ... |> where ... |> order ...`; `class`: references, methods, `null`, `?.`, `??`; `assert` with a message
- native function 'str_find' is not available in -native mode: strings: join, slice, compare, search
- native function 'char_count' is not available in -native mode: characters: `char_count`, `for (string ch : s)`
- function 'probe' (line 4): unsupported (Make_Fixed_Array): `T[N]`
- function 'probe' (line 9): not a number or bool (Zero): generic classes and structs
- function 'probe' (line 13): unsupported (Make_Struct): interfaces, `is`, `Any`
- function 'probe' uses non-scalar constant (Func): function values, delegates, captures; `spawn` and `MessageQueue`
- native function '__type_name' is not available in -native mode: `type_of`, fields, `clone`
- function 'probe' (line 7): unsupported (Make_Struct): `struct`: values, methods, `with`
- native function 'parse_int' is not available in -native mode: `T!`, `try`, `catch`
- function 'probe' (line 6): unsupported (Collect): reclaiming reference cycles
- native function 'chars' is not available in -native mode: the `std:` collection; `examples/hello/hello.loki`
- no module `loki:asm`: `loki:asm`; `examples/asm/jit_demo.loki`; `tests/asm.loki`
- no module `loki:data`: `loki:data` tables; `examples/data/data_demo.loki`
- native function 'encode.hex_encode' is not available in -native mode: `loki:encode`, `loki:compress`
- no module `loki:fs`: `loki:io`, `loki:fs`; `examples/files/files.loki`; `examples/saving/saving.loki`
- native function 'json.encode' is not available in -native mode: `loki:json`
- no module `loki:net`: `loki:net`; `examples/chat/chat.loki`; `tests/tls/handshake.loki`; `tests/tls/timeouts.loki`
- native function 'regex.compile' is not available in -native mode: `loki:regex`
- no module `loki:sys`: `loki:sys`; `examples/cli/cli_demo.loki`
- no module `loki:time`: `loki:time`
- no module `sdl:gpu`: `examples/3d/scene.loki`; `examples/daft/daft.loki`; `examples/noise_fly/fly.loki`; `examples/ui/ui_3d_demo.loki`
- loderunner.loki:97: expected a declaration, got 'Event': `examples/loderunner/loderunner.loki`
- no module `loki:mqtt`: `examples/mqtt_data/mqtt_data.loki`
- game.loki:62: expected a declaration, got 'Event': `examples/sdl/game.loki`
- no module `loki:audio`: `examples/synth/song.loki`
- unsupported main() return type '' (use int, bool, or void): `examples/types/types.loki`
- no module `loki:ui`: `examples/ui/ui_demo.loki`
- script must define main(): `tests/argparse.loki`; `tests/jit.loki`; `tests/query_nan.loki`; `tests/regex.loki`; `tests/serial.loki`; `tests/slices.loki`

**loki-tp**

- Odin: Cannot assign value '_s0_15' of type '[]u8' to 'string' in a procedure argument: `binary`
- hi 3 2.5 true Loki_Slice($T=i64){buf = &[1, 2], lo = 0, hi = 2}: `print`
- query pipelines in 'probe' are not yet supported by loki-tp: `[x * 2 for x in a if x > 1]`; `from ... |> where ... |> order ...`
- Field on invalid type (a type): `class`: references, methods, `null`, `?.`, `??`
- native function '__type_name' is not supported by the Odin transpiler: `type_of`, fields, `clone`
- runtime error: integer division by zero: runtime errors with file and line
- check 1 failed: reclaiming reference cycles
- concurrency (Spawn) in 'probe' is not yet supported by loki-tp: `spawn` and `MessageQueue`
- no module `loki:asm`: `loki:asm`; `examples/asm/jit_demo.loki`; `tests/asm.loki`
- no module `loki:data`: `loki:data` tables; `examples/data/data_demo.loki`
- native function 'encode.hex_encode' is not supported by the Odin transpiler: `loki:encode`, `loki:compress`
- no module `loki:fs`: `loki:io`, `loki:fs`; `examples/files/files.loki`; `examples/saving/saving.loki`
- native function 'json.encode' is not supported by the Odin transpiler: `loki:json`
- no module `loki:net`: `loki:net`; `examples/chat/chat.loki`; `tests/tls/handshake.loki`; `tests/tls/timeouts.loki`
- native function 'regex.compile' is not supported by the Odin transpiler: `loki:regex`
- Odin: Cannot assign value '_loki_sys_cwd()' of type 'string' to 'Loki_Res($T=string)' in assignment: `loki:sys`
- no module `loki:time`: `loki:time`
- no module `sdl:gpu`: `examples/3d/scene.loki`; `examples/daft/daft.loki`; `examples/noise_fly/fly.loki`; `examples/ui/ui_3d_demo.loki`
- no module `loki:term`: `examples/cli/cli_demo.loki`
- loderunner.loki:97: expected a declaration, got 'Event': `examples/loderunner/loderunner.loki`
- no module `loki:mqtt`: `examples/mqtt_data/mqtt_data.loki`
- game.loki:62: expected a declaration, got 'Event': `examples/sdl/game.loki`
- no module `loki:audio`: `examples/synth/song.loki`
- unsupported constant kind Type (in main, pc=32, op=Const): `examples/types/types.loki`
- no module `loki:ui`: `examples/ui/ui_demo.loki`
- script must define main(): `tests/argparse.loki`; `tests/jit.loki`; `tests/query_nan.loki`; `tests/regex.loki`; `tests/serial.loki`; `tests/slices.loki`
