# HOWTO — Music and Synth

`loki:synth` makes sound from code: notes, instruments and whole songs. For recorded sounds, play WAV files. Every call is in [API — `loki:synth`](../API/synth.md) and [API — `sdl:audio`](../API/sdl_audio.md).

Each example is a whole script. `examples/synth/song.loki` is a full song with a playable keyboard.

## Playing a Note

There are 4 channels, 0 to 3. Each plays one note at a time with the instrument you give it.

```c
import "loki:synth";

Event ev = {};

bool init() {
    if (!window_open("Press Space", 400, 200)) return false;
    synth.set_instrument(0, synth.instrument(.Square));
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Space && !ev.repeat) {
            synth.note(0, synth.note_number("C4"), 1.0);    // channel, note, how hard
        }
        if (ev.type == .KeyUp && ev.key == .Space) synth.release(0);
    }
    set_color(0, 0, 0, 255);
    clear();
    present();
    return true;
}
```

Use events, not `key_down`: `note` starts the sound again every time you call it.

## Making an Instrument

Start from `synth.instrument(wave)`, which already sounds reasonable, and change what you like.

```c
import "loki:synth";

void main() {
    synth.Instrument bell = synth.instrument(.Sine);
    bell.attack = 0.01;             // seconds to full level
    bell.decay = 0.3;               // seconds down to the sustain level
    bell.sustain = 0.4;             // level while the note is held
    bell.release = 0.8;             // seconds to silence after release()
    bell.reverb = 0.3;
    synth.set_instrument(0, bell);

    synth.note(0, 72, 0.8);         // 72 is C5
    sleep(500);
    synth.release(0);
    sleep(1000);                    // let it ring before the program ends
}
```

## A Song

A song is made of patterns. A pattern is a list of rows, and a row has a cell for each channel, separated by `|`. In a cell, the note comes first and the instrument's number second. `.` leaves the channel alone, and `off` releases its note.

```c
import "loki:synth";

void main() {
    synth.define(0, synth.instrument(.Square));
    synth.define(1, synth.instrument(.Triangle));

    synth.pattern(0, [
        "C-4 0 | C-2 1",
        "E-4   | .",
        "G-4   | G-2",
        "off   | .",
    ]);
    synth.pattern(1, [
        "F-4 0 | F-2 1",
        "A-4   | .",
        "C-5   | C-3",
        "off   | .",
    ]);

    synth.set_speed(6);                     // ticks for each row
    synth.set_bpm(120, 4);                  // 4 rows to a beat
    synth.play_song([0, 0, 1, 0], 6, false);   // patterns in order, ticks for each row, repeat or not
    while (synth.song_playing()) sleep(50);
    sleep(500);
}
```

In a game, call `play_song` once with `true` to repeat it. It plays on by itself.

## Sound Effects from Files

```c
import "sdl:audio";

Event ev = {};
audio.Sound jump;

bool init() {
    if (!window_open("Press Space", 400, 200)) return false;
    jump = audio.load("examples/3d/assets/blip.wav");
    if (jump == null) print("no sound:", sdl_error());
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
