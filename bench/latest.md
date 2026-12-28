# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: 2026-12-28
- Loki: d82fda6
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 5 (Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs Python | Startup noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 235.7 | 236.6 | - | 663 | 941 | 2.8x | - | 4.0x | 1.9 |
| fib | 26.7 | 25.7 | 26.0 | 626 | 466 | 23.5x | 1.0x | 17.5x | 1.3 |
| loops | 23.5 | 23.3 | 23.5 | 1133 | 1496 | 48.1x | 1.0x | 63.5x | 1.6 |
| mandel | 71.3 | 70.6 | 70.4 | 2496 | 2128 | 35.0x | 1.0x | 29.9x | 1.7 |
| primes | 40.6 | 39.4 | 39.6 | 610 | 699 | 15.0x | 1.0x | 17.2x | 1.3 |

`crossing` has no native time, because `loki-c -native` rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 8.7 |
| `loki-cli -no-jit` | 9.8 |
| `loki-c` bundle | 10.1 |
| `loki-c -native` | 4.5 |
| Python | 22.2 |
