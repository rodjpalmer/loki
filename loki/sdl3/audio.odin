// sdl:audio - a small mixer on SDL3's audio device: every playing sound is
// an SDL_AudioStream bound to the device, and SDL mixes them. Looping, fades
// and recycling happen in audio_update(), which runs on every poll_event()
// and present().
package loki_sdl3

import "core:c"
import "core:c/libc"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"
import vorbis "vendor:stb/vorbis"

AUDIO_MODULE :: `
// sdl:audio - sound effects and music, mixed: any number of sounds at once,
// each with its own volume, pitch, pan and looping.
//
//     import "sdl:audio";
//     audio.Sound boom = try audio.load("boom.wav");
//     audio.play(boom);                                   // fire and forget
//     audio.Voice engine = audio.play_ex(hum, 0.5, 1.0, 0, true);   // looping
//     audio.set_pitch(engine, 1 + speed / 100);          // change it while it plays
//     audio.play_music(theme, 0.7, 2.0);                  // loops, fades in over 2s
//
// WAV and OGG Vorbis files. A Voice is one playing copy of a sound; once it
// ends its handle does nothing (playing() returns false), so it's always safe
// to keep.

class Sound { int id; float length; }   // length in seconds
class Voice { int id; int gen; }

extern bool  available();                        // false if there's no audio device
extern Sound! load(string path);                 // works without a device too
extern void  free(Sound s);

extern Voice play(Sound s);
extern Voice play_ex(Sound s, float volume, float pitch, float pan, bool loop);
                                                  // pan -1 left .. 0 centre .. 1 right
extern void  stop(Voice v);
extern void  fade_out(Voice v, float seconds);   // then stops
extern bool  playing(Voice v);
extern void  set_volume(Voice v, float volume);  // 0..1 (more amplifies)
extern void  set_pitch(Voice v, float pitch);    // 1 normal, 2 an octave up, 0.5 down
extern void  pause(Voice v);
extern void  resume(Voice v);
extern void  stop_all();
extern void  set_master_volume(float volume);

// one music track at a time: starting another crossfades
extern void  play_music(Sound s, float volume, float fade_in);
extern void  stop_music(float fade_out);
extern void  set_music_volume(float volume);
`

@(private)
Sound_Data :: struct {
	samples: [^]f32, // interleaved stereo f32 (allocated by SDL)
	bytes:   c.int,
	freq:    c.int,
	used:    bool,
}

@(private)
Voice_Data :: struct {
	stream:      ^SDL.AudioStream,
	sound:       int,       // sounds index + 1
	gen:         i64,
	loop:        bool,
	paused:      bool,
	volume:      f32,
	fade_rate:   f32,       // volume per second (negative: fading out)
	fade_to:     f32,
	stop_faded:  bool,      // stop when the fade reaches 0
	panned:      []f32,     // the sound with pan applied, or nil
}

@(private) MAX_VOICES :: 48
@(private) LOOP_AHEAD :: 0.25 // seconds of a looping sound kept queued

@(private)
Audio :: struct {
	device:       SDL.AudioDeviceID,
	spec:         SDL.AudioSpec,
	sounds:       [dynamic]Sound_Data,
	voices:       [MAX_VOICES]Voice_Data,
	next_gen:     i64,
	last_ticks:   u64,
	music:        int,      // voice index + 1
	simple:       map[int]int, // sound id -> voice index + 1 (play_sound)
	simple_gain:  map[int]f32,
}

@(private)
audio: Audio

@(private)
register_audio :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:audio", AUDIO_MODULE)

	bind_main(vm, "audio.available", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !state.sdl_ok do _ = init_sdl()
		return loki.bool_value(audio.device != 0)
	})
	bind_main(vm, "audio.load", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := sound_load(vm, a[0])
		if id == 0 do return load_failed(vm, a[0])
		s := &audio.sounds[id - 1]
		v := new_handle(vm, "audio.Sound", id)
		loki.struct_set(v, "length", loki.float_value(f64(s.bytes) / 8 / f64(s.freq)))
		return v
	})
	bind_main(vm, "audio.free", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sound_free(handle_id(a[0]))
		return {}
	})
	bind_main(vm, "audio.play", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return voice_handle(vm, play_checked(vm, a[0], 1, 1, 0, false))
	})
	bind_main(vm, "audio.play_ex", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return voice_handle(vm, play_checked(vm, a[0], num(a[1]), num(a[2]), num(a[3]), a[4].b))
	})
	bind_main(vm, "audio.stop", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil do voice_free(v)
		return {}
	})
	bind_main(vm, "audio.fade_out", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil do voice_fade(v, 0, num(a[1]), true)
		return {}
	})
	bind_main(vm, "audio.playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(voice_of(a[0]) != nil)
	})
	bind_main(vm, "audio.set_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil {
			v.volume = max(num(a[1]), 0)
			v.fade_rate = 0
			_ = SDL.SetAudioStreamGain(v.stream, v.volume)
		}
		return {}
	})
	bind_main(vm, "audio.set_pitch", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil do _ = SDL.SetAudioStreamFrequencyRatio(v.stream, clamp(num(a[1]), 0.01, 100))
		return {}
	})
	bind_main(vm, "audio.pause", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil && !v.paused {
			SDL.UnbindAudioStream(v.stream)
			v.paused = true
		}
		return {}
	})
	bind_main(vm, "audio.resume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := voice_of(a[0]); v != nil && v.paused {
			_ = SDL.BindAudioStream(audio.device, v.stream)
			v.paused = false
		}
		return {}
	})
	bind_main(vm, "audio.stop_all", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		for &v in audio.voices {
		if v.stream != nil do voice_free(&v)
	}
		return {}
	})
	bind_main(vm, "audio.set_master_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if audio.device != 0 do _ = SDL.SetAudioDeviceGain(audio.device, max(num(a[0]), 0))
		return {}
	})
	bind_main(vm, "audio.play_music", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if old := music_voice(); old != nil do voice_fade(old, 0, max(num(a[2]), 0.05), true)
		audio.music = 0
		volume := max(num(a[1]), 0)
		fade := num(a[2])
		i := play_checked(vm, a[0], 0 if fade > 0 else volume, 1, 0, true)
		if i < 0 do return {}
		audio.music = i + 1
		if fade > 0 do voice_fade(&audio.voices[i], volume, fade, false)
		return {}
	})
	bind_main(vm, "audio.stop_music", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := music_voice(); v != nil {
			if num(a[0]) > 0 {
				voice_fade(v, 0, num(a[0]), true)
			} else {
				voice_free(v)
			}
		}
		audio.music = 0
		return {}
	})
	bind_main(vm, "audio.set_music_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if v := music_voice(); v != nil {
			v.volume = max(num(a[0]), 0)
			v.fade_rate = 0
			_ = SDL.SetAudioStreamGain(v.stream, v.volume)
		}
		return {}
	})
}

// --- device -----------------------------------------------------------------------

@(private)
audio_init :: proc() {
	if audio.device != 0 do return
	if !SDL.InitSubSystem(SDL.INIT_AUDIO) do return // no audio is fine
	audio.device = SDL.OpenAudioDevice(SDL.AUDIO_DEVICE_DEFAULT_PLAYBACK, nil)
	if audio.device == 0 do return
	frames: c.int
	if !SDL.GetAudioDeviceFormat(audio.device, &audio.spec, &frames) {
		audio.spec = {format = .F32, channels = 2, freq = 48000}
	}
	audio.last_ticks = SDL.GetTicks()
}

@(private)
audio_shutdown :: proc() {
	for &v in audio.voices {
		if v.stream != nil do voice_free(&v)
	}
	for &s in audio.sounds {
		if s.used do SDL.free(s.samples)
	}
	delete(audio.sounds)
	delete(audio.simple)
	delete(audio.simple_gain)
	if audio.device != 0 do SDL.CloseAudioDevice(audio.device)
	audio = {}
}

// Loops, fades and recycling. Cheap when nothing is playing.
@(private)
audio_update :: proc() {
	if audio.device == 0 do return
	now := SDL.GetTicks()
	dt := f32(now - audio.last_ticks) / 1000
	audio.last_ticks = now
	for &v in audio.voices {
		if v.stream == nil || v.paused do continue
		if v.fade_rate != 0 {
			v.volume += v.fade_rate * dt
			if (v.fade_rate > 0 && v.volume >= v.fade_to) || (v.fade_rate < 0 && v.volume <= v.fade_to) {
				v.volume = v.fade_to
				v.fade_rate = 0
				if v.stop_faded && v.volume <= 0 {
					voice_free(&v)
					continue
				}
			}
			_ = SDL.SetAudioStreamGain(v.stream, v.volume)
		}
		s := &audio.sounds[v.sound - 1]
		if v.loop {
			ahead := c.int(LOOP_AHEAD * f32(s.freq)) * 8
			for SDL.GetAudioStreamQueued(v.stream) < ahead {
				if !put_sound(&v, s) do break
			}
		} else if SDL.GetAudioStreamQueued(v.stream) <= 0 {
			voice_free(&v)
		}
	}
}

// --- sounds -----------------------------------------------------------------------------

// Loads a WAV or OGG Vorbis file and converts it to stereo f32. Returns the id, or 0.
@(private)
sound_load :: proc(vm: ^loki.VM, path: loki.Value) -> int {
	if !state.sdl_ok do _ = init_sdl()
	src: SDL.AudioSpec
	out: [^]u8
	out_len: c.int

	if strings.has_suffix(strings.to_lower(loki.as_string(path), context.temp_allocator), ".ogg") {
		file := load_file(vm, path)
		if file == nil do return 0
		defer SDL.free(raw_data(file))
		_ = SDL.SetError("not an OGG Vorbis file")
		if len(file) > int(max(i32)) do return 0
		ch, rate: c.int
		pcm: [^]c.short
		frames := vorbis.decode_memory(raw_data(file), c.int(len(file)), &ch, &rate, &pcm)
		if frames <= 0 || pcm == nil do return 0
		defer libc.free(pcm)
		src = SDL.AudioSpec{format = .S16, channels = ch, freq = rate}
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = rate}
		in_bytes := frames * ch * size_of(c.short)
		if !SDL.ConvertAudioSamples(&src, ([^]u8)(pcm), in_bytes, &dst, &out, &out_len) do return 0
	} else {
		buf: [^]u8
		n: u32
		io := open_io(vm, loki.as_string(path))
		if io == nil || !SDL.LoadWAV_IO(io, true, &src, &buf, &n) do return 0
		defer SDL.free(buf)
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = src.freq}
		if !SDL.ConvertAudioSamples(&src, buf, c.int(n), &dst, &out, &out_len) do return 0
	}
	append(&audio.sounds, Sound_Data{samples = ([^]f32)(out), bytes = out_len, freq = src.freq, used = true})
	return len(audio.sounds)
}

@(private)
sound_valid :: proc(id: int) -> bool {
	return id >= 1 && id <= len(audio.sounds) && audio.sounds[id - 1].used
}

@(private)
sound_free :: proc(id: int) {
	if !sound_valid(id) do return
	for &v in audio.voices {
		if v.stream != nil && v.sound == id do voice_free(&v)
	}
	s := &audio.sounds[id - 1]
	SDL.free(s.samples)
	s^ = {}
}

// --- voices -------------------------------------------------------------------------------

// Starts a sound; returns the voice index, or -1.
@(private)
voice_play :: proc(id: int, volume, pitch, pan: f32, loop: bool) -> int {
	if audio.device == 0 || !sound_valid(id) do return -1
	slot := -1
	for v, i in audio.voices {
		if v.stream == nil {
			slot = i
			break
		}
	}
	if slot < 0 do return -1 // every voice busy: drop the sound
	s := &audio.sounds[id - 1]
	src := SDL.AudioSpec{format = .F32, channels = 2, freq = s.freq}
	stream := SDL.CreateAudioStream(&src, &audio.spec)
	if stream == nil do return -1
	v := &audio.voices[slot]
	audio.next_gen += 1
	v^ = Voice_Data{stream = stream, sound = id, gen = audio.next_gen, loop = loop, volume = max(volume, 0)}
	if pan != 0 {
		frames := int(s.bytes) / 8
		v.panned = make([]f32, frames * 2)
		lg := clamp(1 - pan, 0, 1)
		rg := clamp(1 + pan, 0, 1)
		for f in 0 ..< frames {
			v.panned[2 * f] = s.samples[2 * f] * lg
			v.panned[2 * f + 1] = s.samples[2 * f + 1] * rg
		}
	}
	_ = SDL.SetAudioStreamGain(stream, v.volume)
	_ = SDL.SetAudioStreamFrequencyRatio(stream, clamp(pitch, 0.01, 100))
	_ = put_sound(v, s)
	if !loop do _ = SDL.FlushAudioStream(stream) // nothing more is coming: play the tail
	if !SDL.BindAudioStream(audio.device, stream) {
		voice_free(v)
		return -1
	}
	return slot
}

@(private)
put_sound :: proc(v: ^Voice_Data, s: ^Sound_Data) -> bool {
	if s.bytes <= 0 do return false
	data: rawptr = rawptr(raw_data(v.panned)) if v.panned != nil else rawptr(s.samples)
	return SDL.PutAudioStreamData(v.stream, data, s.bytes)
}

@(private)
voice_free :: proc(v: ^Voice_Data) {
	if v.stream != nil do SDL.DestroyAudioStream(v.stream) // unbinds it
	delete(v.panned)
	v^ = {}
}

@(private)
voice_fade :: proc(v: ^Voice_Data, to, seconds: f32, stop: bool) {
	if seconds <= 0 {
		v.volume = to
		_ = SDL.SetAudioStreamGain(v.stream, to)
		if stop && to <= 0 do voice_free(v)
		return
	}
	v.fade_to = to
	v.fade_rate = (to - v.volume) / seconds
	v.stop_faded = stop
	if v.fade_rate == 0 && stop && to <= 0 do voice_free(v)
}

// A script Voice handle -> the voice, if it is still the same playing sound.
@(private)
voice_of :: proc(h: loki.Value) -> ^Voice_Data {
	i := field_i(h, "id") - 1
	if i < 0 || i >= MAX_VOICES do return nil
	v := &audio.voices[i]
	if v.stream == nil || v.gen != i64(field_i(h, "gen")) do return nil
	return v
}

@(private)
voice_handle :: proc(vm: ^loki.VM, i: int) -> loki.Value {
	h := loki.vm_new_struct(vm, "audio.Voice")
	if i >= 0 {
		loki.struct_set(h, "id", loki.int_value(i64(i + 1)))
		loki.struct_set(h, "gen", loki.int_value(audio.voices[i].gen))
	}
	return h
}

@(private)
play_checked :: proc(vm: ^loki.VM, sv: loki.Value, volume, pitch, pan: f32, loop: bool) -> int {
	id := handle_id(sv)
	if !sound_valid(id) {
		loki.vm_raise(vm, "invalid or freed sound")
		return -1
	}
	return voice_play(id, volume, pitch, pan, loop)
}

@(private)
music_voice :: proc() -> ^Voice_Data {
	if audio.music == 0 do return nil
	v := &audio.voices[audio.music - 1]
	return v if v.stream != nil else nil
}

// --- the global play_sound / stop_sound / sound_volume -------------------------------------

@(private)
sound_play_simple :: proc(id: int) {
	gain := audio.simple_gain[id] if id in audio.simple_gain else 1
	i := voice_play(id, gain, 1, 0, false)
	if i >= 0 do audio.simple[id] = i + 1
}

@(private)
simple_voice :: proc(id: int) -> ^Voice_Data {
	i, ok := audio.simple[id]
	if !ok do return nil
	v := &audio.voices[i - 1]
	return v if v.stream != nil && v.sound == id else nil
}

@(private)
sound_stop_simple :: proc(id: int) {
	if v := simple_voice(id); v != nil do voice_free(v)
	delete_key(&audio.simple, id)
}

@(private)
sound_set_simple_volume :: proc(id: int, gain: f32) {
	audio.simple_gain[id] = max(gain, 0)
	if v := simple_voice(id); v != nil {
		v.volume = max(gain, 0)
		_ = SDL.SetAudioStreamGain(v.stream, v.volume)
	}
}
