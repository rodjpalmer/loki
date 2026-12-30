# API — `loki:audio` (Dynamic Music Engine & Multi-Engine Physical/FM/Analog Synth)

A dynamic interactive music handler and polyphonic multi-engine synthesizer with **no fixed limits** on tracks, timbres, voices, samples, MIDI clips, layers, or patterns. Supports nine synthesis engines — **3-oscillator subtractive analog**, **4-operator FM (8 classic algorithms)**, **Karplus-Strong string & drum modeling**, **Modal physical percussion** (membranes, bars, plates, bells), **PhISEM stochastic particle percussion** (shakers, tambourines, chimes, rainstick), **dispersive metallic cymbals & hi-hats**, **motors** (combustion, electric, turbine, rotor), **weather, fire & water**, and **singing voices** — plus WAV/OGG wave samples & loops, Standard MIDI Files (`.mid` SMF Format 0 & 1), inline MIDI snippets, vertical dynamic music layers/stems, beat/bar quantized transitions & stingers, analog resonant filtering (4-pole 24 dB/oct ladder + 2-pole SVF), warm distortion, and stereo Freeverb reverb. Source of truth: [`loki/audio/`](../../../loki/audio/) (`dsp.odin`, `fm_ks.odin`, `percussion.odin`, `fx.odin`, `sample.odin`, `midi.odin`, `music.odin`, `synth.odin`).

How to use it: [HOWTO — music and synth](../../HOWTO/music-synth.md).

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
| `SynthMode mode` | `Analog` (3-osc subtractive, default), `FM` (4-op FM), `String` (Karplus-Strong), `Modal`, `Particle` (PhISEM), `Cymbal`, `Motor`, `Air`, `Voice`, `Pipe`, `Wavetable` or `Granular` |
| `Osc osc1`, `Osc osc2`, `Osc osc3` | Three independent oscillators (`wave`, `level`, `semi`, `detune` in cents, `duty`, `table`) |
| `Wave wave`, `float duty`, `float[] table` | Legacy single-oscillator shorthand (maps to `osc1`) |
| `int fm_algorithm` | 4-op FM routing topology (`0..7`, used when `mode == .FM`) |
| `FmOp op1`, `op2`, `op3`, `op4` | Four FM operators (`wave`, `ratio`, `detune`, `level`, `attack`, `decay`, `sustain`, `release`, `feedback`, `velocity_sens`) |
| `float ks_decay`, `ks_damping`, `ks_brightness`, `ks_pick_pos`, `ks_release_damp`, `ks_sustain_drive`, `ks_drum_blend` | Karplus-Strong physical string & drum-blend parameters (`mode == .String`) |
| `ModalBody modal_body`, `float modal_decay`, `modal_hardness`, `modal_damping`, `modal_strike_pos`, `modal_inharmonicity`, `modal_pitch_drop`, `modal_pitch_time`, `modal_snare`, `modal_release_damp` | 8-mode physical percussion parameters (`mode == .Modal`) |
| `ParticleKind particle_kind`, `float particle_decay`, `particle_density`, `particle_resonance`, `particle_brightness` | PhISEM stochastic particle parameters (`mode == .Particle`) |
| `float cymbal_decay`, `cymbal_tone`, `cymbal_shimmer`, `cymbal_choke` | Dispersive metallic cymbal & hi-hat parameters (`mode == .Cymbal`) |
| `MotorKind motor_kind`, `int motor_cylinders`, `float motor_idle`, `motor_redline`, `motor_rough`, `motor_exhaust` | Motor (`mode == .Motor`) |
| `AirKind air_kind`, `float air_density`, `air_tone`, `air_gust` | Weather, fire, water (`mode == .Air`) |
| `Vowel voice_vowel`, `float voice_size`, `voice_breath`, `voice_growl`, `voice_choir`, `voice_drift` | Singer (`mode == .Voice`) |
| `PipeKind pipe_kind`, `float pipe_breath`, `pipe_pressure`, `pipe_reed`, `pipe_damping` | Wind instrument (`mode == .Pipe`), each `0..1` |
| `WavetableBank wt_bank`, `float wt_pos`, `wt_env`, `wt_lfo_rate`, `wt_lfo_depth`, `int wt_unison`, `float wt_detune`, `wt_spread`, `int wt_custom_id` | Morphing table (`mode == .Wavetable`) |
| `Sample gran_sample`, `int gran_sample_id`, `float gran_pos`, `gran_speed`, `gran_size` (seconds), `gran_density` (grains a second), `gran_spray`, `gran_pitch_jitter`, `gran_spread` | Cloud of grains (`mode == .Granular`) |
| `float attack`, `hold`, `decay`, `sustain`, `release` | Amp ADSR envelope, with `hold` seconds at full level before the decay. `FM`, `String`, `Modal`, `Particle` and `Cymbal` die away by themselves and leave it out unless `amp_env` is set |
| `bool amp_env` | `true`: the amp ADSR shapes those five modes too, on top of their own fading and after the drive: a cymbal that swells, a drum cut short, a distorted string with a hard pick |
| `FilterMode filter_mode` | `LowPass24` (4-pole warm ladder), `LowPass12`, `BandPass`, `HighPass`, `Notch`, `Acid` (TB-303 coupled diode ladder), `MS20` (Sallen-Key with diode-clipped feedback), `LadderHot` (self-oscillating 4-pole ladder) |
| `float cutoff`, `float resonance` | Base cutoff in Hz (`0`: bypass) and resonance `0..1` (self-oscillates in `Acid` and `LadderHot`) |
| `float filter_drive` | Pre-filter input saturation / drive (`0..1`) |
| `float filter_env` | Filter ADSR sweep depth in Hz (positive or negative) |
| `float filter_attack`, `filter_decay`, `filter_sustain`, `filter_release` | Dedicated filter ADSR (`<= 0` / `< 0` inherits amp ADSR) |
| `float key_track` | Filter keyboard tracking around C4 (`0..1`) |
| `float velocity_filter` | How many octaves the cutoff rises from the softest note to the loudest; velocity `0.8` is as the instrument says |
| `bool exponential`, `float decay_track` | How envelopes move. `true`: fast at first, as a capacitor charges and a string dies away (the attack is at full level after its time, and 1% is left after that of a decay or release); `false`: in straight lines. `decay_track` (`0..1`): how much sooner high notes die away (`1`: twice as soon each octave) |
| `float drive`, `float reverb` | Warm asymmetric analog distortion (`0..1`) and stereo reverb send (`0..1`) |
| `float cabinet` | `0..1`: how much of a guitar amplifier is around `drive`: thinner lows and much more gain before it, a speaker behind it that cuts the fizz. `volume` then no longer changes the tone. Not in `Wavetable` and `Granular` |
| `float volume`, `float pan` | Timbre volume (`0` -> `1.0`) and pan (`-1..1`) |
| `float vibrato_rate`, `float vibrato_depth` | Hz and semitones |
| `bool mono` | `false`: polyphonic (default); `true`: monophonic/legato track voice |

## 4-Operator FM Synthesis (`SynthMode.FM`)

Phase-modulation FM engine modeled on classic DX21 / TX81Z / YM2612 synths. Each voice runs 4 independent operators (`op1..op4`) with its own waveform (`Sine`, `Triangle`, `Saw`, `Square`, `Off`), frequency ratio, cent detune, ADSR envelope, velocity sensitivity, and stabilized self-feedback. Output flows into the shared resonant filter, drive, pan, and reverb.

| Algorithm | Topology (`->` = modulates, `+` = summed carriers) | Typical Use |
|---|---|---|
| `0` | `4 -> 3 -> 2 -> 1` | Deep serial stacks, brass, distorted leads |
| `1` | `(4 + 3) -> 2 -> 1` | Punchy FM slap bass, gritty clavs |
| `2` | `(4 + (3 -> 2)) -> 1` | Swelling brass, rich pads |
| `3` | `((4 -> 3) + 2) -> 1` | Plucks, woody mallets, organs |
| `4` | `(4 -> 3) + (2 -> 1)` | Dual-pair electric pianos, bells, lush pads |
| `5` | `4 -> (3 + 2 + 1)` | Harmonic chords, metallic choirs |
| `6` | `(4 -> 3) + 2 + 1` | Mixed FM + additive organs / chimes |
| `7` | `4 + 3 + 2 + 1` | Pure 4-operator additive organ / drawbar |

| Signature | Notes |
|---|---|
| `FmOp fm_op(float ratio = 1.0, float level = 0.8, float attack = 0.005, float decay = 0.4, float sustain = 0.3, float release = 0.25, float detune = 0.0, float feedback = 0.0)` | Creates one FM operator spec (`.Sine`; set `op.wave` for TX81Z multi-wave FM). A bare `FmOp{}` starts as `.Square`, the first `Wave`, with every level at 0, so start from this |
| `Instrument fm_instrument(int algorithm = 4)` | Playable 4-op FM starter instrument (`mode == .FM`) |
| `Instrument fm_epiano()` | Classic DX Rhodes electric piano (Algorithm 4) |
| `Instrument fm_bass()` | Punchy YM2612 / DX slap FM bass (Algorithm 1) |
| `Instrument fm_bell()` | Shimmering metallic tubular bell (Algorithm 4) |
| `Instrument fm_brass()` | Swelling 4-op FM synth brass (Algorithm 2) |

## Karplus-Strong String Modeling (`SynthMode.String`)

Extended Karplus-Strong waveguide synthesis with Jaffe-Smith fractional delay interpolation for accurate tuning across the keyboard, pluck-position comb filtering, pitch-compensated decay, finger-lift release muting, and optional continuous bow/e-bow sustain excitation. Delay lines are pooled internally with zero per-note heap allocations.

| Field | Range / Default | Notes |
|---|---|---|
| `ks_decay` | `0.85..0.9998` (`0.996`) | Feedback gain at C4 (auto pitch-compensated across octaves) |
| `ks_damping` | `0..1` (`0.35`) | Loop low-pass damping (higher = warmer / nylon; lower = bright steel) |
| `ks_brightness` | `0..1` (`0.75`) | Initial pluck burst low-pass brightness (`0`: dullest). The defaults are those of `string_instrument()`; a bare `Instrument{ .mode = .String }` gets them for decay, brightness and pick position |
| `ks_pick_pos` | `0.04..0.50` (`0.22`) | Pluck location along the string (`0.5` = warm middle, `0.08` = sharp near bridge) |
| `ks_release_damp` | `0..1` (`0.65`) | Extra damping applied on `release()` / note-off (finger muting) |
| `ks_sustain_drive` | `0..1` (`0.0`) | Continuous gentle noise excitation while held (bowed / e-bow string pad) |
| `ks_drum_blend` | `0..1` (`0.0`) | Karplus-Strong 1983 drum mode: probabilistic loop sign-flip (`0` = string, `1` = snare/drumhead) |

| Signature | Notes |
|---|---|
| `Instrument string_instrument(float decay = 0.996, float damping = 0.35, float brightness = 0.75, float pick_pos = 0.22)` | Custom Karplus-Strong plucked string (`mode == .String`) |
| `Instrument ks_guitar()` | Steel-string acoustic guitar |
| `Instrument ks_nylon()` | Warm classical nylon guitar / lute |
| `Instrument ks_harp()` | Concert harp with long shimmering ring |
| `Instrument ks_bass()` | Fingerstyle plucked bass guitar |
| `Instrument ks_koto()` | Crisp near-bridge koto / harpsichord |
| `Instrument ks_snare()` | Karplus-Strong drum-blend snare / hand drum |
| `Instrument ks_tabla()` | Karplus-Strong damped pitched tabla / hand drum |

## Physical Percussion: Modal, PhISEM Particles & Metallic Cymbals

### Modal Synthesis (`SynthMode.Modal`)
8-mode coupled-form damped resonator bank supporting `ModalBody.Membrane` (circular drumhead Bessel zeros), `ModalBody.Bar` (Euler–Bernoulli mallet bar), `ModalBody.Plate` (metallic plate), and `ModalBody.Bell` (bronze bell partials), with mallet hardness shaping, strike-position mode weighting, tension pitch-drop, snare-wire rattle, and hand-mute release damping. The mallet leaves small, high bodies sooner, so a note is as loud over the whole keyboard, and at every hit; only its overtones vary.

| Signature | Notes |
|---|---|
| `Instrument modal_instrument(ModalBody body = .Membrane, float decay = 0.45, float hardness = 0.65, float damping = 0.45)` | Custom 8-mode physical percussion instrument |
| `Instrument modal_kick()`, `modal_snare()`, `modal_tom()`, `modal_timpani()`, `modal_conga()` | Physical membrane drums (kick, wire-rattled snare, rack/floor tom, kettledrum, conga) |
| `Instrument modal_marimba()`, `modal_vibraphone()`, `modal_woodblock()` | Euler–Bernoulli mallet bars & wooden blocks |
| `Instrument modal_cowbell()`, `modal_bell()` | Struck metallic plate cowbell & deep bronze bell / gong |

### PhISEM Stochastic Particle Modeling (`SynthMode.Particle`)
Models granular percussion as Poisson-distributed particle collisions exciting resonant shell/jingle filters (`ParticleKind`: `Shaker`, `Tambourine`, `Cabasa`, `Chimes`, `Rainstick`).

| Signature | Notes |
|---|---|
| `Instrument particle_instrument(ParticleKind kind = .Shaker, float decay = 0.22, float density = 0.35, float resonance = 0.72)` | Custom PhISEM granular percussion |
| `Instrument phisem_maraca()`, `phisem_tambourine()`, `phisem_cabasa()`, `phisem_chimes()`, `phisem_rainstick()` | Dry bean maraca, jingle tambourine, metal-bead cabasa, pitched wind chimes, and rainstick |

### Dispersive Metallic Cymbals & Hi-Hats (`SynthMode.Cymbal`)
6-oscillator inharmonic bronze partial cluster + sizzle noise + 4-stage prime-length allpass dispersion + bronze body & sizzle shaping with clean foot-choke on `release()`.

| Signature | Notes |
|---|---|
| `Instrument cymbal_instrument(float decay = 0.45, float tone = 0.65, float shimmer = 0.55)` | Custom metallic cymbal / hi-hat |
| `Instrument cymbal_hihat_closed()`, `cymbal_hihat_open()`, `cymbal_ride()`, `cymbal_crash()` | Tight closed hat, pedal-chokeable open hat, glassy ride, and blooming crash |

## Motors, Weather & Voices

These sound for as long as something runs, blows or sings: from `note` until `release`. Meanwhile they follow their track, so a game only says how fast and how hard. `examples/audio/synth/living.loki` plays them all.

| Signature | Notes |
|---|---|
| `void throttle(int track, float speed, float load = 0.5, float seconds = 0.1)` | `Motor`: `speed` from idle (`0`) to the red line (`1`; up to `1.5`), and `load`, how hard it works: louder and rougher, or with `0` a closed throttle, which crackles at speed. `Air`: `speed` is the strength (`0` is silent) and `load` brightens it. Glides there in `seconds`; the track keeps it for later notes (at first `0.4`, `0.5`) |
| `void vowel(int track, Vowel v, float seconds = 0.1)` | `Voice`: moves the mouth to another vowel (`Ah`, `Eh`, `Ee`, `Oh`, `Oo`, `Mm`), until the track gets a new instrument |

### Motors (`SynthMode.Motor`)

One voice a track. Note `60` is the motor as described; other notes are the same motor smaller (higher) or bigger.

| Signature | Notes |
|---|---|
| `Instrument motor_instrument(MotorKind kind = .Combustion, int cylinders = 4, float idle = 900, float redline = 7000, float rough = 0.3, float exhaust = 0.5)` | `cylinders` are blades for `Turbine` and `Rotor`, and poles for `Electric` (`1..16`). `idle` and `redline` in revs per minute. `rough`: how unevenly it fires. `exhaust`: muffled `0` .. open pipe `1`, or how bright the others are |
| `Instrument motor_car()`, `motor_truck()`, `motor_bike()` | Combustion: every cylinder's pulse, through an exhaust pipe |
| `Instrument motor_electric()`, `motor_jet()` | Whine of a tram or hovercar; a turbine |
| `Instrument motor_propeller()`, `motor_helicopter()` | Blades that pass by |

### Weather, Fire & Water (`SynthMode.Air`)

One voice a track. The note raises or lowers it all.

| Signature | Notes |
|---|---|
| `Instrument air_instrument(AirKind kind = .Wind, float density = 0.5, float tone = 0.5, float gust = 0.4)` | `AirKind`: `Wind`, `Rain`, `Fire`, `Stream`, `Steam`, `Surf`. `density`: drops, crackles or bubbles. `gust`: how much it comes and goes |
| `Instrument air_wind()`, `air_rain()`, `air_fire()`, `air_stream()`, `air_steam()`, `air_surf()` | Ready to use |

### Voices (`SynthMode.Voice`)

A pulse from the vocal cords, and breath, through the five formants of a vowel. It sings vowels, not words.

| Signature | Notes |
|---|---|
| `Instrument voice_instrument(Vowel vowel = .Ah, float size = 1, float breath = 0.15, float growl = 0, float choir = 0, float drift = 0.4)` | `size`: `0.4` a child .. `1` a man .. `2.5` a giant. `growl`: rough, with an octave below. `choir`: up to four singers for each note. `drift`: how much the pitch wanders (`0`: a robot) |
| `Instrument voice_choir()`, `voice_solo()`, `voice_robot()`, `voice_monster()` | Ready to use; `voice_solo` has one voice a track |

## Blown Pipes, Morphing Wavetables & Granular Clouds

### Physical Blown Pipe, Reed & Brass (`SynthMode.Pipe`)
Waveguide wind instruments (`PipeKind`: `Flute`, `Clarinet`, `Sax`, `Brass`, `Ocarina`) driven by the amp ADSR breath pressure envelope, with embouchure jet, single-reed, and lip-oscillator nonlinearities. They stay in tune whatever the settings, within about 20 cents.

| Signature | Notes |
|---|---|
| `Instrument pipe_instrument(PipeKind kind = .Flute, float breath = 0.20, float pressure = 0.72, float reed = 0.50, float damping = 0.35)` | Custom blown pipe / reed / brass waveguide |
| `Instrument pipe_flute()`, `pipe_clarinet()`, `pipe_sax()`, `pipe_brass()`, `pipe_ocarina()` | Concert flute, cylindrical reed clarinet, conical sax, horn/trumpet brass, and hollow ocarina |

### 2D Morphing Wavetable + Stereo Unison (`SynthMode.Wavetable`)
6 built-in 16-frame procedural banks (`WavetableBank`: `Analog`, `Glass`, `Acid`, `Vocal`, `Metallic`, `Organ`, `Custom`) with envelope & LFO frame morphing (`wt_pos`, `wt_env`, `wt_lfo_rate`, `wt_lfo_depth`) and true stereo detuned unison (`wt_unison` `1..7`, `wt_detune`, `wt_spread`).

| Signature | Notes |
|---|---|
| `Instrument wavetable_instrument(WavetableBank bank = .Analog, float pos = 0.35, int unison = 1, float detune = 12.0, float spread = 0.7)` | Custom morphing wavetable instrument |
| `Instrument wt_supersaw()`, `wt_pad()`, `wt_bass()`, `wt_glass()`, `wt_organ()` | 7-voice supersaw, 5-voice glass pad, acid morph bass, PPG metallic pluck, drawbar organ |
| `int add_wavetable_bank(float[] frames)` | Registers `N * 256` custom wavetable floats and returns a `wt_custom_id` for `WavetableBank.Custom` |

### Granular Sample Cloud Synth (`SynthMode.Granular`)
Up to 16 overlapping Hann-windowed stereo grains per voice over any loaded `audio.Sample`, pitch-tracked across the MIDI keyboard relative to C4 (`60`), with independent scan speed (`gran_speed = 0` freezes into an infinite drone).

| Signature | Notes |
|---|---|
| `Instrument granular_instrument(Sample s, float pos = 0.2, float speed = 0.25, float grain_size = 0.09, float density = 18.0)` | Custom granular cloud over `s` (`gran_spray`, `gran_pitch_jitter`, `gran_spread`) |
| `Instrument gran_cloud(Sample s)`, `gran_freeze(Sample s)` | Evolving stereo sample cloud & frozen infinite ethereal drone |

## Live Playing & Per-Track Mixer

| Signature | Notes |
|---|---|
| `void note(int track, int note, float velocity = 0.85)` | Triggers a note on the next tick. Right after it, `release`, `release_note` and `slide` wait for that note |
| `void note_at(int tick, int track, int note, float velocity = 0.85)` | Sample-accurate tick-scheduled note |
| `void release(int track)`, `void release_note(int track, int note)`, `void release_at(int tick, int track)` | Releases voices on a track (all or a specific MIDI note). A note released before it began still sounds: it reaches its peak, and then dies away |
| `void slide(int track, int note, float seconds)` | Portamento glide on active track voices |
| `void arpeggio(int track, int a, int b)` | Per-tick arpeggio `+a`, `+b` semitones (`0, 0`: off) |
| `void vibrato(int track, float rate, float depth)` | Per-track vibrato override |
| `void drive(int track, float amount)` | Per-track analog distortion override (`0..1`) |
| `void track_filter(int track, float cutoff, float resonance = -1.0)` | Live per-track filter cutoff & resonance override |
| `void track_reverb(int track, float send)` | Per-track reverb send override (`0..1`; negative: the instrument's own again) |
| `void channel_volume(int track, float volume)` | Immediate track volume |
| `void fade_track(int track, float volume, float seconds)` | Smooth click-free track volume fade |
| `void channel_pan(int track, float pan)` | Track pan (`-1..1`) |
| `void mute_track(int track, bool muted)`, `void solo_track(int track, bool soloed)` | Mixer mute / solo |
| `float level(int track)` | Live peak output meter |
| `int! note_number(string name)` | `"C4"`, `"F#3"`, `"Bb2"` -> MIDI number (`.Invalid` on bad name) |

## Buses

[`std:audio/mixer`](../std/audio.md#stdaudiomixer) has the usual ones ready made: music, ambience, effects, loud things and menus.

A bus is a track that others play into. Whatever a track can do, it does for all of them: `channel_volume`, `fade_track`, `mute_track`, `solo_track`, `channel_pan`, `level`, `add_fx`, and being a `sidechain_track`. Their reverb goes with them, so a bus that is turned down or ducked leaves no reverb behind. A bus can play into another one.

| Signature | Notes |
|---|---|
| `int add_bus(int[] tracks)` | Appends a track, lets `tracks` play into it, and returns its index. Tracks that you number yourself should come first: the new index is `track_count()` |
| `void route(int track, int bus = -1)` | Lets `track` play into `bus`, any other track, or straight into the master (`-1`). Going round in a circle is an error |

## Per-Track & Master Stereo FX Rack

Every track (`>= 0`) and the master bus (`track = -1`, or `add_master_fx`) owns an ordered, unlimited insert chain processed after per-track voice/sample summing. Heavy FX buffers (delay, chorus, reverb) are allocated lazily only when attached and freed on remove/clear. The shared reverb (`Instrument.reverb`, `track_reverb`) hears a track after its effects.

| Signature | Notes |
|---|---|
| `int add_fx(int track, Fx fx)` | Appends an FX to `track` (`>= 0`) or master (`-1`); returns its `fx_id` |
| `void set_fx(int track, int fx_id, Fx fx)` | Updates FX parameters live without resetting delay/reverb/filter state |
| `void bypass_fx(int track, int fx_id, bool bypassed)` | Fades an FX slot out or in, over 10 ms. Once bypassed it forgets what it heard: no old echo when it comes back |
| `void remove_fx(int track, int fx_id)` | Removes one FX slot and frees its buffers |
| `void clear_fx(int track)` | Clears all FX on `track` (or `-1` for master) |
| `int fx_count(int track)` | Number of active FX slots on `track` (or `-1` for master) |
| `int add_master_fx(Fx fx)`, `void clear_master_fx()` | Readable shorthands for master bus FX (`track = -1`) |

| Constructor (`FxType`) | Key Parameters & Behavior |
|---|---|
| `Fx fx_drive(float drive = 0.4, DriveMode mode = .Tube, float tone = 0.7, float mix = 1.0)` | Saturation & distortion (`DriveMode`: `Tube`, `HardClip`, `Fuzz`, `Foldback`) + post-drive lowpass `tone` |
| `Fx fx_eq(float low_db = 0, float mid_db = 0, float high_db = 0, float low_freq = 120, float mid_freq = 1000, float high_freq = 6000, float mid_q = 1.0)` | 3-band stereo EQ (low shelf, peaking mid bell, high shelf; `-24..+24 dB`) |
| `Fx fx_comp(float threshold_db = -14, float ratio = 4, float attack = 0.01, float release = 0.12, float makeup_db = 0, int sidechain_track = -1, float mix = 1.0)` | Soft-knee stereo compressor / limiter; set `sidechain_track >= 0` to duck off another track (even if muted!) |
| `Fx fx_crush(float bits = 8, float downsample = 4, float mix = 1.0)` | Bitcrusher (`1..24` bits) & fractional sample-rate reducer (`1..64`) |
| `Fx fx_tremolo(float rate = 4.5, float depth = 0.7, float stereo_phase = 0.0, float mix = 1.0)` | Tremolo, stereo auto-pan (`stereo_phase = 0.5`), or audio-rate ring modulator (`rate > 25` Hz) |
| `Fx fx_phaser(float rate = 0.6, float depth = 0.75, float feedback = 0.5, float base_freq = 400, int stages = 4, float mix = 0.5)` | 2–6 stage stereo quadrature allpass phaser |
| `Fx fx_filter(FilterMode mode = .LowPass12, float cutoff = 1200, float resonance = 0.45, float lfo_rate = 0, float lfo_depth = 0, float env_depth = 0, float mix = 1.0, float filter_drive = 0.0)` | Track stereo filter across all 8 `FilterMode`s (`LowPass24`, `LowPass12`, `BandPass`, `HighPass`, `Notch`, `Acid`, `MS20`, `LadderHot`) with LFO, envelope auto-wah (`env_depth` in octaves), and pre-filter `filter_drive` |
| `Fx fx_width(float width = 1.3, float mono_below_hz = 120, float mix = 1.0)` | Mid/Side stereo widener (`0` = mono, `1` = stereo, `2.5` = wide) + mono-below-Hz bass tightening |
| `Fx fx_delay(float time_l = 0.375, float time_r = 0.375, float feedback = 0.45, float damping = 0.35, bool ping_pong = false, bool tempo_sync = false, float mix = 0.30)` | Stereo or ping-pong damped tape delay (up to 2 s; `tempo_sync = true` reads `time_l`/`time_r` in beats via `music_bpm()`) |
| `Fx fx_chorus(float rate = 0.8, float depth_ms = 3.5, float base_ms = 12.0, float feedback = 0.15, float mix = 0.45)` | Quadrature stereo chorus (`fx_flanger(...)` preset uses shorter delay + higher feedback) |
| `Fx fx_flanger(float rate = 0.35, float depth_ms = 2.0, float base_ms = 2.5, float feedback = 0.65, float mix = 0.50)` | Metallic jet stereo flanger |
| `Fx fx_reverb(float room = 0.72, float damping = 0.40, float wet = 0.32, float pre_delay = 0.015, float low_cut = 120.0)` | Lazy-allocated per-track stereo Freeverb with pre-delay and input low-cut highpass |
| `Fx fx_spatial(float x = 0, float y = 0, float z = 0, float ref_dist = 2, float max_dist = 40, float rolloff = 1, float doppler = 0)` | 3D spatializer: distance roll-off, air-absorption lowpass, rear head-shadow, ITD far-ear delay, and Doppler shift. Update live via `set_listener(...)` & `set_spatial_pos(track, fx_id, x, y, z)` |
| `Fx fx_pitch(float semitones = 0, float cents = 0, float mix = 1.0)` | Dual-head crossfaded delay-line pitch shifter (`-24..+24` st) |
| `Fx fx_shimmer(float room = 0.84, float damping = 0.35, float shimmer = 0.45, float semitones = 12, float wet = 0.38)` | Stereo Freeverb with pitch-shifted octave shimmer feedback loop |
| `Fx fx_body(BodyKind kind = .AcousticGuitar, float mix = 1.0)` | Acoustic body & cab coloration (`AcousticGuitar`, `Cello`, `Cab4x12`, `Radio`, `Telephone`, `Underwater`) |
| `Fx fx_tape(float wow = 0.35, float flutter = 0.25, float warmth = 0.50, float hiss = 0.12, float crackle = 0.08, float mix = 1.0)` | Lo-fi tape / vinyl: wow & flutter pitch drift, magnetic warmth, hiss, and crackle pops |
| `Fx fx_transient(float attack_gain = 0.5, float sustain_gain = 0, float mix = 1.0)` | Independent drum attack punch and sustain body shaper (`-1..+1`) |
| `Fx fx_limiter(float ceiling_db = -0.5, float release = 0.08, float gain_db = 0)` | 2.5 ms lookahead brickwall stereo limiter |
| `Fx fx_formant(float vowel = 0, float shift = 0, float resonance = 0.82, float lfo_rate = 0, float lfo_depth = 0, float mix = 0.85)` | 3-band stereo vocal vowel morphing filter (`0=A, 1=E, 2=I, 3=O, 4=U`) + LFO |
| `void set_listener(float x, float y, float z, float yaw = 0, float pitch = 0)` | Sets 3D listener pose (Y-up, yaw `0` faces `-Z` matching `sdl:g3d`) |
| `void set_spatial_pos(int track, int fx_id, float x, float y, float z)` | Fast zero-allocation 3D source position update for `fx_spatial` |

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

Plays polyphonic Standard MIDI Files (SMF Format 0 & 1, also inside an `.rmi`) or concise text snippets through the instruments of the tracks. See [channels, controllers and drums](#channels-controllers-and-drums).

| Signature | Notes |
|---|---|
| `MidiClip! load_midi(string path)` | Loads a `.mid` file (SMF 0 & 1) |
| `MidiClip! load_midi_bytes(binary data)` | Parses SMF bytes from memory |
| `MidiClip! midi_snippet(string notation, float bpm = 120.0)` | Parses inline notation: `"C4:1/4 E4:1/4 (G4,B4,D5):1/2@0.9 r:1/4 C5:1"` (`a/b` = whole-note fraction so `1/4` = 1 beat, decimal = beats, `@vel` = `0..1` or `2..127`, `|` ignored) |
| `MidiClip midi_new(int ppq = 480, float bpm = 120.0)` | Creates an empty programmable MIDI clip |
| `void midi_add_note(MidiClip clip, int channel, int note, float start_beat, float duration_beats, float velocity = 0.85)` | Adds a note event |
| `void midi_add_cc(MidiClip clip, int channel, int cc, int value, float beat)` | Adds a MIDI CC event |
| `void midi_add_program(MidiClip clip, int channel, int program, float beat)` | Adds a Program Change, which takes an instrument from `define` |
| `void midi_set_length(MidiClip clip, float beats)` | Sets loop/clip length in beats |
| `void free_midi(MidiClip clip)` | Releases clip and stops active players using it |
| `int play_midi(MidiClip clip, int base_track = 0, bool loop = false, float bpm = 0.0, float volume = 1.0, float fade_in = 0.0)` | Plays a MIDI clip (MIDI ch `c` -> `base_track + c`; `bpm = 0` uses clip tempo); returns `player_id` |
| `void midi_map_channel(int player_id, int midi_ch, int track)` | Remaps a MIDI channel (`0..15`) to any synth track |
| `void midi_drums(int player_id, int midi_ch, bool drums)` | Whether a channel plays the drum kit. Only channel 9 does at first |
| `void midi_seek(int player_id, float beat)` | Goes to a beat, with the programs and controllers the clip would have there |
| `void define_drum(int key, Instrument i, int pitch = -1, int choke = 0, int kit = 0)` | What a key plays on a drum channel |
| `void midi_pause(int player_id, bool paused = true)`, `bool midi_paused(int player_id)` | Silent, and stays where it is. Notes that were held don't come back when it goes on. `midi_playing` is still true |
| `void midi_speed(int player_id, float speed)` | Times the tempo of the clip, with all its changes: `1.0` is as written |
| `void midi_transpose(int player_id, int semitones)` | Every channel but the drums, from the next note on |
| `void midi_program(int player_id, int midi_ch, int program)` | The channel keeps this instrument of `define` (or this kit), whatever the clip says. `-1`: as the clip has it |
| `void stop_midi(int player_id, float fade_out = 0.0)` | Stops (or fades out) a MIDI player |
| `void set_midi_volume(int player_id, float volume, float fade = 0.0)` | Live MIDI player volume / fade |
| `void set_midi_bpm(int player_id, float bpm)` | Live tempo override |
| `bool midi_playing(int player_id)`, `float midi_beat(int player_id)` | Status and current beat position |

### What is in a clip

For a program that shows it, such as [`apps/midi`](../../../apps/midi/midi.loki):

| Signature | Notes |
|---|---|
| `MidiNote[] midi_notes(MidiClip clip)` | All notes by their beat: `channel`, `note`, `beat`, `length` in beats, `velocity`, the `program` of the channel then, and the `track` of the file |
| `MidiText[] midi_texts(MidiClip clip)` | `beat`, `kind`, `track`, `text`. A `MidiTextKind` is `Text`, `Copyright`, `Name` (of the track, and that of track 0 is usually the title), `Instrument`, `Lyric` (a syllable), `Marker` or `Cue` |
| `MidiMeter[] midi_meters(MidiClip clip)` | Time signatures: `beat`, `beats`, `unit`. A bar is `beats * 4.0 / unit` long. The first is always at beat 0 |
| `float midi_seconds(MidiClip clip, float beat)` | When a player gets there, with every change of tempo. `clip.length_seconds` is that of the end |

These make a new array for each call, so keep what they give.

### Channels, controllers and drums

Channels are counted from 0, so the drum channel, "10" in most MIDI programs, is 9.

A clip's controllers belong to that clip. They don't touch what you set on the track: your volume multiplies the file's, your pan adds to it, and `track_reverb` wins over the file's send. Live notes and other clips on the same track don't hear them, and a clip that starts or loops begins with none. Only a Program Change stays, as it sets the instrument of the track.

| Message | Does |
|---|---|
| CC 7, 11 | Volume and expression, multiplied. Volume 100, where a channel starts, plays as loud as a clip without it; 127 is 1.6 times that, 50 a quarter |
| CC 10, 91, 93 | Pan, reverb send, chorus send. All channels share one reverb and one chorus |
| CC 1, channel pressure | Vibrato |
| CC 64 | Sustain pedal |
| CC 71, 74 | Resonance and brightness. 64 is the instrument's own; brightness moves its cutoff by up to 3 octaves either way |
| Pitch bend | 2 semitones either way, or what RPN 0 says (CC 101 and 100, then 6 and 38). RPN 1 and 2 tune the channel |
| CC 120, 121, 123 | All sound off, reset controllers, all notes off |
| Program Change | The instrument that `define` gave that number, if any. On a drum channel: the kit |

`define_drum` fills the drum kit. As long as there is none, channel 9 plays notes like the others:

```c
audio.define_drum(36, audio.modal_kick());
audio.define_drum(42, audio.cymbal_hihat_closed(), -1, 1);
audio.define_drum(46, audio.cymbal_hihat_open(), -1, 1);         // choke group 1: the closed hat stops it
audio.define_drum(36, audio.fm_bass(), 24, 0, 25);              // the kick of kit 25, played at note 24
```

- `pitch` is the note to play, `-1` the key itself.
- A drum silences the ones of its `choke` group that still sound (`0`: no group).
- A kit has the number of the Program Change that selects it. A key it doesn't have comes from kit 0; one that isn't there either is silent.
- The `pan` of a drum's instrument is its place in the kit, and the channel's pan adds to it.
- Drums ring out, whatever length the file gives them. Only an instrument that would go on for ever ends with its note.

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
| `void tap(int track, bool enabled = true)` | Enables or frees a per-track/bus stereo ring buffer tap (`track = -1` master is always tapped) |
| `float[] waveform(int track = -1, int samples = 256, int channel = 0)` | Recent PCM samples (`1..2048`), oldest first; `channel` `0` = mono, `1` = left, `2` = right |
| `float[] spectrum(int track = -1, int bands = 64)` | Log-spaced Hann-windowed FFT spectrum (`4..256` bands, `24 Hz..18 kHz`, `0..1` over 60 dB) |
| `float[] peaks(int track = -1)` | `[peak_l, peak_r, rms_l, rms_r]` (decayed peak and latest 512-frame RMS) |
| `void! pattern(int id, string[] rows)` | Unlimited patterns, unlimited rows, unlimited `|`-separated channels (`note [inst] [vol] [aXY]`) |
| `void play_song(int[] order, int ticks_per_row, bool loop, int base_track = 0)`, `void stop_song()` | Tracker song playback. The first channel plays on `base_track`, the others on the tracks after it |
| `void set_speed(int ticks_per_row)`, `void set_bpm(float bpm, int rows_per_beat)` | Tracker timing |
| `bool song_playing()`, `int song_position()`, `int song_row()` | Tracker transport queries |
