# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: 2026-12-28
- Loki: e31ecf5
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 16 (interpreter: 3, Python: 2)

Times are the best round, without process startup. "Nx" means the JIT is N times as fast, so below 1x it is slower. All modes gave the same results.

| Workload | JIT ms | Bundle ms | Native ms | loki-tp ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs loki-tp | JIT vs Python | Noise ms |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| crossing | 231.6 | 231.7 | - | 18.7 | 626 | 913 | 2.7x | - | 0.1x | 3.9x | 1.1 |
| fib | 26.8 | 26.6 | 25.9 | 14.2 | 623 | 465 | 23.3x | 1.0x | 0.5x | 17.4x | 1.3 |
| loops | 23.7 | 23.0 | 23.0 | 11.8 | 1102 | 1493 | 46.6x | 1.0x | 0.5x | 63.1x | 0.9 |
| mandel | 70.6 | 69.9 | 70.1 | 59.8 | 2640 | 2136 | 37.4x | 1.0x | 0.8x | 30.2x | 1.3 |
| primes | 39.9 | 39.8 | 39.6 | 40.0 | 607 | 696 | 15.2x | 1.0x | 1.0x | 17.4x | 1.0 |

`crossing` has no time for `loki-c -native`, which rejects it: loki-c: native backend: function 'crossing' uses non-scalar constant (Str) — omit -native to build a full-Loki standalone binary

## Startup

The empty program: starting the process, loading and exiting. Already subtracted above.

| Mode | ms |
|---|--:|
| `loki-cli -jit` | 8.7 |
| `loki-cli -no-jit` | 9.8 |
| `loki-c` bundle | 9.1 |
| `loki-c -native` | 4.2 |
| `loki-tp` | 5.4 |
| Python | 21.7 |
