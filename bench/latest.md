# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: 2026-12-28
- Loki: 7b4f68d + uncommitted changes
- Python: 3.15.3
- CPU: AMD RYZEN AI MAX+ 395 w/ Radeon 8060S
- OS: Windows 11
- Rounds: 5 (Python: 2)

Times are the best round, without process startup. All modes printed the same results.

| Workload | JIT ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs Python | Startup noise ms |
|---|--:|--:|--:|--:|--:|--:|
| crossing | 544.1 | 1357 | 2139 | 2.5x | 3.9x | 1.6 |
| fib | 49.7 | 1323 | 1000 | 26.6x | 20.1x | 1.5 |
| loops | 51.6 | 2102 | 3150 | 40.8x | 61.1x | 1.5 |
| mandel | 37.0 | 1058 | 1142 | 28.6x | 30.9x | 3.2 |
| primes | 52.3 | 831 | 914 | 15.9x | 17.5x | 3.5 |
