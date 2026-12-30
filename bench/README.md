# Tests and benchmarks

One entry point runs everything here, from the repository root, after `build.bat` or `build.sh`:

```sh
uv run --python 3.15 --no-project bench test       # regression tests: tests/run.sh
uv run --python 3.15 --no-project bench features   # what works in which implementation: features.md
uv run --python 3.15 --no-project bench speed      # benchmarks: latest.md
uv run --python 3.15 --no-project bench fuzz       # JIT against interpreter on random programs
uv run --python 3.15 --no-project bench postgres   # loki:data against a real Postgres, which it starts itself
uv run --python 3.15 --no-project bench all        # test, features and speed
```

Options after the command go to its script, such as `bench speed fib mandel`. The tests need a `sh` (Git for Windows has one).

## Benchmarks

`speed` compares Loki's JIT, its interpreter, [`.fenrir` bundles](../doc/API/runtime/fenrir.md), and executables from [`loki-tp`](../doc/API/runtime/loki_tp.md) on the same workloads. Each run compares every mode against the previous `latest.md` in its `<Mode> prev` column (including for subset and `--no-write` runs). The last results are in [latest.md](latest.md).

The scripts can also be run themselves:

```sh
uv run --python 3.15 --no-project bench/run.py             # everything (about a minute); writes latest.md
uv run --python 3.15 --no-project bench/run.py fib mandel  # just these; writes nothing
uv run --python 3.15 --no-project bench/fuzz.py            # 30 s of JIT against interpreter on random programs
```

The scripts need only Python's standard library. `--cli path` and `--loki-tp path` measure another build, for example an older one; without a `loki-tp`, its columns are left out (it also needs Odin on the PATH); `--rounds N` changes how often each program runs (default 16, at least 4; the interpreter is slow and runs 3 times).

## Modes

| | |
|---|---|
| JIT | `loki -jit`, the default |
| Interpreter | `loki -no-jit` |
| Bundle | a `.fenrir` from `loki -bundle`, run by the `loki` being measured and locked in the bastion. It uses the JIT, so it should match the JIT column |
| loki-tp | an executable from `loki-tp`: the workload as Odin source, optimised by LLVM (`-o:speed`). The compiler sees the whole program with its arguments, so it may simplify work away that the others really do |

## Method

- **What is timed:** the whole process, from outside. The time of `workloads/empty` in the same mode is subtracted, so startup and loading the runner don't count. The JIT's compiling does, but takes well under a millisecond. Bundles and the executables of `loki-tp` are made beforehand, untimed.
- **Warm-up:** each program first runs once untimed, as Windows scans a new executable when it first starts.
- **Best of N:** other programs can only make a run slower, so the fastest run is the closest to the truth.
- **In turn:** each round runs every mode once (the slow ones only in some rounds), so a busy spell on the machine affects them all. Nothing runs in parallel.
- **Same answer:** all modes must give the same result, or the run stops.
- **Noise:** "Noise" is how far apart the fastest quarter of the runs are, for the empty program or the workload, whichever is worse; the table shows it for the worst mode, without the slow ones. When those agree, the best run is the real time, however much a busy machine slowed the rest. Changes within twice the noise (or 2 ms) are marked `(~)` in the `prev` columns.

Close other programs and use an `-o:speed` build (what the build scripts make). Ratios are more stable than times, and only compare times from the same machine.

## Workloads

| Workload | Measures |
|---|---|
| `fib` | recursion: calls between functions |
| `loops` | nested loops with integer arithmetic |
| `primes` | integer remainder and early exits |
| `mandel` | float arithmetic |
| `crossing` | an interpreted loop calling a small native function: the cost of getting into native code and back (`loki-tp` compiles both) |
| `strings_build` | building text from many strings: `+=`, `format`, `strings.join`, `substr`, `str_find`, `upper`/`lower` |
| `objects_churn` | creating and dropping many `class` objects, linked chains, reference cycles and `collect()` |
| `structs_pod` | value `struct`s, direct field writes, `with` copy-updates, and packed `struct[]` slices |
| `slices` | dynamic slices: `push`, `pop`, `remove`, sub-slice views, `make`, and list comprehensions |
| `maps` | `map[string]int` and `map[int]int`: insert, update, `has`/`get`, iteration, and `remove` |
| `sort_lambdas` | `sort` with custom `=>` comparators on `int[]` and `struct[]`, plus capturing closures |
| `interfaces` | duck-typed `interface` dispatch mixing `struct` and `class`, plus type-`switch` |
| `callables` | `Interface.method` receiver fields, `this` free functions, receiver lambdas, and `signature` dispatch |
| `generators` | chained `yield` / `Iter<T>` producer, filter, and map stages |
| `queries` | `from ... \|> where \|> derive \|> group ... aggregate \|> order \|> take \|> select` pipelines |
| `errors_defer` | fallible `T!` functions mixing success and caught `error(...)` paths with LIFO `defer` cleanup |
| `json_serde` | `loki:json` encoding and decoding of nested structs and slices |

The first five (`fib`, `loops`, `primes`, `mandel`, `crossing`) show the JIT at its best: only functions that just compute with numbers are compiled (see [JIT](../doc/JIT.md)). The remaining twelve cover general language features (strings, objects/GC, structs, slices, maps, sorting/lambdas, interfaces, callables, generators, queries, errors/defer, and JSON), where `loki` runs at interpreter speed and `loki-tp` compiles the whole program to native code.

To add one, put `name.loki` in `workloads/`, with a `main()` written as `void main() { print(X); }` printing a deterministic data-dependent checksum so LLVM can't optimize the work away. It is picked up by itself. Aim for at least 30 ms with `loki -jit` (and enough work that `loki-tp` clears the noise floor), and check numeric workloads with `loki -dis:function bench/workloads/name.loki` to confirm the hot functions are compiled.

## Fuzzing

`fuzz.py` checks the JIT rather than timing it. It writes random functions, runs each program with `-jit` and `-no-jit`, and compares output, errors, line numbers and tracebacks. It prints its seed, and `--seed` repeats a run. Programs that differ are kept, and their paths printed.

Every other program comes from `fuzz_values.py`, which writes functions with strings, slices, structs, classes, maps, closures, interfaces, errors and `defer`, so that compiled functions are also called from all kinds of interpreted code.

When the JIT learns something new, teach the generator (`G.e` for expressions, `G.block` for statements; `Values` in `fuzz_values.py` for anything but numbers) to write it, and add fixed cases to `bench/tests/jit.loki` and `bench/tests/loki_tp/numbers.loki`.

## Features

[features.md](features.md) shows which language features, examples and tests work in which implementation: the interpreter, the JIT, `.fenrir` bundles and `loki-tp`. It is also a regression test:

```sh
uv run --python 3.15 --no-project bench/features.py              # everything (some 5 minutes, mostly loki-tp builds); updates features.md
uv run --python 3.15 --no-project bench/features.py maps sort    # just these; writes nothing
uv run --python 3.15 --no-project bench/features.py --accept     # something got worse, and is meant to
```

Each run is compared with `features.md`. If something works less well than it says, or a probe or program is gone, the differences are printed, the file stays as it was, and the exit code is 1. Improvements are written to it, so commit it along with the change that made them. It needs `loki`, `loki-tp` and, for `loki-tp`, Odin on the PATH.

**Features** are the small programs in `features/`. To add one, put `name.loki` there:

```c
// Collections: `map[K]V`
int probe() {
    map[string]int m = {"a": 1};
    if (m["a"] != 1) return 1;     // the number says which check failed
    return 0;
}

int main() { return probe(); }
```

- The first line is the section and the title. For a new section, add its place to `order` in `features.py`.
- Check with `if` and a return value, and use as few other features as you can, so that a failure is about this one.
- For output or an error, make the second line `// expect: exit=1 some text`: the exit code, and text that the output must contain.

**Examples and tests** are found by themselves, and their output is compared with the interpreter's. Those that can't run unattended are listed at the top of `features.py` with the reason, and are only compiled. Programs with a window run for a few seconds with SDL's dummy drivers: that shows that they start and keep going, not that they look right.
