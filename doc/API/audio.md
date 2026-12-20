# API — `loki:audio` (Dynamic Music Engine & 3-Oscillator Analog Synth)

A dynamic interactive music handler and polyphonic 3-oscillator analog synthesizer with **no fixed limits** on tracks, timbres, voices, samples, MIDI clips, layers, or patterns. Supports WAV/OGG wave samples & loops, Standard MIDI Files (`.mid` SMF Format 0 & 1), inline MIDI snippets, vertical dynamic music layers/stems, beat/bar quantized transitions & stingers, analog resonant filtering (4-pole 24 dB/oct ladder + 2-pole SVF), warm distortion, and stereo Freeverb reverb. Source of truth: [`loki/audio/`](../../loki/audio/audio.odin) (`dsp.odin`, `sample.odin`, `midi.odin`, `music.odin`, `audio.odin`).

How to use it: [HOWTO — music and synth](../HOWTO/music-audio.md).

```c
import "loki:audio";
```

Notes are MIDI numbers (`60` = C4, `69` = A4 / 440 Hz). Times are in seconds, levels `0..1`, pan `-1` (left) .. `1` (right). Track indices (`>= 0`) and timbre IDs (`>= 0`) grow dynamically without limit.

## 3-Oscillator Timbres & Tracks

| Signature | Notes |
|---|---|
| `Osc osc(Wave w, float level = 1.0, int semi = 0, float detune = 0.0, float duty = 0.5)` | Creates one oscillator spec (`Wave`: `Square`, `Saw`, `Triangle`, `Sine`, `Noise`, `Table`, `Off`) |
| `Instrument instrument(Wave w = .Saw)` | Playable starter timbre (configures `osc1`; `osc2`/`osc3` ready to enable) |
| `Instrument analog_timbre()` | Rich 3-oscillator preset (detuned dual saws + sub square + 4-pole resonant ladder filter + envelope sweep) |
| `void set_instrument(int track, Instrument i)` | Assigns a timbre to any track (`>= 0`, grows dynamically) |
| `void define(int id, Instrument i)` | Registers a timbre at any ID (`>= 0`) for MIDI Program Change & tracker songs |
| `int add_timbre(Instrument i)` | Appends a new timbre and returns its ID |
| `int add_track(Instrument i = null)` | Appends a new track and returns its track index |
| `int track_count()` | Number of active tracks |

| `audio.Instrument` | Notes |
|---|---|
| `Osc osc1`, `Osc osc2`, `Osc osc3` | Three independent oscillators (`wave`, `level`, `semi`, `detune` in cents, `duty`, `table`) |
| `Wave wave`, `float duty`, `float[] table` | Legacy single-oscillator shorthand (maps to `osc1`) |
| `float attack`, `decay`, `sustain`, `release` | Amp ADSR envelope |
| `FilterMode filter_mode` | `LowPass24` (4-pole nonlinear analog ladder), `LowPass12`, `BandPass`, `HighPass` |
| `float cutoff`, `float resonance` | Base cutoff in Hz (`0`: bypass) and analog resonance `0..1` |
| `float filter_env` | Filter ADSR sweep depth in Hz (positive or negative) |
| `float filter_attack`, `filter_decay`, `filter_sustain`, `filter_release` | Dedicated filter ADSR (`<= 0` / `< 0` inherits amp ADSR) |
| `float key_track` | Filter keyboard tracking around C4 (`0..1`) |
| `float drive`, `float reverb` | Warm asymmetric analog distortion (`0..1`) and stereo reverb send (`0..1`) |
| `float volume`, `float pan` | Timbre volume (`0` -> `1.0`) and pan (`-1..1`) |
| `float vibrato_rate`, `float vibrato_depth` | Hz and semitones |
| `bool mono` | `false`: polyphonic (default); `true`: monophonic/legato track voice |

## Live Playing & Per-Track Mixer

| Signature | Notes |
|---|---|
| `void note(int track, int note, float velocity = 0.85)` | Triggers a note on the next tick |
| `void note_at(int tick, int track, int note, float velocity = 0.85)` | Sample-accurate tick-scheduled note |
| `void release(int track)`, `void release_note(int track, int note)`, `void release_at(int tick, int track)` | Releases voices on a track (all or a specific MIDI note) |
| `void slide(int track, int note, float seconds)` | Portamento glide on active track voices |
| `void arpeggio(int track, int a, int b)` | Per-tick arpeggio `+a`, `+b` semitones (`0, 0`: off) |
| `void vibrato(int track, float rate, float depth)` | Per-track vibrato override |
| `void drive(int track, float amount)` | Per-track analog distortion override (`0..1`) |
| `void track_filter(int track, float cutoff, float resonance = -1.0)` | Live per-track filter cutoff & resonance override |
| `void track_reverb(int track, float send)` | Per-track reverb send override (`0..1`) |
| `void channel_volume(int track, float volume)` | Immediate track volume |
| `void fade_track(int track, float volume, float seconds)` | Smooth click-free track volume fade |
| `void channel_pan(int track, float pan)` | Track pan (`-1..1`) |
| `void mute_track(int track, bool muted)`, `void solo_track(int track, bool soloed)` | Mixer mute / solo |
| `float level(int track)` | Live peak output meter |
| `int! note_number(string name)` | `"C4"`, `"F#3"`, `"Bb2"` -> MIDI number (`.Invalid` on bad name) |

## Wave Samples & Loops (WAV / OGG Vorbis)

Samples decode to stereo `f32` at 48 kHz (zero extra DLLs) and route through the track mixer, drive, and reverb.

| Signature | Notes |
|---|---|
| `Sample! load_sample(string path)` | Loads a `.wav` or `.ogg` file |
| `Sample! load_sample_bytes(binary data, bool is_ogg = false)` | Loads WAV/OGG from memory (auto-detects `OggS` header) |
| `Sample sample_from_floats(float[] pcm, int channels = 1, int sample_rate = 48000)` | Creates a playable sample from procedural float PCM |
| `void set_loop_region(Sample s, float start_sec, float end_sec)` | Custom loop start/end points (intro + seamless body loop) |
| `void free_sample(Sample s)` | Stops voices using `s` and frees its buffer |
| `int play_sample(Sample s, int track = 0, float volume = 1.0, float pitch = 1.0, float pan = 0.0, bool loop = false, float fade_in = 0.0)` | Plays a sample or loop; returns a `voice_id` |
| `int play_sample_at(int tick, Sample s, int track = 0, float volume = 1.0, float pitch = 1.0, float pan = 0.0, bool loop = false)` | Tick-scheduled sample launch |
| `void stop_sample(int voice_id, float fade_out = 0.0)` | Stops (or fades out and stops) a sample voice |
| `void set_sample_volume(int voice_id, float volume, float fade = 0.0)` | Smooth live sample volume change |
| `void set_sample_pitch(int voice_id, float pitch)` | Live playback rate / pitch shift (`0.05..16.0`) |
| `bool sample_playing(int voice_id)` | True while the sample voice is active |

## Standard MIDI (`.mid`) & Inline MIDI Snippets

Plays polyphonic Standard MIDI Files (SMF Format 0 & 1, with Note On/Off, Program Change, Tempo Map, Pitch Bend, and CC 1/7/10/64/74/91) or concise text snippets directly through the 3-oscillator audio.

| Signature | Notes |
|---|---|
| `MidiClip! load_midi(string path)` | Loads a `.mid` file (SMF 0 & 1) |
| `MidiClip! load_midi_bytes(binary data)` | Parses SMF bytes from memory |
| `MidiClip! midi_snippet(string notation, float bpm = 120.0)` | Parses inline notation: `"C4:1/4 E4:1/4 (G4,B4,D5):1/2@0.9 r:1/4 C5:1"` (`a/b` = whole-note fraction so `1/4` = 1 beat, decimal = beats, `@vel` = `0..1` or `2..127`, `|` ignored) |
| `MidiClip midi_new(int ppq = 480, float bpm = 120.0)` | Creates an empty programmable MIDI clip |
| `void midi_add_note(MidiClip clip, int channel, int note, float start_beat, float duration_beats, float velocity = 0.85)` | Adds a note event |
| `void midi_add_cc(MidiClip clip, int channel, int cc, int value, float beat)` | Adds a MIDI CC event |
| `void midi_set_length(MidiClip clip, float beats)` | Sets loop/clip length in beats |
| `void free_midi(MidiClip clip)` | Releases clip and stops active players using it |
| `int play_midi(MidiClip clip, int base_track = 0, bool loop = false, float bpm = 0.0, float volume = 1.0, float fade_in = 0.0)` | Plays a MIDI clip (MIDI ch `c` -> `base_track + c`; `bpm = 0` uses clip tempo); returns `player_id` |
| `void midi_map_channel(int player_id, int midi_ch, int track)` | Remaps a MIDI channel (`0..15`) to any synth track |
| `void stop_midi(int player_id, float fade_out = 0.0)` | Stops (or fades out) a MIDI player |
| `void set_midi_volume(int player_id, float volume, float fade = 0.0)` | Live MIDI player volume / fade |
| `void set_midi_bpm(int player_id, float bpm)` | Live tempo override |
| `bool midi_playing(int player_id)`, `float midi_beat(int player_id)` | Status and current beat position |

## Dynamic Music Handler (Layers, Crossfades, Quantized Transitions & Stingers)

| Signature | Notes |
|---|---|
| `void set_music_bpm(float bpm, int beats_per_bar = 4)` | Sets global musical transport tempo and time signature |
| `float music_bpm()`, `float music_beat()`, `int music_bar()` | Live transport state |
| `void add_sample_layer(string name, Sample s, int track = -1, float volume = 1.0, bool enabled = true, bool sync = true)` | Adds a phase-synced looping WAV/OGG stem (`track = -1` auto-allocates a track) |
| `void add_midi_layer(string name, MidiClip clip, int base_track = -1, float volume = 1.0, bool enabled = true, bool sync = true)` | Adds a phase-synced looping MIDI stem |
| `void set_layer_volume(string name, float volume, float fade_seconds = 0.5)` | Smooth vertical stem level change |
| `void set_layer_state(string name, bool active, float fade_seconds = 0.5)` | Smoothly fades a named stem in or out |
| `void remove_layer(string name, float fade_seconds = 0.0)` | Removes a layer after optional fade-out |
| `void play_stinger(Sample s, Quantize q = .Beat, int track = -1, float volume = 1.0)` | Fires a one-shot sample stinger on `Immediate`, next `Beat`, or next `Bar` |
| `void play_midi_stinger(MidiClip clip, Quantize q = .Beat, int base_track = -1, float volume = 1.0)` | Fires a one-shot MIDI stinger quantized to the next beat or bar |
| `void transition_to(string[] active_layers, float fade_seconds = 1.0, Quantize q = .Bar)` | Schedules a quantized scene transition, smoothly fading listed layers in and others out |
| `void start_music(float fade_in = 0.0)`, `void stop_music(float fade_out = 0.0)`, `bool music_playing()` | Starts/stops all registered dynamic music layers in sample-exact sync |

## Master Mix, Clock, Offline Rendering & Tracker Songs

| Signature | Notes |
|---|---|
| `void reverb(float room, float damping, float wet)` | Shared stereo Freeverb (`0..1`) |
| `void master(float volume, float drive = 0.0)` | Master volume and analog saturation |
| `void stop_all()` | Stops song, dynamic music, samples, MIDI players, and releases all voices |
| `void set_tick_rate(float hz)`, `int now()` | Synth tick clock (default 60 Hz) |
| `void set_offline(bool on)`, `float[] render_offline(int frames)` | Deterministic stereo `f32` offline rendering (works without audio hardware) |
| `void! pattern(int id, string[] rows)` | Unlimited patterns, unlimited rows, unlimited `|`-separated channels (`note [inst] [vol] [aXY]`) |
| `void play_song(int[] order, int ticks_per_row, bool loop)`, `void stop_song()` | Tracker song playback |
| `void set_speed(int ticks_per_row)`, `void set_bpm(float bpm, int rows_per_beat)` | Tracker timing |
| `bool song_playing()`, `int song_position()`, `int song_row()` | Tracker transport queries |
