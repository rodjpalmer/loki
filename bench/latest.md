# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: 2026-12-28
- Loki: c6b3e69
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 16 (interpreter: 3, Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast, so below 1x it is slower. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | loki-tp ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs loki-tp | JIT vs Python | Noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 234.1 | 233.7 | - | 18.8 | 658 | 925 | 2.8x | - | 0.1x | 4.0x | 3.5 |
| fib | 26.7 | 25.7 | 26.7 | 15.0 | 622 | 464 | 23.3x | 1.0x | 0.6x | 17.4x | 2.5 |
| loops | 23.8 | 23.6 | 23.8 | 11.7 | 1131 | 1488 | 47.5x | 1.0x | 0.5x | 62.5x | 1.6 |
| mandel | 70.1 | 70.3 | 70.2 | 58.9 | 2599 | 2138 | 37.1x | 1.0x | 0.8x | 30.5x | 1.5 |
| primes | 38.6 | 39.3 | 39.7 | 39.8 | 594 | 700 | 15.4x | 1.0x | 1.0x | 18.1x | 1.1 |

`crossing` has no time for `loki-c -native`, which rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 8.8 |
| `loki-cli -no-jit` | 9.8 |
| `loki-c` bundle | 9.0 |
| `loki-c -native` | 3.6 |
| `loki-tp` | 4.8 |
| Python | 21.9 |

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
