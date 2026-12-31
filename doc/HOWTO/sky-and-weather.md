# HOWTO — Sky, Weather and the Frame of a 3D Game

Day and night, seasons, clouds, rain that turns to snow, storms with lightning, and a ground that stays wet or white. Three modules, and each works without the next:

| Module | What it does |
|---|---|
| [`std:game/weather`](../API/std/game.md#stdgameweather) | works out the hour, the sun and moon, the weather and all colours. No window needed |
| [`std:3d/sky`](../API/std/3d.md#std3dsky) | shows and sounds it: sky, light, fog, rain, bolts, thunder |
| [`std:3d/world`](../API/std/3d.md#std3dworld) | the passes of a frame in the right order: shadows, mirror, picture, bloom |

`examples/3d/sky/sky.loki` shows every hour, season, climate and weather with a key for each. `apps/noise_fly`, `apps/speed` and `apps/daft` are games that use all three.

## A Whole Game's Frame

```c
import "sdl:g3d";
import "std:vec3";
import "std:3d/camera3d";
import "std:audio/mixer";
import "std:game/weather";
import "std:3d/world";

world.World w;
world.Scene scene;
g3d.Mesh ground;
g3d.Mesh tower;
g3d.Material grass;
g3d.Material stone;
camera3d.Flyer eye = camera3d.flyer(vec3.of(0, 4, 22));

bool! init() {
    w = try world.open("Weather", 1280, 720, weather.temperate(), 7);     // 7: the seed
    mixer.init();
    w.hear();                                   // wind, rain and thunder
    ground = g3d.box(400, 1, 400);
    tower = g3d.box(4, 14, 4);
    grass = g3d.material(110, 150, 80);
    stone = g3d.material(170, 165, 155);
    scene = world.Scene{.solid = draw_solid};
    return true;
}

// Called for the shadows and for the picture
void draw_solid() {
    g3d.draw(ground, g3d.at(0, -0.5, 0), grass);
    g3d.draw(tower, g3d.at(0, 7, 0), stone);
}

bool frame(float dt) {
    Event ev = {};
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    eye.move(dt, key_down(.W) ? 1.0 : 0.0, 0);
    g3d.Camera cam = eye.shot().camera();
    w.update(dt, cam);
    w.render(cam, scene);
    builtin_font().draw(w.above.now.clock.text(), 20, 20);        // the HUD
    present();
    return true;
}

void shutdown() { w.free(); }
```

- `w.above` is the sky and `w.above.now` the weather. Change their fields whenever you like.
- `w.update` calls `mixer.update` for you after `w.hear()`. Don't call it twice.
- What is drawn goes into the function it belongs to: `solid` casts shadows; `cutouts` is grass; `see_through` is water first, then glass, smoke and ghosts in any order; `over` is smoke and sparks; `lights` adds lamps to each pass. Leave out what you don't have.
- For a lake that shows the land upside down, set `w.mirror = true` and `w.mirror_height`, and give `w.below.texture` to the water's `mirror`.
- Under the ground, `w.indoors = true` leaves out sky, weather and sun: see [dungeons in 3D](dungeons-in-3d.md).
- `w.fancy = false` leaves out shadows, mirror, wet ground and bloom, for slow machines.
- In a pause, `w.paused = true` stops the hours and the rain, while the music goes on.

## Time

```c
import "std:game/weather";

void set_the_clock(weather.Weather now) {
    now.clock.hour = 6.5;
    now.clock.hour_seconds = 30;        // a day of 12 minutes. 60 at first
    now.clock.day = 95;                 // of 120: winter
    now.clock.latitude = 66;            // far in the north
}
void golden_hour(weather.Weather now) {
    now.clock.hour = weather.hour_at(now.clock, 0.15, true);    // when the evening sun is that low
    now.clock.paused = true;                                    // and there it stays
}
bool lamps_on(weather.Weather now) { return now.air.daylight < 0.3; }
```

+x is east and -z is north, so the sun rises on the right of a camera that looks along -z. `update` returns true at midnight: a new day for shops, crops and the like.

## Weather

It changes by itself, by the odds of its climate, and the same seed always gives the same. To choose:

```c
import "std:game/weather";

void the_storm_begins(weather.Weather now) {
    now.set(.Storm, false, 12);         // 12 seconds until it is there (5), and it stays, until now.free()
}
void at_once(weather.Weather now) { now.set(.Snow, true); }     // and the land is white already
void no_flashes(weather.Weather now) { now.flashes = 0; }
```

- A change that comes by itself takes `now.turning` seconds, 40 at first.
- Rain below freezing is snow. Snow stays until it is warm, and rain leaves a wet ground and puddles for some minutes.
- Lightning flashes at most a few times in ten seconds, but give players a switch: with `flashes` at 0 the sky stays dark, and bolts and thunder remain.
- `now.strike(eye, 90)` is a strike of your own, 90 metres away. Its thunder comes when the sound is there.
- Under a roof, set `w.above.flakes = 0` and `mixer.set_indoors(1)`: rain doesn't know about roofs.
- What moves or is indoors shouldn't turn white: set `bare = 1` on its material.

## A Climate of Your Own

```c
import "std:game/weather";

weather.Climate mars() {
    weather.Climate c = weather.desert();
    c.name = "mars";
    c.warm = -50;
    c.odds = [8, 1, 0, 1, 0, 0, 0, 3, 0];           // of Clear, Cloudy, Overcast, Foggy, Rain, Storm, Snow, Sandstorm, Ash
    c.day.zenith = 0xB08060; c.day.horizon = 0xE0B890;
    c.dusk.horizon = 0x7090B0;                      // its sunsets are blue
    return c;
}
weather.Climate deep_sea() { return weather.haze("sea", 0x1A4E94); }    // no sky at all
```

`horizon` is the colour of the fog too, so far land fades into the sky.

## The Sun Where You Want It

After `w.update`, what will be shown is in `w.above.now.air`. A race whose track must never lie in the dark lights it from above, though the sun is seen at the horizon:

```c
import "std:vec3";
import "std:game/weather";
import "std:3d/world";

void light_from_above(world.World w) {          // between w.update and w.render
    weather.Atmosphere a = w.above.now.air;
    a.light_dir = vec3.of(0.75, -0.55, 0.45).normalized();
    a.light_power = 2;
    w.above.now.air = a;
}
```

## Without std:3d/world

```c
import "sdl:gpu";
import "sdl:g3d";
import "std:vec3";
import "std:game/weather";
import "std:3d/sky";

sky.Sky above;
gpu.Target view;

void! begin_game() {
    view = try gpu.window_target(4);
    above = try sky.sky(weather.weather(weather.nordic(), 3));
}
void draw(g3d.Camera cam, float dt) {
    above.update(dt, vec3.of(cam.x, cam.y, cam.z));     // before the pass
    g3d.begin(view, cam, 0, 0, 0);
    above.apply();                                      // right after begin
    // ... the scene
    above.draw_weather();                               // last
    g3d.end();
}
```

Only the sky, in your own colours, is `g3d.draw_sky`: see [API — `sdl:g3d`](../API/sdl/g3d.md#sky).

## What It Costs

The sky is worked out by the graphics card, so clouds move all the time and nothing is painted on the CPU. For reflections it is drawn again, small. In `apps/noise_fly` the move from a painted sky took about 0.4 ms more a frame at 1280x720 (4.4 to 4.8 ms).
