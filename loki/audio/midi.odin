// loki/audio/midi.odin: Standard MIDI File (SMF Format 0 & 1) parser, inline
// text MIDI snippet parser, programmatic clip builder, and sample-accurate
// polyphonic MIDI player routed through the 3-oscillator synth.
package loki_audio

import "base:runtime"
import "core:slice"
import "core:strconv"
import "core:strings"
import loki ".."

@(private)
Midi_Event_Kind :: enum u8 {
	Note_Off,
	Note_On,
	Program,
	CC,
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
	val:  f32, // Tempo: BPM; Pitch_Bend: semitones (-2..+2); Note_On: velocity 0..1
}

@(private)
Midi_Clip_Data :: struct {
	used:         bool,
	events:       [dynamic]Midi_Event,
	length_beats: f64,
	default_bpm:  f64,
	tracks:       int,
	ppq:          int,
}

@(private)
Midi_Player :: struct {
	id:           int,
	active:       bool,
	clip_id:      int,       // 1-based index into syn.midi_clips
	base_track:   int,
	ch_map:       [16]int,   // < 0 -> base_track + midi_ch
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
parse_smf_bytes :: proc(data: []u8) -> (clip: Midi_Clip_Data, err: string) {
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

	pos := 8 + hdr_len
	max_beat: f64 = 0
	saw_initial_tempo := false

	for t := 0; t < ntrks && pos + 8 <= len(data); t += 1 {
		if string(data[pos:pos + 4]) != "MTrk" {
			// Skip unknown chunk
			clen := int(be32(data, pos + 4))
			pos += 8 + max(clen, 0)
			continue
		}
		trk_len := int(be32(data, pos + 4))
		pos += 8
		end := min(pos + trk_len, len(data))

		tick: u64 = 0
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
						append(&clip.events, Midi_Event{beat = beat, kind = .Tempo, val = f32(bpm)})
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
			switch hi {
			case 0x80: // Note Off
				if pos + 2 > end do break
				note, vel := data[pos], data[pos + 1]
				pos += 2
				append(&clip.events, Midi_Event{beat = beat, kind = .Note_Off, ch = ch, d1 = note, d2 = vel})
				if beat > max_beat do max_beat = beat
			case 0x90: // Note On (vel 0 == Note Off)
				if pos + 2 > end do break
				note, vel := data[pos], data[pos + 1]
				pos += 2
				if vel == 0 {
					append(&clip.events, Midi_Event{beat = beat, kind = .Note_Off, ch = ch, d1 = note})
				} else {
					append(&clip.events, Midi_Event{beat = beat, kind = .Note_On, ch = ch, d1 = note, d2 = vel, val = f32(vel) / 127.0})
				}
				if beat > max_beat do max_beat = beat
			case 0xA0: // Polyphonic key pressure
				if pos + 2 > end do break
				pos += 2
			case 0xB0: // Control Change
				if pos + 2 > end do break
				cc, val := data[pos], data[pos + 1]
				pos += 2
				append(&clip.events, Midi_Event{beat = beat, kind = .CC, ch = ch, d1 = cc, d2 = val})
				if beat > max_beat do max_beat = beat
			case 0xC0: // Program Change
				if pos + 1 > end do break
				prog := data[pos]
				pos += 1
				append(&clip.events, Midi_Event{beat = beat, kind = .Program, ch = ch, d1 = prog})
			case 0xD0: // Channel Pressure
				if pos + 1 > end do break
				pos += 1
			case 0xE0: // Pitch Bend (14-bit, centered at 8192 -> -2..+2 semitones)
				if pos + 2 > end do break
				lsb, msb := data[pos], data[pos + 1]
				pos += 2
				raw14 := int(lsb) | (int(msb) << 7)
				semi := f32(raw14 - 8192) / 4096.0 // +/- 2 semitones
				append(&clip.events, Midi_Event{beat = beat, kind = .Pitch_Bend, ch = ch, val = semi})
			}
		}
		pos = end
	}

	sort_midi_events(&clip.events)
	clip.length_beats = max_beat if max_beat > 0 else 4.0
	return clip, ""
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
	slice.sort_by(events[:], proc(a, b: Midi_Event) -> bool {
		if a.beat != b.beat do return a.beat < b.beat
		return a.kind < b.kind // Note_Off (0) before Note_On (1) at identical beat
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
	delete(s.midi_clips[id - 1].events)
	s.midi_clips[id - 1] = {}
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
		layer_idx    = layer_idx,
	}
	for &m in mp.ch_map do m = -1
	for &slot in s.midi_players {
		if !slot.active {
			slot = mp
			return hid
		}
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

	// Fire all events due at or before current beat
	for mp.event_idx < len(clip.events) && clip.events[mp.event_idx].beat <= mp.beat {
		ev := clip.events[mp.event_idx]
		mp.event_idx += 1
		midi_dispatch_event(s, mp, ev)
	}

	eff_bpm := mp.bpm if mp.bpm > 0 else 120.0
	mp.beat += eff_bpm / (60.0 * RATE)

	if mp.beat >= clip.length_beats {
		if mp.loop && clip.length_beats > 0 {
			for mp.beat >= clip.length_beats do mp.beat -= clip.length_beats
			mp.event_idx = 0
			midi_player_release_voices(s, mp.id)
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

	switch ev.kind {
	case .Note_On:
		vel := ev.val * mp.volume
		if vel <= 0.0001 do return
		trigger_track_note(s, track_idx, f32(ev.d1), vel, i16(ev.d1), mp.id, u8(ch))
	case .Note_Off:
		for &v in s.voices {
			if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) && v.midi_note == i16(ev.d1) {
				if tr.sustain_pedal {
					v.sustained = true
				} else {
					voice_release(&v)
				}
			}
		}
	case .Program:
		pid := int(ev.d1)
		if pid >= 0 && pid < len(s.timbres) && s.timbre_defined[pid] {
			tr.timbre = s.timbres[pid]
		}
	case .CC:
		switch ev.d1 {
		case 1: // Mod wheel -> vibrato depth
			tr.mod_wheel = f32(ev.d2) / 127.0
		case 7: // Channel volume
			tr.volume = f32(ev.d2) / 127.0
			tr.vol_target = tr.volume
			tr.vol_rate = 0
		case 10: // Pan
			tr.pan = clamp((f32(ev.d2) / 63.5) - 1.0, -1.0, 1.0)
			tr.pan_set = true
		case 64: // Sustain pedal
			down := ev.d2 >= 64
			if tr.sustain_pedal && !down {
				for &v in s.voices {
					if v.active && v.track == track_idx && v.sustained {
						v.sustained = false
						voice_release(&v)
					}
				}
			}
			tr.sustain_pedal = down
		case 74: // Brightness / filter cutoff
			tr.cutoff_override = 120.0 + (f32(ev.d2) / 127.0) * 10000.0
		case 91: // Reverb send
			tr.reverb_send = f32(ev.d2) / 127.0
		case 120, 123: // All Sound Off / All Notes Off
			for &v in s.voices {
				if v.active && v.midi_player == mp.id && v.midi_ch == u8(ch) {
					v.sustained = false
					voice_release(&v)
				}
			}
		}
	case .Pitch_Bend:
		tr.pitch_bend = ev.val
	case .Tempo:
	}
}
