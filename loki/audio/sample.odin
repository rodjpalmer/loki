// loki/audio/sample.odin: WAV & OGG Vorbis wave sample/loop loader and
// sample-accurate audio-thread voice player with loop regions, pitch shifting,
// and smooth click-free volume fades.
package loki_audio

import "base:runtime"
import "core:c"
import "core:c/libc"
import "core:math"
import "core:strings"
import SDL "vendor:sdl3"
import vorbis "vendor:stb/vorbis"

@(private)
Sample_Data :: struct {
	used:       bool,
	data:       []f32, // interleaved stereo f32 at RATE (48000 Hz)
	frames:     int,
	src_rate:   int,
	loop_start: int,   // frame index (default 0)
	loop_end:   int,   // frame index (0 = full length)
}

@(private)
Sample_Voice :: struct {
	id:            int,
	active:        bool,
	sample_id:     int,  // 1-based index into syn.samples
	track:         int,  // track index for mixer routing
	pos:           f64,  // fractional frame position
	pitch:         f64,  // playback rate multiplier (1.0 = original pitch)
	volume:        f32,
	vol_target:    f32,
	vol_rate:      f32,  // per-sample volume delta
	stop_on_fade:  bool,
	pan:           f32,
	loop:          bool,
	layer_idx:     int,  // >= 0 if owned by a dynamic Music_Layer, else -1
}

// Decodes a WAV or OGG Vorbis file to stereo f32 at RATE (48 kHz).
@(private)
decode_sample_file :: proc(path: string) -> (data: []f32, frames, src_rate: int, ok: bool) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	src: SDL.AudioSpec
	out: [^]u8
	out_len: c.int

	if strings.has_suffix(strings.to_lower(path, context.temp_allocator), ".ogg") {
		ch, rate: c.int
		pcm: [^]c.short
		nframes := vorbis.decode_filename(cpath, &ch, &rate, &pcm)
		if nframes <= 0 || pcm == nil do return nil, 0, 0, false
		defer libc.free(pcm)
		src = SDL.AudioSpec{format = .S16, channels = ch, freq = rate}
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
		in_bytes := nframes * ch * size_of(c.short)
		if !SDL.ConvertAudioSamples(&src, ([^]u8)(pcm), in_bytes, &dst, &out, &out_len) do return nil, 0, 0, false
		src_rate = int(rate)
	} else {
		buf: [^]u8
		n: u32
		if !SDL.LoadWAV(cpath, &src, &buf, &n) do return nil, 0, 0, false
		defer SDL.free(buf)
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
		if !SDL.ConvertAudioSamples(&src, buf, c.int(n), &dst, &out, &out_len) do return nil, 0, 0, false
		src_rate = int(src.freq)
	}
	defer SDL.free(out)

	nfloats := int(out_len) / size_of(f32)
	if nfloats <= 0 do return nil, 0, 0, false
	copy_buf := make([]f32, nfloats, runtime.heap_allocator())
	copy(copy_buf, ([^]f32)(out)[:nfloats])
	return copy_buf, nfloats / 2, src_rate, true
}

// Decodes a WAV or OGG Vorbis byte buffer in memory to stereo f32 at RATE (48 kHz).
@(private)
decode_sample_bytes :: proc(raw: []u8, is_ogg: bool) -> (data: []f32, frames, src_rate: int, ok: bool) {
	if len(raw) == 0 do return nil, 0, 0, false
	src: SDL.AudioSpec
	out: [^]u8
	out_len: c.int

	auto_ogg := is_ogg || (len(raw) >= 4 && raw[0] == 'O' && raw[1] == 'g' && raw[2] == 'g' && raw[3] == 'S')
	if auto_ogg {
		ch, rate: c.int
		pcm: [^]c.short
		nframes := vorbis.decode_memory(raw_data(raw), c.int(len(raw)), &ch, &rate, &pcm)
		if nframes <= 0 || pcm == nil do return nil, 0, 0, false
		defer libc.free(pcm)
		src = SDL.AudioSpec{format = .S16, channels = ch, freq = rate}
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
		in_bytes := nframes * ch * size_of(c.short)
		if !SDL.ConvertAudioSamples(&src, ([^]u8)(pcm), in_bytes, &dst, &out, &out_len) do return nil, 0, 0, false
		src_rate = int(rate)
	} else {
		io := SDL.IOFromConstMem(raw_data(raw), uint(len(raw)))
		if io == nil do return nil, 0, 0, false
		buf: [^]u8
		n: u32
		if !SDL.LoadWAV_IO(io, true, &src, &buf, &n) do return nil, 0, 0, false
		defer SDL.free(buf)
		dst := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
		if !SDL.ConvertAudioSamples(&src, buf, c.int(n), &dst, &out, &out_len) do return nil, 0, 0, false
		src_rate = int(src.freq)
	}
	defer SDL.free(out)

	nfloats := int(out_len) / size_of(f32)
	if nfloats <= 0 do return nil, 0, 0, false
	copy_buf := make([]f32, nfloats, runtime.heap_allocator())
	copy(copy_buf, ([^]f32)(out)[:nfloats])
	return copy_buf, nfloats / 2, src_rate, true
}

// Converts mono or stereo f32 PCM at any sample_rate into stereo f32 at RATE (48 kHz).
@(private)
resample_pcm_to_stereo :: proc(pcm: []f32, channels, sample_rate: int) -> (data: []f32, frames: int) {
	ch := 2 if channels >= 2 else 1
	sr := sample_rate if sample_rate > 0 else RATE
	in_frames := len(pcm) / ch
	if in_frames <= 0 do return nil, 0

	out_frames := int(math.round(f64(in_frames) * f64(RATE) / f64(sr)))
	if out_frames <= 0 do out_frames = 1
	out := make([]f32, out_frames * 2, runtime.heap_allocator())
	ratio := f64(in_frames) / f64(out_frames)

	for i in 0 ..< out_frames {
		p := f64(i) * ratio
		i0 := int(p)
		if i0 >= in_frames do i0 = in_frames - 1
		i1 := min(i0 + 1, in_frames - 1)
		frac := f32(p - f64(i0))
		if ch == 1 {
			v := pcm[i0] * (1 - frac) + pcm[i1] * frac
			out[i * 2] = v
			out[i * 2 + 1] = v
		} else {
			out[i * 2]     = pcm[i0 * 2] * (1 - frac) + pcm[i1 * 2] * frac
			out[i * 2 + 1] = pcm[i0 * 2 + 1] * (1 - frac) + pcm[i1 * 2 + 1] * frac
		}
	}
	return out, out_frames
}

@(private)
sample_register :: proc(s: ^Synth, data: []f32, frames, src_rate: int) -> int {
	sd := Sample_Data{
		used       = true,
		data       = data,
		frames     = frames,
		src_rate   = src_rate,
		loop_start = 0,
		loop_end   = frames,
	}
	for &slot, i in s.samples {
		if !slot.used {
			slot = sd
			return i + 1
		}
	}
	append(&s.samples, sd)
	return len(s.samples)
}

@(private)
sample_free_id :: proc(s: ^Synth, id: int) {
	if id < 1 || id > len(s.samples) || !s.samples[id - 1].used do return
	for &sv in s.sample_voices {
		if sv.active && sv.sample_id == id do sv.active = false
	}
	delete(s.samples[id - 1].data, runtime.heap_allocator())
	s.samples[id - 1] = {}
}

@(private)
sample_voice_spawn :: proc(s: ^Synth, sample_id, track: int, vol, pitch, pan: f32, loop: bool, fade_in: f32, layer_idx := -1) -> int {
	if sample_id < 1 || sample_id > len(s.samples) || !s.samples[sample_id - 1].used do return 0
	ensure_track(s, track)
	s.next_handle_id += 1
	hid := s.next_handle_id
	sv := Sample_Voice{
		id         = hid,
		active     = true,
		sample_id  = sample_id,
		track      = track,
		pos        = 0,
		pitch      = clamp(f64(pitch if pitch > 0 else 1.0), 0.05, 16.0),
		volume     = 0 if fade_in > 0.001 else max(vol, 0),
		vol_target = max(vol, 0),
		vol_rate   = max(vol, 0) / (fade_in * RATE) if fade_in > 0.001 else 0,
		pan        = clamp(pan, -1, 1),
		loop       = loop,
		layer_idx  = layer_idx,
	}
	for &slot in s.sample_voices {
		if !slot.active {
			slot = sv
			return hid
		}
	}
	append(&s.sample_voices, sv)
	return hid
}

@(private)
sample_voice_find :: proc(s: ^Synth, hid: int) -> ^Sample_Voice {
	if hid <= 0 do return nil
	for &sv in s.sample_voices {
		if sv.active && sv.id == hid do return &sv
	}
	return nil
}

@(private)
sample_voice_render :: proc(s: ^Synth, sv: ^Sample_Voice) -> (l, r: f32) {
	if !sv.active do return 0, 0
	if sv.sample_id < 1 || sv.sample_id > len(s.samples) {
		sv.active = false
		return 0, 0
	}
	sd := &s.samples[sv.sample_id - 1]
	if !sd.used || sd.frames <= 0 {
		sv.active = false
		return 0, 0
	}

	// Step smooth volume fade
	if sv.vol_rate != 0 {
		sv.volume += sv.vol_rate
		if (sv.vol_rate > 0 && sv.volume >= sv.vol_target) ||
		   (sv.vol_rate < 0 && sv.volume <= sv.vol_target) {
			sv.volume = sv.vol_target
			sv.vol_rate = 0
			if sv.stop_on_fade && sv.volume <= 0.0001 {
				sv.active = false
				return 0, 0
			}
		}
	}

	loop_end := sd.loop_end if (sd.loop_end > sd.loop_start && sd.loop_end <= sd.frames) else sd.frames
	loop_start := clamp(sd.loop_start, 0, max(loop_end - 1, 0))

	i0 := int(sv.pos)
	if i0 >= sd.frames || (sv.loop && i0 >= loop_end) {
		if sv.loop && loop_end > loop_start {
			span := f64(loop_end - loop_start)
			for sv.pos >= f64(loop_end) do sv.pos -= span
			i0 = int(sv.pos)
		} else {
			sv.active = false
			return 0, 0
		}
	}
	i1 := i0 + 1
	if i1 >= (loop_end if sv.loop else sd.frames) {
		i1 = loop_start if sv.loop else (sd.frames - 1)
	}
	frac := f32(sv.pos - f64(i0))

	sl := sd.data[i0 * 2] * (1 - frac) + sd.data[i1 * 2] * frac
	sr := sd.data[i0 * 2 + 1] * (1 - frac) + sd.data[i1 * 2 + 1] * frac

	sv.pos += sv.pitch
	if sv.loop && sv.pos >= f64(loop_end) && loop_end > loop_start {
		span := f64(loop_end - loop_start)
		for sv.pos >= f64(loop_end) do sv.pos -= span
	} else if !sv.loop && sv.pos >= f64(sd.frames) {
		sv.active = false
	}

	gain := sv.volume
	if sv.pan != 0 {
		angle := (sv.pan + 1) * math.PI / 4
		l = sl * math.cos(angle) * 1.41421356 * gain
		r = sr * math.sin(angle) * 1.41421356 * gain
	} else {
		l = sl * gain
		r = sr * gain
	}
	return l, r
}
