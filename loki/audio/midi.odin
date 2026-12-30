// loki/audio/midi.odin: Standard MIDI File (SMF Format 0 & 1) parser, inline
// text MIDI snippet parser, programmatic clip builder, and sample-accurate
// polyphonic MIDI player routed through the 3-oscillator synth.
package loki_audio

import "base:runtime"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import loki ".."

@(private)
Midi_Event_Kind :: enum u8 {
	Note_Off,
	Note_On,
	Program,
	CC,
	Pressure,
	Pitch_Bend,
	Tempo,
}

@(private)
Midi_Event :: struct {
	beat: f64,
	kind: Midi_Event_Kind,
	ch:   u8,
	d1:   u8,
	d2:   u8,
	trk:  u16, // of the file, from 0
	val:  f32, // Tempo: BPM; Pitch_Bend: -1..+1 of the channel's range; Note_On: velocity 0..1
}

// The words in a file, as MidiTextKind of the script
@(private)
Midi_Text :: struct {
	beat: f64,
	kind: u8, // meta event 1 to 7
	trk:  u16,
	text: string, // owned, UTF-8
}

// A time signature
@(private)
Midi_Meter :: struct {
	beat:  f64,
	beats: int, // 6 of 6/8
	unit:  int, // 8
}

@(private)
Midi_Clip_Data :: struct {
	used:         bool,
	events:       [dynamic]Midi_Event,
	texts:        [dynamic]Midi_Text,
	meters:       [dynamic]Midi_Meter,
	length_beats: f64,
	default_bpm:  f64,
	tracks:       int,
	ppq:          int,
}

// What the controllers of a channel ask for. Voices of a clip look here, and nothing else does:
// what a program sets on the track (volume, pan, sends) is its own, and applies on top.
@(private)
Midi_Controls :: struct {
	gain:      f32, // volume and expression, on its way to gain_to
	gain_to:   f32,
	gain_step: f32, // a sample (0: arrived)
	pan:       f32,
	pan_set:   bool,
	reverb:    f32, // < 0: the instrument's own
	chorus:    f32,
	bright:    f32, // the cutoff, times this
	reso:      f32, // on top of the resonance
	bend:      f32, // semitones, with the tuning of the channel
	mod:       f32,
	pressure:  f32,
	pedal:     bool,
}

@(private)
Midi_Channel :: struct {
	using ctl:  Midi_Controls,
	volume:     u8,  // CC 7
	expression: u8,  // CC 11
	wheel:      f32, // -1..+1
	bend_msb:   u8,  // the range of the wheel: semitones and cents
	bend_lsb:   u8,
	fine_msb:   u8,  // 14 bits, 64 << 7 is in tune
	fine_lsb:   u8,
	coarse:     u8,  // semitones, 64 is in tune
	rpn:        [2]u8, // the parameter that CC 6 and 38 set ({127, 127}: none)
	drums:      bool,
	kit:        int,
	program:    int, // the last one that the clip chose (< 0: none yet)
	sounded:    bool, // so a new volume glides
}

// What a key plays on a drum channel
@(private)
Drum :: struct {
	timbre: Timbre,
	pitch:  int, // < 0: the key itself
	choke:  int,
}

@(private)
Drum_Kit :: struct {
	program: int,
	drums:   [128]int, // into Synth.drums, from 1 (0: none)
}

@(private)
Midi_Player :: struct {
	id:           int,
	active:       bool,
	clip_id:      int,       // 1-based index into syn.midi_clips
	base_track:   int,
	ch_map:       [16]int,   // < 0 -> base_track + midi_ch
	ch:           [16]Midi_Channel,
	held:         [16]int,   // the program that a channel keeps, whatever the clip says (< 0: none)
	paused:       bool,
	speed:        f64,       // times the tempo
	transpose:    int,       // semitones, for all but the drums
	beat:         f64,
	event_idx:    int,
	bpm:          f64,       // current active BPM
	bpm_override: f64,       // > 0 locks tempo; <= 0 follows clip/tempo events
	volume:       f32,
	vol_target:   f32,
	vol_rate:     f32,
	stop_on_fade: bool,
	loop:         bool,
	layer_idx:    int,       // >= 0 if owned by a dynamic Music_Layer, else -1
}

// --- SMF Binary Parser (Format 0 & Format 1) ------------------------------------------------

@(private="file")
be16 :: #force_inline proc(b: []u8, o: int) -> u16 {
	return (u16(b[o]) << 8) | u16(b[o + 1])
}

@(private="file")
be32 :: #force_inline proc(b: []u8, o: int) -> u32 {
	return (u32(b[o]) << 24) | (u32(b[o + 1]) << 16) | (u32(b[o + 2]) << 8) | u32(b[o + 3])
}

@(private="file")
read_vlq :: proc(b: []u8, pos: ^int) -> (u32, bool) {
	val: u32 = 0
	for i in 0 ..< 4 {
		if pos^ >= len(b) do return 0, false
		by := b[pos^]
		pos^ += 1
		val = (val << 7) | u32(by & 0x7F)
		if (by & 0x80) == 0 do return val, true
		if i == 3 do return 0, false
	}
	return val, true
}

@(private)
parse_smf_file :: proc(vm: ^loki.VM, path: string) -> (clip: Midi_Clip_Data, err: string) {
	raw, rerr := loki.vm_file_read(vm, path, context.temp_allocator)
	if rerr != nil do return {}, "can't read MIDI file"
	return parse_smf_bytes(raw)
}

@(private)
parse_smf_bytes :: proc(file: []u8) -> (clip: Midi_Clip_Data, err: string) {
	// Some files have a header of their own around it (RIFF of .rmi, 128 bytes of a Mac)
	data := file
	if at := strings.index(string(file[:min(len(file), 1024)]), "MThd"); at > 0 do data = file[at:]
	if len(data) < 14 || string(data[0:4]) != "MThd" {
		return {}, "not a valid Standard MIDI File (missing MThd header)"
	}
	hdr_len := int(be32(data, 4))
	if hdr_len < 6 || 8 + hdr_len > len(data) {
		return {}, "truncated MIDI header"
	}
	format := be16(data, 8)
	ntrks := int(be16(data, 10))
	div := be16(data, 12)
	if format > 2 do return {}, "unsupported MIDI format"
	if (div & 0x8000) != 0 || div == 0 {
		return {}, "SMPTE timecode MIDI division is not supported (use PPQ)"
	}
	ppq := int(div)

	clip.used = true
	clip.ppq = ppq
	clip.default_bpm = 120.0
	clip.tracks = ntrks
	clip.events = make([dynamic]Midi_Event, 0, 128, runtime.heap_allocator())
	clip.texts = make([dynamic]Midi_Text, runtime.heap_allocator())
	clip.meters = make([dynamic]Midi_Meter, runtime.heap_allocator())

	pos := 8 + hdr_len
	max_beat: f64 = 0
	saw_initial_tempo := false
	last_on: [16][128]i64 // the tick of a note, + 1

	for t := 0; t < ntrks && pos + 8 <= len(data); {
		if string(data[pos:pos + 4]) != "MTrk" {
			// Skip unknown chunk
			clen := int(be32(data, pos + 4))
			pos += 8 + max(clen, 0)
			continue
		}
		trk := u16(t)
		t += 1
		trk_len := int(be32(data, pos + 4))
		pos += 8
		end := min(pos + trk_len, len(data))

		tick: u64 = 0
		last_on = {}
		running_status: u8 = 0

		for pos < end {
			delta, dok := read_vlq(data[:end], &pos)
			if !dok do break
			tick += u64(delta)
			if pos >= end do break

			beat := f64(tick) / f64(ppq)
			status := data[pos]
			if (status & 0x80) != 0 {
				pos += 1
				if status < 0xF0 do running_status = status
			} else {
				if running_status == 0 do break
				status = running_status
			}

			if status == 0xFF {
				// Meta event
				if pos >= end do break
				meta_type := data[pos]
				pos += 1
				mlen, mok := read_vlq(data[:end], &pos)
				if !mok || pos + int(mlen) > end do break
				if meta_type == 0x51 && mlen == 3 {
					us := (u32(data[pos]) << 16) | (u32(data[pos + 1]) << 8) | u32(data[pos + 2])
					if us > 0 {
						bpm := 60_000_000.0 / f64(us)
						if tick == 0 && !saw_initial_tempo {
							clip.default_bpm = bpm
							saw_initial_tempo = true
						}
						append(&clip.events, Midi_Event{beat = beat, kind = .Tempo, trk = trk, val = f32(bpm)})
					}
				} else if meta_type == 0x58 && mlen >= 2 {
					if beats, unit := int(data[pos]), uint(data[pos + 1]); beats > 0 && unit <= 6 {
						append(&clip.meters, Midi_Meter{beat, beats, 1 << unit})
					}
				} else if meta_type >= 1 && meta_type <= 7 {
					if text := midi_text(data[pos:pos + int(mlen)]); text != "" {
						append(&clip.texts, Midi_Text{beat, meta_type, trk, text})
					}
				} else if meta_type == 0x2F {
					// End of track
					if beat > max_beat do max_beat = beat
					pos += int(mlen)
					break
				}
				pos += int(mlen)
				continue
			}

			if status == 0xF0 || status == 0xF7 {
				slen, sok := read_vlq(data[:end], &pos)
				if !sok || pos + int(slen) > end do break
				pos += int(slen)
				continue
			}

			hi := status & 0xF0
			ch := status & 0x0F
			size := 0
			switch hi {
			case 0x80, 0x90, 0xA0, 0xB0, 0xE0: size = 2
			case 0xC0, 0xD0:                   size = 1
			}
			if pos + size > end do break
			d1 := data[pos] & 0x7F if size > 0 else 0
			d2 := data[pos + 1] & 0x7F if size > 1 else 0
			pos += size
			ev := Midi_Event{beat = beat, ch = ch, trk = trk, d1 = d1, d2 = d2}
			switch hi {
			case 0x80, 0x90:
				if hi == 0x90 && d2 > 0 {
					ev.kind = .Note_On
					ev.val = f32(d2) / 127.0
					last_on[ch][d1] = i64(tick) + 1
				} else {
					// Note offs come before the notes of the same beat, so one that ends
					// a note without a length has to come later
					ev.kind = .Note_Off
					if last_on[ch][d1] == i64(tick) + 1 do ev.beat += 1 / f64(ppq)
				}
				max_beat = max(max_beat, ev.beat)
			case 0xB0:
				ev.kind = .CC
				max_beat = max(max_beat, beat)
			case 0xC0: ev.kind = .Program
			case 0xD0: ev.kind = .Pressure
			case 0xE0:
				ev.kind = .Pitch_Bend
				raw := int(d1) | (int(d2) << 7)
				ev.val = f32(raw - 8192) / 8192.0
			case: // aftertouch of one key, and what doesn't belong in a file
				continue
			}
			append(&clip.events, ev)
		}
		pos = end
	}

	sort_midi_events(&clip.events)
	slice.stable_sort_by(clip.texts[:], proc(a, b: Midi_Text) -> bool { return a.beat < b.beat })
	slice.stable_sort_by(clip.meters[:], proc(a, b: Midi_Meter) -> bool { return a.beat < b.beat })
	clip.length_beats = max_beat if max_beat > 0 else 4.0
	return clip, ""
}

// Text of a file as UTF-8. Old files don't say how they write it:
// what isn't UTF-8 is taken as Latin-1.
@(private="file")
midi_text :: proc(raw: []u8) -> string {
	utf := utf8.valid_string(string(raw))
	b := strings.builder_make(runtime.heap_allocator())
	for c in raw {
		if c == 0 do continue
		if utf || c < 0x80 do strings.write_byte(&b, c)
		else do strings.write_rune(&b, rune(c))
	}
	if strings.builder_len(b) == 0 do strings.builder_destroy(&b)
	return strings.to_string(b)
}

@(private)
midi_clip_delete :: proc(clip: ^Midi_Clip_Data) {
	for t in clip.texts do delete(t.text, runtime.heap_allocator())
	delete(clip.texts)
	delete(clip.meters)
	delete(clip.events)
	clip^ = {}
}

// A note of a clip from its start to where it is let go, for scripts that show them
@(private)
Midi_Note :: struct {
	ch, key, program, trk: int,
	beat, length: f64,
	velocity:     f32,
}

// As the player has it: a note off ends every note of that key on its channel
@(private)
midi_clip_notes :: proc(clip: ^Midi_Clip_Data, allocator := context.temp_allocator) -> []Midi_Note {
	notes := make([dynamic]Midi_Note, allocator)
	open: [16][128]int // the latest, from 1
	before := make([dynamic]int, allocator) // for each note the one of that key that is still open
	programs: [16]int
	end :: proc(notes: []Midi_Note, before: []int, first: int, beat: f64) {
		for i := first; i > 0; i = before[i - 1] do notes[i - 1].length = beat - notes[i - 1].beat
	}
	for ev in clip.events do #partial switch ev.kind {
	case .Program:
		programs[ev.ch] = int(ev.d1)
	case .Note_On:
		append(&notes, Midi_Note{int(ev.ch), int(ev.d1), programs[ev.ch], int(ev.trk), ev.beat, 0, ev.val})
		append(&before, open[ev.ch][ev.d1])
		open[ev.ch][ev.d1] = len(notes)
	case .Note_Off:
		end(notes[:], before[:], open[ev.ch][ev.d1], ev.beat)
		open[ev.ch][ev.d1] = 0
	}
	for keys in open do for first in keys do end(notes[:], before[:], first, max(clip.length_beats, notes[first - 1].beat if first > 0 else 0))
	return notes[:]
}

// How long the clip takes to get to a beat, with all its changes of tempo
@(private)
midi_clip_seconds :: proc(clip: ^Midi_Clip_Data, beat: f64) -> f64 {
	seconds, at: f64
	bpm := clip.default_bpm
	for ev in clip.events {
		if ev.beat >= beat do break
		if ev.kind != .Tempo || ev.val <= 0 do continue
		seconds += (ev.beat - at) * 60 / bpm
		at = ev.beat
		bpm = f64(ev.val)
	}
	return seconds + (beat - at) * 60 / max(bpm, 1e-3)
}

// --- Inline Text MIDI Snippet Parser --------------------------------------------------------
//
// Syntax: space-separated tokens (| bar lines ignored):
//   C4:1/4 E4:1/4 G4:1/4 (C4,E4,G4):1/2@0.9 r:1/4 A4:0.5@0.7
//   - Notes: C4, F#3, Bb2, C-4, or chords in parens: (C4,E4,G4)
//   - Rests: r or .
//   - Duration after ':': fraction a/b in whole-note units (1/4 = 1 beat,
//     1/8 = 0.5 beat, 1/2 = 2 beats, 1/16 = 0.25 beat) OR decimal beats (1, 0.5, 2)
//   - Velocity after '@': 0..1 (or 2..127 MIDI velocity scaled by /127)
@(private)
parse_midi_snippet :: proc(text: string, bpm: f64) -> (clip: Midi_Clip_Data, err: string) {
	clip.used = true
	clip.ppq = 480
	clip.default_bpm = bpm if bpm > 0 else 120.0
	clip.tracks = 1
	clip.events = make([dynamic]Midi_Event, 0, 64, runtime.heap_allocator())

	beat: f64 = 0
	tokens := strings.fields(text, context.temp_allocator)
	for tok in tokens {
		if tok == "|" || tok == "||" do continue

		// Split optional @velocity
		main := tok
		vel: f32 = 0.85
		if at_idx := strings.index_byte(main, '@'); at_idx >= 0 {
			vstr := main[at_idx + 1:]
			main = main[:at_idx]
			vf, vok := strconv.parse_f64(vstr)
			if !vok || vf < 0 {
				delete(clip.events)
				return {}, fmt_err("invalid velocity '@%s'", vstr)
			}
			vel = f32(vf / 127.0) if vf > 1.0 else f32(vf)
			vel = clamp(vel, 0.0, 1.0)
		}

		// Split optional :duration
		dur: f64 = 1.0 // default quarter note (1 beat)
		if col_idx := strings.index_byte(main, ':'); col_idx >= 0 {
			dstr := main[col_idx + 1:]
			main = main[:col_idx]
			if sl := strings.index_byte(dstr, '/'); sl >= 0 {
				num_v, nok := strconv.parse_f64(dstr[:sl])
				den_v, dok := strconv.parse_f64(dstr[sl + 1:])
				if !nok || !dok || num_v <= 0 || den_v <= 0 {
					delete(clip.events)
					return {}, fmt_err("invalid duration ':%s'", dstr)
				}
				dur = (num_v / den_v) * 4.0 // 1/4 = 1 beat, 1/8 = 0.5 beat, 1/2 = 2 beats
			} else {
				dv, dok := strconv.parse_f64(dstr)
				if !dok || dv <= 0 {
					delete(clip.events)
					return {}, fmt_err("invalid duration ':%s'", dstr)
				}
				dur = dv
			}
		}

		if main == "r" || main == "R" || main == "." || main == "-" {
			beat += dur
			continue
		}

		gate := max(dur * 0.94, dur - 0.02)
		if len(main) >= 2 && main[0] == '(' && main[len(main) - 1] == ')' {
			inner := main[1:len(main) - 1]
			parts := strings.split(inner, ",", context.temp_allocator)
			for p in parts {
				n, nok := parse_note(p)
				if !nok {
					delete(clip.events)
					return {}, fmt_err("'%s' is not a valid note in chord '%s'", p, tok)
				}
				append(&clip.events, Midi_Event{beat = beat, kind = .Note_On, ch = 0, d1 = u8(n), d2 = u8(vel * 127), val = vel})
				append(&clip.events, Midi_Event{beat = beat + gate, kind = .Note_Off, ch = 0, d1 = u8(n)})
			}
		} else {
			n, nok := parse_note(main)
			if !nok {
				delete(clip.events)
				return {}, fmt_err("'%s' is not a valid note", main)
			}
			append(&clip.events, Midi_Event{beat = beat, kind = .Note_On, ch = 0, d1 = u8(n), d2 = u8(vel * 127), val = vel})
			append(&clip.events, Midi_Event{beat = beat + gate, kind = .Note_Off, ch = 0, d1 = u8(n)})
		}
		beat += dur
	}

	sort_midi_events(&clip.events)
	clip.length_beats = beat if beat > 0 else 4.0
	return clip, ""
}

@(private)
sort_midi_events :: proc(events: ^[dynamic]Midi_Event) {
	// On one beat: notes end, then programs and controllers in the order they were given
	// (some come in pairs), then the notes that are to sound with them.
	rank :: proc(k: Midi_Event_Kind) -> int {
		#partial switch k {
		case .Note_Off: return 0
		case .Note_On:  return 2
		}
		return 1
	}
	slice.stable_sort_by(events[:], proc(a, b: Midi_Event) -> bool {
		if a.beat != b.beat do return a.beat < b.beat
		return rank(a.kind) < rank(b.kind)
	})
}

@(private)
midi_clip_register :: proc(s: ^Synth, clip: Midi_Clip_Data) -> int {
	for &slot, i in s.midi_clips {
		if !slot.used {
			slot = clip
			return i + 1
		}
	}
	append(&s.midi_clips, clip)
	return len(s.midi_clips)
}

@(private)
midi_clip_free_id :: proc(s: ^Synth, id: int) {
	if id < 1 || id > len(s.midi_clips) || !s.midi_clips[id - 1].used do return
	for &mp in s.midi_players {
		if mp.active && mp.clip_id == id {
			midi_player_release_voices(s, mp.id)
			mp.active = false
		}
	}
	midi_clip_delete(&s.midi_clips[id - 1])
}

@(private)
midi_player_spawn :: proc(s: ^Synth, clip_id, base_track: int, loop: bool, bpm_override: f64, vol, fade_in: f32, layer_idx := -1) -> int {
	if clip_id < 1 || clip_id > len(s.midi_clips) || !s.midi_clips[clip_id - 1].used do return 0
	clip := &s.midi_clips[clip_id - 1]
	ensure_track(s, base_track)
	s.next_handle_id += 1
	hid := s.next_handle_id
	mp := Midi_Player{
		id           = hid,
		active       = true,
		clip_id      = clip_id,
		base_track   = base_track,
		bpm          = bpm_override if bpm_override > 0 else clip.default_bpm,
		bpm_override = bpm_override,
		volume       = 0 if fade_in > 0.001 else max(vol, 0),
		vol_target   = max(vol, 0),
		vol_rate     = max(vol, 0) / (fade_in * RATE) if fade_in > 0.001 else 0,
		loop         = loop,
		speed        = 1,
		held         = -1,
		layer_idx    = layer_idx,
	}
	for &m in mp.ch_map do m = -1
	for &c, i in mp.ch {
		midi_channel_reset(&c)
		c.drums = i == 9
	}
	outer: for &slot, i in s.midi_players {
		if slot.active do continue
		// Its last notes may still ring, at the volume of their channel
		for &v in s.voices {
			if v.active && v.midi_player > 0 && v.midi_slot == i do continue outer
		}
		slot = mp
		return hid
	}
	append(&s.midi_players, mp)
	return hid
}

@(private)
midi_player_find :: proc(s: ^Synth, hid: int) -> ^Midi_Player {
	if hid <= 0 do return nil
	for &mp in s.midi_players {
		if mp.active && mp.id == hid do return &mp
	}
	return nil
}

@(private)
midi_channel_reset :: proc(c: ^Midi_Channel) {
	drums := c.drums
	c^ = Midi_Channel{
		ctl = NO_CONTROLS, volume = 100, expression = 127, bend_msb = 2,
		fine_msb = 64, coarse = 64, rpn = 127, drums = drums, program = -1,
	}
}

@(private)
NO_CONTROLS :: Midi_Controls{gain = 1, gain_to = 1, reverb = -1, bright = 1}

@(private="file")
no_controls := NO_CONTROLS

// The controllers that apply to a voice; those of a live note say nothing.
@(private)
midi_controls :: #force_inline proc(s: ^Synth, v: ^Synth_Voice) -> ^Midi_Controls {
	if v.midi_player <= 0 do return &no_controls
	return &s.midi_players[v.midi_slot].ch[v.midi_ch].ctl
}

// Volume 100, where a channel starts, is 1: 40 dB a decade, as General MIDI has it.
@(private="file")
midi_channel_gain :: proc(c: ^Midi_Channel) {
	a := f32(c.volume) / 100 * f32(c.expression) / 127
	c.gain_to = a * a
	c.gain_step = (c.gain_to - c.gain) / (0.008 * RATE)
	if !c.sounded || c.gain_step == 0 do c.gain, c.gain_step = c.gain_to, 0
}

@(private="file")
midi_channel_bend :: proc(c: ^Midi_Channel) {
	c.bend = c.wheel * (f32(c.bend_msb) + f32(c.bend_lsb) / 100) +
		f32(int(c.fine_msb) << 7 + int(c.fine_lsb) - 8192) / 8192 + f32(int(c.coarse) - 64)
}

// CC 6 and 38: the value of the parameter that CC 101 and 100 chose
@(private="file")
midi_data_entry :: proc(c: ^Midi_Channel, value: u8, low: bool) {
	if c.rpn[0] != 0 do return
	switch c.rpn[1] {
	case 0: (&c.bend_lsb if low else &c.bend_msb)^ = value
	case 1: (&c.fine_lsb if low else &c.fine_msb)^ = value
	case 2: if !low do c.coarse = value
	}
	midi_channel_bend(c)
}

@(private)
drum_define :: proc(s: ^Synth, program, key: int, d: Drum) {
	kit: ^Drum_Kit
	for &k in s.kits do if k.program == program do kit = &k
	if kit == nil {
		append(&s.kits, Drum_Kit{program = program})
		kit = &s.kits[len(s.kits) - 1]
	}
	if kit.drums[key] == 0 {
		append(&s.drums, d)
		kit.drums[key] = len(s.drums)
	} else {
		s.drums[kit.drums[key] - 1] = d
	}
}

// What a key plays: in the kit of the channel, or else in kit 0. nil: nothing.
@(private="file")
drum_find :: proc(s: ^Synth, program, key: int) -> ^Drum {
	standard: ^Drum
	for &k in s.kits {
		if k.drums[key] == 0 do continue
		if k.program == program do return &s.drums[k.drums[key] - 1]
		if k.program == 0 do standard = &s.drums[k.drums[key] - 1]
	}
	return standard
}

// True if a drum dies away by itself. Its note off is ignored then: files give drums any length.
@(private="file")
drum_decays :: proc(t: ^Timbre) -> bool {
	if t.amp_env && t.sustain <= 0 do return true
	#partial switch t.mode {
	case .Modal, .Particle, .Cymbal, .String: return true
	case .FM:
		for op in t.fm_ops do if op.wave != .Off && op.level > 0 && op.sustain > 0 do return false
		return true
	}
	return t.sustain <= 0
}

// Goes to `beat`. Programs and controllers are as if the clip had played up to there.
@(private)
midi_player_seek :: proc(s: ^Synth, mp: ^Midi_Player, beat: f64) {
	if mp.clip_id < 1 || mp.clip_id > len(s.midi_clips) || !s.midi_clips[mp.clip_id - 1].used do return
	clip := &s.midi_clips[mp.clip_id - 1]
	mp.beat = min(beat, clip.length_beats)
	mp.event_idx = 0
	if mp.bpm_override <= 0 do mp.bpm = clip.default_bpm
	for &c in mp.ch do midi_channel_reset(&c)
	for mp.event_idx < len(clip.events) && clip.events[mp.event_idx].beat < mp.beat {
		ev := clip.events[mp.event_idx]
		mp.event_idx += 1
		if ev.kind != .Note_On && ev.kind != .Note_Off do midi_dispatch_event(s, mp, ev)
	}
}

@(private)
midi_player_release_voices :: proc(s: ^Synth, player_id: int) {
	for &v in s.voices {
		if v.active && v.midi_player == player_id {
			v.sustained = false
			voice_release(&v)
		}
	}
}

@(private)
midi_player_step :: proc(s: ^Synth, mp: ^Midi_Player) {
	if !mp.active do return
	if mp.clip_id < 1 || mp.clip_id > len(s.midi_clips) || !s.midi_clips[mp.clip_id - 1].used {
		mp.active = false
		return
	}
	clip := &s.midi_clips[mp.clip_id - 1]

	// Step volume fade
	if mp.vol_rate != 0 {
		mp.volume += mp.vol_rate
		if (mp.vol_rate > 0 && mp.volume >= mp.vol_target) ||
		   (mp.vol_rate < 0 && mp.volume <= mp.vol_target) {
			mp.volume = mp.vol_target
			mp.vol_rate = 0
			if mp.stop_on_fade && mp.volume <= 0.0001 {
				midi_player_release_voices(s, mp.id)
				mp.active = false
				return
			}
		}
	}

	if mp.paused do return

	for &c in mp.ch {
		if c.gain_step != 0 do toward(&c.gain, c.gain_to, &c.gain_step)
	}

	// Fire all events due at or before current beat
	for mp.event_idx < len(clip.events) && clip.events[mp.event_idx].beat <= mp.beat {
		ev := clip.events[mp.event_idx]
		mp.event_idx += 1
		midi_dispatch_event(s, mp, ev)
	}

	eff_bpm := mp.bpm if mp.bpm > 0 else 120.0
	mp.beat += eff_bpm * mp.speed / (60.0 * RATE)

	if mp.beat >= clip.length_beats {
		if mp.loop && clip.length_beats > 0 {
			for mp.beat >= clip.length_beats do mp.beat -= clip.length_beats
			mp.event_idx = 0
			midi_player_release_voices(s, mp.id)
			for &c in mp.ch do midi_channel_reset(&c)
			if mp.bpm_override <= 0 do mp.bpm = clip.default_bpm
		} else {
			midi_player_release_voices(s, mp.id)
			mp.active = false
		}
	}
}

@(private)
midi_dispatch_event :: proc(s: ^Synth, mp: ^Midi_Player, ev: Midi_Event) {
	if ev.kind == .Tempo {
		if mp.bpm_override <= 0 && ev.val > 0 do mp.bpm = f64(ev.val)
		return
	}
	ch := int(ev.ch & 15)
	track_idx := mp.ch_map[ch] if mp.ch_map[ch] >= 0 else (mp.base_track + ch)
	ensure_track(s, track_idx)
	tr := &s.tracks[track_idx]
	c := &mp.ch[ch]
	drums := c.drums && len(s.kits) > 0

	switch ev.kind {
	case .Note_On:
		vel := ev.val * mp.volume
		if vel <= 0.0001 do return
		pitch := f32(ev.d1)
		if !c.drums do pitch += f32(mp.transpose)
		drum: ^Drum
		if drums {
			drum = drum_find(s, mp.held[ch] if mp.held[ch] >= 0 else c.kit, int(ev.d1))
			if drum == nil do return
			if drum.pitch >= 0 do pitch = f32(drum.pitch)
			if drum.choke > 0 {
				for &v in s.voices {
					if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) && v.choke == drum.choke do voice_cut(&v, 0.02)
				}
			}
		}
		v := trigger_track_note(s, track_idx, pitch, vel, i16(ev.d1), mp.id, u8(ch), &drum.timbre if drum != nil else nil)
		v.midi_slot = midi_player_slot(s, mp.id)
		if drum != nil {
			v.drum = true
			v.choke = drum.choke
		}
		c.sounded = true
	case .Note_Off:
		for &v in s.voices {
			if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) && v.midi_note == i16(ev.d1) {
				if v.drum {
					if !drum_decays(&v.timbre) do voice_release(&v)
				} else if c.pedal {
					v.sustained = true
				} else {
					voice_release(&v)
				}
			}
		}
	case .Program:
		pid := int(ev.d1)
		c.program = pid
		if c.drums do c.kit = pid
		if mp.held[ch] >= 0 do return
		if !drums && pid < len(s.timbres) && s.timbre_defined[pid] {
			tr.timbre = s.timbres[pid]
		}
	case .Pressure:
		c.pressure = f32(ev.d1) / 127.0
	case .CC:
		amount := f32(ev.d2) / 127.0
		switch ev.d1 {
		case 1: // Mod wheel -> vibrato depth
			c.mod = amount
		case 6, 38:
			midi_data_entry(c, ev.d2, ev.d1 == 38)
		case 7: // Volume
			c.volume = ev.d2
			midi_channel_gain(c)
		case 10: // Pan
			c.pan = clamp((f32(ev.d2) - 64) / 63, -1, 1)
			c.pan_set = true
		case 11: // Expression: a volume within the volume, for swells
			c.expression = ev.d2
			midi_channel_gain(c)
		case 64: // Sustain pedal
			down := ev.d2 >= 64
			if c.pedal && !down do midi_pedal_up(s, mp.id, ch)
			c.pedal = down
		case 71: // Resonance, 64 is the instrument's own
			c.reso = (f32(ev.d2) - 64) / 64 * 0.5
		case 74: // Brightness, 64 is the instrument's own: up to 3 octaves either way
			c.bright = math.pow(2, (f32(ev.d2) - 64) / 64 * 3)
		case 91: // Reverb send
			c.reverb = amount
		case 93: // Chorus send
			c.chorus = amount
		case 98, 99: // Parameters of one maker: what CC 6 sets then isn't ours
			c.rpn = 127
		case 100:
			c.rpn[1] = ev.d2
		case 101:
			c.rpn[0] = ev.d2
		case 120: // All sound off
			for &v in s.voices {
				if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) do voice_cut(&v, 0.01)
			}
		case 121: // Reset controllers; volume, pan, sends and program stay
			c.mod, c.pressure, c.wheel = 0, 0, 0
			c.rpn = 127
			c.expression = 127
			if c.pedal do midi_pedal_up(s, mp.id, ch)
			c.pedal = false
			midi_channel_gain(c)
			midi_channel_bend(c)
		case 123 ..= 127: // All notes off
			for &v in s.voices {
				if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) {
					v.sustained = false
					voice_release(&v)
				}
			}
		}
	case .Pitch_Bend:
		c.wheel = ev.val
		midi_channel_bend(c)
	case .Tempo:
	}
}

// Keeps a program on a channel, or gives it back to the clip (< 0)
@(private)
midi_player_hold :: proc(s: ^Synth, mp: ^Midi_Player, ch, program: int) {
	mp.held[ch] = program
	if mp.ch[ch].drums && len(s.kits) > 0 do return
	pid := program if program >= 0 else max(mp.ch[ch].program, 0)
	track := mp.ch_map[ch] if mp.ch_map[ch] >= 0 else mp.base_track + ch
	ensure_track(s, track)
	if pid < len(s.timbres) && s.timbre_defined[pid] do s.tracks[track].timbre = s.timbres[pid]
}

@(private="file")
midi_player_slot :: proc(s: ^Synth, id: int) -> int {
	for &mp, i in s.midi_players do if mp.id == id do return i
	return 0
}

@(private="file")
midi_pedal_up :: proc(s: ^Synth, player_id, ch: int) {
	for &v in s.voices {
		if v.active && v.midi_player == player_id && v.midi_ch == u8(ch) && v.sustained {
			v.sustained = false
			voice_release(&v)
		}
	}
}

// The shared chorus of what channels send with CC 93
@(private)
midi_chorus :: proc(s: ^Synth, send: f32) -> (l, r: f32) {
	if len(s.chorus.cho_buf[0]) == 0 {
		fx_node_init(&s.chorus, 0, default_fx_chorus(0.7, 3.0, 14.0, 0.1, 1.0))
	}
	s.chorus_left = RATE / 4 if send != 0 else s.chorus_left - 1
	l, r = send, send
	fx_node_apply(s, &s.chorus, &l, &r)
	return
}
