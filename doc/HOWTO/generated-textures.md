# HOWTO — Generated Textures

A game can make its textures when it starts, and ship without image files. Three modules share the work:

- [`std:art/shiny`](../API/std/art.md#stdartshiny) has ready-made recipes: stone, bricks, rust, lava, circuits and more.
- [`loki:texture`](../API/media/texture.md) turns a recipe into pixels. Your own recipes are made of its layers.
- [`sdl:textures`](../API/sdl/sdl3.md#generated-textures) turns a recipe into a `Texture` to draw.

`examples/2d/shiny` shows every core pattern directly, then the named material prefabs as pictures, repeating tiles and endless planes. `Tab` or `[` / `]` changes group, arrows select a picture (and cross gallery pages), `1` / `2` / `3` change view, and Space changes the seed. Click a gallery picture to view it tiled. These games paint everything they show:

- `apps/loderunner` cuts its walls out of tiles, so that bricks go on from cell to cell, and gives each level its own look.
- `apps/daft` puts 16 tiles for its blocks together in one atlas. `[` and `]` dress the blocks in each legacy set of `std:demo/biomes`.
- `apps/explorer` paints about thirty materials for its four worlds, most of them presets sent through combinators. `[` and `]` step through a land for each legacy set of `std:demo/biomes`.
- `apps/speed` has nearly white textures for its track and ships, and colours them in the meshes.
- `examples/2d/sdl/sdl.loki` draws round planets with an `Alpha` layer, and tints them.

## A First Texture

```c
import "sdl:textures";
import "std:art/shiny";

Event ev = {};
Texture wall;

bool! init() {
    try window_open("Bricks", 768, 512);
    wall = try textures.tile(shiny.bricks(), 256);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 3; x++) draw_texture(wall, float(x * 256), float(y * 256), 256, 256);
    }
    present();
    return true;
}
```

`shiny.bricks(7)` gives other bricks: the number is a seed. The same seed always gives the same picture.

The `rocks` group includes `faceted_crystal`, an angular height-map recipe using `VoronoiFacet`, `VoronoiGap` and `ValueNoise`. The original `shiny.crystal(seed)` remains available unchanged. Use `texture.tile_maps` to obtain color, normal and glow maps for a lit material.

The `primitives` group shows each `texture.Pattern` as a single grayscale layer, including the two callback-based patterns. Use `texture.pattern(kind, args)` to make a node layer; it returns one scalar signal, and ordinary recipe layers compose the result:

```c
import "loki:texture";

texture.Layer weave = texture.pattern(.RandomWeave, texture.Layer{
    .across = 8, .down = 8, .width = 0.12, .seed = 17,
});
texture.Recipe fabric = texture.Recipe{ .layers = [
    texture.Layer{ .colors = [0x18202C, 0x607080] },
    weave with { .colors = [0xD0B080], .height = 0.08 },
] };
```

For custom tile shapes, use `texture.pattern(.CustomTiles, ...)` and provide `.custom`; the callback receives coordinates within each repeated cell. The older `Layer{ .pattern = ..., ... }` form remains supported.

## Named Material Prefabs

The optional collections in `std/prefab/texture/` are grouped by use: grounds, rocks, walls, paving, wood, textiles, organic, metals, machinery, liquids, effects, and oldschool. They are data, not a dependency of `loki:texture` or `std:art/shiny`. A collection has a version, usage and named recipes:

```toml
version = 1
usage = "walls"

[[materials]]
name = "example_bricks"
[materials.recipe]
relief = 1.0
[[materials.recipe.layers]]
pattern = "Bricks"
across = 4
down = 8
colors = [3158064, 10461087]
```

`std:prefab/texture` decodes caller-supplied TOML; it does not locate or bundle stock:

```c
import "loki:app";
import prefab "std:prefab/texture";

prefab.Collection! walls() {
    return try prefab.read(try app.assets.read_text("materials/walls.toml"), "materials/walls.toml");
}
```

Layer fields use `texture.Layer` names; `pattern` and `blend` are enum names. `Custom` and `CustomTiles` require code callbacks and cannot be serialized. The modern prefabs have their own recipes and can differ from the `shiny` factory functions. The oldschool collection preserves the original factory pictures. `.vary(seed)` changes the recipe seed but does not reproduce factory-specific layer seeding for every nonzero seed.

The Shiny app bundles its own copies in `examples/2d/shiny/assets/materials/`. After editing the canonical TOML, copy the changed files there too; `loki -test bench/tests/prefab_texture.loki` checks the copies match and compares the oldschool pictures and maps to the original factories at seed zero.

## Which Kind

| You need | Call | |
|---|---|---|
| a backdrop, a title, a card | `textures.image(recipe, w, h)` | one picture |
| walls, floors, roads | `textures.tile(recipe, size)` | repeats without a seam |
| a world that goes on | `textures.chunk(recipe, cx, cy, size)` | pieces that fit together and never repeat |

## Your Own Recipe

A recipe is a list of layers, painted in order. Each has a pattern, which gives a value from 0 to 1 at every place, and colours for those values.

```c
import "loki:texture";

texture.Recipe moss_wall(int seed = 0) {
    texture.Layer block = texture.Layer{ .pattern = .Bricks, .across = 2, .down = 4, .width = 0.08 };
    return texture.Recipe{ .seed = seed, .relief = 1, .layers = [
        // 1. dark joints everywhere
        texture.Layer{ .colors = [0x24261F] },
        // 2. a mask: the next layer only shows on the blocks
        block with { mask = true },
        // 3. a different grey for each block
        block with { per_cell = true, colors = [0x6A6A66, 0x8C8A84] },
        // 4. the blocks stand out: this paints nothing, but the relief lights it
        block with { soft = 0.1, bare = true, height = 0.2 },
        // 5. moss in patches
        texture.Layer{ .pattern = .Noise, .across = 4, .octaves = 5, .low = 0.5, .high = 0.6, .mask = true },
        texture.Layer{ .pattern = .Noise, .across = 20, .colors = [0x2E4A1C, 0x5E8430], .height = 0.05 },
    ] };
}
```

- **Lay layers on each other.** Layers with the same pattern, cells and `seed` have the same shape. Here one `block` is a mask, a colour and a height.
- **`low` and `high` make patches.** Noise is between 0 and 1. The closer the two are, the harder the edges; the higher both are, the less there is.
- **`relief` needs `height`.** Without heights there is nothing for the light to fall on.

## Changing a Preset

Recipes are values. Add a layer with `plus`, or change those that are there:

```c
import "loki:texture";
import "std:art/shiny";

texture.Recipe dirty_tiles() {
    return shiny.tiles(3, 8, 0xD8D8D0)                                      // seed, tiles across, colour
        .plus(shiny.grimy(4, 0.7))
        .plus(shiny.cracked(2, 0x303030));
}

// one level of a game after the other, each in its own style
texture.Recipe floor_of(int level) {
    texture.Recipe[] styles = [shiny.stone(), shiny.planks(), shiny.panels(), dirty_tiles()];
    return styles[level % styles.len].vary(level);
}
```

`shiny.clouded`, `speckled`, `brushed`, `patches`, `cracked` and `grimy` make the layers that most materials share.

You can pipe any recipe through `std:art/shiny`'s combinators (`mossy`, `snowy`, `wet`, `rusted`, `scorched`, `weathered`, `tinted`, `posterize`). The optional `std:demo/biomes` module retains the legacy world sets and matched four-texture kits:

```c
import "std:demo/biomes";

texture.Recipe ruin = shiny.bricks(4) |> shiny.mossy(0.45) |> shiny.wet(0.3);
texture.Recipe hull = shiny.diamond_plate(2) |> shiny.rusted(0.4);
texture.Recipe tile = biomes.pick("armor", level_seed);
biomes.BiomeSet des = biomes.biome("desert", 42); // des.ground, des.cliff, des.detail, des.liquid
```

### Whole Sets

To let players step through every set, list them once and keep a place in the list:

```c
string[] sets;
for (string main : biomes.categories()) for (string sub : biomes.subcategories(main)) sets.push(sub);

for (shiny.Named n : biomes.category(sets[at], seed)) print(n.name);
```

What each part of a level takes from a set is up to the game. Three things to know:

- Sets differ in size. `deal` in `apps/daft/blocks.loki` picks recipes that suit a block by words in their names, hands out the others, and when they run out uses them again with `shiny.tinted`.
- The decals, and a few others such as `mesh_fence`, have holes: one of their layers has `.blend == .Alpha`. Lay them over something solid.
- Recipes with a `glow` in a layer look best with their glow map (`textures.maps`, or `tile_maps` for an atlas).

Free the old textures only after no material uses them any more. `apps/explorer/sets.loki` and `apps/daft/blocks.loki` test coverage of the legacy demo sets; new prefab materials need not be added to them.

## Textures that Move

Layers have `move_x`, `move_y`, `churn` and `pulse`, and water, lava, neon and others in `std:art/shiny` use them. Paint the loop ahead, then show the frame of now:

```c
import "sdl:textures";
import "loki:texture";
import "std:art/shiny";

Event ev = {};
textures.Animation lava;
textures.Animation sign;
float now = 0;

texture.Recipe arrows() {
    return texture.Recipe{ .layers = [
        texture.Layer{ .colors = [0x101018] },
        texture.Layer{ .pattern = .Stripes, .across = 4, .down = 4, .colors = [0xFFB020], .move_x = 1 },    // one stripe further in a loop
    ] };
}

bool! init() {
    try window_open("Moving", 640, 320);
    lava = try textures.animate(shiny.lava(), 256, 32, 4.0, true);      // 32 frames in 4 seconds, painted later
    sign = try textures.animate(arrows(), 64);                          // 16 frames in 2 seconds, painted now
    return true;
}

bool! frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    now += dt;
    try lava.more();        // another thread paints: this only takes what is done
    draw_texture(lava.at(now).color, 0, 0, 320, 320);
    draw_texture(sign.at(now).color, 320, 0, 320, 320);
    present();
    return true;
}

void shutdown() { lava.free(); sign.free(); }
```

- **Motion is painted, not computed while drawing.** It costs memory: a frame of 256 x 256 takes about 0.6 MB, with all three maps 1.8 MB. 256 pixels are enough for most.
- **Count and seconds** go together. Quick motion wants 10 frames a second or more; water that churns slowly is fine with 8.
- **In 3D** use `animate_maps`, and put `at(now)` into the material before drawing: `m.texture = f.color; m.normal_map = f.normal; m.glow_map = f.glow;`. `slide_u` and `slide_v` of the material still work, and move smoothly at any frame rate. `move` in `apps/explorer/look.loki` does this for a whole world.
- **An atlas** can't use `Animation`, as its tiles are put together. `Easel` in `apps/daft/blocks.loki` paints only the tiles that move again, in a thread.
- For anything that is random, `churn` looks more alive than `move_x`.

## In 3D

`textures.tile` and `textures.chunk` have mipmaps, so they stay calm far away. Give them to `g3d.textured`:

```c
import "sdl:gpu";
import "sdl:g3d";
import "sdl:textures";
import "std:art/shiny";

Event ev = {};
gpu.Target view;
g3d.Mesh ground;
g3d.Mesh crate;
Texture grass;
Texture wood;

bool! init() {
    try window_open_3d("Generated", 960, 540);
    view = try gpu.window_target(4);
    ground = g3d.plane(60, 60, 15);                     // the texture repeats 15 times
    crate = g3d.cube(2);
    grass = try textures.tile(shiny.grass(), 512);
    wood = try textures.tile(shiny.planks(), 256);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    g3d.begin(view, g3d.Camera{.x = 4, .y = 3, .z = 6}, 140, 180, 220);
    g3d.sun(-0.5, -1, -0.3, 255, 244, 230, 1);
    g3d.draw(ground, g3d.Transform{}, g3d.textured(grass));
    g3d.draw(crate, g3d.at(0, 1, 0), g3d.textured(wood));
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

Relief is painted into the picture, with the light from the top left. It doesn't follow the lights of the scene. For relief that does, and for light that shines by itself, use `textures.maps` in place of `textures.tile`: see [3D effects](3d-effects.md).

## A World without End

Make the pieces that are in sight and free the others. Make only a few in each frame, so that moving stays smooth.

```c
import "sdl:textures";
import "std:art/shiny";

struct Piece { int cx, cy; Texture picture; }
const int SIZE = 256;
Piece[] pieces;

// draws the ground with its place x, y in the top left corner of the window
void! draw_ground(float x, float y) {
    int left = int(floor(x / float(SIZE)));
    int top = int(floor(y / float(SIZE)));
    int right = left + window_width() / SIZE + 1;
    int bottom = top + window_height() / SIZE + 1;
    for (int i = pieces.len - 1; i >= 0; i--) {
        Piece p = pieces[i];
        if (p.cx >= left - 1 && p.cx <= right + 1 && p.cy >= top - 1 && p.cy <= bottom + 1) continue;
        free_texture(p.picture);
        pieces.remove(i);
    }
    int made = 0;
    for (int cy = top; cy <= bottom; cy++) {
        for (int cx = left; cx <= right; cx++) {
            Texture t = null;
            for (Piece p : pieces) if (p.cx == cx && p.cy == cy) t = p.picture;
            if (t == null && made < 2) {
                t = try textures.chunk(shiny.dirt(), cx, cy, SIZE);
                pieces.push(Piece{cx, cy, t});
                made++;
            }
            if (t != null) draw_texture(t, float(cx * SIZE) - x, float(cy * SIZE) - y, float(SIZE), float(SIZE));
        }
    }
}
```

## Behind a Loading Screen

`loki:texture` needs no window, so another thread can do the work while the game draws. Only the last step, from pixels to a `Texture`, belongs to the main thread.

```c
import "loki:texture";
import "std:art/shiny";
import "sdl:textures";

void painter(MessageQueue q, Any state) {
    for (int seed = 0; seed < 8; seed++) q.send(texture.tile(shiny.stone(seed), 1024));
}

MessageQueue painted = null;
Texture[] stones;

// each frame, until it says true
bool! loaded() {
    if (painted == null) painted = spawn(painter, null);
    Any next = painted.try_recv();
    if (next != null) stones.push(try textures.of(texture.Image(next)));
    return stones.len == 8;
}
```

## Patterns of Your Own

`Pattern.Custom` calls a function for every pixel. It gets a place, where 1 is one tile. To repeat without a seam, it must give the same at 0 and at 1.

```c
import "loki:texture";

float rings(float x, float y) {
    float dx = x - floor(x) - 0.5;
    float dy = y - floor(y) - 0.5;
    return 0.5 + 0.5 * sin(sqrt(dx * dx + dy * dy) * 60);
}

texture.Recipe target() {
    return texture.Recipe{ .layers = [
        texture.Layer{ .pattern = .Custom, .custom = rings, .colors = [0x101030, 0x40E0FF] },
    ] };
}
```

It runs in Loki, so keep such pictures small, or make them while loading.
