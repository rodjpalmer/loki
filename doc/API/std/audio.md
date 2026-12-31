# API — Standard Library Audio (`std:audio/*`)

Audio helper modules written in Loki, in [`std/audio`](../../../std/audio). See also: [Core (`std:*`)](core.md), [Life (`std:life/*`)](life.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md). The engine below: [`loki:audio`](../media/audio.md).

| Module | Description |
|---|---|
| [`std:audio/mixer`](#stdaudiomixer) | buses for music, ambience, effects, loud things and menus, and tracks with fixed numbers |
| [`std:audio/sfx`](#stdaudiosfx) | arcade sounds in one call: jump, laser, coin, explosion... |
| [`std:audio/score`](#stdaudioscore) | music written as text, for `loki:audio` |
| [`std:audio/gm`](#stdaudiogm) | the 128 instruments and the drum kits of General MIDI, for `.mid` files |
| [`std:audio/vis`](#stdaudiovis) | 17 theme-aware audio visualization plugins (spectrum, scope, mirror, radial, vectorscope, VU, waterfall, ridgeline, synthwave, analog VU, LED deck, starfield, kaleidoscope, polar wave, bouncing orbs, fireworks, constellation) and switcher rack |

## `std:audio/mixer`

```c
import "loki:audio";
import "std:audio/mixer";
```

Five buses and a few tracks of [`loki:audio`](../media/audio.md#buses) that always have the same numbers, so that modules and a game don't take each other's tracks. How to use it: [HOWTO — a mixer for a game](../../HOWTO/music-synth.md#a-mixer-for-a-game).

| Tracks | Constants | For |
|---|---|---|
| 0-4 | `MUSIC`, `AMBIENCE`, `SFX`, `LOUD`, `UI` | the buses. `MUSIC` and `AMBIENCE` make room for `LOUD`; `UI` is never pushed down or muffled |
| 5-7 | `WIND`, `RAIN`, `THUNDER` | the weather, on `AMBIENCE`. For thunder `MUSIC` steps back a little |
| 8-15 | `POOL`, `POOL_SIZE` of them | short sounds that overlap, on `SFX` |
| 16 and up | `FIRST` | your own: `const int TR_ENGINE = mixer.FIRST;` |

A bus is a track, so `audio.channel_volume`, `fade_track`, `mute_track`, `level` and `add_fx` work on it. Route a track of your own with `audio.route(TR_ENGINE, mixer.SFX)`; if you don't, it plays straight into the master.

| Signature | Notes |
|---|---|
| `void init(float duck = 1)` | first of all: makes the buses, with the tracks below `FIRST` as new. `duck`, 0 to 1: how much `MUSIC` and `AMBIENCE` make room |
| `void update(float dt)` | every frame, also in a pause: muffling comes and goes in a moment, not at once |
| `void send(int first, int count, int bus)` | routes several tracks that follow each other |
| `int play(audio.MidiClip clip, int first = -1, bool loop = false, float bpm = 0, float volume = 1, float fade_in = 0)` | as `audio.play_midi`, on your tracks from `first` on, which you have routed. -1: on 16 tracks of its own that play into `MUSIC`. Returns the player |
| `void muffle(int bus, float amount)` | as if from behind a wall or under water, 0 to 1. Not `UI` |
| `void set_indoors(float amount)` | 0 to 1: `AMBIENCE` is muffled and softer, `LOUD` a little |
| `void set_paused(bool on)` | `MUSIC` and `AMBIENCE` are muffled |
| `void set_listener(Vec3 pos, Vec3 forward)` | where the ears are, for `audio.fx_spatial`: the camera's eye and where it looks |

When several ask for a bus to be muffled, it is as muffled as the one that asks for most.

## `std:audio/sfx`

```c
import "std:audio/mixer";
import "std:audio/sfx";
```

The sounds of arcade games, from recipes instead of files. How to use it: [HOWTO — arcade sounds](../../HOWTO/arcade-sounds.md). Example: `examples/audio/sfx`. It plays through [`std:audio/mixer`](#stdaudiomixer), on its tracks `POOL + 2` to `POOL + 4`.

| Signature | Notes |
|---|---|
| `void init(int seed = 0)` | after `mixer.init()`: makes all sounds. `seed`: another set of them |
| `int play(Kind k, float volume = 1, float pan = 0, float semitones = 0)` | the voice, or -1 if it came too soon after the last |
| `int play_at(Kind k, Vec2 pos, camera2d.View view, float volume = 1)` | left or right by its place on the screen, softer outside; -1 if too far away |
| `Sound sound(Kind k, int seed = 0)`, `varied(Sound s, int seed, float much = 0.5)` | the recipe: 0 is the plain one, others are variations |
| `Sound plain(audio.Wave wave, float from, float to, float hold, float decay, float volume)` | to begin one of your own |
| `Clip clip(Sound s)` | works it out: some milliseconds |
| `Clip of(Kind k)`, `void use(Kind k, Sound s)` | the clip of a kind; another sound in its place |
| `float[] render(Sound s)`, `float length_of(Sound s)` | the samples, `RATE` (24000) a second; seconds |

`Kind`: `Jump`, `Land`, `Laser`, `Coin`, `Hit`, `Hurt`, `Explosion`, `Crumble`, `PowerUp`, `Heal`, `Blip`, `Confirm`, `Deny`, `Footstep`, `Whoosh`, `Lose`, `Win`.

`Clip`: `play(volume, pan, semitones)`, `play_at(pos, view, volume)`, `stop(float fade = 0.05)`, `free()`, `Sound sound`.

| `Sound`, a struct | Notes |
|---|---|
| `audio.Wave wave`, `float duty` | `Square`, `Saw`, `Triangle`, `Sine`, or `Off` for noise alone |
| `float from`, `to`, `bend` | Hz at the start and the end; `bend` below 1 gets there soon, above 1 late |
| `int[] notes`, `float step` | semitones above that, one after the other, and seconds for each |
| `float vibrato`, `vibrato_rate` | semitones, Hz |
| `float attack`, `hold`, `decay`, `punch` | seconds; louder at first |
| `float noise`, `thump` | 0 to 1: how much noise is in it, and a deep knock under it |
| `float bright`, `dull`, `thin` | a filter that goes from Hz to Hz; takes away what is below so many Hz |
| `float volume`, `int bus` | 0 to 1; `mixer.SFX`, `mixer.LOUD` or `mixer.UI` |
| `float vary`, `climb` | semitones: up or down by chance; higher each time if they come quickly |
| `float gap`, `int most` | seconds until it may start again, and how many are heard at once |

## `std:audio/score`

```c
import "loki:audio";
import "std:audio/score";
```

Writes drum patterns, chords and melodies into the [`MidiClip`s of `loki:audio`](../media/audio.md#standard-midi-mid--inline-midi-snippets), which `audio.play_midi` plays. How to make a tune of it: [HOWTO — a tune as text](../../HOWTO/music-synth.md#a-tune-as-text).

A **pattern** has one character for each step: `X` loud, `x` normal, `o` soft, anything else silence. A **plan** has one for every few bars: `x` where a part plays. `at` and `beats` are in beats from the start of the clip, and a step is a sixteenth (`0.25`) unless you say otherwise.

| Signature | Notes |
|---|---|
| `void hits(audio.MidiClip clip, int channel, int note, float at, string pattern, float loud = 1, float step = 0.25)` | one note wherever the pattern has a letter |
| `void stabs(audio.MidiClip clip, int channel, int[] notes, float at, string pattern, float loud = 0.8, float step = 0.25)` | a chord instead |
| `void chord(audio.MidiClip clip, int channel, int[] notes, float at, float beats, float loud = 0.7)` | several notes together, once |
| `void line(audio.MidiClip clip, int channel, int[] notes, float at, float step = 0.5, int shift = 0, float loud = 0.8)` | a melody, one number a step: a note, `0` for a rest, `1` to hold the note before it. `shift` in semitones |
| `void roll(audio.MidiClip clip, int channel, int note, float at, float beats, float loud = 0.85)` | quarters, then eighths, then sixteenths, louder and louder |
| `bool plays(string plan, int bar, int bars = 4)` | whether a part plays in this bar, with `bars` bars to a character; the plan goes round |
| `float loudness(string pattern, int step)` | `0..1`; the pattern goes round |

## `std:audio/gm`

```c
import "loki:audio";
import "std:audio/gm";
```

The instruments of General MIDI, so that any `.mid` file plays as it is meant to. They are recipes for the engines of `loki:audio`, without samples. `examples/audio/gm` is a board to hear each of them. How to use it: [HOWTO — playing a MIDI file](../../HOWTO/music-synth.md#playing-a-midi-file).

| Signature | Notes |
|---|---|
| `int play(audio.MidiClip clip, int first = 0, bool loop = false, float bpm = 0, float volume = 1, float fade_in = 0)` | plays a clip on the 16 tracks from `first` on, and returns the player of `audio.play_midi`. A channel that names no program is a piano |
| `void init()` | fills `audio.define(0..127)` and `audio.define_drum`; `play` does it by itself. Afterwards you can define some of them anew |
| `audio.Instrument program(int number)` | one of the 128, from 0, for `audio.set_instrument` or to change. All are about as loud |
| `Drum[] kit(int number)` | the drums of a kit: `Drum { int key; string name; audio.Instrument sound; int pitch; int choke; }`, keys 27 to 87 |
| `string name(int program)`, `drum_name(int key)` | `"Flute"`, `"Hand Clap"`; `""` for a key without a drum |
| `NAMES`, `Family` | the 128 names, and an enum of the 16 families: `gm.Family(program / 8)`, `gm.Family.descriptions` for their names |
| `KITS`, `KIT_NAMES` | the kits, by the program that picks them: `0` Standard, `8` Room, `16` Power, `24` Electronic, `25` Analog, `40` Brush, `48` Orchestra |

Many channels at once add up. If a full song is too loud for `audio.master`, turn the clip down with `volume`.

## `std:audio/vis`

```c
import "std:audio/vis";
import "loki:themes";

vis.Rack views = vis.rack();                    // master tap, 17 built-in visuals
views.add(MyVisualizer{});                      // any class matching Visualizer
// each frame:
views.update(dt, beat, channel_levels);
views.draw(x, y, w, h, themes.nord());
if (views.draw_dropdown(ctx)) { ... }           // optional loki:ui dropdown
```

Theme-aware audio visualization plugins and a switcher rack on top of `loki:audio`'s ring-buffer taps (`waveform`, `spectrum`, `peaks`). Only `draw()` calls SDL 2D primitives; `Sampler`, `Frame`, and `Rack` run headless too.

| Type / Function | Notes |
|---|---|
| `interface Visualizer` | `string name(); void update(Frame f); void draw(float x, float y, float w, float h, themes.Palette pal);` |
| `struct Frame` | `dt`, `time`, `beat`, `peak_l`, `peak_r`, `rms_l`, `rms_r`, `bass`, `mid`, `high`, `pulse`, `wave`, `wave_l`, `wave_r`, `bands`, `peaks`, `tracks` |
| `Sampler sampler(int track = -1, int band_count = 48, int wave_count = 256)` | builds a smoother with `Frame sample(float dt, float beat = -1.0, float[] track_levels = [])` |
| `Visualizer[] defaults()` | 17 built-in visuals: `Spectrum`, `Scope` (`"Oscilloscope"`), `Mirror` (`"Mirror Bars"`), `Radial`, `Vector` (`"Vectorscope"`), `Meters` (`"Channel & VU"`), `Waterfall`, `Ridgeline`, `Synthwave`, `AnalogVU` (`"Analog VU"`), `LedDeck` (`"LED Deck"`), `Starfield`, `Kaleidoscope`, `PolarWave` (`"Polar Wave"`), `BouncingOrbs` (`"Bouncing Orbs"`), `Fireworks`, `Constellation` |
| `Rack rack(int track = -1, string prefix = "vis")` | switcher pre-loaded with `defaults()`; `empty_rack(...)` starts empty |
| `Rack` methods | `add(v)`, `add_defaults()`, `current()`, `current_name()`, `select(name)`, `next()`, `update(dt, beat, track_levels)`, `draw(x, y, w, h, pal)`, `bool draw_dropdown(ctx)` |
