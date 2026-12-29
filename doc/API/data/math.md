# API — `loki:math`

Procedural OpenSimplex2 & Worley/Voronoi noise (including fractals, domain warping, seamless tileable noise, and native `f32[]` grid generation), easing curves, angles and smoothing, and a deterministic, serializable per-instance PRNG. Built into every VM; zero extra DLLs; thread-safe. Source of truth: [`loki/math_mod.odin`](../../../loki/math_mod.odin).

```c
import "loki:math";
```

## Core & Fractal Noise

| Signature | Notes |
|---|---|
| `float noise1(float x, int seed = 0)` | 1D OpenSimplex2 noise (`-1..1`) |
| `float noise2(float x, float y, int seed = 0)` | 2D OpenSimplex2 noise (`-1..1`) |
| `float noise3(float x, float y, float z, int seed = 0)` | 3D OpenSimplex2 noise (`-1..1`) |
| `float noise4(float x, float y, float z, float w, int seed = 0)` | 4D OpenSimplex2 noise (`-1..1`) |
| `float noise2_01(float x, float y, int seed = 0)` | 2D OpenSimplex2 remapped & clamped to `0..1` |
| `float noise3_01(float x, float y, float z, int seed = 0)` | 3D OpenSimplex2 remapped & clamped to `0..1` |
| `float fbm2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 2D fractal Brownian motion (1..16 octaves) |
| `float fbm3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 3D fractal Brownian motion (1..16 octaves) |
| `float ridged2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 2D ridged multifractal (`0..1`, mountains/lightning/canyons) |
| `float ridged3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 3D ridged multifractal (`0..1`) |
| `float billow2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 2D billow / turbulence (`|noise|` fBM in `0..1`, clouds/hills) |
| `float billow3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 3D billow / turbulence (`0..1`) |
| `float warp2(float x, float y, float strength = 1.0, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 2D domain-warped fBM (organic biomes/liquid/clouds) |
| `float warp3(float x, float y, float z, float strength = 1.0, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | 3D domain-warped fBM |

## Cellular / Worley / Voronoi Noise

| Signature | Notes |
|---|---|
| `float worley2(float x, float y, float jitter = 1.0, WorleyMetric metric = .Euclidean, WorleyReturn mode = .F1, int seed = 0)` | 2D Worley/Voronoi noise |
| `WorleySample worley2_sample(float x, float y, float jitter = 1.0, WorleyMetric metric = .Euclidean, int seed = 0)` | Returns `{ f1, f2, edge, cell_id, cell_value }` in one pass |
| `float worley3(float x, float y, float z, float jitter = 1.0, WorleyMetric metric = .Euclidean, WorleyReturn mode = .F1, int seed = 0)` | 3D Worley/Voronoi noise |

- `enum WorleyMetric`: `Euclidean`, `Manhattan`, `Chebyshev`
- `enum WorleyReturn`: `F1`, `F2`, `F2MinusF1`, `CellValue`
- `struct WorleySample`: value `struct` with `float f1`, `float f2`, `float edge` (`f2 - f1`), `int cell_id`, `float cell_value` (`[0, 1)`).

## Seamless Tileable Noise & Native 2D Grid Generator

| Signature | Notes |
|---|---|
| `float tileable_noise2(float x, float y, float period_x, float period_y, int seed = 0)` | Seamless 2D noise mapped onto a 4D torus (wraps every `period_x` / `period_y`) |
| `float tileable_fbm2(float x, float y, float period_x, float period_y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0)` | Seamless 2D fBM (exact periodicity for any lacunarity) |
| `f32[] noise_grid2(int width, int height, float scale = 0.05, NoiseKind kind = .Fbm, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, float offset_x = 0.0, float offset_y = 0.0, int seed = 0)` | Native row-major heightmap/texture generator returning a contiguous packed `f32[]` (`binary(grid)` is `width * height * 4` bytes) |

`enum NoiseKind`: `Simplex`, `Fbm`, `Ridged`, `Billow`, `Warp`, `WorleyF1`, `WorleyEdge`, `WorleyCell`, `TileableFbm`.

## Easing

| Signature | Notes |
|---|---|
| `float ease(Ease curve, float t)` | Evaluates an easing curve for `t` in `0..1` |

`enum Ease`: `Linear`, `QuadIn`/`Out`/`InOut`, `CubicIn`/`Out`/`InOut`, `QuartIn`/`Out`/`InOut`, `QuintIn`/`Out`/`InOut`, `SineIn`/`Out`/`InOut`, `CircIn`/`Out`/`InOut`, `ExpoIn`/`Out`/`InOut`, `ElasticIn`/`Out`/`InOut`, `BackIn`/`Out`/`InOut`, `BounceIn`/`Out`/`InOut`.

## Angles

In radians, and always the short way round: 350° and 10° are 20° apart.

| Signature | Notes |
|---|---|
| `float radians(float deg)`, `float degrees(float rad)` | |
| `float wrap_angle(float a)` | the same angle from `-PI` up to `PI` |
| `float angle_diff(float from_angle, float to_angle)` | how far to turn, `-PI` up to `PI` |
| `float lerp_angle(float a, float b, float t)` | |
| `float move_toward_angle(float cur, float target, float max_delta)` | `move_toward` for angles |

`lerp`, `remap`, `wrap`, `clamp` and `move_toward` need no import: see [numbers](../runtime/core.md#numbers).

## Smoothing

| Signature | Notes |
|---|---|
| `float inverse_lerp(float a, float b, float x)` | the `t` for which `lerp(a, b, t)` is `x`; 0 if `a == b` |
| `float smoothstep(float lo, float hi, float x)` | 0 below `lo`, 1 above `hi`, and an S-curve between |
| `float damp(float cur, float target, float rate, float dt)` | goes after a target: quickly at first, and the same at any frame rate. After `1 / rate` seconds it is about two thirds of the way |
| `float damp_angle(float cur, float target, float rate, float dt)` | |

Use `damp` for cameras, dials and steering in place of `x += (target - x) * 0.1`, which is faster at 144 frames a second than at 60.

## Seedable `math.Rng`

A deterministic SplitMix64 generator stored inside a plain `class` (`int state`), so it can be serialized with `loki:json`/`loki:pack` or passed to `spawn` workers without global state.

| Signature | Notes |
|---|---|
| `Rng rng(int seed)` | Creates a seeded generator |
| `int next_u63()` | Non-negative 63-bit random integer |
| `float next_float()` | Uniform float in `[0, 1)` |
| `int next_int(int lo, int hi)` | Inclusive random integer in `[lo, hi]` |
| `bool next_bool()` | Fair coin flip |
| `float next_range(float lo, float hi)` | Uniform float in `[lo, hi)` |
| `float next_gaussian(float mean = 0.0, float stddev = 1.0)` | Normal distribution (Box-Muller) |
