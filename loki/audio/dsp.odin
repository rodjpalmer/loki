// loki/audio/dsp.odin: 3-oscillator analog-modeled synthesizer DSP engine:
// - 3 independent oscillators per timbre (PolyBLEP Square/Saw, Triangle, Sine,
//   pitched LFSR Noise, and custom 256-sample wavetables) with coarse semitone
//   offset, fine cent detune, pulse width, and mix level.
// - Nonlinear 4-pole 24 dB/oct Moog-style analog ladder filter + 2-pole SVF
//   (LowPass24, LowPass12, BandPass, HighPass), dedicated filter ADSR envelope,
//   and keyboard tracking.
// - Asymmetric warm analog distortion (drive) and stereo Freeverb reverb.
// - Unlimited polyphonic voices and unlimited dynamic tracks/timbres.
package loki_audio

import "base:runtime"
import "core:math"

RATE       :: 48000
TABLE_SIZE :: 256

Wave :: enum i32 {
	Square   = 0,
	Saw      = 1,
	Triangle = 2,
	Sine     = 3,
	Noise    = 4,
	Table    = 5,
	Off      = 6,
}

Filter_Mode :: enum i32 {
	LowPass24 = 0, // 4-pole nonlinear analog ladder (24 dB/oct)
	LowPass12 = 1, // 2-pole topology-preserving SVF (12 dB/oct)
	BandPass  = 2, // 2-pole SVF bandpass
	HighPass  = 3, // 2-pole SVF highpass
	Notch     = 4, // 2-pole SVF notch
	Acid      = 5, // TB-303 coupled 4-pole diode ladder with bass-preserving feedback HPF
	MS20      = 6, // Korg MS-20 12 dB/oct Sallen-Key LP with diode-clipped resonance feedback
	LadderHot = 7, // Self-oscillating 4-pole ladder pushing past k = 4.0
}

Osc_Spec :: struct {
	wave:   Wave,
	level:  f32,
	semi:   f32, // coarse pitch offset in semitones (-48..+48)
	detune: f32, // fine detune in cents (-100..+100)
	duty:   f32, // Square pulse width (0.05..0.95)
	table:  [TABLE_SIZE]f32,
}

Timbre :: struct {
	mode:           Synth_Mode,
	oscs:           [3]Osc_Spec,
	// 4-Operator FM parameters (used when mode == .FM)
	fm_algorithm:   int, // 0..7
	fm_ops:         [4]FM_Op_Spec,
	// Karplus-Strong string parameters (used when mode == .String)
	ks:             KS_Spec,
	// Modal percussion parameters (used when mode == .Modal)
	modal:          Modal_Spec,
	// PhISEM stochastic particle parameters (used when mode == .Particle)
	particle:       Particle_Spec,
	// Metallic cymbal / hi-hat parameters (used when mode == .Cymbal)
	cymbal:         Cymbal_Spec,
	// Engines, weather and singing (mode == .Motor, .Air, .Voice)
	motor:          Motor_Spec,
	air:            Air_Spec,
	voice:          Voice_Spec,
	// Blown pipes/reeds/brass, morphing wavetables, and granular sample clouds
	pipe:           Pipe_Spec,
	wt:             Wavetable_Spec,
	gran:           Granular_Spec,
	// Amp ADSR
	attack:         f32,
	hold:           f32, // seconds at full level before the decay
	decay:          f32,
	sustain:        f32,
	release:        f32,
	amp_env:        bool, // the amp ADSR also shapes FM, String, Modal, Particle and Cymbal
	// Filter & Filter ADSR
	filter_mode:    Filter_Mode,
	cutoff:         f32, // Hz (0 = bypass)
	resonance:      f32, // 0..1
	filter_drive:   f32, // 0..1 pre-filter input drive
	filter_env:     f32, // envelope modulation depth in Hz (positive or negative)
	filter_attack:  f32, // <= 0 inherits amp attack
	filter_decay:   f32, // <= 0 inherits amp decay
	filter_sustain: f32, // < 0 inherits amp sustain
	filter_release: f32, // <= 0 inherits amp release
	key_track:      f32, // 0..1 keyboard tracking around C4 (MIDI 60)
	// Pitch / Expression / FX
	vibrato_rate:   f32,
	vibrato_depth:  f32,
	drive:          f32, // 0..1 analog saturation/distortion
	cabinet:        f32, // 0..1 a guitar amplifier around the drive
	exponential:    bool, // envelopes move fast at first, as a capacitor charges and a string dies away
	decay_track:    f32,  // 0..1: how much sooner high notes die away (1: twice as soon each octave)
	velocity_filter: f32, // octaves the cutoff rises from the softest note to the loudest
	reverb:         f32, // 0..1 reverb send
	volume:         f32, // 0..1
	pan:            f32, // -1..1
	mono:           bool, // true = monophonic/legato track voice; false = polyphonic
}

@(private) Stage :: enum u8 { Off, Attack, Hold, Decay, Sustain, Release }

// What an envelope does. The amplifier, the filter and each FM operator have one.
@(private)
Adsr_Spec :: struct {
	attack, hold, decay, sustain, release: f32, // seconds; sustain 0..1
	exponential: bool,
}

// Where a voice is in it
@(private)
Adsr_State :: struct {
	stage: Stage,
	level: f32,
	left:  f32, // samples of the hold still to come
	fall:  f32, // what the release takes away each sample: of a line, or a share of what is left
}

@(private)
Filter_State :: struct {
	s:        [4]f32,
	ic1, ic2: f32,
	hp:       f32,
}

@(private)
Synth_Voice :: struct {
	active:       bool,
	track:        int,
	timbre:       Timbre,
	midi_note:    i16,    // original MIDI note key (for targeted note-off)
	midi_player:  int,    // > 0 if spawned by a Midi_Player (for targeted stop/sustain)
	midi_ch:      u8,     // MIDI channel (0..15) if spawned by a Midi_Player
	midi_slot:    int,    // where that player is in Synth.midi_players (its controllers apply)
	drum:         bool,   // from the drum kit: its pan adds to that of the channel
	choke:        int,    // a drum of the same group silences it (0: none)
	cut_gain:     f32,    // fades to 0 in cut_step a sample, when silenced
	cut_step:     f32,    // 0: isn't
	sustained:    bool,   // held by MIDI CC64 sustain pedal

	// Amp envelope
	amp:          Adsr_State,
	fresh:        bool,   // started, but nothing of it rendered yet
	release_wait: bool,   // released while fresh: let go once the attack is over

	// Filter envelope
	filt:         Adsr_State,

	// Pitch & modulation
	note:         f32,
	target:       f32,
	slide_rate:   f32,
	velocity:     f32,
	vib_phase:    f32,
	arp:          [2]f32,
	arp_step:     int,

	// 3 independent oscillator states
	phase:        [3]f32,
	noise_reg:    [3]u32,
	noise_out:    [3]f32,

	// 4-operator FM states
	fm_phase:     [4]f32,
	fm_env:       [4]Adsr_State,
	fm_fb1:       [4]f32,
	fm_fb2:       [4]f32,

	// Karplus-Strong string state (delay buffer lives in Synth.ks_lines[ks_slot])
	ks_slot:      int,
	ks_write:     int,
	ks_delay:     f32,
	ks_prev:      f32,
	ks_dc_x:      f32,
	ks_dc_y:      f32,
	ks_energy:    f32,
	ks_released:  bool,
	ks_noise_reg: u32,

	// Modal percussion state (8 coupled-form damped resonators)
	mod_re:       [MODAL_MODES]f32,
	mod_im:       [MODAL_MODES]f32,
	mod_time:     f32,
	mod_env:      f32,
	mod_exc_len:  f32,
	mod_exc_pos:  f32,
	mod_exc_gain: f32,
	mod_exc_lp:   f32,
	mod_snare_lp: f32,
	mod_snare_hp: f32,
	mod_released: bool,

	// PhISEM particle synthesis state
	part_energy:   f32,
	part_snd_env:  f32,
	part_time:     f32,
	part_ic1:      [3]f32,
	part_ic2:      [3]f32,
	part_released: bool,

	// Metallic cymbal / hi-hat state (allpass buffers live in Synth.cym_lines[cym_slot])
	cym_slot:     int,
	cym_phase:    [6]f32,
	cym_env:      f32,
	cym_ping_env: f32,
	cym_bp_ic1:   f32,
	cym_bp_ic2:   f32,
	cym_hp_ic1:   f32,
	cym_hp_ic2:   f32,
	cym_released: bool,

	// Motor, Air or Voice: their state lives in Synth.flows[flow_slot]
	flow_slot:    int,

	// Blown Pipe, Wavetable Unison, and Granular Cloud states
	pipe_slot:    int,
	gran_slot:    int,
	wt_phase:     [WT_MAX_UNISON]f32,
	wt_lfo_phase: f32,

	// Filter state: 4-pole ladder / diode stages + 2-pole SVF / Sallen-Key state (L + R)
	flt_l:        Filter_State,
	flt_r:        Filter_State,

	// The amplifier and its speaker (timbre.cabinet > 0)
	amp_hp:       f32,
	amp_in:       f32,
	cab:          [5]Biquad,
}

@(private)
Track :: struct {
	timbre:          Timbre,
	// Track-level mixer & live overrides
	volume:          f32,
	vol_target:      f32,
	vol_rate:        f32, // per sample (0 = no fade)
	pan:             f32,
	pan_set:         bool,
	mute:            bool,
	solo:            bool,
	drive:           f32, // < 0: use timbre's drive
	reverb_send:     f32, // < 0: use timbre's reverb
	cutoff_override: f32, // < 0: use timbre's cutoff
	res_override:    f32, // < 0: use timbre's resonance
	vib_rate:        f32, // < 0: use timbre's vibrato
	vib_depth:       f32,
	arp:             [2]f32,
	meter:           f32,
	// Per-track stereo FX rack & mix bus
	fx:              [dynamic]Fx_Node,
	bus_l:           f32,
	bus_r:           f32,
	rev_send_acc:    f32,
	cho_send_acc:    f32, // what MIDI channels send to the shared chorus
	sc_level:        f32,
	// Reverb send after the FX: how much of the track was sent, followed over time
	send_env:        f32,
	mono_env:        f32,
	send_ratio:      f32,
	// What Motor, Air and Voice follow while they sound
	speed, load:     f32,
	speed_to:        f32,
	load_to:         f32,
	throttle_step:   [2]f32, // a sample (0: arrived)
	vowel:           Vowel,
	vowel_set:       bool, // false: the instrument's own
	vowel_secs:      f32,
	// Routing: the track this one plays into (a bus), or -1 for the master
	out:             int,
	is_bus:          bool, // others play into it
	audible:         bool, // false when another track is soloed
	tap:             ^Tap_Ring, // optional per-track PCM tap for visualizers
}

@(private) Comb    :: struct { buf: []f32, idx: int, store: f32 }
@(private) Allpass :: struct { buf: []f32, idx: int }

@(private)
Reverb :: struct {
	combs:    [2][8]Comb,
	alls:     [2][4]Allpass,
	feedback: f32,
	damp:     f32,
	wet:      f32,
}

@(private)
default_osc :: proc(w: Wave, level: f32 = 1.0) -> Osc_Spec {
	o := Osc_Spec{wave = w, level = level, duty = 0.5}
	for k in 0 ..< TABLE_SIZE do o.table[k] = math.sin(f32(k) / TABLE_SIZE * 2 * math.PI)
	return o
}

@(private)
default_timbre :: proc(w: Wave) -> Timbre {
	t := Timbre{
		attack         = 0.005,
		decay          = 0.15,
		sustain        = 0.6,
		release        = 0.2,
		volume         = 0.8,
		filter_mode    = .LowPass24,
		filter_sustain = -1,
	}
	t.oscs[0] = default_osc(w, 1.0)
	t.oscs[1] = default_osc(.Off, 0.0)
	t.oscs[2] = default_osc(.Off, 0.0)
	#partial switch w {
	case .Noise:
		t.decay, t.sustain, t.release = 0.12, 0, 0.05
	case .Sine, .Triangle:
		t.sustain = 0.8
	case .Saw:
		t.cutoff, t.resonance = 2400, 0.3
	}
	return t
}

// A rich 3-oscillator analog preset (detuned dual saws + sub square + resonant ladder filter).
@(private)
default_analog_timbre :: proc() -> Timbre {
	t := default_timbre(.Saw)
	t.oscs[0] = default_osc(.Saw, 0.75)
	t.oscs[0].detune = -7.0
	t.oscs[1] = default_osc(.Saw, 0.75)
	t.oscs[1].detune = +7.0
	t.oscs[2] = default_osc(.Square, 0.45)
	t.oscs[2].semi = -12
	t.oscs[2].duty = 0.5
	t.attack = 0.008
	t.decay = 0.28
	t.sustain = 0.55
	t.release = 0.30
	t.filter_mode = .LowPass24
	t.cutoff = 1100
	t.resonance = 0.45
	t.filter_env = 2600
	t.filter_decay = 0.25
	t.filter_sustain = 0.2
	t.key_track = 0.35
	t.drive = 0.18
	t.reverb = 0.25
	t.volume = 0.75
	return t
}

@(private)
default_track :: proc() -> Track {
	return Track{
		timbre          = default_timbre(.Square),
		volume          = 1.0,
		vol_target      = 1.0,
		out             = -1,
		speed           = 0.4,
		speed_to        = 0.4,
		load            = 0.5,
		load_to         = 0.5,
		audible         = true,
		drive           = -1,
		reverb_send     = -1,
		cutoff_override = -1,
		res_override    = -1,
		vib_rate        = -1,
	}
}

@(private)
voice_start :: proc(s: ^Synth, v: ^Synth_Voice, track_idx: int, timbre: Timbre, note, velocity: f32, midi_note: i16, player_id := 0, midi_ch: u8 = 0) {
	reuse := v.active && v.track == track_idx && timbre.mono && v.timbre.mode == timbre.mode
	if !v.active {
		v.ks_slot = -1
		v.cym_slot = -1
		v.flow_slot = -1
		v.pipe_slot = -1
		v.gran_slot = -1
	} else {
		if v.flow_slot >= 0 && (!is_living(timbre.mode) || v.timbre.mode != timbre.mode) {
			flow_release(s, &v.flow_slot)
		}
		if timbre.mode != .String && v.ks_slot >= 0 {
			ks_release_line(s, &v.ks_slot)
		}
		if timbre.mode != .Cymbal && v.cym_slot >= 0 {
			cym_release_line(s, &v.cym_slot)
		}
		if timbre.mode != .Pipe && v.pipe_slot >= 0 {
			pipe_release(s, &v.pipe_slot)
		}
		if timbre.mode != .Granular && v.gran_slot >= 0 {
			gran_release(s, &v.gran_slot)
		}
	}
	v.active = true
	v.track = track_idx
	v.timbre = timbre
	v.midi_note = midi_note
	v.midi_player = player_id
	v.midi_ch = midi_ch
	v.midi_slot = 0
	v.drum = false
	v.choke = 0
	v.cut_gain = 1
	v.cut_step = 0
	v.sustained = false
	v.note = note
	v.target = note
	v.slide_rate = 0
	v.velocity = clamp(velocity, 0, 1)
	if timbre.decay_track > 0 {
		k := math.pow(2, (60 - note) / 12 * timbre.decay_track)
		v.timbre.decay *= k
		if timbre.filter_decay > 0 do v.timbre.filter_decay *= k
		for &op in v.timbre.fm_ops do op.decay *= k
	}
	if timbre.velocity_filter != 0 {
		// A note of the usual velocity, 0.8, is as the instrument says
		k := math.pow(2, (v.velocity - 0.8) * timbre.velocity_filter)
		v.timbre.cutoff *= k
		v.timbre.filter_env *= k
	}
	adsr_trigger(&v.amp, reuse)
	adsr_trigger(&v.filt, reuse)
	v.fresh = true
	v.release_wait = false
	if !reuse {
		v.phase = {0, 0, 0}
		v.noise_reg = {1, 0x4001, 0x2A55}
		v.noise_out = {1, 1, 1}
		v.flt_l = {}
		v.flt_r = {}
	}
	if timbre.cabinet > 0 do cabinet_start(v, reuse)
	if timbre.mode == .FM {
		for k in 0 ..< 4 {
			op := &v.timbre.fm_ops[k]
			if op.wave != .Off && op.level > 0 {
				adsr_trigger(&v.fm_env[k], reuse)
				if !reuse {
					v.fm_phase[k] = 0
					v.fm_fb1[k] = 0
					v.fm_fb2[k] = 0
				}
			} else {
				v.fm_env[k] = {}
			}
		}
	} else if timbre.mode == .String {
		ks_excite(s, v)
	} else if timbre.mode == .Modal {
		modal_start(s, v)
	} else if timbre.mode == .Particle {
		particle_start(s, v)
	} else if timbre.mode == .Cymbal {
		cymbal_start(s, v)
	} else if is_living(timbre.mode) {
		flow_start(s, v, reuse)
	} else if timbre.mode == .Pipe {
		pipe_start(s, v, reuse)
	} else if timbre.mode == .Wavetable {
		wt_start(v, reuse)
	} else if timbre.mode == .Granular {
		gran_start(s, v, reuse)
	}
	v.arp_step = 0
	v.vib_phase = 0
}

// Silences a voice within `secs`, whatever its instrument would do when released.
@(private)
voice_cut :: proc(v: ^Synth_Voice, secs: f32) {
	if v.active && v.cut_step == 0 do v.cut_step = 1 / (max(secs, 0.001) * RATE)
}

// Ends a voice at once and gives back what it holds.
@(private)
voice_end :: proc(s: ^Synth, v: ^Synth_Voice) {
	if v.flow_slot >= 0 do flow_release(s, &v.flow_slot)
	if v.ks_slot >= 0 do ks_release_line(s, &v.ks_slot)
	if v.cym_slot >= 0 do cym_release_line(s, &v.cym_slot)
	if v.pipe_slot >= 0 do pipe_release(s, &v.pipe_slot)
	if v.gran_slot >= 0 do gran_release(s, &v.gran_slot)
	v.active = false
}

@(private)
voice_release :: proc(v: ^Synth_Voice) {
	if !v.active do return
	t := &v.timbre
	// `note(); release();` lands both on one tick. An envelope still at 0 has nothing
	// to fade, so the note would be silent: let it reach its peak first.
	if v.fresh && (t.mode == .FM || amp_shapes(t)) {
		v.release_wait = true
		return
	}
	adsr_release(&v.filt, filter_adsr(t))
	if amp_shapes(t) do adsr_release(&v.amp, amp_adsr(t))
	#partial switch t.mode {
	case .FM:       for &env, k in v.fm_env do adsr_release(&env, op_adsr(t, k))
	case .String:   v.ks_released = true
	case .Modal:    v.mod_released = true
	case .Particle: v.part_released = true
	case .Cymbal:   v.cym_released = true
	}
}

@(private)
in_attack :: proc(v: ^Synth_Voice) -> bool {
	if amp_shapes(&v.timbre) && v.amp.stage == .Attack do return true
	if v.timbre.mode == .FM do for env in v.fm_env do if env.stage == .Attack do return true
	return false
}

// The modes whose notes die away by themselves. There the amp ADSR has to be asked for (amp_env).
@(private)
dies_away :: proc(mode: Synth_Mode) -> bool {
	#partial switch mode {
	case .FM, .String, .Modal, .Particle, .Cymbal: return true
	}
	return false
}

// True if the amp ADSR shapes the notes of an instrument
@(private)
amp_shapes :: proc(t: ^Timbre) -> bool { return t.amp_env || !dies_away(t.mode) }

@(private)
osc_sample :: proc(o: ^Osc_Spec, phase: ^f32, nreg: ^u32, nout: ^f32, base_pitch: f32) -> f32 {
	if o.wave == .Off || o.level <= 0 do return 0
	pitch := base_pitch + o.semi + o.detune * 0.01
	freq := 440.0 * math.pow(2.0, (pitch - 69.0) / 12.0)
	dt := clamp(freq / RATE, 0.0, 0.5)

	x: f32
	switch o.wave {
	case .Square:
		duty := o.duty if (o.duty > 0.01 && o.duty < 0.99) else 0.5
		x = 1 if phase^ < duty else -1
		x += poly_blep(phase^, dt)
		x -= poly_blep(fract(phase^ + 1 - duty), dt)
	case .Saw:
		x = 2 * phase^ - 1 - poly_blep(phase^, dt)
	case .Triangle:
		x = 1 - 4 * abs(phase^ - 0.5)
	case .Sine:
		x = math.sin(phase^ * 2 * math.PI)
	case .Noise:
		x = nout^
		dt = clamp(freq * 8 / RATE, 0.0, 1.0)
	case .Table:
		p := phase^ * TABLE_SIZE
		a := int(p) % TABLE_SIZE
		t := p - f32(int(p))
		x = o.table[a] * (1 - t) + o.table[(a + 1) % TABLE_SIZE] * t
	case .Off:
		return 0
	}

	phase^ += dt
	if phase^ >= 1 {
		phase^ -= 1
		if o.wave == .Noise {
			if nreg^ == 0 do nreg^ = 1
			bit := (nreg^ ~ (nreg^ >> 1)) & 1
			nreg^ = (nreg^ >> 1) | (bit << 14)
			nout^ = 1 if (nreg^ & 1) == 1 else -1
		}
	}
	return x * o.level
}

// --- Envelopes ---------------------------------------------------------------

// An exponential decay is at 1% after the time given, and over at 0.05%
@(private) EXP_FALL :: 4.6
@(private) EXP_END  :: 0.0005
// An exponential attack heads for more than full level, so that it arrives in the time given
@(private) EXP_AIM  :: 1.25
@(private) EXP_RISE :: 1.609438 // ln(EXP_AIM / (EXP_AIM - 1))

@(private)
amp_adsr :: proc(t: ^Timbre) -> Adsr_Spec {
	return {t.attack, t.hold, t.decay, t.sustain, t.release, t.exponential}
}

// What the filter's own envelope leaves open is that of the amplifier
@(private)
filter_adsr :: proc(t: ^Timbre) -> Adsr_Spec {
	return {
		t.filter_attack  if t.filter_attack > 0   else t.attack,
		t.hold           if t.filter_decay <= 0   else 0,
		t.filter_decay   if t.filter_decay > 0    else t.decay,
		t.filter_sustain if t.filter_sustain >= 0 else t.sustain,
		t.filter_release if t.filter_release > 0  else t.release,
		t.exponential,
	}
}

@(private)
op_adsr :: proc(t: ^Timbre, k: int) -> Adsr_Spec {
	op := &t.fm_ops[k]
	return {op.attack, 0, op.decay, op.sustain, op.release, t.exponential}
}

// Starts an envelope, from where it is if the voice goes on (`legato`), so without a click
@(private)
adsr_trigger :: proc(e: ^Adsr_State, legato: bool) {
	e.stage = .Attack
	if !legato do e.level = 0
}

@(private)
adsr_release :: proc(e: ^Adsr_State, a: Adsr_Spec) {
	if e.stage == .Off || e.stage == .Release do return
	e.stage = .Release
	e.fall = (EXP_FALL if a.exponential else e.level) / (max(a.release, 0.002) * RATE)
}

// One sample further; the new level
@(private)
adsr_step :: proc(e: ^Adsr_State, a: Adsr_Spec) -> f32 {
	switch e.stage {
	case .Attack:
		step := 1 / (max(a.attack, 0.001) * RATE)
		e.level += (EXP_AIM - e.level) * EXP_RISE * step if a.exponential else step
		if e.level >= 1 {
			e.level = 1
			e.left = a.hold * RATE
			e.stage = .Hold if e.left >= 1 else .Decay
		}
	case .Hold:
		e.left -= 1
		if e.left < 1 do e.stage = .Decay
	case .Decay:
		end := a.sustain
		if a.exponential {
			e.level -= (e.level - a.sustain) * EXP_FALL / (max(a.decay, 0.001) * RATE)
			end += EXP_END
		} else {
			e.level -= (1 - a.sustain) / (max(a.decay, 0.001) * RATE)
		}
		if e.level <= end {
			e.level = a.sustain
			e.stage = .Sustain if a.sustain > 0 else .Off
		}
	case .Sustain:
		e.level = a.sustain
	case .Release:
		e.level -= e.fall * e.level if a.exponential else e.fall
		if e.level <= (EXP_END if a.exponential else 0) {
			e.level = 0
			e.stage = .Off
		}
	case .Off:
	}
	return e.level
}

// --- The guitar amplifier ----------------------------------------------------

// The speaker: no deep lows, a peak where a pick bites, and nothing of the fizz above
@(private)
cabinet_start :: proc(v: ^Synth_Voice, legato: bool) {
	if !legato {
		v.cab = {}
		v.amp_hp, v.amp_in = 0, 0
	}
	biquad_highpass(&v.cab[0], 85, 0.75)
	biquad_peaking(&v.cab[1], 130, 3, 1.0)
	biquad_peaking(&v.cab[2], 2700, 6, 1.1)
	biquad_lowpass(&v.cab[3], 5000, 0.54)
	biquad_lowpass(&v.cab[4], 5000, 1.31)
}

// The drive between a preamplifier that thins the lows, so that they don't blur the rest, and
// the speaker. It has the gain to hold a dying string up. The drive runs at four times the rate: its overtones would fold back otherwise.
@(private)
amplifier :: proc(v: ^Synth_Voice, x, drive, mix: f32) -> f32 {
	v.amp_hp += (x - v.amp_hp) * (2 * math.PI * 220 / f32(RATE))
	tight := (x - v.amp_hp * 0.8) * (1 + 40 * drive * drive) // a string is soon far softer than its pick
	y := tight
	if drive > 0 {
		step := (tight - v.amp_in) * 0.25
		y = 0
		// shape(), with what stays the same worked out once
		g, bias, middle, scale := shape_terms(drive)
		for k in 1 ..= 4 do y += math.tanh((v.amp_in + step * f32(k) + bias) * g)
		y = (y * 0.25 - middle) * scale
	}
	v.amp_in = tight
	for &b in v.cab do y = biquad_step(&b, y, 0)
	return x + (y - x) * mix
}

// Applies any of the 8 resonant filter topologies to one channel.
@(private)
filter_step_ch :: #force_inline proc(x, fc, res, drive: f32, mode: Filter_Mode, st: ^Filter_State) -> f32 {
	in_gain := 1.0 + drive * 5.0
	out_scale := 1.0 / (1.0 + drive * 0.45)
	xin := x * in_gain

	switch mode {
	case .LowPass24:
		f := clamp(2.0 * math.sin(math.PI * fc / (RATE * 2.0)), 0.0005, 0.85)
		k := res * 3.85
		for _ in 0 ..< 2 {
			fb := math.tanh(st.s[3])
			inp := math.tanh(xin - k * fb)
			st.s[0] += f * (inp - math.tanh(st.s[0]))
			st.s[1] += f * (math.tanh(st.s[0]) - math.tanh(st.s[1]))
			st.s[2] += f * (math.tanh(st.s[1]) - math.tanh(st.s[2]))
			st.s[3] += f * (math.tanh(st.s[2]) - math.tanh(st.s[3]))
		}
		return st.s[3] * (1.0 + k * 0.25) * out_scale

	case .LowPass12, .BandPass, .HighPass, .Notch:
		g := math.tan(math.PI * fc / RATE)
		k := 2.0 - 1.96 * res
		a1 := 1.0 / (1.0 + g * (g + k))
		a2 := g * a1
		a3 := g * a2
		v3 := xin - st.ic2
		v1 := a1 * st.ic1 + a2 * v3
		v2 := st.ic2 + a2 * st.ic1 + a3 * v3
		if mode == .Notch {
			// Keep Notch states linear so xin - k * v1 cancels the center frequency cleanly.
			st.ic1 = clamp(2 * v1 - st.ic1, -16.0, 16.0)
			st.ic2 = clamp(2 * v2 - st.ic2, -16.0, 16.0)
			return (xin - k * v1) * out_scale
		}
		st.ic1 = math.tanh(2 * v1 - st.ic1)
		st.ic2 = math.tanh(2 * v2 - st.ic2)
		#partial switch mode {
		case .LowPass12: return v2 * out_scale
		case .BandPass:  return v1 * out_scale
		case .HighPass:  return (xin - k * v1 - v2) * out_scale
		}

	case .Acid:
		// 2x oversampled Zavalishin TPT TB-303 coupled diode ladder
		fc_d := clamp(fc / 1.41421356, 20.0, RATE * 0.44)
		g := clamp(math.tan(math.PI * fc_d / (RATE * 2.0)), 0.0005, 1.35)
		g4 := g / (1.0 + g)
		d3 := 1.0 / (1.0 + 2.0 * g - g * g4)
		g3 := g * d3
		d2 := 1.0 / (1.0 + 2.0 * g - g * g3)
		g2 := g * d2
		d1 := 1.0 / (1.0 + 3.0 * g - g * g2)
		g1 := 2.0 * g * d1
		g_tot := g4 * g3 * g2 * g1
		k := res * res * 17.5 + res * 1.2
		DIODE_BIAS :: f32(0.04)
		DIODE_OFF := math.tanh(DIODE_BIAS)
		y3: f32
		for _ in 0 ..< 2 {
			s4 := st.s[3] / (1.0 + g)
			s3 := (st.s[2] + g * s4) * d3
			s2 := (st.s[1] + g * s3) * d2
			s1 := (st.s[0] + g * s2) * d1
			s_tot := s4 + g4 * (s3 + g3 * (s2 + g2 * s1))
			u := (xin - k * (s_tot - st.hp)) / (1.0 + k * g_tot)
			u = math.tanh(u * 1.15 + DIODE_BIAS) - DIODE_OFF
			y0 := g1 * u + s1
			y1 := g2 * y0 + s2
			y2 := g3 * y1 + s3
			y3 = g4 * y2 + s4
			st.s[0] = 2.0 * math.tanh((2.0 * y0 - st.s[0]) * 0.5)
			st.s[1] = 2.0 * math.tanh((2.0 * y1 - st.s[1]) * 0.5)
			st.s[2] = 2.0 * math.tanh((2.0 * y2 - st.s[2]) * 0.5)
			st.s[3] = 2.0 * math.tanh((2.0 * y3 - st.s[3]) * 0.5)
			st.hp += 0.0052 * (y3 - st.hp)
		}
		return math.tanh(y3 * 1.45 * (1.0 + res * 0.85)) * out_scale

	case .MS20:
		// 2x oversampled TPT Sallen-Key 12 dB/oct LP with diode-clipped feedback
		g := clamp(math.tan(math.PI * fc / (RATE * 2.0)), 0.0005, 1.8)
		G := g / (1.0 + g)
		k := res * 2.35
		denom := 1.0 - k * G * (1.0 - G)
		clip_g := 1.0 + drive * 0.6
		MS_BIAS :: f32(0.06)
		MS_OFF := math.tanh(MS_BIAS)
		y2: f32
		for _ in 0 ..< 2 {
			y1_est := (G * xin + st.ic1 - k * G * st.ic2) / denom
			bp := (1.0 - G) * y1_est - st.ic2
			fb := math.tanh(k * bp * clip_g + MS_BIAS) - MS_OFF
			y1 := G * (xin + fb) + st.ic1
			y2 = G * y1 + st.ic2
			st.ic1 = 2.5 * math.tanh((2.0 * y1 - st.ic1) * 0.4)
			st.ic2 = 2.5 * math.tanh((2.0 * y2 - st.ic2) * 0.4)
		}
		return math.tanh(y2 * 1.05) * out_scale

	case .LadderHot:
		// 2x oversampled self-oscillating 4-pole ladder with bass-preserving feedback
		xh := x * (1.2 + drive * 5.0)
		f := clamp(2.0 * math.sin(math.PI * fc / (RATE * 2.0)), 0.0005, 0.88)
		k := res * 4.55
		for _ in 0 ..< 2 {
			fb := math.tanh(st.s[3] - 0.32 * xh)
			inp := math.tanh(xh - k * fb)
			st.s[0] += f * (inp - math.tanh(st.s[0]))
			st.s[1] += f * (math.tanh(st.s[0]) - math.tanh(st.s[1]))
			st.s[2] += f * (math.tanh(st.s[1]) - math.tanh(st.s[2]))
			st.s[3] += f * (math.tanh(st.s[2]) - math.tanh(st.s[3]))
		}
		return math.tanh(st.s[3] * (1.0 + res * 0.6)) * out_scale
	}
	return x
}

// Renders stereo (l, r) + mono send for any polyphonic synth voice across all 12 SynthModes.
@(private)
synth_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, tr: ^Track) -> (out_l, out_r, send_x: f32) {
	if !v.active {
		return 0, 0, 0
	}
	t := &v.timbre
	v.fresh = false
	if v.release_wait && !in_attack(v) {
		v.release_wait = false
		voice_release(v)
	}
	if t.mode == .Analog && v.amp.stage == .Off {
		v.active = false
		return 0, 0, 0
	}

	// Portamento
	if v.slide_rate > 0 {
		if v.note < v.target {
			v.note = min(v.note + v.slide_rate, v.target)
		} else {
			v.note = max(v.note - v.slide_rate, v.target)
		}
		if v.note == v.target do v.slide_rate = 0
	}

	mc := midi_controls(s, v)
	pitch := v.note + mc.bend
	if v.arp_step > 0 do pitch += v.arp[v.arp_step - 1]

	vib_rate := tr.vib_rate if tr.vib_rate >= 0 else t.vibrato_rate
	vib_depth := tr.vib_depth if tr.vib_rate >= 0 else t.vibrato_depth
	if mod := min(mc.mod + mc.pressure, 1); mod > 0 {
		if vib_rate <= 0 do vib_rate = 5.5
		vib_depth += mod * 0.75
	}
	if vib_rate > 0 && vib_depth != 0 {
		v.vib_phase += vib_rate / RATE
		if v.vib_phase >= 1 do v.vib_phase -= 1
		pitch += vib_depth * math.sin(v.vib_phase * 2 * math.PI)
	}

	// Synthesize raw voice signal according to Synth_Mode
	x, xl, xr: f32
	is_stereo := false
	switch t.mode {
	case .Analog:
		gain_sum: f32
		for k in 0 ..< 3 {
			if t.oscs[k].wave != .Off && t.oscs[k].level > 0 {
				x += osc_sample(&t.oscs[k], &v.phase[k], &v.noise_reg[k], &v.noise_out[k], pitch)
				gain_sum += t.oscs[k].level
			}
		}
		if gain_sum > 1.0 do x /= math.sqrt(gain_sum)
		adsr_step(&v.amp, amp_adsr(t))
		if v.amp.stage == .Off {
			v.active = false
			return 0, 0, 0
		}
	case .FM:
		alive: bool
		x, alive = fm_voice_render(v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .String:
		alive: bool
		x, alive = ks_voice_render(s, v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Modal:
		alive: bool
		x, alive = modal_voice_render(v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Particle:
		alive: bool
		x, alive = particle_voice_render(v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Cymbal:
		alive: bool
		x, alive = cymbal_voice_render(s, v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Motor, .Air, .Voice:
		alive: bool
		x, alive = living_voice_render(s, v, tr, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Pipe:
		alive: bool
		x, alive = pipe_voice_render(s, v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
	case .Wavetable:
		alive: bool
		xl, xr, alive = wt_voice_render(s, v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
		is_stereo = true
	case .Granular:
		alive: bool
		xl, xr, alive = gran_voice_render(s, v, pitch)
		if !alive {
			v.active = false
			return 0, 0, 0
		}
		is_stereo = true
	}

	// Filter ADSR (only stepped if filter_env is active)
	if t.filter_env != 0 do adsr_step(&v.filt, filter_adsr(t))

	// Analog resonant filter (cutoff + filter envelope + keyboard tracking)
	base_cut := tr.cutoff_override if tr.cutoff_override >= 0 else t.cutoff
	res := tr.res_override if tr.res_override >= 0 else t.resonance
	if mc.bright != 1 {
		if base_cut <= 0 do base_cut = 18000 // no filter: darker needs one
		base_cut *= mc.bright
	}
	res += mc.reso
	if base_cut > 0 {
		fc := base_cut + t.filter_env * v.filt.level
		if t.key_track > 0 {
			fc *= math.pow(2.0, (pitch - 60.0) / 12.0 * t.key_track)
		}
		fc = clamp(fc, 20.0, RATE * 0.44)
		res = clamp(res, 0.0, 0.995)

		if is_stereo {
			xl = filter_step_ch(xl, fc, res, t.filter_drive, t.filter_mode, &v.flt_l)
			xr = filter_step_ch(xr, fc, res, t.filter_drive, t.filter_mode, &v.flt_r)
		} else {
			x = filter_step_ch(x, fc, res, t.filter_drive, t.filter_mode, &v.flt_l)
		}
	}

	pan := tr.pan if tr.pan_set else t.pan
	if mc.pan_set {
		if v.drum && tr.pan_set do pan += t.pan
		if !v.drum && !tr.pan_set do pan = 0
		pan = clamp(pan + mc.pan, -1, 1)
	}
	angle := (pan + 1) * math.PI / 4

	if is_stereo {
		g := t.volume * 0.55
		xl *= g
		xr *= g
		if tr.drive < 0 && t.drive > 0 {
			xl = shape(xl, t.drive)
			xr = shape(xr, t.drive)
		}
		// Apply track/timbre pan balance to stereo unison/cloud output
		out_l = xl * math.cos(angle) * 1.41421356
		out_r = xr * math.sin(angle) * 1.41421356
		send_x = (out_l + out_r) * 0.5
		return out_l, out_r, send_x
	}

	// Apply envelope/velocity/volume (non-Analog modes bake envelope & velocity into x)
	gain: f32 = 0.55
	if t.mode == .Analog do gain = v.amp.level * v.velocity * 0.5

	// Voice-level timbre distortion (track-level tr.drive runs on the track stereo bus)
	drive := t.drive if tr.drive < 0 else 0
	if t.cabinet > 0 {
		// The volume is a knob behind the amplifier: it doesn't change the tone
		x = amplifier(v, x * gain, drive, t.cabinet) * t.volume
		// The drive levels soft and hard notes: some of the difference has to come back
		if drive > 0 do x *= 0.35 + 0.65 * v.velocity
	} else {
		x *= gain * t.volume
		if drive > 0 do x = shape(x, drive)
	}

	// Behind the drive, which would flatten it: this is what gives a distorted string its attack
	if t.amp_env && dies_away(t.mode) {
		x *= adsr_step(&v.amp, amp_adsr(t))
		if v.amp.stage == .Off {
			voice_end(s, v)
			return 0, 0, 0
		}
	}

	return x * math.cos(angle), x * math.sin(angle), x
}

// Asymmetric warm analog waveshaping distortion (adds subtle 2nd + 3rd harmonics).
@(private)
shape :: proc(x, drive: f32) -> f32 {
	g, bias, middle, scale := shape_terms(drive)
	return (math.tanh((x + bias) * g) - middle) * scale
}

@(private)
shape_terms :: #force_inline proc(drive: f32) -> (g, bias, middle, scale: f32) {
	REF :: 0.4
	g = 1.0 + drive * 24.0
	bias = drive * 0.08
	return g, bias, math.tanh(bias * g), REF / math.tanh(g * REF)
}

@(private)
soft_clip :: proc(x: f32) -> f32 {
	if x > -0.9 && x < 0.9 do return x
	return math.tanh(x)
}

@(private)
fract :: proc(x: f32) -> f32 { return x - math.floor(x) }

// Band-limits discontinuities in square and saw waves to suppress aliasing.
@(private)
poly_blep :: proc(t, dt: f32) -> f32 {
	if dt <= 0 do return 0
	if t < dt {
		x := t / dt
		return x + x - x * x - 1
	}
	if t > 1 - dt {
		x := (t - 1) / dt
		return x * x + x + x + 1
	}
	return 0
}

// --- reverb: Freeverb (Jezar at Dreampoint), 8 combs and 4 allpasses per side ---

@(private) COMB_TUNING    :: [8]int{1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617}
@(private) ALLPASS_TUNING :: [4]int{556, 441, 341, 225}
@(private) STEREO_SPREAD  :: 23

@(private)
reverb_init :: proc(r: ^Reverb) {
	scale := f32(RATE) / 44100.0
	combs := COMB_TUNING
	alls := ALLPASS_TUNING
	for side in 0 ..< 2 {
		for k in 0 ..< 8 {
			n := int(f32(combs[k] + side * STEREO_SPREAD) * scale)
			r.combs[side][k].buf = make([]f32, n, runtime.heap_allocator())
		}
		for k in 0 ..< 4 {
			n := int(f32(alls[k] + side * STEREO_SPREAD) * scale)
			r.alls[side][k].buf = make([]f32, n, runtime.heap_allocator())
		}
	}
}

@(private)
reverb_destroy :: proc(r: ^Reverb) {
	for &side in r.combs {
		for &cb in side do delete(cb.buf, runtime.heap_allocator())
	}
	for &side in r.alls {
		for &ap in side do delete(ap.buf, runtime.heap_allocator())
	}
}

@(private)
reverb_set :: proc(r: ^Reverb, room, damping, wet: f32) {
	r.feedback = clamp(room, 0, 1) * 0.28 + 0.7
	r.damp = clamp(damping, 0, 1) * 0.4
	r.wet = clamp(wet, 0, 1) * 3.0
}

@(private)
reverb_sample :: proc(r: ^Reverb, input: f32) -> (f32, f32) {
	x := input * 0.015
	out: [2]f32
	for side in 0 ..< 2 {
		acc: f32
		for &cb in r.combs[side] {
			y := cb.buf[cb.idx]
			cb.store = y * (1 - r.damp) + cb.store * r.damp
			cb.buf[cb.idx] = x + cb.store * r.feedback
			cb.idx += 1
			if cb.idx >= len(cb.buf) do cb.idx = 0
			acc += y
		}
		for &ap in r.alls[side] {
			b := ap.buf[ap.idx]
			ap.buf[ap.idx] = acc + b * 0.5
			ap.idx += 1
			if ap.idx >= len(ap.buf) do ap.idx = 0
			acc = b - acc
		}
		out[side] = acc * r.wet
	}
	return out[0], out[1]
}
