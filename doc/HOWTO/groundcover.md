# HOWTO — Grass, Reeds and Flowers

`std:3d/groundcover` grows plants on the ground around the camera, as many as there is room for: grass, rushes, reeds, wheat, flowers. They bend in the wind and away from whoever walks through them. Every call is in [API — `std:3d/groundcover`](../API/std/3d.md#std3dgroundcover). `examples/3d/scenes/playground.loki` has a meadow and a lake with it (key V), and `apps/explorer` gives each of its natural lands plants of its own.

For trees and single plants there is [`std:life/foliage`](foliage.md).

## A Meadow

```c
import "sdl:gpu";
import "sdl:g3d";
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/groundcover";

gpu.Target view;
g3d.Mesh land;
groundcover.Cover cover;
camera3d.Flyer eye = camera3d.flyer(vec3.of(0, 2, 0));
float clock = 0;

float height(float x, float z) { return 0; }        // of your land

bool! init() {
    try window_open_3d("Meadow", 960, 600);
    view = try gpu.window_target(4);
    land = g3d.plane(300, 300, 1);
    cover = groundcover.cover(height);
    cover.add(groundcover.grass());
    cover.add(groundcover.flowers(), groundcover.patches(10, 0.3));
    cover.fill(eye.pos);                            // all that can be seen, before the first picture
    return true;
}

bool frame(float dt) {
    Event ev = {};
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    clock += dt;
    eye.move(dt, key_down(.W) ? 1.0 : 0.0, 0);
    cover.update(eye.pos);                          // every frame: new land, a piece at a time

    g3d.wind(1, 0.3, 0.7, clock);
    g3d.begin(view, eye.shot().camera(), 150, 190, 220);
    g3d.sun(-0.5, -1, -0.3, 255, 244, 224, 0.9);
    g3d.draw(land, g3d.Transform{}, g3d.material(96, 128, 72));
    cover.draw();
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

Give the land nearly the colour of the grass: then nobody sees where the grass ends, far away.

## Where It Grows

The second argument of `add` is a density: a function of x and z that gives 0 for nothing up to 1 for all of it. Some are there to be combined, and yours can be anything:

```c
import "loki:math";
import "std:3d/groundcover";

float height(float x, float z) { return math.fbm2(x * 0.02, z * 0.02) * 8; }
float road(float x, float z) { return abs(x) < 4 ? 1.0 : 0.0; }

groundcover.Cover plant() {
    groundcover.Cover c = groundcover.cover(height);
    groundcover.Field dry_land = groundcover.both(groundcover.between(height, 0.3, 50), groundcover.gentle(height));
    groundcover.Field meadow = groundcover.except(dry_land, road);
    c.add(groundcover.grass(), groundcover.both(meadow, groundcover.patches(16, 0.9)));
    c.add(groundcover.reeds(), groundcover.between(height, -0.7, 0));      // along water at 0
    return c;
}
```

What stands where follows from the seed and the place alone. If you come back, it looks as before, and every player of a game on a network sees the same. If the land or a density changes, call `clear()`.

## Plants of Your Own

A plant is a class with the numbers in it, so change what you like: `groundcover.grass() with { each = 14, fade = 70 }`. `each` is tufts on a square metre and `fade` how far they are seen; together with `size` they decide what it costs. A game seen from above or from a plane wants fewer and bigger ones, as in `apps/explorer/meadow.loki`.

For another shape, put one together:

```c
import "std:vec3";
import "std:3d/groundcover";
import "std:life/tufts";
import "std:art/color";

groundcover.Plant fern() {
    color.Color low = color.rgb(34, 58, 28);
    color.Color high = color.rgb(92, 146, 60);
    // seed, blades, radius of the tuft, height, width, how far they bow, parts of a blade
    return groundcover.Plant{
        .near = tufts.tuft(20, 8, 0.1, 0.7, 0.16, 0.9, 5, low, high), .far = tufts.tuft(20, 5, 0.1, 0.7, 0.2, 0.8, 2, low, high),
        .each = 0.5, .small = 0.7, .big = 1.4, .fade = 60, .sway = 0.25, .vary = 0.3,
    };
}
```

## Wind and Footsteps

`g3d.wind(dx, dz, strength, time)` and `g3d.press(i, x, y, z, radius)` hold for every pass until they are called again. Call `wind` once a frame, and `press` for up to eight of those who walk or drive there:

```c
import "sdl:g3d";
import "std:vec3";

void bend(vec3.Vec3 hero, vec3.Vec3 cart, float clock) {
    g3d.wind(1, 0, 0.5 + 0.4 * sin(clock * 0.2), clock);
    g3d.press(0, hero.x, hero.y, hero.z, 0.9);
    g3d.press(1, cart.x, cart.y, cart.z, 2.5);
}
```

## Many of Anything

Below all this is `g3d.draw_copies`: any mesh, thousands of times, in one call. It suits trees, stones, fence posts and a crowd just as well:

```c
import "loki:math";
import "sdl:g3d";

g3d.Mesh stone;
g3d.Copies stones;

void scatter() {
    math.Rng dice = math.rng(7);
    float[] places = [];
    for (int i = 0; i < 2000; i++) {
        // x y z, yaw in degrees, size, red green blue
        for (float f : [dice.next_range(-50, 50), 0, dice.next_range(-50, 50), dice.next_range(0, 360), dice.next_range(0.2, 0.7), 1, 1, 1]) places.push(f);
    }
    stone = g3d.sphere(1, 8);
    stones = g3d.copies(places);
}

void draw_stones() { g3d.draw_copies(stone, stones, g3d.material(130, 128, 122)); }
```

All of a `Copies` is drawn or none, by whether any of it is in the picture. Make one for each piece of a large land.

## What It Costs

Nothing, if you don't use it. In the playground 93,000 tufts take well under a millisecond a frame on a desktop graphics card. If a weaker one has trouble, lower `fade` first: half as far is a quarter of the plants. Leave `cover.draw()` out of the shadow pass, too, unless you want the shadows of single blades; shadows still fall on the grass.
