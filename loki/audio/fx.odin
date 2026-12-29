// loki/audio/fx.odin:
// Complete per-track & master stereo FX rack for loki:audio.
// All 11 FX types with lazy buffer allocation (zero overhead when unused):
//   0. Drive    - Tube / HardClip / Fuzz / Foldback distortion + post tone
//   1. Eq       - 3-band stereo EQ (low shelf, mid peaking bell, high shelf)
//   2. Comp     - Soft-knee stereo compressor / limiter + sidechain_track ducking
//   3. Crush    - Bitcrusher & fractional sample-rate reducer
//   4. Tremolo  - Tremolo / stereo auto-pan / audio-rate ring modulator
//   5. Phaser   - 2..6 stage stereo allpass phaser
//   6. Filter   - Stereo SVF filter (LP24/LP12/BP/HP) + LFO & auto-wah envelope
//   7. Width    - Mid/Side stereo width + mono-below-Hz bass tightening
//   8. Delay    - Stereo / ping-pong / tempo-synced damped tape delay (lazy)
//   9. Chorus   - Stereo chorus & flanger with quadrature LFO (lazy)
//  10. Reverb   - Per-track stereo Freeverb with pre-delay & low-cut (lazy)
package loki_audio

import "base:runtime"
import "core:math"
import "core:slice"

FX_DELAY_MAX_SAMPLES  :: RATE * 2    // 2.0 seconds per channel
FX_CHORUS_MAX_SAMPLES :: 4096        // ~85 ms per channel
FX_PREDELAY_MAX       :: RATE / 6    // ~166 ms max reverb pre-delay

Fx_Type :: enum i32 {
	Drive     = 0,
	Eq        = 1,
	Comp      = 2,
	Crush     = 3,
	Tremolo   = 4,
	Phaser    = 5,
	Filter    = 6,
	Width     = 7,
	Delay     = 8,
	Chorus    = 9,
	Reverb    = 10,
	Spatial   = 11,
	Pitch     = 12,
	Shimmer   = 13,
	Body      = 14,
	Tape      = 15,
	Transient = 16,
	Limiter   = 17,
	Formant   = 18,
}

Drive_Mode :: enum i32 {
	Tube     = 0,
	HardClip = 1,
	Fuzz     = 2,
	Foldback = 3,
}

Fx_Spec :: struct {
	type:            Fx_Type,
	bypass:          bool,
	mix:             f32, // 0..1 wet/dry blend (reverb uses wet)

	// Drive
	drive:           f32,
	drive_mode:      Drive_Mode,
	tone:            f32,

	// 3-Band EQ
	low_db:          f32,
	mid_db:          f32,
	high_db:         f32,
	low_freq:        f32,
	mid_freq:        f32,
	high_freq:       f32,
	mid_q:           f32,

	// Compressor / Limiter / Sidechain
	threshold_db:    f32,
	ratio:           f32,
	attack:          f32,
	release:         f32,
	makeup_db:       f32,
	sidechain_track: int, // < 0: self; >= 0: key off another track

	// Bitcrusher
	bits:            f32,
	downsample:      f32,

	// Tremolo / Auto-Pan / Ring Mod & shared LFO
	rate:            f32,
	depth:           f32,
	stereo_phase:    f32,

	// Phaser & shared feedback/freq
	feedback:        f32,
	base_freq:       f32,
	stages:          int,

	// Filter / Auto-Wah
	filter_mode:     Filter_Mode,
	cutoff:          f32,
	resonance:       f32,
	lfo_rate:        f32,
	lfo_depth:       f32, // octaves
	env_depth:       f32, // octaves (-4..+4)

	// Stereo Width
	width:           f32,
	mono_below_hz:   f32,

	// Delay
	time_l:          f32, // seconds (or beats when tempo_sync == true)
	time_r:          f32,
	damping:         f32,
	ping_pong:       bool,
	tempo_sync:      bool,

	// Chorus / Flanger
	depth_ms:        f32,
	base_ms:         f32,

	// Reverb
	room:            f32,
	pre_delay:       f32,
	low_cut:         f32,

	// 3D Spatializer
	pos_x:           f32,
	pos_y:           f32,
	pos_z:           f32,
	ref_dist:        f32,
	max_dist:        f32,
	rolloff:         f32,
	doppler:         f32,

	// Pitch Shifter & Shimmer Reverb
	semitones:       f32,
	cents:           f32,
	shimmer:         f32,

	// Acoustic Body / Guitar Cab
	body_kind:       Body_Kind,

	// Tape / Lo-Fi Vinyl
	wow:             f32,
	flutter:         f32,
	warmth:          f32,
	hiss:            f32,
	crackle:         f32,

	// Transient Shaper
	attack_gain:     f32,
	sustain_gain:    f32,

	// Lookahead Limiter
	ceiling_db:      f32,

	// Formant Vowel Filter
	formant_vowel:   f32,
	formant_shift:   f32,
}

@(private)
Biquad :: struct {
	b0, b1, b2, a1, a2: f32,
	z1, z2:             [2]f32, // stereo DF-II transposed state
}

@(private)
Fx_Node :: struct {
	id:              int,
	spec:            Fx_Spec,
	amount:          f32, // 0 bypassed .. 1 on; bypassing fades it

	// Drive post-tone LP state
	tone_lp:         [2]f32,

	// 3-band EQ biquads
	eq:              [3]Biquad,

	// Compressor envelope
	comp_env:        f32,

	// Bitcrusher hold state
	crush_phase:     f32,
	crush_hold:      [2]f32,

	// Shared LFO phase (Tremolo, Phaser, Filter, Chorus)
	lfo_phase:       f32,

	// Phaser 6-stage allpass memory per side + feedback store
	ph_ap:           [2][6]f32,
	ph_fb:           [2]f32,

	// Filter SVF stereo state (2 cascaded stages for 24dB/oct) + envelope follower
	flt_ic1:         [2][2]f32,
	flt_ic2:         [2][2]f32,
	flt_env:         f32,

	// Stereo Width low-pass crossover state
	width_lp:        [2]f32,

	// Delay (lazily allocated)
	dly_buf:         [2][]f32,
	dly_write:       int,
	dly_lp:          [2]f32,
	dly_cur_l:       f32,
	dly_cur_r:       f32,

	// Chorus / Flanger (lazily allocated)
	cho_buf:         [2][]f32,
	cho_write:       int,
	cho_fb:          [2]f32,

	// Per-track Reverb (lazily allocated)
	rev:             ^Reverb,
	rev_pre:         []f32,
	rev_pre_idx:     int,
	rev_hp_x:        f32,
	rev_hp_y:        f32,

	// 3D Spatializer ITD + air-absorption state
	spat_buf:        [2][FX_SPATIAL_ITD_BUF]f32,
	spat_w:          int,
	spat_lp:         [2]f32,
	spat_dist_prev:  f32,
	spat_dop_del:    f32,

	// Pitch Shifter & Shimmer Reverb (lazily allocated)
	pitch_buf:       [2][]f32,
	pitch_w:         int,
	pitch_ph:        f32,
	shim_fb:         [2]f32,

	// Acoustic Body / Cab 4-biquad bank
	body_bq:         [4]Biquad,

	// Tape / Lo-Fi Vinyl (lazily allocated)
	tape_buf:        [2][]f32,
	tape_w:          int,
	tape_wow_ph:     f32,
	tape_flut_ph:    f32,
	tape_lp:         [2]f32,
	tape_noise:      u32,
	tape_pink:       f32,

	// Transient Shaper envelopes
	trans_fast:      f32,
	trans_med:       f32,
	trans_slow:      f32,

	// Lookahead Limiter (lazily allocated)
	lim_buf:         [2][]f32,
	lim_idx:         int,
	lim_env:         f32,
	lim_gain:        f32,

	// Formant 3-band SVF stereo state
	form_ic1:        [2][3]f32,
	form_ic2:        [2][3]f32,
}

// --- Constructors / Defaults ------------------------------------------------

@(private)
default_fx_drive :: proc(drive: f32 = 0.4, mode: Drive_Mode = .Tube, tone: f32 = 0.7, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type       = .Drive,
		mix        = clamp(mix, 0, 1),
		drive      = clamp(drive, 0, 1),
		drive_mode = mode,
		tone       = clamp(tone, 0, 1),
	}
}

@(private)
default_fx_eq :: proc(low_db: f32 = 0, mid_db: f32 = 0, high_db: f32 = 0, low_freq: f32 = 120, mid_freq: f32 = 1000, high_freq: f32 = 6000, mid_q: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type      = .Eq,
		mix       = 1.0,
		low_db    = clamp(low_db, -24, 24),
		mid_db    = clamp(mid_db, -24, 24),
		high_db   = clamp(high_db, -24, 24),
		low_freq  = clamp(low_freq, 20, 1200),
		mid_freq  = clamp(mid_freq, 80, 14000),
		high_freq = clamp(high_freq, 1000, 18000),
		mid_q     = clamp(mid_q, 0.2, 10.0),
	}
}

@(private)
default_fx_comp :: proc(threshold_db: f32 = -14.0, ratio: f32 = 4.0, attack: f32 = 0.01, release: f32 = 0.12, makeup_db: f32 = 0.0, sidechain_track: int = -1, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type            = .Comp,
		mix             = clamp(mix, 0, 1),
		threshold_db    = clamp(threshold_db, -60, 0),
		ratio           = clamp(ratio, 1.0, 40.0),
		attack          = clamp(attack, 0.0005, 0.5),
		release         = clamp(release, 0.01, 2.0),
		makeup_db       = clamp(makeup_db, -12, 24),
		sidechain_track = sidechain_track,
	}
}

@(private)
default_fx_crush :: proc(bits: f32 = 8.0, downsample: f32 = 4.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type       = .Crush,
		mix        = clamp(mix, 0, 1),
		bits       = clamp(bits, 1.0, 24.0),
		downsample = clamp(downsample, 1.0, 64.0),
	}
}

@(private)
default_fx_tremolo :: proc(rate: f32 = 4.5, depth: f32 = 0.7, stereo_phase: f32 = 0.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type         = .Tremolo,
		mix          = clamp(mix, 0, 1),
		rate         = clamp(rate, 0.05, 2000.0),
		depth        = clamp(depth, 0, 1),
		stereo_phase = clamp(stereo_phase, 0, 1),
	}
}

@(private)
default_fx_phaser :: proc(rate: f32 = 0.6, depth: f32 = 0.75, feedback: f32 = 0.5, base_freq: f32 = 400.0, stages: int = 4, mix: f32 = 0.5) -> Fx_Spec {
	return Fx_Spec{
		type      = .Phaser,
		mix       = clamp(mix, 0, 1),
		rate      = clamp(rate, 0.02, 12.0),
		depth     = clamp(depth, 0, 1),
		feedback  = clamp(feedback, -0.88, 0.88),
		base_freq = clamp(base_freq, 60.0, 4000.0),
		stages    = clamp(stages, 2, 6),
	}
}

@(private)
default_fx_filter :: proc(mode: Filter_Mode = .LowPass12, cutoff: f32 = 1200.0, resonance: f32 = 0.45, lfo_rate: f32 = 0.0, lfo_depth: f32 = 0.0, env_depth: f32 = 0.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type        = .Filter,
		mix         = clamp(mix, 0, 1),
		filter_mode = mode,
		cutoff      = clamp(cutoff, 20.0, 18000.0),
		resonance   = clamp(resonance, 0, 0.96),
		lfo_rate    = clamp(lfo_rate, 0, 20.0),
		lfo_depth   = clamp(lfo_depth, 0, 4.0),
		env_depth   = clamp(env_depth, -4.0, 4.0),
	}
}

@(private)
default_fx_width :: proc(width: f32 = 1.3, mono_below_hz: f32 = 120.0, mix: f32 = 1.0) -> Fx_Spec {
	return Fx_Spec{
		type          = .Width,
		mix           = clamp(mix, 0, 1),
		width         = clamp(width, 0.0, 2.5),
		mono_below_hz = clamp(mono_below_hz, 0.0, 800.0),
	}
}

@(private)
default_fx_delay :: proc(time_l: f32 = 0.375, time_r: f32 = 0.375, feedback: f32 = 0.45, damping: f32 = 0.35, ping_pong: bool = false, tempo_sync: bool = false, mix: f32 = 0.30) -> Fx_Spec {
	return Fx_Spec{
		type       = .Delay,
		mix        = clamp(mix, 0, 1),
		time_l     = clamp(time_l, 0.005, 2.0),
		time_r     = clamp(time_r, 0.005, 2.0),
		feedback   = clamp(feedback, 0.0, 0.96),
		damping    = clamp(damping, 0.0, 0.95),
		ping_pong  = ping_pong,
		tempo_sync = tempo_sync,
	}
}

@(private)
default_fx_chorus :: proc(rate: f32 = 0.8, depth_ms: f32 = 3.5, base_ms: f32 = 12.0, feedback: f32 = 0.15, mix: f32 = 0.45) -> Fx_Spec {
	return Fx_Spec{
		type     = .Chorus,
		mix      = clamp(mix, 0, 1),
		rate     = clamp(rate, 0.05, 10.0),
		depth_ms = clamp(depth_ms, 0.1, 20.0),
		base_ms  = clamp(base_ms, 0.5, 45.0),
		feedback = clamp(feedback, -0.88, 0.88),
	}
}

@(private)
default_fx_flanger :: proc(rate: f32 = 0.35, depth_ms: f32 = 2.0, base_ms: f32 = 2.5, feedback: f32 = 0.65, mix: f32 = 0.50) -> Fx_Spec {
	return default_fx_chorus(rate, depth_ms, base_ms, feedback, mix)
}

@(private)
default_fx_reverb :: proc(room: f32 = 0.72, damping: f32 = 0.40, wet: f32 = 0.32, pre_delay: f32 = 0.015, low_cut: f32 = 120.0) -> Fx_Spec {
	return Fx_Spec{
		type      = .Reverb,
		mix       = clamp(wet, 0, 1),
		room      = clamp(room, 0, 1),
		damping   = clamp(damping, 0, 1),
		pre_delay = clamp(pre_delay, 0, 0.15),
		low_cut   = clamp(low_cut, 0, 1000.0),
	}
}

// --- Lifecycle & Lazy Buffer Allocation -------------------------------------

@(private)
biquad_low_shelf :: proc(b: ^Biquad, freq, db: f32) {
	if abs(db) < 0.01 {
		b.b0, b.b1, b.b2, b.a1, b.a2 = 1, 0, 0, 0, 0
		return
	}
	A := math.pow(10.0, db / 40.0)
	w0 := 2.0 * math.PI * clamp(freq, 20.0, RATE * 0.45) / RATE
	cs := math.cos(w0)
	sn := math.sin(w0)
	alpha := sn * (f32(math.SQRT_TWO) * 0.5) // S = 1.0
	sq := 2.0 * math.sqrt(A) * alpha
	a0 := (A + 1) + (A - 1) * cs + sq
	b.b0 = (A * ((A + 1) - (A - 1) * cs + sq)) / a0
	b.b1 = (2 * A * ((A - 1) - (A + 1) * cs)) / a0
	b.b2 = (A * ((A + 1) - (A - 1) * cs - sq)) / a0
	b.a1 = (-2 * ((A - 1) + (A + 1) * cs)) / a0
	b.a2 = ((A + 1) + (A - 1) * cs - sq) / a0
}

@(private)
biquad_high_shelf :: proc(b: ^Biquad, freq, db: f32) {
	if abs(db) < 0.01 {
		b.b0, b.b1, b.b2, b.a1, b.a2 = 1, 0, 0, 0, 0
		return
	}
	A := math.pow(10.0, db / 40.0)
	w0 := 2.0 * math.PI * clamp(freq, 20.0, RATE * 0.45) / RATE
	cs := math.cos(w0)
	sn := math.sin(w0)
	alpha := sn * (f32(math.SQRT_TWO) * 0.5)
	sq := 2.0 * math.sqrt(A) * alpha
	a0 := (A + 1) - (A - 1) * cs + sq
	b.b0 = (A * ((A + 1) + (A - 1) * cs + sq)) / a0
	b.b1 = (-2 * A * ((A - 1) + (A + 1) * cs)) / a0
	b.b2 = (A * ((A + 1) + (A - 1) * cs - sq)) / a0
	b.a1 = (2 * ((A - 1) - (A + 1) * cs)) / a0
	b.a2 = ((A + 1) - (A - 1) * cs - sq) / a0
}

@(private)
biquad_peaking :: proc(b: ^Biquad, freq, db, q: f32) {
	if abs(db) < 0.01 {
		b.b0, b.b1, b.b2, b.a1, b.a2 = 1, 0, 0, 0, 0
		return
	}
	A := math.pow(10.0, db / 40.0)
	w0 := 2.0 * math.PI * clamp(freq, 20.0, RATE * 0.45) / RATE
	cs := math.cos(w0)
	sn := math.sin(w0)
	alpha := sn / (2.0 * clamp(q, 0.2, 10.0))
	a0 := 1.0 + alpha / A
	b.b0 = (1.0 + alpha * A) / a0
	b.b1 = (-2.0 * cs) / a0
	b.b2 = (1.0 - alpha * A) / a0
	b.a1 = (-2.0 * cs) / a0
	b.a2 = (1.0 - alpha / A) / a0
}

@(private)
biquad_step :: #force_inline proc(b: ^Biquad, x: f32, ch: int) -> f32 {
	y := b.b0 * x + b.z1[ch]
	b.z1[ch] = b.b1 * x - b.a1 * y + b.z2[ch]
	b.z2[ch] = b.b2 * x - b.a2 * y
	return y
}

@(private)
fx_node_init :: proc(n: ^Fx_Node, id: int, spec: Fx_Spec) {
	n.id = id
	n.spec = spec
	n.amount = 0 if spec.bypass else 1
	n.dly_cur_l = clamp(spec.time_l * RATE, 1.0, f32(FX_DELAY_MAX_SAMPLES - 2))
	n.dly_cur_r = clamp(spec.time_r * RATE, 1.0, f32(FX_DELAY_MAX_SAMPLES - 2))
	fx_node_configure(n, spec)
}

@(private)
fx_node_configure :: proc(n: ^Fx_Node, spec: Fx_Spec) {
	a := runtime.heap_allocator()
	n.spec = spec

	#partial switch spec.type {
	case .Eq:
		biquad_low_shelf(&n.eq[0], spec.low_freq, spec.low_db)
		biquad_peaking(&n.eq[1], spec.mid_freq, spec.mid_db, spec.mid_q)
		biquad_high_shelf(&n.eq[2], spec.high_freq, spec.high_db)
	case .Delay:
		if len(n.dly_buf[0]) == 0 {
			n.dly_buf[0] = make([]f32, FX_DELAY_MAX_SAMPLES, a)
			n.dly_buf[1] = make([]f32, FX_DELAY_MAX_SAMPLES, a)
		}
	case .Chorus:
		if len(n.cho_buf[0]) == 0 {
			n.cho_buf[0] = make([]f32, FX_CHORUS_MAX_SAMPLES, a)
			n.cho_buf[1] = make([]f32, FX_CHORUS_MAX_SAMPLES, a)
		}
	case .Reverb:
		if n.rev == nil {
			n.rev = new(Reverb, a)
			reverb_init(n.rev)
		}
		if len(n.rev_pre) == 0 {
			n.rev_pre = make([]f32, FX_PREDELAY_MAX, a)
		}
		reverb_set(n.rev, spec.room, spec.damping, spec.mix)
	case:
		fx_ext_configure(n, spec)
	}
}

@(private)
fx_node_destroy :: proc(n: ^Fx_Node) {
	a := runtime.heap_allocator()
	if len(n.dly_buf[0]) > 0 {
		delete(n.dly_buf[0], a)
		delete(n.dly_buf[1], a)
		n.dly_buf = {}
	}
	if len(n.cho_buf[0]) > 0 {
		delete(n.cho_buf[0], a)
		delete(n.cho_buf[1], a)
		n.cho_buf = {}
	}
	if n.rev != nil {
		reverb_destroy(n.rev)
		free(n.rev, a)
		n.rev = nil
	}
	if len(n.rev_pre) > 0 {
		delete(n.rev_pre, a)
		n.rev_pre = nil
	}
	fx_ext_destroy(n)
}

@(private)
fx_chain_destroy :: proc(chain: ^[dynamic]Fx_Node) {
	for &n in chain^ do fx_node_destroy(&n)
	delete(chain^)
	chain^ = nil
}

// --- Per-Sample Stereo FX Processing ----------------------------------------

@(private)
fx_drive_sample :: #force_inline proc(x, drive: f32, mode: Drive_Mode) -> f32 {
	switch mode {
	case .Tube:
		return shape(x, drive)
	case .HardClip:
		g := 1.0 + drive * 18.0
		return clamp(x * g, -0.85, 0.85)
	case .Fuzz:
		g := 1.0 + drive * 42.0
		// Asymmetric fuzzy clipping with subtle octave-up harmonic bite
		y := x * g
		if y > 0 {
			y = math.tanh(y * 1.4)
		} else {
			y = math.tanh(y * 0.85) * 0.85
		}
		return y * 0.72
	case .Foldback:
		g := 1.0 + drive * 6.5
		return math.sin(x * g * (math.PI * 0.5)) * 0.85
	}
	return x
}

@(private)
fx_svf_stereo :: #force_inline proc(x, fc, res: f32, mode: Filter_Mode, ic1, ic2: ^f32) -> f32 {
	g := math.tan(math.PI * clamp(fc, 20.0, RATE * 0.44) / RATE)
	k := 2.0 - 1.94 * clamp(res, 0.0, 0.96)
	a1 := 1.0 / (1.0 + g * (g + k))
	a2 := g * a1
	a3 := g * a2
	v3 := x - ic2^
	v1 := a1 * ic1^ + a2 * v3
	v2 := ic2^ + a2 * ic1^ + a3 * v3
	ic1^ = math.tanh(2.0 * v1 - ic1^)
	ic2^ = math.tanh(2.0 * v2 - ic2^)
	switch mode {
	case .LowPass24, .LowPass12: return v2
	case .BandPass:              return v1
	case .HighPass:              return x - k * v1 - v2
	}
	return v2
}

// What a slot remembers of the sound: gone once it is bypassed, so that switching it
// back on doesn't play the end of an old echo.
@(private)
fx_node_forget :: proc(n: ^Fx_Node) {
	n.tone_lp = {}
	for &b in n.eq do b.z1, b.z2 = {}, {}
	n.comp_env = 0
	n.crush_phase, n.crush_hold = 0, {}
	n.ph_ap, n.ph_fb = {}, {}
	n.flt_ic1, n.flt_ic2, n.flt_env = {}, {}, 0
	n.width_lp = {}
	for side in 0 ..< 2 {
		slice.zero(n.dly_buf[side])
		slice.zero(n.cho_buf[side])
	}
	n.dly_lp = {}
	n.cho_fb = {}
	if n.rev != nil {
		for side in 0 ..< 2 {
			for &c in n.rev.combs[side] {
				slice.zero(c.buf)
				c.store = 0
			}
			for &p in n.rev.alls[side] do slice.zero(p.buf)
		}
	}
	slice.zero(n.rev_pre)
	n.rev_hp_x, n.rev_hp_y = 0, 0
	fx_ext_forget(n)
}

// One slot, faded in or out over 10 ms when it is bypassed or switched back on.
@(private)
fx_node_process :: proc(s: ^Synth, n: ^Fx_Node, l, r: ^f32) {
	STEP :: 1.0 / (0.010 * RATE)
	if n.spec.bypass {
		if n.amount <= 0 do return
		n.amount -= STEP
		if n.amount <= 0 {
			n.amount = 0
			fx_node_forget(n)
			return
		}
	} else if n.amount < 1 {
		n.amount = min(n.amount + STEP, 1)
	}
	if n.amount >= 1 {
		fx_node_apply(s, n, l, r)
		return
	}
	dry_l, dry_r := l^, r^
	fx_node_apply(s, n, l, r)
	l^ = dry_l + (l^ - dry_l) * n.amount
	r^ = dry_r + (r^ - dry_r) * n.amount
}

@(private)
fx_node_apply :: proc(s: ^Synth, n: ^Fx_Node, l, r: ^f32) {
	sp := &n.spec
	in_l := l^
	in_r := r^
	wet_l := in_l
	wet_r := in_r
	mix := clamp(sp.mix, 0, 1)

	switch sp.type {
	case .Drive:
		drv := clamp(sp.drive, 0, 1)
		if drv > 0.001 {
			wet_l = fx_drive_sample(in_l, drv, sp.drive_mode)
			wet_r = fx_drive_sample(in_r, drv, sp.drive_mode)
		}
		// Post-distortion tone control (1-pole LP from ~700 Hz to wide open)
		if sp.tone < 0.98 {
			fc := 700.0 * math.pow(24.0, clamp(sp.tone, 0, 1))
			alpha := clamp(1.0 - math.exp(-2.0 * math.PI * fc / RATE), 0.02, 1.0)
			n.tone_lp[0] += alpha * (wet_l - n.tone_lp[0])
			n.tone_lp[1] += alpha * (wet_r - n.tone_lp[1])
			wet_l = n.tone_lp[0]
			wet_r = n.tone_lp[1]
		}
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Eq:
		wet_l = biquad_step(&n.eq[0], wet_l, 0)
		wet_l = biquad_step(&n.eq[1], wet_l, 0)
		wet_l = biquad_step(&n.eq[2], wet_l, 0)
		wet_r = biquad_step(&n.eq[0], wet_r, 1)
		wet_r = biquad_step(&n.eq[1], wet_r, 1)
		wet_r = biquad_step(&n.eq[2], wet_r, 1)
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Comp:
		det: f32
		if sp.sidechain_track >= 0 && sp.sidechain_track < len(s.tracks) {
			det = s.tracks[sp.sidechain_track].sc_level
		} else {
			det = max(abs(in_l), abs(in_r))
		}
		atk_c := math.exp(-1.0 / (max(sp.attack, 0.0005) * RATE))
		rel_c := math.exp(-1.0 / (max(sp.release, 0.01) * RATE))
		if det > n.comp_env {
			n.comp_env = atk_c * n.comp_env + (1.0 - atk_c) * det
		} else {
			n.comp_env = rel_c * n.comp_env + (1.0 - rel_c) * det
		}
		in_db := 20.0 * math.log10(max(n.comp_env, 1e-6))
		thresh := sp.threshold_db
		ratio := max(sp.ratio, 1.0)
		KNEE :: f32(6.0)
		gr_db: f32 = 0
		diff := in_db - thresh
		if diff > KNEE * 0.5 {
			gr_db = (1.0 - 1.0 / ratio) * diff
		} else if diff > -KNEE * 0.5 {
			u := diff + KNEE * 0.5
			gr_db = (1.0 - 1.0 / ratio) * (u * u) / (2.0 * KNEE)
		}
		gain := math.pow(10.0, (sp.makeup_db - gr_db) / 20.0)
		wet_l = in_l * gain
		wet_r = in_r * gain
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Crush:
		ds := clamp(sp.downsample, 1.0, 64.0)
		n.crush_phase += 1.0 / ds
		if n.crush_phase >= 1.0 {
			n.crush_phase -= 1.0
			levels := math.pow(2.0, clamp(sp.bits, 1.0, 24.0) - 1.0)
			inv_l := 1.0 / levels
			n.crush_hold[0] = math.round(in_l * levels) * inv_l
			n.crush_hold[1] = math.round(in_r * levels) * inv_l
		}
		l^ = in_l * (1 - mix) + n.crush_hold[0] * mix
		r^ = in_r * (1 - mix) + n.crush_hold[1] * mix

	case .Tremolo:
		rate := clamp(sp.rate, 0.05, 2000.0)
		n.lfo_phase += rate / RATE
		if n.lfo_phase >= 1.0 do n.lfo_phase -= 1.0
		ph_l := n.lfo_phase * (2.0 * math.PI)
		ph_r := (n.lfo_phase + sp.stereo_phase) * (2.0 * math.PI)
		dep := clamp(sp.depth, 0, 1)
		if rate > 25.0 {
			// Audio-rate bipolar ring modulator
			wet_l = in_l * (1.0 - dep + dep * math.sin(ph_l))
			wet_r = in_r * (1.0 - dep + dep * math.sin(ph_r))
		} else {
			// Smooth tremolo / stereo auto-pan
			gl := 1.0 - dep * (0.5 + 0.5 * math.sin(ph_l))
			gr := 1.0 - dep * (0.5 + 0.5 * math.sin(ph_r))
			wet_l = in_l * gl
			wet_r = in_r * gr
		}
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Phaser:
		rate := clamp(sp.rate, 0.02, 12.0)
		n.lfo_phase += rate / RATE
		if n.lfo_phase >= 1.0 do n.lfo_phase -= 1.0
		stages := clamp(sp.stages, 2, 6)
		fb := clamp(sp.feedback, -0.88, 0.88)
		dep := clamp(sp.depth, 0, 1)
		bf := clamp(sp.base_freq, 60.0, 4000.0)

		ins := [2]f32{in_l, in_r}
		outs: [2]f32
		for side in 0 ..< 2 {
			ph := (n.lfo_phase + f32(side) * 0.25) * (2.0 * math.PI)
			mod := 0.5 + 0.5 * math.sin(ph)
			fc := clamp(bf * math.pow(1.0 + 7.5 * dep, mod), 40.0, 14000.0)
			t := math.tan(math.PI * fc / RATE)
			a := (t - 1.0) / (t + 1.0)

			sig := math.tanh(ins[side] + n.ph_fb[side] * fb)
			for st in 0 ..< stages {
				y := -a * sig + n.ph_ap[side][st]
				n.ph_ap[side][st] = sig + a * y
				sig = y
			}
			n.ph_fb[side] = sig
			outs[side] = sig
		}
		l^ = in_l * (1 - mix) + outs[0] * mix
		r^ = in_r * (1 - mix) + outs[1] * mix

	case .Filter:
		oct_mod: f32 = 0
		if sp.lfo_rate > 0 && sp.lfo_depth != 0 {
			n.lfo_phase += clamp(sp.lfo_rate, 0, 20.0) / RATE
			if n.lfo_phase >= 1.0 do n.lfo_phase -= 1.0
			oct_mod += math.sin(n.lfo_phase * 2.0 * math.PI) * sp.lfo_depth
		}
		if sp.env_depth != 0 {
			peak := max(abs(in_l), abs(in_r))
			if peak > n.flt_env {
				n.flt_env += 0.025 * (peak - n.flt_env)
			} else {
				n.flt_env += 0.0008 * (peak - n.flt_env)
			}
			oct_mod += min(n.flt_env * 2.4, 1.5) * sp.env_depth
		}
		fc := clamp(sp.cutoff * math.pow(2.0, oct_mod), 25.0, RATE * 0.44)
		res := clamp(sp.resonance, 0, 0.96)
		wet_l = fx_svf_stereo(in_l, fc, res, sp.filter_mode, &n.flt_ic1[0][0], &n.flt_ic2[0][0])
		wet_r = fx_svf_stereo(in_r, fc, res, sp.filter_mode, &n.flt_ic1[1][0], &n.flt_ic2[1][0])
		if sp.filter_mode == .LowPass24 {
			wet_l = fx_svf_stereo(wet_l, fc, res * 0.5, .LowPass12, &n.flt_ic1[0][1], &n.flt_ic2[0][1])
			wet_r = fx_svf_stereo(wet_r, fc, res * 0.5, .LowPass12, &n.flt_ic1[1][1], &n.flt_ic2[1][1])
		}
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Width:
		w := clamp(sp.width, 0.0, 2.5)
		if sp.mono_below_hz > 20.0 {
			alpha := clamp(1.0 - math.exp(-2.0 * math.PI * sp.mono_below_hz / RATE), 0.001, 0.5)
			n.width_lp[0] += alpha * (in_l - n.width_lp[0])
			n.width_lp[1] += alpha * (in_r - n.width_lp[1])
			low_mono := (n.width_lp[0] + n.width_lp[1]) * 0.5
			hi_l := in_l - n.width_lp[0]
			hi_r := in_r - n.width_lp[1]
			mid := (hi_l + hi_r) * 0.5
			side := (hi_l - hi_r) * 0.5 * w
			wet_l = low_mono + mid + side
			wet_r = low_mono + mid - side
		} else {
			mid := (in_l + in_r) * 0.5
			side := (in_l - in_r) * 0.5 * w
			wet_l = mid + side
			wet_r = mid - side
		}
		l^ = in_l * (1 - mix) + wet_l * mix
		r^ = in_r * (1 - mix) + wet_r * mix

	case .Delay:
		if len(n.dly_buf[0]) == 0 do return
		tl_sec := sp.time_l
		tr_sec := sp.time_r
		if sp.tempo_sync {
			sec_per_beat := f32(60.0 / max(s.music_bpm, 20.0))
			tl_sec *= sec_per_beat
			tr_sec *= sec_per_beat
		}
		target_l := clamp(tl_sec * RATE, 1.0, f32(FX_DELAY_MAX_SAMPLES - 2))
		target_r := clamp(tr_sec * RATE, 1.0, f32(FX_DELAY_MAX_SAMPLES - 2))
		// Smooth delay-time glide avoids clicks when tweaking time live
		n.dly_cur_l += 0.002 * (target_l - n.dly_cur_l)
		n.dly_cur_r += 0.002 * (target_r - n.dly_cur_r)

		read_delay :: #force_inline proc(buf: []f32, write_idx: int, delay_samp: f32) -> f32 {
			d_int := int(math.floor(delay_samp))
			frac := delay_samp - f32(d_int)
			sz := len(buf)
			i0 := write_idx - d_int
			if i0 < 0 do i0 += sz
			i1 := i0 - 1
			if i1 < 0 do i1 += sz
			return buf[i0] * (1.0 - frac) + buf[i1] * frac
		}

		dl := read_delay(n.dly_buf[0], n.dly_write, n.dly_cur_l)
		dr := read_delay(n.dly_buf[1], n.dly_write, n.dly_cur_r)

		// Analog tape damping inside feedback loop
		damp_a := 1.0 - clamp(sp.damping, 0.0, 0.95) * 0.85
		n.dly_lp[0] += damp_a * (dl - n.dly_lp[0])
		n.dly_lp[1] += damp_a * (dr - n.dly_lp[1])
		fb := clamp(sp.feedback, 0.0, 0.96)

		if sp.ping_pong {
			mono_in := (in_l + in_r) * 0.70710678
			n.dly_buf[0][n.dly_write] = math.tanh(mono_in + n.dly_lp[1] * fb)
			n.dly_buf[1][n.dly_write] = math.tanh(n.dly_lp[0] * fb)
		} else {
			n.dly_buf[0][n.dly_write] = math.tanh(in_l + n.dly_lp[0] * fb)
			n.dly_buf[1][n.dly_write] = math.tanh(in_r + n.dly_lp[1] * fb)
		}
		n.dly_write += 1
		if n.dly_write >= FX_DELAY_MAX_SAMPLES do n.dly_write = 0

		l^ = in_l * (1 - mix) + dl * mix
		r^ = in_r * (1 - mix) + dr * mix

	case .Chorus:
		if len(n.cho_buf[0]) == 0 do return
		rate := clamp(sp.rate, 0.05, 10.0)
		n.lfo_phase += rate / RATE
		if n.lfo_phase >= 1.0 do n.lfo_phase -= 1.0
		fb := clamp(sp.feedback, -0.88, 0.88)

		ins := [2]f32{in_l, in_r}
		outs: [2]f32
		for side in 0 ..< 2 {
			ph := (n.lfo_phase + f32(side) * 0.25) * (2.0 * math.PI)
			ms := clamp(sp.base_ms + math.sin(ph) * sp.depth_ms, 0.25, 80.0)
			dsamp := clamp(ms * 0.001 * RATE, 1.0, f32(FX_CHORUS_MAX_SAMPLES - 2))
			d_int := int(math.floor(dsamp))
			frac := dsamp - f32(d_int)
			i0 := (n.cho_write - d_int) & (FX_CHORUS_MAX_SAMPLES - 1)
			i1 := (i0 - 1) & (FX_CHORUS_MAX_SAMPLES - 1)
			delayed := n.cho_buf[side][i0] * (1.0 - frac) + n.cho_buf[side][i1] * frac

			n.cho_buf[side][n.cho_write] = math.tanh(ins[side] + delayed * fb)
			outs[side] = delayed
		}
		n.cho_write = (n.cho_write + 1) & (FX_CHORUS_MAX_SAMPLES - 1)
		l^ = in_l * (1 - mix) + outs[0] * mix
		r^ = in_r * (1 - mix) + outs[1] * mix

	case .Reverb:
		if n.rev == nil do return
		mono := (in_l + in_r) * 0.5
		// Optional low-cut highpass so reverb tail never muddies low bass
		if sp.low_cut > 15.0 {
			rc := 1.0 / (2.0 * math.PI * sp.low_cut)
			dt := f32(1.0 / RATE)
			a := rc / (rc + dt)
			hp := a * (n.rev_hp_y + mono - n.rev_hp_x)
			n.rev_hp_x = mono
			n.rev_hp_y = hp
			mono = hp
		}
		// Optional pre-delay
		rev_in := mono
		pre_s := clamp(int(sp.pre_delay * RATE), 0, FX_PREDELAY_MAX - 1)
		if pre_s > 0 && len(n.rev_pre) > 0 {
			read_idx := n.rev_pre_idx - pre_s
			if read_idx < 0 do read_idx += FX_PREDELAY_MAX
			rev_in = n.rev_pre[read_idx]
			n.rev_pre[n.rev_pre_idx] = mono
			n.rev_pre_idx += 1
			if n.rev_pre_idx >= FX_PREDELAY_MAX do n.rev_pre_idx = 0
		}
		rl, rr := reverb_sample(n.rev, rev_in)
		l^ = in_l + rl
		r^ = in_r + rr

	case .Spatial, .Pitch, .Shimmer, .Body, .Tape, .Transient, .Limiter, .Formant:
		fx_ext_apply(s, n, l, r)
	}
}

@(private)
fx_chain_process :: proc(s: ^Synth, chain: ^[dynamic]Fx_Node, l, r: ^f32) {
	for &n in chain^ {
		fx_node_process(s, &n, l, r)
	}
}
