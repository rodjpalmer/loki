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
	decay:          f32,
	sustain:        f32,
	release:        f32,
	// Filter & Filter ADSR
	filter_mode:    Filter_Mode,
	cutoff:         f32, // Hz (0 = bypass)
	resonance:      f32, // 0..1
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
	exponential:    bool, // decay and release fall fast at first, as those of a string do
	decay_track:    f32,  // 0..1: how much sooner high notes die away (1: twice as soon each octave)
	velocity_filter: f32, // octaves the cutoff rises from the softest note to the loudest
	reverb:         f32, // 0..1 reverb send
	volume:         f32, // 0..1
	pan:            f32, // -1..1
	mono:           bool, // true = monophonic/legato track voice; false = polyphonic
}

@(private) Stage :: enum u8 { Off, Attack, Decay, Sustain, Release }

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
	stage:        Stage,
	level:        f32,
	release_step: f32,
	fresh:        bool,   // started, but nothing of it rendered yet
	release_wait: bool,   // released while fresh: let go once the attack is over

	// Filter envelope
	f_stage:      Stage,
	f_level:      f32,
	f_rel_step:   f32,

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
	fm_stage:     [4]Stage,
	fm_level:     [4]f32,
	fm_rel_step:  [4]f32,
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

	// Filter state: 4-pole ladder stages + 2-pole SVF state (L + R for stereo voices)
	ladder:       [4]f32,
	ic1, ic2:     f32,
	ladder_r:     [4]f32,
	ic1_r, ic2_r: f32,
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
	v.stage = .Attack
	v.f_stage = .Attack
	v.fresh = true
	v.release_wait = false
	if !reuse {
		v.level = 0
		v.f_level = 0
		v.phase = {0, 0, 0}
		v.noise_reg = {1, 0x4001, 0x2A55}
		v.noise_out = {1, 1, 1}
		v.ladder = {}
		v.ic1, v.ic2 = 0, 0
		v.ladder_r = {}
		v.ic1_r, v.ic2_r = 0, 0
	}
	if timbre.mode == .FM {
		for k in 0 ..< 4 {
			op := &v.timbre.fm_ops[k]
			if op.wave != .Off && op.level > 0 {
				v.fm_stage[k] = .Attack
				if !reuse {
					v.fm_phase[k] = 0
					v.fm_level[k] = 0
					v.fm_fb1[k] = 0
					v.fm_fb2[k] = 0
				}
			} else {
				v.fm_stage[k] = .Off
				v.fm_level[k] = 0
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
	// `note(); release();` lands both on one tick. An envelope still at 0 has nothing
	// to fade, so the note would be silent: let it reach its peak first.
	if v.fresh && (v.timbre.mode == .Analog || v.timbre.mode == .FM || is_living(v.timbre.mode) ||
		v.timbre.mode == .Pipe || v.timbre.mode == .Wavetable || v.timbre.mode == .Granular) {
		v.release_wait = true
		return
	}
	if v.timbre.mode == .FM {
		for k in 0 ..< 4 {
			if v.fm_stage[k] != .Off && v.fm_stage[k] != .Release {
				v.fm_stage[k] = .Release
				v.fm_rel_step[k] = release_rate(&v.timbre, v.fm_level[k], v.timbre.fm_ops[k].release)
			}
		}
		if v.f_stage != .Off && v.f_stage != .Release {
			v.f_stage = .Release
			frel := v.timbre.filter_release if v.timbre.filter_release > 0 else v.timbre.release
			v.f_rel_step = release_rate(&v.timbre, v.f_level, frel)
		}
		return
	}
	if v.timbre.mode == .String {
		v.ks_released = true
		return
	}
	if v.timbre.mode == .Modal {
		v.mod_released = true
		return
	}
	if v.timbre.mode == .Particle {
		v.part_released = true
		return
	}
	if v.timbre.mode == .Cymbal {
		v.cym_released = true
		return
	}
	if v.stage == .Off || v.stage == .Release do return
	v.stage = .Release
	v.release_step = release_rate(&v.timbre, v.level, v.timbre.release)
	if v.f_stage != .Off && v.f_stage != .Release {
		v.f_stage = .Release
		frel := v.timbre.filter_release if v.timbre.filter_release > 0 else v.timbre.release
		v.f_rel_step = release_rate(&v.timbre, v.f_level, frel)
	}
}

@(private)
in_attack :: proc(v: ^Synth_Voice) -> bool {
	if v.timbre.mode != .FM do return v.stage == .Attack
	for stage in v.fm_stage do if stage == .Attack do return true
	return false
}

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

// An exponential decay is at 1% after the time given, and over at 0.05%
@(private) EXP_FALL :: 4.6
@(private) EXP_END  :: 0.0005

// What step_adsr takes away each sample: of a line, or a share of what is left
@(private)
release_rate :: proc(t: ^Timbre, level, secs: f32) -> f32 {
	return (EXP_FALL if t.exponential else level) / (max(secs, 0.002) * RATE)
}

@(private)
step_adsr :: proc(stage: ^Stage, level: ^f32, rel_step: f32, atk, dec, sus: f32, exponential := false) {
	switch stage^ {
	case .Attack:
		level^ += 1.0 / (max(atk, 0.001) * RATE)
		if level^ >= 1 {
			level^ = 1
			stage^ = .Decay
		}
	case .Decay:
		end := sus
		if exponential {
			level^ -= (level^ - sus) * EXP_FALL / (max(dec, 0.001) * RATE)
			end += EXP_END
		} else {
			level^ -= (1 - sus) / (max(dec, 0.001) * RATE)
		}
		if level^ <= end {
			level^ = sus
			stage^ = Stage.Sustain if sus > 0 else Stage.Off
		}
	case .Sustain:
		level^ = sus
	case .Release:
		level^ -= rel_step * level^ if exponential else rel_step
		if level^ <= (EXP_END if exponential else 0) {
			level^ = 0
			stage^ = .Off
		}
	case .Off:
	}
}

// Applies the voice's resonant ladder or SVF filter to one channel.
@(private)
voice_filter_ch :: #force_inline proc(x, fc, res: f32, mode: Filter_Mode, ladder: ^[4]f32, ic1, ic2: ^f32) -> f32 {
	switch mode {
	case .LowPass24:
		f := clamp(2.0 * math.sin(math.PI * fc / (RATE * 2.0)), 0.0005, 0.85)
		k := res * 3.85
		for _ in 0 ..< 2 {
			fb := math.tanh(ladder[3])
			inp := math.tanh(x - k * fb)
			ladder[0] += f * (inp - math.tanh(ladder[0]))
			ladder[1] += f * (math.tanh(ladder[0]) - math.tanh(ladder[1]))
			ladder[2] += f * (math.tanh(ladder[1]) - math.tanh(ladder[2]))
			ladder[3] += f * (math.tanh(ladder[2]) - math.tanh(ladder[3]))
		}
		return ladder[3] * (1.0 + k * 0.25)

	case .LowPass12, .BandPass, .HighPass:
		g := math.tan(math.PI * fc / RATE)
		k := 2.0 - 1.96 * res
		a1 := 1.0 / (1.0 + g * (g + k))
		a2 := g * a1
		a3 := g * a2
		v3 := x - ic2^
		v1 := a1 * ic1^ + a2 * v3
		v2 := ic2^ + a2 * ic1^ + a3 * v3
		ic1^ = math.tanh(2 * v1 - ic1^)
		ic2^ = math.tanh(2 * v2 - ic2^)
		#partial switch mode {
		case .LowPass12: return v2
		case .BandPass:  return v1
		case .HighPass:  return x - k * v1 - v2
		}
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
	if t.mode == .Analog && v.stage == .Off {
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
		step_adsr(&v.stage, &v.level, v.release_step, t.attack, t.decay, t.sustain, t.exponential)
		if v.stage == .Off {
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
	if t.filter_env != 0 {
		fatk := t.filter_attack if t.filter_attack > 0 else t.attack
		fdec := t.filter_decay if t.filter_decay > 0 else t.decay
		fsus := t.filter_sustain if t.filter_sustain >= 0 else t.sustain
		step_adsr(&v.f_stage, &v.f_level, v.f_rel_step, fatk, fdec, fsus, t.exponential)
	}

	// Analog resonant filter (cutoff + filter envelope + keyboard tracking)
	base_cut := tr.cutoff_override if tr.cutoff_override >= 0 else t.cutoff
	res := tr.res_override if tr.res_override >= 0 else t.resonance
	if mc.bright != 1 {
		if base_cut <= 0 do base_cut = 18000 // no filter: darker needs one
		base_cut *= mc.bright
	}
	res += mc.reso
	if base_cut > 0 {
		fc := base_cut + t.filter_env * v.f_level
		if t.key_track > 0 {
			fc *= math.pow(2.0, (pitch - 60.0) / 12.0 * t.key_track)
		}
		fc = clamp(fc, 20.0, RATE * 0.44)
		res = clamp(res, 0.0, 0.995)

		if is_stereo {
			xl = voice_filter_ch(xl, fc, res, t.filter_mode, &v.ladder, &v.ic1, &v.ic2)
			xr = voice_filter_ch(xr, fc, res, t.filter_mode, &v.ladder_r, &v.ic1_r, &v.ic2_r)
		} else {
			x = voice_filter_ch(x, fc, res, t.filter_mode, &v.ladder, &v.ic1, &v.ic2)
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
	if t.mode == .Analog {
		x *= v.level * v.velocity * t.volume * 0.5
	} else {
		x *= t.volume * 0.55
	}

	// Voice-level timbre distortion (track-level tr.drive runs on the track stereo bus)
	if tr.drive < 0 && t.drive > 0 do x = shape(x, t.drive)

	return x * math.cos(angle), x * math.sin(angle), x
}

// Asymmetric warm analog waveshaping distortion (adds subtle 2nd + 3rd harmonics).
@(private)
shape :: proc(x, drive: f32) -> f32 {
	REF :: 0.4
	g := 1.0 + drive * 24.0
	bias := drive * 0.08
	return (math.tanh((x + bias) * g) - math.tanh(bias * g)) / math.tanh(g * REF) * REF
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
