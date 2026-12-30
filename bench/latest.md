# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: 2026-12-30
- Loki: 08c2f24 + uncommitted changes
- Previous: 08c2f24 (2026-12-30)
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 16 (interpreter: 3)

Times are the best round, without process startup. Each `prev` column shows the previous run's time and change (`~` within noise, negative is faster, positive is slower). All modes gave the same results.

| Workload | JIT ms | JIT prev | Bundle ms | Bundle prev | loki-tp ms | loki-tp prev | Interp ms | Interp prev | Noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| callables | 93.9 | 94.5 (~) | 93.8 | 96.1 (~) | 0.6 | 0.0 (~) | 95 | 95 (~) | 1.5 |
| crossing | 234.7 | 234.9 (~) | 236.5 | 234.5 (~) | 18.9 | 18.9 (~) | 605 | 683 (-11%) | 2.6 |
| errors_defer | 70.2 | 71.3 (~) | 68.5 | 69.6 (~) | 1.3 | 1.5 (~) | 70 | 72 (~) | 2.5 |
| fib | 28.2 | 27.1 (~) | 27.0 | 26.2 (~) | 15.2 | 15.1 (~) | 640 | 620 (+3%) | 1.5 |
| generators | 143.1 | 141.1 (~) | 141.9 | 140.9 (~) | 1.9 | 2.0 (~) | 144 | 142 (~) | 2.9 |
| interfaces | 116.1 | 120.0 (-3%) | 116.5 | 119.7 (~) | 0.9 | 0.0 (~) | 116 | 120 (-3%) | 1.9 |
| json_serde | 44.1 | 43.3 (~) | 45.4 | 45.3 (~) | 57.4 | 55.6 (~) | 48 | 43 (+12%) | 2.2 |
| loops | 23.8 | 23.5 (~) | 23.8 | 23.1 (~) | 11.4 | 11.4 (~) | 1009 | 986 (+2%) | 1.4 |
| mandel | 71.4 | 70.4 (~) | 72.1 | 70.9 (~) | 59.3 | 59.0 (~) | 2643 | 2672 (-1%) | 1.6 |
| maps | 58.3 | 55.6 (~) | 57.7 | 56.5 (~) | 40.2 | 37.6 (~) | 59 | 57 (~) | 2.3 |
| objects_churn | 216.9 | 210.8 (~) | 209.4 | 203.9 (~) | 10.6 | 10.3 (~) | 224 | 219 (+2%) | 7.0 |
| primes | 39.9 | 38.5 (~) | 39.1 | 40.0 (~) | 39.8 | 40.3 (~) | 596 | 597 (~) | 1.7 |
| queries | 47.1 | 46.7 (~) | 46.7 | 46.9 (~) | 30.1 | 28.3 (~) | 46 | 48 (-4%) | 2.9 |
| slices | 99.7 | 99.2 (~) | 99.6 | 99.4 (~) | 14.9 | 15.1 (~) | 101 | 98 (+3%) | 1.6 |
| sort_lambdas | 156.0 | 155.1 (~) | 155.8 | 154.3 (~) | 7.1 | 7.9 (~) | 154 | 154 (~) | 2.1 |
| strings_build | 41.1 | 40.1 (~) | 39.3 | 40.1 (~) | 41.5 | 45.2 (-8%) | 40 | 40 (~) | 1.8 |
| structs_pod | 141.8 | 149.7 (-5%) | 138.2 | 151.6 (-9%) | 0.0 | 0.0 (~) | 141 | 152 (-7%) | 3.7 |

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms | prev |
|---|--:|--:|
| `loki -jit` | 13.3 | 13.3 (~) |
| `loki -no-jit` | 13.6 | 13.4 (~) |
| `.fenrir` bundle | 17.0 | 17.4 (~) |
| `loki-tp` | 5.5 | 6.1 (~) |

## What the columns are

Every column runs the same `bench/workloads/<name>.loki`.

| Column | What runs | How it is run |
|---|---|---|
| JIT ms | The normal runner. The script is compiled to bytecode when it starts, and functions that only compute with numbers go on to machine code. The VM interprets the rest | `loki -jit fib.loki` (`-jit` is the default) |
| Bundle ms | The script in a `.fenrir` file, locked in the bastion. The same VM and JIT, so about the same time as JIT | `loki -bundle fib.loki`, then `loki fib.fenrir` |
| loki-tp ms | The script translated to Odin source and compiled by Odin with LLVM's optimiser, with no VM | `loki-tp -o fib.exe fib.loki`, then `fib.exe` |
| Interp ms | The normal runner with the JIT off: the VM interprets all of the bytecode | `loki -no-jit fib.loki` |

- **The time** is that of the whole process, in milliseconds, less that of an empty program run the same way (see Startup). Building the executables and bundles isn't counted. The JIT's compiling is, as it happens on every run.
- **... prev** is the previous run's time from `latest.md`, with the change: `(~)` within noise, negative is faster, positive is slower, `-` if new.
- **Noise ms** is how far apart the fastest runs were. Smaller differences than that mean nothing.
- **-** means that mode can't run the workload, or there was no previous run.
