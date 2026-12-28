# Benchmarks

Compares Loki's JIT, its interpreter, programs compiled by [`loki-c`](../doc/API/loki_c.md) and Python on the same workloads. The last results are in [latest.md](latest.md).

Build the runners and `loki-c` first (`build.bat` or `build.sh`), then from the repository root:

```sh
uv run --python 3.15 --no-project bench/run.py             # everything (about a minute); writes latest.md
uv run --python 3.15 --no-project bench/run.py fib mandel  # just these; writes nothing
uv run --python 3.15 --no-project bench/fuzz.py            # 30 s of JIT against interpreter on random programs
uv run --python 3.15 --no-project bench/fuzz.py --native   # the same for loki-c -native
```

The scripts need only Python's standard library. The Python that runs `run.py` is also the one measured, so keep the version the same when comparing results over time. `--cli path` and `--loki-c path` measure another build, for example an older one; without a `loki-c`, its columns are left out; `--rounds N` changes how often each program runs (default 5).

## Modes

| | |
|---|---|
| JIT | `loki-cli -jit`, the default |
| Interpreter | `loki-cli -no-jit` |
| Bundle | an executable from `loki-c`: the `loki-cli` being measured with the script inside. It uses the JIT, so it should match the JIT column |
| Native | an executable from `loki-c -native`: machine code only, no VM |
| Python | the `.py` twin |

`-native` programs can't print, so `run.py` gives it a copy of the workload with `void main() { print(X); }` turned into `int main() { return X; }`. The full result comes from an untimed `loki-c -native -run`, and the exit code of every timed run must match its low bits. A workload that `-native` rejects gets a `-`, with the reason below the table.

## Method

- **What is timed:** the whole process, from outside. The time of `workloads/empty` in the same mode is subtracted, so startup and loading the runner don't count. The JIT's compiling does, but takes well under a millisecond. `loki-c` compiles beforehand, untimed.
- **Best of N:** other programs can only make a run slower, so the fastest run is the closest to the truth.
- **In turn:** each round runs every mode once, so a busy spell on the machine affects them all. Nothing runs in parallel.
- **Same answer:** all modes must give the same result, or the run stops.
- **Noise:** "Startup noise" is how much the empty program varied (median minus best). A time that isn't at least 5 times that, and at least 5 ms, gets no ratio: make the workload bigger.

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

To add one, put `name.loki` in `workloads/`, with a `main()` written exactly as `void main() { print(X); }`, and a `name.py` that does the same work the same way (leave it out if there is no fair equivalent). It is picked up by itself. Aim for at least 30 ms with the JIT, and check with `loki-cli -dis:function bench/workloads/name.loki` that the functions you mean to measure are compiled. Python's integers don't overflow and its `//` and `%` round down rather than towards zero, so keep results in 64 bits and operands of `/` and `%` positive.

## Fuzzing

`fuzz.py` checks the JIT rather than timing it. It writes random numeric functions, runs each program with `-jit` and `-no-jit`, and compares output, errors, line numbers and tracebacks. It prints its seed, and `--seed` repeats a run. Programs that differ are kept, and their paths printed.

`fuzz.py --native` does the same for `loki-c -native`, against the interpreter: the result and, for errors, the first line, as native programs have no traceback. It adds the float functions that the JIT leaves to the VM.

When the JIT or `-native` learns something new, teach the generator (`G.e` for expressions, `G.block` for statements) to write it, and add fixed cases to `tests/jit.loki` or `tests/loki_c/native.loki`.
