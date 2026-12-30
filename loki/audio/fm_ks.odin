// loki/audio/fm_ks.odin:
// 1. 4-Operator FM Synthesizer (8 classic DX21/TX81Z/YM2612 algorithms,
//    per-operator ADSR envelopes, ratio/detune, multi-waveform FM, velocity
//    sensitivity, and 2-sample stabilized self-feedback).
// 2. Extended Karplus-Strong String Physical Modeler (Jaffe-Smith fractional
//    delay tuning, comb-filtered pluck position, brightness shaping,
//    pitch-compensated string decay, release muting, and optional bow/e-bow
//    sustain excitation), using a pooled delay-line allocator with zero
//    per-note heap churn.
package loki_audio

import "core:math"

Synth_Mode :: enum i32 {
	Analog    = 0,
	FM        = 1,
	String    = 2,
	Modal     = 3,
	Particle  = 4,
	Cymbal    = 5,
	Motor     = 6,
	Air       = 7,
	Voice     = 8,
	Pipe      = 9,
	Wavetable = 10,
	Granular  = 11,
}

FM_Op_Spec :: struct {
	wave:          Wave, // default .Sine (also supports .Triangle, .Saw, .Square, .Off)
	ratio:         f32,  // frequency multiplier (<= 0 -> 1.0)
	detune:        f32,  // fine detune in cents (-100..+100)
	level:         f32,  // output / modulation level (0..1)
	attack:        f32,
	decay:         f32,
	sustain:       f32,
	release:       f32,
	feedback:      f32,  // self-feedback amount (0..1)
	velocity_sens: f32,  // 0..1 velocity sensitivity (default 0.7)
}

KS_Spec :: struct {
	decay:         f32, // base loop feedback at C4 (0.90..0.9998; default 0.996)
	damping:       f32, // string stiffness / HF absorption (0..1; default 0.35)
	brightness:    f32, // pluck burst brightness (0..1; default 0.75)
	pick_pos:      f32, // pluck point along string (0.05..0.50; default 0.22)
	release_damp:  f32, // extra damping when key is released (0..1; default 0.65)
	sustain_drive: f32, // optional continuous bow/e-bow excitation (0..1; default 0)
	drum_blend:    f32, // Karplus-Strong 1983 drum mode sign-flip blend (0 = string, 1 = max snare/drum)
}

KS_MAX_DELAY :: 2048

@(private)
KS_Line :: struct {
	used: bool,
	buf:  [KS_MAX_DELAY]f32,
}

@(private)
FM_CARRIER_MASK :: [8]u8{
	0b0001, // Algo 0: 4 -> 3 -> 2 -> 1
	0b0001, // Algo 1: (4 + 3) -> 2 -> 1
	0b0001, // Algo 2: (4 + (3 -> 2)) -> 1
	0b0001, // Algo 3: ((4 -> 3) + 2) -> 1
	0b0101, // Algo 4: (4 -> 3) + (2 -> 1)
	0b0111, // Algo 5: 4 -> (3 + 2 + 1)
	0b0111, // Algo 6: (4 -> 3) + 2 + 1
	0b1111, // Algo 7: 4 + 3 + 2 + 1
}

// --- Constructors & Classic Presets -----------------------------------------

@(private)
default_fm_op :: proc(ratio: f32 = 1.0, level: f32 = 0.8, atk: f32 = 0.005, dec: f32 = 0.4, sus: f32 = 0.3, rel: f32 = 0.25, detune: f32 = 0.0, fb: f32 = 0.0) -> FM_Op_Spec {
	return FM_Op_Spec{
		wave          = .Sine,
		ratio         = ratio if ratio > 0 else 1.0,
		detune        = detune,
		level         = clamp(level, 0, 1),
		attack        = max(atk, 0.001),
		decay         = max(dec, 0.001),
		sustain       = clamp(sus, 0, 1),
		release       = max(rel, 0.002),
		feedback      = clamp(fb, 0, 1),
		velocity_sens = 0.7,
	}
}

@(private)
default_ks_spec :: proc(decay: f32 = 0.996, damping: f32 = 0.35, brightness: f32 = 0.75, pick_pos: f32 = 0.22) -> KS_Spec {
	return KS_Spec{
		decay         = clamp(decay, 0.85, 0.9998),
		damping       = clamp(damping, 0.0, 1.0),
		brightness    = clamp(brightness, 0.0, 1.0),
		pick_pos      = clamp(pick_pos, 0.04, 0.50),
		release_damp  = 0.65,
		sustain_drive = 0.0,
	}
}

@(private)
default_fm_timbre :: proc(algo: int = 4) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .FM
	t.fm_algorithm = clamp(algo, 0, 7)
	t.cutoff = 0 // pure FM by default (user can still set cutoff > 0 to filter!)
	t.volume = 0.80
	t.reverb = 0.25
	// Starter Algo 4 warm FM synth: pair1 (body) + pair2 (harmonic sparkle)
	t.fm_ops[0] = default_fm_op(1.0, 0.90, 0.004, 0.80, 0.45, 0.35, -3.0, 0.0)
	t.fm_ops[1] = default_fm_op(2.0, 0.42, 0.003, 0.35, 0.12, 0.20,  0.0, 0.0)
	t.fm_ops[2] = default_fm_op(1.0, 0.70, 0.004, 0.75, 0.35, 0.35, +3.0, 0.0)
	t.fm_ops[3] = default_fm_op(3.0, 0.32, 0.002, 0.25, 0.05, 0.18,  0.0, 0.25)
	return t
}

// Iconic DX7/DX21 Rhodes Electric Piano (Algo 4: warm fundamental + bell tine attack)
@(private)
preset_fm_epiano :: proc() -> Timbre {
	t := default_fm_timbre(4)
	// Pair A (Op2 -> Op1): warm Rhodes body
	t.fm_ops[0] = default_fm_op(1.0,  0.95, 0.003, 1.80, 0.18, 0.45, -2.5, 0.0)
	t.fm_ops[1] = default_fm_op(1.0,  0.48, 0.002, 0.65, 0.08, 0.25,  0.0, 0.0)
	t.fm_ops[1].velocity_sens = 0.95
	// Pair B (Op4 -> Op3): glassy bell tine on attack
	t.fm_ops[2] = default_fm_op(1.0,  0.65, 0.002, 1.40, 0.10, 0.40, +2.5, 0.0)
	t.fm_ops[3] = default_fm_op(14.0, 0.22, 0.001, 0.14, 0.00, 0.10,  0.0, 0.12)
	t.fm_ops[3].velocity_sens = 1.0
	t.vibrato_rate = 4.5
	t.vibrato_depth = 0.05
	t.reverb = 0.32
	t.volume = 0.82
	return t
}

// Classic YM2612 / Lately Bass punchy FM slap bass (Algo 1: dual-modulator punch)
@(private)
preset_fm_bass :: proc() -> Timbre {
	t := default_fm_timbre(1)
	t.mono = true
	t.fm_ops[0] = default_fm_op(1.0, 0.98, 0.002, 0.42, 0.25, 0.12, 0.0, 0.0)
	t.fm_ops[1] = default_fm_op(1.0, 0.62, 0.001, 0.18, 0.12, 0.08, 0.0, 0.0)
	t.fm_ops[2] = default_fm_op(2.0, 0.55, 0.001, 0.12, 0.04, 0.06, 0.0, 0.0)
	t.fm_ops[3] = default_fm_op(0.5, 0.48, 0.001, 0.16, 0.08, 0.08, 0.0, 0.45)
	t.drive = 0.12
	t.reverb = 0.10
	t.volume = 0.88
	return t
}

// Shimmering metallic FM tubular bell (Algo 4: inharmonic 3.5x & 1.414x ratios)
@(private)
preset_fm_bell :: proc() -> Timbre {
	t := default_fm_timbre(4)
	t.fm_ops[0] = default_fm_op(1.0,   0.92, 0.002, 2.40, 0.00, 1.40, -3.0, 0.0)
	t.fm_ops[1] = default_fm_op(3.5,   0.65, 0.001, 1.25, 0.00, 0.80,  0.0, 0.0)
	t.fm_ops[2] = default_fm_op(2.0,   0.55, 0.002, 1.90, 0.00, 1.10, +4.0, 0.0)
	t.fm_ops[3] = default_fm_op(1.414, 0.50, 0.001, 0.90, 0.00, 0.60,  0.0, 0.18)
	t.reverb = 0.62
	t.volume = 0.80
	return t
}

// Swelling analog-style 4-op FM brass (Algo 2: feedback modulator + bright swell)
@(private)
preset_fm_brass :: proc() -> Timbre {
	t := default_fm_timbre(2)
	t.fm_ops[0] = default_fm_op(1.0, 0.95, 0.055, 0.50, 0.72, 0.25,  0.0, 0.0)
	t.fm_ops[1] = default_fm_op(1.0, 0.58, 0.075, 0.45, 0.48, 0.20, +4.0, 0.0)
	t.fm_ops[2] = default_fm_op(2.0, 0.36, 0.090, 0.35, 0.22, 0.18, -4.0, 0.0)
	t.fm_ops[3] = default_fm_op(1.0, 0.44, 0.040, 0.30, 0.35, 0.18,  0.0, 0.62)
	t.reverb = 0.34
	t.volume = 0.80
	return t
}

@(private)
default_ks_timbre :: proc(decay: f32 = 0.996, damping: f32 = 0.35, brightness: f32 = 0.75, pick_pos: f32 = 0.22) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .String
	t.ks = default_ks_spec(decay, damping, brightness, pick_pos)
	t.cutoff = 0
	t.volume = 0.88
	t.reverb = 0.30
	return t
}

// Steel-string acoustic guitar
@(private)
preset_ks_guitar :: proc() -> Timbre {
	t := default_ks_timbre(0.9965, 0.30, 0.80, 0.20)
	t.ks.release_damp = 0.55
	t.reverb = 0.34
	t.volume = 0.90
	return t
}

// Warm classical nylon guitar / lute
@(private)
preset_ks_nylon :: proc() -> Timbre {
	t := default_ks_timbre(0.9955, 0.56, 0.46, 0.34)
	t.ks.release_damp = 0.60
	t.reverb = 0.38
	t.volume = 0.92
	return t
}

// Concert harp (long shimmer, hollow middle pluck, lush reverb)
@(private)
preset_ks_harp :: proc() -> Timbre {
	t := default_ks_timbre(0.9982, 0.24, 0.62, 0.46)
	t.ks.release_damp = 0.15 // harp strings ring on after pluck
	t.reverb = 0.62
	t.volume = 0.88
	return t
}

// Deep fingerstyle plucked bass guitar
@(private)
preset_ks_bass :: proc() -> Timbre {
	t := default_ks_timbre(0.9950, 0.58, 0.40, 0.28)
	t.ks.release_damp = 0.80
	t.mono = true
	t.drive = 0.10
	t.reverb = 0.12
	t.volume = 0.95
	return t
}

// Crisp near-bridge koto / harpsichord pluck
@(private)
preset_ks_koto :: proc() -> Timbre {
	t := default_ks_timbre(0.9962, 0.14, 0.96, 0.10)
	t.ks.release_damp = 0.45
	t.reverb = 0.40
	t.volume = 0.88
	return t
}

// Karplus-Strong 1983 drum-blend snare / hand drum (probabilistic loop sign-flip)
@(private)
preset_ks_snare :: proc() -> Timbre {
	t := default_ks_timbre(0.985, 0.32, 0.92, 0.18)
	t.ks.drum_blend = 0.55
	t.ks.release_damp = 0.05
	t.reverb = 0.22
	t.volume = 0.92
	return t
}

// Karplus-Strong damped pitched hand drum / tabla
@(private)
preset_ks_tabla :: proc() -> Timbre {
	t := default_ks_timbre(0.992, 0.54, 0.55, 0.32)
	t.ks.drum_blend = 0.14
	t.ks.release_damp = 0.10
	t.reverb = 0.24
	t.volume = 0.92
	return t
}

// --- Pooled Karplus-Strong Delay Lines --------------------------------------

@(private)
ks_alloc_line :: proc(s: ^Synth) -> int {
	for &line, i in s.ks_lines {
		if !line.used {
			line.used = true
			return i
		}
	}
	append(&s.ks_lines, KS_Line{used = true})
	return len(s.ks_lines) - 1
}

@(private)
ks_release_line :: proc(s: ^Synth, slot: ^int) {
	if slot^ >= 0 && slot^ < len(s.ks_lines) {
		s.ks_lines[slot^].used = false
	}
	slot^ = -1
}

// Fills a string delay line with brightness-filtered, comb-plucked, DC-free noise.
@(private)
ks_excite :: proc(s: ^Synth, v: ^Synth_Voice) {
	if v.ks_slot < 0 {
		v.ks_slot = ks_alloc_line(s)
	}
	line := &s.ks_lines[v.ks_slot]
	for k in 0 ..< KS_MAX_DELAY do line.buf[k] = 0

	ks := &v.timbre.ks
	freq := 440.0 * math.pow(2.0, (v.note - 69.0) / 12.0)
	damp_delay := 0.5 * clamp(ks.damping, 0, 1)
	delay := clamp(f32(RATE) / max(freq, 24.0) - damp_delay, 2.0, f32(KS_MAX_DELAY - 2))
	period := clamp(int(math.ceil(delay)), 2, KS_MAX_DELAY - 2)

	// Deterministic per-note noise seed (gives natural tiny pluck variation)
	seed := u32(v.midi_note) * 2654435761 ~ u32(v.track + 1) * 2246822519 ~ u32(s.tick + 17) * 3266489917
	if seed == 0 do seed = 0x5A3C19F7
	v.ks_noise_reg = seed

	// 1. Brightness-shaped pluck noise burst
	tmp: [KS_MAX_DELAY]f32
	alpha := 0.08 + 0.92 * clamp(ks.brightness, 0, 1)
	lp: f32 = 0
	for i in 0 ..< period {
		seed ~= seed << 13
		seed ~= seed >> 17
		seed ~= seed << 5
		raw := f32(i32(seed)) * (1.0 / 2147483648.0)
		lp += alpha * (raw - lp)
		tmp[i] = lp
	}

	// 2. Pluck-position comb filter (models pick distance along string)
	pick_off := clamp(int(f32(period) * clamp(ks.pick_pos, 0.04, 0.50)), 1, max(period - 1, 1))
	pluck: [KS_MAX_DELAY]f32
	mean: f32 = 0
	for i in 0 ..< period {
		j := i - pick_off
		if j < 0 do j += period
		val := tmp[i] - tmp[j] * 0.85
		pluck[i] = val
		mean += val
	}
	mean /= f32(period)

	// 3. Remove DC offset and peak-normalize so every pluck has consistent energy
	peak: f32 = 1e-6
	for i in 0 ..< period {
		pluck[i] -= mean
		if abs(pluck[i]) > peak do peak = abs(pluck[i])
	}
	inv_peak := 0.90 / peak
	for i in 0 ..< period {
		pluck[i] *= inv_peak
	}

	// Place the full initial pluck burst behind v.ks_write so sample 0 reads it immediately
	line.buf[0] = pluck[period - 1]
	for i in 0 ..< period {
		line.buf[1 + i] = pluck[i]
	}

	v.ks_write = period + 1
	v.ks_delay = delay
	v.ks_prev = pluck[0]
	v.ks_dc_x = 0
	v.ks_dc_y = 0
	v.ks_energy = 1.0
	v.ks_released = false
}

// --- 4-Operator FM Rendering ------------------------------------------------

@(private)
fm_wave_sample :: #force_inline proc(w: Wave, phase_rad: f32) -> f32 {
	#partial switch w {
	case .Sine:
		return math.sin(phase_rad)
	case .Triangle:
		p := fract(phase_rad * (1.0 / (2.0 * math.PI)))
		return 1.0 - 4.0 * abs(p - 0.5)
	case .Saw:
		p := fract(phase_rad * (1.0 / (2.0 * math.PI)))
		return 2.0 * p - 1.0
	case .Square:
		return 1.0 if math.sin(phase_rad) >= 0 else -1.0
	}
	return math.sin(phase_rad)
}

@(private)
fm_eval_op :: proc(v: ^Synth_Voice, idx: int, base_pitch: f32, mod_rad: f32) -> f32 {
	op := &v.timbre.fm_ops[idx]
	if op.wave == .Off || op.level <= 0 || v.fm_stage[idx] == .Off {
		return 0
	}
	step_adsr(&v.fm_stage[idx], &v.fm_level[idx], v.fm_rel_step[idx], op.attack, op.decay, op.sustain, v.timbre.exponential)
	if v.fm_stage[idx] == .Off do return 0

	ratio := op.ratio if op.ratio > 0 else 1.0
	pitch := base_pitch + op.detune * 0.01
	freq := 440.0 * math.pow(2.0, (pitch - 69.0) / 12.0) * ratio
	dt := clamp(freq / RATE, 0.0, 0.48)

	ph := v.fm_phase[idx]
	v.fm_phase[idx] = ph + dt
	if v.fm_phase[idx] >= 1.0 do v.fm_phase[idx] -= 1.0

	// 2-sample averaged self-feedback prevents Nyquist instability at high feedback
	fb: f32 = 0
	if op.feedback > 0 {
		fb = (v.fm_fb1[idx] + v.fm_fb2[idx]) * 0.5 * op.feedback * 3.2
	}
	raw := fm_wave_sample(op.wave, ph * (2.0 * math.PI) + mod_rad + fb)
	v.fm_fb2[idx] = v.fm_fb1[idx]
	v.fm_fb1[idx] = raw

	vel_s := clamp(op.velocity_sens, 0, 1)
	vel_gain := (1.0 - vel_s) + vel_s * v.velocity
	return raw * v.fm_level[idx] * op.level * vel_gain
}

@(private)
fm_voice_render :: proc(v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	MOD :: f32(4.0 * math.PI)
	algo := clamp(v.timbre.fm_algorithm, 0, 7)

	o0, o1, o2, o3: f32
	switch algo {
	case 0: // 4 -> 3 -> 2 -> 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, o3 * MOD)
		o1 = fm_eval_op(v, 1, pitch, o2 * MOD)
		o0 = fm_eval_op(v, 0, pitch, o1 * MOD)
		sample = o0
	case 1: // (4 + 3) -> 2 -> 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, 0)
		o1 = fm_eval_op(v, 1, pitch, (o3 + o2) * MOD)
		o0 = fm_eval_op(v, 0, pitch, o1 * MOD)
		sample = o0
	case 2: // (4 + (3 -> 2)) -> 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, 0)
		o1 = fm_eval_op(v, 1, pitch, o2 * MOD)
		o0 = fm_eval_op(v, 0, pitch, (o3 + o1) * MOD)
		sample = o0
	case 3: // ((4 -> 3) + 2) -> 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, o3 * MOD)
		o1 = fm_eval_op(v, 1, pitch, 0)
		o0 = fm_eval_op(v, 0, pitch, (o2 + o1) * MOD)
		sample = o0
	case 4: // (4 -> 3) + (2 -> 1)
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, o3 * MOD)
		o1 = fm_eval_op(v, 1, pitch, 0)
		o0 = fm_eval_op(v, 0, pitch, o1 * MOD)
		sample = (o2 + o0) * 0.70710678
	case 5: // 4 -> (3 + 2 + 1)
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, o3 * MOD)
		o1 = fm_eval_op(v, 1, pitch, o3 * MOD)
		o0 = fm_eval_op(v, 0, pitch, o3 * MOD)
		sample = (o2 + o1 + o0) * 0.57735027
	case 6: // (4 -> 3) + 2 + 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, o3 * MOD)
		o1 = fm_eval_op(v, 1, pitch, 0)
		o0 = fm_eval_op(v, 0, pitch, 0)
		sample = (o2 + o1 + o0) * 0.57735027
	case 7: // 4 + 3 + 2 + 1
		o3 = fm_eval_op(v, 3, pitch, 0)
		o2 = fm_eval_op(v, 2, pitch, 0)
		o1 = fm_eval_op(v, 1, pitch, 0)
		o0 = fm_eval_op(v, 0, pitch, 0)
		sample = (o3 + o2 + o1 + o0) * 0.5
	}

	// Keep voice alive as long as any carrier operator is still running
	masks := FM_CARRIER_MASK
	mask := masks[algo]
	for k in 0 ..< 4 {
		if (mask & (1 << u8(k))) != 0 && v.fm_stage[k] != .Off {
			return sample, true
		}
	}
	return sample, false
}

// --- Karplus-Strong String Rendering ----------------------------------------

@(private)
ks_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	if v.ks_slot < 0 || v.ks_slot >= len(s.ks_lines) {
		return 0, false
	}
	line := &s.ks_lines[v.ks_slot]
	ks := &v.timbre.ks

	freq := 440.0 * math.pow(2.0, (pitch - 69.0) / 12.0)
	a := 0.5 * clamp(ks.damping, 0.0, 1.0) // lowpass coefficient & exact low-freq group delay
	delay := clamp(f32(RATE) / max(freq, 24.0) - a, 2.0, f32(KS_MAX_DELAY - 2))
	v.ks_delay = delay

	d_int := int(math.floor(delay))
	d_frac := delay - f32(d_int)
	idx0 := (v.ks_write - d_int) & (KS_MAX_DELAY - 1)
	idx1 := (idx0 - 1) & (KS_MAX_DELAY - 1)
	delayed := line.buf[idx0] * (1.0 - d_frac) + line.buf[idx1] * d_frac

	// Lowpass string absorption filter: (1 - a) * x[n] + a * x[n-1]
	filtered := (1.0 - a) * delayed + a * v.ks_prev
	v.ks_prev = delayed

	// Pitch-compensated decay so bass and treble decay musically in seconds
	base_decay := clamp(ks.decay, 0.85, 0.9998)
	rho := math.pow(base_decay, 261.6256 / max(freq, 40.0))
	rho = clamp(rho, 0.82, 0.9997)
	if v.ks_released {
		rho *= (1.0 - 0.14 * clamp(ks.release_damp, 0.0, 1.0))
	}
	next_val := filtered * rho

	// Karplus-Strong 1983 drum algorithm: probabilistic loop sign flip
	if ks.drum_blend > 0.001 {
		seed := v.ks_noise_reg
		seed ~= seed << 13
		seed ~= seed >> 17
		seed ~= seed << 5
		v.ks_noise_reg = seed
		// drum_blend == 1.0 -> 50% sign flip (maximum drumhead/snare chaos)
		thresh := u32(clamp(ks.drum_blend, 0.0, 1.0) * 32768.0)
		if (seed & 0xFFFF) < thresh {
			next_val = -next_val
		}
	}

	// Optional continuous bow / e-bow sustain excitation while key is held
	if !v.ks_released && ks.sustain_drive > 0 {
		seed := v.ks_noise_reg
		seed ~= seed << 13
		seed ~= seed >> 17
		seed ~= seed << 5
		v.ks_noise_reg = seed
		bow := f32(i32(seed)) * (1.0 / 2147483648.0) * ks.sustain_drive * 0.065
		next_val = math.tanh(next_val + bow)
	}

	line.buf[v.ks_write] = next_val
	v.ks_write = (v.ks_write + 1) & (KS_MAX_DELAY - 1)

	// Gentle 1-pole DC blocker (~15 Hz) so long sustains stay centered at 0
	dc_out := delayed - v.ks_dc_x + 0.998 * v.ks_dc_y
	v.ks_dc_x = delayed
	v.ks_dc_y = dc_out

	// Track decaying string energy to retire silent voices automatically
	v.ks_energy = v.ks_energy * 0.9985 + abs(dc_out) * 0.0015
	if v.ks_energy < 1e-5 && (v.ks_released || ks.sustain_drive <= 0) {
		ks_release_line(s, &v.ks_slot)
		return 0, false
	}
	return dc_out * v.velocity, true
}
