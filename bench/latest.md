# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: 2026-12-28
- Loki: 8eb84c7 + uncommitted changes
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 5 (Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs Python | Startup noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 304.9 | 308.0 | - | 692 | 1238 | 2.3x | - | 4.1x | 2.0 |
| fib | 33.3 | 34.5 | 59.5 | 877 | 607 | 26.4x | 1.8x | 18.3x | 4.8 |
| loops | 22.5 | 34.9 | 112.5 | 1334 | 2268 | 59.2x | 5.0x | 100.7x | 4.0 |
| mandel | 103.3 | 85.9 | 467.5 | 2707 | 3053 | 26.2x | 4.5x | 29.6x | 3.2 |
| primes | 40.9 | 42.1 | 53.5 | 669 | 719 | 16.4x | 1.3x | 17.6x | 4.0 |

`crossing` has no native time, because `loki-c -native` rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 10.7 |
| `loki-cli -no-jit` | 11.0 |
| `loki-c` bundle | 12.5 |
| `loki-c -native` | 5.7 |
| Python | 25.5 |
