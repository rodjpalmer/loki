// loki/synth: a 4-channel, multi-timbral synthesizer for Loki scripts,
// imported as `import "loki:synth";`.
//
//     vm := loki.vm_create()
//     loki_synth.register(vm)      // before loki.vm_load
//     defer loki_synth.shutdown()
//
// The synth runs in SDL3's audio callback (SDL only provides the output),
// with its own clock: ticks are counted in samples, so every note, row and
// effect step lands exactly on time whatever the game's frame rate is. The
// script talks to it from the main thread; each call takes a lock that the
// audio thread holds only while it renders a few hundred samples.
//
// Per channel: oscillator (square with duty, saw, triangle, sine, noise or
// a wavetable), ADSR envelope, vibrato, arpeggio, portamento, a resonant
// low-pass filter, distortion and pan, with a send to a shared stereo
// reverb. On top: tick-scheduled notes and a tracker-style song player.
package loki_synth

import "base:runtime"
import "core:c"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:sync"
import loki ".."
import SDL "vendor:sdl3"

MODULE :: `
// loki:synth - a 4-channel synthesizer: chip-style oscillators, envelopes,
// filter, distortion and reverb, played live or from tracker patterns.
//
//     import "loki:synth";
//     synth.set_instrument(0, synth.instrument(synth.Wave.Square));
//     synth.note(0, synth.note_number("C4"), 1.0);     // on the next synth tick
//     synth.release(0);
//
// Notes are MIDI numbers: 60 is middle C (C4), 69 is A4 (440 Hz).
// Times are in seconds, levels 0..1, pan -1 (left) .. 1 (right).
//
// Timing: the synth has its own clock, set_tick_rate() times a second
// (default 60). note() plays on the next tick; note_at() on a tick you
// choose (now() + n), so a game can schedule a phrase ahead and it stays
// sample-exact even if a frame is late. Songs advance a row every
// set_speed() ticks.

enum Wave { Square, Saw, Triangle, Sine, Noise, Table }

struct Instrument {
    Wave wave;
    float duty;               // Square: 0.5 square .. 0.125 thin (0: 0.5)
    float attack;             // seconds to full level
    float decay;              // seconds from full to the sustain level
    float sustain;            // level held while the note is down, 0..1
    float release;            // seconds to silence after release()
    float volume;             // 0..1 (0: 1)
    float pan;                // -1 .. 1
    float vibrato_rate;       // Hz
    float vibrato_depth;      // semitones
    float cutoff;             // low-pass filter in Hz (0: no filter)
    float resonance;          // 0..1
    float drive;              // distortion 0..1
    float reverb;             // how much goes to the reverb, 0..1
    float[] table;            // Wave.Table: one cycle of the waveform, any length
}

extern Instrument instrument(Wave w);          // a playable starting point
extern void  set_instrument(int channel, Instrument i);   // what the channel sounds like
extern void  define(int id, Instrument i);     // instruments 0..31, for songs

// playing (channels 0..3)
extern void  note(int channel, int note, float velocity);
extern void  note_at(int tick, int channel, int note, float velocity);
extern void  release(int channel);
extern void  release_at(int tick, int channel);
extern void  slide(int channel, int note, float seconds);   // glide to a note (portamento)
extern void  arpeggio(int channel, int a, int b);           // +a, +b semitones in turn each tick (0, 0: off)
extern void  vibrato(int channel, float rate, float depth);  // overrides the instrument's
extern void  drive(int channel, float amount);              // distortion, overrides the instrument's
extern void  channel_volume(int channel, float volume);
extern void  channel_pan(int channel, float pan);
extern float level(int channel);                            // what it's outputting now, for meters
extern int!  note_number(string name);                      // "C4", "F#3", "Bb2", "C-4" -> MIDI

// the mix
extern void  reverb(float room, float damping, float wet);  // room and damping 0..1
extern void  master(float volume, float drive);             // and distortion on the whole mix
extern void  stop_all();                                    // release every channel, stop the song

// the clock
extern void  set_tick_rate(float hz);
extern int   now();                                         // ticks so far

// songs: up to 64 patterns of up to 128 rows. A row has a cell per channel,
// separated by |:  "C-4 1 | . | E-4 2 40 a37 | off"
//   note        C-4, C#4, Db4, C4 (or "." for nothing, "off" to release)
//   instrument  0..31 (optional: keeps the channel's)
//   volume      0..64 (optional: 64)
//   aXY         arpeggio +X +Y semitones, hex (optional)
extern void! pattern(int id, string[] rows);
extern void  play_song(int[] order, int ticks_per_row, bool loop);
extern void  stop_song();
extern void  set_speed(int ticks_per_row);
extern void  set_bpm(float bpm, int rows_per_beat);         // sets the tick rate for the speed
extern bool  song_playing();
extern int   song_position();                               // index in the order
extern int   song_row();
`

CHANNELS        :: 4
RATE            :: 48000
MAX_INSTRUMENTS :: 32
MAX_PATTERNS    :: 64
MAX_ROWS        :: 128
MAX_ORDER       :: 256
MAX_EVENTS      :: 1024
TABLE_SIZE      :: 256

// --- Odin host API ----------------------------------------------------------------------

// Adds `import "loki:synth";`. Call before loki.vm_load. The audio device
// opens the first time a script uses the synth.
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:synth", MODULE)
	bind_natives(vm)
}

// Closes the audio stream and frees the synth.
shutdown :: proc() {
	if syn == nil do return
	if syn.stream != nil do SDL.DestroyAudioStream(syn.stream)
	for &side in syn.rev.combs {
		for &cb in side do delete(cb.buf, runtime.heap_allocator())
	}
	for &side in syn.rev.alls {
		for &ap in side do delete(ap.buf, runtime.heap_allocator())
	}
	if syn.audio_init do SDL.QuitSubSystem(SDL.INIT_AUDIO)
	free(syn, runtime.heap_allocator())
	syn = nil
}

// --- state ------------------------------------------------------------------------------------

Wave :: enum i32 { Square, Saw, Triangle, Sine, Noise, Table }

Instrument :: struct {
	wave:          Wave,
	duty:          f32,
	attack:        f32,
	decay:         f32,
	sustain:       f32,
	release:       f32,
	volume:        f32,
	pan:           f32,
	vibrato_rate:  f32,
	vibrato_depth: f32,
	cutoff:        f32,
	resonance:     f32,
	drive:         f32,
	reverb:        f32,
	table:         [TABLE_SIZE]f32,
}

@(private) Stage :: enum u8 { Off, Attack, Decay, Sustain, Release }

@(private)
Voice :: struct {
	inst:          Instrument,
	stage:         Stage,
	level:         f32,     // envelope
	release_step:  f32,
	note:          f32,     // pitch now, in MIDI semitones
	target:        f32,     // portamento destination
	slide_rate:    f32,     // semitones per sample (0: none)
	velocity:      f32,
	phase:         f32,
	noise_reg:     u32,
	noise_out:     f32,
	vib_phase:     f32,
	vib_rate:      f32,     // < 0: use the instrument's
	vib_depth:     f32,
	arp:           [2]f32,
	arp_step:      int,
	drive:         f32,     // < 0: use the instrument's
	volume:        f32,     // channel volume
	pan:           f32,
	pan_set:       bool,
	// derived on change
	filter_g:      f32,
	filter_k:      f32,
	ic1, ic2:      f32,     // filter state
	meter:         f32,
}

@(private) Event_Kind :: enum u8 { Note, Release }

@(private)
Event :: struct {
	tick:     i64,
	kind:     Event_Kind,
	channel:  i32,
	note:     f32,
	velocity: f32,
}

@(private)
Cell :: struct {
	note: i16, // -1 nothing, -2 release
	inst: i8,  // -1 keep
	vol:  i8,  // -1 full
	arp:  u8,  // 0xXY, 0: none
}

@(private)
Pattern :: struct {
	rows:  [MAX_ROWS][CHANNELS]Cell,
	count: int,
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
Synth :: struct {
	lock:          sync.Mutex,
	stream:        ^SDL.AudioStream,
	audio_init:    bool,
	voices:        [CHANNELS]Voice,
	instruments:   [MAX_INSTRUMENTS]Instrument,
	tick_rate:     f64,
	tick_pos:      f64,     // samples since the last tick
	tick:          i64,
	events:        [MAX_EVENTS]Event,
	event_count:   int,
	patterns:      [MAX_PATTERNS]Pattern,
	order:         [MAX_ORDER]u8,
	order_len:     int,
	position:      int,
	row:           int,
	row_tick:      int,
	speed:         int,
	song_on:       bool,
	song_loop:     bool,
	master:        f32,
	master_drive:  f32,
	rev:           Reverb,
}

@(private) syn: ^Synth
@(private) failed: bool

// Opens the audio output the first time it's needed.
@(private)
start :: proc(vm: ^loki.VM) -> bool {
	if syn != nil do return true
	if failed {
		loki.vm_raise(vm, "loki:synth: no audio output")
		return false
	}
	s := new(Synth, runtime.heap_allocator())
	s.tick_rate = 60
	s.speed = 6
	s.master = 0.8
	for &inst in s.instruments do inst = default_instrument(.Square)
	for &v in s.voices {
		v = Voice{inst = default_instrument(.Square), vib_rate = -1, drive = -1, volume = 1, noise_reg = 1}
		set_filter(&v)
	}
	reverb_init(&s.rev)
	reverb_set(&s.rev, 0.6, 0.5, 0.3)
	s.tick_pos = RATE / s.tick_rate // the first tick comes at once

	s.audio_init = SDL.InitSubSystem(SDL.INIT_AUDIO)
	spec := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
	if s.audio_init {
		s.stream = SDL.OpenAudioDeviceStream(SDL.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, audio_callback, nil)
	}
	syn = s
	if s.stream == nil {
		shutdown()
		failed = true
		loki.vm_raise(vm, "loki:synth: can't open audio output: %s", string(SDL.GetError()))
		return false
	}
	_ = SDL.ResumeAudioStreamDevice(s.stream)
	return true
}

@(private)
default_instrument :: proc(w: Wave) -> Instrument {
	i := Instrument{wave = w, duty = 0.5, attack = 0.005, decay = 0.15, sustain = 0.6, release = 0.2, volume = 0.8}
	switch w {
	case .Noise:
		i.decay, i.sustain, i.release = 0.12, 0, 0.05
	case .Sine, .Triangle:
		i.sustain = 0.8
	case .Saw:
		i.cutoff, i.resonance = 2400, 0.3
	case .Square, .Table:
	}
	for k in 0 ..< TABLE_SIZE do i.table[k] = math.sin(f32(k) / TABLE_SIZE * 2 * math.PI)
	return i
}

// --- natives ---------------------------------------------------------------------------------

// All natives belong to the main thread's VM (the audio device is global).
@(private)
bind :: proc(vm: ^loki.VM, name: string, p: loki.Native_Proc) {
	loki.vm_bind(vm, name, p, thread_safe = false)
}

@(private)
bind_natives :: proc(vm: ^loki.VM) {
	loki.vm_bind(vm, "synth.instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		i := default_instrument(Wave(clamp(a[0].i, 0, i64(Wave.Table))))
		v := loki.vm_new_struct(vm, "synth.Instrument")
		loki.struct_set(v, "wave", loki.int_value(i64(i.wave)))
		set_f :: proc(v: loki.Value, name: string, x: f32) { loki.struct_set(v, name, loki.float_value(f64(x))) }
		set_f(v, "duty", i.duty)
		set_f(v, "attack", i.attack)
		set_f(v, "decay", i.decay)
		set_f(v, "sustain", i.sustain)
		set_f(v, "release", i.release)
		set_f(v, "volume", i.volume)
		set_f(v, "cutoff", i.cutoff)
		set_f(v, "resonance", i.resonance)
		return v
	})
	bind(vm, "synth.set_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		inst := instrument_of(a[1])
		lock()
		v := &syn.voices[ch]
		v.inst = inst
		set_filter(v)
		unlock()
		return {}
	})
	bind(vm, "synth.define", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := a[0].i
		if id < 0 || id >= MAX_INSTRUMENTS {
			loki.vm_raise(vm, "synth.define: instrument ids are 0..%d", MAX_INSTRUMENTS - 1)
			return {}
		}
		if !start(vm) do return {}
		inst := instrument_of(a[1])
		lock()
		syn.instruments[id] = inst
		unlock()
		return {}
	})

	bind(vm, "synth.note", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule(vm, -1, a[0], .Note, f32(a[1].i), num(a[2]))
		return {}
	})
	bind(vm, "synth.note_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule(vm, a[0].i, a[1], .Note, f32(a[2].i), num(a[3]))
		return {}
	})
	bind(vm, "synth.release", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule(vm, -1, a[0], .Release, 0, 0)
		return {}
	})
	bind(vm, "synth.release_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule(vm, a[0].i, a[1], .Release, 0, 0)
		return {}
	})
	bind(vm, "synth.slide", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		v := &syn.voices[ch]
		v.target = f32(a[1].i)
		secs := max(num(a[2]), 0.001)
		v.slide_rate = abs(v.target - v.note) / (secs * RATE)
		unlock()
		return {}
	})
	bind(vm, "synth.arpeggio", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		syn.voices[ch].arp = {f32(a[1].i), f32(a[2].i)}
		unlock()
		return {}
	})
	bind(vm, "synth.vibrato", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		syn.voices[ch].vib_rate = max(num(a[1]), 0)
		syn.voices[ch].vib_depth = num(a[2])
		unlock()
		return {}
	})
	bind(vm, "synth.drive", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		syn.voices[ch].drive = clamp(num(a[1]), 0, 1)
		unlock()
		return {}
	})
	bind(vm, "synth.channel_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		syn.voices[ch].volume = max(num(a[1]), 0)
		unlock()
		return {}
	})
	bind(vm, "synth.channel_pan", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || !start(vm) do return {}
		lock()
		syn.voices[ch].pan = clamp(num(a[1]), -1, 1)
		syn.voices[ch].pan_set = true
		unlock()
		return {}
	})
	bind(vm, "synth.level", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ch, ok := channel(vm, a[0])
		if !ok || syn == nil do return loki.float_value(0)
		lock()
		m := syn.voices[ch].meter
		unlock()
		return loki.float_value(f64(m))
	})
	loki.vm_bind(vm, "synth.note_number", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n, ok := parse_note(loki.as_string(a[0]))
		if !ok {
			return loki.vm_fail(vm, .Invalid, "synth.note_number: '%s' isn't a note (try \"C4\", \"F#3\", \"Bb2\")", loki.as_string(a[0]))
		}
		return loki.int_value(i64(n))
	})

	bind(vm, "synth.reverb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !start(vm) do return {}
		lock()
		reverb_set(&syn.rev, num(a[0]), num(a[1]), num(a[2]))
		unlock()
		return {}
	})
	bind(vm, "synth.master", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !start(vm) do return {}
		lock()
		syn.master = max(num(a[0]), 0)
		syn.master_drive = clamp(num(a[1]), 0, 1)
		unlock()
		return {}
	})
	bind(vm, "synth.stop_all", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		syn.song_on = false
		syn.event_count = 0
		for &v in syn.voices do note_off(&v)
		unlock()
		return {}
	})

	bind(vm, "synth.set_tick_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !start(vm) do return {}
		lock()
		syn.tick_rate = clamp(f64(num(a[0])), 1, 1000)
		unlock()
		return {}
	})
	bind(vm, "synth.now", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		t := syn.tick
		unlock()
		return loki.int_value(t)
	})

	bind(vm, "synth.pattern", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := a[0].i
		if id < 0 || id >= MAX_PATTERNS {
			loki.vm_raise(vm, "synth.pattern: pattern ids are 0..%d", MAX_PATTERNS - 1)
			return {}
		}
		rows := loki.as_slice(a[1])
		if len(rows) > MAX_ROWS {
			loki.vm_raise(vm, "synth.pattern: at most %d rows", MAX_ROWS)
			return {}
		}
		p: Pattern // parsed outside the lock
		p.count = len(rows)
		for r, i in rows {
			cells, err := parse_row(loki.as_string(r))
			if err != "" {
				return loki.vm_fail(vm, .Invalid, "synth.pattern %d, row %d: %s", id, i, err)
			}
			p.rows[i] = cells
		}
		if !start(vm) do return {}
		lock()
		syn.patterns[id] = p
		unlock()
		return {}
	})
	bind(vm, "synth.play_song", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		order := loki.as_slice(a[0])
		if len(order) == 0 || len(order) > MAX_ORDER {
			loki.vm_raise(vm, "synth.play_song: the order needs 1..%d pattern ids", MAX_ORDER)
			return {}
		}
		if !start(vm) do return {}
		lock()
		defer unlock()
		for x, i in order {
			id := loki.as_int(x)
			if id < 0 || id >= MAX_PATTERNS || syn.patterns[id].count == 0 {
				syn.song_on = false
				loki.vm_raise(vm, "synth.play_song: pattern %d is empty or doesn't exist", id)
				return {}
			}
			syn.order[i] = u8(id)
		}
		syn.order_len = len(order)
		syn.position, syn.row, syn.row_tick = 0, 0, 0
		syn.speed = int(clamp(a[1].i, 1, 255))
		syn.song_loop = a[2].b
		syn.song_on = true
		return {}
	})
	bind(vm, "synth.stop_song", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		syn.song_on = false
		for &v in syn.voices do note_off(&v)
		unlock()
		return {}
	})
	bind(vm, "synth.set_speed", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !start(vm) do return {}
		lock()
		syn.speed = int(clamp(a[0].i, 1, 255))
		unlock()
		return {}
	})
	bind(vm, "synth.set_bpm", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !start(vm) do return {}
		lock()
		rows_per_second := f64(max(num(a[0]), 1)) * f64(max(a[1].i, 1)) / 60
		syn.tick_rate = clamp(rows_per_second * f64(syn.speed), 1, 1000)
		unlock()
		return {}
	})
	bind(vm, "synth.song_playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		on := syn.song_on
		unlock()
		return loki.bool_value(on)
	})
	bind(vm, "synth.song_position", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		p := syn.position
		unlock()
		return loki.int_value(i64(p))
	})
	bind(vm, "synth.song_row", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		r := syn.row
		unlock()
		return loki.int_value(i64(r))
	})
}

@(private) lock   :: proc() { sync.mutex_lock(&syn.lock) }
@(private) unlock :: proc() { sync.mutex_unlock(&syn.lock) }

@(private)
num :: proc(v: loki.Value) -> f32 { return f32(loki.as_float(v)) }

@(private)
channel :: proc(vm: ^loki.VM, v: loki.Value) -> (int, bool) {
	ch := v.i
	if ch < 0 || ch >= CHANNELS {
		loki.vm_raise(vm, "synth: channels are 0..%d (got %d)", CHANNELS - 1, ch)
		return 0, false
	}
	return int(ch), true
}

@(private)
schedule :: proc(vm: ^loki.VM, tick: i64, chv: loki.Value, kind: Event_Kind, note, velocity: f32) {
	ch, ok := channel(vm, chv)
	if !ok || !start(vm) do return
	lock()
	defer unlock()
	if syn.event_count >= MAX_EVENTS {
		loki.vm_raise(vm, "synth: more than %d notes waiting", MAX_EVENTS)
		return
	}
	t := tick
	if t <= syn.tick do t = syn.tick + 1 // now, or late: the next tick
	syn.events[syn.event_count] = Event{tick = t, kind = kind, channel = i32(ch), note = note, velocity = clamp(velocity, 0, 1)}
	syn.event_count += 1
}

// A script Instrument -> Instrument (fields at 0 mean the documented defaults).
@(private)
instrument_of :: proc(v: loki.Value) -> Instrument {
	if v.kind != .Struct do return default_instrument(.Square)
	f :: proc(v: loki.Value, name: string) -> f32 {
		x, _ := loki.struct_field(v, name)
		return f32(loki.as_float(x))
	}
	w, _ := loki.struct_field(v, "wave")
	i := Instrument{
		wave          = Wave(clamp(loki.as_int(w), 0, i64(Wave.Table))),
		duty          = f(v, "duty"),
		attack        = max(f(v, "attack"), 0),
		decay         = max(f(v, "decay"), 0),
		sustain       = clamp(f(v, "sustain"), 0, 1),
		release       = max(f(v, "release"), 0),
		volume        = f(v, "volume"),
		pan           = clamp(f(v, "pan"), -1, 1),
		vibrato_rate  = max(f(v, "vibrato_rate"), 0),
		vibrato_depth = f(v, "vibrato_depth"),
		cutoff        = max(f(v, "cutoff"), 0),
		resonance     = clamp(f(v, "resonance"), 0, 1),
		drive         = clamp(f(v, "drive"), 0, 1),
		reverb        = clamp(f(v, "reverb"), 0, 1),
	}
	if i.duty <= 0 || i.duty >= 1 do i.duty = 0.5
	if i.volume <= 0 do i.volume = 1
	tv, _ := loki.struct_field(v, "table")
	src := loki.as_slice(tv)
	if len(src) > 0 {
		for k in 0 ..< TABLE_SIZE { // resample one cycle to the table size
			p := f32(k) / TABLE_SIZE * f32(len(src))
			a := int(p)
			b := (a + 1) % len(src)
			t := p - f32(a)
			i.table[k] = f32(loki.as_float(src[a])) * (1 - t) + f32(loki.as_float(src[b])) * t
		}
	} else {
		for k in 0 ..< TABLE_SIZE do i.table[k] = math.sin(f32(k) / TABLE_SIZE * 2 * math.PI)
	}
	return i
}

// --- notes and rows ------------------------------------------------------------------------

// "C4", "C-4", "C#4", "Db4", "c#-1" -> MIDI (C4 = 60).
@(private)
parse_note :: proc(s: string) -> (int, bool) {
	s := strings.trim_space(s)
	if len(s) < 2 do return 0, false
	base: int
	switch s[0] | 0x20 { // lower case
	case 'c': base = 0
	case 'd': base = 2
	case 'e': base = 4
	case 'f': base = 5
	case 'g': base = 7
	case 'a': base = 9
	case 'b': base = 11
	case: return 0, false
	}
	rest := s[1:]
	switch rest[0] {
	case '#':
		base += 1
		rest = rest[1:]
	case 'b':
		base -= 1
		rest = rest[1:]
	case '-':
		if len(rest) > 1 && rest[1] != '1' do rest = rest[1:] // "C-4" (tracker), but not "C-1" (octave -1)
	}
	octave, ok := strconv.parse_int(rest, 10)
	if !ok do return 0, false
	n := (octave + 1) * 12 + base
	if n < 0 || n > 127 do return 0, false
	return n, true
}

@(private)
parse_row :: proc(row: string) -> (cells: [CHANNELS]Cell, err: string) {
	for &c in cells do c = Cell{note = -1, inst = -1, vol = -1}
	parts := strings.split(row, "|", context.temp_allocator)
	if len(parts) > CHANNELS do return cells, fmt_err("more than %d cells", CHANNELS)
	for part, ch in parts {
		fields := strings.fields(part, context.temp_allocator)
		if len(fields) == 0 do continue
		c := &cells[ch]
		switch fields[0] {
		case ".", "...", "---", "-":
		case "off", "OFF", "===", "^^^":
			c.note = -2
		case:
			n, ok := parse_note(fields[0])
			if !ok do return cells, fmt_err("'%s' isn't a note", fields[0])
			c.note = i16(n)
		}
		for f in fields[1:] {
			if (f[0] == 'a' || f[0] == 'A') && len(f) == 3 {
				x, xok := strconv.parse_int(f[1:2], 16)
				y, yok := strconv.parse_int(f[2:3], 16)
				if !xok || !yok do return cells, fmt_err("'%s': arpeggio is a and two hex digits, like a37", f)
				c.arp = u8(x * 16 + y)
				continue
			}
			k, ok := strconv.parse_int(f, 10)
			if !ok do return cells, fmt_err("'%s' isn't an instrument, volume or effect", f)
			if c.inst < 0 && k >= 0 && k < MAX_INSTRUMENTS && f == fields[1] {
				c.inst = i8(k)
			} else if k >= 0 && k <= 64 {
				c.vol = i8(k)
			} else {
				return cells, fmt_err("'%s' is out of range (instrument 0..31, volume 0..64)", f)
			}
		}
	}
	return cells, ""
}

@(private)
fmt_err :: proc(format: string, args: ..any) -> string {
	b := strings.builder_make(context.temp_allocator)
	// tiny formatter: %s and %d only, enough for these messages
	ai := 0
	for i := 0; i < len(format); i += 1 {
		if format[i] == '%' && i + 1 < len(format) && ai < len(args) {
			switch x in args[ai] {
			case string: strings.write_string(&b, x)
			case int:    strings.write_int(&b, x)
			case:        strings.write_string(&b, "?")
			}
			ai += 1
			i += 1
			continue
		}
		strings.write_byte(&b, format[i])
	}
	return strings.to_string(b)
}

// --- audio thread -----------------------------------------------------------------------------

@(private)
audio_callback :: proc "c" (userdata: rawptr, stream: ^SDL.AudioStream, additional, total: c.int) {
	context = runtime.default_context()
	frames := int(additional) / 8
	buf: [512 * 2]f32
	for frames > 0 {
		n := min(frames, 512)
		sync.mutex_lock(&syn.lock)
		render(buf[:n * 2])
		sync.mutex_unlock(&syn.lock)
		_ = SDL.PutAudioStreamData(stream, &buf, c.int(n * 8))
		frames -= n
	}
}

@(private)
render :: proc(out: []f32) {
	s := syn
	spt := RATE / s.tick_rate
	for i := 0; i < len(out); i += 2 {
		if s.tick_pos >= spt {
			s.tick_pos -= spt
			do_tick(s)
		}
		s.tick_pos += 1

		l, r, send: f32
		for &v in s.voices {
			x := voice_sample(&v)
			if x == 0 && v.stage == .Off do continue
			pan := v.pan if v.pan_set else v.inst.pan
			angle := (pan + 1) * math.PI / 4
			l += x * math.cos(angle)
			r += x * math.sin(angle)
			send += x * v.inst.reverb
		}
		if send != 0 || s.rev.wet > 0 {
			rl, rr := reverb_sample(&s.rev, send)
			l += rl
			r += rr
		}
		l *= s.master
		r *= s.master
		if s.master_drive > 0 {
			l = shape(l, s.master_drive)
			r = shape(r, s.master_drive)
		}
		out[i] = soft_clip(l)
		out[i + 1] = soft_clip(r)
	}
}

@(private)
do_tick :: proc(s: ^Synth) {
	s.tick += 1

	// scheduled notes, in the order they were given
	kept := 0
	for k in 0 ..< s.event_count {
		e := s.events[k]
		if e.tick > s.tick {
			s.events[kept] = e
			kept += 1
			continue
		}
		v := &s.voices[e.channel]
		switch e.kind {
		case .Note:    note_on(v, e.note, e.velocity)
		case .Release: note_off(v)
		}
	}
	s.event_count = kept

	if s.song_on {
		if s.row_tick == 0 do play_row(s)
		s.row_tick += 1
		if s.row_tick >= s.speed {
			s.row_tick = 0
			s.row += 1
			if s.row >= s.patterns[s.order[s.position]].count {
				s.row = 0
				s.position += 1
				if s.position >= s.order_len {
					s.position = 0
					if !s.song_loop {
						s.song_on = false
						for &v in s.voices do note_off(&v)
					}
				}
			}
		}
	}

	for &v in s.voices {
		if v.arp[0] != 0 || v.arp[1] != 0 do v.arp_step = (v.arp_step + 1) % 3
	}
}

@(private)
play_row :: proc(s: ^Synth) {
	cells := &s.patterns[s.order[s.position]].rows[s.row]
	for ch in 0 ..< CHANNELS {
		c := cells[ch]
		v := &s.voices[ch]
		if c.inst >= 0 {
			v.inst = s.instruments[c.inst]
			set_filter(v)
		}
		switch {
		case c.note >= 0:
			vel := f32(c.vol) / 64 if c.vol >= 0 else 1
			note_on(v, f32(c.note), vel)
			v.arp = {f32(c.arp >> 4), f32(c.arp & 15)}
		case c.note == -2:
			note_off(v)
		case c.vol >= 0:
			v.velocity = f32(c.vol) / 64
		}
	}
}

@(private)
note_on :: proc(v: ^Voice, note, velocity: f32) {
	v.note = note
	v.target = note
	v.slide_rate = 0
	v.velocity = velocity
	v.stage = .Attack // from the current level: no click on retrigger
	v.arp_step = 0
	v.vib_phase = 0
}

@(private)
note_off :: proc(v: ^Voice) {
	if v.stage == .Off || v.stage == .Release do return
	v.stage = .Release
	v.release_step = v.level / (max(v.inst.release, 0.002) * RATE)
}

// Coefficients of the filter (Zavalishin's topology-preserving SVF).
@(private)
set_filter :: proc(v: ^Voice) {
	fc := min(v.inst.cutoff, RATE * 0.45)
	if fc <= 0 {
		v.filter_g = 0
		return
	}
	v.filter_g = math.tan(math.PI * fc / RATE)
	v.filter_k = 2 - 1.96 * v.inst.resonance
}

@(private)
voice_sample :: proc(v: ^Voice) -> f32 {
	if v.stage == .Off {
		v.meter *= 0.9995
		return 0
	}
	inst := &v.inst

	// pitch: portamento, arpeggio, vibrato
	if v.slide_rate > 0 {
		if v.note < v.target {
			v.note = min(v.note + v.slide_rate, v.target)
		} else {
			v.note = max(v.note - v.slide_rate, v.target)
		}
		if v.note == v.target do v.slide_rate = 0
	}
	pitch := v.note
	if v.arp_step > 0 do pitch += v.arp[v.arp_step - 1]
	vib_rate := v.vib_rate if v.vib_rate >= 0 else inst.vibrato_rate
	vib_depth := v.vib_depth if v.vib_rate >= 0 else inst.vibrato_depth
	if vib_rate > 0 && vib_depth != 0 {
		v.vib_phase += vib_rate / RATE
		if v.vib_phase >= 1 do v.vib_phase -= 1
		pitch += vib_depth * math.sin(v.vib_phase * 2 * math.PI)
	}
	freq := 440 * math.pow(2, (pitch - 69) / 12)
	dt := clamp(freq / RATE, 0, 0.5)

	// oscillator
	x: f32
	switch inst.wave {
	case .Square:
		x = 1 if v.phase < inst.duty else -1
		x += poly_blep(v.phase, dt)
		x -= poly_blep(fract(v.phase + 1 - inst.duty), dt)
	case .Saw:
		x = 2 * v.phase - 1 - poly_blep(v.phase, dt)
	case .Triangle:
		x = 1 - 4 * abs(v.phase - 0.5)
	case .Sine:
		x = math.sin(v.phase * 2 * math.PI)
	case .Noise:
		// a 15-bit LFSR clocked 8 times a cycle: pitched noise, like old consoles
		x = v.noise_out
		dt = clamp(freq * 8 / RATE, 0, 1)
	case .Table:
		p := v.phase * TABLE_SIZE
		a := int(p) % TABLE_SIZE
		t := p - f32(int(p))
		x = inst.table[a] * (1 - t) + inst.table[(a + 1) % TABLE_SIZE] * t
	}
	v.phase += dt
	if v.phase >= 1 {
		v.phase -= 1
		if inst.wave == .Noise {
			bit := (v.noise_reg ~ (v.noise_reg >> 1)) & 1
			v.noise_reg = (v.noise_reg >> 1) | (bit << 14)
			v.noise_out = 1 if v.noise_reg & 1 == 1 else -1
		}
	}

	// envelope
	switch v.stage {
	case .Attack:
		v.level += 1 / (max(inst.attack, 0.001) * RATE)
		if v.level >= 1 {
			v.level = 1
			v.stage = .Decay
		}
	case .Decay:
		v.level -= (1 - inst.sustain) / (max(inst.decay, 0.001) * RATE)
		if v.level <= inst.sustain {
			v.level = inst.sustain
			v.stage = Stage.Sustain if inst.sustain > 0 else Stage.Off
		}
	case .Sustain:
		v.level = inst.sustain
	case .Release:
		v.level -= v.release_step
		if v.level <= 0 {
			v.level = 0
			v.stage = .Off
		}
	case .Off:
	}
	x *= v.level * v.velocity * inst.volume * v.volume * 0.5

	// filter, then distortion
	if v.filter_g > 0 {
		g, k := v.filter_g, v.filter_k
		a1 := 1 / (1 + g * (g + k))
		a2 := g * a1
		a3 := g * a2
		v3 := x - v.ic2
		v1 := a1 * v.ic1 + a2 * v3
		v2 := v.ic2 + a2 * v.ic1 + a3 * v3
		v.ic1 = 2 * v1 - v.ic1
		v.ic2 = 2 * v2 - v.ic2
		x = v2
	}
	drive := v.drive if v.drive >= 0 else inst.drive
	if drive > 0 do x = shape(x, drive)

	v.meter = max(v.meter * 0.9995, abs(x))
	return x
}

// Distortion: tanh waveshaping. More drive clips harder; a typical voice
// peak (0.4) comes out at the same level, so turning it up doesn't blast.
@(private)
shape :: proc(x, drive: f32) -> f32 {
	REF :: 0.4
	g := 1 + drive * 24
	return math.tanh(x * g) / math.tanh(g * REF) * REF
}

@(private)
soft_clip :: proc(x: f32) -> f32 {
	if x > -0.9 && x < 0.9 do return x
	return math.tanh(x)
}

@(private)
fract :: proc(x: f32) -> f32 { return x - math.floor(x) }

// Band-limits the jumps in square and saw waves (fewer aliasing whistles).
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

// --- reverb: Freeverb (Jezar at Dreampoint), 8 combs and 4 allpasses a side ---------------

@(private) COMB_TUNING    :: [8]int{1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617}
@(private) ALLPASS_TUNING :: [4]int{556, 441, 341, 225}
@(private) STEREO_SPREAD  :: 23

@(private)
reverb_init :: proc(r: ^Reverb) {
	scale := f32(RATE) / 44100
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
reverb_set :: proc(r: ^Reverb, room, damping, wet: f32) {
	r.feedback = clamp(room, 0, 1) * 0.28 + 0.7
	r.damp = clamp(damping, 0, 1) * 0.4
	r.wet = clamp(wet, 0, 1) * 3 // Freeverb's wet scale
}

@(private)
reverb_sample :: proc(r: ^Reverb, input: f32) -> (f32, f32) {
	x := input * 0.015 // Freeverb's fixed gain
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
