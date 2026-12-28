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

`speed` compares Loki's JIT, its interpreter, programs compiled by [`loki-c`](../doc/API/loki_c.md) and [`loki-tp`](../doc/API/loki_tp.md), and Python on the same workloads. The last results are in [latest.md](latest.md).

The scripts can also be run themselves:

```sh
uv run --python 3.15 --no-project bench/run.py             # everything (about a minute); writes latest.md
uv run --python 3.15 --no-project bench/run.py fib mandel  # just these; writes nothing
uv run --python 3.15 --no-project bench/fuzz.py            # 30 s of JIT against interpreter on random programs
uv run --python 3.15 --no-project bench/fuzz.py --native   # the same for loki-c -native
```

The scripts need only Python's standard library. The Python that runs `run.py` is also the one measured, so keep the version the same when comparing results over time. `--cli path`, `--loki-c path` and `--loki-tp path` measure another build, for example an older one; without a `loki-c` or `loki-tp`, its columns are left out (`loki-tp` also needs Odin on the PATH); `--rounds N` changes how often each program runs (default 16, at least 4; the interpreter and Python are slow and run 3 and 2 times).

## Modes

| | |
|---|---|
| JIT | `loki -jit`, the default |
| Interpreter | `loki -no-jit` |
| Bundle | an executable from `loki-c`: the `loki` being measured with the script inside. It uses the JIT, so it should match the JIT column |
| Native | an executable from `loki-c -native`: machine code only, no VM |
| loki-tp | an executable from `loki-tp`: the workload as Odin source, optimised by LLVM (`-o:speed`). The compiler sees the whole program with its arguments, so it may simplify work away that the others really do |
| Python | the `.py` twin |

`-native` programs can't print, so `run.py` gives it a copy of the workload with `void main() { print(X); }` turned into `int main() { return X; }`. The full result comes from an untimed `loki-c -native -run`, and the exit code of every timed run must match its low bits. A workload that `-native` rejects gets a `-`, with the reason below the table.

## Method

- **What is timed:** the whole process, from outside. The time of `workloads/empty` in the same mode is subtracted, so startup and loading the runner don't count. The JIT's compiling does, but takes well under a millisecond. `loki-c` and `loki-tp` compile beforehand, untimed.
- **Warm-up:** each program first runs once untimed, as Windows scans a new executable when it first starts.
- **Best of N:** other programs can only make a run slower, so the fastest run is the closest to the truth.
- **In turn:** each round runs every mode once (the slow ones only in some rounds), so a busy spell on the machine affects them all. Nothing runs in parallel.
- **Same answer:** all modes must give the same result, or the run stops.
- **Noise:** "Noise" is how far apart the fastest quarter of the runs are, for the empty program or the workload, whichever is worse; the table shows it for the worst mode, without the slow ones. When those agree, the best run is the real time, however much a busy machine slowed the rest. A time that isn't at least 5 times the noise of its own mode, and at least 5 ms, gets no ratio: make the workload bigger.

Close other programs and use an `-o:speed` build (what the build scripts make). Ratios are more stable than times, and only compare times from the same machine.

## Workloads

| | |
|---|---|
| `fib` | recursion: calls between functions |
| `loops` | nested loops with integer arithmetic |
| `primes` | integer remainder and early exits |
| `mandel` | float arithmetic |
| `crossing` | an interpreted loop calling a small native function: the cost of crossing over. `loki-tp` has nothing to cross, as it compiles both |

These show the JIT at its best: only functions that just compute with numbers are compiled (see [JIT](../doc/JIT.md)), and a script that mostly handles strings, arrays or objects runs at interpreter speed.

To add one, put `name.loki` in `workloads/`, with a `main()` written exactly as `void main() { print(X); }`, and a `name.py` that does the same work the same way (leave it out if there is no fair equivalent). It is picked up by itself. Aim for at least 30 ms with the JIT, and check with `loki -dis:function bench/workloads/name.loki` that the functions you mean to measure are compiled. Python's integers don't overflow and its `//` and `%` round down rather than towards zero, so keep results in 64 bits and operands of `/` and `%` positive.

## Fuzzing

`fuzz.py` checks the JIT rather than timing it. It writes random numeric functions, runs each program with `-jit` and `-no-jit`, and compares output, errors, line numbers and tracebacks. It prints its seed, and `--seed` repeats a run. Programs that differ are kept, and their paths printed.

`fuzz.py --native` does the same for `loki-c -native`, against the interpreter: the result and, for errors, the first line, as native programs have no traceback.

When the JIT or `-native` learns something new, teach the generator (`G.e` for expressions, `G.block` for statements) to write it, and add fixed cases to `bench/tests/jit.loki` or `bench/tests/loki_c/native.loki`.

## Features

[features.md](features.md) shows which language features, examples and tests work in which implementation: the interpreter, the JIT, `loki-c` bundles, `loki-c -native` and `loki-tp`. It is also a regression test:

```sh
uv run --python 3.15 --no-project bench/features.py              # everything (some 5 minutes, mostly loki-tp builds); updates features.md
uv run --python 3.15 --no-project bench/features.py maps sort    # just these; writes nothing
uv run --python 3.15 --no-project bench/features.py --accept     # something got worse, and is meant to
```

Each run is compared with `features.md`. If something works less well than it says, or a probe or program is gone, the differences are printed, the file stays as it was, and the exit code is 1. Improvements are written to it, so commit it along with the change that made them. It needs `loki`, `loki`, `loki-c`, `loki-tp` and, for `loki-tp`, Odin on the PATH.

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
- Check with `if` and a return value, not with `print`: `-native` has no `print`, and would fail for that and not for the feature. For the same reason, use as few other features as you can.
- For output or an error, make the second line `// expect: exit=1 some text`: the exit code, and text that the output must contain.

**Examples and tests** are found by themselves, and their output is compared with the interpreter's. Those that can't run unattended are listed at the top of `features.py` with the reason, and are only compiled. Programs with a window run for a few seconds with SDL's dummy drivers: that shows that they start and keep going, not that they look right.
