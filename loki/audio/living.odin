// loki/audio/living.odin: sounds that go on for as long as something runs, blows or sings.
//
// 1. Motor: combustion engines (each cylinder's pulse, through an exhaust pipe), electric
//    motors, turbines, and rotors or propellers.
// 2. Air: wind, rain, fire, running water, steam and surf, from filtered noise and grains.
// 3. Voice: a glottal pulse and breath through the five formants of a vowel.
//
// They follow their track while they sound: `throttle` sets speed and load for Motor and
// Air, `vowel` moves the mouth of a Voice. The amp ADSR fades them in and out.
// What a voice of these needs to remember is pooled in Synth.flows[flow_slot].
package loki_audio

import "core:math"

Motor_Kind :: enum i32 { Combustion, Electric, Turbine, Rotor }
Air_Kind   :: enum i32 { Wind, Rain, Fire, Stream, Steam, Surf }
Vowel      :: enum i32 { Ah, Eh, Ee, Oh, Oo, Mm }

MOTOR_CYLINDERS :: 16
PIPE_SAMPLES    :: 1024
FLOW_GRAINS     :: 24
FORMANTS        :: 5
SINGERS         :: 4
CONTROL         :: 16 // samples between updates of filters and speeds

Motor_Spec :: struct {
	kind:      Motor_Kind,
	cylinders: int, // or blades, or poles
	idle:      f32, // revs per minute at throttle 0
	redline:   f32, // and at 1
	rough:     f32, // 0..1: uneven firing
	exhaust:   f32, // 0..1: muffled .. open pipe; how bright the others are
}

Air_Spec :: struct {
	kind:    Air_Kind,
	density: f32, // 0..1: drops, crackles, bubbles
	tone:    f32, // 0..1: dull .. bright
	gust:    f32, // 0..1: how much it comes and goes
}

Voice_Spec :: struct {
	vowel:  Vowel,
	size:   f32, // 0.4 (a child, or smaller) .. 2.5 (a giant); 1: a man
	breath: f32, // 0..1
	growl:  f32, // 0..1
	choir:  f32, // 0..1: more singers, further apart
	drift:  f32, // 0..1: how much the pitch wanders. 0: a robot
}

@(private)
Band :: struct { g, k, s1, s2: f32 } // a band-pass with a peak of 1

@(private)
Grain :: struct { phase, step, bend, amp, decay: f32 }

@(private)
Flow :: struct {
	used:       bool,
	rng:        u32,
	count:      int,
	// slow random walks, -1..1
	walk:       [2]f32,
	walk_to:    [2]f32,
	walk_left:  [2]int,
	// motor
	turn:       f32, // of the shaft, 0..1
	turn_step:  f32,
	fire:       f32,
	fire_step:  f32,
	cylinder:   int,
	gaps:       [MOTOR_CYLINDERS]f32,
	pulse:      [2]f32,
	pulse_keep: [2]f32,
	hiss:       f32,
	thump:      f32,
	pipe:       [PIPE_SAMPLES]f32,
	pipe_at:    int,
	pipe_len:   int,
	pipe_low:   f32,
	low:        [2]f32,
	low_a:      f32,
	dc_x, dc_y: f32,
	// air
	bands:      [FORMANTS]Band,
	grains:     [FLOW_GRAINS]Grain,
	swell:      f32,
	swell_step: f32,
	// voice
	singer:     [SINGERS]struct { phase, last, drift, drift_to: f32, odd: bool },
	mouth:      [FORMANTS][2]f32, // the formants as they are now: frequency, loudness
}

// --- Specs and presets ------------------------------------------------------

@(private)
living_timbre :: proc(mode: Synth_Mode, attack, release, volume, reverb: f32) -> Timbre {
	t := default_timbre(.Sine)
	t.mode = mode
	t.attack, t.decay, t.sustain, t.release = attack, 0.1, 1, release
	t.cutoff = 0
	t.volume = volume
	t.reverb = reverb
	return t
}

@(private)
motor_spec :: proc(kind: Motor_Kind, cylinders: int, idle, redline, rough, exhaust: f32) -> Motor_Spec {
	return Motor_Spec{
		kind      = kind,
		cylinders = clamp(cylinders, 1, MOTOR_CYLINDERS),
		idle      = clamp(idle, 10, 60000),
		redline   = clamp(redline, 10, 60000),
		rough     = clamp(rough, 0, 1),
		exhaust   = clamp(exhaust, 0, 1),
	}
}

@(private)
motor_timbre :: proc(kind: Motor_Kind, cylinders: int, idle, redline, rough, exhaust: f32, volume: f32 = 0.9) -> Timbre {
	t := living_timbre(.Motor, 0.15, 0.4, volume, 0.1)
	t.motor = motor_spec(kind, cylinders, idle, redline, rough, exhaust)
	t.mono = true // one engine a track
	return t
}

@(private)
air_timbre :: proc(kind: Air_Kind, density, tone, gust: f32, volume: f32 = 0.9) -> Timbre {
	t := living_timbre(.Air, 0.4, 0.8, volume, 0.15)
	t.air = Air_Spec{kind, clamp(density, 0, 1), clamp(tone, 0, 1), clamp(gust, 0, 1)}
	t.mono = true
	return t
}

@(private)
voice_timbre :: proc(vowel: Vowel, size, breath, growl, choir, drift: f32, volume: f32 = 0.9) -> Timbre {
	t := living_timbre(.Voice, 0.08, 0.25, volume, 0.35)
	t.voice = Voice_Spec{vowel, clamp(size, 0.4, 2.5), clamp(breath, 0, 1), clamp(growl, 0, 1), clamp(choir, 0, 1), clamp(drift, 0, 1)}
	return t
}

@(private)
preset_voice_choir :: proc() -> Timbre {
	t := voice_timbre(.Ah, 0.95, 0.25, 0, 0.8, 0.5)
	t.attack, t.release = 0.25, 0.7
	t.vibrato_rate, t.vibrato_depth = 5.2, 0.12
	t.reverb = 0.6
	return t
}

@(private)
preset_voice_solo :: proc() -> Timbre {
	t := voice_timbre(.Ah, 0.85, 0.12, 0, 0, 0.4)
	t.vibrato_rate, t.vibrato_depth = 5.5, 0.25
	t.mono = true
	return t
}

@(private)
preset_voice_monster :: proc() -> Timbre {
	t := voice_timbre(.Oh, 1.7, 0.4, 0.9, 0.3, 1.0)
	t.drive = 0.15
	t.reverb = 0.25
	return t
}

// --- Pool -------------------------------------------------------------------

@(private)
flow_release :: proc(s: ^Synth, slot: ^int) {
	if slot^ >= 0 && slot^ < len(s.flows) do s.flows[slot^].used = false
	slot^ = -1
}

@(private)
is_living :: proc(mode: Synth_Mode) -> bool { return mode == .Motor || mode == .Air || mode == .Voice }

// `again`: the track's one voice is played anew; an engine that runs keeps running.
@(private)
flow_start :: proc(s: ^Synth, v: ^Synth_Voice, again: bool) {
	if v.flow_slot >= 0 && again {
		motor_gaps(&s.flows[v.flow_slot], &v.timbre.motor)
		return
	}
	if v.flow_slot < 0 {
		for &f, i in s.flows {
			if !f.used {
				v.flow_slot = i
				break
			}
		}
		if v.flow_slot < 0 {
			v.flow_slot = len(s.flows)
			append(&s.flows, Flow{})
		}
	}
	f := &s.flows[v.flow_slot]
	f^ = {}
	f.used = true
	f.rng = perc_seed(v, s.tick)
	f.pipe_len = 1
	for &x in f.singer {
		x.phase = 0.5 + 0.5 * xorshift_f32(&f.rng)
		x.drift = xorshift_f32(&f.rng)
	}
	f.singer[0].phase = 0
	motor_gaps(f, &v.timbre.motor)
	mouth := vowel_mouth(s.tracks[v.track].vowel if s.tracks[v.track].vowel_set else v.timbre.voice.vowel)
	f.mouth = mouth
}

// The time from one cylinder to the next, as shares of the mean: this is what makes
// a twin lope and a four hum.
@(private)
motor_gaps :: proc(f: ^Flow, m: ^Motor_Spec) {
	n := clamp(m.cylinders, 1, MOTOR_CYLINDERS)
	mean: f32
	for k in 0 ..< n {
		f.gaps[k] = math.sin(f32(k) * 2.4 + 1)
		mean += f.gaps[k] / f32(n)
	}
	for k in 0 ..< n do f.gaps[k] = 1 + (f.gaps[k] - mean) * m.rough * 0.45
}

// --- Helpers ----------------------------------------------------------------

@(private)
band_set :: #force_inline proc(b: ^Band, freq, width: f32) {
	fc := clamp(freq, 20, RATE * 0.42)
	b.g = math.tan(math.PI * fc / RATE)
	b.k = clamp(width / fc, 0.01, 4)
}

@(private)
band_step :: #force_inline proc(b: ^Band, x: f32) -> f32 {
	a1 := 1 / (1 + b.g * (b.g + b.k))
	v3 := x - b.s2
	v1 := a1 * b.s1 + b.g * a1 * v3
	v2 := b.s2 + b.g * v1
	b.s1 = 2 * v1 - b.s1
	b.s2 = 2 * v2 - b.s2
	return v1 * b.k
}

// Wanders to a new place every so often. Called once in CONTROL samples.
@(private)
walk_step :: proc(f: ^Flow, i: int, seconds: f32) -> f32 {
	f.walk_left[i] -= CONTROL
	if f.walk_left[i] <= 0 {
		f.walk_to[i] = xorshift_f32(&f.rng)
		f.walk_left[i] = int(seconds * RATE * (0.5 + abs(xorshift_f32(&f.rng))))
	}
	f.walk[i] += (f.walk_to[i] - f.walk[i]) * min(f32(CONTROL) * 4 / (max(seconds, 0.01) * RATE), 1)
	return f.walk[i]
}

// Tones above what can be heard fade out rather than fold back.
@(private)
audible_tone :: #force_inline proc(freq: f32) -> f32 { return clamp((16000 - freq) / 4000, 0, 1) }

@(private)
grain_add :: proc(f: ^Flow, freq, seconds, amp, bend: f32) {
	for &g in f.grains {
		if g.amp > 0.0005 do continue
		g = Grain{phase = 0, step = min(freq, 15000) / RATE, bend = bend, amp = amp, decay = math.exp(-1 / (max(seconds, 0.0003) * RATE))}
		return
	}
}

@(private)
grains_step :: proc(f: ^Flow) -> f32 {
	sum: f32
	for &g in f.grains {
		if g.amp <= 0.0005 do continue
		sum += math.sin(g.phase * 2 * math.PI) * g.amp
		g.phase += g.step
		if g.phase >= 1 do g.phase -= 1
		g.step *= 1 + g.bend
		g.amp *= g.decay
	}
	return sum
}

// --- 1. Motor ---------------------------------------------------------------

@(private)
motor_render :: proc(f: ^Flow, m: ^Motor_Spec, pitch, speed, load: f32) -> f32 {
	n := f32(clamp(m.cylinders, 1, MOTOR_CYLINDERS))
	if f.count % CONTROL == 0 {
		scale := math.pow(2, (pitch - 60) / 12)
		hunt := walk_step(f, 0, 0.35) * m.rough * 0.03 * (1.2 - min(speed, 1))
		rpm := max((m.idle + (m.redline - m.idle) * speed) * scale * (1 + hunt), 1)
		f.turn_step = min(rpm / 60 / RATE, 0.45)
		f.fire_step = min((rpm / 120 if m.kind == .Combustion else rpm / 60) * n / RATE, 0.45)
		period := 1 / f.fire_step
		slow := clamp(0.22 * period, 24, 1400 if m.kind == .Rotor else 260)
		f.pulse_keep = {math.exp(-1 / (slow * 0.25)), math.exp(-1 / slow)}
		open := m.exhaust * (0.5 + 0.5 * load)
		#partial switch m.kind {
		case .Combustion:
			f.low_a = 1 - math.exp(-2 * math.PI * (300 + 6500 * open * open + 500 * speed) / RATE)
			f.pipe_len = clamp(int(250 / math.sqrt(scale)), 20, PIPE_SAMPLES - 1)
		case .Turbine:
			band_set(&f.bands[0], 250 + 900 * speed, 500 + 900 * speed)
			band_set(&f.bands[1], 2200 + 5000 * speed * (0.5 + 0.5 * m.exhaust), 3500)
		case .Rotor:
			band_set(&f.bands[0], 350 + 1500 * open + 300 * speed, 900)
			f.low_a = 1 - math.exp(-2 * math.PI * (500 + 5000 * open) / RATE)
		}
	}
	f.count += 1
	f.turn = fract(f.turn + f.turn_step)
	noise := xorshift_f32(&f.rng)
	out: f32

	switch m.kind {
	case .Combustion, .Rotor:
		f.fire += f.fire_step
		if f.fire >= f.gaps[f.cylinder % int(n)] {
			f.fire -= f.gaps[f.cylinder % int(n)]
			f.cylinder = (f.cylinder + 1) % int(n)
			r := xorshift_f32(&f.rng)
			a := (0.35 + 0.65 * load) * (1 + m.rough * 0.35 * r)
			f.pulse += a
			f.hiss = min(f.hiss + a, 3)
			f.thump = 0
			// unburnt fuel goes off in the pipe when the throttle shuts at speed
			if m.kind == .Combustion && load < 0.12 && speed > 0.35 && abs(xorshift_f32(&f.rng)) < m.rough * 0.15 do f.hiss += 2.5
		}
		pulse := (f.pulse[1] - f.pulse[0]) * 2
		f.pulse *= f.pulse_keep
		f.hiss *= f.pulse_keep[1]
		if m.kind == .Rotor {
			f.thump += 65.0 / RATE
			low := math.sin(f.thump * 2 * math.PI) * f.pulse[1]
			swish := band_step(&f.bands[0], noise * f.hiss)
			slap := noise * f.pulse[0] * load * load * 0.35
			out = low * 0.9 + pulse * 0.25 + swish * 1.6
			f.low += f.low_a * ([2]f32{slap, f.low[0]} - f.low)
			out = math.tanh((out + f.low[1]) * 1.6)
		} else {
			back := f.pipe[(f.pipe_at - f.pipe_len + PIPE_SAMPLES) % PIPE_SAMPLES]
			f.pipe_low += 0.45 * (back - f.pipe_low)
			y := pulse + noise * f.hiss * (0.06 + 0.3 * load * m.exhaust) - f.pipe_low * (0.35 + 0.45 * m.exhaust)
			f.pipe[f.pipe_at] = y
			f.pipe_at = (f.pipe_at + 1) % PIPE_SAMPLES
			f.low[0] += f.low_a * (y - f.low[0])
			f.low[1] += f.low_a * (f.low[0] - f.low[1])
			out = f.low[1]
		}
		dc := 0.997 * (f.dc_y + out - f.dc_x)
		f.dc_x, f.dc_y = out, dc
		out = math.tanh(dc * 1.4) if m.kind == .Combustion else dc
	case .Electric:
		hz := f.turn_step * RATE
		p := f.turn * 2 * math.PI
		out = 0.22 * math.sin(p) + 0.12 * math.sin(2 * p)
		out += 0.40 * math.sin(n * p) * audible_tone(n * hz)
		out += 0.22 * math.sin(2 * n * p + 0.6) * audible_tone(2 * n * hz) * (0.4 + 0.6 * m.exhaust)
		out += 0.16 * math.sin((3 * n + 1) * p) * audible_tone((3 * n + 1) * hz) * m.exhaust
		f.swell = fract(f.swell + 5200.0 / RATE) // the inverter
		out += 0.10 * load * math.sin(f.swell * 2 * math.PI + 1.6 * math.sin(2 * p))
		f.low[0] += 0.12 * (noise - f.low[0])
		out += f.low[0] * (0.05 + 0.4 * m.rough) * speed
		out *= (0.35 + 0.65 * load) * (0.35 + 0.65 * math.sqrt(max(speed, 0)))
	case .Turbine:
		hz := f.turn_step * RATE
		p := f.turn * 2 * math.PI
		second := math.round(n * 1.47)
		waver := 1 + 0.3 * f.walk[0]
		whine := 0.5 * math.sin(n * p) * audible_tone(n * hz) * waver
		whine += 0.3 * math.sin(second * p) * audible_tone(second * hz) * (2 - waver)
		whine += 0.15 * math.sin(2 * n * p) * audible_tone(2 * n * hz)
		buzz := (math.sin(p) + math.sin(2 * p) * 0.7 + math.sin(3 * p) * 0.5) * load
		roar := band_step(&f.bands[0], noise) * (0.6 + 2.6 * load)
		hiss := band_step(&f.bands[1], noise) * (0.3 + 0.7 * m.exhaust)
		out = whine * (0.35 + 0.65 * m.exhaust) * 0.55 + buzz * 0.16 + roar + hiss * 0.8
		out = math.tanh(out * (0.3 + 0.7 * min(speed, 1.2)))
	}
	return out
}

// --- 2. Air -----------------------------------------------------------------

@(private)
air_render :: proc(f: ^Flow, a: ^Air_Spec, pitch, speed, load: f32) -> f32 {
	tone := clamp(a.tone + (load - 0.5) * 0.8, 0, 1)
	if f.count % CONTROL == 0 {
		scale := math.pow(2, (pitch - 60) / 12)
		gust := walk_step(f, 0, 1.1) * 0.7 + walk_step(f, 1, 0.23) * 0.3
		f.swell = max(speed * (1 + a.gust * 0.8 * gust), 0) if a.kind != .Surf else f.swell
		st := f.swell
		switch a.kind {
		case .Wind:
			band_set(&f.bands[0], (110 + 160 * st) * scale, 200)
			band_set(&f.bands[1], (260 + 900 * st * (0.4 + tone)) * scale, 350 + 500 * st)
			howl := (420 + 900 * st) * (0.7 + 0.6 * tone) * scale
			f.low_a = 1 - math.exp(-2 * math.PI * (400 + 1800 * st * (0.3 + tone)) / RATE)
			band_set(&f.bands[2], howl * (1 + 0.12 * f.walk[1]), howl * 0.05)
		case .Rain:
			band_set(&f.bands[0], (2200 + 4500 * tone) * scale, 4500)
			band_set(&f.bands[1], 500 * scale, 700)
		case .Fire:
			band_set(&f.bands[0], (90 + 130 * st) * scale, 160)
			band_set(&f.bands[1], (1500 + 3000 * tone) * scale, 3000)
		case .Stream:
			band_set(&f.bands[0], (450 + 500 * st) * scale, 700)
			band_set(&f.bands[1], (1500 + 3000 * tone) * scale, 2500)
		case .Steam:
			band_set(&f.bands[0], (3000 + 5000 * tone) * (0.8 + 0.2 * st) * scale, 4000)
			band_set(&f.bands[1], 700 * scale, 900)
		case .Surf:
			// 0..1: a wave draws near, breaks, and runs out
			if f.swell_step == 0 do f.swell_step = 0.12 * f32(CONTROL) / RATE
			f.swell += f.swell_step
			if f.swell >= 1 {
				f.swell -= 1
				f.swell_step = (0.10 + 0.06 * speed) * (1 + a.gust * 0.5 * xorshift_f32(&f.rng)) * f32(CONTROL) / RATE
			}
			wave := surf_level(f.swell)
			band_set(&f.bands[0], (140 + 260 * wave) * scale, 350)
			band_set(&f.bands[1], (600 + 3800 * wave * (0.4 + 0.6 * tone)) * scale, 2600)
		}
	}
	f.count += 1
	noise := xorshift_f32(&f.rng)
	luck := abs(xorshift_f32(&f.rng)) * RATE // grains start when it is below their number a second
	st := f.swell
	scale: f32 = 1

	#partial switch a.kind {
	case .Wind:
		s1 := band_step(&f.bands[0], noise) * 3.0
		s2 := band_step(&f.bands[1], noise) * 2.0
		s3 := band_step(&f.bands[2], noise) * 7.0 * tone * st
		f.low[0] += f.low_a * (s1 + s2 - f.low[0])
		return math.tanh((f.low[0] * 1.5 + s3) * st * (0.5 + 0.5 * min(st, 1.5)) * 1.2)
	case .Rain:
		if luck < (30 + 1300 * a.density) * st {
			r := abs(xorshift_f32(&f.rng))
			big := r * r * r
			grain_add(f, (1300 + 5200 * tone * abs(xorshift_f32(&f.rng)) + 1500 * (1 - big)) * scale, 0.0008 + 0.004 * big, 0.04 + 0.5 * big, 0)
		}
		bed := band_step(&f.bands[0], noise) * 0.55 + band_step(&f.bands[1], noise) * 0.35
		return math.tanh((bed * st * (0.3 + 0.7 * a.density) + grains_step(f) * 0.8) * 1.1)
	case .Fire:
		// crackles come in flurries
		if luck < (4 + 90 * a.density) * st * (1 + 2.5 * max(f.walk[1], 0)) {
			r := abs(xorshift_f32(&f.rng))
			hit := r * r * r * r
			grain_add(f, 500 + 4500 * (0.3 + 0.7 * tone) * abs(xorshift_f32(&f.rng)), 0.0006 + 0.005 * hit, 0.1 + 1.1 * hit, 0)
			f.hiss = min(f.hiss + 0.3 + hit, 2)
		}
		f.hiss *= 0.9992
		roar := band_step(&f.bands[0], noise) * 5.0 * (0.8 + 0.4 * f.walk[1])
		crisp := band_step(&f.bands[1], noise) * (0.12 + 0.35 * f.hiss)
		return math.tanh((roar * 0.8 + crisp) * st * 1.1 + grains_step(f) * min(st * 1.6, 1))
	case .Stream:
		if luck < (12 + 260 * a.density) * st {
			r := abs(xorshift_f32(&f.rng))
			freq := (350 + 1900 * r * r + 900 * tone * r)
			grain_add(f, freq, 0.006 + 0.03 * (1 - r), 0.05 + 0.22 * abs(xorshift_f32(&f.rng)), 0.00025 * (0.4 + r)) // a bubble rises as it closes
		}
		bed := band_step(&f.bands[0], noise) * 0.55 + band_step(&f.bands[1], noise) * 0.28 * (0.3 + tone)
		return math.tanh((bed * st + grains_step(f)) * 1.1)
	case .Steam:
		flutter := 1 + 0.35 * a.gust * f.walk[1]
		return math.tanh((band_step(&f.bands[0], noise) * 1.5 + band_step(&f.bands[1], noise) * 0.5) * st * flutter * 1.3)
	case .Surf:
		wave := surf_level(f.swell)
		low := band_step(&f.bands[0], noise) * 2.2
		foam := band_step(&f.bands[1], noise) * 1.5
		return math.tanh((low * (0.25 + 0.75 * wave) + foam * (0.10 + wave)) * (0.4 + 0.8 * speed))
	}
	return 0
}

@(private)
surf_level :: proc(at: f32) -> f32 {
	if at < 0.35 {
		x := at / 0.35
		return x * x * 0.9 + 0.1 * x
	}
	x := (1 - at) / 0.65
	return x * x
}

// --- 3. Voice ---------------------------------------------------------------

// Frequencies and loudness (dB) of the formants of a tenor
@(private)
VOWELS := [Vowel][FORMANTS][2]f32{
	.Ah = {{650, 0}, {1080, -4}, {2650, -7}, {2900, -8}, {3250, -20}},
	.Eh = {{400, 0}, {1700, -10}, {2600, -10}, {3200, -12}, {3580, -20}},
	.Ee = {{290, 0}, {1870, -12}, {2800, -14}, {3250, -16}, {3540, -26}},
	.Oh = {{400, 0}, {800, -7}, {2600, -14}, {2800, -15}, {3000, -26}},
	.Oo = {{350, 0}, {600, -14}, {2700, -22}, {2900, -22}, {3300, -30}},
	.Mm = {{230, 0}, {1000, -26}, {2200, -32}, {3000, -36}, {3400, -40}},
}

@(private)
VOWEL_WIDTHS := [FORMANTS]f32{80, 100, 130, 150, 180}

@(private)
vowel_mouth :: proc(v: Vowel) -> (m: [FORMANTS][2]f32) {
	m = VOWELS[v]
	for &x in m do x[1] = math.pow(10, x[1] / 20)
	return
}

// The flow through the vocal cords: opens slowly, shuts at once.
@(private)
glottis :: #force_inline proc(p: f32) -> f32 {
	if p < 0.40 do return 0.5 - 0.5 * math.cos(p / 0.40 * math.PI)
	if p < 0.58 do return math.cos((p - 0.40) / 0.18 * math.PI * 0.5)
	return 0
}

@(private)
voice_render :: proc(f: ^Flow, sp: ^Voice_Spec, tr: ^Track, pitch: f32) -> f32 {
	singers := 1 + int(math.round(sp.choir * (SINGERS - 1)))
	hz := 440 * math.pow(2, (pitch - 69) / 12)
	if f.count % CONTROL == 0 {
		want := vowel_mouth(tr.vowel if tr.vowel_set else sp.vowel)
		glide := 1 - math.exp(-f32(CONTROL) * 3 / (max(tr.vowel_secs if tr.vowel_set else 0.05, 0.005) * RATE))
		for k in 0 ..< FORMANTS {
			f.mouth[k] += glide * (want[k] - f.mouth[k])
			freq := f.mouth[k][0] / sp.size
			if k == 0 do freq = max(freq, hz) // high notes open the mouth, or they would lose their fundamental
			band_set(&f.bands[k], freq, VOWEL_WIDTHS[k] / math.sqrt(sp.size) + freq * 0.02)
		}
		for &x in f.singer {
			if abs(xorshift_f32(&f.rng)) < f32(CONTROL) * 6 / RATE do x.drift_to = xorshift_f32(&f.rng)
			x.drift += 0.004 * (x.drift_to - x.drift)
		}
	}
	f.count += 1

	source, open: f32
	for i in 0 ..< singers {
		x := &f.singer[i]
		apart := (f32(i) - f32(singers - 1) * 0.5) * 9 * sp.choir // cents
		cents := apart + x.drift * (6 + 14 * sp.choir + 30 * sp.growl) * sp.drift
		dt := min(hz * (1 + cents * 0.000578) / RATE, 0.3)
		x.phase += dt
		if x.phase >= 1 {
			x.phase -= 1
			x.odd = !x.odd
		}
		flow := glottis(x.phase)
		if x.odd do flow *= 1 - 0.65 * sp.growl // every other pulse is weak: an octave below, and rough
		source += (flow - x.last) / dt * 0.16
		x.last = flow
		open += flow
	}
	source /= math.sqrt(f32(singers))
	noise := xorshift_f32(&f.rng)
	source += noise * sp.breath * (0.15 + 0.85 * open / f32(singers)) * 0.9

	sum: f32
	for k in 0 ..< FORMANTS do sum += band_step(&f.bands[k], source) * f.mouth[k][1] * (1 + 0.35 * f32(k))
	return math.tanh(sum * 1.6)
}

// --- All three --------------------------------------------------------------

@(private)
living_voice_render :: proc(s: ^Synth, v: ^Synth_Voice, tr: ^Track, pitch: f32) -> (sample: f32, alive: bool) {
	if v.flow_slot < 0 || v.flow_slot >= len(s.flows) do return 0, false
	t := &v.timbre
	step_adsr(&v.stage, &v.level, v.release_step, t.attack, t.decay, t.sustain, t.exponential)
	if v.stage == .Off {
		flow_release(s, &v.flow_slot)
		return 0, false
	}
	f := &s.flows[v.flow_slot]
	#partial switch t.mode {
	case .Motor: sample = motor_render(f, &t.motor, pitch, tr.speed, tr.load)
	case .Air:   sample = air_render(f, &t.air, pitch, tr.speed, tr.load)
	case .Voice: sample = voice_render(f, &t.voice, tr, pitch)
	}
	return sample * v.level * v.velocity, true
}
