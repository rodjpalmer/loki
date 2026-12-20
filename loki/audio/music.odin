// loki/audio/music.odin: Dynamic interactive game music handler:
// - Musical transport (BPM, beats, bars) running sample-accurately on the audio thread
// - Unlimited named vertical layers/stems (WAV/OGG loops + looping MIDI snippets)
// - Click-free vertical crossfades and beat/bar quantized horizontal transitions & stingers
package loki_audio

import "base:runtime"
import "core:math"
import "core:strings"

Quantize :: enum i32 {
	Immediate = 0,
	Beat      = 1,
	Bar       = 2,
}

@(private)
Layer_Kind :: enum u8 {
	Sample,
	Midi,
}

@(private)
Music_Layer :: struct {
	name:      string,
	kind:      Layer_Kind,
	source_id: int,  // 1-based sample_id or midi_clip_id
	track:     int,
	handle_id: int,  // active Sample_Voice.id or Midi_Player.id
	volume:    f32,  // target volume when active
	sync:      bool, // align phase with music transport on start
	enabled:   bool,
}

@(private)
Queued_Kind :: enum u8 {
	Sample_Stinger,
	Midi_Stinger,
	Transition,
}

@(private)
Queued_Action :: struct {
	target_beat:  f64,
	kind:         Queued_Kind,
	source_id:    int,
	track:        int,
	volume:       f32,
	fade:         f32,
	active_names: []string, // Transition: layer names to turn ON (others fade OFF)
}

@(private)
next_quantized_beat :: proc(s: ^Synth, q: Quantize) -> f64 {
	if !s.music_on || q == .Immediate do return s.music_beat
	bpb := f64(max(s.beats_per_bar, 1))
	switch q {
	case .Immediate:
		return s.music_beat
	case .Beat:
		nb := math.ceil(s.music_beat)
		if nb - s.music_beat < 1e-6 do nb += 1.0
		return nb
	case .Bar:
		cur_bar := math.floor(s.music_beat / bpb)
		nb := (cur_bar + 1.0) * bpb
		if nb - s.music_beat < 1e-6 do nb += bpb
		return nb
	}
	return s.music_beat
}

@(private)
find_layer :: proc(s: ^Synth, name: string) -> (int, ^Music_Layer) {
	for &l, i in s.layers {
		if l.name == name do return i, &l
	}
	return -1, nil
}

@(private)
start_layer_playback :: proc(s: ^Synth, idx: int, fade_in: f32) {
	l := &s.layers[idx]
	vol := l.volume if l.enabled else f32(0)
	switch l.kind {
	case .Sample:
		if sv := sample_voice_find(s, l.handle_id); sv != nil {
			set_sample_voice_fade(sv, vol, fade_in, false)
			return
		}
		hid := sample_voice_spawn(s, l.source_id, l.track, vol, 1.0, 0.0, true, fade_in, idx)
		l.handle_id = hid
		if l.sync && s.music_beat > 0 {
			if sv := sample_voice_find(s, hid); sv != nil && l.source_id >= 1 && l.source_id <= len(s.samples) {
				sd := &s.samples[l.source_id - 1]
				if sd.used && sd.frames > 0 {
					loop_end := sd.loop_end if (sd.loop_end > sd.loop_start && sd.loop_end <= sd.frames) else sd.frames
					span := f64(max(loop_end - sd.loop_start, 1))
					elapsed_frames := (s.music_beat * 60.0 / max(s.music_bpm, 1.0)) * RATE
					sv.pos = f64(sd.loop_start) + math.mod(elapsed_frames, span)
				}
			}
		}
	case .Midi:
		if mp := midi_player_find(s, l.handle_id); mp != nil {
			set_midi_player_fade(mp, vol, fade_in, false)
			return
		}
		hid := midi_player_spawn(s, l.source_id, l.track, true, s.music_bpm, vol, fade_in, idx)
		l.handle_id = hid
		if l.sync && s.music_beat > 0 {
			if mp := midi_player_find(s, hid); mp != nil && l.source_id >= 1 && l.source_id <= len(s.midi_clips) {
				clip := &s.midi_clips[l.source_id - 1]
				if clip.used && clip.length_beats > 0 {
					mp.beat = math.mod(s.music_beat, clip.length_beats)
					mp.event_idx = 0
					for mp.event_idx < len(clip.events) && clip.events[mp.event_idx].beat < mp.beat {
						mp.event_idx += 1
					}
				}
			}
		}
	}
}

@(private)
set_sample_voice_fade :: proc(sv: ^Sample_Voice, target, secs: f32, stop_when_zero: bool) {
	t := max(target, 0)
	sv.vol_target = t
	sv.stop_on_fade = stop_when_zero
	if secs <= 0.001 {
		sv.volume = t
		sv.vol_rate = 0
		if stop_when_zero && t <= 0.0001 do sv.active = false
	} else {
		sv.vol_rate = (t - sv.volume) / (secs * RATE)
	}
}

@(private)
set_midi_player_fade :: proc(mp: ^Midi_Player, target, secs: f32, stop_when_zero: bool) {
	t := max(target, 0)
	mp.vol_target = t
	mp.stop_on_fade = stop_when_zero
	if secs <= 0.001 {
		mp.volume = t
		mp.vol_rate = 0
		if stop_when_zero && t <= 0.0001 {
			mp.active = false
		}
	} else {
		mp.vol_rate = (t - mp.volume) / (secs * RATE)
	}
}

@(private)
apply_layer_volume :: proc(s: ^Synth, l: ^Music_Layer, target, fade_secs: f32, stop_when_zero := false) {
	switch l.kind {
	case .Sample:
		if sv := sample_voice_find(s, l.handle_id); sv != nil {
			set_sample_voice_fade(sv, target, fade_secs, stop_when_zero)
		}
	case .Midi:
		if mp := midi_player_find(s, l.handle_id); mp != nil {
			set_midi_player_fade(mp, target, fade_secs, stop_when_zero)
			if stop_when_zero && fade_secs <= 0.001 do midi_player_release_voices(s, mp.id)
		}
	}
}

@(private)
free_queued_action :: proc(act: ^Queued_Action) {
	for name in act.active_names do delete(name, runtime.heap_allocator())
	delete(act.active_names, runtime.heap_allocator())
	act.active_names = nil
}

@(private)
music_step :: proc(s: ^Synth) {
	if !s.music_on do return
	s.music_beat += max(s.music_bpm, 1.0) / (60.0 * RATE)

	if len(s.music_queue) == 0 do return
	kept := 0
	for i := 0; i < len(s.music_queue); i += 1 {
		act := s.music_queue[i]
		if act.target_beat > s.music_beat {
			s.music_queue[kept] = act
			kept += 1
			continue
		}
		switch act.kind {
		case .Sample_Stinger:
			_ = sample_voice_spawn(s, act.source_id, act.track, act.volume, 1.0, 0.0, false, 0.0)
		case .Midi_Stinger:
			_ = midi_player_spawn(s, act.source_id, act.track, false, s.music_bpm, act.volume, 0.0)
		case .Transition:
			for &l in s.layers {
				want := false
				for nm in act.active_names {
					if l.name == nm { want = true; break }
				}
				l.enabled = want
				apply_layer_volume(s, &l, l.volume if want else 0.0, act.fade, false)
			}
		}
		free_queued_action(&act)
	}
	resize(&s.music_queue, kept)
}

@(private)
music_clear :: proc(s: ^Synth) {
	for &l in s.layers {
		delete(l.name, runtime.heap_allocator())
	}
	clear(&s.layers)
	for &act in s.music_queue do free_queued_action(&act)
	clear(&s.music_queue)
	s.music_on = false
	s.music_beat = 0
}
