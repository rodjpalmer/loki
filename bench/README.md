# Benchmarks

Compares Loki's JIT, its interpreter and Python on the same programs. The last results are in [latest.md](latest.md).

Build the runners first (`build.bat` or `build.sh`), then from the repository root:

```sh
uv run --python 3.15 --no-project bench/run.py             # everything (about a minute); writes latest.md
uv run --python 3.15 --no-project bench/run.py fib mandel  # just these; writes nothing
uv run --python 3.15 --no-project bench/fuzz.py            # 30 s of JIT against interpreter on random programs
```

The scripts need only Python's standard library. The Python that runs `run.py` is also the one measured, so keep the version the same when comparing results over time. `--cli path` measures another `loki-cli`, for example an older build; `--rounds N` changes how often each program runs (default 5).

## Method

- **What is timed:** the whole process, from outside. The time of `workloads/empty` in the same mode is subtracted, so startup and loading the runner don't count. Compiling the workload does, but takes well under a millisecond.
- **Best of N:** other programs can only make a run slower, so the fastest run is the closest to the truth.
- **In turn:** each round runs every mode once, so a busy spell on the machine affects them all. Nothing runs in parallel.
- **Same answer:** all modes must print the same, or the run stops.
- **Noise:** "Startup noise" is how much the empty program varied (median minus best). When the JIT time isn't at least 5 times that, and at least 5 ms, no ratio is given: make the workload bigger.

Close other programs and use an `-o:speed` build (what the build scripts make). Ratios are more stable than times, and only compare times from the same machine.

## Workloads

| | |
|---|---|
| `fib` | recursion: calls between functions |
| `loops` | nested loops with integer arithmetic |
| `primes` | integer remainder and early exits |
| `mandel` | float arithmetic |
| `crossing` | an interpreted loop calling a small native function: the cost of crossing over |

These show the JIT at its best: only functions that just compute with numbers are compiled (see [JIT](../doc/JIT.md)), and a script that mostly handles strings, arrays or objects runs at interpreter speed.

To add one, put `name.loki` in `workloads/`, with a `main()` that prints its result, and a `name.py` that does the same work the same way (leave it out if there is no fair equivalent). It is picked up by itself. Aim for at least 30 ms with the JIT, and check with `loki-cli -dis:function bench/workloads/name.loki` that the functions you mean to measure are compiled. Python's integers don't overflow and its `//` and `%` round down rather than towards zero, so keep results in 64 bits and operands of `/` and `%` positive.

## Fuzzing

`fuzz.py` checks the JIT rather than timing it. It writes random numeric functions, runs each program with `-jit` and `-no-jit`, and compares output, errors, line numbers and tracebacks. It prints its seed, and `--seed` repeats a run. Programs that differ are kept, and their paths printed. When the JIT learns something new, teach the generator (`G.e` for expressions, `G.block` for statements) to write it, and add fixed cases to `tests/jit.loki`.
