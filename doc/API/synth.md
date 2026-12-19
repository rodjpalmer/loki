# API — `loki:synth`

A synthesizer with 4 channels, played live or from patterns. Source of truth: [`loki/synth/synth.odin`](../../loki/synth/synth.odin).

How to use it: [HOWTO — music and synth](../HOWTO/music-synth.md).

```c
import "loki:synth";
```

Call these with the module's name in front: `synth.note(0, 60, 1.0)`. Channels are 0 to 3. Notes are MIDI numbers: 60 is C4, 69 is A4 (440 Hz). Times are in seconds, levels 0..1.

## Instruments

| Signature | Notes |
|---|---|
| `Instrument instrument(Wave w)` | a playable one to start from |
| `void set_instrument(int channel, Instrument i)` | what a channel sounds like |
| `void define(int id, Instrument i)` | gives an instrument a number, 0..31, for songs |

`Wave` is `Square`, `Saw`, `Triangle`, `Sine`, `Noise` or `Table`.

| `synth.Instrument` | Notes |
|---|---|
| `Wave wave` | |
| `float duty` | `Square`: 0.5 is square, 0.125 thin (0: 0.5) |
| `float attack`, `float decay` | seconds to full level, then to the sustain level |
| `float sustain` | level while the note is held |
| `float release` | seconds to silence after it |
| `float volume` | (0: 1) |
| `float pan` | -1 left, 1 right |
| `float vibrato_rate`, `float vibrato_depth` | Hz, semitones |
| `float cutoff`, `float resonance` | low-pass filter in Hz (0: no filter), and 0..1 |
| `float drive` | distortion, 0..1 |
| `float reverb` | how much goes to the reverb, 0..1 |
| `float[] table` | `Table`: one cycle of the waveform |

## Playing

| Signature | Notes |
|---|---|
| `void note(int channel, int note, float velocity)` | on the next tick |
| `void note_at(int tick, int channel, int note, float velocity)` | on a tick you choose: `synth.now() + 10` |
| `void release(int channel)`, `void release_at(int tick, int channel)` | lets the note go |
| `void slide(int channel, int note, float seconds)` | glides to a note |
| `void arpeggio(int channel, int a, int b)` | adds `a` and `b` semitones in turn, each tick. `0, 0`: off |
| `void vibrato(int channel, float rate, float depth)` | instead of the instrument's |
| `void drive(int channel, float amount)` | distortion, instead of the instrument's |
| `void channel_volume(int channel, float volume)`, `void channel_pan(int channel, float pan)` | |
| `float level(int channel)` | what it's putting out now, for meters |
| `int! note_number(string name)` | `"C4"`, `"F#3"`, `"Bb2"` as a MIDI number. `.Invalid` if it isn't a note |

## The Mix

| Signature | Notes |
|---|---|
| `void reverb(float room, float damping, float wet)` | |
| `void master(float volume, float drive)` | volume, and distortion on everything |
| `void stop_all()` | releases every channel and stops the song |

## Songs

A pattern is up to 128 rows. A row has a cell for each channel, separated by `|`: `"C-4 1 | . | E-4 2 40 a37 | off"`.

| In a cell | Notes |
|---|---|
| note | `C-4`, `C#4`, `Db4` or `C4`; `.` for nothing; `off` to release |
| instrument | 0..31. Left out: the channel's |
| volume | 0..64. Left out: 64 |
| `aXY` | arpeggio of X and Y semitones, in hex |

| Signature | Notes |
|---|---|
| `void! pattern(int id, string[] rows)` | sets pattern 0..63; `.Invalid` if a row can't be parsed |
| `void play_song(int[] order, int ticks_per_row, bool loop)` | plays patterns in this order |
| `void stop_song()` | |
| `void set_speed(int ticks_per_row)` | |
| `void set_bpm(float bpm, int rows_per_beat)` | sets the tick rate to match the speed |
| `bool song_playing()` | |
| `int song_position()`, `int song_row()` | index in the order, and the row |

## The Clock

| Signature | Notes |
|---|---|
| `void set_tick_rate(float hz)` | default 60. This is not the runner's `set_tick_rate` |
| `int now()` | ticks so far |
