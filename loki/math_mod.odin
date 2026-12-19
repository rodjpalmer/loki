package loki

import "core:math/ease"
import "core:math/noise"

// ---------------------------------------------------------------------------
// loki:math - procedural noise, easing curves, and deterministic seedable RNG
// ---------------------------------------------------------------------------

MATH_MODULE :: `
// loki:math - procedural OpenSimplex2 noise, easing curves, and seedable RNG.
//
//     import "loki:math";
//     float h = math.fbm2(x * 0.05, y * 0.05, 4, 2.0, 0.5, 42);
//     float t = math.ease(.QuadInOut, progress);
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

// Deterministic per-instance PRNG (SplitMix64): safe to serialize or pass to workers.
struct Rng {
    int state;

    int   next_u63()               { return rng_next_u63(this); }
    float next_float()             { return rng_next_float(this); }
    int   next_int(int lo, int hi) { return rng_next_int(this, lo, hi); }
    bool  next_bool()              { return (rng_next_u63(this) & 1) == 1; }
}

Rng rng(int seed) { return Rng{.state = seed}; }

extern float ease(Ease curve, float t);
extern float noise2(float x, float y, int seed);
extern float noise3(float x, float y, float z, int seed);
extern float noise4(float x, float y, float z, float w, int seed);
extern float fbm2(float x, float y, int octaves, float lacunarity, float gain, int seed);
extern float fbm3(float x, float y, float z, int octaves, float lacunarity, float gain, int seed);

extern int   rng_next_u63(Rng r);
extern float rng_next_float(Rng r);
extern int   rng_next_int(Rng r, int lo, int hi);
`

@(private="file")
splitmix64_next :: proc(state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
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
	vm_bind(vm, "math.noise2", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_2d(a[2].i, {a[0].f, a[1].f})))
	})
	vm_bind(vm, "math.noise3", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_3d_improve_xy(a[3].i, {a[0].f, a[1].f, a[2].f})))
	})
	vm_bind(vm, "math.noise4", proc(vm: ^VM, a: []Value) -> Value {
		return val_float(f64(noise.noise_4d_improve_xyz_improve_xy(a[4].i, {a[0].f, a[1].f, a[2].f, a[3].f})))
	})
	vm_bind(vm, "math.fbm2", proc(vm: ^VM, a: []Value) -> Value {
		x, y := a[0].f, a[1].f
		octaves := clamp(int(a[2].i), 1, 16)
		lac := a[3].f if a[3].f > 0 else 2.0
		gain := a[4].f if a[4].f > 0 else 0.5
		seed := a[5].i
		sum, amp, freq, norm: f64 = 0, 1, 1, 0
		for i in 0 ..< octaves {
			sum += amp * f64(noise.noise_2d(seed + i64(i) * 1013, {x * freq, y * freq}))
			norm += amp
			amp *= gain
			freq *= lac
		}
		return val_float(sum / norm if norm > 0 else 0)
	})
	vm_bind(vm, "math.fbm3", proc(vm: ^VM, a: []Value) -> Value {
		x, y, z := a[0].f, a[1].f, a[2].f
		octaves := clamp(int(a[3].i), 1, 16)
		lac := a[4].f if a[4].f > 0 else 2.0
		gain := a[5].f if a[5].f > 0 else 0.5
		seed := a[6].i
		sum, amp, freq, norm: f64 = 0, 1, 1, 0
		for i in 0 ..< octaves {
			sum += amp * f64(noise.noise_3d_improve_xy(seed + i64(i) * 1013, {x * freq, y * freq, z * freq}))
			norm += amp
			amp *= gain
			freq *= lac
		}
		return val_float(sum / norm if norm > 0 else 0)
	})
	vm_bind(vm, "math.rng_next_u63", proc(vm: ^VM, a: []Value) -> Value {
		return val_int(i64(rng_step(a[0]) >> 1))
	})
	vm_bind(vm, "math.rng_next_float", proc(vm: ^VM, a: []Value) -> Value {
		// 53-bit uniform double in [0, 1)
		v := rng_step(a[0]) >> 11
		return val_float(f64(v) * (1.0 / f64(u64(1) << 53)))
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
}
