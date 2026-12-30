// loki/audio/synths_ext.odin:
// Three additional synthesis engines for loki:audio:
// 1. Physical Blown Pipe / Reed / Brass Waveguide (SynthMode.Pipe):
//    Flute & Ocarina (embouchure jet waveguide), Clarinet & Sax (single-reed bore),
//    and Brass (lip-oscillator + horn bore), using pooled delay lines.
// 2. 2D Morphing Wavetable + Stereo Unison (SynthMode.Wavetable):
//    6 built-in 16-frame procedural banks (Analog, Glass, Acid, Vocal, Metallic,
//    Organ) + custom user multi-frame tables, envelope/LFO frame morphing, and
//    1..7 detuned stereo-spread unison voices.
// 3. Granular Sample Cloud Synth (SynthMode.Granular):
//    Up to 16 overlapping Hann-windowed stereo grains per voice over any loaded
//    audio.Sample, with independent playhead scan/freeze, grain size, density,
//    position spray, pitch tracking + jitter, and stereo spread.
package loki_audio

import "base:runtime"
import "core:math"

// --- 1. Blown Pipe / Reed / Brass -------------------------------------------

Pipe_Kind :: enum i32 {
	Flute    = 0,
	Clarinet = 1,
	Sax      = 2,
	Brass    = 3,
	Ocarina  = 4,
}

Pipe_Spec :: struct {
	kind:     Pipe_Kind,
	breath:   f32, // 0..1 breath noise mix
	pressure: f32, // 0..1 blowing pressure / overblow drive
	reed:     f32, // 0..1 reed stiffness / jet offset / lip tension
	damping:  f32, // 0..1 bore reflection damping
}

PIPE_MAX_DELAY :: 2048
PIPE_JET_MAX   :: 1024
PIPE_CONTROL   :: 32 // samples between two looks at the pitch

@(private)
Pipe_State :: struct {
	used:      bool,
	bore:      [PIPE_MAX_DELAY]f32,
	jet:       [PIPE_JET_MAX]f32,
	bore_w:    int,
	jet_w:     int,
	refl_lp:   f32,
	refl_dc:   f32,
	// from pipe_tune
	lp, hp:    f32,
	bore_d:    f32, // delay of the bore now, on its way to bore_to
	bore_to:   f32,
	jet_d:     f32,
	lip_in:    f32,
	lip_a1:    f32,
	lip_a2:    f32,
	wait:      int,
	phase:     f32,
	soft, soft1, soft2: f32, // flutes: what the mouth hole lets out
	dc_x:      f32,
	dc_y:      f32,
	lip_y1:    f32,
	lip_y2:    f32,
	noise_reg: u32,
}

@(private)
default_pipe_spec :: proc(kind: Pipe_Kind = .Flute, breath: f32 = 0.20, pressure: f32 = 0.72, reed: f32 = 0.50, damping: f32 = 0.35) -> Pipe_Spec {
	return Pipe_Spec{
		kind     = kind,
		breath   = clamp(breath, 0, 1),
		pressure = clamp(pressure, 0.1, 1),
		reed     = clamp(reed, 0, 1),
		damping  = clamp(damping, 0, 1),
	}
}

@(private)
default_pipe_timbre :: proc(kind: Pipe_Kind = .Flute, breath: f32 = 0.20, pressure: f32 = 0.72, reed: f32 = 0.50, damping: f32 = 0.35) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Pipe
	t.pipe = default_pipe_spec(kind, breath, pressure, reed, damping)
	t.attack = 0.065
	t.decay = 0.12
	t.sustain = 0.85
	t.release = 0.14
	t.cutoff = 0
	t.vibrato_rate = 5.2
	t.vibrato_depth = 0.12
	t.reverb = 0.35
	t.volume = 0.85
	return t
}

@(private)
preset_pipe_flute :: proc() -> Timbre {
	t := default_pipe_timbre(.Flute, 0.22, 0.72, 0.48, 0.30)
	t.attack = 0.075
	t.release = 0.16
	t.vibrato_rate = 5.4
	t.vibrato_depth = 0.14
	t.reverb = 0.40
	return t
}

@(private)
preset_pipe_clarinet :: proc() -> Timbre {
	t := default_pipe_timbre(.Clarinet, 0.10, 0.78, 0.58, 0.36)
	t.attack = 0.045
	t.release = 0.12
	t.vibrato_rate = 4.8
	t.vibrato_depth = 0.08
	t.reverb = 0.32
	return t
}

@(private)
preset_pipe_sax :: proc() -> Timbre {
	t := default_pipe_timbre(.Sax, 0.14, 0.84, 0.42, 0.24)
	t.attack = 0.040
	t.release = 0.14
	t.vibrato_rate = 5.6
	t.vibrato_depth = 0.18
	t.drive = 0.10
	t.reverb = 0.34
	return t
}

@(private)
preset_pipe_brass :: proc() -> Timbre {
	t := default_pipe_timbre(.Brass, 0.08, 0.85, 0.55, 0.22)
	t.attack = 0.055
	t.decay = 0.15
	t.sustain = 0.82
	t.release = 0.15
	t.vibrato_rate = 5.0
	t.vibrato_depth = 0.10
	t.reverb = 0.38
	return t
}

@(private)
preset_pipe_ocarina :: proc() -> Timbre {
	t := default_pipe_timbre(.Ocarina, 0.14, 0.74, 0.52, 0.46)
	t.attack = 0.055
	t.release = 0.18
	t.vibrato_rate = 5.8
	t.vibrato_depth = 0.16
	t.reverb = 0.48
	return t
}

@(private)
pipe_alloc :: proc(s: ^Synth) -> int {
	for &p, i in s.pipes {
		if !p.used {
			p = Pipe_State{used = true}
			return i
		}
	}
	append(&s.pipes, Pipe_State{used = true})
	return len(s.pipes) - 1
}

@(private)
pipe_release :: proc(s: ^Synth, slot: ^int) {
	if slot^ >= 0 && slot^ < len(s.pipes) {
		s.pipes[slot^].used = false
	}
	slot^ = -1
}

@(private)
pipe_start :: proc(s: ^Synth, v: ^Synth_Voice, reuse: bool) {
	if v.pipe_slot < 0 {
		v.pipe_slot = pipe_alloc(s)
	} else if !reuse {
		s.pipes[v.pipe_slot] = Pipe_State{used = true}
	}
	st := &s.pipes[v.pipe_slot]
	if !reuse || st.noise_reg == 0 {
		st.noise_reg = perc_seed(v, s.tick)
	}
}

@(private)
pipe_read_frac :: #force_inline proc(buf: []f32, write_idx: int, delay: f32) -> f32 {
	mask := len(buf) - 1
	d_int := int(math.floor(delay))
	frac := delay - f32(d_int)
	i0 := (write_idx - d_int) & mask
	i1 := (i0 - 1) & mask
	return buf[i0] * (1.0 - frac) + buf[i1] * frac
}

// Sets the filters for a pitch, and the length of the bore so that the whole
// loop, filters included, turns the fundamental by exactly one period.
@(private)
pipe_tune :: proc(st: ^Pipe_State, p: ^Pipe_Spec, freq: f32) {
	w := 2.0 * math.PI * freq / RATE
	period := f32(RATE) / freq
	z := complex(math.cos(w), -math.sin(w)) // one sample of delay
	reed := clamp(p.reed, 0, 1)

	// Both follow the pitch, so that high notes sound and low ones aren't dull
	st.lp = 1.0 - math.exp(-w * (12.0 - 9.0 * clamp(p.damping, 0, 1)))
	st.hp = 1.0 - math.exp(-w * 0.12)
	st.soft = 1.0 - math.exp(-w * 1.5)
	loop := complex(st.lp, 0) / (1 - complex(1.0 - st.lp, 0) * z)
	loop *= 1 - complex(st.hp, 0) / (1 - complex(1.0 - st.hp, 0) * z)

	turn := period
	#partial switch p.kind {
	case .Clarinet:
		turn = period * 0.5
	case .Flute, .Ocarina:
		jet := period * (0.5 + 0.08 * (reed - 0.5))
		st.jet_d = clamp(jet + 1.0, 1.0, f32(PIPE_JET_MAX - 4))
		loop *= complex(0.78, 0) - complex(0.40 * math.cos(w * jet), -0.40 * math.sin(w * jet))
	case .Brass:
		lip_w := w * (1.01 + 0.14 * reed)
		r := math.exp(-0.125 * w)
		st.lip_in = (1.0 - r) * 2.0 * math.sin(lip_w)
		st.lip_a1 = -2.0 * r * math.cos(lip_w)
		st.lip_a2 = r * r
		lip := complex(st.lip_in, 0) / (1 + complex(st.lip_a1, 0) * z + complex(st.lip_a2, 0) * z * z)
		// as at a middling breath; the lips are open half of the time
		loop *= complex(1.12, 0) + complex(0.30 * 0.5 * 0.45, 0) * lip
	}
	late := -math.atan2(imag(loop), real(loop)) / w
	st.bore_to = clamp(turn - late, 2.0, f32(PIPE_MAX_DELAY - 4))
	if st.bore_d == 0 { // a new note
		st.bore_d = st.bore_to
	}
}

// Overtones for the sound that leaves the pipe: odd ones from the gain, and
// even ones from the bias, as a wave that is flatter on one side has.
@(private)
pipe_shape :: #force_inline proc(x, gain, bias: f32) -> f32 {
	off := math.tanh(bias)
	return (math.tanh(x * gain + bias) - off) / math.tanh(gain + bias)
}

@(private)
pipe_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, pitch: f32) -> (sample: f32, alive: bool) {
	if v.pipe_slot < 0 || v.pipe_slot >= len(s.pipes) do return 0, false
	st := &s.pipes[v.pipe_slot]
	t := &v.timbre
	p := &t.pipe

	// Amp ADSR drives breath pressure smoothly
	step_adsr(&v.stage, &v.level, v.release_step, t.attack, t.decay, t.sustain, t.exponential)
	if v.stage == .Off {
		pipe_release(s, &v.pipe_slot)
		return 0, false
	}

	freq := clamp(440.0 * math.pow(2.0, (pitch - 69.0) / 12.0), 30.0, RATE * 0.2)
	noise := xorshift_f32(&st.noise_reg)
	breath_env := v.level * (0.45 + 0.55 * v.velocity) * clamp(p.pressure, 0.1, 1.0)
	breath_sig := breath_env * (1.0 + noise * clamp(p.breath, 0, 1) * 0.45)

	if st.wait <= 0 {
		st.wait = PIPE_CONTROL
		pipe_tune(st, p, freq)
	}
	st.wait -= 1
	st.bore_d += (st.bore_to - st.bore_d) * (1.0 / PIPE_CONTROL)

	// Once round the bore: damped above, and without the DC that the uneven
	// reeds make, or the loop would settle there instead of swinging.
	st.refl_lp += st.lp * (pipe_read_frac(st.bore[:], st.bore_w, st.bore_d) - st.refl_lp)
	st.refl_dc += st.hp * (st.refl_lp - st.refl_dc)
	back := st.refl_lp - st.refl_dc
	bore_in, raw_out: f32

	// Any breath makes the loop swing, just: with a gain far above 1 the bore
	// saturates into a square wave, which sounds distorted. More breath gives
	// more overtones at the way out instead.
	blow := min(breath_env * 6.0, 1.0)
	reed := clamp(p.reed, 0, 1)
	hiss := noise * breath_env * clamp(p.breath, 0, 1)

	switch p.kind {
	case .Flute, .Ocarina:
		// The jet takes half a period to cross the mouth, and comes in the other
		// way round: that helps the fundamental and works against the octave.
		refl := back * 0.94
		st.jet[st.jet_w] = refl * 1.05 + hiss * 0.05
		st.jet_w = (st.jet_w + 1) & (PIPE_JET_MAX - 1)
		xj := clamp(-pipe_read_frac(st.jet[:], st.jet_w, st.jet_d), -1.2, 1.2)
		jet_nl := xj * (1.35 - 0.55 * xj * xj)
		bore_in = math.tanh((0.35 * jet_nl + 0.78 * refl) * (0.62 + 0.36 * blow + 0.06 * breath_env))
		// The mouth hole lets out little of what is high: close to a sine
		st.soft1 += st.soft * (back * 1.45 - st.soft1)
		st.soft2 += st.soft * (st.soft1 - st.soft2)
		if p.kind == .Flute {
			raw_out = pipe_shape(st.soft2, 0.9, 0.35 + 0.35 * breath_env) + hiss * 0.10
		} else {
			raw_out = st.soft2 + hiss * 0.08
		}

	case .Clarinet:
		// Closed at one end: half a period, inverting, so only odd harmonics.
		// Without breath the gain is below 1, and the note ends.
		bore_in = math.tanh(-0.95 * back * (1.0 + (0.16 + 0.08 * reed) * blow + 0.06 * breath_env))
		raw_out = pipe_shape(back, 1.6 + 1.2 * breath_env, 0.04) + hiss * 0.05

	case .Sax:
		// A cone: a whole period, and a reed that shuts on one side
		bore_in = math.tanh(0.94 * back * (1.0 + (0.17 + 0.08 * reed) * blow + 0.06 * breath_env))
		raw_out = pipe_shape(back, 1.8 + 2.0 * breath_env, 0.45) + hiss * 0.08

	case .Brass:
		// The lips swing a little above the note and let air in on one side only
		refl := back * 0.92
		lip := st.lip_in * (breath_sig * 0.55 + refl * 0.85) - st.lip_a1 * st.lip_y1 - st.lip_a2 * st.lip_y2
		st.lip_y2 = st.lip_y1
		st.lip_y1 = lip
		bore_in = math.tanh(refl * (0.85 + 0.25 * blow + 0.06 * breath_env) + max(lip, 0.0) * breath_env * 0.30)
		raw_out = pipe_shape(back, 1.4 + 4.0 * breath_env * breath_env, 0.65) + hiss * 0.04
	}
	// A trace of the note itself, or the noise would pick any harmonic to start on
	st.phase += freq / RATE
	st.phase -= math.floor(st.phase)
	bore_in += 0.04 * breath_env * math.sin(2.0 * math.PI * st.phase)
	st.bore[st.bore_w] = bore_in
	st.bore_w = (st.bore_w + 1) & (PIPE_MAX_DELAY - 1)

	@(static, rodata) LOUD := [Pipe_Kind]f32{.Flute = 1.6, .Clarinet = 0.95, .Sax = 0.85, .Brass = 1.05, .Ocarina = 1.35}
	// DC blocker keeps waveguide output centered at 0
	dc := raw_out - st.dc_x + 0.996 * st.dc_y
	st.dc_x = raw_out
	st.dc_y = dc
	return dc * LOUD[p.kind] * v.level * v.velocity, true
}

// --- 2. 2D Morphing Wavetable + Stereo Unison -------------------------------

WT_FRAMES     :: 16
WT_SIZE       :: 256
WT_MAX_UNISON :: 7

Wavetable_Bank :: enum i32 {
	Analog   = 0,
	Glass    = 1,
	Acid     = 2,
	Vocal    = 3,
	Metallic = 4,
	Organ    = 5,
	Custom   = 6,
}

Wavetable_Spec :: struct {
	bank:         Wavetable_Bank,
	pos:          f32, // 0..1 base table frame position
	env_depth:    f32, // -1..+1 amp-envelope morph sweep
	lfo_rate:     f32, // Hz frame morph LFO
	lfo_depth:    f32, // 0..1 frame morph LFO depth
	unison:       int, // 1..7 detuned stereo unison voices
	detune:       f32, // 0..60 cents spread across unison voices
	spread:       f32, // 0..1 stereo width of unison voices
	custom_count: int, // number of custom 256-sample frames (0 if built-in)
	custom_id:    int, // index in Synth.wt_custom (0 = none)
}

@(private)
WT_Bank_Data :: [WT_FRAMES][WT_SIZE]f32

@(private)
WT_Custom_Bank :: struct {
	used:   bool,
	frames: int,
	data:   []f32, // frames * WT_SIZE
}

@(private)
wt_normalize_frame :: proc(frame: []f32) {
	// Around 0: a constant part can't be heard, but takes up room and thumps
	mean: f32
	for x in frame do mean += x / f32(len(frame))
	for &x in frame do x -= mean
	peak: f32 = 1e-6
	for x in frame do if abs(x) > peak do peak = abs(x)
	inv := 0.95 / peak
	for &x in frame do x *= inv
}

// Generates all 6 built-in 16-frame procedural wavetable banks once on engine init.
@(private)
wt_init_builtin_banks :: proc(banks: ^[6]WT_Bank_Data) {
	TWO_PI :: f32(2.0 * math.PI)
	for f in 0 ..< WT_FRAMES {
		t := f32(f) / f32(WT_FRAMES - 1)
		for i in 0 ..< WT_SIZE {
			ph := f32(i) / f32(WT_SIZE)
			ang := ph * TWO_PI

			// Bank 0: Analog (Sine -> Triangle -> Pulse -> Saw -> Rich Harmonic)
			{
				s := math.sin(ang)
				tri := 1.0 - 4.0 * abs(ph - 0.5)
				pw := 0.5 - 0.35 * t
				sq: f32 = 1.0 if ph < pw else -1.0
				saw := 2.0 * ph - 1.0
				val: f32
				if t < 0.333 {
					u := t * 3.0
					val = s * (1 - u) + tri * u
				} else if t < 0.666 {
					u := (t - 0.333) * 3.0
					val = tri * (1 - u) + saw * u
				} else {
					u := (t - 0.666) * 3.0
					val = saw * (1 - u) + (saw * 0.6 + sq * 0.4) * u
				}
				banks[0][f][i] = val
			}

			// Bank 1: Glass (PPG-style crystal harmonics)
			{
				acc: f32 = math.sin(ang) * (1.0 - 0.4 * t)
				acc += math.sin(ang * 2.0) * (0.45 * (1.0 - t) + 0.2)
				acc += math.sin(ang * 3.0 + t * 1.5) * (0.35 + 0.35 * t)
				acc += math.sin(ang * 5.0) * (0.15 + 0.45 * t)
				acc += math.sin(ang * 7.0) * (0.40 * t)
				acc += math.sin(ang * 11.0) * (0.32 * t * t)
				banks[1][f][i] = acc
			}

			// Bank 2: Acid (resonant harmonic peak sweeping upward across frames)
			{
				peak_h := 1.5 + t * 14.0
				acc: f32 = 0
				for h in 1 ..= 18 {
					hf := f32(h)
					dist := hf - peak_h
					res := math.exp(-dist * dist * 0.22) * 1.8
					acc += (1.0 / hf + res * 0.45) * math.sin(ang * hf)
				}
				banks[2][f][i] = acc
			}

			// Bank 3: Vocal (spectral formant sweep Oo -> Oh -> Ah -> Eh -> Ee)
			{
				f1 := 2.0 + t * 4.5
				f2 := 4.0 + t * 11.0
				acc: f32 = 0
				for h in 1 ..= 20 {
					hf := f32(h)
					w1 := math.exp(-(hf - f1) * (hf - f1) * 0.35)
					w2 := math.exp(-(hf - f2) * (hf - f2) * 0.18) * 0.75
					acc += (0.12 / hf + w1 + w2) * math.sin(ang * hf)
				}
				banks[3][f][i] = acc
			}

			// Bank 4: Metallic (phase-distorted clangorous waves)
			{
				idx := 0.4 + t * 5.2
				acc := math.sin(ang + math.sin(ang * 3.0) * idx * 0.45)
				acc += 0.45 * math.sin(ang * 2.0 + math.sin(ang * 5.0) * idx * 0.35)
				banks[4][f][i] = acc
			}

			// Bank 5: Organ (Hammond drawbar registrations building up)
			{
				d1 := f32(1.0)
				d2 := clamp(t * 2.5, 0, 1) * 0.75
				d3 := clamp((t - 0.15) * 2.5, 0, 1) * 0.60
				d4 := clamp((t - 0.35) * 2.5, 0, 1) * 0.50
				d6 := clamp((t - 0.55) * 2.5, 0, 1) * 0.42
				d8 := clamp((t - 0.70) * 3.0, 0, 1) * 0.35
				acc := d1 * math.sin(ang) + d2 * math.sin(ang * 2) + d3 * math.sin(ang * 3) +
					   d4 * math.sin(ang * 4) + d6 * math.sin(ang * 6) + d8 * math.sin(ang * 8)
				banks[5][f][i] = acc
			}
		}
		for b in 0 ..< 6 {
			wt_normalize_frame(banks[b][f][:])
		}
	}
}

@(private)
default_wt_spec :: proc(bank: Wavetable_Bank = .Analog, pos: f32 = 0.35, unison: int = 1, detune: f32 = 12.0, spread: f32 = 0.7) -> Wavetable_Spec {
	return Wavetable_Spec{
		bank      = bank,
		pos       = clamp(pos, 0, 1),
		env_depth = 0.35,
		lfo_rate  = 0.35,
		lfo_depth = 0.18,
		unison    = clamp(unison, 1, WT_MAX_UNISON),
		detune    = clamp(detune, 0, 60),
		spread    = clamp(spread, 0, 1),
	}
}

@(private)
default_wt_timbre :: proc(bank: Wavetable_Bank = .Analog, pos: f32 = 0.35, unison: int = 1, detune: f32 = 12.0, spread: f32 = 0.7) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Wavetable
	t.wt = default_wt_spec(bank, pos, unison, detune, spread)
	t.attack = 0.012
	t.decay = 0.30
	t.sustain = 0.70
	t.release = 0.35
	t.cutoff = 0
	t.reverb = 0.28
	t.volume = 0.80
	return t
}

@(private)
preset_wt_supersaw :: proc() -> Timbre {
	t := default_wt_timbre(.Analog, 0.78, 7, 22.0, 0.92)
	t.wt.env_depth = 0.18
	t.wt.lfo_rate = 0.25
	t.wt.lfo_depth = 0.08
	t.attack = 0.015
	t.decay = 0.35
	t.sustain = 0.75
	t.release = 0.45
	t.cutoff = 3800
	t.resonance = 0.25
	t.filter_env = 4200
	t.reverb = 0.36
	t.volume = 0.76
	return t
}

@(private)
preset_wt_pad :: proc() -> Timbre {
	t := default_wt_timbre(.Glass, 0.25, 5, 16.0, 0.95)
	t.wt.env_depth = 0.45
	t.wt.lfo_rate = 0.22
	t.wt.lfo_depth = 0.32
	t.attack = 0.45
	t.decay = 0.80
	t.sustain = 0.75
	t.release = 1.10
	t.cutoff = 2200
	t.resonance = 0.25
	t.filter_env = 2800
	t.reverb = 0.55
	t.volume = 0.74
	return t
}

@(private)
preset_wt_bass :: proc() -> Timbre {
	t := default_wt_timbre(.Acid, 0.15, 3, 10.0, 0.35)
	t.wt.env_depth = 0.75
	t.wt.lfo_rate = 0.6
	t.wt.lfo_depth = 0.12
	t.attack = 0.004
	t.decay = 0.24
	t.sustain = 0.40
	t.release = 0.12
	t.mono = true
	t.drive = 0.24
	t.reverb = 0.08
	t.volume = 0.86
	return t
}

@(private)
preset_wt_glass :: proc() -> Timbre {
	t := default_wt_timbre(.Metallic, 0.65, 3, 8.0, 0.75)
	t.wt.env_depth = -0.50
	t.wt.lfo_rate = 0.45
	t.wt.lfo_depth = 0.18
	t.attack = 0.004
	t.decay = 0.90
	t.sustain = 0.22
	t.release = 0.75
	t.reverb = 0.48
	t.volume = 0.78
	return t
}

@(private)
preset_wt_organ :: proc() -> Timbre {
	t := default_wt_timbre(.Organ, 0.60, 2, 5.0, 0.50)
	t.wt.env_depth = 0.15
	t.wt.lfo_rate = 0.0
	t.wt.lfo_depth = 0.0
	t.attack = 0.006
	t.decay = 0.08
	t.sustain = 0.92
	t.release = 0.08
	t.drive = 0.12
	t.reverb = 0.28
	t.volume = 0.82
	return t
}

@(private)
wt_start :: proc(v: ^Synth_Voice, reuse: bool) {
	if !reuse {
		// Scattered starting phases prevent loud unison startup click
		for k in 0 ..< WT_MAX_UNISON {
			v.wt_phase[k] = f32(k) * 0.1428571
		}
		v.wt_lfo_phase = 0
	}
}

@(private)
wt_sample_bank :: #force_inline proc(s: ^Synth, wt: ^Wavetable_Spec, frame_pos, phase: f32) -> f32 {
	p := phase * f32(WT_SIZE)
	i0 := int(p) & (WT_SIZE - 1)
	i1 := (i0 + 1) & (WT_SIZE - 1)
	pf := p - f32(int(p))

	if wt.bank == .Custom && wt.custom_id > 0 && wt.custom_id < len(s.wt_custom) {
		cb := &s.wt_custom[wt.custom_id]
		if cb.used && cb.frames > 0 {
			fp := clamp(frame_pos, 0, 1) * f32(max(cb.frames - 1, 0))
			f0 := int(fp)
			f1 := min(f0 + 1, cb.frames - 1)
			ff := fp - f32(f0)
			o0 := f0 * WT_SIZE
			o1 := f1 * WT_SIZE
			s0 := cb.data[o0 + i0] * (1 - pf) + cb.data[o0 + i1] * pf
			s1 := cb.data[o1 + i0] * (1 - pf) + cb.data[o1 + i1] * pf
			return s0 * (1 - ff) + s1 * ff
		}
	}
	bidx := clamp(int(wt.bank), 0, 5)
	fp := clamp(frame_pos, 0, 1) * f32(WT_FRAMES - 1)
	f0 := int(fp)
	f1 := min(f0 + 1, WT_FRAMES - 1)
	ff := fp - f32(f0)
	s0 := s.wt_banks[bidx][f0][i0] * (1 - pf) + s.wt_banks[bidx][f0][i1] * pf
	s1 := s.wt_banks[bidx][f1][i0] * (1 - pf) + s.wt_banks[bidx][f1][i1] * pf
	return s0 * (1 - ff) + s1 * ff
}

// Renders true stereo (l, r) for Wavetable + Unison voices!
@(private)
wt_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, pitch: f32) -> (out_l, out_r: f32, alive: bool) {
	t := &v.timbre
	wt := &t.wt
	step_adsr(&v.stage, &v.level, v.release_step, t.attack, t.decay, t.sustain, t.exponential)
	if v.stage == .Off do return 0, 0, false

	// Morph frame position via base pos + envelope + LFO
	fpos := wt.pos + wt.env_depth * v.level
	if wt.lfo_rate > 0 && wt.lfo_depth != 0 {
		v.wt_lfo_phase += clamp(wt.lfo_rate, 0, 20.0) / RATE
		if v.wt_lfo_phase >= 1.0 do v.wt_lfo_phase -= 1.0
		fpos += math.sin(v.wt_lfo_phase * 2.0 * math.PI) * wt.lfo_depth
	}
	fpos = clamp(fpos, 0.0, 1.0)

	n_uni := clamp(wt.unison, 1, WT_MAX_UNISON)
	det := clamp(wt.detune, 0, 60)
	spr := clamp(wt.spread, 0, 1)
	norm := 1.0 / math.sqrt(f32(n_uni))

	acc_l, acc_r: f32
	for k in 0 ..< n_uni {
		// Symmetric offset in [-1, +1]
		u: f32 = 0
		if n_uni > 1 {
			u = (f32(k) / f32(n_uni - 1)) * 2.0 - 1.0
		}
		p_k := pitch + u * det * 0.01
		freq := 440.0 * math.pow(2.0, (p_k - 69.0) / 12.0)
		dt := clamp(freq / RATE, 0.0, 0.48)

		ph := v.wt_phase[k]
		val := wt_sample_bank(s, wt, fpos, ph)
		ph += dt
		if ph >= 1.0 do ph -= 1.0
		v.wt_phase[k] = ph

		pan := u * spr
		ang := (pan + 1.0) * (math.PI * 0.25)
		acc_l += val * math.cos(ang)
		acc_r += val * math.sin(ang)
	}
	gain := norm * v.level * v.velocity * 1.15
	return acc_l * gain, acc_r * gain, true
}

// --- 3. Granular Sample Cloud Synth -----------------------------------------

GRAN_MAX_GRAINS :: 16

Granular_Spec :: struct {
	sample_id:    int, // handle ID of loaded audio.Sample
	pos:          f32, // 0..1 starting position in sample
	speed:        f32, // -2..+2 playhead scan rate (0 = frozen drone)
	grain_size:   f32, // 0.01..0.50 seconds per grain
	density:      f32, // 2..60 grains per second
	spray:        f32, // 0..1 random position jitter around playhead
	pitch_jitter: f32, // 0..1 random semitone detune per grain
	spread:       f32, // 0..1 random stereo pan spread per grain
}

@(private)
Gran_Grain :: struct {
	active: bool,
	pos:    f64, // current frame position inside sample
	step:   f64, // frame increment per output sample
	age:    f32, // 0..1 Hann window phase
	inc:    f32, // 1 / grain_frames
	gain_l: f32,
	gain_r: f32,
}

@(private)
Granular_State :: struct {
	used:        bool,
	scan_pos:    f64, // normalized 0..1 playhead
	spawn_timer: f32, // samples until next grain trigger
	noise_reg:   u32,
	grains:      [GRAN_MAX_GRAINS]Gran_Grain,
}

@(private)
default_granular_spec :: proc(sample_id: int, pos: f32 = 0.2, speed: f32 = 0.25, grain_size: f32 = 0.09, density: f32 = 18.0) -> Granular_Spec {
	return Granular_Spec{
		sample_id    = sample_id,
		pos          = clamp(pos, 0, 1),
		speed        = clamp(speed, -2, 2),
		grain_size   = clamp(grain_size, 0.01, 0.5),
		density      = clamp(density, 2, 60),
		spray        = 0.08,
		pitch_jitter = 0.10,
		spread       = 0.75,
	}
}

@(private)
default_granular_timbre :: proc(sample_id: int, pos: f32 = 0.2, speed: f32 = 0.25, grain_size: f32 = 0.09, density: f32 = 18.0) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = .Granular
	t.gran = default_granular_spec(sample_id, pos, speed, grain_size, density)
	t.attack = 0.15
	t.decay = 0.20
	t.sustain = 0.85
	t.release = 0.55
	t.cutoff = 0
	t.reverb = 0.42
	t.volume = 0.88
	return t
}

@(private)
preset_gran_cloud :: proc(sample_id: int) -> Timbre {
	t := default_granular_timbre(sample_id, 0.15, 0.35, 0.12, 22.0)
	t.gran.spray = 0.14
	t.gran.pitch_jitter = 0.18
	t.gran.spread = 0.90
	t.attack = 0.25
	t.release = 0.85
	t.reverb = 0.52
	return t
}

@(private)
preset_gran_freeze :: proc(sample_id: int) -> Timbre {
	t := default_granular_timbre(sample_id, 0.35, 0.0, 0.14, 24.0)
	t.gran.spray = 0.05
	t.gran.pitch_jitter = 0.08
	t.gran.spread = 0.85
	t.attack = 0.30
	t.release = 0.90
	t.reverb = 0.55
	return t
}

@(private)
gran_alloc :: proc(s: ^Synth) -> int {
	for &g, i in s.grains {
		if !g.used {
			g = Granular_State{used = true}
			return i
		}
	}
	append(&s.grains, Granular_State{used = true})
	return len(s.grains) - 1
}

@(private)
gran_release :: proc(s: ^Synth, slot: ^int) {
	if slot^ >= 0 && slot^ < len(s.grains) {
		s.grains[slot^].used = false
	}
	slot^ = -1
}

@(private)
gran_start :: proc(s: ^Synth, v: ^Synth_Voice, reuse: bool) {
	if v.gran_slot < 0 {
		v.gran_slot = gran_alloc(s)
	} else if !reuse {
		s.grains[v.gran_slot] = Granular_State{used = true}
	}
	st := &s.grains[v.gran_slot]
	if !reuse {
		st.scan_pos = f64(clamp(v.timbre.gran.pos, 0, 1))
		st.spawn_timer = 0 // spawn first grain immediately!
		st.noise_reg = perc_seed(v, s.tick)
	}
}

@(private)
gran_spawn_grain :: proc(st: ^Granular_State, g: ^Granular_Spec, sd: ^Sample_Data, pitch: f32) {
	// Find an inactive grain slot (or overwrite the oldest grain)
	slot := -1
	oldest_age: f32 = -1
	for k in 0 ..< GRAN_MAX_GRAINS {
		if !st.grains[k].active {
			slot = k
			break
		}
		if st.grains[k].age > oldest_age {
			oldest_age = st.grains[k].age
			slot = k
		}
	}
	if slot < 0 do return

	r1 := xorshift_f32(&st.noise_reg)
	r2 := xorshift_f32(&st.noise_reg)
	r3 := xorshift_f32(&st.noise_reg)

	// Starting frame around scan_pos + random spray
	norm_p := st.scan_pos + f64(r1 * clamp(g.spray, 0, 1) * 0.5)
	norm_p = norm_p - math.floor(norm_p)
	start_frame := norm_p * f64(max(sd.frames - 2, 1))

	// Pitch tracked around C4 (MIDI 60) + optional per-grain jitter
	semi := (pitch - 60.0) + r2 * clamp(g.pitch_jitter, 0, 1) * 0.5
	rate := math.pow(2.0, f64(semi) / 12.0)

	g_frames := max(clamp(g.grain_size, 0.01, 0.5) * RATE, 64.0)
	pan := r3 * clamp(g.spread, 0, 1)
	ang := (pan + 1.0) * (math.PI * 0.25)

	st.grains[slot] = Gran_Grain{
		active = true,
		pos    = start_frame,
		step   = rate,
		age    = 0.0,
		inc    = 1.0 / g_frames,
		gain_l = math.cos(ang),
		gain_r = math.sin(ang),
	}
}

@(private)
gran_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, pitch: f32) -> (out_l, out_r: f32, alive: bool) {
	if v.gran_slot < 0 || v.gran_slot >= len(s.grains) do return 0, 0, false
	st := &s.grains[v.gran_slot]
	t := &v.timbre
	g := &t.gran

	step_adsr(&v.stage, &v.level, v.release_step, t.attack, t.decay, t.sustain, t.exponential)
	if v.stage == .Off {
		gran_release(s, &v.gran_slot)
		return 0, 0, false
	}

	if g.sample_id < 1 || g.sample_id > len(s.samples) do return 0, 0, true
	sd := &s.samples[g.sample_id - 1]
	if !sd.used || sd.frames < 2 do return 0, 0, true

	// Advance playhead scan position (wraps seamlessly around sample)
	if abs(g.speed) > 1e-5 {
		st.scan_pos += f64(g.speed) / f64(sd.frames)
		st.scan_pos -= math.floor(st.scan_pos)
	}

	// Spawn new grains at density rate
	st.spawn_timer -= 1.0
	if st.spawn_timer <= 0 {
		gran_spawn_grain(st, g, sd, pitch)
		period := f32(RATE) / clamp(g.density, 2.0, 60.0)
		jitter := 1.0 + xorshift_f32(&st.noise_reg) * 0.25
		st.spawn_timer = max(period * jitter, 8.0)
	}

	// Sum active overlapping Hann-windowed stereo grains
	acc_l, acc_r: f32
	active_count: f32 = 0
	n_frames := sd.frames
	for &gr in st.grains {
		if !gr.active do continue
		// Smooth Hann window: 0.5 * (1 - cos(2*pi*age))
		win := 0.5 * (1.0 - math.cos(gr.age * 2.0 * math.PI))

		// Wrap frame index cleanly inside sample
		fp := gr.pos
		for fp < 0 do fp += f64(n_frames)
		for fp >= f64(n_frames) do fp -= f64(n_frames)
		i0 := int(fp)
		i1 := (i0 + 1) % n_frames
		fr := f32(fp - f64(i0))

		sl := sd.data[i0 * 2]     * (1 - fr) + sd.data[i1 * 2]     * fr
		sr := sd.data[i0 * 2 + 1] * (1 - fr) + sd.data[i1 * 2 + 1] * fr
		mono := (sl + sr) * 0.5
		acc_l += mono * win * gr.gain_l
		acc_r += mono * win * gr.gain_r
		active_count += 1.0

		gr.pos += gr.step
		gr.age += gr.inc
		if gr.age >= 1.0 do gr.active = false
	}

	norm := 1.0 / math.sqrt(max(active_count, 1.0))
	env := v.level * v.velocity * norm * 1.25
	return acc_l * env, acc_r * env, true
}
