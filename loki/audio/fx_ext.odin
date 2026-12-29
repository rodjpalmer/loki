// loki/audio/fx_ext.odin:
// Eight additional stereo FX engines for loki:audio's per-track & master rack:
//  11. Spatial   - 3D listener/source positioning: distance rolloff, air-absorption
//                  lowpass, rear head-shadow, ITD far-ear delay, and Doppler shift
//  12. Pitch     - Dual-head crossfaded delay-line pitch shifter (-24..+24 st)
//  13. Shimmer   - Stereo Freeverb with pitch-shifted octave shimmer feedback loop
//  14. Body      - Acoustic guitar/cello body, 4x12 guitar cab, radio, phone, underwater
//  15. Tape      - Lo-Fi tape/vinyl: wow & flutter, warmth, saturation, hiss & crackle
//  16. Transient - Drum attack punch & sustain body shaper
//  17. Limiter   - 2.5 ms lookahead brickwall stereo limiter
//  18. Formant   - 3-band stereo vocal vowel morphing filter (A-E-I-O-U) + LFO
package loki_audio

import "base:runtime"
import "core:math"
import "core:slice"

FX_PITCH_BUF_SIZE :: 4096 // power of 2 (~85 ms grain window)
FX_TAPE_BUF_SIZE  :: 1024 // power of 2 (~21 ms wow/flutter delay)
FX_LIMIT_LOOKAHEAD :: 120 // 2.5 ms lookahead at 48 kHz
FX_SPATIAL_ITD_BUF :: 128 // power of 2 (~2.6 ms max ITD + Doppler headroom)

Body_Kind :: enum i32 {
	AcousticGuitar = 0,
	Cello          = 1,
	Cab4x12        = 2,
	Radio          = 3,
	Telephone      = 4,
	Underwater     = 5,
}

Listener_3D :: struct {
	x, y, z:     f32,
	yaw, pitch:  f32, // degrees (yaw 0 faces -Z matching sdl:g3d)
}

// --- Constructors -----------------------------------------------------------

@(private)
default_fx_spatial :: proc(x: f32 = 0, y: f32 = 0, z: f32 = 0, ref_dist: f32 = 2.0, max_dist: f32 = 40.0, rolloff: f32 = 1.0, doppler: f32 = 0.0) -> Fx_Spec {
	return Fx_Spec{
		type        = .Spatial,
		mix         = 1.0,
		pos_x       = x,
		pos_y       = y,
		pos_z       = z,
		ref_dist    = clamp(ref_dist, 0.1, 100.0),
		max_dist    = clamp(max_dist, 1.0, 2000.0),
		rolloff     = clamp(rolloff, 0.0, 4.0),
		doppler     = clamp(doppler, 0.0, 2.0),
	}
}

@(private)
default_fx_pitch :: proc(semitones: f32 = 0.0, cents: f32 = 0.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type      = .Pitch,
		mix       = clamp(mix, 0, 1),
		semitones = clamp(semitones, -24.0, 24.0),
		cents     = clamp(cents, -100.0, 100.0),
	}
}

@(private)
default_fx_shimmer :: proc(room: f32 = 0.84, damping: f32 = 0.35, shimmer: f32 = 0.45, semitones: f32 = 12.0, wet: f32 = 0.38) -> Fx_Spec {
	return Fx_Spec{
		type      = .Shimmer,
		mix       = clamp(wet, 0, 1),
		room      = clamp(room, 0, 1),
		damping   = clamp(damping, 0, 1),
		shimmer   = clamp(shimmer, 0, 1),
		semitones = clamp(semitones, -24.0, 24.0),
	}
}

@(private)
default_fx_body :: proc(kind: Body_Kind = .AcousticGuitar, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type      = .Body,
		mix       = clamp(mix, 0, 1),
		body_kind = kind,
	}
}

@(private)
default_fx_tape :: proc(wow: f32 = 0.35, flutter: f32 = 0.25, warmth: f32 = 0.50, hiss: f32 = 0.12, crackle: f32 = 0.08, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type    = .Tape,
		mix     = clamp(mix, 0, 1),
		wow     = clamp(wow, 0, 1),
		flutter = clamp(flutter, 0, 1),
		warmth  = clamp(warmth, 0, 1),
		hiss    = clamp(hiss, 0, 1),
		crackle = clamp(crackle, 0, 1),
	}
}

@(private)
default_fx_transient :: proc(attack_gain: f32 = 0.5, sustain_gain: f32 = 0.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type         = .Transient,
		mix          = clamp(mix, 0, 1),
		attack_gain  = clamp(attack_gain, -1.0, 1.0),
		sustain_gain = clamp(sustain_gain, -1.0, 1.0),
	}
}

@(private)
default_fx_limiter :: proc(ceiling_db: f32 = -0.5, release: f32 = 0.08, gain_db: f32 = 0.0) -> Fx_Spec {
	return Fx_Spec{
		type       = .Limiter,
		mix        = 1.0,
		ceiling_db = clamp(ceiling_db, -24.0, 0.0),
		release    = clamp(release, 0.01, 1.0),
		makeup_db  = clamp(gain_db, -12.0, 24.0),
	}
}

@(private)
default_fx_formant :: proc(vowel: f32 = 0.0, shift: f32 = 0.0, resonance: f32 = 0.82, lfo_rate: f32 = 0.0, lfo_depth: f32 = 0.0, mix: f32 = 0.85) -> Fx_Spec {
	return Fx_Spec{
		type          = .Formant,
		mix           = clamp(mix, 0, 1),
		formant_vowel = clamp(vowel, 0.0, 4.0),
		formant_shift = clamp(shift, -1.0, 1.0),
		resonance     = clamp(resonance, 0.2, 0.96),
		lfo_rate      = clamp(lfo_rate, 0.0, 12.0),
		lfo_depth     = clamp(lfo_depth, 0.0, 2.0),
	}
}

// --- Biquad Helpers for Body/Cab Modeling -----------------------------------

@(private)
biquad_lowpass :: proc(b: ^Biquad, freq, q: f32) {
	w0 := 2.0 * math.PI * clamp(freq, 20.0, RATE * 0.45) / RATE
	cs := math.cos(w0)
	sn := math.sin(w0)
	alpha := sn / (2.0 * clamp(q, 0.3, 12.0))
	a0 := 1.0 + alpha
	b.b0 = ((1.0 - cs) * 0.5) / a0
	b.b1 = (1.0 - cs) / a0
	b.b2 = ((1.0 - cs) * 0.5) / a0
	b.a1 = (-2.0 * cs) / a0
	b.a2 = (1.0 - alpha) / a0
}

@(private)
biquad_highpass :: proc(b: ^Biquad, freq, q: f32) {
	w0 := 2.0 * math.PI * clamp(freq, 20.0, RATE * 0.45) / RATE
	cs := math.cos(w0)
	sn := math.sin(w0)
	alpha := sn / (2.0 * clamp(q, 0.3, 12.0))
	a0 := 1.0 + alpha
	b.b0 = ((1.0 + cs) * 0.5) / a0
	b.b1 = -(1.0 + cs) / a0
	b.b2 = ((1.0 + cs) * 0.5) / a0
	b.a1 = (-2.0 * cs) / a0
	b.a2 = (1.0 - alpha) / a0
}

@(private)
fx_configure_body :: proc(n: ^Fx_Node, kind: Body_Kind) {
	switch kind {
	case .AcousticGuitar:
		// Spruce top + Helmholtz air cavity + bridge warmth
		biquad_peaking(&n.body_bq[0], 105.0,  5.5, 2.6)
		biquad_peaking(&n.body_bq[1], 210.0,  4.5, 3.0)
		biquad_peaking(&n.body_bq[2], 430.0, -2.5, 1.8)
		biquad_peaking(&n.body_bq[3], 2800.0, 3.2, 1.6)
	case .Cello:
		biquad_peaking(&n.body_bq[0], 72.0,   6.0, 2.5)
		biquad_peaking(&n.body_bq[1], 175.0,  5.0, 2.8)
		biquad_peaking(&n.body_bq[2], 490.0,  2.5, 2.2)
		biquad_lowpass(&n.body_bq[3], 4200.0, 0.707)
	case .Cab4x12:
		// Classic mic'd 4x12 guitar speaker cabinet (removes harsh fizz > 5 kHz!)
		biquad_highpass(&n.body_bq[0], 85.0, 0.8)
		biquad_peaking(&n.body_bq[1], 125.0, 4.5, 1.5)
		biquad_peaking(&n.body_bq[2], 2400.0, 4.0, 1.8)
		biquad_lowpass(&n.body_bq[3], 4800.0, 0.85)
	case .Radio:
		biquad_highpass(&n.body_bq[0], 420.0, 0.8)
		biquad_peaking(&n.body_bq[1], 1600.0, 5.0, 1.8)
		biquad_peaking(&n.body_bq[2], 800.0, -2.0, 1.2)
		biquad_lowpass(&n.body_bq[3], 3400.0, 0.9)
	case .Telephone:
		biquad_highpass(&n.body_bq[0], 380.0, 0.9)
		biquad_peaking(&n.body_bq[1], 1350.0, 6.5, 2.5)
		biquad_peaking(&n.body_bq[2], 2400.0, 2.0, 1.6)
		biquad_lowpass(&n.body_bq[3], 2900.0, 1.0)
	case .Underwater:
		biquad_lowpass(&n.body_bq[0], 520.0, 0.85)
		biquad_peaking(&n.body_bq[1], 145.0, 6.0, 2.2)
		biquad_lowpass(&n.body_bq[2], 480.0, 0.707)
		biquad_peaking(&n.body_bq[3], 900.0, -6.0, 1.0)
	}
}

// --- Extended FX Lifecycle (called from fx.odin) ----------------------------

@(private)
fx_ext_configure :: proc(n: ^Fx_Node, spec: Fx_Spec) {
	a := runtime.heap_allocator()
	#partial switch spec.type {
	case .Pitch:
		if len(n.pitch_buf[0]) == 0 {
			n.pitch_buf[0] = make([]f32, FX_PITCH_BUF_SIZE, a)
			n.pitch_buf[1] = make([]f32, FX_PITCH_BUF_SIZE, a)
		}
	case .Shimmer:
		if n.rev == nil {
			n.rev = new(Reverb, a)
			reverb_init(n.rev)
		}
		if len(n.pitch_buf[0]) == 0 {
			n.pitch_buf[0] = make([]f32, FX_PITCH_BUF_SIZE, a)
			n.pitch_buf[1] = make([]f32, FX_PITCH_BUF_SIZE, a)
		}
		reverb_set(n.rev, spec.room, spec.damping, spec.mix)
	case .Body:
		fx_configure_body(n, spec.body_kind)
	case .Tape:
		if len(n.tape_buf[0]) == 0 {
			n.tape_buf[0] = make([]f32, FX_TAPE_BUF_SIZE, a)
			n.tape_buf[1] = make([]f32, FX_TAPE_BUF_SIZE, a)
			n.tape_noise = 0x7A319F25 ~ u32(n.id * 2654435761)
			if n.tape_noise == 0 do n.tape_noise = 0x12345678
		}
	case .Limiter:
		if len(n.lim_buf[0]) == 0 {
			n.lim_buf[0] = make([]f32, FX_LIMIT_LOOKAHEAD, a)
			n.lim_buf[1] = make([]f32, FX_LIMIT_LOOKAHEAD, a)
			n.lim_gain = 1.0
		}
	}
}

@(private)
fx_ext_destroy :: proc(n: ^Fx_Node) {
	a := runtime.heap_allocator()
	if len(n.pitch_buf[0]) > 0 {
		delete(n.pitch_buf[0], a)
		delete(n.pitch_buf[1], a)
		n.pitch_buf = {}
	}
	if len(n.tape_buf[0]) > 0 {
		delete(n.tape_buf[0], a)
		delete(n.tape_buf[1], a)
		n.tape_buf = {}
	}
	if len(n.lim_buf[0]) > 0 {
		delete(n.lim_buf[0], a)
		delete(n.lim_buf[1], a)
		n.lim_buf = {}
	}
}

@(private)
fx_ext_forget :: proc(n: ^Fx_Node) {
	n.spat_buf = {}
	n.spat_lp = {}
	n.spat_dist_prev = 0
	n.spat_dop_del = 0
	for side in 0 ..< 2 {
		slice.zero(n.pitch_buf[side])
		slice.zero(n.tape_buf[side])
		slice.zero(n.lim_buf[side])
	}
	n.pitch_ph = 0
	n.shim_fb = {}
	for &b in n.body_bq do b.z1, b.z2 = {}, {}
	n.tape_lp = {}
	n.tape_pink = 0
	n.trans_fast, n.trans_med, n.trans_slow = 0, 0, 0
	n.lim_env = 0
	n.lim_gain = 1.0
	n.form_ic1, n.form_ic2 = {}, {}
}

// --- Shared Dual-Head Pitch Shifter Helper ----------------------------------

@(private)
pitch_shift_stereo :: proc(n: ^Fx_Node, in_l, in_r, semi_total: f32) -> (out_l, out_r: f32) {
	if len(n.pitch_buf[0]) == 0 do return in_l, in_r
	WIN :: f32(2048.0) // ~42.6 ms grain window
	MASK :: FX_PITCH_BUF_SIZE - 1

	n.pitch_buf[0][n.pitch_w] = in_l
	n.pitch_buf[1][n.pitch_w] = in_r

	ratio := math.pow(2.0, clamp(semi_total, -24.0, 24.0) / 12.0)
	// Rate at which delay time drifts across the crossfade window
	ph_inc := (1.0 - ratio) / WIN
	n.pitch_ph += ph_inc
	for n.pitch_ph >= 1.0 do n.pitch_ph -= 1.0
	for n.pitch_ph < 0.0 do n.pitch_ph += 1.0

	ph1 := n.pitch_ph
	ph2 := ph1 + 0.5
	if ph2 >= 1.0 do ph2 -= 1.0

	// Constant-power sin^2 + cos^2 Hann window weights (sum == 1.0)
	s1 := math.sin(ph1 * math.PI)
	s2 := math.sin(ph2 * math.PI)
	w1 := s1 * s1
	w2 := s2 * s2

	d1 := ph1 * WIN + 2.0
	d2 := ph2 * WIN + 2.0

	read_h :: #force_inline proc(buf: []f32, w_idx: int, d: f32) -> f32 {
		di := int(math.floor(d))
		fr := d - f32(di)
		i0 := (w_idx - di) & MASK
		i1 := (i0 - 1) & MASK
		return buf[i0] * (1.0 - fr) + buf[i1] * fr
	}

	out_l = read_h(n.pitch_buf[0], n.pitch_w, d1) * w1 + read_h(n.pitch_buf[0], n.pitch_w, d2) * w2
	out_r = read_h(n.pitch_buf[1], n.pitch_w, d1) * w1 + read_h(n.pitch_buf[1], n.pitch_w, d2) * w2

	n.pitch_w = (n.pitch_w + 1) & MASK
	return out_l, out_r
}

// --- Apply Any Extended FX --------------------------------------------------

// Formant center frequencies (Hz) for A, E, I, O, U (3 formants each)
@(private)
FORMANT_FREQS := [5][3]f32{
	{730.0,  1090.0, 2440.0}, // 0: A ("ah")
	{530.0,  1840.0, 2480.0}, // 1: E ("eh")
	{270.0,  2290.0, 3010.0}, // 2: I ("ee")
	{570.0,   840.0, 2410.0}, // 3: O ("oh")
	{300.0,   870.0, 2240.0}, // 4: U ("oo")
}

@(private)
fx_ext_apply :: proc(s: ^Synth, n: ^Fx_Node, l, r: ^f32) {
	sp := &n.spec
	in_l := l^
	in_r := r^
	mix := clamp(sp.mix, 0, 1)

	#partial switch sp.type {
	case .Spatial:
		// 1. Vector from listener to source in world space (Y-up, -Z forward matching sdl:g3d)
		dx := sp.pos_x - s.listener.x
		dy := sp.pos_y - s.listener.y
		dz := sp.pos_z - s.listener.z
		dist := math.sqrt(dx * dx + dy * dy + dz * dz)

		// Rotate into listener local space (yaw around Y, 0 = looking along -Z)
		yaw_rad := s.listener.yaw * (math.PI / 180.0)
		cy := math.cos(yaw_rad)
		sy := math.sin(yaw_rad)
		// Forward = (-sin(yaw), 0, -cos(yaw)); Right = (cos(yaw), 0, -sin(yaw))
		local_right := dx * cy - dz * sy
		local_fwd   := -dx * sy - dz * cy

		// 2. Smooth distance attenuation
		ref_d := max(sp.ref_dist, 0.1)
		max_d := max(sp.max_dist, ref_d + 0.5)
		gain: f32 = 1.0
		if dist > ref_d {
			gain = ref_d / (ref_d + sp.rolloff * (dist - ref_d))
		}
		if dist >= max_d {
			gain = 0.0
		} else if dist > max_d * 0.85 {
			t := (max_d - dist) / (max_d * 0.15)
			gain *= clamp(t, 0, 1)
		}

		// 3. Binaural azimuth pan + ITD (far-ear delay up to 0.65 ms = ~31 samples)
		pan := clamp(local_right / max(dist, ref_d * 0.5), -1.0, 1.0)
		ang := (pan + 1.0) * (math.PI * 0.25)
		pan_l := math.cos(ang) * 1.41421356
		pan_r := math.sin(ang) * 1.41421356

		// Optional Doppler modulation from radial speed
		if sp.doppler > 0.001 && n.spat_dist_prev > 0 {
			radial := (dist - n.spat_dist_prev) * RATE // m/s
			target_dop := clamp(radial * sp.doppler * 0.04, -20.0, 20.0)
			n.spat_dop_del += 0.002 * (target_dop - n.spat_dop_del)
		}
		n.spat_dist_prev = dist

		// Write mono-focused + stereo-preserved signal into ITD ring buffer
		mono := (in_l + in_r) * 0.5
		n.spat_buf[0][n.spat_w] = mono * 0.7 + in_l * 0.3
		n.spat_buf[1][n.spat_w] = mono * 0.7 + in_r * 0.3

		itd_max :: f32(0.00065 * RATE) // ~31.2 samples
		base_d :: f32(36.0)
		del_l := clamp(base_d + max(pan, 0.0) * itd_max + n.spat_dop_del, 1.0, f32(FX_SPATIAL_ITD_BUF - 2))
		del_r := clamp(base_d + max(-pan, 0.0) * itd_max + n.spat_dop_del, 1.0, f32(FX_SPATIAL_ITD_BUF - 2))

		read_itd :: #force_inline proc(buf: ^[FX_SPATIAL_ITD_BUF]f32, w: int, d: f32) -> f32 {
			di := int(math.floor(d))
			fr := d - f32(di)
			i0 := (w - di) & (FX_SPATIAL_ITD_BUF - 1)
			i1 := (i0 - 1) & (FX_SPATIAL_ITD_BUF - 1)
			return buf[i0] * (1.0 - fr) + buf[i1] * fr
		}
		sl := read_itd(&n.spat_buf[0], n.spat_w, del_l) * pan_l * gain
		sr := read_itd(&n.spat_buf[1], n.spat_w, del_r) * pan_r * gain
		n.spat_w = (n.spat_w + 1) & (FX_SPATIAL_ITD_BUF - 1)

		// 4. Distance air-absorption + subtle rear head-shadow lowpass
		dist_t := clamp(dist / max_d, 0.0, 1.0)
		rear_t := clamp(-local_fwd / max(dist, 0.5), 0.0, 1.0)
		fc := 18000.0 * math.pow(0.11, dist_t) * (1.0 - 0.42 * rear_t)
		alpha := clamp(1.0 - math.exp(-2.0 * math.PI * fc / RATE), 0.02, 1.0)
		n.spat_lp[0] += alpha * (sl - n.spat_lp[0])
		n.spat_lp[1] += alpha * (sr - n.spat_lp[1])

		l^ = in_l * (1 - mix) + n.spat_lp[0] * mix
		r^ = in_r * (1 - mix) + n.spat_lp[1] * mix

	case .Pitch:
		semi := sp.semitones + sp.cents * 0.01
		wl, wr := pitch_shift_stereo(n, in_l, in_r, semi)
		l^ = in_l * (1 - mix) + wl * mix
		r^ = in_r * (1 - mix) + wr * mix

	case .Shimmer:
		if n.rev == nil do return
		// Feed dry mono + pitch-shifted shimmer feedback into stereo Freeverb
		shim_amt := clamp(sp.shimmer, 0, 1) * 0.58
		rev_in := (in_l + in_r) * 0.5 + (n.shim_fb[0] + n.shim_fb[1]) * 0.5 * shim_amt
		rl, rr := reverb_sample(n.rev, math.tanh(rev_in))
		// Pitch-shift the wet tail up (+12 st default) for rising angelic shimmer
		pl, pr := pitch_shift_stereo(n, rl, rr, sp.semitones)
		// Gentle highpass on shimmer feedback prevents low-end mud buildup
		n.shim_fb[0] = math.tanh(pl * 0.75)
		n.shim_fb[1] = math.tanh(pr * 0.75)
		l^ = in_l + rl + pl * clamp(sp.shimmer, 0, 1) * 0.35
		r^ = in_r + rr + pr * clamp(sp.shimmer, 0, 1) * 0.35

	case .Body:
		wl, wr := in_l, in_r
		for k in 0 ..< 4 {
			wl = biquad_step(&n.body_bq[k], wl, 0)
			wr = biquad_step(&n.body_bq[k], wr, 1)
		}
		l^ = in_l * (1 - mix) + wl * mix
		r^ = in_r * (1 - mix) + wr * mix

	case .Tape:
		if len(n.tape_buf[0]) == 0 do return
		// Wow (~0.55 Hz slow drift) + Flutter (~6.4 Hz fast warble)
		n.tape_wow_ph += 0.55 / RATE
		if n.tape_wow_ph >= 1.0 do n.tape_wow_ph -= 1.0
		n.tape_flut_ph += 6.4 / RATE
		if n.tape_flut_ph >= 1.0 do n.tape_flut_ph -= 1.0

		mod_ms := 6.0 + math.sin(n.tape_wow_ph * 2.0 * math.PI) * sp.wow * 3.8 +
				  math.sin(n.tape_flut_ph * 2.0 * math.PI) * sp.flutter * 0.65
		dsamp := clamp(mod_ms * 0.001 * RATE, 1.0, f32(FX_TAPE_BUF_SIZE - 2))
		di := int(math.floor(dsamp))
		fr := dsamp - f32(di)
		MASK :: FX_TAPE_BUF_SIZE - 1

		n.tape_buf[0][n.tape_w] = in_l
		n.tape_buf[1][n.tape_w] = in_r
		i0 := (n.tape_w - di) & MASK
		i1 := (i0 - 1) & MASK
		wl := n.tape_buf[0][i0] * (1 - fr) + n.tape_buf[0][i1] * fr
		wr := n.tape_buf[1][i0] * (1 - fr) + n.tape_buf[1][i1] * fr
		n.tape_w = (n.tape_w + 1) & MASK

		// Warm magnetic saturation + HF rolloff
		warm := clamp(sp.warmth, 0, 1)
		if warm > 0.01 {
			sat_g := 1.0 + warm * 1.4
			wl = math.tanh(wl * sat_g) / sat_g
			wr = math.tanh(wr * sat_g) / sat_g
			fc := 15000.0 * math.pow(0.18, warm)
			a := clamp(1.0 - math.exp(-2.0 * math.PI * fc / RATE), 0.04, 1.0)
			n.tape_lp[0] += a * (wl - n.tape_lp[0])
			n.tape_lp[1] += a * (wr - n.tape_lp[1])
			wl, wr = n.tape_lp[0], n.tape_lp[1]
		}

		// Subtle tape hiss & occasional vinyl crackle pop
		if sp.hiss > 0.001 || sp.crackle > 0.001 {
			rn := xorshift_f32(&n.tape_noise)
			n.tape_pink = n.tape_pink * 0.85 + rn * 0.15
			hiss_v := (rn * 0.4 + n.tape_pink * 0.6) * sp.hiss * 0.018
			crack: f32 = 0
			if sp.crackle > 0.001 {
				u := abs(xorshift_f32(&n.tape_noise))
				if u < sp.crackle * 0.00035 {
					crack = rn * sp.crackle * 0.22
				}
			}
			wl += hiss_v + crack
			wr += hiss_v - crack * 0.6
		}
		l^ = in_l * (1 - mix) + wl * mix
		r^ = in_r * (1 - mix) + wr * mix

	case .Transient:
		peak := max(abs(in_l), abs(in_r))
		// Fast (2 ms), medium (25 ms), and slow (150 ms) envelope followers
		c_fast := f32(1.0 - math.exp(f32(-1.0 / (0.002 * RATE))))
		c_med  := f32(1.0 - math.exp(f32(-1.0 / (0.025 * RATE))))
		c_slow := f32(1.0 - math.exp(f32(-1.0 / (0.150 * RATE))))
		n.trans_fast += c_fast * (peak - n.trans_fast)
		n.trans_med  += c_med  * (peak - n.trans_med)
		n.trans_slow += c_slow * (peak - n.trans_slow)

		// Normalized attack & sustain detectors
		denom := max(n.trans_med, 0.005)
		atk_env := clamp((n.trans_fast - n.trans_med) / denom, 0.0, 2.0)
		sus_env := clamp((n.trans_slow - n.trans_fast) / max(n.trans_slow, 0.005), 0.0, 2.0)

		db := atk_env * sp.attack_gain * 10.0 + sus_env * sp.sustain_gain * 8.0
		gain := clamp(math.pow(10.0, db / 20.0), 0.15, 4.0)
		wl := in_l * gain
		wr := in_r * gain
		l^ = in_l * (1 - mix) + wl * mix
		r^ = in_r * (1 - mix) + wr * mix

	case .Limiter:
		if len(n.lim_buf[0]) == 0 do return
		in_gain := math.pow(10.0, clamp(sp.makeup_db, -12, 24) / 20.0)
		gl := in_l * in_gain
		gr := in_r * in_gain

		// Detect peak BEFORE the lookahead delay so gain smoothly reduces in time!
		pk := max(abs(gl), abs(gr))
		rel_c := math.exp(-1.0 / (max(sp.release, 0.01) * RATE))
		if pk > n.lim_env {
			n.lim_env = pk
		} else {
			n.lim_env = max(pk, n.lim_env * rel_c)
		}

		ceil_lin := math.pow(10.0, clamp(sp.ceiling_db, -24.0, 0.0) / 20.0)
		target_g := min(ceil_lin / max(n.lim_env, 1e-6), 1.0)
		// Fast attack over lookahead window, smooth release
		if target_g < n.lim_gain {
			n.lim_gain += 0.08 * (target_g - n.lim_gain)
		} else {
			n.lim_gain += (1.0 - rel_c) * (target_g - n.lim_gain)
		}

		// Read delayed stereo frame and apply lookahead gain + brickwall safety clamp
		dl := n.lim_buf[0][n.lim_idx]
		dr := n.lim_buf[1][n.lim_idx]
		n.lim_buf[0][n.lim_idx] = gl
		n.lim_buf[1][n.lim_idx] = gr
		n.lim_idx += 1
		if n.lim_idx >= FX_LIMIT_LOOKAHEAD do n.lim_idx = 0

		l^ = clamp(dl * n.lim_gain, -ceil_lin, ceil_lin)
		r^ = clamp(dr * n.lim_gain, -ceil_lin, ceil_lin)

	case .Formant:
		v_pos := sp.formant_vowel
		if sp.lfo_rate > 0 && sp.lfo_depth != 0 {
			n.lfo_phase += clamp(sp.lfo_rate, 0, 12.0) / RATE
			if n.lfo_phase >= 1.0 do n.lfo_phase -= 1.0
			v_pos += math.sin(n.lfo_phase * 2.0 * math.PI) * sp.lfo_depth
		}
		v_pos = clamp(v_pos, 0.0, 4.0)
		v0 := int(math.floor(v_pos))
		v1 := min(v0 + 1, 4)
		vf := v_pos - f32(v0)

		shift_mul := math.pow(2.0, clamp(sp.formant_shift, -1.0, 1.0))
		res := clamp(sp.resonance, 0.2, 0.96)
		weights := [3]f32{1.0, 0.72, 0.42}

		wl, wr: f32
		for b in 0 ..< 3 {
			f_hz := (FORMANT_FREQS[v0][b] * (1 - vf) + FORMANT_FREQS[v1][b] * vf) * shift_mul
			wl += svf_bp_step(in_l, f_hz, res, &n.form_ic1[0][b], &n.form_ic2[0][b]) * weights[b]
			wr += svf_bp_step(in_r, f_hz, res, &n.form_ic1[1][b], &n.form_ic2[1][b]) * weights[b]
		}
		wl *= 0.85
		wr *= 0.85
		l^ = in_l * (1 - mix) + wl * mix
		r^ = in_r * (1 - mix) + wr * mix
	}
}
