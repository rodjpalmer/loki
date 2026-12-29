package loki

import "core:math"
import "core:math/ease"
import "core:math/noise"

// ---------------------------------------------------------------------------
// loki:math - procedural noise, easing curves, angles, smoothing, and deterministic seedable RNG
// ---------------------------------------------------------------------------

MATH_MODULE :: `
// loki:math - procedural OpenSimplex2 & Worley noise, easing curves, and seedable RNG.
//
//     import "loki:math";
//     float h = math.fbm2(x * 0.05, y * 0.05, 4, 2.0, 0.5, 42);
//     float m = math.ridged2(x * 0.03, y * 0.03, 5, 2.0, 0.5, 42);
//     float c = math.worley2(x * 0.1, y * 0.1, 1.0, .Euclidean, .F2MinusF1, 42);
//     f32[] grid = math.noise_grid2(128, 128, 0.05, .Ridged, 5, 2.0, 0.5, 0.0, 0.0, 42);
//     float t = math.ease(.QuadInOut, progress);
//     heading = math.lerp_angle(heading, wanted, 0.1);
//     math.Rng r = math.rng(12345);
//     int roll = r.next_int(1, 6);

enum Ease {
    Linear,
    QuadIn,    QuadOut,    QuadInOut,
    CubicIn,   CubicOut,   CubicInOut,
    QuartIn,   QuartOut,   QuartInOut,
    QuintIn,   QuintOut,   QuintInOut,
    SineIn,    SineOut,    SineInOut,
    CircIn,    CircOut,    CircInOut,
    ExpoIn,    ExpoOut,    ExpoInOut,
    ElasticIn, ElasticOut, ElasticInOut,
    BackIn,    BackOut,    BackInOut,
    BounceIn,  BounceOut,  BounceInOut,
}

enum WorleyMetric {
    Euclidean,
    Manhattan,
    Chebyshev,
}

enum WorleyReturn {
    F1,
    F2,
    F2MinusF1,
    CellValue,
}

enum NoiseKind {
    Simplex,
    Fbm,
    Ridged,
    Billow,
    Warp,
    WorleyF1,
    WorleyEdge,
    WorleyCell,
    TileableFbm,
}

struct WorleySample {
    float f1;
    float f2;
    float edge;
    int   cell_id;
    float cell_value;
}

// Deterministic per-instance PRNG (SplitMix64): safe to serialize or pass to workers.
class Rng {
    int state;

    int   next_u63()                              { return rng_next_u63(this); }
    float next_float()                            { return rng_next_float(this); }
    int   next_int(int lo, int hi)                { return rng_next_int(this, lo, hi); }
    bool  next_bool()                             { return (rng_next_u63(this) & 1) == 1; }
    float next_range(float lo, float hi)          { return lo + rng_next_float(this) * (hi - lo); }
    float next_gaussian(float mean = 0.0, float stddev = 1.0) { return rng_next_gaussian(this, mean, stddev); }
}

Rng rng(int seed) { return Rng{.state = seed}; }

extern float ease(Ease curve, float t);

// Angles in radians, the short way round: 350 and 10 degrees are 20 apart.
float radians(float deg) { return deg * (PI / 180.0); }
float degrees(float rad) { return rad * (180.0 / PI); }
float wrap_angle(float a) { return wrap(a + PI, 0.0, TAU) - PI; }                              // -PI up to PI
float angle_diff(float from_angle, float to_angle) { return wrap_angle(to_angle - from_angle); } // the turn between them
float lerp_angle(float a, float b, float t) { return a + wrap_angle(b - a) * t; }
float move_toward_angle(float cur, float target, float max_delta) {
    return cur + clamp(wrap_angle(target - cur), -max_delta, max_delta);
}

// Smoothing
float inverse_lerp(float a, float b, float x) { return a == b ? 0.0 : (x - a) / (b - a); }       // the t of lerp(a, b, t) == x
float smoothstep(float lo, float hi, float x) {
    if (lo == hi) return x < lo ? 0.0 : 1.0;
    float t = clamp((x - lo) / (hi - lo), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}
// Goes after a target, quickly at first, and the same at any frame rate.
// rate: how fast; after 1 / rate seconds, about two thirds of the way.
float damp(float cur, float target, float rate, float dt) { return target + (cur - target) * exp(-rate * dt); }
float damp_angle(float cur, float target, float rate, float dt) { return cur + wrap_angle(target - cur) * (1.0 - exp(-rate * dt)); }

// Core OpenSimplex2 noise (-1..1, plus 0..1 helpers)
extern float noise1(float x, int seed = 0);
extern float noise2(float x, float y, int seed = 0);
extern float noise3(float x, float y, float z, int seed = 0);
extern float noise4(float x, float y, float z, float w, int seed = 0);
extern float noise2_01(float x, float y, int seed = 0);
extern float noise3_01(float x, float y, float z, int seed = 0);

// Fractal noise (fBM, ridged multifractal, billow/turbulence, domain warping)
extern float fbm2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float fbm3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float ridged2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float ridged3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float billow2(float x, float y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float billow3(float x, float y, float z, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float warp2(float x, float y, float strength = 1.0, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);
extern float warp3(float x, float y, float z, float strength = 1.0, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);

// Cellular / Worley / Voronoi noise
extern float        worley2(float x, float y, float jitter = 1.0, WorleyMetric metric = .Euclidean, WorleyReturn mode = .F1, int seed = 0);
extern WorleySample worley2_sample(float x, float y, float jitter = 1.0, WorleyMetric metric = .Euclidean, int seed = 0);
extern float        worley3(float x, float y, float z, float jitter = 1.0, WorleyMetric metric = .Euclidean, WorleyReturn mode = .F1, int seed = 0);

// Seamless tileable 2D noise (mapped onto a 4D torus)
extern float tileable_noise2(float x, float y, float period_x, float period_y, int seed = 0);
extern float tileable_fbm2(float x, float y, float period_x, float period_y, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, int seed = 0);

// Fast native 2D heightmap/texture grid generator returning a packed f32[] slice (row-major: y * width + x)
extern f32[] noise_grid2(int width, int height, float scale = 0.05, NoiseKind kind = .Fbm, int octaves = 4, float lacunarity = 2.0, float gain = 0.5, float offset_x = 0.0, float offset_y = 0.0, int seed = 0);

extern int   rng_next_u63(Rng r);
extern float rng_next_float(Rng r);
extern int   rng_next_int(Rng r, int lo, int hi);
extern float rng_next_gaussian(Rng r, float mean, float stddev);
`

@(private="file")
splitmix64_next :: #force_inline proc(state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

@(private="file")
u64_to_unit :: #force_inline proc(v: u64) -> f64 {
	return f64(v >> 11) * (1.0 / f64(u64(1) << 53))
}

@(private="file")
cell_hash2 :: #force_inline proc(cx, cy, seed: i64) -> u64 {
	s := u64(seed) ~ (u64(cx) * 0x9e3779b97f4a7c15) ~ (u64(cy) * 0xbf58476d1ce4e5b9)
	return splitmix64_next(&s)
}

@(private="file")
cell_hash3 :: #force_inline proc(cx, cy, cz, seed: i64) -> u64 {
	s := u64(seed) ~ (u64(cx) * 0x9e3779b97f4a7c15) ~ (u64(cy) * 0xbf58476d1ce4e5b9) ~ (u64(cz) * 0x94d049bb133111eb)
	return splitmix64_next(&s)
}

@(private="file")
eval_fbm2 :: proc(x, y: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm: f64 = 0, 1, 1, 0
	for i in 0 ..< oct {
		sum += amp * f64(noise.noise_2d(seed + i64(i) * 1013, {x * freq, y * freq}))
		norm += amp
		amp *= g
		freq *= l
	}
	return sum / norm if norm > 0 else 0
}

@(private="file")
eval_fbm3 :: proc(x, y, z: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm: f64 = 0, 1, 1, 0
	for i in 0 ..< oct {
		sum += amp * f64(noise.noise_3d_improve_xy(seed + i64(i) * 1013, {x * freq, y * freq, z * freq}))
		norm += amp
		amp *= g
		freq *= l
	}
	return sum / norm if norm > 0 else 0
}

@(private="file")
eval_ridged2 :: proc(x, y: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm, weight: f64 = 0, 1, 1, 0, 1
	for i in 0 ..< oct {
		n := 1.0 - abs(f64(noise.noise_2d(seed + i64(i) * 1013, {x * freq, y * freq})))
		n = clamp(n, 0.0, 1.0)
		n = n * n * weight
		weight = clamp(n * 2.0, 0.0, 1.0)
		sum += n * amp
		norm += amp
		amp *= g
		freq *= l
	}
	return clamp(sum / norm, 0.0, 1.0) if norm > 0 else 0
}

@(private="file")
eval_ridged3 :: proc(x, y, z: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm, weight: f64 = 0, 1, 1, 0, 1
	for i in 0 ..< oct {
		n := 1.0 - abs(f64(noise.noise_3d_improve_xy(seed + i64(i) * 1013, {x * freq, y * freq, z * freq})))
		n = clamp(n, 0.0, 1.0)
		n = n * n * weight
		weight = clamp(n * 2.0, 0.0, 1.0)
		sum += n * amp
		norm += amp
		amp *= g
		freq *= l
	}
	return clamp(sum / norm, 0.0, 1.0) if norm > 0 else 0
}

@(private="file")
eval_billow2 :: proc(x, y: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm: f64 = 0, 1, 1, 0
	for i in 0 ..< oct {
		sum += amp * abs(f64(noise.noise_2d(seed + i64(i) * 1013, {x * freq, y * freq})))
		norm += amp
		amp *= g
		freq *= l
	}
	return clamp(sum / norm, 0.0, 1.0) if norm > 0 else 0
}

@(private="file")
eval_billow3 :: proc(x, y, z: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	sum, amp, freq, norm: f64 = 0, 1, 1, 0
	for i in 0 ..< oct {
		sum += amp * abs(f64(noise.noise_3d_improve_xy(seed + i64(i) * 1013, {x * freq, y * freq, z * freq})))
		norm += amp
		amp *= g
		freq *= l
	}
	return clamp(sum / norm, 0.0, 1.0) if norm > 0 else 0
}

@(private="file")
eval_warp2 :: proc(x, y, strength: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	qx := eval_fbm2(x + 5.2, y + 1.3, octaves, lac, gain, seed + 17)
	qy := eval_fbm2(x + 1.7, y + 9.2, octaves, lac, gain, seed + 31)
	return eval_fbm2(x + strength * qx, y + strength * qy, octaves, lac, gain, seed)
}

@(private="file")
eval_warp3 :: proc(x, y, z, strength: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	qx := eval_fbm3(x + 5.2, y + 1.3, z + 2.8, octaves, lac, gain, seed + 17)
	qy := eval_fbm3(x + 1.7, y + 9.2, z + 4.1, octaves, lac, gain, seed + 31)
	qz := eval_fbm3(x + 8.3, y + 2.8, z + 6.7, octaves, lac, gain, seed + 47)
	return eval_fbm3(x + strength * qx, y + strength * qy, z + strength * qz, octaves, lac, gain, seed)
}

@(private="file")
Worley_Result :: struct {
	f1, f2, edge: f64,
	cell_id:      i64,
	cell_value:   f64,
}

@(private="file")
eval_worley2 :: proc(x, y, jitter: f64, metric: int, seed: i64) -> Worley_Result {
	j := clamp(jitter, 0.0, 1.0)
	base := 0.5 * (1.0 - j)
	ix := i64(math.floor(x))
	iy := i64(math.floor(y))

	f1: f64 = 1e30
	f2: f64 = 1e30
	best_hash: u64 = 0

	for dy in i64(-1) ..= i64(1) {
		for dx in i64(-1) ..= i64(1) {
			cx := ix + dx
			cy := iy + dy
			h := cell_hash2(cx, cy, seed)
			s := h
			rx := u64_to_unit(splitmix64_next(&s))
			ry := u64_to_unit(splitmix64_next(&s))
			px := f64(cx) + base + j * rx
			py := f64(cy) + base + j * ry
			ddx := px - x
			ddy := py - y
			dist: f64
			switch metric {
			case 1: dist = abs(ddx) + abs(ddy)             // Manhattan
			case 2: dist = max(abs(ddx), abs(ddy))         // Chebyshev
			case:   dist = ddx * ddx + ddy * ddy           // Euclidean squared (sqrt after loop)
			}
			if dist < f1 {
				f2 = f1
				f1 = dist
				best_hash = h
			} else if dist < f2 {
				f2 = dist
			}
		}
	}
	if metric == 0 {
		f1 = math.sqrt(f1)
		f2 = math.sqrt(f2)
	}
	return Worley_Result{
		f1         = f1,
		f2         = f2,
		edge       = f2 - f1,
		cell_id    = transmute(i64)best_hash,
		cell_value = u64_to_unit(best_hash),
	}
}

@(private="file")
eval_worley3 :: proc(x, y, z, jitter: f64, metric: int, seed: i64) -> Worley_Result {
	j := clamp(jitter, 0.0, 1.0)
	base := 0.5 * (1.0 - j)
	ix := i64(math.floor(x))
	iy := i64(math.floor(y))
	iz := i64(math.floor(z))

	f1: f64 = 1e30
	f2: f64 = 1e30
	best_hash: u64 = 0

	for dz in i64(-1) ..= i64(1) {
		for dy in i64(-1) ..= i64(1) {
			for dx in i64(-1) ..= i64(1) {
				cx := ix + dx
				cy := iy + dy
				cz := iz + dz
				h := cell_hash3(cx, cy, cz, seed)
				s := h
				rx := u64_to_unit(splitmix64_next(&s))
				ry := u64_to_unit(splitmix64_next(&s))
				rz := u64_to_unit(splitmix64_next(&s))
				px := f64(cx) + base + j * rx
				py := f64(cy) + base + j * ry
				pz := f64(cz) + base + j * rz
				ddx := px - x
				ddy := py - y
				ddz := pz - z
				dist: f64
				switch metric {
				case 1: dist = abs(ddx) + abs(ddy) + abs(ddz)
				case 2: dist = max(abs(ddx), max(abs(ddy), abs(ddz)))
				case:   dist = ddx * ddx + ddy * ddy + ddz * ddz
				}
				if dist < f1 {
					f2 = f1
					f1 = dist
					best_hash = h
				} else if dist < f2 {
					f2 = dist
				}
			}
		}
	}
	if metric == 0 {
		f1 = math.sqrt(f1)
		f2 = math.sqrt(f2)
	}
	return Worley_Result{
		f1         = f1,
		f2         = f2,
		edge       = f2 - f1,
		cell_id    = transmute(i64)best_hash,
		cell_value = u64_to_unit(best_hash),
	}
}

@(private="file")
worley_pick :: #force_inline proc(r: Worley_Result, mode: int) -> f64 {
	switch mode {
	case 1: return r.f2
	case 2: return r.edge
	case 3: return r.cell_value
	case:   return r.f1
	}
}

@(private="file")
eval_tileable_noise2 :: proc(x, y, px, py: f64, seed: i64) -> f64 {
	per_x := px if px > 0 else 1.0
	per_y := py if py > 0 else 1.0
	ax := math.TAU * (x / per_x)
	ay := math.TAU * (y / per_y)
	rx := per_x / math.TAU
	ry := per_y / math.TAU
	return f64(noise.noise_4d_improve_xyz_improve_xy(seed, {
		math.cos(ax) * rx,
		math.sin(ax) * rx,
		math.cos(ay) * ry,
		math.sin(ay) * ry,
	}))
}

@(private="file")
eval_tileable_fbm2 :: proc(x, y, px, py: f64, octaves: int, lac, gain: f64, seed: i64) -> f64 {
	per_x := px if px > 0 else 1.0
	per_y := py if py > 0 else 1.0
	oct := clamp(octaves, 1, 16)
	l := lac if lac > 0 else 2.0
	g := gain if gain > 0 else 0.5
	ax := math.TAU * (x / per_x)
	ay := math.TAU * (y / per_y)
	cx, sx := math.cos(ax), math.sin(ax)
	cy, sy := math.cos(ay), math.sin(ay)
	rx := per_x / math.TAU
	ry := per_y / math.TAU
	sum, amp, freq, norm: f64 = 0, 1, 1, 0
	for i in 0 ..< oct {
		rxf := rx * freq
		ryf := ry * freq
		sum += amp * f64(noise.noise_4d_improve_xyz_improve_xy(seed + i64(i) * 1013, {
			cx * rxf, sx * rxf, cy * ryf, sy * ryf,
		}))
		norm += amp
		amp *= g
		freq *= l
	}
	return sum / norm if norm > 0 else 0
}

@(private="file")
rng_step :: proc(r: Value) -> u64 {
	sf, ok := struct_field(r, "state")
	st := transmute(u64)(sf.i if ok else i64(0))
	v := splitmix64_next(&st)
	struct_set(r, "state", val_int(transmute(i64)st))
	return v
}

@(private)
register_math :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:math", MATH_MODULE)

	vm_bind(vm, "math.ease", proc(vm: ^VM, a: []Value) -> Value {
		idx := clamp(int(a[0].i), 0, int(ease.Ease.Bounce_In_Out))
		return val_float(ease.ease(ease.Ease(idx), a[1].f))
	})
	vm_bind(vm, "math.noise1", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_2d(a[1].i, {a[0].f, 0.0})))
	})
	vm_bind(vm, "math.noise2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_2d(a[2].i, {a[0].f, a[1].f})))
	})
	vm_bind(vm, "math.noise3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_3d_improve_xy(a[3].i, {a[0].f, a[1].f, a[2].f})))
	})
	vm_bind(vm, "math.noise4", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_4d_improve_xyz_improve_xy(a[4].i, {a[0].f, a[1].f, a[2].f, a[3].f})))
	})
	vm_bind(vm, "math.noise2_01", proc(vm: ^VM, a: []Value) -> Value {
		v := f64(noise.noise_2d(a[2].i, {a[0].f, a[1].f})) * 0.5 + 0.5
		return val_float(clamp(v, 0.0, 1.0))
	})
	vm_bind(vm, "math.noise3_01", proc(vm: ^VM, a: []Value) -> Value {
		v := f64(noise.noise_3d_improve_xy(a[3].i, {a[0].f, a[1].f, a[2].f})) * 0.5 + 0.5
		return val_float(clamp(v, 0.0, 1.0))
	})
	vm_bind(vm, "math.fbm2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_fbm2(a[0].f, a[1].f, int(a[2].i), a[3].f, a[4].f, a[5].i))
	})
	vm_bind(vm, "math.fbm3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_fbm3(a[0].f, a[1].f, a[2].f, int(a[3].i), a[4].f, a[5].f, a[6].i))
	})
	vm_bind(vm, "math.ridged2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_ridged2(a[0].f, a[1].f, int(a[2].i), a[3].f, a[4].f, a[5].i))
	})
	vm_bind(vm, "math.ridged3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_ridged3(a[0].f, a[1].f, a[2].f, int(a[3].i), a[4].f, a[5].f, a[6].i))
	})
	vm_bind(vm, "math.billow2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_billow2(a[0].f, a[1].f, int(a[2].i), a[3].f, a[4].f, a[5].i))
	})
	vm_bind(vm, "math.billow3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_billow3(a[0].f, a[1].f, a[2].f, int(a[3].i), a[4].f, a[5].f, a[6].i))
	})
	vm_bind(vm, "math.warp2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_warp2(a[0].f, a[1].f, a[2].f, int(a[3].i), a[4].f, a[5].f, a[6].i))
	})
	vm_bind(vm, "math.warp3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_warp3(a[0].f, a[1].f, a[2].f, a[3].f, int(a[4].i), a[5].f, a[6].f, a[7].i))
	})
	vm_bind(vm, "math.worley2", proc(vm: ^VM, a: []Value) -> Value {
		r := eval_worley2(a[0].f, a[1].f, a[2].f, int(a[3].i), a[5].i)
		return val_float(worley_pick(r, int(a[4].i)))
	})
	vm_bind(vm, "math.worley2_sample", proc(vm: ^VM, a: []Value) -> Value {
		r := eval_worley2(a[0].f, a[1].f, a[2].f, int(a[3].i), a[4].i)
		v := vm_new_struct(vm, "math.WorleySample")
		struct_set_ptr(&v, "f1", val_float(r.f1))
		struct_set_ptr(&v, "f2", val_float(r.f2))
		struct_set_ptr(&v, "edge", val_float(r.edge))
		struct_set_ptr(&v, "cell_id", val_int(r.cell_id))
		struct_set_ptr(&v, "cell_value", val_float(r.cell_value))
		return v
	})
	vm_bind(vm, "math.worley3", proc(vm: ^VM, a: []Value) -> Value {
		r := eval_worley3(a[0].f, a[1].f, a[2].f, a[3].f, int(a[4].i), a[6].i)
		return val_float(worley_pick(r, int(a[5].i)))
	})
	vm_bind(vm, "math.tileable_noise2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_tileable_noise2(a[0].f, a[1].f, a[2].f, a[3].f, a[4].i))
	})
	vm_bind(vm, "math.tileable_fbm2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(eval_tileable_fbm2(a[0].f, a[1].f, a[2].f, a[3].f, int(a[4].i), a[5].f, a[6].f, a[7].i))
	})
	vm_bind(vm, "math.noise_grid2", proc(vm: ^VM, a: []Value) -> Value {
		w := int(a[0].i)
		h := int(a[1].i)
		if w < 0 || h < 0 {
			vm_raise(vm, "noise_grid2: negative dimensions (%d x %d)", w, h)
			return {}
		}
		if w > 16384 || h > 16384 || w * h > 64 * 1024 * 1024 {
			vm_raise(vm, "noise_grid2: grid too large (%d x %d)", w, h)
			return {}
		}
		scale := a[2].f
		kind := int(a[3].i)
		octaves := int(a[4].i)
		lac := a[5].f
		gain := a[6].f
		ox := a[7].f
		oy := a[8].f
		seed := a[9].i

		count := w * h
		arr_v := new_array(vm.prog.t_f32, count)
		if count == 0 do return arr_v
		ao := (^Array_Obj)(arr_v.obj)
		out := ([^]f32)(raw_data(ao.raw))[:count]

		per_x := f64(w) * scale
		per_y := f64(h) * scale
		for y in 0 ..< h {
			sy := f64(y) * scale + oy
			row := y * w
			for x in 0 ..< w {
				sx := f64(x) * scale + ox
				v: f64
				switch kind {
				case 0: v = f64(noise.noise_2d(seed, {sx, sy}))
				case 1: v = eval_fbm2(sx, sy, octaves, lac, gain, seed)
				case 2: v = eval_ridged2(sx, sy, octaves, lac, gain, seed)
				case 3: v = eval_billow2(sx, sy, octaves, lac, gain, seed)
				case 4: v = eval_warp2(sx, sy, 1.0, octaves, lac, gain, seed)
				case 5: v = eval_worley2(sx, sy, 1.0, 0, seed).f1
				case 6: v = eval_worley2(sx, sy, 1.0, 0, seed).edge
				case 7: v = eval_worley2(sx, sy, 1.0, 0, seed).cell_value
				case 8: v = eval_tileable_fbm2(sx, sy, per_x, per_y, octaves, lac, gain, seed)
				case:   v = eval_fbm2(sx, sy, octaves, lac, gain, seed)
				}
				out[row + x] = f32(v)
			}
		}
		return arr_v
	})
	vm_bind(vm, "math.rng_next_u63", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(rng_step(a[0]) >> 1))
	})
	vm_bind(vm, "math.rng_next_float", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(u64_to_unit(rng_step(a[0])))
	})
	vm_bind(vm, "math.rng_next_int", proc(vm: ^VM, a: []Value) -> Value {
		lo, hi := a[1].i, a[2].i
		if hi < lo {
			vm_raise(vm, "Rng.next_int(%d, %d): hi < lo", lo, hi)
			return {}
		}
		span := u64(hi - lo) + 1
		if span == 0 do return val_int(transmute(i64)rng_step(a[0]))
		return val_int(lo + i64(rng_step(a[0]) % span))
	})
	vm_bind(vm, "math.rng_next_gaussian", proc(vm: ^VM, a: []Value) -> Value {
		mean := a[1].f
		stddev := a[2].f
		u1 := u64_to_unit(rng_step(a[0]))
		if u1 < 1e-15 do u1 = 1e-15
		u2 := u64_to_unit(rng_step(a[0]))
		z0 := math.sqrt(-2.0 * math.ln(u1)) * math.cos(math.TAU * u2)
		return val_float(mean + z0 * stddev)
	})
}
