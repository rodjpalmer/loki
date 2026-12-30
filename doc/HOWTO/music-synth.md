# HOWTO — Music and Synth

`loki:audio` is Loki's dynamic music engine and unlimited-track synthesizer supporting **3-oscillator subtractive analog**, **4-operator FM (8 algorithms)**, **Karplus-Strong strings & drum-blend**, **Modal physical percussion** (membranes, bars, plates, bells), **PhISEM stochastic particle percussion** (shakers, tambourine, chimes, rainstick), and **dispersive metallic cymbals & hi-hats**. It mixes WAV/OGG wave samples & loops, Standard MIDI (`.mid`) files & inline MIDI snippets, vertical dynamic music layers with beat/bar-quantized transitions, and live/tracker synthesis through shared analog resonance, distortion, and stereo reverb. Every call is in [API — `loki:audio`](../API/media/audio.md) and [API — `sdl:audio`](../API/sdl/audio.md).

Each example is a whole script. `examples/audio/synth/song.loki` is a full tracker song with a playable keyboard, `examples/audio/synth/fm_strings.loki` showcases 4-op FM and Karplus-Strong strings, `examples/audio/synth/percussion.loki` is a physical-modeling percussion studio, `examples/audio/synth/fx_rack.loki` demonstrates the per-track FX rack, `examples/audio/synth/living.loki` has motors, weather and voices on a bus, and `examples/audio/synth/soundscape.loki` showcases Blown Pipes, Morphing Wavetables, Granular Clouds, Shimmer Reverb, Tape, Body, Formant, and 3D Spatialized audio.

## Playing a Note & Building a 3-Oscillator Timbre

Tracks (`>= 0`) and timbres (`>= 0`) grow dynamically with no fixed cap, and tracks are polyphonic by default (set `mono = true` for legato/portamento). Each timbre has 3 independent oscillators (`osc1`, `osc2`, `osc3`), a 4-pole analog resonant ladder filter (`LowPass24`, plus `LowPass12`/`BandPass`/`HighPass`), a filter ADSR envelope, analog distortion (`drive`), and reverb send:

```c
import "loki:audio";

void! main() {
    audio.Instrument pad = audio.analog_timbre();
    pad.osc1 = audio.osc(.Saw, 0.8, 0, -9.0);          // detuned saw
    pad.osc2 = audio.osc(.Saw, 0.8, 0,  9.0);          // detuned saw
    pad.osc3 = audio.osc(.Square, 0.45, -12, 0.0, 0.4);// sub-octave square
    pad.cutoff = 900;
    pad.resonance = 0.65;
    pad.filter_env = 2600;
    pad.drive = 0.25;
    pad.reverb = 0.45;
    audio.set_instrument(0, pad);

    audio.note(0, try audio.note_number("A3"), 0.9);
    audio.note(0, try audio.note_number("C#4"), 0.85);
    audio.note(0, try audio.note_number("E4"), 0.85);
    sleep(800);
    audio.release(0);
    sleep(700);
}
```

## 4-Operator FM Synthesis

Use ready-made DX/YM-style presets (`fm_epiano()`, `fm_bass()`, `fm_bell()`, `fm_brass()`) or sculpt a custom 4-operator patch with `fm_instrument(algorithm)` (algorithms `0..7`) and `fm_op(...)`:

```c
import "loki:audio";

void! main() {
    // Classic DX Rhodes preset on track 0
    audio.set_instrument(0, audio.fm_epiano());

    // Custom metallic chime (Algorithm 4: (op4->op3) + (op2->op1)) on track 1
    audio.Instrument chime = audio.fm_instrument(4);
    chime.op1 = audio.fm_op(1.0,  0.80, 0.002, 1.4, 0.0, 0.8);
    chime.op2 = audio.fm_op(3.5,  0.55, 0.001, 0.5, 0.0, 0.3);
    chime.op3 = audio.fm_op(1.0,  0.60, 0.003, 1.1, 0.0, 0.6, 5.0);
    chime.op4 = audio.fm_op(7.0,  0.45, 0.001, 0.2, 0.0, 0.2, 0.0, 0.35);
    chime.reverb = 0.45;
    audio.set_instrument(1, chime);

    audio.note(0, try audio.note_number("E4"), 0.8);
    audio.note(0, try audio.note_number("G4"), 0.8);
    audio.note(1, try audio.note_number("B5"), 0.75);
    sleep(900);
    audio.release(0);
    audio.release(1);
    sleep(700);
}
```

## Karplus-Strong Plucked & Bowed Strings

Karplus-Strong physical modeling simulates vibrating strings with fractional-delay tuning, pluck-position comb filtering, release muting, and optional bow/e-bow sustain (`ks_sustain_drive`):

```c
import "loki:audio";

void! main() {
    // Ready-made presets: ks_guitar(), ks_nylon(), ks_harp(), ks_bass(), ks_koto()
    audio.set_instrument(0, audio.ks_guitar());

    // Or build a custom e-bow / bowed string pad
    audio.Instrument ebow = audio.string_instrument(0.997, 0.45, 0.55, 0.32);
    ebow.ks_sustain_drive = 0.35;   // continuous excitation while held
    ebow.reverb = 0.5;
    audio.set_instrument(1, ebow);

    // Strum an Am9 chord across the acoustic guitar
    int[] chord = [45, 52, 55, 59, 64];
    for (int i = 0; i < chord.len; i++) {
        audio.note(0, chord[i], 0.82);
        sleep(45);
    }
    sleep(1100);
    audio.release(0);
    sleep(400);
}
```

## Physical Percussion: Modal Drums, PhISEM Shakers & Metallic Cymbals

Build a full physically modeled percussion kit with zero audio sample files — combining Modal drums & mallets (`modal_kick`, `modal_snare`, `modal_tom`, `modal_marimba`, `modal_bell`), PhISEM shakers & chimes (`phisem_maraca`, `phisem_tambourine`, `phisem_chimes`, `phisem_rainstick`), dispersive cymbals (`cymbal_hihat_closed`, `cymbal_hihat_open`, `cymbal_ride`, `cymbal_crash`), and Karplus-Strong drum-blend (`ks_snare`, `ks_tabla`):

```c
import "loki:audio";

void main() {
    audio.set_instrument(0, audio.modal_kick());
    audio.set_instrument(1, audio.modal_snare());
    audio.set_instrument(2, audio.cymbal_hihat_closed());
    audio.set_instrument(3, audio.cymbal_hihat_open());
    audio.set_instrument(4, audio.phisem_tambourine());
    audio.set_instrument(5, audio.modal_marimba());

    for (int step = 0; step < 8; step++) {
        if (step == 0 || step == 3) audio.note(0, 36, 0.95);          // kick
        if (step == 2 || step == 6) {
            audio.note(1, 52, 0.90);                                  // snare
            audio.note(4, 64, 0.55);                                  // tambourine accent
        }
        if (step == 7) {
            audio.note(3, 66, 0.70);                                  // open hat
        } else {
            audio.release(3);                                         // choke open hat
            audio.note(2, 66, 0.60);                                  // closed hat
        }
        audio.note(5, 60 + (step % 4) * 3, 0.75);                     // marimba ostinato
        sleep(160);
    }
    sleep(500);
}
```

## Sound Effects: What Was Hit?

Pick an engine by what the thing is made of: `Modal` for whatever rings (stone, wood, glass, steel), `Particle` for whatever is loose (sand, leaves, gravel), and filtered noise for whatever is soft (earth, snow, water). Hit it harder with the velocity, and vary the note a little so steps don't sound like a machine. These sounds die away by themselves, so they need no `release`. The presets are as loud as a solo; `volume` puts them behind the game.

```c
import "loki:audio";

const int WOOD = 0;
const int SAND = 1;
const int STEEL = 2;

void main() {
    audio.Instrument wood = audio.modal_instrument(.Bar, 0.12, 0.55, 0.6);      // decay, hardness, damping
    wood.volume = 0.4;
    audio.set_instrument(WOOD, wood);

    audio.Instrument sand = audio.particle_instrument(.Cabasa, 0.13, 0.75, 0.45); // decay, density, resonance
    sand.volume = 0.6;
    audio.set_instrument(SAND, sand);

    audio.Instrument steel = audio.modal_instrument(.Plate, 0.55, 1.0, 0.25);
    steel.modal_inharmonicity = 0.4;                                            // off-key, like an anvil
    steel.volume = 0.3;
    steel.reverb = 0.5;
    audio.set_instrument(STEEL, steel);

    for (int track : [WOOD, SAND]) {
        for (int i = 0; i < 4; i++) {
            audio.note(track, 55 + rand_int(-2, 2), 0.3);                       // footsteps
            sleep(300);
        }
    }
    audio.note(STEEL, 57, 0.9);
    sleep(1500);
}
```

`apps/daft/sfx.loki` does this for each kind of block, and tests them without a sound device. It also muffles the buses of `std:audio/mixer` when you are under water, and has an echo that is bypassed outside of caves.

## Per-Track & Master Stereo FX Rack

Attach any ordered chain of effects to individual tracks (`add_fx(track, ...)`) or the master bus (`add_master_fx(...)`). Buffers for delay, chorus, and per-track reverb allocate lazily, and `fx_comp` can sidechain off any other track (including a muted ghost kick!):

```c
import "loki:audio";

void main() {
    audio.set_music_bpm(120, 4);

    // Track 0: punchy physical kick with tight EQ + Tube drive
    audio.set_instrument(0, audio.modal_kick());
    audio.add_fx(0, audio.fx_eq(3.0, -2.0, 1.5, 90, 400, 4000));
    audio.add_fx(0, audio.fx_drive(0.25, .Tube, 0.75));

    // Track 1: lush pad ducked by Track 0's kick + stereo chorus + ping-pong delay + hall reverb
    audio.set_instrument(1, audio.analog_timbre());
    audio.add_fx(1, audio.fx_comp(-24.0, 8.0, 0.005, 0.18, 0.0, 0));     // sidechain_track = 0!
    audio.add_fx(1, audio.fx_chorus(0.7, 3.5, 12.0, 0.15, 0.45));
    audio.add_fx(1, audio.fx_delay(0.75, 0.75, 0.42, 0.40, true, true, 0.30)); // dotted-8th ping-pong
    int rev_id = audio.add_fx(1, audio.fx_reverb(0.82, 0.35, 0.35, 0.02, 180.0));

    // Master glue compressor + stereo width with mono bass below 110 Hz
    audio.add_master_fx(audio.fx_width(1.20, 110.0));
    audio.add_master_fx(audio.fx_comp(-10.0, 2.5, 0.015, 0.15, 1.5));

    // Toggle any slot live without clicks:
    audio.bypass_fx(1, rev_id, false);
}
```

## A Motor, the Weather, and Ducking Them All

Motors, weather and voices start with one `note` and go on until `release`. In between, tell the track how fast and how hard: `throttle` glides there, so once a frame is enough. A bus collects tracks, and one compressor on it ducks them all when something louder happens.

```c
import "loki:audio";

const int ENGINE = 0;
const int WIND = 1;
const int CHOIR = 2;
const int BOOM = 3;

void main() {
    audio.set_instrument(ENGINE, audio.motor_bike());
    audio.set_instrument(WIND, audio.air_wind());
    audio.set_instrument(CHOIR, audio.voice_choir());
    audio.Instrument boom = audio.instrument(.Noise);
    boom.decay = 1.2;
    boom.cutoff = 500;
    audio.set_instrument(BOOM, boom);

    int rest = audio.add_bus([ENGINE, WIND, CHOIR]);
    audio.add_fx(rest, audio.fx_comp(-34, 12, 0.005, 0.5, 0, BOOM));    // duck when BOOM sounds

    audio.note(ENGINE, 60);
    audio.note(WIND, 60);
    for (int n : [48, 55, 64]) audio.note(CHOIR, n, 0.5);

    for (int i = 0; i <= 40; i++) {                 // four seconds, faster and faster
        float speed = float(i) / 40.0;
        audio.throttle(ENGINE, speed, 0.9);
        audio.throttle(WIND, speed);
        if (i == 20) audio.vowel(CHOIR, .Oo, 0.5);
        sleep(100);
    }
    audio.note(BOOM, 40, 1.0);
    audio.throttle(ENGINE, 0.6, 0.0, 0.5);          // off the gas: it crackles
    sleep(2000);
    audio.fade_track(rest, 0, 1.0);
    sleep(1000);
}
```

## A Mixer for a Game

Most games want the same buses, so [`std:audio/mixer`](../API/std/audio.md#stdaudiomixer) has them: `MUSIC`, `AMBIENCE`, `SFX`, `LOUD` and `UI`. The first 16 tracks are taken by it; yours start at `mixer.FIRST`.

```c
import "loki:audio";
import "std:audio/mixer";

const int TR_ENGINE = mixer.FIRST;
const int TR_BOOM   = mixer.FIRST + 1;
const int TR_BIRDS  = mixer.FIRST + 2;
const int TR_BAND   = mixer.FIRST + 3;      // and up
const int PARTS = 4;

void init_sound(audio.MidiClip tune) {
    mixer.init();                           // first of all
    audio.set_instrument(TR_ENGINE, audio.motor_jet());
    audio.set_instrument(TR_BOOM, audio.modal_instrument(.Membrane, 1.2, 0.8, 0.2));
    audio.set_instrument(TR_BIRDS, audio.air_wind());
    audio.route(TR_ENGINE, mixer.SFX);
    audio.route(TR_BOOM, mixer.LOUD);       // music and ambience make room for it
    audio.route(TR_BIRDS, mixer.AMBIENCE);
    mixer.send(TR_BAND, PARTS, mixer.MUSIC);
    mixer.play(tune, TR_BAND, true);
}

// every frame, also while the game is paused
void update_sound(float dt, bool paused, bool in_cave, bool under_water) {
    mixer.set_paused(paused);
    mixer.set_indoors(in_cave ? 1.0 : 0.0);
    mixer.muffle(mixer.SFX, under_water ? 1.0 : 0.0);
    mixer.update(dt);
}

// what the sliders of an options screen do
void volumes(float music, float effects) {
    audio.channel_volume(mixer.MUSIC, music);
    audio.channel_volume(mixer.SFX, effects);
}
```

The buses never move, so a module that you add later finds them too. `apps/noise_fly`, `apps/speed` and `apps/daft` all use it.

## Dynamic Music: Wave Loops, MIDI Snippets & Quantized Transitions

Combine WAV/OGG stems and inline MIDI snippets (or `.mid` files) into phase-synced vertical layers, then crossfade or fire stingers locked to the next beat or bar:

```c
import "loki:audio";

void! setup_music() {
    audio.set_music_bpm(120, 4);

    audio.Sample drums = try audio.load_sample("assets/drums_120bpm.ogg");
    audio.MidiClip explore = try audio.midi_snippet("A3:1/4 C4:1/4 E4:1/4 A4:1/4", 120);
    audio.MidiClip combat  = try audio.midi_snippet("(A4,E5):1/4 G4:1/4 A4:1/4 C5:1/4", 120);
    audio.MidiClip hit     = try audio.midi_snippet("C5:1/8 E5:1/8 G5:1/4", 120);

    int t_exp = audio.add_track(audio.analog_timbre());
    int t_cbt = audio.add_track(audio.analog_timbre());

    audio.add_sample_layer("drums", drums, -1, 0.8, true);
    audio.add_midi_layer("explore", explore, t_exp, 0.8, true);
    audio.add_midi_layer("combat",  combat,  t_cbt, 0.9, false); // muted until combat

    audio.start_music(0.5);

    // Later, when enemies engage: fire a beat-locked stinger and crossfade on the next bar!
    audio.play_midi_stinger(hit, .Beat, t_cbt, 0.95);
    audio.transition_to(["drums", "combat"], 1.0, .Bar);
}
```

## Interactive Keyboard Example

```c
import "loki:audio";

Event ev = {};

bool! init() {
    window_open("Press Space", 400, 200) catch return false;
    audio.set_instrument(0, audio.instrument(.Square));
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Space && !ev.repeat) {
            audio.note(0, audio.note_number("C4") catch 60, 1.0);
        }
        if (ev.type == .KeyUp && ev.key == .Space) audio.release(0);
    }
    set_color(0, 0, 0, 255);
    clear();
    present();
    return true;
}
```

Use events, not `key_down`: `note` starts the sound again every time you call it.

## Making an Instrument

Start from `audio.instrument(wave)`, which already sounds reasonable, and change what you like.

```c
import "loki:audio";

void main() {
    audio.Instrument bell = audio.instrument(.Sine);
    bell.attack = 0.01;             // seconds to full level
    bell.decay = 0.3;               // seconds down to the sustain level
    bell.sustain = 0.4;             // level while the note is held
    bell.release = 0.8;             // seconds to silence after release()
    bell.reverb = 0.3;
    audio.set_instrument(0, bell);

    audio.note(0, 72, 0.8);         // 72 is C5
    sleep(500);
    audio.release(0);
    sleep(1000);                    // let it ring before the program ends
}
```

### A distorted guitar

`drive` on its own is a fuzz: it flattens the attack and fizzes. A guitar needs the amplifier around it (`cabinet`) and an envelope behind it (`amp_env`), which gives the pick its bite back:

```c
import "loki:audio";

void main() {
    audio.Instrument lead = audio.string_instrument(0.9985, 0.2, 1.0, 0.11) with {   // picked near the bridge
        drive = 0.85, cabinet = 1,
        filter_mode = .LowPass12, cutoff = 2600, filter_env = 6500, filter_decay = 0.12, filter_sustain = 0,  // bright, then not
        amp_env = true, attack = 0.001, hold = 0.006, decay = 0.09, sustain = 0.7, release = 0.07, exponential = true
    };
    audio.set_instrument(0, lead);
    for (int key : [40, 47, 52]) audio.note(0, key, 0.9);
    sleep(1500);
    audio.release(0);
    sleep(300);
}
```

These are programs 29 and 30 of `std:audio/gm`. A lower `sustain` or a longer `hold` makes the attack harder, a higher `filter_env` brighter.

## A Song

A song is made of patterns. A pattern is a list of rows, and a row has a cell for each channel, separated by `|`. In a cell, the note comes first and the instrument's number second. `.` leaves the channel alone, and `off` releases its note.

```c
import "loki:audio";

void! main() {
    audio.define(0, audio.instrument(.Square));
    audio.define(1, audio.instrument(.Triangle));

    try audio.pattern(0, [
        "C-4 0 | C-2 1",
        "E-4   | .",
        "G-4   | G-2",
        "off   | .",
    ]);
    try audio.pattern(1, [
        "F-4 0 | F-2 1",
        "A-4   | .",
        "C-5   | C-3",
        "off   | .",
    ]);

    audio.set_speed(6);                     // ticks for each row
    audio.set_bpm(120, 4);                  // 4 rows to a beat
    audio.play_song([0, 0, 1, 0], 6, false);   // patterns in order, ticks for each row, repeat or not
    while (audio.song_playing()) sleep(50);
    sleep(500);
}
```

In a game, call `play_song` once with `true` to repeat it. It plays on by itself, on the tracks from 0 on; a fourth argument is another first track.

## Playing a MIDI File

[`std:audio/gm`](../API/std/audio.md#stdaudiogm) has all the instruments and drums that a file may ask for:

```c
import "loki:audio";
import "std:audio/gm";

void! main() {
    audio.MidiClip song = try audio.load_midi("song.mid");
    int player = gm.play(song);
    while (audio.midi_playing(player)) sleep(100);
}
```

To change one, define it again after `gm.init()`: `audio.define(0, gm.program(4) with { reverb = 0.6 });`.

While it plays, you can steer it, and look into the file to show what goes on:

```c
audio.midi_pause(player);                           // and midi_pause(player, false)
audio.midi_seek(player, 64);                        // a beat
audio.midi_speed(player, 0.75);                     // slower, at the same pitch
audio.midi_program(player, 0, 40);                  // channel 0 becomes a violin
audio.mute_track(9, true);                          // channel n plays on track n: no drums

for (audio.MidiNote n : audio.midi_notes(song)) print(n.channel, n.note, n.beat, n.length);
```

[`apps/midi`](../../apps/midi/midi.loki) is a whole player: `loki apps/midi -- song.mid`.

You can also do without the module. A file says which program each channel plays, and which keys of channel 9 are drums. You say how those sound, with `define` and `define_drum`. A program that you don't define plays the instrument that its track has:

```c
import "loki:audio";

void! main() {
    for (int t : 0..16) audio.set_instrument(t, audio.fm_epiano());
    audio.define(33, audio.fm_bass());                               // the numbers of General MIDI, from 0
    audio.define_drum(36, audio.modal_kick());
    audio.define_drum(38, audio.modal_snare());
    audio.define_drum(42, audio.cymbal_hihat_closed(), -1, 1);       // hats of one group silence each other
    audio.define_drum(46, audio.cymbal_hihat_open(), -1, 1);

    audio.MidiClip song = try audio.load_midi("song.mid");
    int player = audio.play_midi(song);
    while (audio.midi_playing(player)) sleep(100);
}
```

Pan, volume, pedal, pitch bend and sends come from the file, and the mixer of your tracks works on top of them: [channels, controllers and drums](../API/media/audio.md#channels-controllers-and-drums).

## A Tune as Text

A tracker song is written row by row. For a longer tune, with an intro, a breakdown and an end, write a loop over the bars instead, and let [`std:audio/score`](../API/std/audio.md#stdaudioscore) fill a MIDI clip. A pattern has a character for each sixteenth; a plan has one for every four bars, so you can see the whole form of the tune at once:

```c
import "loki:audio";
import "std:audio/score";

const int KICK = 0;
const int HAT  = 1;
const int BASS = 2;
const int LEAD = 3;

audio.MidiClip compose() {
    audio.MidiClip c = audio.midi_new(480, 140);
    int[] roots  = [33, 29, 36, 31];
    int[] melody = [76, 1, 1, 72, 1, 1, 69, 1,  71, 1, 72, 1, 76, 1, 1, 0];     // 1 holds a note, 0 is a rest
    for (int bar = 0; bar < 16; bar++) {
        float at = float(bar * 4);
        //               0   4   8   12
        if (score.plays("xx.x", bar)) score.hits(c, KICK, 36, at, "X...X...X...X...");
        if (score.plays(".xxx", bar)) score.hits(c, HAT, 66, at, "..x...x...x...xo");
        if (score.plays("xx.x", bar)) score.hits(c, BASS, roots[bar % 4], at, "..xx..xx..xx..xx");
        if (bar % 2 == 0 && score.plays(".xxx", bar)) score.line(c, LEAD, melody, at);
    }
    score.roll(c, KICK, 36, 44, 4);         // into the last part
    audio.midi_set_length(c, 64);
    return c;
}

void main() {
    audio.set_instrument(KICK, audio.modal_kick());
    audio.set_instrument(HAT, audio.cymbal_hihat_closed());
    audio.set_instrument(BASS, audio.fm_bass());
    audio.set_instrument(LEAD, audio.fm_epiano());
    int bass = audio.add_bus([BASS, LEAD]);
    audio.add_fx(bass, audio.fx_comp(-24, 2.2, 0.004, 0.16, 0, KICK));          // the kick makes room for itself
    int song = audio.play_midi(compose(), 0, true);
    sleep(28000);
    audio.stop_midi(song, 1.0);
    sleep(1000);
}
```

Channel `c` of the clip plays on track `base_track + c`. Four games have their music like this:

- `apps/speed/band.loki`: a techno and a drum and bass tune, ducked by explosions, muffled in a pause.
- `apps/noise_fly/band.loki`: jungle, industrial and metal with instruments and effects of their own, and an ambient world that makes its music up as it goes.
- `apps/platformer/tunes.loki`: a tune for each level in the voices of an old console. Each is a few lines of text: the chords by name, a melody, and a bar of drums. The bass, the arpeggio and the second voice are worked out from the chords.
- `apps/daft/tunes.loki`: quiet piano pieces that come and go with the time of day.

## Sound Effects from Files

```c
import "sdl:audio";

Event ev = {};
audio.Sound jump;

bool! init() {
    try window_open("Press Space", 400, 200);
    jump = audio.load("examples/3d/scenes/assets/blip.wav") catch (e) {
        print("no sound:", e.message);
        return true;                // carry on without: jump stays null
    };
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Space && jump != null) {
            // volume, pitch, pan, repeat: a slightly different pitch each time
            audio.play_ex(jump, 0.8, 0.9 + rand() * 0.2, 0, false);
        }
    }
    set_color(0, 0, 0, 255);
    clear();
    present();
    return true;
}
```

For one background track that repeats, use `audio.play_music(track, 0.7, 2.0)`: the volume, then how many seconds to fade in.
