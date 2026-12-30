// loki/audio: Dynamic music handler & unlimited-track 3-oscillator analog
// synthesizer for Loki scripts, imported as `import "loki:audio";`.
//
//     vm := loki.vm_create()
//     loki_audio.register(vm)      // before loki.vm_load
//     defer loki_audio.shutdown()
//
// Features:
//   - Unlimited dynamic tracks, timbres, polyphonic voices, patterns, samples & MIDI clips
//   - 3 independent oscillators per timbre (Square/Saw/Triangle/Sine/Noise/Table/Off)
//     with semitone offset, cent detune, pulse width, and custom wavetables
//   - Analog 4-pole 24 dB/oct resonant ladder filter + 2-pole SVF (LP/BP/HP),
//     filter ADSR envelope, keyboard tracking, warm analog distortion, stereo Freeverb
//   - WAV & OGG Vorbis sample/loop playback (file, memory, or float[] PCM) with loop points
//   - Standard MIDI File (SMF 0/1) loader, inline text MIDI snippets, and programmatic builder
//   - Dynamic interactive music handler: vertical layers/stems, smooth crossfades,
//     and beat/bar quantized stingers & scene transitions
//   - Backwards-compatible tracker song player (unlimited channels & patterns)
package loki_audio

import "base:runtime"
import "core:c"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:sync"
import loki ".."
import SDL "vendor:sdl3"

MODULE :: `
// loki:audio - dynamic music engine & unlimited-track synth (analog, FM, strings,
// percussion, motors, weather, voices), effects and buses: wave samples/loops (WAV/OGG), Standard MIDI & inline MIDI snippets, dynamic
// vertical layers & quantized transitions, analog resonant filter, distortion & reverb.

enum Wave          { Square, Saw, Triangle, Sine, Noise, Table, Off }
enum FilterMode    { LowPass24, LowPass12, BandPass, HighPass, Notch, Acid, MS20, LadderHot }
enum Quantize      { Immediate, Beat, Bar }
enum SynthMode     { Analog, FM, String, Modal, Particle, Cymbal, Motor, Air, Voice, Pipe, Wavetable, Granular }
enum ModalBody     { Membrane, Bar, Plate, Bell }
enum ParticleKind  { Shaker, Tambourine, Cabasa, Chimes, Rainstick }
enum MotorKind     { Combustion, Electric, Turbine, Rotor }
enum AirKind       { Wind, Rain, Fire, Stream, Steam, Surf }
enum Vowel         { Ah, Eh, Ee, Oh, Oo, Mm }
enum PipeKind      { Flute, Clarinet, Sax, Brass, Ocarina }
enum WavetableBank { Analog, Glass, Acid, Vocal, Metallic, Organ, Custom }
enum FxType        { Drive, Eq, Comp, Crush, Tremolo, Phaser, Filter, Width, Delay, Chorus, Reverb, Spatial, Pitch, Shimmer, Body, Tape, Transient, Limiter, Formant }
enum DriveMode     { Tube, HardClip, Fuzz, Foldback }
enum BodyKind      { AcousticGuitar, Cello, Cab4x12, Radio, Telephone, Underwater }

class Osc {
    Wave    wave;             // Square, Saw, Triangle, Sine, Noise, Table, Off
    float   level;            // 0..1 mix level
    int     semi;             // coarse pitch offset in semitones (-48..+48)
    float   detune;           // fine pitch offset in cents (-100..+100)
    float   duty;             // Square pulse width (0.05..0.95; 0 -> 0.5)
    float[] table;            // Wave.Table: one cycle of the waveform
}

// One operator of the 4-operator FM synth (op1..op4).
class FmOp {
    Wave    wave;             // .Sine from fm_op(); a bare FmOp{} starts as .Square, like every Wave
    float   ratio;            // frequency multiplier (0 -> 1.0)
    float   detune;           // fine detune in cents (-100..+100)
    float   level;            // output / modulation index level (0..1)
    float   attack;           // seconds
    float   decay;            // seconds
    float   sustain;          // 0..1
    float   release;          // seconds
    float   feedback;         // self-feedback 0..1 (classic on op4)
    float   velocity_sens;    // 0..1 velocity sensitivity
}

// Instrument / Timbre: Analog (3-osc subtractive), 4-operator FM (8 algorithms), Karplus-Strong
// strings, Modal and Particle percussion, and Cymbals — all sharing the resonant filter,
// drive, pan, and stereo reverb.
class Instrument {
    // Synthesis mode: which of the groups of settings below makes the sound (default Analog)
    SynthMode mode;

    // Legacy single-oscillator shorthand (maps to osc1 when osc1 is null)
    Wave    wave;
    float   duty;
    float[] table;

    // 3 independent oscillators per timbre (SynthMode.Analog)
    Osc     osc1;
    Osc     osc2;
    Osc     osc3;

    // 4-operator FM parameters (SynthMode.FM)
    // Algorithms (0..7):
    //   0: 4->3->2->1           4: (4->3)+(2->1)
    //   1: (4+3)->2->1          5: 4->(3+2+1)
    //   2: (4+(3->2))->1        6: (4->3)+2+1
    //   3: ((4->3)+2)->1        7: 4+3+2+1
    int     fm_algorithm;
    FmOp    op1;
    FmOp    op2;
    FmOp    op3;
    FmOp    op4;

    // Karplus-Strong physical string / drum parameters (SynthMode.String)
    float   ks_decay;         // loop feedback at C4 (0.85..0.9998; default 0.996)
    float   ks_damping;       // string stiffness / HF absorption (0..1; default 0.35)
    float   ks_brightness;    // pluck burst brightness (0 dullest .. 1; presets set it)
    float   ks_pick_pos;      // pluck point along string (0.04..0.50; default 0.22)
    float   ks_release_damp;  // finger-lift damping on release (0..1; default 0.65)
    float   ks_sustain_drive; // continuous bow/e-bow sustain excitation (0..1; default 0)
    float   ks_drum_blend;    // Karplus-Strong 1983 drum mode sign-flip blend (0 = string, 1 = snare/drum)

    // Modal physical percussion parameters (SynthMode.Modal)
    ModalBody modal_body;          // Membrane, Bar, Plate, Bell
    float     modal_decay;         // fundamental decay in seconds (0.03..6.0)
    float     modal_hardness;      // mallet/stick hardness (0 = soft felt, 1 = hard stick)
    float     modal_damping;       // high-mode damping (0..1)
    float     modal_strike_pos;    // strike point (0.05 = rim .. 0.50 = center)
    float     modal_inharmonicity; // modal frequency ratio warp (-0.5..1.5)
    float     modal_pitch_drop;    // drumhead impact pitch drop in semitones (0..36)
    float     modal_pitch_time;    // pitch-drop time constant in seconds (0.005..0.25)
    float     modal_snare;         // snare-wire rattle mix (0..1)
    float     modal_release_damp;  // hand-mute damping on release (0..1)

    // PhISEM stochastic particle parameters (SynthMode.Particle)
    ParticleKind particle_kind;       // Shaker, Tambourine, Cabasa, Chimes, Rainstick
    float        particle_decay;      // shake energy decay in seconds (0.04..4.0)
    float        particle_density;    // collision grain rate (0.02..1.0)
    float        particle_resonance;  // shell/jingle resonator Q (0.1..0.99)
    float        particle_brightness; // tonal brightness (0..1)

    // Metallic cymbal / hi-hat parameters (SynthMode.Cymbal)
    float   cymbal_decay;     // metallic ring decay in seconds (0.03..5.0)
    float   cymbal_tone;      // bronze pitch/brightness center (0..1)
    float   cymbal_shimmer;   // sizzle noise vs metallic partials (0..1)
    float   cymbal_choke;     // release choke speed (0..1; high for hi-hats)

    // Engines and motors (SynthMode.Motor); throttle() sets their speed and load
    MotorKind motor_kind;
    int       motor_cylinders;    // or blades, or poles (1..16)
    float     motor_idle;         // revs per minute at speed 0, for note 60; other notes are smaller or bigger motors
    float     motor_redline;      // and at speed 1
    float     motor_rough;        // uneven firing (0..1)
    float     motor_exhaust;      // muffled .. open (0..1)

    // Wind, weather, fire and water (SynthMode.Air); throttle() sets their strength
    AirKind air_kind;
    float   air_density;          // drops, crackles or bubbles (0..1)
    float   air_tone;             // dull .. bright (0..1)
    float   air_gust;             // how much it comes and goes (0..1)

    // Singing (SynthMode.Voice); vowel() moves the mouth
    Vowel   voice_vowel;
    float   voice_size;           // 0.4 a child, 1 a man, 2.5 a giant
    float   voice_breath;         // 0..1
    float   voice_growl;          // 0..1
    float   voice_choir;          // more singers, further apart (0..1)
    float   voice_drift;          // how much the pitch wanders (0: a robot)

    // Physical Blown Pipe / Reed / Brass (SynthMode.Pipe)
    PipeKind pipe_kind;           // Flute, Clarinet, Sax, Brass, Ocarina
    float    pipe_breath;         // 0..1 breath noise mix
    float    pipe_pressure;       // 0.1..1 blowing pressure / overblow drive
    float    pipe_reed;           // 0..1 reed stiffness / jet offset / lip tension
    float    pipe_damping;        // 0..1 bore reflection damping

    // 2D Morphing Wavetable + Stereo Unison (SynthMode.Wavetable)
    WavetableBank wt_bank;        // Analog, Glass, Acid, Vocal, Metallic, Organ, Custom
    float         wt_pos;         // 0..1 base frame morph position
    float         wt_env;         // -1..+1 amp-envelope morph sweep
    float         wt_lfo_rate;    // Hz morph LFO rate
    float         wt_lfo_depth;   // 0..1 morph LFO depth
    int           wt_unison;      // 1..7 detuned stereo unison voices
    float         wt_detune;      // 0..60 cents spread across unison voices
    float         wt_spread;      // 0..1 stereo width of unison voices
    int           wt_custom_id;   // handle from add_wavetable_bank() when wt_bank == .Custom

    // Granular Sample Cloud Synth (SynthMode.Granular)
    Sample  gran_sample;          // loaded audio.Sample source
    int     gran_sample_id;       // fallback sample ID if gran_sample is null
    float   gran_pos;             // 0..1 starting scan position in sample
    float   gran_speed;           // -2..+2 playhead scan rate (0 = frozen infinite drone)
    float   gran_size;            // 0.01..0.50 seconds per Hann grain
    float   gran_density;         // 2..60 grains per second
    float   gran_spray;           // 0..1 random position jitter
    float   gran_pitch_jitter;    // 0..1 random per-grain semitone detune
    float   gran_spread;          // 0..1 random stereo pan spread per grain

    // Amp ADSR. FM, String, Modal, Particle and Cymbal die away by themselves: they need amp_env
    float   attack;           // seconds to full level
    float   hold;             // seconds at full level before it falls
    float   decay;            // seconds from full to sustain
    float   sustain;          // 0..1
    float   release;          // seconds to silence after release
    bool    amp_env;          // true: it shapes those five too, after the drive

    // Analog resonant filter + filter ADSR
    FilterMode filter_mode;   // LowPass24, LowPass12, BandPass, HighPass, Notch, Acid, MS20, LadderHot
    float   cutoff;           // base cutoff in Hz (0: bypass)
    float   resonance;        // 0..1 (warm analog resonance; self-oscillates in Acid/LadderHot)
    float   filter_drive;     // 0..1 pre-filter input drive
    float   filter_env;       // filter envelope sweep in Hz (can be positive or negative)
    float   filter_attack;    // 0: inherit amp attack
    float   filter_decay;     // 0: inherit amp decay
    float   filter_sustain;   // < 0: inherit amp sustain
    float   filter_release;   // 0: inherit amp release
    float   key_track;        // 0..1 keyboard tracking around C4
    float   velocity_filter;  // octaves that the cutoff rises from the softest note to the loudest

    // How notes start and die away (amp, filter and FM envelopes)
    bool    exponential;      // fast at first, as a string or a bar does; false: in a straight line
    float   decay_track;      // 0..1: how much sooner high notes die away (1: twice as soon each octave)

    // Mix, expression, FX
    float   volume;           // 0..1 (0: 1)
    float   pan;              // -1 .. 1
    float   vibrato_rate;     // Hz
    float   vibrato_depth;    // semitones
    float   drive;            // analog distortion 0..1
    float   cabinet;          // 0..1: the drive is that of a guitar amplifier, with its speaker (not in Wavetable, Granular)
    float   reverb;           // reverb send 0..1
    bool    mono;             // true: monophonic/legato; false: polyphonic
}

class Sample {
    int   id;
    float length;             // duration in seconds
    int   frames;
    int   sample_rate;
}

class MidiClip {
    int   id;
    float length_beats;
    float length_seconds;
    float bpm;
    int   tracks;
    int   events;
}

// A note of a clip, for a picture of it
struct MidiNote {
    int   channel;
    int   note;
    float beat;
    float length;               // beats
    float velocity;             // 0..1
    int   program;              // of its channel at that beat; for drums the kit
    int   track;                // of the file, from 0
}

enum MidiTextKind { Text, Copyright, Name, Instrument, Lyric, Marker, Cue }

// Words of a file. Name: of the track, and that of track 0 is usually the title
struct MidiText {
    float beat;
    MidiTextKind kind;
    int   track;
    string text;
}

// A time signature: 6/8 has 6 beats and unit 8, and its bars are 3 beats of the clip long
struct MidiMeter {
    float beat;
    int   beats;
    int   unit;
}

// Per-track or Master stereo insert effect. Construct via fx_*() helpers and tweak fields freely.
class Fx {
    FxType     type;
    bool       bypass;
    float      mix;              // 0..1 wet/dry blend (reverb wet level)

    // Drive (FxType.Drive)
    float      drive;            // 0..1 saturation amount
    DriveMode  drive_mode;       // Tube, HardClip, Fuzz, Foldback
    float      tone;             // 0..1 post-drive lowpass brightness

    // 3-Band Stereo EQ (FxType.Eq)
    float      low_db;           // -24..+24 dB low shelf
    float      mid_db;           // -24..+24 dB peaking mid
    float      high_db;          // -24..+24 dB high shelf
    float      low_freq;         // Hz (default 120)
    float      mid_freq;         // Hz (default 1000)
    float      high_freq;        // Hz (default 6000)
    float      mid_q;            // Q factor (0.2..10; default 1.0)

    // Compressor / Limiter / Sidechain (FxType.Comp)
    float      threshold_db;     // -60..0 dB
    float      ratio;            // 1..40
    float      attack;           // seconds
    float      release;          // seconds
    float      makeup_db;        // -12..+24 dB
    int        sidechain_track;  // -1: self; >= 0: key off another track (e.g. kick ducking bass)

    // Bitcrusher (FxType.Crush)
    float      bits;             // 1..24 bit depth
    float      downsample;       // 1..64 sample-rate divisor

    // Tremolo / Auto-Pan / Ring Mod & shared LFO (FxType.Tremolo, Phaser, Chorus)
    float      rate;             // Hz (> 25 Hz on Tremolo = ring modulator)
    float      depth;            // 0..1 modulation depth
    float      stereo_phase;     // 0..1 R-channel LFO phase offset (0.5 = auto-pan)

    // Phaser & shared feedback/base_freq
    float      feedback;         // -0.88..0.88 (Delay: 0..0.96)
    float      base_freq;        // Phaser base sweep frequency in Hz
    int        stages;           // Phaser allpass stages (2..6)

    // Track Filter / Auto-Wah (FxType.Filter)
    FilterMode filter_mode;      // LowPass24, LowPass12, BandPass, HighPass, Notch, Acid, MS20, LadderHot
    float      cutoff;           // Hz
    float      resonance;        // 0..0.96
    float      filter_drive;     // 0..1 pre-filter drive
    float      lfo_rate;         // Hz
    float      lfo_depth;        // octaves (0..4)
    float      env_depth;        // auto-wah envelope sweep in octaves (-4..+4)

    // Stereo Width (FxType.Width)
    float      width;            // 0 = mono, 1 = stereo, 2.5 = extra wide
    float      mono_below_hz;    // sums low end below this Hz to mono (0: off)

    // Delay (FxType.Delay)
    float      time_l;           // seconds (or beats if tempo_sync == true)
    float      time_r;           // seconds (or beats if tempo_sync == true)
    float      damping;          // 0..0.95 tape lowpass darkening in feedback loop
    bool       ping_pong;        // cross-channel ping-pong echo
    bool       tempo_sync;       // interpret time_l/time_r in beats via music_bpm()

    // Chorus / Flanger (FxType.Chorus)
    float      depth_ms;         // LFO sweep depth in ms
    float      base_ms;          // center delay in ms (1..4 = flanger, 10..20 = chorus)

    // Per-Track Reverb (FxType.Reverb)
    float      room;             // 0..1 room size
    float      pre_delay;        // 0..0.15 seconds pre-delay
    float      low_cut;          // Hz highpass on reverb input (keeps bass tight)

    // 3D Spatializer (FxType.Spatial)
    float      pos_x;            // world-space source X
    float      pos_y;            // world-space source Y
    float      pos_z;            // world-space source Z
    float      ref_dist;         // full-volume reference distance
    float      max_dist;         // distance at which attenuation reaches silence
    float      rolloff;          // attenuation rolloff factor (default 1.0)
    float      doppler;          // 0..2 Doppler pitch shift intensity

    // Pitch Shifter & Shimmer Reverb (FxType.Pitch, FxType.Shimmer)
    float      semitones;        // -24..+24 semitones (Shimmer default +12)
    float      cents;            // -100..+100 cents fine shift
    float      shimmer;          // 0..1 shimmer octave feedback amount

    // Acoustic Body / Guitar Cab (FxType.Body)
    BodyKind   body_kind;        // AcousticGuitar, Cello, Cab4x12, Radio, Telephone, Underwater

    // Tape / Lo-Fi Vinyl (FxType.Tape)
    float      wow;              // 0..1 slow pitch drift
    float      flutter;          // 0..1 fast tape warble
    float      warmth;           // 0..1 magnetic saturation & HF roll-off
    float      hiss;             // 0..1 tape hiss floor
    float      crackle;          // 0..1 vinyl crackle pops

    // Transient Shaper (FxType.Transient)
    float      attack_gain;      // -1..+1 punch boost/cut on transients
    float      sustain_gain;     // -1..+1 body boost/cut on sustain

    // Lookahead Limiter (FxType.Limiter)
    float      ceiling_db;       // -24..0 dB brickwall ceiling (default -0.5)

    // Formant Vowel Filter (FxType.Formant)
    float      formant_vowel;    // 0=A, 1=E, 2=I, 3=O, 4=U continuous morph
    float      formant_shift;    // -1..+1 octaves formant frequency shift
}

// --- Timbres & Oscillators (unlimited count) ---
extern Osc        osc(Wave w, float level = 1.0, int semi = 0, float detune = 0.0, float duty = 0.5);
extern Instrument instrument(Wave w = .Saw);                // 1-osc starter (osc2/osc3 ready to enable)
extern Instrument analog_timbre();                          // rich 3-osc detuned saw + sub square preset

// --- 4-Operator FM Synth Constructors & Classic Presets ---
extern FmOp       fm_op(float ratio = 1.0, float level = 0.8, float attack = 0.005, float decay = 0.4, float sustain = 0.3, float release = 0.25, float detune = 0.0, float feedback = 0.0);
extern Instrument fm_instrument(int algorithm = 4);         // 4-op FM starter (algorithms 0..7)
extern Instrument fm_epiano();                              // DX Rhodes electric piano (Algo 4)
extern Instrument fm_bass();                                // YM2612 / DX punchy slap FM bass (Algo 1)
extern Instrument fm_bell();                                // shimmering metallic FM tubular bell (Algo 4)
extern Instrument fm_brass();                               // swelling 4-op FM brass (Algo 2)

// --- Karplus-Strong String Modeling Constructors & Presets ---
extern Instrument string_instrument(float decay = 0.996, float damping = 0.35, float brightness = 0.75, float pick_pos = 0.22);
extern Instrument ks_guitar();                              // steel-string acoustic guitar
extern Instrument ks_nylon();                               // warm classical nylon guitar / lute
extern Instrument ks_harp();                                // concert harp with long shimmer
extern Instrument ks_bass();                                // fingerstyle plucked bass guitar
extern Instrument ks_koto();                                // crisp near-bridge koto / harpsichord
extern Instrument ks_snare();                               // Karplus-Strong 1983 drum-blend snare
extern Instrument ks_tabla();                               // Karplus-Strong damped hand drum / tabla

// --- Modal Percussion Constructors & Presets (Membranes, Bars, Plates, Bells) ---
extern Instrument modal_instrument(ModalBody body = .Membrane, float decay = 0.45, float hardness = 0.65, float damping = 0.45);
extern Instrument modal_kick();                             // physical membrane kick drum
extern Instrument modal_snare();                            // acoustic snare drum with wire rattle
extern Instrument modal_tom();                              // resonant rack/floor tom
extern Instrument modal_timpani();                          // orchestral kettledrum / timpani
extern Instrument modal_conga();                            // hand-struck conga / bongo
extern Instrument modal_marimba();                          // rosewood marimba (Euler-Bernoulli bar)
extern Instrument modal_vibraphone();                       // shimmering metallic vibraphone
extern Instrument modal_woodblock();                        // crisp woodblock / clave
extern Instrument modal_cowbell();                          // metallic cowbell / agogo
extern Instrument modal_bell();                             // deep bronze bell / gong

// --- PhISEM Particle Percussion Constructors & Presets (Shakers, Chimes, Foley) ---
extern Instrument particle_instrument(ParticleKind kind = .Shaker, float decay = 0.22, float density = 0.35, float resonance = 0.72);
extern Instrument phisem_maraca();                          // crisp dry bean shaker
extern Instrument phisem_tambourine();                      // bright metallic jingles + skin tap
extern Instrument phisem_cabasa();                          // dense metal-bead scrape
extern Instrument phisem_chimes();                          // shimmering pitched wind chimes
extern Instrument phisem_rainstick();                       // cascading granular rainstick

// --- Dispersive Metallic Cymbal & Hi-Hat Constructors & Presets ---
extern Instrument cymbal_instrument(float decay = 0.45, float tone = 0.65, float shimmer = 0.55);
extern Instrument cymbal_hihat_closed();                    // tight crisp closed hi-hat
extern Instrument cymbal_hihat_open();                      // sizzling open hi-hat (chokes on release)
extern Instrument cymbal_ride();                            // glassy bronze ride cymbal
extern Instrument cymbal_crash();                           // lush blooming crash cymbal

// --- Engines, Weather & Voices: they go on until released, and follow their track ---
extern Instrument motor_instrument(MotorKind kind = .Combustion, int cylinders = 4, float idle = 900.0, float redline = 7000.0, float rough = 0.3, float exhaust = 0.5);
extern Instrument motor_car();                              // four cylinders
extern Instrument motor_truck();                            // slow six-cylinder diesel
extern Instrument motor_bike();                             // lumpy twin with an open pipe
extern Instrument motor_electric();                         // whine of a tram or a hovercar
extern Instrument motor_jet();                              // turbine
extern Instrument motor_propeller();                        // small plane
extern Instrument motor_helicopter();                       // four slow blades
extern Instrument air_instrument(AirKind kind = .Wind, float density = 0.5, float tone = 0.5, float gust = 0.4);
extern Instrument air_wind();
extern Instrument air_rain();
extern Instrument air_fire();
extern Instrument air_stream();                             // running water and bubbles
extern Instrument air_steam();
extern Instrument air_surf();                               // waves on a beach
extern Instrument voice_instrument(Vowel vowel = .Ah, float size = 1.0, float breath = 0.15, float growl = 0.0, float choir = 0.0, float drift = 0.4);
extern Instrument voice_choir();
extern Instrument voice_solo();
extern Instrument voice_robot();
extern Instrument voice_monster();
extern void       throttle(int track, float speed, float load = 0.5, float seconds = 0.1);  // Motor, Air: speed or strength 0..1, and how hard it works
extern void       vowel(int track, Vowel v, float seconds = 0.1);                           // Voice: move the mouth to another vowel

// --- Physical Blown Pipe, Reed & Brass (SynthMode.Pipe) ---
extern Instrument pipe_instrument(PipeKind kind = .Flute, float breath = 0.20, float pressure = 0.72, float reed = 0.50, float damping = 0.35);
extern Instrument pipe_flute();                             // open-pipe concert flute
extern Instrument pipe_clarinet();                          // warm odd-harmonic cylindrical reed clarinet
extern Instrument pipe_sax();                               // expressive conical reed saxophone
extern Instrument pipe_brass();                             // resonant lip-reed horn / trumpet
extern Instrument pipe_ocarina();                           // soft hollow ocarina / panpipe

// --- 2D Morphing Wavetable + Stereo Unison (SynthMode.Wavetable) ---
extern Instrument wavetable_instrument(WavetableBank bank = .Analog, float pos = 0.35, int unison = 1, float detune = 12.0, float spread = 0.7);
extern Instrument wt_supersaw();                            // wide 7-voice detuned stereo supersaw
extern Instrument wt_pad();                                 // lush 5-voice morphing glass pad
extern Instrument wt_bass();                                // squelchy morphing 3-voice acid bass
extern Instrument wt_glass();                               // sparkling PPG metallic wavetable pluck
extern Instrument wt_organ();                               // progressive drawbar wavetable organ
extern int        add_wavetable_bank(float[] frames);       // registers N*256 custom morph frames; returns wt_custom_id

// --- Granular Sample Cloud Synth (SynthMode.Granular) ---
extern Instrument granular_instrument(Sample s, float pos = 0.2, float speed = 0.25, float grain_size = 0.09, float density = 18.0);
extern Instrument gran_cloud(Sample s);                     // evolving stereo granular sample cloud
extern Instrument gran_freeze(Sample s);                    // frozen infinite ethereal drone from any sample

extern void       set_instrument(int track, Instrument i);  // assign timbre to any track (>= 0)
extern void       define(int id, Instrument i);             // register timbre at any id (>= 0)
extern void       define_drum(int key, Instrument i, int pitch = -1, int choke = 0, int kit = 0); // what a key plays on a drum channel of a MIDI clip
extern int        add_timbre(Instrument i);                 // append a new timbre and return its id
extern int        add_track(Instrument i = null);           // append a new track and return its index
extern int        track_count();

// --- Live Playing & Per-Track Mixer (unlimited tracks >= 0) ---
extern void  note(int track, int note, float velocity = 0.85);
extern void  note_at(int tick, int track, int note, float velocity = 0.85);
extern void  release(int track);                            // release all voices on track
extern void  release_note(int track, int note);             // release a specific MIDI note on track
extern void  release_at(int tick, int track);
extern void  slide(int track, int note, float seconds);
extern void  arpeggio(int track, int a, int b);
extern void  vibrato(int track, float rate, float depth);
extern void  drive(int track, float amount);
extern void  track_filter(int track, float cutoff, float resonance = -1.0);
extern void  track_reverb(int track, float send);            // on a bus: what the whole bus sends
extern void  channel_volume(int track, float volume);
extern void  fade_track(int track, float volume, float seconds);
extern void  channel_pan(int track, float pan);
extern void  mute_track(int track, bool muted);
extern void  solo_track(int track, bool soloed);
extern float level(int track);
extern void  route(int track, int bus = -1);                // play into another track, its bus (-1: the master)
extern int   add_bus(int[] tracks);                         // a new track that these play into; returns its index
extern int!  note_number(string name);

// --- Wave Samples & Loops (WAV / OGG Vorbis, zero DLLs) ---
extern Sample! load_sample(string path);
extern Sample! load_sample_bytes(binary data, bool is_ogg = false);
extern Sample  sample_from_floats(float[] pcm, int channels = 1, int sample_rate = 48000);
extern void    set_loop_region(Sample s, float start_sec, float end_sec);
extern void    free_sample(Sample s);
extern int     play_sample(Sample s, int track = 0, float volume = 1.0, float pitch = 1.0, float pan = 0.0, bool loop = false, float fade_in = 0.0);
extern int     play_sample_at(int tick, Sample s, int track = 0, float volume = 1.0, float pitch = 1.0, float pan = 0.0, bool loop = false);
extern void    stop_sample(int voice_id, float fade_out = 0.0);
extern void    set_sample_volume(int voice_id, float volume, float fade = 0.0);
extern void    set_sample_pitch(int voice_id, float pitch);
extern bool    sample_playing(int voice_id);

// --- Standard MIDI Files (.mid) & Inline MIDI Snippets ---
extern MidiClip! load_midi(string path);
extern MidiClip! load_midi_bytes(binary data);
extern MidiClip! midi_snippet(string notation, float bpm = 120.0);
extern MidiClip  midi_new(int ppq = 480, float bpm = 120.0);
extern void      midi_add_note(MidiClip clip, int channel, int note, float start_beat, float duration_beats, float velocity = 0.85);
extern void      midi_add_cc(MidiClip clip, int channel, int cc, int value, float beat);
extern void      midi_add_program(MidiClip clip, int channel, int program, float beat);
extern void      midi_set_length(MidiClip clip, float beats);
extern void      free_midi(MidiClip clip);
extern int       play_midi(MidiClip clip, int base_track = 0, bool loop = false, float bpm = 0.0, float volume = 1.0, float fade_in = 0.0);
extern void      midi_map_channel(int player_id, int midi_ch, int track);
extern void      midi_drums(int player_id, int midi_ch, bool drums);   // channel 9 plays the drum kit unless told otherwise
extern void      midi_seek(int player_id, float beat);                 // programs and controllers are as if it had played up to there
extern void      midi_pause(int player_id, bool paused = true);        // it stays where it is, silent
extern bool      midi_paused(int player_id);
extern void      midi_speed(int player_id, float speed);               // times the tempo of the clip, 1.0: as written
extern void      midi_transpose(int player_id, int semitones);         // all but the drums, from the next note on
extern void      midi_program(int player_id, int midi_ch, int program); // the channel keeps it, whatever the clip says. -1: gives it back
extern MidiNote[]  midi_notes(MidiClip clip);                          // all of them, by their beat
extern MidiText[]  midi_texts(MidiClip clip);                          // names, lyrics, markers
extern MidiMeter[] midi_meters(MidiClip clip);                         // the first is at beat 0: 4/4 if the clip doesn't say
extern float     midi_seconds(MidiClip clip, float beat);              // when it gets to a beat, with every change of tempo
extern void      stop_midi(int player_id, float fade_out = 0.0);
extern void      set_midi_volume(int player_id, float volume, float fade = 0.0);
extern void      set_midi_bpm(int player_id, float bpm);
extern bool      midi_playing(int player_id);
extern float     midi_beat(int player_id);

// --- Dynamic Music Handler (vertical layers/stems, crossfades, quantized cues) ---
extern void  set_music_bpm(float bpm, int beats_per_bar = 4);
extern float music_bpm();
extern float music_beat();
extern int   music_bar();
extern void  add_sample_layer(string name, Sample s, int track = -1, float volume = 1.0, bool enabled = true, bool sync = true);
extern void  add_midi_layer(string name, MidiClip clip, int base_track = -1, float volume = 1.0, bool enabled = true, bool sync = true);
extern void  set_layer_volume(string name, float volume, float fade_seconds = 0.5);
extern void  set_layer_state(string name, bool active, float fade_seconds = 0.5);
extern void  remove_layer(string name, float fade_seconds = 0.0);
extern void  play_stinger(Sample s, Quantize q = .Beat, int track = -1, float volume = 1.0);
extern void  play_midi_stinger(MidiClip clip, Quantize q = .Beat, int base_track = -1, float volume = 1.0);
extern void  transition_to(string[] active_layers, float fade_seconds = 1.0, Quantize q = .Bar);
extern void  start_music(float fade_in = 0.0);
extern void  stop_music(float fade_out = 0.0);
extern bool  music_playing();

// --- Per-Track & Master Stereo FX Rack (11 FX types, ordered chains, lazy buffers) ---
extern Fx   fx_drive(float drive = 0.4, DriveMode mode = .Tube, float tone = 0.7, float mix = 1.0);
extern Fx   fx_eq(float low_db = 0.0, float mid_db = 0.0, float high_db = 0.0, float low_freq = 120.0, float mid_freq = 1000.0, float high_freq = 6000.0, float mid_q = 1.0);
extern Fx   fx_comp(float threshold_db = -14.0, float ratio = 4.0, float attack = 0.01, float release = 0.12, float makeup_db = 0.0, int sidechain_track = -1, float mix = 1.0);
extern Fx   fx_crush(float bits = 8.0, float downsample = 4.0, float mix = 1.0);
extern Fx   fx_tremolo(float rate = 4.5, float depth = 0.7, float stereo_phase = 0.0, float mix = 1.0);
extern Fx   fx_phaser(float rate = 0.6, float depth = 0.75, float feedback = 0.5, float base_freq = 400.0, int stages = 4, float mix = 0.5);
extern Fx   fx_filter(FilterMode mode = .LowPass12, float cutoff = 1200.0, float resonance = 0.45, float lfo_rate = 0.0, float lfo_depth = 0.0, float env_depth = 0.0, float mix = 1.0, float filter_drive = 0.0);
extern Fx   fx_width(float width = 1.3, float mono_below_hz = 120.0, float mix = 1.0);
extern Fx   fx_delay(float time_l = 0.375, float time_r = 0.375, float feedback = 0.45, float damping = 0.35, bool ping_pong = false, bool tempo_sync = false, float mix = 0.30);
extern Fx   fx_chorus(float rate = 0.8, float depth_ms = 3.5, float base_ms = 12.0, float feedback = 0.15, float mix = 0.45);
extern Fx   fx_flanger(float rate = 0.35, float depth_ms = 2.0, float base_ms = 2.5, float feedback = 0.65, float mix = 0.50);
extern Fx   fx_reverb(float room = 0.72, float damping = 0.40, float wet = 0.32, float pre_delay = 0.015, float low_cut = 120.0);
extern Fx   fx_spatial(float x = 0.0, float y = 0.0, float z = 0.0, float ref_dist = 2.0, float max_dist = 40.0, float rolloff = 1.0, float doppler = 0.0);
extern Fx   fx_pitch(float semitones = 0.0, float cents = 0.0, float mix = 1.0);
extern Fx   fx_shimmer(float room = 0.84, float damping = 0.35, float shimmer = 0.45, float semitones = 12.0, float wet = 0.38);
extern Fx   fx_body(BodyKind kind = .AcousticGuitar, float mix = 1.0);
extern Fx   fx_tape(float wow = 0.35, float flutter = 0.25, float warmth = 0.50, float hiss = 0.12, float crackle = 0.08, float mix = 1.0);
extern Fx   fx_transient(float attack_gain = 0.5, float sustain_gain = 0.0, float mix = 1.0);
extern Fx   fx_limiter(float ceiling_db = -0.5, float release = 0.08, float gain_db = 0.0);
extern Fx   fx_formant(float vowel = 0.0, float shift = 0.0, float resonance = 0.82, float lfo_rate = 0.0, float lfo_depth = 0.0, float mix = 0.85);
extern void set_listener(float x, float y, float z, float yaw = 0.0, float pitch = 0.0);
extern void set_spatial_pos(int track, int fx_id, float x, float y, float z);

extern int  add_fx(int track, Fx fx);                       // append FX to track (>= 0) or master (-1); returns fx_id
extern void set_fx(int track, int fx_id, Fx fx);            // update parameters live without resetting delay/reverb state
extern void bypass_fx(int track, int fx_id, bool bypassed); // fade an FX out or in (10 ms); it forgets its echoes
extern void remove_fx(int track, int fx_id);                // remove one FX slot and free its buffers
extern void clear_fx(int track);                            // remove all FX on track (or -1 for master)
extern int  fx_count(int track);                            // number of FX slots on track (or -1 for master)
extern int  add_master_fx(Fx fx);                           // shorthand for add_fx(-1, fx)
extern void clear_master_fx();                              // shorthand for clear_fx(-1)

// --- Global Mix & Clock ---
extern void  reverb(float room, float damping, float wet);
extern void  master(float volume, float drive = 0.0);
extern void  stop_all();
extern void  set_tick_rate(float hz);
extern int   now();

// --- Audio Analysis & Visualization Taps (track = -1: master, >= 0: tapped track/bus) ---
extern void    tap(int track, bool enabled = true);
extern float[] waveform(int track = -1, int samples = 256, int channel = 0); // 0=mono, 1=left, 2=right
extern float[] spectrum(int track = -1, int bands = 64);                     // log-spaced 0..1 (24 Hz..18 kHz)
extern float[] peaks(int track = -1);                                        // [peak_l, peak_r, rms_l, rms_r]

// --- Offline Rendering (renders stereo interleaved f32 frames without needing audio hardware) ---
extern void    set_offline(bool on);
extern float[] render_offline(int frames);

// --- Tracker Songs (unlimited patterns, unlimited rows, unlimited channels) ---
extern void! pattern(int id, string[] rows);
extern void  play_song(int[] order, int ticks_per_row, bool loop, int base_track = 0);     // the first channel plays on base_track
extern void  stop_song();
extern void  set_speed(int ticks_per_row);
extern void  set_bpm(float bpm, int rows_per_beat);
extern bool  song_playing();
extern int   song_position();
extern int   song_row();
`

// --- Odin host API ----------------------------------------------------------------------

register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:audio", MODULE, "loki_audio")
	bind_natives(vm)
}

shutdown :: proc() {
	if syn == nil do return
	if syn.stream != nil do SDL.DestroyAudioStream(syn.stream)
	reverb_destroy(&syn.rev)
	for &sd in syn.samples {
		if sd.used do delete(sd.data, runtime.heap_allocator())
	}
	delete(syn.samples)
	for &mc in syn.midi_clips {
		if mc.used do midi_clip_delete(&mc)
	}
	delete(syn.midi_clips)
	for &p in syn.patterns {
		for &row in p.rows do delete(row)
		delete(p.rows)
	}
	delete(syn.patterns)
	delete(syn.order)
	music_clear(syn)
	delete(syn.layers)
	delete(syn.music_queue)
	for &tr in syn.tracks {
		fx_chain_destroy(&tr.fx)
		if tr.tap != nil do free(tr.tap, runtime.heap_allocator())
	}
	fx_chain_destroy(&syn.master_fx)
	delete(syn.tracks)
	delete(syn.mix_order)
	delete(syn.timbres)
	delete(syn.timbre_defined)
	delete(syn.voices)
	delete(syn.ks_lines)
	delete(syn.cym_lines)
	delete(syn.flows)
	delete(syn.pipes)
	delete(syn.grains)
	for &cb in syn.wt_custom {
		if cb.used do delete(cb.data, runtime.heap_allocator())
	}
	delete(syn.wt_custom)
	delete(syn.sample_voices)
	delete(syn.midi_players)
	delete(syn.kits)
	delete(syn.drums)
	fx_node_destroy(&syn.chorus)
	delete(syn.events)
	if syn.audio_init do SDL.QuitSubSystem(SDL.INIT_AUDIO)
	free(syn, runtime.heap_allocator())
	syn = nil
}

// --- Engine State -----------------------------------------------------------------------

@(private) Event_Kind :: enum u8 { Note, Release, Release_Note, Slide, Sample }

@(private)
Event :: struct {
	tick:      i64,
	kind:      Event_Kind,
	track:     int,
	note:      f32,
	velocity:  f32,
	sample_id: int,
	pitch:     f32, // of a sample; for .Slide the seconds it takes
	pan:       f32,
	loop:      bool,
}

@(private)
Cell :: struct {
	note: i16, // -1 nothing, -2 release
	inst: i32, // -1 keep
	vol:  i8,  // -1 full
	arp:  u8,  // 0xXY, 0: none
}

@(private)
Pattern :: struct {
	rows: [dynamic][dynamic]Cell,
}

@(private)
Synth :: struct {
	lock:           sync.Mutex,
	stream:         ^SDL.AudioStream,
	audio_init:     bool,
	headless:       bool, // true when running offline or no audio device available
	offline:        bool, // pauses live audio callback for deterministic render_offline()

	// Unlimited dynamic pools
	tracks:         [dynamic]Track,
	timbres:        [dynamic]Timbre,
	timbre_defined: [dynamic]bool,
	voices:         [dynamic]Synth_Voice,
	ks_lines:       [dynamic]KS_Line,
	cym_lines:      [dynamic]Cymbal_Line,
	flows:          [dynamic]Flow,
	pipes:          [dynamic]Pipe_State,
	grains:         [dynamic]Granular_State,
	wt_banks:       [6]WT_Bank_Data,
	wt_custom:      [dynamic]WT_Custom_Bank,
	listener:       Listener_3D,
	samples:        [dynamic]Sample_Data,
	sample_voices:  [dynamic]Sample_Voice,
	midi_clips:     [dynamic]Midi_Clip_Data,
	midi_players:   [dynamic]Midi_Player,
	kits:           [dynamic]Drum_Kit,
	drums:          [dynamic]Drum,
	next_handle_id: int,

	// Dynamic music handler
	music_on:       bool,
	music_bpm:      f64,
	beats_per_bar:  int,
	music_beat:     f64,
	layers:         [dynamic]Music_Layer,
	music_queue:    [dynamic]Queued_Action,

	// Tick clock & scheduled events
	tick_rate:      f64,
	tick_pos:       f64,
	tick:           i64,
	events:         [dynamic]Event,

	// Tracker song player (unlimited patterns/rows/channels)
	patterns:       [dynamic]Pattern,
	order:          [dynamic]int,
	position:       int,
	row:            int,
	row_tick:       int,
	speed:          int,
	song_on:        bool,
	song_base:      int, // the track of its first channel
	song_loop:      bool,

	// Master bus, master FX chain & shared stereo reverb
	master:         f32,
	master_drive:   f32,
	master_fx:      [dynamic]Fx_Node,
	mix_order:      [dynamic]int, // tracks, each before the bus it plays into
	rev:            Reverb,
	chorus:         Fx_Node, // shared, for MIDI channels that ask for it
	chorus_left:    int,     // samples until it has rung out (0: idle)
	master_tap:     Tap_Ring,
}

@(private) syn: ^Synth

@(private)
ensure_engine :: proc(open_audio := true) -> ^Synth {
	if syn != nil {
		if open_audio && syn.stream == nil && !syn.headless && !syn.offline {
			open_audio_stream(syn)
		}
		return syn
	}
	a := runtime.heap_allocator()
	s := new(Synth, a)
	s.tracks         = make([dynamic]Track, 0, 16, a)
	s.timbres        = make([dynamic]Timbre, 0, 32, a)
	s.timbre_defined = make([dynamic]bool, 0, 32, a)
	s.voices         = make([dynamic]Synth_Voice, 0, 64, a)
	s.ks_lines       = make([dynamic]KS_Line, 0, 16, a)
	s.cym_lines      = make([dynamic]Cymbal_Line, 0, 16, a)
	s.flows          = make([dynamic]Flow, 0, 4, a)
	s.pipes          = make([dynamic]Pipe_State, 0, 8, a)
	s.grains         = make([dynamic]Granular_State, 0, 8, a)
	s.wt_custom      = make([dynamic]WT_Custom_Bank, 1, 8, a) // 1-indexed
	wt_init_builtin_banks(&s.wt_banks)
	s.samples        = make([dynamic]Sample_Data, 0, 16, a)
	s.sample_voices  = make([dynamic]Sample_Voice, 0, 32, a)
	s.midi_clips     = make([dynamic]Midi_Clip_Data, 0, 16, a)
	s.midi_players   = make([dynamic]Midi_Player, 0, 16, a)
	s.kits           = make([dynamic]Drum_Kit, 0, 4, a)
	s.drums          = make([dynamic]Drum, 0, 64, a)
	s.layers         = make([dynamic]Music_Layer, 0, 16, a)
	s.music_queue    = make([dynamic]Queued_Action, 0, 16, a)
	s.events         = make([dynamic]Event, 0, 128, a)
	s.patterns       = make([dynamic]Pattern, 0, 16, a)
	s.order          = make([dynamic]int, 0, 32, a)
	s.master_fx      = make([dynamic]Fx_Node, 0, 8, a)
	s.mix_order      = make([dynamic]int, 0, 16, a)

	s.tick_rate = 60
	s.speed = 6
	s.master = 0.8
	s.music_bpm = 120.0
	s.beats_per_bar = 4
	s.tick_pos = RATE / s.tick_rate

	// Seed 4 default tracks so channel 0..3 exist immediately
	for _ in 0 ..< 4 do append(&s.tracks, default_track())

	reverb_init(&s.rev)
	reverb_set(&s.rev, 0.6, 0.5, 0.3)

	syn = s
	if open_audio do open_audio_stream(s)
	return s
}

@(private)
open_audio_stream :: proc(s: ^Synth) {
	if s.stream != nil do return
	s.audio_init = SDL.InitSubSystem(SDL.INIT_AUDIO)
	spec := SDL.AudioSpec{format = .F32, channels = 2, freq = RATE}
	if s.audio_init {
		s.stream = SDL.OpenAudioDeviceStream(SDL.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, audio_callback, nil)
	}
	if s.stream != nil {
		_ = SDL.ResumeAudioStreamDevice(s.stream)
	} else {
		// Fall back gracefully to headless/offline mode (keeps tests & headless servers working!)
		s.headless = true
	}
}

@(private)
ensure_track :: proc(s: ^Synth, idx: int) {
	if idx < 0 do return
	for len(s.tracks) <= idx {
		append(&s.tracks, default_track())
	}
}

@(private)
ensure_timbre :: proc(s: ^Synth, id: int) {
	if id < 0 do return
	for len(s.timbres) <= id {
		append(&s.timbres, default_timbre(.Square))
		append(&s.timbre_defined, false)
	}
}

@(private)
ensure_pattern :: proc(s: ^Synth, id: int) {
	if id < 0 do return
	for len(s.patterns) <= id {
		append(&s.patterns, Pattern{})
	}
}

@(private)
trigger_track_note :: proc(s: ^Synth, track_idx: int, note, velocity: f32, midi_note: i16, player_id := 0, midi_ch: u8 = 0, drum: ^Timbre = nil) -> ^Synth_Voice {
	ensure_track(s, track_idx)
	tr := &s.tracks[track_idx]
	timbre := drum if drum != nil else &tr.timbre
	// In mono mode, reuse the track's active voice (for legato/portamento/tracker feel)
	if timbre.mono && drum == nil {
		for &v in s.voices {
			if v.active && v.track == track_idx {
				voice_start(s, &v, track_idx, timbre^, note, velocity, midi_note, player_id, midi_ch)
				v.arp = tr.arp
				return &v
			}
		}
	}
	// Polyphonic: reuse any inactive voice slot, or append a new one (unlimited polyphony!)
	for &v in s.voices {
		if !v.active {
			voice_start(s, &v, track_idx, timbre^, note, velocity, midi_note, player_id, midi_ch)
			v.arp = tr.arp
			return &v
		}
	}
	nv: Synth_Voice
	nv.ks_slot = -1
	nv.cym_slot = -1
	nv.flow_slot = -1
	nv.pipe_slot = -1
	nv.gran_slot = -1
	voice_start(s, &nv, track_idx, timbre^, note, velocity, midi_note, player_id, midi_ch)
	nv.arp = tr.arp
	append(&s.voices, nv)
	return &s.voices[len(s.voices) - 1]
}

@(private) lock   :: proc() { if syn != nil do sync.mutex_lock(&syn.lock) }
@(private) unlock :: proc() { if syn != nil do sync.mutex_unlock(&syn.lock) }

@(private)
num :: proc(v: loki.Value) -> f32 { return f32(loki.as_float(v)) }

@(private)
track_index :: proc(vm: ^loki.VM, v: loki.Value) -> (int, bool) {
	ch := int(v.i)
	if ch < 0 {
		loki.vm_raise(vm, "audio: track index must be >= 0 (got %d)", ch)
		return 0, false
	}
	return ch, true
}

// --- Native Bindings --------------------------------------------------------------------

@(private)
bind :: proc(vm: ^loki.VM, name: string, p: loki.Native_Proc) {
	loki.vm_bind(vm, name, p, thread_safe = false)
}

@(private)
make_osc_value :: proc(vm: ^loki.VM, o: Osc_Spec) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.Osc")
	loki.struct_set(v, "wave", loki.int_value(i64(o.wave)))
	loki.struct_set(v, "level", loki.float_value(f64(o.level)))
	loki.struct_set(v, "semi", loki.int_value(i64(o.semi)))
	loki.struct_set(v, "detune", loki.float_value(f64(o.detune)))
	loki.struct_set(v, "duty", loki.float_value(f64(o.duty)))
	return v
}

make_fm_op_value :: proc(vm: ^loki.VM, o: FM_Op_Spec) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.FmOp")
	loki.struct_set(v, "wave", loki.int_value(i64(o.wave)))
	loki.struct_set(v, "ratio", loki.float_value(f64(o.ratio)))
	loki.struct_set(v, "detune", loki.float_value(f64(o.detune)))
	loki.struct_set(v, "level", loki.float_value(f64(o.level)))
	loki.struct_set(v, "attack", loki.float_value(f64(o.attack)))
	loki.struct_set(v, "decay", loki.float_value(f64(o.decay)))
	loki.struct_set(v, "sustain", loki.float_value(f64(o.sustain)))
	loki.struct_set(v, "release", loki.float_value(f64(o.release)))
	loki.struct_set(v, "feedback", loki.float_value(f64(o.feedback)))
	loki.struct_set(v, "velocity_sens", loki.float_value(f64(o.velocity_sens)))
	return v
}

@(private)
make_instrument_value :: proc(vm: ^loki.VM, t: Timbre) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.Instrument")
	set_f :: proc(v: loki.Value, name: string, x: f32) { loki.struct_set(v, name, loki.float_value(f64(x))) }
	loki.struct_set(v, "mode", loki.int_value(i64(t.mode)))
	loki.struct_set(v, "wave", loki.int_value(i64(t.oscs[0].wave)))
	set_f(v, "duty", t.oscs[0].duty)
	loki.struct_set(v, "osc1", make_osc_value(vm, t.oscs[0]))
	loki.struct_set(v, "osc2", make_osc_value(vm, t.oscs[1]))
	loki.struct_set(v, "osc3", make_osc_value(vm, t.oscs[2]))
	loki.struct_set(v, "fm_algorithm", loki.int_value(i64(t.fm_algorithm)))
	loki.struct_set(v, "op1", make_fm_op_value(vm, t.fm_ops[0]))
	loki.struct_set(v, "op2", make_fm_op_value(vm, t.fm_ops[1]))
	loki.struct_set(v, "op3", make_fm_op_value(vm, t.fm_ops[2]))
	loki.struct_set(v, "op4", make_fm_op_value(vm, t.fm_ops[3]))
	set_f(v, "ks_decay", t.ks.decay)
	set_f(v, "ks_damping", t.ks.damping)
	set_f(v, "ks_brightness", t.ks.brightness)
	set_f(v, "ks_pick_pos", t.ks.pick_pos)
	set_f(v, "ks_release_damp", t.ks.release_damp)
	set_f(v, "ks_sustain_drive", t.ks.sustain_drive)
	set_f(v, "ks_drum_blend", t.ks.drum_blend)
	loki.struct_set(v, "modal_body", loki.int_value(i64(t.modal.body)))
	set_f(v, "modal_decay", t.modal.decay)
	set_f(v, "modal_hardness", t.modal.hardness)
	set_f(v, "modal_damping", t.modal.damping)
	set_f(v, "modal_strike_pos", t.modal.strike_pos)
	set_f(v, "modal_inharmonicity", t.modal.inharmonicity)
	set_f(v, "modal_pitch_drop", t.modal.pitch_drop)
	set_f(v, "modal_pitch_time", t.modal.pitch_time)
	set_f(v, "modal_snare", t.modal.snare)
	set_f(v, "modal_release_damp", t.modal.release_damp)
	loki.struct_set(v, "particle_kind", loki.int_value(i64(t.particle.kind)))
	set_f(v, "particle_decay", t.particle.decay)
	set_f(v, "particle_density", t.particle.density)
	set_f(v, "particle_resonance", t.particle.resonance)
	set_f(v, "particle_brightness", t.particle.brightness)
	set_f(v, "cymbal_decay", t.cymbal.decay)
	set_f(v, "cymbal_tone", t.cymbal.tone)
	set_f(v, "cymbal_shimmer", t.cymbal.shimmer)
	set_f(v, "cymbal_choke", t.cymbal.choke)
	loki.struct_set(v, "motor_kind", loki.int_value(i64(t.motor.kind)))
	loki.struct_set(v, "motor_cylinders", loki.int_value(i64(t.motor.cylinders)))
	set_f(v, "motor_idle", t.motor.idle)
	set_f(v, "motor_redline", t.motor.redline)
	set_f(v, "motor_rough", t.motor.rough)
	set_f(v, "motor_exhaust", t.motor.exhaust)
	loki.struct_set(v, "air_kind", loki.int_value(i64(t.air.kind)))
	set_f(v, "air_density", t.air.density)
	set_f(v, "air_tone", t.air.tone)
	set_f(v, "air_gust", t.air.gust)
	loki.struct_set(v, "voice_vowel", loki.int_value(i64(t.voice.vowel)))
	set_f(v, "voice_size", t.voice.size)
	set_f(v, "voice_breath", t.voice.breath)
	set_f(v, "voice_growl", t.voice.growl)
	set_f(v, "voice_choir", t.voice.choir)
	set_f(v, "voice_drift", t.voice.drift)
	loki.struct_set(v, "pipe_kind", loki.int_value(i64(t.pipe.kind)))
	set_f(v, "pipe_breath", t.pipe.breath)
	set_f(v, "pipe_pressure", t.pipe.pressure)
	set_f(v, "pipe_reed", t.pipe.reed)
	set_f(v, "pipe_damping", t.pipe.damping)
	loki.struct_set(v, "wt_bank", loki.int_value(i64(t.wt.bank)))
	set_f(v, "wt_pos", t.wt.pos)
	set_f(v, "wt_env", t.wt.env_depth)
	set_f(v, "wt_lfo_rate", t.wt.lfo_rate)
	set_f(v, "wt_lfo_depth", t.wt.lfo_depth)
	loki.struct_set(v, "wt_unison", loki.int_value(i64(t.wt.unison)))
	set_f(v, "wt_detune", t.wt.detune)
	set_f(v, "wt_spread", t.wt.spread)
	loki.struct_set(v, "wt_custom_id", loki.int_value(i64(t.wt.custom_id)))
	loki.struct_set(v, "gran_sample_id", loki.int_value(i64(t.gran.sample_id)))
	set_f(v, "gran_pos", t.gran.pos)
	set_f(v, "gran_speed", t.gran.speed)
	set_f(v, "gran_size", t.gran.grain_size)
	set_f(v, "gran_density", t.gran.density)
	set_f(v, "gran_spray", t.gran.spray)
	set_f(v, "gran_pitch_jitter", t.gran.pitch_jitter)
	set_f(v, "gran_spread", t.gran.spread)
	set_f(v, "attack", t.attack)
	set_f(v, "hold", t.hold)
	set_f(v, "decay", t.decay)
	set_f(v, "sustain", t.sustain)
	set_f(v, "release", t.release)
	loki.struct_set(v, "amp_env", loki.bool_value(t.amp_env))
	loki.struct_set(v, "filter_mode", loki.int_value(i64(t.filter_mode)))
	set_f(v, "cutoff", t.cutoff)
	set_f(v, "resonance", t.resonance)
	set_f(v, "filter_drive", t.filter_drive)
	set_f(v, "filter_env", t.filter_env)
	set_f(v, "filter_attack", t.filter_attack)
	set_f(v, "filter_decay", t.filter_decay)
	set_f(v, "filter_sustain", t.filter_sustain)
	set_f(v, "filter_release", t.filter_release)
	set_f(v, "key_track", t.key_track)
	set_f(v, "velocity_filter", t.velocity_filter)
	loki.struct_set(v, "exponential", loki.bool_value(t.exponential))
	set_f(v, "decay_track", t.decay_track)
	set_f(v, "volume", t.volume)
	set_f(v, "pan", t.pan)
	set_f(v, "vibrato_rate", t.vibrato_rate)
	set_f(v, "vibrato_depth", t.vibrato_depth)
	set_f(v, "drive", t.drive)
	set_f(v, "cabinet", t.cabinet)
	set_f(v, "reverb", t.reverb)
	loki.struct_set(v, "mono", loki.bool_value(t.mono))
	return v
}

@(private)
make_fx_value :: proc(vm: ^loki.VM, sp: Fx_Spec) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.Fx")
	set_f :: proc(v: loki.Value, name: string, x: f32) { loki.struct_set(v, name, loki.float_value(f64(x))) }
	loki.struct_set(v, "type", loki.int_value(i64(sp.type)))
	loki.struct_set(v, "bypass", loki.bool_value(sp.bypass))
	set_f(v, "mix", sp.mix)
	set_f(v, "drive", sp.drive)
	loki.struct_set(v, "drive_mode", loki.int_value(i64(sp.drive_mode)))
	set_f(v, "tone", sp.tone)
	set_f(v, "low_db", sp.low_db)
	set_f(v, "mid_db", sp.mid_db)
	set_f(v, "high_db", sp.high_db)
	set_f(v, "low_freq", sp.low_freq)
	set_f(v, "mid_freq", sp.mid_freq)
	set_f(v, "high_freq", sp.high_freq)
	set_f(v, "mid_q", sp.mid_q)
	set_f(v, "threshold_db", sp.threshold_db)
	set_f(v, "ratio", sp.ratio)
	set_f(v, "attack", sp.attack)
	set_f(v, "release", sp.release)
	set_f(v, "makeup_db", sp.makeup_db)
	loki.struct_set(v, "sidechain_track", loki.int_value(i64(sp.sidechain_track)))
	set_f(v, "bits", sp.bits)
	set_f(v, "downsample", sp.downsample)
	set_f(v, "rate", sp.rate)
	set_f(v, "depth", sp.depth)
	set_f(v, "stereo_phase", sp.stereo_phase)
	set_f(v, "feedback", sp.feedback)
	set_f(v, "base_freq", sp.base_freq)
	loki.struct_set(v, "stages", loki.int_value(i64(sp.stages)))
	loki.struct_set(v, "filter_mode", loki.int_value(i64(sp.filter_mode)))
	set_f(v, "cutoff", sp.cutoff)
	set_f(v, "resonance", sp.resonance)
	set_f(v, "filter_drive", sp.filter_drive)
	set_f(v, "lfo_rate", sp.lfo_rate)
	set_f(v, "lfo_depth", sp.lfo_depth)
	set_f(v, "env_depth", sp.env_depth)
	set_f(v, "width", sp.width)
	set_f(v, "mono_below_hz", sp.mono_below_hz)
	set_f(v, "time_l", sp.time_l)
	set_f(v, "time_r", sp.time_r)
	set_f(v, "damping", sp.damping)
	loki.struct_set(v, "ping_pong", loki.bool_value(sp.ping_pong))
	loki.struct_set(v, "tempo_sync", loki.bool_value(sp.tempo_sync))
	set_f(v, "depth_ms", sp.depth_ms)
	set_f(v, "base_ms", sp.base_ms)
	set_f(v, "room", sp.room)
	set_f(v, "pre_delay", sp.pre_delay)
	set_f(v, "low_cut", sp.low_cut)
	set_f(v, "pos_x", sp.pos_x)
	set_f(v, "pos_y", sp.pos_y)
	set_f(v, "pos_z", sp.pos_z)
	set_f(v, "ref_dist", sp.ref_dist)
	set_f(v, "max_dist", sp.max_dist)
	set_f(v, "rolloff", sp.rolloff)
	set_f(v, "doppler", sp.doppler)
	set_f(v, "semitones", sp.semitones)
	set_f(v, "cents", sp.cents)
	set_f(v, "shimmer", sp.shimmer)
	loki.struct_set(v, "body_kind", loki.int_value(i64(sp.body_kind)))
	set_f(v, "wow", sp.wow)
	set_f(v, "flutter", sp.flutter)
	set_f(v, "warmth", sp.warmth)
	set_f(v, "hiss", sp.hiss)
	set_f(v, "crackle", sp.crackle)
	set_f(v, "attack_gain", sp.attack_gain)
	set_f(v, "sustain_gain", sp.sustain_gain)
	set_f(v, "ceiling_db", sp.ceiling_db)
	set_f(v, "formant_vowel", sp.formant_vowel)
	set_f(v, "formant_shift", sp.formant_shift)
	return v
}

@(private)
fx_spec_of :: proc(v: loki.Value) -> Fx_Spec {
	if v.kind != .Struct do return default_fx_drive()
	f :: proc(v: loki.Value, name: string) -> f32 {
		x, _ := loki.struct_field(v, name)
		return f32(loki.as_float(x))
	}
	iv :: proc(v: loki.Value, name: string) -> i64 {
		x, _ := loki.struct_field(v, name)
		return loki.as_int(x)
	}
	bv :: proc(v: loki.Value, name: string) -> bool {
		x, _ := loki.struct_field(v, name)
		return loki.as_bool(x)
	}
	t := Fx_Type(clamp(iv(v, "type"), 0, i64(Fx_Type.Formant)))
	sp := Fx_Spec{
		type            = t,
		bypass          = bv(v, "bypass"),
		mix             = clamp(f(v, "mix"), 0, 1),
		drive           = clamp(f(v, "drive"), 0, 1),
		drive_mode      = Drive_Mode(clamp(iv(v, "drive_mode"), 0, i64(Drive_Mode.Foldback))),
		tone            = clamp(f(v, "tone"), 0, 1),
		low_db          = clamp(f(v, "low_db"), -24, 24),
		mid_db          = clamp(f(v, "mid_db"), -24, 24),
		high_db         = clamp(f(v, "high_db"), -24, 24),
		low_freq        = clamp(f(v, "low_freq") if f(v, "low_freq") > 0 else 120.0, 20, 1200),
		mid_freq        = clamp(f(v, "mid_freq") if f(v, "mid_freq") > 0 else 1000.0, 80, 14000),
		high_freq       = clamp(f(v, "high_freq") if f(v, "high_freq") > 0 else 6000.0, 1000, 18000),
		mid_q           = clamp(f(v, "mid_q") if f(v, "mid_q") > 0 else 1.0, 0.2, 10.0),
		threshold_db    = clamp(f(v, "threshold_db"), -60, 0),
		ratio           = clamp(f(v, "ratio") if f(v, "ratio") > 0 else 4.0, 1.0, 40.0),
		attack          = clamp(f(v, "attack") if f(v, "attack") > 0 else 0.01, 0.0005, 0.5),
		release         = clamp(f(v, "release") if f(v, "release") > 0 else 0.12, 0.01, 2.0),
		makeup_db       = clamp(f(v, "makeup_db"), -12, 24),
		sidechain_track = int(iv(v, "sidechain_track")),
		bits            = clamp(f(v, "bits") if f(v, "bits") > 0 else 8.0, 1.0, 24.0),
		downsample      = clamp(f(v, "downsample") if f(v, "downsample") > 0 else 1.0, 1.0, 64.0),
		rate            = clamp(f(v, "rate") if f(v, "rate") > 0 else 1.0, 0.02, 2000.0),
		depth           = clamp(f(v, "depth"), 0, 1),
		stereo_phase    = clamp(f(v, "stereo_phase"), 0, 1),
		feedback        = clamp(f(v, "feedback"), -0.96, 0.96),
		base_freq       = clamp(f(v, "base_freq") if f(v, "base_freq") > 0 else 400.0, 60.0, 4000.0),
		stages          = int(clamp(iv(v, "stages") if iv(v, "stages") > 0 else 4, 2, 6)),
		filter_mode     = Filter_Mode(clamp(iv(v, "filter_mode"), 0, i64(max(Filter_Mode)))),
		cutoff          = clamp(f(v, "cutoff") if f(v, "cutoff") > 0 else 1200.0, 20.0, 18000.0),
		resonance       = clamp(f(v, "resonance"), 0, 0.96),
		filter_drive    = clamp(f(v, "filter_drive"), 0, 1),
		lfo_rate        = clamp(f(v, "lfo_rate"), 0, 20.0),
		lfo_depth       = clamp(f(v, "lfo_depth"), 0, 4.0),
		env_depth       = clamp(f(v, "env_depth"), -4.0, 4.0),
		width           = clamp(f(v, "width"), 0.0, 2.5),
		mono_below_hz   = clamp(f(v, "mono_below_hz"), 0.0, 800.0),
		time_l          = clamp(f(v, "time_l") if f(v, "time_l") > 0 else 0.375, 0.005, 2.0),
		time_r          = clamp(f(v, "time_r") if f(v, "time_r") > 0 else 0.375, 0.005, 2.0),
		damping         = clamp(f(v, "damping"), 0.0, 1.0),
		ping_pong       = bv(v, "ping_pong"),
		tempo_sync      = bv(v, "tempo_sync"),
		depth_ms        = clamp(f(v, "depth_ms"), 0.0, 20.0),
		base_ms         = clamp(f(v, "base_ms") if f(v, "base_ms") > 0 else 12.0, 0.25, 45.0),
		room            = clamp(f(v, "room"), 0, 1),
		pre_delay       = clamp(f(v, "pre_delay"), 0, 0.15),
		low_cut         = clamp(f(v, "low_cut"), 0, 1000.0),
		pos_x           = f(v, "pos_x"),
		pos_y           = f(v, "pos_y"),
		pos_z           = f(v, "pos_z"),
		ref_dist        = clamp(f(v, "ref_dist") if f(v, "ref_dist") > 0 else 2.0, 0.1, 100.0),
		max_dist        = clamp(f(v, "max_dist") if f(v, "max_dist") > 0 else 40.0, 1.0, 2000.0),
		rolloff         = clamp(f(v, "rolloff"), 0.0, 4.0),
		doppler         = clamp(f(v, "doppler"), 0.0, 2.0),
		semitones       = clamp(f(v, "semitones"), -24.0, 24.0),
		cents           = clamp(f(v, "cents"), -100.0, 100.0),
		shimmer         = clamp(f(v, "shimmer"), 0.0, 1.0),
		body_kind       = Body_Kind(clamp(iv(v, "body_kind"), 0, i64(Body_Kind.Underwater))),
		wow             = clamp(f(v, "wow"), 0, 1),
		flutter         = clamp(f(v, "flutter"), 0, 1),
		warmth          = clamp(f(v, "warmth"), 0, 1),
		hiss            = clamp(f(v, "hiss"), 0, 1),
		crackle         = clamp(f(v, "crackle"), 0, 1),
		attack_gain     = clamp(f(v, "attack_gain"), -1.0, 1.0),
		sustain_gain    = clamp(f(v, "sustain_gain"), -1.0, 1.0),
		ceiling_db      = clamp(f(v, "ceiling_db"), -24.0, 0.0),
		formant_vowel   = clamp(f(v, "formant_vowel"), 0.0, 4.0),
		formant_shift   = clamp(f(v, "formant_shift"), -1.0, 1.0),
	}
	return sp
}

@(private)
fx_chain_for :: proc(s: ^Synth, track_idx: int, create := false) -> ^[dynamic]Fx_Node {
	if track_idx < 0 do return &s.master_fx
	if create {
		ensure_track(s, track_idx)
	} else if track_idx >= len(s.tracks) {
		return nil
	}
	return &s.tracks[track_idx].fx
}

@(private)
make_sample_handle :: proc(vm: ^loki.VM, id: int, sd: Sample_Data) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.Sample")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	loki.struct_set(v, "length", loki.float_value(f64(sd.frames) / f64(RATE)))
	loki.struct_set(v, "frames", loki.int_value(i64(sd.frames)))
	loki.struct_set(v, "sample_rate", loki.int_value(i64(sd.src_rate)))
	return v
}

@(private)
make_midi_handle :: proc(vm: ^loki.VM, id: int, mc: ^Midi_Clip_Data) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_audio.MidiClip")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	loki.struct_set(v, "length_beats", loki.float_value(mc.length_beats))
	secs := midi_clip_seconds(mc, mc.length_beats)
	loki.struct_set(v, "length_seconds", loki.float_value(secs))
	loki.struct_set(v, "bpm", loki.float_value(mc.default_bpm))
	loki.struct_set(v, "tracks", loki.int_value(i64(mc.tracks)))
	loki.struct_set(v, "events", loki.int_value(i64(len(mc.events))))
	return v
}

// nil if it was freed. Under the lock.
@(private)
midi_clip_find :: proc(v: loki.Value) -> ^Midi_Clip_Data {
	id := handle_id(v)
	if syn == nil || id < 1 || id > len(syn.midi_clips) || !syn.midi_clips[id - 1].used do return nil
	return &syn.midi_clips[id - 1]
}

@(private)
handle_id :: proc(v: loki.Value) -> int {
	x, ok := loki.struct_field(v, "id")
	return int(loki.as_int(x)) if ok else 0
}

@(private)
bind_natives :: proc(vm: ^loki.VM) {
	// --- Timbres & Tracks ---
	loki.vm_bind(vm, "loki_audio.osc", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		o := default_osc(Wave(clamp(a[0].i, 0, i64(Wave.Off))), clamp(num(a[1]), 0, 1))
		o.semi = f32(clamp(a[2].i, -48, 48))
		o.detune = clamp(num(a[3]), -100, 100)
		d := num(a[4])
		o.duty = d if (d > 0.01 && d < 0.99) else 0.5
		return make_osc_value(vm, o)
	})
	loki.vm_bind(vm, "loki_audio.instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		w := Wave(clamp(a[0].i, 0, i64(Wave.Off)))
		return make_instrument_value(vm, default_timbre(w))
	})
	loki.vm_bind(vm, "loki_audio.analog_timbre", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, default_analog_timbre())
	})
	loki.vm_bind(vm, "loki_audio.fm_op", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		op := default_fm_op(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5]), num(a[6]), num(a[7]))
		return make_fm_op_value(vm, op)
	})
	loki.vm_bind(vm, "loki_audio.fm_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, default_fm_timbre(int(a[0].i)))
	})
	loki.vm_bind(vm, "loki_audio.fm_epiano", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_fm_epiano())
	})
	loki.vm_bind(vm, "loki_audio.fm_bass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_fm_bass())
	})
	loki.vm_bind(vm, "loki_audio.fm_bell", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_fm_bell())
	})
	loki.vm_bind(vm, "loki_audio.fm_brass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_fm_brass())
	})
	loki.vm_bind(vm, "loki_audio.string_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, default_ks_timbre(num(a[0]), num(a[1]), num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.ks_guitar", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_guitar())
	})
	loki.vm_bind(vm, "loki_audio.ks_nylon", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_nylon())
	})
	loki.vm_bind(vm, "loki_audio.ks_harp", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_harp())
	})
	loki.vm_bind(vm, "loki_audio.ks_bass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_bass())
	})
	loki.vm_bind(vm, "loki_audio.ks_koto", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_koto())
	})
	loki.vm_bind(vm, "loki_audio.ks_snare", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_snare())
	})
	loki.vm_bind(vm, "loki_audio.ks_tabla", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_ks_tabla())
	})
	// Modal percussion
	loki.vm_bind(vm, "loki_audio.modal_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		body := Modal_Body(clamp(a[0].i, 0, i64(Modal_Body.Bell)))
		return make_instrument_value(vm, default_modal_timbre(body, num(a[1]), num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.modal_kick", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_kick())
	})
	loki.vm_bind(vm, "loki_audio.modal_snare", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_snare())
	})
	loki.vm_bind(vm, "loki_audio.modal_tom", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_tom())
	})
	loki.vm_bind(vm, "loki_audio.modal_timpani", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_timpani())
	})
	loki.vm_bind(vm, "loki_audio.modal_conga", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_conga())
	})
	loki.vm_bind(vm, "loki_audio.modal_marimba", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_marimba())
	})
	loki.vm_bind(vm, "loki_audio.modal_vibraphone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_vibraphone())
	})
	loki.vm_bind(vm, "loki_audio.modal_woodblock", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_woodblock())
	})
	loki.vm_bind(vm, "loki_audio.modal_cowbell", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_cowbell())
	})
	loki.vm_bind(vm, "loki_audio.modal_bell", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_modal_bell())
	})
	// PhISEM particle percussion
	loki.vm_bind(vm, "loki_audio.motor_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(Motor_Kind(clamp(a[0].i, 0, i64(max(Motor_Kind)))), int(a[1].i), num(a[2]), num(a[3]), num(a[4]), num(a[5])))
	})
	loki.vm_bind(vm, "loki_audio.motor_car", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Combustion, 4, 850, 7000, 0.25, 0.45))
	})
	loki.vm_bind(vm, "loki_audio.motor_truck", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Combustion, 6, 550, 2400, 0.35, 0.25))
	})
	loki.vm_bind(vm, "loki_audio.motor_bike", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Combustion, 2, 1000, 9500, 0.75, 0.8))
	})
	loki.vm_bind(vm, "loki_audio.motor_electric", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Electric, 6, 250, 13000, 0.1, 0.5))
	})
	loki.vm_bind(vm, "loki_audio.motor_jet", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Turbine, 11, 7000, 24000, 0.2, 0.6))
	})
	loki.vm_bind(vm, "loki_audio.motor_propeller", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Rotor, 3, 700, 2500, 0.1, 0.6))
	})
	loki.vm_bind(vm, "loki_audio.motor_helicopter", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, motor_timbre(.Rotor, 4, 180, 330, 0.12, 0.5))
	})
	loki.vm_bind(vm, "loki_audio.air_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(Air_Kind(clamp(a[0].i, 0, i64(max(Air_Kind)))), num(a[1]), num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.air_wind", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Wind, 0.5, 0.45, 0.6))
	})
	loki.vm_bind(vm, "loki_audio.air_rain", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Rain, 0.6, 0.55, 0.2))
	})
	loki.vm_bind(vm, "loki_audio.air_fire", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Fire, 0.5, 0.5, 0.4))
	})
	loki.vm_bind(vm, "loki_audio.air_stream", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Stream, 0.5, 0.45, 0.25))
	})
	loki.vm_bind(vm, "loki_audio.air_steam", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Steam, 0.5, 0.5, 0.4))
	})
	loki.vm_bind(vm, "loki_audio.air_surf", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, air_timbre(.Surf, 0.5, 0.5, 0.5))
	})
	loki.vm_bind(vm, "loki_audio.voice_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, voice_timbre(Vowel(clamp(a[0].i, 0, i64(max(Vowel)))), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5])))
	})
	loki.vm_bind(vm, "loki_audio.voice_choir", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_voice_choir())
	})
	loki.vm_bind(vm, "loki_audio.voice_solo", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_voice_solo())
	})
	loki.vm_bind(vm, "loki_audio.voice_robot", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, voice_timbre(.Ah, 1.0, 0, 0.1, 0, 0))
	})
	loki.vm_bind(vm, "loki_audio.voice_monster", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_voice_monster())
	})
	loki.vm_bind(vm, "loki_audio.particle_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		kind := Particle_Kind(clamp(a[0].i, 0, i64(Particle_Kind.Rainstick)))
		return make_instrument_value(vm, default_particle_timbre(kind, num(a[1]), num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.phisem_maraca", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_phisem_maraca())
	})
	loki.vm_bind(vm, "loki_audio.phisem_tambourine", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_phisem_tambourine())
	})
	loki.vm_bind(vm, "loki_audio.phisem_cabasa", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_phisem_cabasa())
	})
	loki.vm_bind(vm, "loki_audio.phisem_chimes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_phisem_chimes())
	})
	loki.vm_bind(vm, "loki_audio.phisem_rainstick", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_phisem_rainstick())
	})
	// Dispersive metallic cymbals & hi-hats
	loki.vm_bind(vm, "loki_audio.cymbal_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, default_cymbal_timbre(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.cymbal_hihat_closed", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_cymbal_hihat_closed())
	})
	loki.vm_bind(vm, "loki_audio.cymbal_hihat_open", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_cymbal_hihat_open())
	})
	loki.vm_bind(vm, "loki_audio.cymbal_ride", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_cymbal_ride())
	})
	loki.vm_bind(vm, "loki_audio.cymbal_crash", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_cymbal_crash())
	})
	// Physical Blown Pipe, Reed & Brass
	loki.vm_bind(vm, "loki_audio.pipe_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		kind := Pipe_Kind(clamp(a[0].i, 0, i64(Pipe_Kind.Ocarina)))
		return make_instrument_value(vm, default_pipe_timbre(kind, num(a[1]), num(a[2]), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.pipe_flute", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_pipe_flute())
	})
	loki.vm_bind(vm, "loki_audio.pipe_clarinet", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_pipe_clarinet())
	})
	loki.vm_bind(vm, "loki_audio.pipe_sax", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_pipe_sax())
	})
	loki.vm_bind(vm, "loki_audio.pipe_brass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_pipe_brass())
	})
	loki.vm_bind(vm, "loki_audio.pipe_ocarina", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_pipe_ocarina())
	})
	// 2D Morphing Wavetable + Stereo Unison
	loki.vm_bind(vm, "loki_audio.wavetable_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		bank := Wavetable_Bank(clamp(a[0].i, 0, i64(Wavetable_Bank.Custom)))
		return make_instrument_value(vm, default_wt_timbre(bank, num(a[1]), int(a[2].i), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.wt_supersaw", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_wt_supersaw())
	})
	loki.vm_bind(vm, "loki_audio.wt_pad", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_wt_pad())
	})
	loki.vm_bind(vm, "loki_audio.wt_bass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_wt_bass())
	})
	loki.vm_bind(vm, "loki_audio.wt_glass", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_wt_glass())
	})
	loki.vm_bind(vm, "loki_audio.wt_organ", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_instrument_value(vm, preset_wt_organ())
	})
	bind(vm, "loki_audio.add_wavetable_bank", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sl := loki.as_slice(a[0])
		nframes := len(sl) / WT_SIZE
		if nframes <= 0 do return loki.int_value(0)
		alloc := runtime.heap_allocator()
		buf := make([]f32, nframes * WT_SIZE, alloc)
		for k in 0 ..< len(buf) do buf[k] = f32(loki.as_float(sl[k]))
		s := ensure_engine()
		lock()
		defer unlock()
		id := len(s.wt_custom)
		append(&s.wt_custom, WT_Custom_Bank{used = true, frames = nframes, data = buf})
		return loki.int_value(i64(id))
	})
	// Granular Sample Cloud Synth
	loki.vm_bind(vm, "loki_audio.granular_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		v := make_instrument_value(vm, default_granular_timbre(sid, num(a[1]), num(a[2]), num(a[3]), num(a[4])))
		loki.struct_set(v, "gran_sample", a[0])
		return v
	})
	loki.vm_bind(vm, "loki_audio.gran_cloud", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		v := make_instrument_value(vm, preset_gran_cloud(sid))
		loki.struct_set(v, "gran_sample", a[0])
		return v
	})
	loki.vm_bind(vm, "loki_audio.gran_freeze", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		v := make_instrument_value(vm, preset_gran_freeze(sid))
		loki.struct_set(v, "gran_sample", a[0])
		return v
	})
	bind(vm, "loki_audio.set_instrument", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		timbre := timbre_of(a[1])
		lock()
		ensure_track(s, tr)
		s.tracks[tr].timbre = timbre
		s.tracks[tr].vowel_set = false
		unlock()
		return {}
	})
	bind(vm, "loki_audio.define", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := int(a[0].i)
		if id < 0 {
			loki.vm_raise(vm, "audio.define: timbre id must be >= 0")
			return {}
		}
		s := ensure_engine()
		timbre := timbre_of(a[1])
		lock()
		ensure_timbre(s, id)
		s.timbres[id] = timbre
		s.timbre_defined[id] = true
		unlock()
		return {}
	})
	bind(vm, "loki_audio.define_drum", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		key := a[0].i
		if key < 0 || key > 127 {
			loki.vm_raise(vm, "audio.define_drum: a key is 0 to 127 (got %d)", key)
			return {}
		}
		s := ensure_engine()
		timbre := timbre_of(a[1])
		timbre.mono = false
		lock()
		drum_define(s, int(max(a[4].i, 0)), int(key), Drum{timbre = timbre, pitch = int(min(a[2].i, 127)), choke = int(max(a[3].i, 0))})
		unlock()
		return {}
	})
	bind(vm, "loki_audio.add_timbre", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		timbre := timbre_of(a[0])
		lock()
		id := len(s.timbres)
		append(&s.timbres, timbre)
		append(&s.timbre_defined, true)
		unlock()
		return loki.int_value(i64(id))
	})
	bind(vm, "loki_audio.add_track", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		tr := default_track()
		if a[0].kind == .Struct do tr.timbre = timbre_of(a[0])
		lock()
		idx := len(s.tracks)
		append(&s.tracks, tr)
		unlock()
		return loki.int_value(i64(idx))
	})
	bind(vm, "loki_audio.track_count", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		n := len(syn.tracks)
		unlock()
		return loki.int_value(i64(n))
	})

	// --- Live Playing & Per-Track Mixer ---
	bind(vm, "loki_audio.note", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule_note(vm, -1, a[0], .Note, f32(a[1].i), num(a[2]))
		return {}
	})
	bind(vm, "loki_audio.note_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule_note(vm, a[0].i, a[1], .Note, f32(a[2].i), num(a[3]))
		return {}
	})
	bind(vm, "loki_audio.release", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule_note(vm, -1, a[0], .Release, 0, 0)
		return {}
	})
	bind(vm, "loki_audio.release_note", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok || syn == nil do return {}
		mn := i16(a[1].i)
		lock()
		for &v in syn.voices {
			if v.active && v.track == tr && v.midi_note == mn do voice_release(&v)
		}
		// A key tapped within one tick: its note is still waiting to start
		if note_waits(syn, tr, mn) {
			append(&syn.events, Event{tick = syn.tick + 1, kind = .Release_Note, track = tr, note = f32(mn)})
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.release_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		schedule_note(vm, a[0].i, a[1], .Release, 0, 0)
		return {}
	})
	bind(vm, "loki_audio.slide", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		target := f32(a[1].i)
		secs := max(num(a[2]), 0.001)
		lock()
		ensure_track(s, tr)
		slide_track(s, tr, target, secs)
		if note_waits(s, tr) {
			append(&s.events, Event{tick = s.tick + 1, kind = .Slide, track = tr, note = target, pitch = secs})
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.arpeggio", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		arp := [2]f32{f32(a[1].i), f32(a[2].i)}
		lock()
		ensure_track(s, tr)
		s.tracks[tr].arp = arp
		for &v in s.voices {
			if v.active && v.track == tr do v.arp = arp
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.vibrato", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].vib_rate = max(num(a[1]), 0)
		s.tracks[tr].vib_depth = num(a[2])
		unlock()
		return {}
	})
	bind(vm, "loki_audio.drive", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].drive = clamp(num(a[1]), 0, 1)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.track_filter", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].cutoff_override = num(a[1])
		if num(a[2]) >= 0 do s.tracks[tr].res_override = clamp(num(a[2]), 0, 1)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.track_reverb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].reverb_send = min(num(a[1]), 1) if num(a[1]) >= 0 else -1
		unlock()
		return {}
	})
	bind(vm, "loki_audio.channel_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		vol := max(num(a[1]), 0)
		lock()
		ensure_track(s, tr)
		s.tracks[tr].volume = vol
		s.tracks[tr].vol_target = vol
		s.tracks[tr].vol_rate = 0
		unlock()
		return {}
	})
	bind(vm, "loki_audio.fade_track", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		target := max(num(a[1]), 0)
		secs := num(a[2])
		lock()
		ensure_track(s, tr)
		t := &s.tracks[tr]
		t.vol_target = target
		if secs <= 0.001 {
			t.volume = target
			t.vol_rate = 0
		} else {
			t.vol_rate = (target - t.volume) / (secs * RATE)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.channel_pan", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].pan = clamp(num(a[1]), -1, 1)
		s.tracks[tr].pan_set = true
		unlock()
		return {}
	})
	bind(vm, "loki_audio.mute_track", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].mute = a[1].b
		unlock()
		return {}
	})
	bind(vm, "loki_audio.solo_track", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		ensure_track(s, tr)
		s.tracks[tr].solo = a[1].b
		unlock()
		return {}
	})
	bind(vm, "loki_audio.throttle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		secs := num(a[3])
		lock()
		defer unlock()
		ensure_track(s, tr)
		t := &s.tracks[tr]
		t.speed_to = clamp(num(a[1]), 0, 1.5)
		t.load_to = clamp(num(a[2]), 0, 1)
		if secs <= 0.001 {
			t.speed, t.load, t.throttle_step = t.speed_to, t.load_to, 0
		} else {
			t.throttle_step = {(t.speed_to - t.speed) / (secs * RATE), (t.load_to - t.load) / (secs * RATE)}
		}
		return {}
	})
	bind(vm, "loki_audio.vowel", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		defer unlock()
		ensure_track(s, tr)
		t := &s.tracks[tr]
		t.vowel = Vowel(clamp(a[1].i, 0, i64(max(Vowel))))
		t.vowel_set = true
		t.vowel_secs = num(a[2])
		return {}
	})
	bind(vm, "loki_audio.route", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok do return {}
		s := ensure_engine()
		lock()
		fine := route_track(s, tr, int(a[1].i))
		unlock()
		if !fine do loki.vm_raise(vm, "audio.route: track %d can't play into track %d: that one already plays into it", tr, int(a[1].i))
		return {}
	})
	bind(vm, "loki_audio.add_bus", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tracks := loki.as_slice(a[0])
		for v in tracks {
			if _, ok := track_index(vm, v); !ok do return {}
		}
		s := ensure_engine()
		lock()
		defer unlock()
		for v in tracks do ensure_track(s, int(v.i))
		bus := len(s.tracks)
		ensure_track(s, bus)
		for v in tracks do route_track(s, int(v.i), bus)
		return loki.int_value(i64(bus))
	})
	bind(vm, "loki_audio.level", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr, ok := track_index(vm, a[0])
		if !ok || syn == nil do return loki.float_value(0)
		lock()
		m: f32 = syn.tracks[tr].meter if tr < len(syn.tracks) else 0
		unlock()
		return loki.float_value(f64(m))
	})
	loki.vm_bind(vm, "loki_audio.note_number", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n, ok := parse_note(loki.as_string(a[0]))
		if !ok {
			return loki.vm_fail(vm, .Invalid, "audio.note_number: '%s' isn't a note (try \"C4\", \"F#3\", \"Bb2\")", loki.as_string(a[0]))
		}
		return loki.int_value(i64(n))
	})

	// --- Wave Samples & Loops ---
	bind(vm, "loki_audio.load_sample", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		data, frames, sr, ok := decode_sample_file(vm, path)
		if !ok {
			return loki.vm_fail(vm, .Failed, "audio.load_sample: could not decode '%s'", path)
		}
		s := ensure_engine()
		lock()
		id := sample_register(s, data, frames, sr)
		sd := s.samples[id - 1]
		unlock()
		return make_sample_handle(vm, id, sd)
	})
	bind(vm, "loki_audio.load_sample_bytes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		raw := loki.as_bytes(a[0])
		data, frames, sr, ok := decode_sample_bytes(raw, a[1].b)
		if !ok {
			return loki.vm_fail(vm, .Invalid, "audio.load_sample_bytes: invalid WAV/OGG data")
		}
		s := ensure_engine()
		lock()
		id := sample_register(s, data, frames, sr)
		sd := s.samples[id - 1]
		unlock()
		return make_sample_handle(vm, id, sd)
	})
	bind(vm, "loki_audio.sample_from_floats", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		items := loki.as_slice(a[0])
		pcm := make([]f32, len(items), context.temp_allocator)
		for x, i in items do pcm[i] = f32(loki.as_float(x))
		ch := int(a[1].i)
		sr := int(a[2].i)
		data, frames := resample_pcm_to_stereo(pcm, ch, sr)
		if frames <= 0 {
			data = make([]f32, 2, runtime.heap_allocator())
			frames = 1
		}
		s := ensure_engine()
		lock()
		id := sample_register(s, data, frames, sr if sr > 0 else RATE)
		sd := s.samples[id - 1]
		unlock()
		return make_sample_handle(vm, id, sd)
	})
	bind(vm, "loki_audio.set_loop_region", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		if syn == nil || sid < 1 do return {}
		lock()
		if sid <= len(syn.samples) && syn.samples[sid - 1].used {
			sd := &syn.samples[sid - 1]
			st := clamp(int(num(a[1]) * RATE), 0, max(sd.frames - 1, 0))
			en := clamp(int(num(a[2]) * RATE), st + 1, sd.frames) if num(a[2]) > 0 else sd.frames
			sd.loop_start = st
			sd.loop_end = en
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.free_sample", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		sample_free_id(syn, handle_id(a[0]))
		unlock()
		return {}
	})
	bind(vm, "loki_audio.play_sample", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		tr, ok := track_index(vm, a[1])
		if !ok do return loki.int_value(0)
		s := ensure_engine()
		lock()
		hid := sample_voice_spawn(s, sid, tr, num(a[2]), num(a[3]), num(a[4]), a[5].b, num(a[6]))
		unlock()
		return loki.int_value(i64(hid))
	})
	bind(vm, "loki_audio.play_sample_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[1])
		tr, ok := track_index(vm, a[2])
		if !ok do return loki.int_value(0)
		s := ensure_engine()
		lock()
		t := a[0].i
		if t <= s.tick do t = s.tick + 1
		append(&s.events, Event{
			tick = t, kind = .Sample, track = tr, sample_id = sid,
			velocity = clamp(num(a[3]), 0, 4), pitch = num(a[4]), pan = num(a[5]), loop = a[6].b,
		})
		unlock()
		return loki.int_value(0)
	})
	bind(vm, "loki_audio.stop_sample", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if sv := sample_voice_find(syn, int(a[0].i)); sv != nil {
			set_sample_voice_fade(sv, 0, num(a[1]), true)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_sample_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if sv := sample_voice_find(syn, int(a[0].i)); sv != nil {
			set_sample_voice_fade(sv, num(a[1]), num(a[2]), false)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_sample_pitch", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if sv := sample_voice_find(syn, int(a[0].i)); sv != nil {
			sv.pitch = clamp(f64(num(a[1])), 0.05, 16.0)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.sample_playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		playing := sample_voice_find(syn, int(a[0].i)) != nil
		unlock()
		return loki.bool_value(playing)
	})

	// --- MIDI Files & Snippets ---
	bind(vm, "loki_audio.load_midi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		clip, err := parse_smf_file(vm, path)
		if err != "" {
			return loki.vm_fail(vm, .Invalid, "audio.load_midi '%s': %s", path, err)
		}
		s := ensure_engine()
		lock()
		id := midi_clip_register(s, clip)
		mc := &s.midi_clips[id - 1]
		unlock()
		return make_midi_handle(vm, id, mc)
	})
	bind(vm, "loki_audio.load_midi_bytes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clip, err := parse_smf_bytes(loki.as_bytes(a[0]))
		if err != "" {
			return loki.vm_fail(vm, .Invalid, "audio.load_midi_bytes: %s", err)
		}
		s := ensure_engine()
		lock()
		id := midi_clip_register(s, clip)
		mc := &s.midi_clips[id - 1]
		unlock()
		return make_midi_handle(vm, id, mc)
	})
	loki.vm_guard_path(vm, "loki_audio.load_sample", .Fs_Open, 0)
	loki.vm_guard_path(vm, "loki_audio.load_midi", .Fs_Open, 0)
	bind(vm, "loki_audio.midi_snippet", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		clip, err := parse_midi_snippet(loki.as_string(a[0]), loki.as_float(a[1]))
		if err != "" {
			return loki.vm_fail(vm, .Invalid, "audio.midi_snippet: %s", err)
		}
		s := ensure_engine()
		lock()
		id := midi_clip_register(s, clip)
		mc := &s.midi_clips[id - 1]
		unlock()
		return make_midi_handle(vm, id, mc)
	})
	bind(vm, "loki_audio.midi_new", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ppq := int(max(a[0].i, 1))
		bpm := loki.as_float(a[1])
		if bpm <= 0 do bpm = 120.0
		clip := Midi_Clip_Data{
			used = true, ppq = ppq, default_bpm = bpm, tracks = 1, length_beats = 4.0,
			events = make([dynamic]Midi_Event, 0, 32, runtime.heap_allocator()),
		}
		s := ensure_engine()
		lock()
		id := midi_clip_register(s, clip)
		mc := &s.midi_clips[id - 1]
		unlock()
		return make_midi_handle(vm, id, mc)
	})
	bind(vm, "loki_audio.midi_add_note", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		if syn == nil || cid < 1 do return {}
		ch := u8(clamp(a[1].i, 0, 15))
		note := u8(clamp(a[2].i, 0, 127))
		start_b := max(loki.as_float(a[3]), 0.0)
		dur_b := max(loki.as_float(a[4]), 0.01)
		vel := clamp(num(a[5]), 0.0, 1.0)
		lock()
		if cid <= len(syn.midi_clips) && syn.midi_clips[cid - 1].used {
			mc := &syn.midi_clips[cid - 1]
			append(&mc.events, Midi_Event{beat = start_b, kind = .Note_On, ch = ch, d1 = note, d2 = u8(vel * 127), val = vel})
			append(&mc.events, Midi_Event{beat = start_b + dur_b, kind = .Note_Off, ch = ch, d1 = note})
			sort_midi_events(&mc.events)
			if start_b + dur_b > mc.length_beats do mc.length_beats = start_b + dur_b
			loki.struct_set(a[0], "length_beats", loki.float_value(mc.length_beats))
			loki.struct_set(a[0], "length_seconds", loki.float_value(midi_clip_seconds(mc, mc.length_beats)))
			loki.struct_set(a[0], "events", loki.int_value(i64(len(mc.events))))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_add_cc", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		if syn == nil || cid < 1 do return {}
		ch := u8(clamp(a[1].i, 0, 15))
		cc := u8(clamp(a[2].i, 0, 127))
		val := u8(clamp(a[3].i, 0, 127))
		beat := max(loki.as_float(a[4]), 0.0)
		lock()
		if cid <= len(syn.midi_clips) && syn.midi_clips[cid - 1].used {
			mc := &syn.midi_clips[cid - 1]
			append(&mc.events, Midi_Event{beat = beat, kind = .CC, ch = ch, d1 = cc, d2 = val})
			sort_midi_events(&mc.events)
			loki.struct_set(a[0], "events", loki.int_value(i64(len(mc.events))))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_add_program", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		if syn == nil || cid < 1 do return {}
		lock()
		if cid <= len(syn.midi_clips) && syn.midi_clips[cid - 1].used {
			mc := &syn.midi_clips[cid - 1]
			append(&mc.events, Midi_Event{beat = max(loki.as_float(a[3]), 0), kind = .Program, ch = u8(clamp(a[1].i, 0, 15)), d1 = u8(clamp(a[2].i, 0, 127))})
			sort_midi_events(&mc.events)
			loki.struct_set(a[0], "events", loki.int_value(i64(len(mc.events))))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_set_length", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		if syn == nil || cid < 1 do return {}
		beats := max(loki.as_float(a[1]), 0.25)
		lock()
		if cid <= len(syn.midi_clips) && syn.midi_clips[cid - 1].used {
			mc := &syn.midi_clips[cid - 1]
			mc.length_beats = beats
			loki.struct_set(a[0], "length_beats", loki.float_value(beats))
			loki.struct_set(a[0], "length_seconds", loki.float_value(midi_clip_seconds(mc, beats)))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.free_midi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		midi_clip_free_id(syn, handle_id(a[0]))
		unlock()
		return {}
	})
	bind(vm, "loki_audio.play_midi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		tr, ok := track_index(vm, a[1])
		if !ok do return loki.int_value(0)
		s := ensure_engine()
		lock()
		hid := midi_player_spawn(s, cid, tr, a[2].b, loki.as_float(a[3]), num(a[4]), num(a[5]))
		unlock()
		return loki.int_value(i64(hid))
	})
	bind(vm, "loki_audio.midi_map_channel", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		ch := int(clamp(a[1].i, 0, 15))
		tr, ok := track_index(vm, a[2])
		if !ok do return {}
		lock()
		ensure_track(syn, tr)
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			mp.ch_map[ch] = tr
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_drums", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			mp.ch[clamp(a[1].i, 0, 15)].drums = a[2].b
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_seek", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			midi_player_release_voices(syn, mp.id)
			midi_player_seek(syn, mp, max(loki.as_float(a[1]), 0))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_pause", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			if a[1].b do midi_player_release_voices(syn, mp.id)
			mp.paused = a[1].b
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_paused", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		mp := midi_player_find(syn, int(a[0].i))
		paused := mp != nil && mp.paused
		unlock()
		return loki.bool_value(paused)
	})
	bind(vm, "loki_audio.midi_speed", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil do mp.speed = clamp(loki.as_float(a[1]), 0.05, 20)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_transpose", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil do mp.transpose = int(clamp(a[1].i, -48, 48))
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_program", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			midi_player_hold(syn, mp, int(clamp(a[1].i, 0, 15)), int(clamp(a[2].i, -1, 127)))
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_notes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		lock()
		clip := midi_clip_find(a[0])
		notes := midi_clip_notes(clip) if clip != nil else nil
		unlock()
		t := vm.prog.type_by_name["loki_audio.MidiNote"]
		vals := make([]loki.Value, len(notes), context.temp_allocator)
		for n, i in notes {
			vals[i] = loki.vm_make_struct_values(vm, t, {
				loki.int_value(i64(n.ch)), loki.int_value(i64(n.key)), loki.float_value(n.beat), loki.float_value(n.length),
				loki.float_value(f64(n.velocity)), loki.int_value(i64(n.program)), loki.int_value(i64(n.trk)),
			})
		}
		return loki.vm_new_slice(vm, "loki_audio.MidiNote", vals)
	})
	bind(vm, "loki_audio.midi_texts", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := vm.prog.type_by_name["loki_audio.MidiText"]
		vals := make([dynamic]loki.Value, context.temp_allocator)
		lock()
		if clip := midi_clip_find(a[0]); clip != nil {
			for x in clip.texts {
				append(&vals, loki.vm_make_struct_values(vm, t, {
					loki.float_value(x.beat), loki.int_value(i64(x.kind) - 1), loki.int_value(i64(x.trk)), loki.vm_string(vm, x.text),
				}))
			}
		}
		unlock()
		return loki.vm_new_slice(vm, "loki_audio.MidiText", vals[:])
	})
	bind(vm, "loki_audio.midi_meters", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := vm.prog.type_by_name["loki_audio.MidiMeter"]
		vals := make([dynamic]loki.Value, context.temp_allocator)
		add :: proc(vm: ^loki.VM, t: ^loki.Type, vals: ^[dynamic]loki.Value, m: Midi_Meter) {
			append(vals, loki.vm_make_struct_values(vm, t, {
				loki.float_value(m.beat), loki.int_value(i64(m.beats)), loki.int_value(i64(m.unit)),
			}))
		}
		lock()
		clip := midi_clip_find(a[0])
		if clip == nil || len(clip.meters) == 0 || clip.meters[0].beat > 0 do add(vm, t, &vals, {0, 4, 4})
		// Some files say it in every track: the last one of a beat counts
		if clip != nil do for m, i in clip.meters {
			if i + 1 < len(clip.meters) && clip.meters[i + 1].beat == m.beat do continue
			add(vm, t, &vals, m)
		}
		unlock()
		return loki.vm_new_slice(vm, "loki_audio.MidiMeter", vals[:])
	})
	bind(vm, "loki_audio.midi_seconds", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		lock()
		clip := midi_clip_find(a[0])
		seconds := midi_clip_seconds(clip, max(loki.as_float(a[1]), 0)) if clip != nil else 0
		unlock()
		return loki.float_value(seconds)
	})
	bind(vm, "loki_audio.stop_midi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			fade := num(a[1])
			set_midi_player_fade(mp, 0, fade, true)
			if fade <= 0.001 do midi_player_release_voices(syn, mp.id)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_midi_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			set_midi_player_fade(mp, num(a[1]), num(a[2]), false)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_midi_bpm", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		bpm := max(loki.as_float(a[1]), 1.0)
		lock()
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil {
			mp.bpm = bpm
			mp.bpm_override = bpm
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.midi_playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		playing := midi_player_find(syn, int(a[0].i)) != nil
		unlock()
		return loki.bool_value(playing)
	})
	bind(vm, "loki_audio.midi_beat", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.float_value(0)
		lock()
		b: f64 = 0
		if mp := midi_player_find(syn, int(a[0].i)); mp != nil do b = mp.beat
		unlock()
		return loki.float_value(b)
	})

	// --- Dynamic Music Handler ---
	bind(vm, "loki_audio.set_music_bpm", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		bpm := clamp(loki.as_float(a[0]), 10.0, 600.0)
		bpb := int(clamp(a[1].i, 1, 32))
		lock()
		s.music_bpm = bpm
		s.beats_per_bar = bpb
		// Keep synced MIDI music layers locked to the transport BPM
		for &l in s.layers {
			if l.kind == .Midi {
				if mp := midi_player_find(s, l.handle_id); mp != nil {
					mp.bpm = bpm
					mp.bpm_override = bpm
				}
			}
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.music_bpm", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.float_value(120)
		lock()
		b := syn.music_bpm
		unlock()
		return loki.float_value(b)
	})
	bind(vm, "loki_audio.music_beat", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.float_value(0)
		lock()
		b := syn.music_beat
		unlock()
		return loki.float_value(b)
	})
	bind(vm, "loki_audio.music_bar", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		bar := int(math.floor(syn.music_beat / f64(max(syn.beats_per_bar, 1))))
		unlock()
		return loki.int_value(i64(bar))
	})
	bind(vm, "loki_audio.add_sample_layer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		name := loki.as_string(a[0])
		sid := handle_id(a[1])
		req_track := int(a[2].i)
		vol := max(num(a[3]), 0)
		enabled := a[4].b
		sync_phase := a[5].b
		s := ensure_engine()
		lock()
		defer unlock()
		tr := req_track
		if tr < 0 {
			tr = len(s.tracks)
			append(&s.tracks, default_track())
		} else {
			ensure_track(s, tr)
		}
		if idx, existing := find_layer(s, name); existing != nil {
			apply_layer_volume(s, existing, 0, 0, true)
			existing.kind = .Sample
			existing.source_id = sid
			existing.track = tr
			existing.volume = vol
			existing.enabled = enabled
			existing.sync = sync_phase
			existing.handle_id = 0
			if s.music_on do start_layer_playback(s, idx, 0)
		} else {
			idx = len(s.layers)
			append(&s.layers, Music_Layer{
				name = strings.clone(name, runtime.heap_allocator()),
				kind = .Sample, source_id = sid, track = tr, volume = vol, enabled = enabled, sync = sync_phase,
			})
			if s.music_on do start_layer_playback(s, idx, 0)
		}
		return {}
	})
	bind(vm, "loki_audio.add_midi_layer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		name := loki.as_string(a[0])
		cid := handle_id(a[1])
		req_track := int(a[2].i)
		vol := max(num(a[3]), 0)
		enabled := a[4].b
		sync_phase := a[5].b
		s := ensure_engine()
		lock()
		defer unlock()
		tr := req_track
		if tr < 0 {
			tr = len(s.tracks)
			append(&s.tracks, default_track())
		} else {
			ensure_track(s, tr)
		}
		if idx, existing := find_layer(s, name); existing != nil {
			apply_layer_volume(s, existing, 0, 0, true)
			existing.kind = .Midi
			existing.source_id = cid
			existing.track = tr
			existing.volume = vol
			existing.enabled = enabled
			existing.sync = sync_phase
			existing.handle_id = 0
			if s.music_on do start_layer_playback(s, idx, 0)
		} else {
			idx = len(s.layers)
			append(&s.layers, Music_Layer{
				name = strings.clone(name, runtime.heap_allocator()),
				kind = .Midi, source_id = cid, track = tr, volume = vol, enabled = enabled, sync = sync_phase,
			})
			if s.music_on do start_layer_playback(s, idx, 0)
		}
		return {}
	})
	bind(vm, "loki_audio.set_layer_volume", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		name := loki.as_string(a[0])
		vol := max(num(a[1]), 0)
		fade := max(num(a[2]), 0)
		lock()
		if _, l := find_layer(syn, name); l != nil {
			l.volume = vol
			if l.enabled do apply_layer_volume(syn, l, vol, fade, false)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_layer_state", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		name := loki.as_string(a[0])
		on := a[1].b
		fade := max(num(a[2]), 0)
		lock()
		if _, l := find_layer(syn, name); l != nil {
			l.enabled = on
			apply_layer_volume(syn, l, l.volume if on else 0.0, fade, false)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.remove_layer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		name := loki.as_string(a[0])
		fade := max(num(a[1]), 0)
		lock()
		if idx, l := find_layer(syn, name); l != nil {
			apply_layer_volume(syn, l, 0, fade, true)
			delete(l.name, runtime.heap_allocator())
			ordered_remove(&syn.layers, idx)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.play_stinger", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sid := handle_id(a[0])
		q := Quantize(clamp(a[1].i, 0, 2))
		req_track := int(a[2].i)
		vol := max(num(a[3]), 0)
		s := ensure_engine()
		lock()
		tr := req_track if req_track >= 0 else 0
		ensure_track(s, tr)
		if !s.music_on || q == .Immediate {
			_ = sample_voice_spawn(s, sid, tr, vol, 1.0, 0.0, false, 0.0)
		} else {
			append(&s.music_queue, Queued_Action{
				target_beat = next_quantized_beat(s, q),
				kind = .Sample_Stinger, source_id = sid, track = tr, volume = vol,
			})
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.play_midi_stinger", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		cid := handle_id(a[0])
		q := Quantize(clamp(a[1].i, 0, 2))
		req_track := int(a[2].i)
		vol := max(num(a[3]), 0)
		s := ensure_engine()
		lock()
		tr := req_track if req_track >= 0 else 0
		ensure_track(s, tr)
		if !s.music_on || q == .Immediate {
			_ = midi_player_spawn(s, cid, tr, false, s.music_bpm, vol, 0.0)
		} else {
			append(&s.music_queue, Queued_Action{
				target_beat = next_quantized_beat(s, q),
				kind = .Midi_Stinger, source_id = cid, track = tr, volume = vol,
			})
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.transition_to", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		items := loki.as_slice(a[0])
		fade := max(num(a[1]), 0)
		q := Quantize(clamp(a[2].i, 0, 2))
		names := make([]string, len(items), runtime.heap_allocator())
		for x, i in items do names[i] = strings.clone(loki.as_string(x), runtime.heap_allocator())
		lock()
		if !s.music_on || q == .Immediate {
			for &l in s.layers {
				want := false
				for nm in names {
					if l.name == nm { want = true; break }
				}
				l.enabled = want
				apply_layer_volume(s, &l, l.volume if want else 0.0, fade, false)
			}
			for nm in names do delete(nm, runtime.heap_allocator())
			delete(names, runtime.heap_allocator())
		} else {
			append(&s.music_queue, Queued_Action{
				target_beat = next_quantized_beat(s, q),
				kind = .Transition, fade = fade, active_names = names,
			})
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.start_music", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		fade := max(num(a[0]), 0)
		lock()
		s.music_on = true
		s.music_beat = 0
		for idx in 0 ..< len(s.layers) {
			start_layer_playback(s, idx, fade)
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.stop_music", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		fade := max(num(a[0]), 0)
		lock()
		syn.music_on = false
		for &act in syn.music_queue do free_queued_action(&act)
		clear(&syn.music_queue)
		for &l in syn.layers {
			apply_layer_volume(syn, &l, 0, fade, true)
			l.handle_id = 0
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.music_playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		on := syn.music_on
		unlock()
		return loki.bool_value(on)
	})

	// --- Per-Track & Master Stereo FX Rack ---
	loki.vm_bind(vm, "loki_audio.fx_drive", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		dm := Drive_Mode(clamp(a[1].i, 0, i64(Drive_Mode.Foldback)))
		return make_fx_value(vm, default_fx_drive(num(a[0]), dm, num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.fx_eq", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_eq(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5]), num(a[6])))
	})
	loki.vm_bind(vm, "loki_audio.fx_comp", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_comp(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), int(a[5].i), num(a[6])))
	})
	loki.vm_bind(vm, "loki_audio.fx_crush", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_crush(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.fx_tremolo", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_tremolo(num(a[0]), num(a[1]), num(a[2]), num(a[3])))
	})
	loki.vm_bind(vm, "loki_audio.fx_phaser", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_phaser(num(a[0]), num(a[1]), num(a[2]), num(a[3]), int(a[4].i), num(a[5])))
	})
	loki.vm_bind(vm, "loki_audio.fx_filter", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		fm := Filter_Mode(clamp(a[0].i, 0, i64(max(Filter_Mode))))
		fd := num(a[7]) if len(a) > 7 else 0
		return make_fx_value(vm, default_fx_filter(fm, num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5]), num(a[6]), fd))
	})
	loki.vm_bind(vm, "loki_audio.fx_width", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_width(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.fx_delay", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_delay(num(a[0]), num(a[1]), num(a[2]), num(a[3]), a[4].b, a[5].b, num(a[6])))
	})
	loki.vm_bind(vm, "loki_audio.fx_chorus", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_chorus(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.fx_flanger", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_flanger(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.fx_reverb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_reverb(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.fx_spatial", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_spatial(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5]), num(a[6])))
	})
	loki.vm_bind(vm, "loki_audio.fx_pitch", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_pitch(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.fx_shimmer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_shimmer(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4])))
	})
	loki.vm_bind(vm, "loki_audio.fx_body", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		bk := Body_Kind(clamp(a[0].i, 0, i64(Body_Kind.Underwater)))
		return make_fx_value(vm, default_fx_body(bk, num(a[1])))
	})
	loki.vm_bind(vm, "loki_audio.fx_tape", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_tape(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5])))
	})
	loki.vm_bind(vm, "loki_audio.fx_transient", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_transient(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.fx_limiter", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_limiter(num(a[0]), num(a[1]), num(a[2])))
	})
	loki.vm_bind(vm, "loki_audio.fx_formant", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_fx_value(vm, default_fx_formant(num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5])))
	})
	bind(vm, "loki_audio.set_listener", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		s.listener = Listener_3D{x = num(a[0]), y = num(a[1]), z = num(a[2]), yaw = num(a[3]), pitch = num(a[4])}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_spatial_pos", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		tr := int(a[0].i)
		fx_id := int(a[1].i)
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return {}
		for &n in chain^ {
			if n.id == fx_id && n.spec.type == .Spatial {
				n.spec.pos_x = num(a[2])
				n.spec.pos_y = num(a[3])
				n.spec.pos_z = num(a[4])
				break
			}
		}
		return {}
	})

	bind(vm, "loki_audio.add_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr := int(a[0].i)
		s := ensure_engine()
		spec := fx_spec_of(a[1])
		lock()
		defer unlock()
		chain := fx_chain_for(s, tr, create = true)
		if chain^ == nil {
			chain^ = make([dynamic]Fx_Node, 0, 4, runtime.heap_allocator())
		}
		s.next_handle_id += 1
		id := s.next_handle_id
		node: Fx_Node
		fx_node_init(&node, id, spec)
		append(chain, node)
		return loki.int_value(i64(id))
	})
	bind(vm, "loki_audio.set_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		tr := int(a[0].i)
		fx_id := int(a[1].i)
		spec := fx_spec_of(a[2])
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return {}
		for &n in chain^ {
			if n.id == fx_id {
				// Preserve buffer state when type matches; re-init if type changed
				if n.spec.type != spec.type {
					fx_node_destroy(&n)
					fx_node_init(&n, fx_id, spec)
				} else {
					fx_node_configure(&n, spec)
				}
				break
			}
		}
		return {}
	})
	bind(vm, "loki_audio.bypass_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		tr := int(a[0].i)
		fx_id := int(a[1].i)
		byp := a[2].b
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return {}
		for &n in chain^ {
			if n.id == fx_id {
				n.spec.bypass = byp
				break
			}
		}
		return {}
	})
	bind(vm, "loki_audio.remove_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		tr := int(a[0].i)
		fx_id := int(a[1].i)
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return {}
		for i := 0; i < len(chain^); i += 1 {
			if chain^[i].id == fx_id {
				fx_node_destroy(&chain^[i])
				ordered_remove(chain, i)
				break
			}
		}
		return {}
	})
	bind(vm, "loki_audio.clear_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		tr := int(a[0].i)
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return {}
		for &n in chain^ do fx_node_destroy(&n)
		clear(chain)
		return {}
	})
	bind(vm, "loki_audio.fx_count", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		tr := int(a[0].i)
		lock()
		defer unlock()
		chain := fx_chain_for(syn, tr)
		if chain == nil do return loki.int_value(0)
		return loki.int_value(i64(len(chain^)))
	})
	bind(vm, "loki_audio.add_master_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		spec := fx_spec_of(a[0])
		lock()
		defer unlock()
		s.next_handle_id += 1
		id := s.next_handle_id
		node: Fx_Node
		fx_node_init(&node, id, spec)
		append(&s.master_fx, node)
		return loki.int_value(i64(id))
	})
	bind(vm, "loki_audio.clear_master_fx", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		for &n in syn.master_fx do fx_node_destroy(&n)
		clear(&syn.master_fx)
		unlock()
		return {}
	})

	// --- Mix, Clock & Offline Rendering ---
	bind(vm, "loki_audio.reverb", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		reverb_set(&s.rev, num(a[0]), num(a[1]), num(a[2]))
		unlock()
		return {}
	})
	bind(vm, "loki_audio.master", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		s.master = max(num(a[0]), 0)
		s.master_drive = clamp(num(a[1]), 0, 1)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.stop_all", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		syn.song_on = false
		syn.music_on = false
		clear(&syn.events)
		for &act in syn.music_queue do free_queued_action(&act)
		clear(&syn.music_queue)
		for &v in syn.voices do voice_release(&v)
		for &sv in syn.sample_voices do sv.active = false
		for &mp in syn.midi_players do mp.active = false
		for &l in syn.layers do l.handle_id = 0
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_tick_rate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		s.tick_rate = clamp(f64(num(a[0])), 1, 1000)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.now", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		t := syn.tick
		unlock()
		return loki.int_value(t)
	})
	bind(vm, "loki_audio.set_offline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		on := a[0].b
		s := ensure_engine(open_audio = !on)
		// SDL is called without our lock: its audio thread holds the device's lock while
		// audio_callback waits for ours, so holding both here could hang
		if on && s.stream != nil do _ = SDL.PauseAudioStreamDevice(s.stream)
		lock()
		s.offline = on
		unlock()
		if !on && s.stream != nil do _ = SDL.ResumeAudioStreamDevice(s.stream)
		if !on && s.stream == nil && !s.headless do open_audio_stream(s)
		return {}
	})
	bind(vm, "loki_audio.render_offline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		frames := int(clamp(a[0].i, 0, RATE * 30))
		s := ensure_engine(open_audio = false)
		buf := make([]f32, frames * 2, context.temp_allocator)
		lock()
		render(buf)
		unlock()
		vals := make([]loki.Value, len(buf), context.temp_allocator)
		for x, i in buf do vals[i] = loki.float_value(f64(x))
		return loki.vm_new_slice(vm, "float", vals)
	})

	// --- Audio Analysis & Visualization Taps ---
	bind(vm, "loki_audio.tap", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr := int(a[0].i)
		if tr < 0 do return {} // master is always tapped
		enabled := a[1].b
		s := ensure_engine(open_audio = false)
		lock()
		ensure_track(s, tr)
		t := &s.tracks[tr]
		if enabled && t.tap == nil {
			t.tap = new(Tap_Ring, runtime.heap_allocator())
		} else if !enabled && t.tap != nil {
			free(t.tap, runtime.heap_allocator())
			t.tap = nil
		}
		unlock()
		return {}
	})
	bind(vm, "loki_audio.waveform", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr := int(a[0].i)
		samples := int(clamp(a[1].i, 1, TAP_SIZE))
		channel := int(a[2].i)
		buf_l := make([]f32, samples, context.temp_allocator)
		buf_r := make([]f32, samples, context.temp_allocator)
		if syn != nil {
			lock()
			if ring := tap_for(syn, tr); ring != nil {
				tap_copy_recent(ring, buf_l, buf_r)
			}
			unlock()
		}
		vals := make([]loki.Value, samples, context.temp_allocator)
		switch channel {
		case 1:  for i in 0 ..< samples do vals[i] = loki.float_value(f64(buf_l[i]))
		case 2:  for i in 0 ..< samples do vals[i] = loki.float_value(f64(buf_r[i]))
		case:    for i in 0 ..< samples do vals[i] = loki.float_value(f64((buf_l[i] + buf_r[i]) * 0.5))
		}
		return loki.vm_new_slice(vm, "float", vals)
	})
	bind(vm, "loki_audio.spectrum", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr := int(a[0].i)
		nb := int(clamp(a[1].i, 4, 256))
		buf_l: [TAP_SIZE]f32
		buf_r: [TAP_SIZE]f32
		has_ring := false
		if syn != nil {
			lock()
			if ring := tap_for(syn, tr); ring != nil {
				tap_copy_recent(ring, buf_l[:], buf_r[:])
				has_ring = true
			}
			unlock()
		}
		bands := make([]f32, nb, context.temp_allocator)
		if has_ring {
			mono: [TAP_SIZE]f32
			for i in 0 ..< TAP_SIZE do mono[i] = (buf_l[i] + buf_r[i]) * 0.5
			compute_spectrum(mono[:], bands)
		}
		vals := make([]loki.Value, nb, context.temp_allocator)
		for x, i in bands do vals[i] = loki.float_value(f64(x))
		return loki.vm_new_slice(vm, "float", vals)
	})
	bind(vm, "loki_audio.peaks", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tr := int(a[0].i)
		pk: [4]f32
		if syn != nil {
			lock()
			if ring := tap_for(syn, tr); ring != nil {
				pk = tap_peaks(ring)
			}
			unlock()
		}
		vals := [4]loki.Value{
			loki.float_value(f64(pk[0])),
			loki.float_value(f64(pk[1])),
			loki.float_value(f64(pk[2])),
			loki.float_value(f64(pk[3])),
		}
		return loki.vm_new_slice(vm, "float", vals[:])
	})

	// --- Unlimited Tracker Songs ---
	bind(vm, "loki_audio.pattern", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := int(a[0].i)
		if id < 0 {
			loki.vm_raise(vm, "audio.pattern: pattern id must be >= 0")
			return {}
		}
		rows := loki.as_slice(a[1])
		p: Pattern
		p.rows = make([dynamic][dynamic]Cell, len(rows), runtime.heap_allocator())
		for r, i in rows {
			cells, err := parse_row(loki.as_string(r))
			if err != "" {
				for &pr in p.rows do delete(pr)
				delete(p.rows)
				return loki.vm_fail(vm, .Invalid, "audio.pattern %d, row %d: %s", id, i, err)
			}
			p.rows[i] = cells
		}
		s := ensure_engine()
		lock()
		ensure_pattern(s, id)
		for &old_r in s.patterns[id].rows do delete(old_r)
		delete(s.patterns[id].rows)
		s.patterns[id] = p
		unlock()
		return {}
	})
	bind(vm, "loki_audio.play_song", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		order := loki.as_slice(a[0])
		if len(order) == 0 {
			loki.vm_raise(vm, "audio.play_song: order needs at least 1 pattern id")
			return {}
		}
		if a[3].i < 0 {
			loki.vm_raise(vm, "audio.play_song: base_track is below 0")
			return {}
		}
		s := ensure_engine()
		lock()
		defer unlock()
		clear(&s.order)
		for x in order {
			id := int(loki.as_int(x))
			if id < 0 || id >= len(s.patterns) || len(s.patterns[id].rows) == 0 {
				s.song_on = false
				loki.vm_raise(vm, "audio.play_song: pattern %d is empty or doesn't exist", id)
				return {}
			}
			append(&s.order, id)
		}
		s.position, s.row, s.row_tick = 0, 0, 0
		s.speed = int(clamp(a[1].i, 1, 255))
		s.song_loop = a[2].b
		s.song_base = int(a[3].i)
		s.song_on = true
		return {}
	})
	bind(vm, "loki_audio.stop_song", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return {}
		lock()
		syn.song_on = false
		for &v in syn.voices do voice_release(&v)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_speed", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		s.speed = int(clamp(a[0].i, 1, 255))
		unlock()
		return {}
	})
	bind(vm, "loki_audio.set_bpm", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := ensure_engine()
		lock()
		rows_per_second := f64(max(num(a[0]), 1)) * f64(max(a[1].i, 1)) / 60.0
		s.tick_rate = clamp(rows_per_second * f64(s.speed), 1, 1000)
		unlock()
		return {}
	})
	bind(vm, "loki_audio.song_playing", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.bool_value(false)
		lock()
		on := syn.song_on
		unlock()
		return loki.bool_value(on)
	})
	bind(vm, "loki_audio.song_position", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		p := syn.position
		unlock()
		return loki.int_value(i64(p))
	})
	bind(vm, "loki_audio.song_row", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if syn == nil do return loki.int_value(0)
		lock()
		r := syn.row
		unlock()
		return loki.int_value(i64(r))
	})
}

// Is there a note (any, or this one) that starts with the next tick? Calls made right
// after note() have to wait for it, or they would find nothing to work on.
@(private)
note_waits :: proc(s: ^Synth, track: int, midi_note: i16 = -1) -> bool {
	for e in s.events {
		if e.kind == .Note && e.track == track && e.tick <= s.tick + 1 && (midi_note < 0 || i16(e.note) == midi_note) do return true
	}
	return false
}

@(private)
slide_track :: proc(s: ^Synth, track: int, target, secs: f32) {
	for &v in s.voices {
		if v.active && v.track == track {
			v.target = target
			v.slide_rate = abs(target - v.note) / (secs * RATE)
		}
	}
}

@(private)
schedule_note :: proc(vm: ^loki.VM, tick: i64, chv: loki.Value, kind: Event_Kind, note, velocity: f32) {
	tr, ok := track_index(vm, chv)
	if !ok do return
	s := ensure_engine()
	lock()
	defer unlock()
	ensure_track(s, tr)
	t := tick
	if t <= s.tick do t = s.tick + 1
	append(&s.events, Event{tick = t, kind = kind, track = tr, note = note, velocity = clamp(velocity, 0, 1)})
}

// --- Script Struct -> Timbre Conversion -------------------------------------------------

@(private)
load_table :: proc(dst: ^[TABLE_SIZE]f32, tv: loki.Value) {
	src := loki.as_slice(tv)
	if len(src) > 0 {
		for k in 0 ..< TABLE_SIZE {
			p := f32(k) / TABLE_SIZE * f32(len(src))
			a := int(p)
			b := (a + 1) % len(src)
			t := p - f32(a)
			dst[k] = f32(loki.as_float(src[a])) * (1 - t) + f32(loki.as_float(src[b])) * t
		}
	} else {
		for k in 0 ..< TABLE_SIZE do dst[k] = math.sin(f32(k) / TABLE_SIZE * 2 * math.PI)
	}
}

@(private)
osc_of :: proc(v: loki.Value) -> Osc_Spec {
	f :: proc(v: loki.Value, name: string) -> f32 {
		x, _ := loki.struct_field(v, name)
		return f32(loki.as_float(x))
	}
	w, _ := loki.struct_field(v, "wave")
	semi, _ := loki.struct_field(v, "semi")
	o := Osc_Spec{
		wave   = Wave(clamp(loki.as_int(w), 0, i64(Wave.Off))),
		level  = clamp(f(v, "level"), 0, 1),
		semi   = f32(clamp(loki.as_int(semi), -48, 48)),
		detune = clamp(f(v, "detune"), -100, 100),
		duty   = f(v, "duty"),
	}
	if o.duty <= 0 || o.duty >= 1 do o.duty = 0.5
	tv, _ := loki.struct_field(v, "table")
	load_table(&o.table, tv)
	return o
}

@(private)
fm_op_of :: proc(v: loki.Value) -> FM_Op_Spec {
	f :: proc(v: loki.Value, name: string) -> f32 {
		x, _ := loki.struct_field(v, name)
		return f32(loki.as_float(x))
	}
	w, _ := loki.struct_field(v, "wave")
	ratio := f(v, "ratio")
	if ratio <= 0 do ratio = 1.0
	op := FM_Op_Spec{
		wave          = Wave(clamp(loki.as_int(w), 0, i64(Wave.Off))),
		ratio         = clamp(ratio, 0.05, 32.0),
		detune        = clamp(f(v, "detune"), -100, 100),
		level         = clamp(f(v, "level"), 0, 1),
		attack        = max(f(v, "attack"), 0.001),
		decay         = max(f(v, "decay"), 0.001),
		sustain       = clamp(f(v, "sustain"), 0, 1),
		release       = max(f(v, "release"), 0.002),
		feedback      = clamp(f(v, "feedback"), 0, 1),
		velocity_sens = clamp(f(v, "velocity_sens"), 0, 1),
	}
	return op
}

@(private)
timbre_of :: proc(v: loki.Value) -> Timbre {
	if v.kind != .Struct do return default_timbre(.Square)
	f :: proc(v: loki.Value, name: string) -> f32 {
		x, _ := loki.struct_field(v, name)
		return f32(loki.as_float(x))
	}
	mode_v, _ := loki.struct_field(v, "mode")
	algo_v, _ := loki.struct_field(v, "fm_algorithm")
	fm, _ := loki.struct_field(v, "filter_mode")
	mono_v, _ := loki.struct_field(v, "mono")
	exp_v, _ := loki.struct_field(v, "exponential")
	env_v, _ := loki.struct_field(v, "amp_env")
	t := Timbre{
		mode           = Synth_Mode(clamp(loki.as_int(mode_v), 0, i64(max(Synth_Mode)))),
		fm_algorithm   = int(clamp(loki.as_int(algo_v), 0, 7)),
		attack         = max(f(v, "attack"), 0),
		hold           = max(f(v, "hold"), 0),
		amp_env        = loki.as_bool(env_v),
		decay          = max(f(v, "decay"), 0),
		sustain        = clamp(f(v, "sustain"), 0, 1),
		release        = max(f(v, "release"), 0),
		filter_mode    = Filter_Mode(clamp(loki.as_int(fm), 0, i64(max(Filter_Mode)))),
		cutoff         = max(f(v, "cutoff"), 0),
		resonance      = clamp(f(v, "resonance"), 0, 1),
		filter_drive   = clamp(f(v, "filter_drive"), 0, 1),
		filter_env     = f(v, "filter_env"),
		filter_attack  = max(f(v, "filter_attack"), 0),
		filter_decay   = max(f(v, "filter_decay"), 0),
		filter_sustain = f(v, "filter_sustain"),
		filter_release = max(f(v, "filter_release"), 0),
		key_track      = clamp(f(v, "key_track"), 0, 1),
		velocity_filter = clamp(f(v, "velocity_filter"), -8, 8),
		exponential    = loki.as_bool(exp_v),
		decay_track    = clamp(f(v, "decay_track"), 0, 1),
		volume         = f(v, "volume"),
		pan            = clamp(f(v, "pan"), -1, 1),
		vibrato_rate   = max(f(v, "vibrato_rate"), 0),
		vibrato_depth  = f(v, "vibrato_depth"),
		drive          = clamp(f(v, "drive"), 0, 1),
		cabinet        = clamp(f(v, "cabinet"), 0, 1),
		reverb         = clamp(f(v, "reverb"), 0, 1),
		mono           = loki.as_bool(mono_v),
	}
	if t.volume <= 0 do t.volume = 1

	// Support both the 3-oscillator API (osc1/osc2/osc3) and legacy single-osc fields (wave/duty/table).
	o1, has1 := loki.struct_field(v, "osc1")
	o2, has2 := loki.struct_field(v, "osc2")
	o3, has3 := loki.struct_field(v, "osc3")

	w_legacy, _ := loki.struct_field(v, "wave")
	duty_legacy := f(v, "duty")
	tv_legacy, _ := loki.struct_field(v, "table")

	if has1 && o1.kind == .Struct {
		t.oscs[0] = osc_of(o1)
		// If user tweaked legacy `inst.duty` / `inst.wave` / `inst.table` on an `instrument()` result,
		// honor it when osc1 wasn't replaced and legacy differs.
		lw := Wave(clamp(loki.as_int(w_legacy), 0, i64(Wave.Off)))
		if lw != t.oscs[0].wave && o2.kind != .Struct {
			t.oscs[0].wave = lw
		}
		if duty_legacy > 0 && duty_legacy < 1 && abs(duty_legacy - 0.5) > 0.001 && abs(t.oscs[0].duty - 0.5) < 0.001 {
			t.oscs[0].duty = duty_legacy
		}
		if len(loki.as_slice(tv_legacy)) > 0 {
			load_table(&t.oscs[0].table, tv_legacy)
		}
	} else {
		lw := Wave(clamp(loki.as_int(w_legacy), 0, i64(Wave.Off)))
		t.oscs[0] = default_osc(lw, 1.0)
		if duty_legacy > 0 && duty_legacy < 1 do t.oscs[0].duty = duty_legacy
		load_table(&t.oscs[0].table, tv_legacy)
	}
	t.oscs[1] = osc_of(o2) if (has2 && o2.kind == .Struct) else default_osc(.Off, 0.0)
	t.oscs[2] = osc_of(o3) if (has3 && o3.kind == .Struct) else default_osc(.Off, 0.0)

	// 4-operator FM fields
	op_names := [4]string{"op1", "op2", "op3", "op4"}
	for k in 0 ..< 4 {
		ov, has_op := loki.struct_field(v, op_names[k])
		if has_op && ov.kind == .Struct {
			t.fm_ops[k] = fm_op_of(ov)
		} else {
			t.fm_ops[k] = default_fm_op(1.0, 0.0)
			t.fm_ops[k].wave = .Off
		}
	}

	// Karplus-Strong fields (apply sensible defaults if user built Instrument{.mode = .String} raw;
	// with a decay set, a brightness of 0 is meant: the dullest pluck)
	ks_dec := f(v, "ks_decay")
	ks_pp  := f(v, "ks_pick_pos")
	t.ks = KS_Spec{
		decay         = clamp(ks_dec if ks_dec > 0 else 0.996, 0.85, 0.9998),
		damping       = clamp(f(v, "ks_damping"), 0, 1),
		brightness    = clamp(f(v, "ks_brightness") if ks_dec > 0 || f(v, "ks_brightness") > 0 else 0.75, 0, 1),
		pick_pos      = clamp(ks_pp if ks_pp > 0 else 0.22, 0.04, 0.50),
		release_damp  = clamp(f(v, "ks_release_damp"), 0, 1),
		sustain_drive = clamp(f(v, "ks_sustain_drive"), 0, 1),
		drum_blend    = clamp(f(v, "ks_drum_blend"), 0, 1),
	}

	// Modal percussion fields
	mb_v, _ := loki.struct_field(v, "modal_body")
	m_dec := f(v, "modal_decay")
	m_sp  := f(v, "modal_strike_pos")
	m_pt  := f(v, "modal_pitch_time")
	t.modal = Modal_Spec{
		body          = Modal_Body(clamp(loki.as_int(mb_v), 0, i64(Modal_Body.Bell))),
		decay         = clamp(m_dec if m_dec > 0 else 0.45, 0.03, 6.0),
		hardness      = clamp(f(v, "modal_hardness"), 0, 1),
		damping       = clamp(f(v, "modal_damping"), 0, 1),
		strike_pos    = clamp(m_sp if m_sp > 0 else 0.28, 0.05, 0.50),
		inharmonicity = clamp(f(v, "modal_inharmonicity"), -0.5, 1.5),
		pitch_drop    = clamp(f(v, "modal_pitch_drop"), 0, 36),
		pitch_time    = clamp(m_pt if m_pt > 0 else 0.035, 0.005, 0.25),
		snare         = clamp(f(v, "modal_snare"), 0, 1),
		release_damp  = clamp(f(v, "modal_release_damp"), 0, 1),
	}

	// PhISEM particle fields
	pk_v, _ := loki.struct_field(v, "particle_kind")
	p_dec  := f(v, "particle_decay")
	p_dens := f(v, "particle_density")
	p_res  := f(v, "particle_resonance")
	t.particle = Particle_Spec{
		kind       = Particle_Kind(clamp(loki.as_int(pk_v), 0, i64(Particle_Kind.Rainstick))),
		decay      = clamp(p_dec if p_dec > 0 else 0.22, 0.04, 4.0),
		density    = clamp(p_dens if p_dens > 0 else 0.35, 0.02, 1.0),
		resonance  = clamp(p_res if p_res > 0 else 0.72, 0.10, 0.99),
		brightness = clamp(f(v, "particle_brightness"), 0, 1),
	}

	// Metallic cymbal / hi-hat fields
	c_dec := f(v, "cymbal_decay")
	t.cymbal = Cymbal_Spec{
		decay   = clamp(c_dec if c_dec > 0 else 0.45, 0.03, 5.0),
		tone    = clamp(f(v, "cymbal_tone"), 0, 1),
		shimmer = clamp(f(v, "cymbal_shimmer"), 0, 1),
		choke   = clamp(f(v, "cymbal_choke"), 0, 1),
	}

	// Engines, weather and voices (sizes and speeds of 0 weren't set: use a plain one)
	motor_v, _ := loki.struct_field(v, "motor_kind")
	cyl_v, _ := loki.struct_field(v, "motor_cylinders")
	cyl, idle, red := int(loki.as_int(cyl_v)), f(v, "motor_idle"), f(v, "motor_redline")
	t.motor = motor_spec(
		Motor_Kind(clamp(loki.as_int(motor_v), 0, i64(max(Motor_Kind)))),
		cyl if cyl > 0 else 4, idle if idle > 0 else 900, red if red > 0 else 7000,
		f(v, "motor_rough"), f(v, "motor_exhaust"),
	)
	air_v, _ := loki.struct_field(v, "air_kind")
	t.air = Air_Spec{
		kind    = Air_Kind(clamp(loki.as_int(air_v), 0, i64(max(Air_Kind)))),
		density = clamp(f(v, "air_density"), 0, 1),
		tone    = clamp(f(v, "air_tone"), 0, 1),
		gust    = clamp(f(v, "air_gust"), 0, 1),
	}
	vowel_v, _ := loki.struct_field(v, "voice_vowel")
	size := f(v, "voice_size")
	t.voice = Voice_Spec{
		vowel  = Vowel(clamp(loki.as_int(vowel_v), 0, i64(max(Vowel)))),
		size   = clamp(size if size > 0 else 1, 0.4, 2.5),
		breath = clamp(f(v, "voice_breath"), 0, 1),
		growl  = clamp(f(v, "voice_growl"), 0, 1),
		choir  = clamp(f(v, "voice_choir"), 0, 1),
		drift  = clamp(f(v, "voice_drift"), 0, 1),
	}

	// Physical Blown Pipe / Reed / Brass
	pk2_v, _ := loki.struct_field(v, "pipe_kind")
	p_pres := f(v, "pipe_pressure")
	t.pipe = Pipe_Spec{
		kind     = Pipe_Kind(clamp(loki.as_int(pk2_v), 0, i64(Pipe_Kind.Ocarina))),
		breath   = clamp(f(v, "pipe_breath"), 0, 1),
		pressure = clamp(p_pres if p_pres > 0 else 0.72, 0.1, 1.0),
		reed     = clamp(f(v, "pipe_reed"), 0, 1),
		damping  = clamp(f(v, "pipe_damping"), 0, 1),
	}

	// 2D Morphing Wavetable + Stereo Unison
	wtb_v, _ := loki.struct_field(v, "wt_bank")
	wtu_v, _ := loki.struct_field(v, "wt_unison")
	wtc_v, _ := loki.struct_field(v, "wt_custom_id")
	uni := int(loki.as_int(wtu_v))
	t.wt = Wavetable_Spec{
		bank      = Wavetable_Bank(clamp(loki.as_int(wtb_v), 0, i64(Wavetable_Bank.Custom))),
		pos       = clamp(f(v, "wt_pos"), 0, 1),
		env_depth = clamp(f(v, "wt_env"), -1, 1),
		lfo_rate  = clamp(f(v, "wt_lfo_rate"), 0, 20),
		lfo_depth = clamp(f(v, "wt_lfo_depth"), 0, 1),
		unison    = clamp(uni if uni > 0 else 1, 1, WT_MAX_UNISON),
		detune    = clamp(f(v, "wt_detune"), 0, 60),
		spread    = clamp(f(v, "wt_spread"), 0, 1),
		custom_id = int(loki.as_int(wtc_v)),
	}

	// Granular Sample Cloud Synth
	gs_v, has_gs := loki.struct_field(v, "gran_sample")
	gs_id := handle_id(gs_v) if (has_gs && gs_v.kind == .Struct) else 0
	if gs_id <= 0 {
		gid_v, _ := loki.struct_field(v, "gran_sample_id")
		gs_id = int(loki.as_int(gid_v))
	}
	g_sz := f(v, "gran_size")
	g_dn := f(v, "gran_density")
	t.gran = Granular_Spec{
		sample_id    = gs_id,
		pos          = clamp(f(v, "gran_pos"), 0, 1),
		speed        = clamp(f(v, "gran_speed"), -2, 2),
		grain_size   = clamp(g_sz if g_sz > 0 else 0.09, 0.01, 0.5),
		density      = clamp(g_dn if g_dn > 0 else 18.0, 2, 60),
		spray        = clamp(f(v, "gran_spray"), 0, 1),
		pitch_jitter = clamp(f(v, "gran_pitch_jitter"), 0, 1),
		spread       = clamp(f(v, "gran_spread"), 0, 1),
	}
	return t
}

// --- Notes & Unlimited-Channel Tracker Rows ---------------------------------------------

@(private)
parse_note :: proc(s: string) -> (int, bool) {
	s := strings.trim_space(s)
	if len(s) < 2 do return 0, false
	base: int
	switch s[0] | 0x20 {
	case 'c': base = 0
	case 'd': base = 2
	case 'e': base = 4
	case 'f': base = 5
	case 'g': base = 7
	case 'a': base = 9
	case 'b': base = 11
	case: return 0, false
	}
	rest := s[1:]
	switch rest[0] {
	case '#':
		base += 1
		rest = rest[1:]
	case 'b':
		base -= 1
		rest = rest[1:]
	case '-':
		if len(rest) > 1 && rest[1] != '1' do rest = rest[1:]
	}
	octave, ok := strconv.parse_int(rest, 10)
	if !ok do return 0, false
	n := (octave + 1) * 12 + base
	if n < 0 || n > 127 do return 0, false
	return n, true
}

@(private)
parse_row :: proc(row: string) -> (cells: [dynamic]Cell, err: string) {
	parts := strings.split(row, "|", context.temp_allocator)
	cells = make([dynamic]Cell, len(parts), runtime.heap_allocator())
	for &c in cells do c = Cell{note = -1, inst = -1, vol = -1}
	for part, ch in parts {
		fields := strings.fields(part, context.temp_allocator)
		if len(fields) == 0 do continue
		c := &cells[ch]
		switch fields[0] {
		case ".", "...", "---", "-":
		case "off", "OFF", "===", "^^^":
			c.note = -2
		case:
			n, ok := parse_note(fields[0])
			if !ok {
				delete(cells)
				return nil, fmt_err("'%s' isn't a note", fields[0])
			}
			c.note = i16(n)
		}
		for f in fields[1:] {
			if (f[0] == 'a' || f[0] == 'A') && len(f) == 3 {
				x, xok := strconv.parse_int(f[1:2], 16)
				y, yok := strconv.parse_int(f[2:3], 16)
				if !xok || !yok {
					delete(cells)
					return nil, fmt_err("'%s': arpeggio is a and two hex digits, like a37", f)
				}
				c.arp = u8(x * 16 + y)
				continue
			}
			k, ok := strconv.parse_int(f, 10)
			if !ok {
				delete(cells)
				return nil, fmt_err("'%s' isn't an instrument, volume or effect", f)
			}
			if c.inst < 0 && k >= 0 && f == fields[1] {
				c.inst = i32(k)
			} else if k >= 0 && k <= 64 {
				c.vol = i8(k)
			} else {
				delete(cells)
				return nil, fmt_err("'%s' is out of range (volume 0..64)", f)
			}
		}
	}
	return cells, ""
}

@(private)
fmt_err :: proc(format: string, args: ..any) -> string {
	b := strings.builder_make(context.temp_allocator)
	ai := 0
	for i := 0; i < len(format); i += 1 {
		if format[i] == '%' && i + 1 < len(format) && ai < len(args) {
			switch x in args[ai] {
			case string: strings.write_string(&b, x)
			case int:    strings.write_int(&b, x)
			case:        strings.write_string(&b, "?")
			}
			ai += 1
			i += 1
			continue
		}
		strings.write_byte(&b, format[i])
	}
	return strings.to_string(b)
}

// --- Audio Callback & Master Render Loop ------------------------------------------------

@(private)
audio_callback :: proc "c" (userdata: rawptr, stream: ^SDL.AudioStream, additional, total: c.int) {
	context = runtime.default_context()
	frames := int(additional) / 8
	buf: [512 * 2]f32
	for frames > 0 {
		n := min(frames, 512)
		sync.mutex_lock(&syn.lock)
		render(buf[:n * 2])
		sync.mutex_unlock(&syn.lock)
		_ = SDL.PutAudioStreamData(stream, &buf, c.int(n * 8))
		frames -= n
	}
}

@(private)
toward :: #force_inline proc(at: ^f32, to: f32, step: ^f32) {
	at^ += step^
	if (step^ > 0 && at^ >= to) || (step^ < 0 && at^ <= to) do at^, step^ = to, 0
}

// False if `bus` plays into `track` already, directly or not.
@(private)
route_track :: proc(s: ^Synth, track, bus: int) -> bool {
	if bus < 0 {
		ensure_track(s, track)
		s.tracks[track].out = -1
		return true
	}
	ensure_track(s, max(track, bus))
	for at := bus; at >= 0; at = s.tracks[at].out {
		if at == track do return false
	}
	s.tracks[track].out = bus
	return true
}

// Which order to mix the tracks in, and which of them are heard. Soloing a track is
// soloing what plays into it, and its buses have to let it through.
@(private)
mix_prepare :: proc(s: ^Synth) {
	any_solo := false
	for &tr in s.tracks {
		tr.is_bus = false
		tr.audible = tr.solo
		if tr.solo do any_solo = true
	}
	deepest := 0
	for &tr, i in s.tracks {
		depth := 0
		for at := tr.out; at >= 0; at = s.tracks[at].out {
			depth += 1
			if s.tracks[at].solo do tr.audible = true
			if tr.solo do s.tracks[at].audible = true
		}
		deepest = max(deepest, depth)
		if tr.out >= 0 do s.tracks[tr.out].is_bus = true
	}
	if !any_solo do for &tr in s.tracks do tr.audible = true

	clear(&s.mix_order)
	for depth := deepest; depth >= 0; depth -= 1 {
		for &tr, i in s.tracks {
			d := 0
			for at := tr.out; at >= 0; at = s.tracks[at].out do d += 1
			if d == depth do append(&s.mix_order, i)
		}
	}
}

@(private)
render :: proc(out: []f32) {
	s := syn
	spt := RATE / s.tick_rate

	mix_prepare(s)

	for i := 0; i < len(out); i += 2 {
		// 1. Tick clock (scheduled notes & tracker song)
		if s.tick_pos >= spt {
			s.tick_pos -= spt
			do_tick(s)
		}
		s.tick_pos += 1

		// 2. Dynamic music transport & quantized cues
		music_step(s)

		// 3. MIDI clip players (sample-accurate beat stepping)
		for &mp in s.midi_players {
			if mp.active do midi_player_step(s, &mp)
		}

		// 4. Step per-track volume fades, meter decay, and reset stereo track buses
		for &tr in s.tracks {
			if tr.vol_rate != 0 {
				tr.volume += tr.vol_rate
				if (tr.vol_rate > 0 && tr.volume >= tr.vol_target) ||
				   (tr.vol_rate < 0 && tr.volume <= tr.vol_target) {
					tr.volume = tr.vol_target
					tr.vol_rate = 0
				}
			}
			if tr.throttle_step != 0 {
				toward(&tr.speed, tr.speed_to, &tr.throttle_step[0])
				toward(&tr.load, tr.load_to, &tr.throttle_step[1])
			}
			tr.meter *= 0.9995
			tr.bus_l = 0
			tr.bus_r = 0
			tr.rev_send_acc = 0
			tr.cho_send_acc = 0
		}

		// 5. Polyphonic synth voices (mono & true stereo unison/granular) -> per-track stereo bus
		for &v in s.voices {
			if !v.active do continue
			if v.track < 0 || v.track >= len(s.tracks) {
				v.active = false
				continue
			}
			tr := &s.tracks[v.track]
			vl, vr, send_x := synth_voice_render(s, &v, tr)
			if v.cut_step > 0 {
				v.cut_gain -= v.cut_step
				if v.cut_gain <= 0 {
					voice_end(s, &v)
					continue
				}
				vl *= v.cut_gain
				vr *= v.cut_gain
				send_x *= v.cut_gain
			}
			if vl == 0 && vr == 0 do continue
			rev_amt := tr.reverb_send if tr.reverb_send >= 0 else v.timbre.reverb
			if v.midi_player > 0 {
				mc := midi_controls(s, &v)
				vl *= mc.gain
				vr *= mc.gain
				send_x *= mc.gain
				if mc.reverb >= 0 && tr.reverb_send < 0 do rev_amt = mc.reverb
				tr.cho_send_acc += send_x * mc.chorus
			}
			tr.bus_l += vl
			tr.bus_r += vr
			tr.rev_send_acc += send_x * rev_amt
		}

		// 6. Wave sample & loop voices -> per-track stereo bus
		for &sv in s.sample_voices {
			if !sv.active do continue
			if sv.track < 0 || sv.track >= len(s.tracks) {
				sv.active = false
				continue
			}
			tr := &s.tracks[sv.track]
			sl, sr := sample_voice_render(s, &sv)
			if sl == 0 && sr == 0 do continue
			if tr.pan_set {
				angle := (tr.pan + 1) * math.PI / 4
				sl *= math.cos(angle) * 1.41421356
				sr *= math.sin(angle) * 1.41421356
			}
			tr.bus_l += sl
			tr.bus_r += sr
			rev_amt := tr.reverb_send if tr.reverb_send >= 0 else tr.timbre.reverb
			if rev_amt > 0 do tr.rev_send_acc += (sl + sr) * 0.5 * rev_amt
		}

		// 7. Capture live pre-FX sidechain peak on all tracks (supports muted ghost kicks & any track order)
		// A bus isn't mixed yet: until it is, its level is that of the sample before.
		if len(s.mix_order) != len(s.tracks) do mix_prepare(s) // a song or MIDI file added some
		for &tr in s.tracks {
			if !tr.is_bus do tr.sc_level = max(abs(tr.bus_l), abs(tr.bus_r)) * tr.volume
		}

		// 8. Run per-track distortion & ordered FX chains, apply volume/mute/solo, sum to master bus
		l, r, send, chorus: f32
		for index in s.mix_order {
			tr := &s.tracks[index]
			tl := tr.bus_l
			tr_s := tr.bus_r
			if tr.is_bus {
				tr.sc_level = max(abs(tl), abs(tr_s)) * tr.volume
				if tr.reverb_send >= 0 do tr.rev_send_acc = (tl + tr_s) * 0.70710678 * tr.reverb_send
			}
			before := (tl + tr_s) * 0.5
			changed := false
			if tr.drive > 0 {
				tl = shape(tl, tr.drive)
				tr_s = shape(tr_s, tr.drive)
				changed = true
			}
			if len(tr.fx) > 0 {
				fx_chain_process(s, &tr.fx, &tl, &tr_s)
				changed = true
			}
			if changed {
				// The shared reverb hears the track after its effects, at the share that
				// its notes and samples asked for. Echoes keep the share of the last sound.
				tr.send_env += 0.002 * (abs(tr.rev_send_acc) - tr.send_env)
				tr.mono_env += 0.002 * (abs(before) - tr.mono_env)
				if tr.mono_env > 1e-6 do tr.send_ratio = min(tr.send_env / tr.mono_env, 2)
				tr.rev_send_acc = (tl + tr_s) * 0.5 * tr.send_ratio
			}
			tl *= tr.volume
			tr_s *= tr.volume
			if tr.mute || !tr.audible {
				if tr.tap != nil do tap_push(tr.tap, 0, 0)
				continue
			}
			if tr.tap != nil do tap_push(tr.tap, tl, tr_s)
			peak := max(abs(tl), abs(tr_s))
			if peak > tr.meter do tr.meter = peak
			if tr.out >= 0 {
				bus := &s.tracks[tr.out]
				if bus.pan_set {
					angle := (bus.pan + 1) * math.PI / 4
					tl *= math.cos(angle) * 1.41421356
					tr_s *= math.sin(angle) * 1.41421356
				}
				bus.bus_l += tl
				bus.bus_r += tr_s
				bus.rev_send_acc += tr.rev_send_acc * tr.volume
				bus.cho_send_acc += tr.cho_send_acc * tr.volume
				continue
			}
			l += tl
			r += tr_s
			send += tr.rev_send_acc * tr.volume
			chorus += tr.cho_send_acc * tr.volume
		}
		if chorus != 0 || s.chorus_left > 0 {
			cl, cr := midi_chorus(s, chorus)
			l += cl
			r += cr
		}

		// 9. Shared stereo Freeverb + master volume + master drive + master FX chain + soft clipper
		if send != 0 || s.rev.wet > 0 {
			rl, rr := reverb_sample(&s.rev, send)
			l += rl
			r += rr
		}
		l *= s.master
		r *= s.master
		if s.master_drive > 0 {
			l = shape(l, s.master_drive)
			r = shape(r, s.master_drive)
		}
		if len(s.master_fx) > 0 {
			fx_chain_process(s, &s.master_fx, &l, &r)
		}
		out[i] = soft_clip(l)
		out[i + 1] = soft_clip(r)
		tap_push(&s.master_tap, out[i], out[i + 1])
	}
}

@(private)
do_tick :: proc(s: ^Synth) {
	s.tick += 1

	// Fire scheduled events
	kept := 0
	for k in 0 ..< len(s.events) {
		e := s.events[k]
		if e.tick > s.tick {
			s.events[kept] = e
			kept += 1
			continue
		}
		switch e.kind {
		case .Note:
			trigger_track_note(s, e.track, e.note, e.velocity, i16(e.note))
		case .Release:
			for &v in s.voices {
				if v.active && v.track == e.track do voice_release(&v)
			}
		case .Release_Note:
			for &v in s.voices {
				if v.active && v.track == e.track && v.midi_note == i16(e.note) do voice_release(&v)
			}
		case .Slide:
			slide_track(s, e.track, e.note, e.pitch)
		case .Sample:
			_ = sample_voice_spawn(s, e.sample_id, e.track, e.velocity, e.pitch, e.pan, e.loop, 0.0)
		}
	}
	resize(&s.events, kept)

	// Tracker song progression (unlimited channels & patterns)
	if s.song_on && s.position < len(s.order) {
		if s.row_tick == 0 do play_row(s)
		s.row_tick += 1
		if s.row_tick >= s.speed {
			s.row_tick = 0
			s.row += 1
			pat := &s.patterns[s.order[s.position]]
			if s.row >= len(pat.rows) {
				s.row = 0
				s.position += 1
				if s.position >= len(s.order) {
					s.position = 0
					if !s.song_loop {
						s.song_on = false
						for &v in s.voices do voice_release(&v)
					}
				}
			}
		}
	}

	// Step arpeggios
	for &v in s.voices {
		if v.active && (v.arp[0] != 0 || v.arp[1] != 0) {
			v.arp_step = (v.arp_step + 1) % 3
		}
	}
}

@(private)
play_row :: proc(s: ^Synth) {
	pat := &s.patterns[s.order[s.position]]
	if s.row >= len(pat.rows) do return
	cells := pat.rows[s.row]
	for c, channel in cells {
		ch := s.song_base + channel
		ensure_track(s, ch)
		tr := &s.tracks[ch]
		if c.inst >= 0 && int(c.inst) < len(s.timbres) {
			tr.timbre = s.timbres[c.inst]
			// Tracker channels default to monophonic retrigger so classic 4-ch songs behave identically
			tr.timbre.mono = true
		}
		switch {
		case c.note >= 0:
			vel := f32(c.vol) / 64.0 if c.vol >= 0 else 1.0
			tr.arp = {f32(c.arp >> 4), f32(c.arp & 15)}
			tr.timbre.mono = true
			trigger_track_note(s, ch, f32(c.note), vel, c.note)
		case c.note == -2:
			for &v in s.voices {
				if v.active && v.track == ch do voice_release(&v)
			}
		case c.vol >= 0:
			vel := f32(c.vol) / 64.0
			for &v in s.voices {
				if v.active && v.track == ch do v.velocity = vel
			}
		}
	}
}
