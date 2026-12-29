# HOWTO — Water, Snow and Rain

Lakes and seas with waves, shallows and foam, and what the weather leaves on a scene: snow, sand, moss, ash, or a wet shine with puddles. Every call is in [API — `sdl:g3d`](../API/sdl/g3d.md#water) and [API — `std:3d/water`](../API/std/3d.md#std3dwater). `examples/3d/shore.loki` shows all of it, with a key for each; `examples/3d/playground.loki` has a lake, snow (N) and rain (M), and `examples/noise_fly` uses them on its lands.

## A Lake in Your Land

`std:3d/water` asks your land how high it is, so it knows how deep the water is everywhere. It makes water around the camera, and none where there is dry land.

```c
import "sdl:gpu";
import "sdl:g3d";
import "loki:math";
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/water";

const int N = 80;                                   // corners of the land, each way
gpu.Target view;
g3d.Mesh land;
water.Surface lake;
camera3d.Flyer eye = camera3d.flyer(vec3.of(0, 4, 0));
float clock = 0;

float height(float x, float z) { return math.fbm2(x * 0.03, z * 0.03) * 8; }

g3d.Mesh! make_land() {
    float[] v = [];
    int[] at = [];
    for (int j = 0; j < N; j++) for (int i = 0; i < N; i++) {
        float x = (i - N / 2) * 2.0;
        float z = (j - N / 2) * 2.0;
        vec3.Vec3 n = vec3.of(height(x - 1, z) - height(x + 1, z), 2, height(x, z - 1) - height(x, z + 1)).normalized();
        for (float f : [x, height(x, z), z, n.x, n.y, n.z, 0, 0, 0.8, 0.7, 0.5, 1]) v.push(f);
        if (i == N - 1 || j == N - 1) continue;
        int a = j * N + i;
        for (int k : [a, a + N, a + 1, a + 1, a + N, a + N + 1]) at.push(k);
    }
    return g3d.mesh(v, at);
}

bool! init() {
    try window_open_3d("Lake", 960, 600);
    view = try gpu.window_target(4);
    land = try make_land();
    lake = water.surface(height, 0, water.lake());  // its level is 0
    lake.fill(eye.pos);                             // all that can be seen, before the first picture
    return true;
}

bool frame(float dt) {
    Event ev = {};
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    clock += dt;
    eye.move(dt, key_down(.W) ? 1.0 : 0.0, 0);
    lake.update(eye.pos);                           // every frame: a piece or two at a time

    g3d.begin(view, eye.shot().camera(), 150, 190, 220);
    g3d.sun(-0.5, -1, -0.3, 255, 244, 224, 0.9);
    g3d.draw(land, g3d.Transform{}, g3d.material(255, 255, 255));
    lake.draw(clock);                               // after everything that is solid
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

The ground under the water has to be drawn as well: it is what one sees in the shallows. If the land or the level changes, call `clear()`.

## Which Water

`pond`, `lake`, `sea`, `storm` and `swamp` are there to start from. Each is a `g3d.Water`, a class of numbers to change, also while the game runs:

```c
import "sdl:g3d";
import "std:3d/water";

g3d.Water bay() { return water.sea() with { waves = 0.3, to_x = 1.0, to_z = -0.5, foam = 1.5 }; }

// A storm comes up: `much` goes from 0 to 1.
void rougher(water.Surface sea, float much) {
    sea.water.waves = lerp(0.3, 1.8, much);
    sea.water.ripples = lerp(0.8, 1.3, much);
    sea.water.foam = lerp(1.5, 2.5, much);
}
```

- `clear` is how many metres one can see down. It does most for how the water looks, together with the two colours.
- Leave `length` as it is while the water can be seen, or all the waves jump.
- The mesh must have corners enough to show the waves: `size / cells` of `surface` about a quarter of `length`, or less. The small ripples need none.

## Something That Floats

`height` is that of the waves where they are drawn. Ask it at two more places to tilt a boat:

```c
import "sdl:g3d";
import "std:vec3";
import "std:3d/water";

void float_on(water.Surface sea, g3d.Mesh boat, g3d.Material paint, float x, float z, float clock) {
    float y = sea.height(x, z, clock);
    vec3.Vec3 up = vec3.of(y - sea.height(x + 1, z, clock), 1, y - sea.height(x, z + 1, clock));
    g3d.draw(boat, g3d.facing(x, y, z, 0, 0, -1, up.x, up.y, up.z), paint);
}
```

`g3d.splash(x, z, clock, size)` makes rings that spread from a place. Call it once when something falls in, and a few times a second for whoever wades. The last eight are seen. The time has to be the one that you draw the water with.

A swimmer of [`std:3d/player3d`](movement.md) asks for the water in `World.water`: `world.water = fn(vec3.Vec3 p) -> float { return lake.height(p.x, p.z, clock); };`

## What It Reflects

By itself water reflects the picture of `g3d.environment`, or else the sky colour of `begin`. To see the trees of the other shore in it, draw a [mirror](3d-effects.md#reflections) at its level and set `lake.water.mirror = below.texture`. That draws the scene once more. High waves hide what a mirror shows, so a sea does well without.

## Snow, Sand, Moss and Rain

One call after `begin`, and it lies on everything in that pass that looks up: land, roofs, stones and trees, without a change to their materials.

```c
import "sdl:g3d";

g3d.Material hero_paint;
float snow_there = 0;
float rain = 0;

void init_paint() {
    hero_paint = g3d.material(200, 60, 40);
    hero_paint.bare = 1;                            // none on who moves about
}

// in every pass, right after g3d.begin
void weather() {
    g3d.coat(g3d.snow(snow_there));                 // 0: none .. 1: all white
    g3d.wet(rain, 0.5);                             // darker and shining, and half the flat ground in puddles
}

void snow_falls(float dt) { snow_there = min(snow_there + dt / 60, 0.9); }
```

- There are `snow`, `sand`, `moss` and `ash`; a `g3d.Coat` of your own has any colour. With `from` and `over` it starts at a height: snow only on the peaks.
- `bare` of a material keeps it off, wholly at 1 or partly: grass, lava, a floor under a roof, the hero.
- The falling flakes and drops are [`effects.snow` and `effects.rain`](3d-effects.md#weather-and-sparks).

## What It Costs

Nothing, if you don't use it. Water costs about as much as any material with effects on the part of the picture that it covers. `coat` and `wet` make every lit material in the pass one with effects, so on a weak graphics card they are the first to leave out.
