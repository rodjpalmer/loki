# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: 2026-12-28
- Loki: 9c7bb02 + uncommitted changes
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 5 (Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs Python | Startup noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 274.1 | 319.8 | - | 863 | 1189 | 3.1x | - | 4.3x | 1.7 |
| fib | 28.6 | 26.9 | 49.8 | 630 | 540 | 22.0x | 1.7x | 18.9x | 4.5 |
| loops | 24.5 | 23.2 | 80.8 | 1007 | 1615 | 41.1x | 3.3x | 65.9x | 3.6 |
| mandel | 76.1 | 72.4 | 372.1 | 2614 | 2337 | 34.3x | 4.9x | 30.7x | 1.6 |
| primes | 41.5 | 44.0 | 56.3 | 676 | 767 | 16.3x | 1.4x | 18.5x | 1.8 |

`crossing` has no native time, because `loki-c -native` rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 9.9 |
| `loki-cli -no-jit` | 9.5 |
| `loki-c` bundle | 10.6 |
| `loki-c -native` | 5.8 |
| Python | 28.0 |
