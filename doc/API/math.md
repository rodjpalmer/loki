# API — `loki:math`

Procedural OpenSimplex2 noise, easing curves, and a deterministic, serializable per-instance PRNG. Built into every VM; zero extra DLLs; thread-safe. Source of truth: [`loki/math_mod.odin`](../../loki/math_mod.odin).

```c
import "loki:math";
```

## Noise

| Signature | Notes |
|---|---|
| `float noise2(float x, float y, int seed)` | 2D OpenSimplex2 noise (approx. `-1..1`) |
| `float noise3(float x, float y, float z, int seed)` | 3D OpenSimplex2 noise |
| `float noise4(float x, float y, float z, float w, int seed)` | 4D OpenSimplex2 noise |
| `float fbm2(float x, float y, int octaves, float lacunarity, float gain, int seed)` | 2D fractal Brownian motion (1..16 octaves) |
| `float fbm3(float x, float y, float z, int octaves, float lacunarity, float gain, int seed)` | 3D fractal Brownian motion (1..16 octaves) |

## Easing

| Signature | Notes |
|---|---|
| `float ease(Ease curve, float t)` | Evaluates an easing curve for `t` in `0..1` |

`enum Ease`: `Linear`, `QuadIn`/`Out`/`InOut`, `CubicIn`/`Out`/`InOut`, `QuartIn`/`Out`/`InOut`, `QuintIn`/`Out`/`InOut`, `SineIn`/`Out`/`InOut`, `CircIn`/`Out`/`InOut`, `ExpoIn`/`Out`/`InOut`, `ElasticIn`/`Out`/`InOut`, `BackIn`/`Out`/`InOut`, `BounceIn`/`Out`/`InOut`.

## Seedable `math.Rng`

A deterministic SplitMix64 generator stored inside a plain `class` (`int state`), so it can be serialized with `loki:json`/`loki:pack` or passed to `spawn` workers without global state.

| Signature | Notes |
|---|---|
| `Rng rng(int seed)` | Creates a seeded generator |
| `int next_u63()` | Non-negative 63-bit random integer |
| `float next_float()` | Uniform float in `[0, 1)` |
| `int next_int(int lo, int hi)` | Inclusive random integer in `[lo, hi]` |
| `bool next_bool()` | Fair coin flip |
