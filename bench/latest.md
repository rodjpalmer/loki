# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: 2026-12-30
- Loki: ed0413f + uncommitted changes
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 16 (interpreter: 3, Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast, so below 1x it is slower. All modes gave the same results.

| Workload | JIT ms | Bundle ms | loki-tp ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs loki-tp | JIT vs Python | Noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 236.2 | 233.4 | 18.4 | 589 | 925 | 2.5x | 0.1x | 3.9x | 1.8 |
| fib | 27.4 | 26.4 | 15.1 | 631 | 464 | 23.1x | 0.6x | 17.0x | 1.5 |
| loops | 23.9 | 23.3 | 11.1 | 1098 | 1512 | 45.9x | 0.5x | 63.3x | 1.6 |
| mandel | 70.1 | 71.2 | 59.1 | 2494 | 2140 | 35.6x | 0.8x | 30.5x | 1.1 |
| primes | 39.7 | 39.7 | 39.9 | 592 | 695 | 14.9x | 1.0x | 17.5x | 0.6 |

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki -jit` | 11.7 |
| `loki -no-jit` | 11.8 |
| `.fenrir` bundle | 14.6 |
| `loki-tp` | 5.5 |
| Python | 22.7 |

## What the columns are

Every column runs the same `bench/workloads/<name>.loki`, except Python.

| Column | What runs | How it is run |
|---|---|---|
| JIT ms | The normal runner. The script is compiled to bytecode when it starts, and functions that only compute with numbers go on to machine code. The VM interprets the rest | `loki -jit fib.loki` (`-jit` is the default) |
| Bundle ms | The script in a `.fenrir` file, locked in the bastion. The same VM and JIT, so about the same time as JIT | `loki -bundle fib.loki`, then `loki fib.fenrir` |
| loki-tp ms | The script translated to Odin source and compiled by Odin with LLVM's optimiser, with no VM | `loki-tp -o fib.exe fib.loki`, then `fib.exe` |
| Interpreter ms | The normal runner with the JIT off: the VM interprets all of the bytecode | `loki -no-jit fib.loki` |
| Python ms | The same work written in Python, as a yardstick | `python fib.py` |

- **The time** is that of the whole process, in milliseconds, less that of an empty program run the same way (see Startup). Building the executables and bundles isn't counted. The JIT's compiling is, as it happens on every run.
- **JIT vs ...** is that column's time divided by the JIT's: above 1x the JIT is faster, below 1x slower.
- **Noise ms** is how far apart the fastest runs were. Smaller differences than that mean nothing.
- **-** means that it can't run the workload, or that the time is too close to the noise for a ratio.
