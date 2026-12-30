# HOWTO — Arcade Sounds

`std:audio/sfx` has the sounds that arcade games need: jumps, shots, coins, explosions. It works them out from recipes when the game starts, so there are no sound files. The calls are in [API — `std:audio/sfx`](../API/std/audio.md#stdaudiosfx).

`examples/audio/sfx/sfx.loki` is a board to click through: a row for each kind of sound, a column for each seed. It shows the call for the one you clicked. `apps/platformer` uses them in a game.

## Playing Them

```c
import "std:audio/mixer";
import "std:audio/sfx";

Event ev = {};

bool! init() {
    try window_open("Sounds: J, C, X", 640, 480);
    mixer.init();                                   // the buses first
    sfx.init();                                     // then all sounds, in about a tenth of a second
    return true;
}

bool frame(float dt) {
    mixer.update(dt);
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type != .KeyDown) continue;
        switch (ev.key) {
            case .J: sfx.play(.Jump);
            case .C: sfx.play(.Coin);               // quickly one after the other, they climb
            case .X: sfx.play(.Explosion, 0.8);     // how loud
            default: ;
        }
    }
    set_color(20, 24, 36, 255);
    clear();
    present();
    return true;
}
```

| | |
|---|---|
| The hero | `Jump`, `Land`, `Footstep`, `Laser`, `Hurt`, `Lose`, `Win` |
| The world | `Coin`, `PowerUp`, `Heal`, `Hit`, `Explosion`, `Crumble`, `Whoosh` |
| Menus | `Blip`, `Confirm`, `Deny` |

- Call `sfx.play` as often as you like. The same sound doesn't start twice in a moment, only a few of it are heard at once, and the pitch differs a little each time.
- `Explosion` plays into the bus `LOUD` of `std:audio/mixer`, so music steps back for it. The menu's sounds go to `UI`, and all others to `SFX`: `audio.channel_volume(mixer.SFX, 0.5)` makes them softer together.

## Where They Come From

With a [`std:2d/camera2d`](2d-games.md#a-camera), `play_at` puts a sound to the left or right, by where it happens on the screen. Outside the screen it gets softer, and further away it isn't heard at all.

```c
import "std:2d/camera2d";
import "std:audio/mixer";
import "std:audio/sfx";
import "std:vec2";

void main() {
    mixer.init();
    camera2d.Camera cam = camera2d.top_down(200);
    cam.update(vec2.of(500, 300), vec2.zero(), 0);
    camera2d.View v = cam.begin(1280, 720);
    sfx.play_at(.Hit, vec2.of(400, 300), v);        // on the left
    print(sfx.play_at(.Hit, vec2.of(5000, 300), v));    // -1: too far away
}
```

## Others of Their Kind

Every seed gives another variation, and always the same one. Find those you like with `examples/audio/sfx`, and make a `Clip` of each before the game begins:

```c
import "std:audio/mixer";
import "std:audio/sfx";

void main() {
    mixer.init();
    sfx.Clip rifle = sfx.clip(sfx.sound(.Laser, 3));
    sfx.Clip cannon = sfx.clip(sfx.sound(.Laser, 8) with { volume = 0.6, most = 2, gap = 0.2 });
    rifle.play();
    cannon.play(1, -0.5);                           // from the left

    sfx.use(.Jump, sfx.sound(.Jump, 4));            // sfx.play(.Jump) is this one from now on
    sfx.init(12);                                   // or another set of all of them
}
```

## Your Own

A `Sound` is a plain value. `sfx.plain` fills in what most have in common: the wave, the pitch at the start and at the end, how long it holds and dies away, and how loud it is.

```c
import "loki:audio";
import "std:audio/mixer";
import "std:audio/sfx";

void main() {
    mixer.init();
    // a door: a low saw that rises, with a thump
    sfx.Sound door = sfx.plain(.Saw, 60, 110, 0.3, 0.2, 0.4) with { thump = 0.6, bright = 900, dull = 400, vibrato = 0.6, vibrato_rate = 14 };
    // a secret: notes, in semitones above the first
    sfx.Sound secret = sfx.plain(.Square, 659, 659, 0.6, 0.4, 0.3) with { notes = [0, -1, -6, -14, -15, 1, 5, 9], step = 0.08, duty = 0.25, vary = 0 };
    // wind through a gap: only noise
    sfx.Sound gust = sfx.plain(.Off, 500, 900, 0.1, 0.5, 0.3) with { attack = 0.3, noise = 1, bright = 500, dull = 1500, thin = 300 };
    for (sfx.Sound s : [door, secret, gust]) print(sfx.length_of(s), "seconds,", sfx.render(s).len, "samples");
    sfx.clip(secret).play();
}
```

| To make it | Change |
|---|---|
| higher, or falling | `from`, `to`; and `bend`, below 1 for a quick fall |
| softer in tone | `bright` and `dull`, the filter at the start and at the end; or a `Triangle` or `Sine` |
| thinner, more nasal | `duty` towards 0.1, for a `Square` |
| heavier | `thump`, `punch`, a longer `decay` |
| rough, or broken | `noise`; a fast and wide `vibrato` |
| a melody | `notes` and `step` |

For engines, wind, bells, voices and music there are the instruments of [`loki:audio`](music-synth.md). For 3D weapons, see [`std:3d/shooter3d`](shooter3d.md).
