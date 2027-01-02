# HOWTO — 3D Effects

Bumpy walls, neon that shines in the dark, wet floors, shadows, rain and bloom. All of it is optional, and works on top of a scene as in [3D basics](3d-basics.md):

- [`g3d.Material`](../API/sdl/g3d.md#effects-of-a-material) has normal maps, glow maps and reflections, and `g3d.shadows` the shadows of the sun.
- [`sdl:effects`](../API/sdl/effects.md) has dust, snow, rain and sparks, and what is done to the finished picture.
- [`textures.maps`](../API/sdl/sdl3.md#generated-textures) paints the maps, so there are still no image files.

`examples/3d/effects/effects.loki` is a street at night with all of them, and keys to switch each on and off. Two games use them, with shadows: `apps/speed` (its menu switches them) and `apps/explorer` (`F` switches), where each of four worlds, and a land for each texture set of `std:art/shiny`, has its own materials, weather and look.

## Bumps and Glow

`textures.maps` takes the same recipes as `textures.tile`, and gives three textures: the colours, the shape of the surface, and what shines by itself.

```c
import "sdl:gpu";
import "sdl:g3d";
import "sdl:textures";
import "loki:texture";
import "std:art/shiny";

Event ev = {};
gpu.Target view;
g3d.Mesh cube;
g3d.Material wall;
g3d.Material lava;
float now = 0;

g3d.Material! material_of(texture.Recipe r) {
    textures.Maps m = try textures.maps(r, 512);
    return g3d.mapped(m.color, m.normal, m.glow);
}

bool! init() {
    try window_open_3d("Bumps", 960, 540);
    view = try gpu.window_target(4);
    cube = g3d.cube(2);
    wall = try material_of(shiny.bricks());
    lava = try material_of(shiny.lava());
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    now += dt;
    g3d.begin(view, g3d.Camera{ .y = 2, .z = 6 }, 8, 8, 14);
    g3d.sun(0, -1, 0, 0, 0, 0, 0);                                      // night: a lamp and the lava
    g3d.ambient(60, 60, 90, 0.5);
    g3d.point_light(cos(now) * 4, 2, 3, 255, 210, 150, 1.5, 12);        // moves, and the bumps with it
    g3d.draw(cube, g3d.at(-1.5, 0, 0), wall);
    g3d.draw(cube, g3d.at(1.5, 0, 0), lava);
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

- `tile` paints light and shadow into the picture; `maps` leaves them to the lights of the scene.
- `bump` on the material makes the bumps stronger or flatter, and `glow` the light.
- A material with `glow` but no `glow_map` shines all over, in its own colour. That makes neon tubes.

## Modern PBR Materials

The default material and shader remain compatible with 2D and old-school 3D games.
Modern models can opt in to GGX metal-roughness lighting:

```c
import "sdl:textures";
import "sdl:g3d";

textures.Maps albedo = try textures.maps(shiny.brushed_metal(), 512);
Texture orm = try textures.of(texture.Image{ ... });
g3d.Material metal = g3d.mapped_pbr(
    albedo.color,
    orm,
    albedo.normal
) with {
    .roughness = 0.28,
    .metallic = 0.95,
};
```

For the PBR constructor:

- `albedo` is the base colour texture.
- `orm` stores ambient occlusion in R, roughness in G and metallic in B.
- `normal`, `ao`, `height` and `emissive` are optional.
- `roughness`, `metallic`, `ior`, `clearcoat` and `clearcoat_roughness`
  override the material factors.

Legacy materials continue to use the existing specular/shininess approximation.
PBR materials use a GGX direct-light surface, environment reflections, AO,
emissive maps and ACES filmic tone mapping. Pixel/nearest sampling and
posterization remain albedo-style choices and do not change the legacy renderer.
- Glow doesn't light other things. Put a `point_light` where the light should fall on them.
- Pictures from files work too: `g3d.mapped(try load_texture("wall.png"), try load_texture("wall_normal.png"))`. Green has to point up, as in glTF.

## Recipes That Shine

In a recipe of your own, `glow` on a layer makes it shine where it is painted, and `dull` takes the shine away where the value is high. Layers painted later cover the glow below them.

```c
import "loki:texture";
import "std:art/shiny";

// rough ground, with puddles that reflect
texture.Recipe wet_ground() {
    texture.Layer dry = texture.Layer{ .pattern = .Noise, .across = 3, .low = 0.45, .high = 0.55, .invert = true };
    return texture.Recipe{ .relief = 1, .layers = [
        shiny.clouded(6, [0x24252A, 0x3C3E44]),
        dry with { bare = true, dull = 0.8, height = 0.05 },
        dry with { mask = true },                                       // pebbles only where it is dry
        texture.Layer{ .pattern = .Dots, .across = 40, .soft = 0.3, .jitter = 1, .bare = true, .height = 0.05 },
    ] };
}

// a panel with a green light in every tile
texture.Recipe lamps() {
    return shiny.panels().plus(texture.Layer{ .pattern = .Dots, .across = 2, .width = 0.2, .colors = [0x40FF80], .glow = 1 });
}
```

## Reflections

`reflect` says how much a material shows of what is around it. There are two ways to say what that is.

**A picture of the world**, for chrome, glass, water and paint. It is quick, and works on every shape, but things in the scene aren't in it. Without a picture, the sky colour of `begin` is reflected.

```c
import "sdl:gpu";
import "sdl:g3d";
import "sdl:textures";
import "loki:texture";

Event ev = {};
gpu.Target view;
Texture sky;
g3d.Mesh ball;
g3d.Material chrome;

bool! init() {
    try window_open_3d("Chrome", 960, 540);
    view = try gpu.window_target(4);
    ball = g3d.sphere(1.5, 48);
    // twice as wide as high, with the horizon in the middle
    texture.Recipe dusk = texture.Recipe{ .layers = [
        texture.Layer{ .pattern = .Ramp, .down = 1, .colors = [0x101840, 0x4060A0, 0xFFA060, 0x302028, 0x181014] },
    ] };
    sky = try textures.image(dusk, 1024, 512);
    try mipmap_texture(sky);                            // for blur
    chrome = g3d.material(220, 225, 230);
    chrome.reflect = 0.9;
    chrome.blur = 0.1;                                  // 0 is polished, 1 is dull metal
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    g3d.begin(view, g3d.Camera{ .y = 1, .z = 6 }, 0, 0, 0);
    g3d.environment(sky, 1, true);                      // true: also draws it behind the scene
    g3d.draw(ball, g3d.at(0, 0, 0), chrome);
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

**A mirror**, for floors and still water. It shows the scene as it is, and costs drawing it a second time. Put the scene in a function, and call it for both passes:

```c
import "sdl:gpu";
import "sdl:g3d";

Event ev = {};
gpu.Target view;
gpu.Target below;
g3d.Mesh cube;
g3d.Mesh plane;
g3d.Material ground;
float now = 0;

bool! init() {
    try window_open_3d("Mirror", 960, 540);
    view = try gpu.window_target(4);
    below = try gpu.window_target(1, 0.5);              // half the size is enough
    cube = g3d.cube(1);
    plane = g3d.plane(20, 20, 1);
    ground = g3d.material(30, 32, 40);
    ground.reflect = 0.6;
    ground.mirror = below.texture;
    return true;
}

void draw_scene() {
    g3d.sun(-0.5, -1, -0.3, 255, 244, 230, 1);
    g3d.draw(cube, g3d.Transform{ .y = 1, .yaw = now * 40 }, g3d.material(230, 90, 50));
    g3d.draw(plane, g3d.at(0, 0, 0), ground);           // leaves itself out of its own mirror
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    now += dt;
    g3d.Camera cam = g3d.Camera{ .x = 2, .y = 2, .z = 5 };
    g3d.begin_mirror(below, cam, 0, 20, 24, 32);        // the mirror is at height 0
    draw_scene();
    g3d.end();
    g3d.begin(view, cam, 20, 24, 32);
    draw_scene();
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

Give both passes the same camera and targets of the same shape. A normal map on the floor bends the reflection, and `blur` softens it. One mirror target works for one height. What is below that height is cut off, so land that goes under water is no trouble: `apps/explorer` has lakes like that.

For **water**, use a normal map and move it: `m.slide_u = now * 0.05;`. Two copies of the map then cross each other, which looks like waves. To make the picture of the water itself move, or lava and neon, see [textures that move](generated-textures.md#textures-that-move). For lakes and seas with waves, shallows and foam there is [`std:3d/water`](water-and-snow.md).

## Shadows

Draw the scene as the sun sees it, then as the camera does:

```c
import "sdl:gpu";
import "sdl:g3d";

Event ev = {};
gpu.Target view;
gpu.Target dark;
g3d.Mesh cube;
g3d.Mesh plane;
float now = 0;

bool! init() {
    try window_open_3d("Shadows", 960, 540);
    view = try gpu.window_target(4);
    dark = try g3d.shadow_target(2048);
    cube = g3d.cube(1);
    plane = g3d.plane(30, 30, 1);
    return true;
}

void draw_scene() {
    g3d.draw(plane, g3d.at(0, 0, 0), g3d.material(120, 130, 120));
    g3d.draw(cube, g3d.Transform{ .y = 1.2, .yaw = now * 40 }, g3d.material(230, 90, 50));
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    now += dt;
    g3d.begin_shadow(dark, -0.5, -1, -0.3, 0, 0, 0, 20);        // the sun's direction, the middle, and how wide
    draw_scene();
    g3d.end();
    g3d.begin(view, g3d.Camera{ .x = 2, .y = 3, .z = 6 }, 120, 160, 210);
    g3d.sun(-0.5, -1, -0.3, 255, 244, 230, 1);                  // the same direction
    g3d.shadows(dark, 1, 0.1);
    draw_scene();
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

- The pixels of the shadow target are spread over `size` units: a smaller piece has sharper shadows. In a large world, put its middle a little in front of the camera, as `apps/speed` does. Shadows fade out at its edges.
- `ambient` is the light in the shade. If shadows are hard to see, use less of it, and more sun.
- Leave out of the first pass what isn't in the way of the light, above all a ball or dome that is your sky.

## Weather and Sparks

```c
import "sdl:g3d";
import "sdl:effects";

effects.Particles air = effects.dust();
effects.Particles storm = effects.snow(8000);
effects.Burst hit;
float hit_at = -100;

void init_effects() {
    storm.vx = 6;                       // wind
    storm.stretch = 0.03;
}

void explode(float x, float y, float z, float now) {
    hit = effects.sparks(x, y, z, int(now * 1000));
    hit.spread = 9;
    hit_at = now;
}

// between g3d.begin and g3d.end, after everything solid
void draw_effects(float now) {
    effects.particles(air, now);
    effects.particles(storm, now);
    effects.burst(hit, now - hit_at);   // nothing once it is over
}
```

They need no updating: everything follows from the time. Stop the time, and the snow stands still. For smoke, make a `Burst` with a large `size`, a gravity below 0, much `drag`, a grey colour and a low `a`.

What falls can also stay: `g3d.coat` puts snow on everything that looks up, and `g3d.wet` makes it shine in the rain. See [water, snow and rain](water-and-snow.md#snow-sand-moss-and-rain). To have all of it come and go by itself, with day and night, see [sky and weather](sky-and-weather.md).

## Bloom and Film

```c
import "sdl:gpu";
import "sdl:effects";

effects.Post look = effects.Post{ .bloom = 0.6, .threshold = 0.6, .vignette = 0.3, .contrast = 0.1 };

// in place of draw_texture(view.texture, ...), after g3d.end()
void show(gpu.Target view, float now) {
    draw_texture(effects.apply(look, view, now), 0, 0, window_width(), window_height());
}
```

- Bloom and glow belong together: what glows is bright, and bloom lets it spread.
- Change the fields as the game goes: `saturation` towards -1 when the player is hurt, `wobble` under water, `aberration` for a moment after a hit.
- Draw the HUD after it, so that text stays sharp.

## Fine Detail Nearby

A picture that is fine enough for the ground at your feet is noise or a pattern far away, and too big. Draw the land with a plain picture of all of it, and the same mesh once more with the fine material, which dissolves with the distance:

```c
g3d.draw(land, at, picture);
g3d.draw(land, at, grass with { a = 254, fade_from = 30.0, fade_to = 175.0 });
```

It is worked out for each pixel, so no edge shows. Draw it only for pieces of the land that are nearer than `fade_to`. `apps/explorer` does this over real places.

## Ridges on a Coarse Mesh

Land far away has few corners, and so no ridges for the light to catch. A normal map made from finer heights gives them back, and costs nothing more to draw:

```c
texture.Image bumps = texture.relief(heights, 256, 256, 20.0);      // 256 x 256 of them, 20 units apart
g3d.Material land = g3d.mapped(picture, try textures.of(bumps));
```

If the mesh follows the large shapes itself, take its own heights away from the fine ones first, or the light counts them twice. `apps/explorer/settle.loki` does (`paint`), and adds crowns of forests, plots of fields and crevasses.

## Fur

`rim` in a material is light in the fine hairs of the outline, 0 to 1, most against the sun: for animals, wool, moss and cloth. `examples/3d/fauna` shows it, on animals that wear a coat of [`std:life/fauna`](../API/std/life.md#stdlifefauna).

## What It Costs

A material without these fields, in a pass without shadows, is drawn exactly as before, by the same shader. What costs most is a mirror, as the scene is drawn twice, then shadows, for which it is drawn once more, then bloom. If a scene is too slow, make the mirror's target smaller, or draw the whole scene smaller: `gpu.window_target(4, 0.75)`.
