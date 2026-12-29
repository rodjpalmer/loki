// loki/audio/percussion.odin:
// Physical modeling percussion engines for loki:audio:
// 1. Modal Synthesis (SynthMode.Modal):
//    8-mode coupled-form damped resonator bank supporting Membrane (Bessel zeros),
//    Bar (Euler-Bernoulli), Plate, and Bell eigenmodes, with shaped mallet exciter,
//    strike-position modal weighting, inharmonicity warp, strike pitch-drop
//    (drumhead tension stretch), snare-wire rattle, and hand-mute release damping.
// 2. PhISEM Stochastic Particle Modeling (SynthMode.Particle):
//    Perry Cook's Physically Informed Stochastic Event Modeling for shakers,
//    maracas, cabasa, tambourine, wind chimes, and rainstick.
// 3. Dispersive Metallic Cymbal & Hi-Hat Engine (SynthMode.Cymbal):
//    6-oscillator inharmonic bronze partial cluster + sizzle noise + dual bronze
//    resonators + 4-stage prime-length allpass dispersion with clean hi-hat choke.
package loki_audio

import "core:math"

MODAL_MODES :: 8

Modal_Body :: enum i32 {
	Membrane = 0, // circular drumhead (Bessel function zeros)
	Bar      = 1, // free-free mallet bar (Euler-Bernoulli beam)
	Plate    = 2, // metallic plate / gong
	Bell     = 3, // bronze bell / tubular chime
}

Particle_Kind :: enum i32 {
	Shaker     = 0, // maraca / dry seed shaker
	Tambourine = 1, // metallic jingles + light skin tap
	Cabasa     = 2, // dense metal-bead scrape
	Chimes     = 3, // pitched wind chimes / bamboo chimes
	Rainstick  = 4, // cascading granular rainstick
}

Modal_Spec :: struct {
	body:          Modal_Body,
	decay:         f32, // fundamental T60-like decay in seconds (0.04..6.0)
	hardness:      f32, // mallet/stick hardness 0..1 (0 = soft felt, 1 = hard wood/metal)
	damping:       f32, // high-frequency mode damping 0..1
	strike_pos:    f32, // strike location 0.05..0.50 (0.5 = center, 0.08 = rim)
	inharmonicity: f32, // -0.5..1.5 warps upper modal frequency ratios
	pitch_drop:    f32, // strike tension pitch drop in semitones (0..36)
	pitch_time:    f32, // pitch-drop time constant in seconds (0.005..0.25)
	snare:         f32, // snare-wire rattle amount 0..1
	release_damp:  f32, // extra damping on note release 0..1 (0 = natural ring out)
}

Particle_Spec :: struct {
	kind:       Particle_Kind,
	decay:      f32, // system shake energy decay time in seconds (0.04..4.0)
	density:    f32, // collision probability scale 0.02..1.0
	resonance:  f32, // shell / bead resonator sharpness 0.1..0.99
	brightness: f32, // tonal brightness 0..1
}

Cymbal_Spec :: struct {
	decay:   f32, // metallic ring decay in seconds (0.03..5.0)
	tone:    f32, // bronze pitch / brightness 0..1
	shimmer: f32, // sizzle noise vs metallic cluster balance 0..1
	choke:   f32, // release mute speed 0..1 (high for hi-hats, low for crash/ride)
}

// 4-stage prime-length allpass dispersion buffer (pooled in Synth.cym_lines)
CYM_AP0 :: 17
CYM_AP1 :: 29
CYM_AP2 :: 43
CYM_AP3 :: 67
CYM_AP_TOTAL :: CYM_AP0 + CYM_AP1 + CYM_AP2 + CYM_AP3

@(private)
Cymbal_Line :: struct {
	used: bool,
	buf:  [CYM_AP_TOTAL]f32,
	idx:  [4]int,
}

// Physical eigenmode frequency ratios for the 4 body families
@(private)
MODAL_RATIOS := [4][MODAL_MODES]f32{
	// 0: Membrane (circular drumhead Bessel J_mn zeros)
	{1.000, 1.593, 2.135, 2.295, 2.653, 2.917, 3.155, 3.500},
	// 1: Bar (Euler-Bernoulli free-free bar, normalized & tamed for musicality)
	{1.000, 2.756, 5.404, 8.933, 13.340, 18.640, 24.800, 31.850},
	// 2: Plate (circular/square metallic plate modes)
	{1.000, 1.732, 2.236, 2.828, 3.317, 3.873, 4.472, 5.099},
	// 3: Bell (classic bronze bell partial ratios: hum, prime, minor 3rd, quint, nominal...)
	{0.500, 1.000, 1.188, 1.500, 2.000, 2.514, 3.000, 4.070},
}

// Base amplitude weights per mode family
@(private)
MODAL_WEIGHTS := [4][MODAL_MODES]f32{
	{1.00, 0.56, 0.40, 0.34, 0.24, 0.18, 0.14, 0.10},
	{1.00, 0.42, 0.24, 0.15, 0.09, 0.06, 0.04, 0.03},
	{0.78, 0.85, 0.68, 0.55, 0.45, 0.36, 0.28, 0.22},
	{0.45, 1.00, 0.62, 0.50, 0.72, 0.38, 0.32, 0.24},
}

// 6-oscillator classic metallic inharmonic ratios (scaled from TR-808/bronze cymbal spectra)
@(private)
CYMBAL_RATIOS := [6]f32{1.000, 1.231, 1.342, 1.653, 1.952, 2.152}

// --- Default Specs & Presets ------------------------------------------------

@(private)
default_modal_spec :: proc(body: Modal_Body = .Membrane, decay: f32 = 0.45, hardness: f32 = 0.65, damping: f32 = 0.45) -> Modal_Spec {
	return Modal_Spec{
		body          = body,
		decay         = clamp(decay, 0.03, 6.0),
		hardness      = clamp(hardness, 0.0, 1.0),
		damping       = clamp(damping, 0.0, 1.0),
		strike_pos    = 0.28,
		inharmonicity = 0.0,
		pitch_drop    = 0.0,
		pitch_time    = 0.035,
		snare         = 0.0,
		release_damp  = 0.15,
	}
}

@(private)
default_modal_timbre :: proc(body: Modal_Body = .Membrane, decay: f32 = 0.45, hardness: f32 = 0.65, damping: f32 = 0.45) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Modal
	t.modal = default_modal_spec(body, decay, hardness, damping)
	t.cutoff = 0
	t.volume = 0.90
	t.reverb = 0.22
	return t
}

// Punchy acoustic / physical membrane kick drum (play around C2 / MIDI 36)
@(private)
preset_modal_kick :: proc() -> Timbre {
	t := default_modal_timbre(.Membrane, 0.34, 0.62, 0.85)
	t.modal.strike_pos = 0.46
	t.modal.pitch_drop = 22.0
	t.modal.pitch_time = 0.032
	t.modal.release_damp = 0.0
	t.drive = 0.18
	t.reverb = 0.08
	t.volume = 0.98
	return t
}

// Crisp acoustic snare drum with resonant shell + snare-wire rattle (play around D3 / MIDI 50-55)
@(private)
preset_modal_snare :: proc() -> Timbre {
	t := default_modal_timbre(.Membrane, 0.24, 0.82, 0.48)
	t.modal.strike_pos = 0.28
	t.modal.pitch_drop = 5.5
	t.modal.pitch_time = 0.022
	t.modal.snare = 0.82
	t.modal.release_damp = 0.0
	t.drive = 0.12
	t.reverb = 0.24
	t.volume = 0.92
	return t
}

// Resonant acoustic tom (playable across MIDI 41..60 for floor/mid/high toms)
@(private)
preset_modal_tom :: proc() -> Timbre {
	t := default_modal_timbre(.Membrane, 0.55, 0.55, 0.58)
	t.modal.strike_pos = 0.36
	t.modal.pitch_drop = 7.5
	t.modal.pitch_time = 0.055
	t.modal.release_damp = 0.05
	t.reverb = 0.26
	t.volume = 0.92
	return t
}

// Orchestral kettledrum / timpani (felt mallet, long pitched ring, hand-mute on release)
@(private)
preset_modal_timpani :: proc() -> Timbre {
	t := default_modal_timbre(.Membrane, 1.35, 0.32, 0.62)
	t.modal.strike_pos = 0.34
	t.modal.inharmonicity = -0.10
	t.modal.pitch_drop = 2.5
	t.modal.pitch_time = 0.065
	t.modal.release_damp = 0.55
	t.reverb = 0.42
	t.volume = 0.92
	return t
}

// Hand-struck conga / bongo (warm open slap with brisk tension drop)
@(private)
preset_modal_conga :: proc() -> Timbre {
	t := default_modal_timbre(.Membrane, 0.32, 0.70, 0.52)
	t.modal.strike_pos = 0.24
	t.modal.pitch_drop = 4.5
	t.modal.pitch_time = 0.030
	t.modal.release_damp = 0.10
	t.reverb = 0.20
	t.volume = 0.90
	return t
}

// Warm rosewood marimba (Euler-Bernoulli bar + soft yarn mallet)
@(private)
preset_modal_marimba :: proc() -> Timbre {
	t := default_modal_timbre(.Bar, 0.58, 0.34, 0.78)
	t.modal.strike_pos = 0.44
	t.modal.release_damp = 0.12
	t.reverb = 0.32
	t.volume = 0.90
	return t
}

// Shimmering metallic vibraphone (long sustaining bar + soft release damping)
@(private)
preset_modal_vibraphone :: proc() -> Timbre {
	t := default_modal_timbre(.Bar, 2.20, 0.42, 0.45)
	t.modal.strike_pos = 0.40
	t.modal.release_damp = 0.75
	t.vibrato_rate = 5.2
	t.vibrato_depth = 0.06
	t.reverb = 0.45
	t.volume = 0.86
	return t
}

// Crisp resonant woodblock / clave
@(private)
preset_modal_woodblock :: proc() -> Timbre {
	t := default_modal_timbre(.Bar, 0.13, 0.94, 0.65)
	t.modal.strike_pos = 0.26
	t.modal.inharmonicity = -0.18
	t.modal.release_damp = 0.0
	t.reverb = 0.22
	t.volume = 0.90
	return t
}

// Metallic cowbell / agogo
@(private)
preset_modal_cowbell :: proc() -> Timbre {
	t := default_modal_timbre(.Plate, 0.38, 0.90, 0.35)
	t.modal.strike_pos = 0.18
	t.modal.inharmonicity = -0.12
	t.modal.release_damp = 0.0
	t.reverb = 0.24
	t.volume = 0.86
	return t
}

// Deep shimmering bronze bell / gong
@(private)
preset_modal_bell :: proc() -> Timbre {
	t := default_modal_timbre(.Bell, 2.80, 0.72, 0.28)
	t.modal.strike_pos = 0.22
	t.modal.release_damp = 0.08
	t.reverb = 0.55
	t.volume = 0.85
	return t
}

// --- PhISEM Constructors & Presets ------------------------------------------

@(private)
default_particle_spec :: proc(kind: Particle_Kind = .Shaker, decay: f32 = 0.22, density: f32 = 0.35, resonance: f32 = 0.72) -> Particle_Spec {
	return Particle_Spec{
		kind       = kind,
		decay      = clamp(decay, 0.04, 4.0),
		density    = clamp(density, 0.02, 1.0),
		resonance  = clamp(resonance, 0.10, 0.99),
		brightness = 0.65,
	}
}

@(private)
default_particle_timbre :: proc(kind: Particle_Kind = .Shaker, decay: f32 = 0.22, density: f32 = 0.35, resonance: f32 = 0.72) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Particle
	t.particle = default_particle_spec(kind, decay, density, resonance)
	t.cutoff = 0
	t.volume = 0.90
	t.reverb = 0.22
	return t
}

@(private)
preset_phisem_maraca :: proc() -> Timbre {
	t := default_particle_timbre(.Shaker, 0.14, 0.42, 0.78)
	t.particle.brightness = 0.75
	t.reverb = 0.18
	t.volume = 0.92
	return t
}

@(private)
preset_phisem_tambourine :: proc() -> Timbre {
	t := default_particle_timbre(.Tambourine, 0.34, 0.36, 0.93)
	t.particle.brightness = 0.90
	t.reverb = 0.28
	t.volume = 0.90
	return t
}

@(private)
preset_phisem_cabasa :: proc() -> Timbre {
	t := default_particle_timbre(.Cabasa, 0.16, 0.68, 0.68)
	t.particle.brightness = 0.85
	t.reverb = 0.16
	t.volume = 0.88
	return t
}

@(private)
preset_phisem_chimes :: proc() -> Timbre {
	t := default_particle_timbre(.Chimes, 1.55, 0.28, 0.985)
	t.particle.brightness = 0.82
	t.reverb = 0.52
	t.volume = 0.92
	return t
}

@(private)
preset_phisem_rainstick :: proc() -> Timbre {
	t := default_particle_timbre(.Rainstick, 1.85, 0.48, 0.82)
	t.particle.brightness = 0.58
	t.reverb = 0.45
	t.volume = 0.88
	return t
}

// --- Cymbal / Hi-Hat Constructors & Presets ---------------------------------

@(private)
default_cymbal_spec :: proc(decay: f32 = 0.45, tone: f32 = 0.65, shimmer: f32 = 0.55) -> Cymbal_Spec {
	return Cymbal_Spec{
		decay   = clamp(decay, 0.03, 5.0),
		tone    = clamp(tone, 0.0, 1.0),
		shimmer = clamp(shimmer, 0.0, 1.0),
		choke   = 0.45,
	}
}

@(private)
default_cymbal_timbre :: proc(decay: f32 = 0.45, tone: f32 = 0.65, shimmer: f32 = 0.55) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Cymbal
	t.cymbal = default_cymbal_spec(decay, tone, shimmer)
	t.cutoff = 0
	t.volume = 0.85
	t.reverb = 0.25
	return t
}

@(private)
preset_cymbal_hihat_closed :: proc() -> Timbre {
	t := default_cymbal_timbre(0.065, 0.82, 0.60)
	t.cymbal.choke = 0.95
	t.reverb = 0.14
	t.volume = 0.84
	return t
}

@(private)
preset_cymbal_hihat_open :: proc() -> Timbre {
	t := default_cymbal_timbre(0.75, 0.78, 0.66)
	t.cymbal.choke = 0.92 // release() chokes like closing the hi-hat pedal
	t.reverb = 0.24
	t.volume = 0.84
	return t
}

@(private)
preset_cymbal_ride :: proc() -> Timbre {
	t := default_cymbal_timbre(1.45, 0.68, 0.34)
	t.cymbal.choke = 0.25
	t.reverb = 0.34
	t.volume = 0.84
	return t
}

@(private)
preset_cymbal_crash :: proc() -> Timbre {
	t := default_cymbal_timbre(2.30, 0.54, 0.74)
	t.cymbal.choke = 0.18
	t.reverb = 0.46
	t.volume = 0.86
	return t
}

// --- Pooled Cymbal Allpass Buffers ------------------------------------------

@(private)
cym_alloc_line :: proc(s: ^Synth) -> int {
	for &line, i in s.cym_lines {
		if !line.used {
			line.used = true
			line.buf = {}
			line.idx = {}
			return i
		}
	}
	append(&s.cym_lines, Cymbal_Line{used = true})
	return len(s.cym_lines) - 1
}

@(private)
cym_release_line :: proc(s: ^Synth, slot: ^int) {
	if slot^ >= 0 && slot^ < len(s.cym_lines) {
		s.cym_lines[slot^].used = false
	}
	slot^ = -1
}

// --- Voice Initialization ---------------------------------------------------

@(private)
perc_seed :: #force_inline proc(v: ^Synth_Voice, tick: i64) -> u32 {
	seed := u32(v.midi_note) * 2654435761 ~ u32(v.track + 3) * 2246822519 ~ u32(tick + 31) * 3266489917
	if seed == 0 do seed = 0x9E3779B9
	return seed
}

@(private)
xorshift_f32 :: #force_inline proc(reg: ^u32) -> f32 {
	s := reg^
	s ~= s << 13
	s ~= s >> 17
	s ~= s << 5
	reg^ = s
	return f32(i32(s)) * (1.0 / 2147483648.0)
}

@(private)
modal_start :: proc(s: ^Synth, v: ^Synth_Voice) {
	v.mod_re = {}
	v.mod_im = {}
	v.mod_time = 0
	v.mod_env = 1.0
	v.mod_snare_lp = 0
	v.mod_snare_hp = 0
	v.mod_released = false
	v.ks_noise_reg = perc_seed(v, s.tick)
	// Exciter duration: hard stick = ~1.5 ms, soft felt mallet = ~9 ms
	hard := clamp(v.timbre.modal.hardness, 0.0, 1.0)
	v.mod_exc_len = (0.009 - 0.0075 * hard) * RATE
	v.mod_exc_gain = 1
	// Small, high bodies throw the mallet off sooner. A contact of 1.5 periods would
	// cancel the fundamental and leave only the random part of the strike, so high
	// notes would be weak and different at every hit.
	period := RATE / (440.0 * math.pow(2.0, (v.note - 69.0) / 12.0))
	if v.mod_exc_len > 0.7 * period {
		v.mod_exc_gain = v.mod_exc_len / (0.7 * period)
		v.mod_exc_len = 0.7 * period
	}
	v.mod_exc_pos = 0
	v.mod_exc_lp = 0
}

@(private)
particle_start :: proc(s: ^Synth, v: ^Synth_Voice) {
	v.ks_noise_reg = perc_seed(v, s.tick)
	v.part_energy = 1.0
	v.part_snd_env = 0.0
	v.part_released = false
	v.part_ic1 = {}
	v.part_ic2 = {}
	v.part_time = 0
}

@(private)
cymbal_start :: proc(s: ^Synth, v: ^Synth_Voice) {
	if v.cym_slot < 0 {
		v.cym_slot = cym_alloc_line(s)
	} else {
		s.cym_lines[v.cym_slot].buf = {}
		s.cym_lines[v.cym_slot].idx = {}
	}
	v.ks_noise_reg = perc_seed(v, s.tick)
	for k in 0 ..< 6 {
		// Deterministic scattered starting phases avoid coherent DC click
		v.cym_phase[k] = f32(k) * 0.1618034
	}
	v.cym_env = 1.0
	v.cym_ping_env = 1.0
	v.cym_released = false
	v.cym_bp_ic1, v.cym_bp_ic2 = 0, 0
	v.cym_hp_ic1, v.cym_hp_ic2 = 0, 0
}

// --- 1. Modal Synthesis Rendering -------------------------------------------

@(private)
modal_voice_render :: proc(v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	m := &v.timbre.modal
	body_idx := clamp(int(m.body), 0, 3)

	// 1. Mallet / stick exciter burst (half-sine impact + hardness-filtered transient click)
	exc: f32 = 0   // the push of the mallet, the same at every hit
	click: f32 = 0 // the random scrape of the contact
	hard := clamp(m.hardness, 0.0, 1.0)
	if v.mod_exc_pos < v.mod_exc_len {
		u := v.mod_exc_pos / max(v.mod_exc_len, 1.0)
		pulse := math.sin(u * math.PI)
		n := xorshift_f32(&v.ks_noise_reg)
		// Smooth noise more for soft mallets, keep bright snap for hard sticks
		alpha := 0.06 + 0.88 * hard
		v.mod_exc_lp += alpha * (n - v.mod_exc_lp)
		exc = pulse * (1.0 - 0.55 * hard) * 0.65 * v.mod_exc_gain
		click = pulse * (0.35 + 0.95 * hard) * v.mod_exc_lp * math.sqrt(v.mod_exc_gain)
		v.mod_exc_pos += 1.0
	}

	// 2. Strike pitch-drop envelope (drumhead tension stretch on impact)
	cur_pitch := pitch
	if m.pitch_drop > 0.01 {
		pt := max(m.pitch_time, 0.004)
		cur_pitch += m.pitch_drop * math.exp(-v.mod_time / pt)
	}
	base_freq := 440.0 * math.pow(2.0, (cur_pitch - 69.0) / 12.0)

	// 3. 8 coupled-form damped modal resonators
	base_decay := clamp(m.decay, 0.03, 6.0)
	if v.mod_released && m.release_damp > 0 {
		// Hand-mute damping on release (vibraphone damper / timpani hand mute)
		base_decay /= (1.0 + clamp(m.release_damp, 0.0, 1.0) * 14.0)
	}
	damp := clamp(m.damping, 0.0, 1.0)
	inharm := clamp(m.inharmonicity, -0.5, 1.5)
	spos := clamp(m.strike_pos, 0.05, 0.50)

	sum: f32 = 0
	energy: f32 = 0
	for k in 0 ..< MODAL_MODES {
		raw_ratio := MODAL_RATIOS[body_idx][k]
		ratio := 1.0 + (raw_ratio - 1.0) * (1.0 + inharm)
		if ratio < 0.25 do ratio = 0.25
		f := base_freq * ratio
		if f >= RATE * 0.46 do continue

		// Frequency-dependent damping: higher modes die out faster like real materials
		tau := max(base_decay / (1.0 + damp * max(ratio - 1.0, 0.0) * 1.45), 0.008)
		// T60 ~= 6.907 * tau -> convert base_decay to musical 60dB decay time
		r := math.exp(-6.907755 / (tau * RATE))
		w := 2.0 * math.PI * f / RATE
		cs := math.cos(w)
		sn := math.sin(w)

		// Strike-position spatial mode weighting (fundamental stays grounded)
		spatial := 1.0 if k == 0 else (0.35 + 0.65 * abs(math.sin(math.PI * f32(k + 1) * spos)))
		// Hard mallets excite upper partials strongly; soft mallets roll off high modes
		mallet_tilt := 1.0 / (1.0 + (1.0 - hard) * f32(k) * 0.85)
		gain := MODAL_WEIGHTS[body_idx][k] * spatial * mallet_tilt * 0.14

		re := v.mod_re[k]
		im := v.mod_im[k]
		nre := r * (cs * re - sn * im) + gain * (exc + click * (0.25 if ratio <= 1.0 else 1.0))
		nim := r * (sn * re + cs * im)
		v.mod_re[k] = nre
		v.mod_im[k] = nim

		sum += nre
		energy += nre * nre + nim * nim
	}

	// 4. Optional snare-wire rattle excited by membrane energy + initial stick impact
	if m.snare > 0.001 {
		snare_amt := clamp(m.snare, 0.0, 1.0)
		// Fast-decaying wire envelope driven by drumhead energy
		inst_env := math.sqrt(energy) * 1.8 + abs(exc + click) * 0.85
		v.mod_env = max(inst_env, v.mod_env * math.exp(f32(-1.0 / (0.045 * RATE))))
		if v.mod_released && m.release_damp > 0 {
			v.mod_env *= 0.996
		}
		raw_n := xorshift_f32(&v.ks_noise_reg)
		// Simple crisp bandpass (~2.2 kHz .. 7.5 kHz) for snare wire sizzle
		v.mod_snare_lp += 0.55 * (raw_n - v.mod_snare_lp)
		v.mod_snare_hp += 0.18 * (v.mod_snare_lp - v.mod_snare_hp)
		wire := (v.mod_snare_lp - v.mod_snare_hp) * v.mod_env * snare_amt * 1.45
		sum += wire
		energy += wire * wire
	}

	// Soft-clip only extreme hot strikes so drums feel punchy without digital clipping
	out := math.tanh(sum * 1.35) * v.velocity
	v.mod_time += 1.0 / RATE

	if v.mod_exc_pos >= v.mod_exc_len && energy < 1e-9 && v.mod_time > 0.04 {
		return 0, false
	}
	return out, true
}

// --- 2. PhISEM Particle Synthesis Rendering ---------------------------------

@(private)
svf_bp_step :: #force_inline proc(x: f32, freq, q_res: f32, ic1, ic2: ^f32) -> f32 {
	fc := clamp(freq, 80.0, RATE * 0.44)
	g := math.tan(math.PI * fc / RATE)
	k := clamp(2.0 - 1.97 * clamp(q_res, 0.05, 0.995), 0.015, 2.0)
	a1 := 1.0 / (1.0 + g * (g + k))
	a2 := g * a1
	a3 := g * a2
	v3 := x - ic2^
	v1 := a1 * ic1^ + a2 * v3
	v2 := ic2^ + a2 * ic1^ + a3 * v3
	ic1^ = 2.0 * v1 - ic1^
	ic2^ = 2.0 * v2 - ic2^
	return v1
}

@(private)
particle_voice_render :: proc(v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	p := &v.timbre.particle
	dec := clamp(p.decay, 0.04, 4.0)
	if v.part_released {
		dec *= 0.25
	}

	// Decay the macro shake energy E
	e_coeff := math.exp(-5.5 / (dec * RATE))
	v.part_energy *= e_coeff

	// Stochastic Poisson-like particle collision check
	dens := clamp(p.density, 0.02, 1.0)
	// Probability per sample scaled by kind so maracas/cabasa are dense and chimes are sparse
	prob_scale: f32 = 0.085
	switch p.kind {
	case .Shaker:     prob_scale = 0.14
	case .Tambourine: prob_scale = 0.09
	case .Cabasa:     prob_scale = 0.24
	case .Chimes:     prob_scale = 0.012
	case .Rainstick:  prob_scale = 0.045
	}
	// Uniform random in [0, 1)
	r_u := abs(xorshift_f32(&v.ks_noise_reg))
	prob := clamp(dens * prob_scale * (0.15 + 0.85 * v.part_energy), 0.0, 0.75)

	// Guarantee an immediate initial collision on sample 0 so onset is always crisp
	impulse: f32 = 0
	if v.part_time == 0 || r_u < prob {
		hit_sign := xorshift_f32(&v.ks_noise_reg)
		// Energy impulse proportional to remaining shake energy
		v.part_snd_env = min(v.part_snd_env + v.part_energy * (0.45 + 0.55 * abs(hit_sign)), 2.2)
		imp_gain: f32 = 11.0 if p.kind == .Chimes else 2.4
		impulse = hit_sign * v.part_energy * imp_gain
	}
	v.part_snd_env *= 0.992

	// Base frequency tracks MIDI note (centered around C4=60 -> ~261.6 Hz, scaled into percussion bands)
	note_scale := math.pow(2.0, (pitch - 60.0) / 12.0)
	bright := clamp(p.brightness, 0.0, 1.0)
	res := clamp(p.resonance, 0.10, 0.99)

	// Three physical shell/jingle/chime bandpass resonators
	f0, f1, f2: f32
	g0, g1, g2: f32
	switch p.kind {
	case .Shaker:
		f0 = (2600.0 + 1800.0 * bright) * clamp(note_scale, 0.4, 2.5)
		f1 = f0 * 1.48
		f2 = f0 * 2.05
		g0, g1, g2 = 0.85, 0.65, 0.45
	case .Tambourine:
		f0 = (2300.0 + 900.0 * bright) * clamp(note_scale, 0.5, 2.2)
		f1 = f0 * 2.45 // metallic jingle ring
		f2 = f0 * 3.52 // high jingle shimmer
		g0, g1, g2 = 0.55, 0.95, 0.85
	case .Cabasa:
		f0 = (3100.0 + 2200.0 * bright) * clamp(note_scale, 0.4, 2.5)
		f1 = f0 * 1.38
		f2 = f0 * 1.92
		g0, g1, g2 = 0.80, 0.75, 0.55
	case .Chimes:
		// Pitch-tracked pentatonic/tubular chime cluster!
		base := 440.0 * math.pow(2.0, (pitch - 69.0) / 12.0) * 2.0
		f0 = clamp(base, 420.0, 6000.0)
		f1 = f0 * 1.500 // fifth
		f2 = f0 * 2.248 // bright chime overtone
		g0, g1, g2 = 0.90, 0.78, 0.62
		res = max(res, 0.95)
	case .Rainstick:
		f0 = (950.0 + 1100.0 * bright) * clamp(note_scale, 0.5, 2.0)
		f1 = f0 * 1.85
		f2 = f0 * 3.10
		g0, g1, g2 = 0.75, 0.70, 0.55
	}

	// Feed impulse + subtle continuous granular excitation into the 3 shell resonators
	exc := impulse + xorshift_f32(&v.ks_noise_reg) * v.part_snd_env * 0.12
	y0 := svf_bp_step(exc, f0, res, &v.part_ic1[0], &v.part_ic2[0])
	y1 := svf_bp_step(exc, f1, res, &v.part_ic1[1], &v.part_ic2[1])
	y2 := svf_bp_step(exc, f2, min(res + 0.04, 0.992), &v.part_ic1[2], &v.part_ic2[2])

	raw := (y0 * g0 + y1 * g1 + y2 * g2) * 0.75
	// Tambourine gets a tiny initial skin thump on sample < 6 ms
	if p.kind == .Tambourine && v.part_time < 0.008 {
		raw += math.sin(v.part_time * 2.0 * math.PI * 240.0) * (1.0 - v.part_time / 0.008) * 0.45
	}
	out := math.tanh(raw * 1.25) * v.velocity
	v.part_time += 1.0 / RATE

	// Voice ends once energy and resonator tails settle
	tail_e := abs(v.part_ic1[0]) + abs(v.part_ic1[1]) + abs(v.part_ic1[2])
	if v.part_energy < 1e-4 && tail_e < 1e-5 && v.part_time > 0.05 {
		return 0, false
	}
	return out, true
}

// --- 3. Metallic Cymbal / Hi-Hat Synthesis Rendering ------------------------

@(private)
cymbal_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	if v.cym_slot < 0 || v.cym_slot >= len(s.cym_lines) {
		return 0, false
	}
	line := &s.cym_lines[v.cym_slot]
	c := &v.timbre.cymbal

	tone := clamp(c.tone, 0.0, 1.0)
	shim := clamp(c.shimmer, 0.0, 1.0)
	dec := clamp(c.decay, 0.03, 5.0)
	if v.cym_released && c.choke > 0.01 {
		// Clean foot-choke for hi-hats / hand-grab choke for crashes
		choke_t := 0.02 + (1.0 - clamp(c.choke, 0.0, 1.0)) * 0.35
		dec = min(dec, choke_t)
	}

	// Metallic ring envelope + crisp stick ping envelope
	v.cym_env *= math.exp(-6.907755 / (dec * RATE))
	v.cym_ping_env *= math.exp(f32(-1.0 / (0.018 * RATE)))

	// Base frequency tracks MIDI note gently around C4 (MIDI 60) + tone control
	note_scale := math.pow(2.0, (pitch - 60.0) / 24.0)
	base_f := (240.0 + 520.0 * tone) * clamp(note_scale, 0.5, 2.2)

	// 1. 6-oscillator inharmonic square/FM metallic partial bank
	metal: f32 = 0
	for k in 0 ..< 6 {
		freq := clamp(base_f * CYMBAL_RATIOS[k], 80.0, RATE * 0.45)
		ph := v.cym_phase[k] + freq / RATE
		if ph >= 1.0 do ph -= 1.0
		v.cym_phase[k] = ph
		// Crisp square partial
		metal += 1.0 if ph < 0.5 else -1.0
	}
	metal *= (1.0 / 6.0)

	// 2. Mix bronze partials with high-frequency sizzle noise
	noise := xorshift_f32(&v.ks_noise_reg)
	raw := metal * (1.0 - 0.55 * shim) + noise * (0.25 + 0.85 * shim)
	// Stick ping accent at strike onset
	raw += (metal * 0.7 + noise * 0.5) * v.cym_ping_env * 0.65

	// 3. 4-stage prime-length allpass dispersion chain (creates blooming metallic wash)
	ap_lens := [4]int{CYM_AP0, CYM_AP1, CYM_AP2, CYM_AP3}
	ap_offs := [4]int{0, CYM_AP0, CYM_AP0 + CYM_AP1, CYM_AP0 + CYM_AP1 + CYM_AP2}
	g_ap: f32 = 0.58
	sig := raw
	for st in 0 ..< 4 {
		idx := line.idx[st]
		pos := ap_offs[st] + idx
		d := line.buf[pos]
		w := sig - g_ap * d
		line.buf[pos] = w
		sig = d + g_ap * w
		idx += 1
		if idx >= ap_lens[st] do idx = 0
		line.idx[st] = idx
	}

	// 4. Bronze body bandpass + sizzle highpass shaping
	bp_freq := 3200.0 + 4800.0 * tone
	hp_freq := 5200.0 + 4200.0 * tone
	body := svf_bp_step(sig, bp_freq, 0.55, &v.cym_bp_ic1, &v.cym_bp_ic2)
	// Highpass via input - lowpass-ish SVF band
	sizzle := svf_bp_step(sig, hp_freq, 0.35, &v.cym_hp_ic1, &v.cym_hp_ic2)

	shaped := (body * (1.15 - 0.35 * shim) + sizzle * (0.65 + 0.70 * shim)) * v.cym_env
	out := math.tanh(shaped * 1.35) * v.velocity

	if v.cym_env < 1e-4 {
		cym_release_line(s, &v.cym_slot)
		return 0, false
	}
	return out, true
}
