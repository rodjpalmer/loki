# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: 2026-12-28
- Loki: 0c798e7
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 16 (interpreter: 3, Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast, so below 1x it is slower. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | loki-tp ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs loki-tp | JIT vs Python | Noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 725.4 | 724.8 | - | 59.5 | 2055 | 2871 | 2.8x | - | 0.1x | 4.0x | 12.7 |
| fib | 85.4 | 52.0 | 82.2 | 47.5 | 1954 | 1439 | 22.9x | 1.0x | 0.6x | 16.8x | 36.1 |
| loops | 75.2 | 73.8 | 73.2 | 36.7 | 3506 | 4596 | 46.6x | 1.0x | 0.5x | 61.1x | 1.1 |
| mandel | 71.4 | 70.7 | 70.5 | 59.6 | 2594 | 2163 | 36.3x | 1.0x | 0.8x | 30.3x | 1.2 |
| primes | 39.6 | 40.1 | 39.4 | 40.3 | 593 | 697 | 15.0x | 1.0x | 1.0x | 17.6x | 0.7 |

`crossing` has no time for `loki-c -native`, which rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 8.5 |
| `loki-cli -no-jit` | 9.0 |
| `loki-c` bundle | 8.8 |
| `loki-c -native` | 4.2 |
| `loki-tp` | 4.6 |
| Python | 21.6 |

## What the columns are

Every column runs the same `bench/workloads/<name>.loki`, except Python.

| Column | What runs | How it is run |
|---|---|---|
| JIT ms | The normal runner. The script is compiled to bytecode when it starts, and functions that only compute with numbers go on to machine code. The VM interprets the rest | `loki-cli -jit fib.loki` (`-jit` is the default) |
| Bundle ms | One executable with `loki-cli` and the script inside. The same VM and JIT, so about the same time as JIT | `loki-c -stub:loki-cli.exe fib.loki -o fib.exe`, then `fib.exe` |
| Native ms | Machine code made beforehand by the JIT's code generator, with no VM. Numbers only: it can't `print`, so the workload's `main()` is changed to return its result | `loki-c -native fib.loki -o fib.exe`, then `fib.exe` |
| loki-tp ms | The script translated to Odin source and compiled by Odin with LLVM's optimiser, with no VM | `loki-tp -o fib.exe fib.loki`, then `fib.exe` |
| Interpreter ms | The normal runner with the JIT off: the VM interprets all of the bytecode | `loki-cli -no-jit fib.loki` |
| Python ms | The same work written in Python, as a yardstick | `python fib.py` |

- **The time** is that of the whole process, in milliseconds, less that of an empty program run the same way (see Startup). Building the executables isn't counted. The JIT's compiling is, as it happens on every run.
- **JIT vs ...** is that column's time divided by the JIT's: above 1x the JIT is faster, below 1x slower.
- **Noise ms** is how far apart the fastest runs were. Smaller differences than that mean nothing.
- **-** means that it can't run the workload, or that the time is too close to the noise for a ratio.
