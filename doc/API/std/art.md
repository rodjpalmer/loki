# API — Standard Library: Pictures and Letters (`std:art/*`)

Textures, sprites and letters made by code, written in Loki, in [`std/art`](../../../std/art).

See also: [Core (`std:*`)](core.md), [Life (`std:life/*`)](life.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:art/shiny`](#stdartshiny) | recipes for generated textures: stone, bricks, rust, neon |
| [`std:art/texture_surface`](#stdarttexture_surface) | parameterized texture recipes without genetics or prefab data |
| [`std:art/color`](#stdartcolor) | mixing, lightening, turning and naming colours, as `0xRRGGBB` or three floats |
| [`std:art/sprites`](#stdartsprites) | pixel art from text, by code, and monsters, ships and items from a seed |
| [`std:art/font`](#stdartfont) | letters made by code, in any size and weight, with outline and shadow |

## `std:art/texture_surface`

Construct a recipe directly from explicit controls, without genetics or
prefabs:

```c
import surface "std:art/texture_surface";

surface.Spec spec = surface.Spec{
    .structure = surface.Structure{ .family = int(surface.Family.Built), .cells = 7, .stretch = 3, .seed = 19 },
    .colour = surface.Colour{ .hue = 2, .sat = 2, .val = 4, .contrast = 3, .drift = 4 },
    .surface = surface.Surface{ .relief = 8, .gloss = 5 }
};
texture.Recipe wall = surface.recipe(spec);
```

`Structure`, `Colour` and `Surface` document their discrete control ranges.
`surface.valid(spec)` checks those ranges; `recipe` asserts on invalid values.
A genome can be converted to
a spec with [`texture_genes.to_spec`](life.md#stdlifetexture_genes).

## `std:art/shiny`

```c
import "std:art/shiny";
```

Recipes and pipeable combinators for [`loki:texture`](../media/texture.md). How to use them: [HOWTO — generated textures](../../HOWTO/generated-textures.md). Each returns a `texture.Recipe` that works as a picture, a tile or chunks of an endless plane. Colours are `0xRRGGBB`. `examples/2d/shiny` shows them all. In [maps](../sdl/sdl3.md#generated-textures) for 3D, `lava`, `stained_glass`, `circuits`, `neon_grid`, `windows`, `hologram`, `hex_armor`, `data_rain`, `starfield`, `nebula`, and `retro_grid` emit self-lit glow.

Nearly forty of them move when they are shown with [`textures.animate`](../sdl/sdl3.md#generated-textures) or `texture.frames`: water, lava, sludge and foam, `plasma` and its friends, neon, `circuits`, `hologram`, `data_rain`, screens and lamps, `starfield`, `nebula`, `warp_core`. `biomes.moving()` lists the legacy selection. As still pictures they look as always.

### Ready-Made Recipes

The following legacy groupings are provided by optional `std:demo/biomes`, not by `std:art/shiny`; the recipes themselves remain callable in `shiny`. Usage-grouped TOML collections are described in the [generated textures HOWTO](../../HOWTO/generated-textures.md).

| Category | Sub-Categories & Recipes |
|---|---|
| **Old School** (`oldschool`) | **`demoscene`**: `xor`, `plasma`, `moire`, `tunnel_rings`, `copper_bars` · **`pixel`**: `dithered`, `pixel_bricks`, `pixel_grass`, `pixel_stone`, `pixel_water`, `pixel_wood` · **`vector`**: `checker`, `retro_grid`, `synth_horizon`, `wire_hex` · **`arcade`**: `crt_phosphor`, `dot_matrix` |
| **Natural** (`natural`) | **`forest`**: `grass`, `foliage`, `bark`, `birch_bark`, `wood`, `dirt`, `forest_floor`, `moss`, `autumn_leaves` · **`snowy`**: `snow`, `packed_snow`, `tundra`, `ice`, `glacier`, `alpine_rock` · **`desert`**: `sand`, `dunes`, `red_sand`, `sandstone`, `cracked_clay`, `salt_flat` · **`scrubland`**: `scrub`, `savanna_grass`, `gravel`, `steppe_earth` · **`swamp`**: `mud`, `peat`, `duckweed`, `reed_bed`, `water` · **`jungle`**: `jungle_floor`, `bamboo`, `palm_bark`, `foliage` · **`coast`**: `wet_sand`, `pebble_beach`, `coral_reef`, `sea_foam`, `sand`, `water` · **`volcanic`**: `lava`, `basalt`, `obsidian`, `ash`, `magma_crust`, `stone` (+ `marble`, `scales`, `clouds`) · **`seabed`**: `sea_floor`, `reef_rock`, `coral_reef`, `kelp`, `caustic_water` · **`crystal_cave`**: `cave_floor`, `crystal`, `flowstone`, `glow_pool` · **`mushroom`**: `mycelium`, `mushroom_gills`, `spotted_caps`, `spore_slime` · **`canyon`**: `red_sand`, `strata`, `sandstone`, `cracked_clay`, `muddy_river` · **`geyser`**: `mineral_crust`, `travertine`, `salt_flat`, `hot_spring` · **`glowwood`**: `glow_moss`, `bark`, `light_roots`, `luminous_water` |
| **Built** (`built`) | **`masonry`**: `bricks`, `concrete`, `cobbles`, `limestone`, `terracotta`, `cinderblock` · **`roofing`**: `shingles`, `clay_tiles`, `thatch` · **`streets`**: `asphalt`, `road_stripes`, `sidewalk`, `pavers` · **`interiors`**: `planks`, `parquet`, `tiles`, `checker_tile`, `fabric`, `carpet`, `wallpaper`, `plaster`, `stained_glass` |
| **Industrial** (`industrial`) | **`metals`**: `metal`, `brushed_brass`, `galvanized`, `rust`, `corrugated`, `diamond_plate` · **`heavy`**: `panels`, `riveted_hull`, `hazard`, `caution_floor`, `pipes` · **`machinery`**: `vent_grate`, `mesh_fence`, `heat_sink`, `control_panel` · **`hazards`**: `oil_slick`, `toxic_sludge`, `slag` |
| **Cyberpunk** (`cyberpunk`) | **`neon_city`**: `neon_grid`, `windows`, `data_rain`, `billboard`, `wet_asphalt` · **`tech`**: `circuits`, `hologram`, `solar_panel`, `server_rack`, `motherboard` · **`armor`**: `carbon_fiber`, `hex_armor`, `energy_shield`, `chrome_hull` · **`space`**: `starfield`, `nebula`, `alien_hive`, `warp_core` |
| **Decals** (`decals`) | **`damage`**: `scorch_mark`, `crater`, `bullet_hole`, `crack_decal` · **`weather`**: `frost_edge`, `grime_streaks`, `water_puddle`, `moss_patch` · **`signage`**: `target_ring`, `hazard_badge` |

### Recipe Combinators (`Recipe -> Recipe`)

Pipe any recipe through combinators with `|>`: `shiny.bricks(4) |> shiny.mossy(0.4) |> shiny.wet(0.3)`.

| Signature | Notes |
|---|---|
| `mossy(Recipe r, float cover = 0.4, int seed = 0)` | adds raised, matte moss patches |
| `snowy(Recipe r, float cover = 0.45, int seed = 0)` | dusts the surface with sparkling snow |
| `wet(Recipe r, float cover = 0.4, int seed = 0)` | adds darkened, high-shine puddles (`dull < 0`) |
| `rusted(Recipe r, float wear = 0.45, int seed = 0)` | layers oxidized rust over any surface |
| `scorched(Recipe r, float amount = 0.5, int seed = 0)` | soot darkening + glowing ember cracks |
| `weathered(Recipe r, float age = 0.5, int seed = 0)` | grime, micro-cracks, and edge dulling |
| `tinted(Recipe r, int color, float amount = 0.35)` | multiplies a color tint onto the recipe |
| `posterize(Recipe r, int steps = 6, bool dither = true)` | quantizes all color layers for a crisp retro palette |

### Catalogs, Sub-Categories & `BiomeSet` Kits

Import `std:demo/biomes` for these legacy world catalogs and kits. `Named` is `shiny.Named`.

| Signature | Notes |
|---|---|
| `string[] categories()` | `["oldschool", "natural", "built", "industrial", "cyberpunk", "decals"]` |
| `string[] subcategories(string main_cat)` | sub-category names for a main category (e.g. `"natural"` → 14 biomes) |
| `Named[] category(string name, int seed = 0)` | all recipes in any main category or sub-category (`Named` has `name`, `recipe`) |
| `texture.Recipe pick(string cat_or_sub, int seed = 0)` | deterministically picks a recipe from any category or sub-category |
| `Named[] moving(string name = "all", int seed = 0)` | those of a category, a sub-category or `"all"` that move |
| `Named[] all(int seed = 0)` | every unique recipe across all categories |
| `string[] biomes()` | `["forest", "snowy", "desert", "scrubland", "swamp", "jungle", "coast", "volcanic", "seabed", "crystal_cave", "mushroom", "canyon", "geyser", "glowwood"]` |
| `BiomeSet biome(string name, int seed = 0)` | matched 4-texture kit `{ name, ground, cliff, detail, liquid }` for any biome or theme (`oldschool`, `industrial`, `cyberpunk`, `urban`) |

### Layer Building Blocks

These return a `texture.Layer`, for recipes of your own:

| Signature | Notes |
|---|---|
| `clouded(int across, int[] colors, int octaves = 5)` | colours over noise |
| `speckled(int across, float amount)` | fine grain |
| `brushed(int down, float amount)` | long marks from left to right |
| `patches(int across, float cover, int seed = 0)` | a mask: the next layer shows only in patches |
| `cracked(int across, int color, float amount = 1)` | thin lines, cut into the surface |
| `grimy(int across, float amount)` | dirt and age |

## `std:art/color`

```c
import "std:art/color";
```

A colour is an `int`, `0xRRGGBB`, to keep and to draw with: recipes, themes, sprites and materials take it. For calculations `color.RGB` has three floats from 0 to 1. For UI and drawing `color.RGBA` has four byte channels from 0 to 255.

```c
int dusk = color.mix(0xFF8040, 0x203060, 0.4);
set_color(color.red(dusk), color.green(dusk), color.blue(dusk), 255);
color.RGB c = color.hsv(210, 0.6, 0.8).scaled(0.7);
print(c.name(), c.packed());                            // blue 3761295
```

A parameter called `color` hides the module in its function. Call it `c` or `paint` there.

| With `0xRRGGBB` | Notes |
|---|---|
| `int mix(int a, int b, float t)` | from `a` (0) to `b` (1) |
| `int scaled(int c, float k)` | every part times `k`: darker or lighter |
| `int bright(int c, float k)` | below 1 darker, over 1 towards white |
| `int tone(int c, float by)` | lighter and a little yellower (up to 1), or darker and bluer (down to -1) |
| `int turned(int c, float degrees)` | another hue: 180 is the opposite |
| `int grey(int c)`, `int times(int a, int b)` | without colour; `a` in the light `b` |
| `int nearest(int[] palette, int c)` | the one of a palette that looks most like it |
| `int red(int c)`, `green(c)`, `blue(c)` | its parts, 0 to 255 |
| `float luminance(int c)`, `contrast(int a, int b)` | linear sRGB relative luminance and WCAG contrast ratio |
| `string name_of(int c)` | `"dark green"`, `"brown"`, `"pale grey"` |

| `struct RGB { float r, g, b; }` | Notes |
|---|---|
| `RGB rgb(int r, int g, int b)`, `hex(int c)`, `hsv(float degrees, float s, float v)` | make one: from parts of 0 to 255, from `0xRRGGBB`, or from a hue that goes round and `s` and `v` from 0 to 1 |
| `c.packed()`, `c.red()`, `c.green()`, `c.blue()` | as `0xRRGGBB`; its parts, 0 to 255 |
| `c.to_rgba(int alpha = 255)` | convert to bytes with explicit alpha |
| `c.mix(to, t)`, `c.scaled(k)` | as above |
| `c.hsv()` | an `Hsv` with `h` in degrees, `s` and `v` |
| `c.light()`, `c.vivid()`, `c.luma()` | its strongest part; how much colour is in it, 0 for a grey; how bright it is to the eye |
| `c.distance(other)`, `c.name()` | how different two are; in plain words |

| `struct RGBA { u8 r, g, b, a; }` | Notes |
|---|---|
| `rgba(int r, int g, int b, int a = 255)` | make one from clamped bytes |
| `rgba_hex(int c, int a = 255)` | make one from `0xRRGGBB` and alpha |
| `c.to_rgb()` | convert the colour channels to floats; alpha is not carried |
| `with_alpha(c, a)`, `lerp_rgba(a, b, t)`, `brighten_rgba(c, delta)` | replace alpha, mix all channels, or brighten RGB while retaining alpha |

## `std:art/sprites`

```c
import "std:art/sprites";
```

Pixel art without image files. How to use it: [HOWTO — sprites](../../HOWTO/sprites.md). Example: `examples/2d/sprites`. It needs no window; [`textures.of(s.image())`](../sdl/sdl3.md#generated-textures) makes a texture. Colours are `0xRRGGBB`.

| Signature | Notes |
|---|---|
| `Sprite text(string[] rows, int[] palette = PICO8)` | a character for each cell: `0`-`9`, `a`-`z` are places in the palette, all else is clear |
| `Sprite blank(int w, int h)` | to draw into |
| `Sprite monster(int seed, int size = 16)`, `monster_of(Monster kind, int seed, int size = 16)` | `Blob`, `Walker`, `Flyer`, `Crawler`, `Ghost` |
| `Sprite ship(int seed, int size = 16)` | from above, its nose up |
| `Sprite item(Item kind, int seed = 0, int size = 16)` | `Sword`, `Axe`, `Staff`, `Shield`, `Potion`, `Key`, `Gem`, `Ring`, `Coin`, `Heart`, `Scroll`, `Bomb`, `Star`, `Chest`, `Apple`, `Mushroom` |
| `Sheet sheet(Sprite[] all, int wide = 256)` | all in one picture: `image`, and `parts` with `x`, `y`, `w`, `h` in the same order |

| `Sprite` | Notes |
|---|---|
| `texture.Image image()`, `string[] rows()` | a picture; as `text` reads it |
| `int w`, `h`, `int[] cells`, `colors` | row by row, each a place in `colors` or `CLEAR` |
| `int[] flat` | colours that `shaded` leaves alone |
| `int color_at(int x, int y)`, `bool clear_at(x, y)`, `int at(x, y)` | `CLEAR` outside too |

| Draws into it | Notes |
|---|---|
| `void dot(int x, int y, int color)`, `over(x, y, color)` | `over`: only where something is. `CLEAR` rubs out |
| `void box(int x, int y, int bw, int bh, int color)`, `ellipse(cx, cy, rx, ry, color)`, `line(x1, y1, x2, y2, color, int thick = 1)`, `triangle(x1, y1, x2, y2, x3, y3, color)` | |
| `void stamp(Sprite s, int x, int y)`, `mirror()` | another one on top; the left half again on the right |

| Returns a new one | Notes |
|---|---|
| `Sprite shaded(float strength = 0.3, int depth = 0)` | light from the upper left. `depth`: cells from the edge to the plain colour, 0 by its size |
| `Sprite outlined(int color = INK)` | 2 wider and higher. With `CLEAR`, a dark tone of what is next to it |
| `Sprite flipped()`, `upended()`, `turned()` | left and right, top and bottom, a quarter clockwise |
| `Sprite scaled(int by)`, `padded(int by)`, `moved(int dx, int dy)`, `copy()` | |
| `Sprite swapped(int from, int to)`, `with_palette(int[] palette)`, `limited(int[] palette)` | one colour; all, place by place; each to the nearest one |
| `Sprite dyed(float turn)`, `silhouette(int color = 0xffffff)`, `recolored(ColorMap f)` | all hues turned, 0 to 1; one colour; your own |

`PICO8`, `SWEETIE` (16 colours each) and `POCKET` (4) are palettes. What one does with colours is in [`std:art/color`](#stdartcolor).

## `std:art/font`

```c
import "std:art/font";
```

A font of strokes, without a file. How to use it: [HOWTO — text and fonts](../../HOWTO/text-and-fonts.md#letters-made-by-code). Example: `examples/2d/fonts`. It knows ASCII, Latin-1, `€ Œ œ Ÿ`, the usual dashes and quotation marks, `…`, `•` and four arrows; anything else is a box. Only drawing needs a window.

| Signature | Notes |
|---|---|
| `Face face(float size, Look look = look(), string letters = "")` | `size` in pixels; a capital is 0.7 of it high. `letters`: only these, which is quicker |
| `Letters letters(Look look = look())` | the letters as lines, for the texts of [`loki:vector`](../media/vector.md). Without outline, shadow and `contrast` |
| `Look look()`, `Look rounded()` | the normal one, to change with `with`: round corners, lines as thick everywhere |
| `Look sans()` | for interfaces: squarer corners, level strokes a little thinner |
| `Look serif()` | for titles and stories: thin level strokes, and feet |
| `Look mono()` | for tables, code and grids: every letter is as wide, in cells twice as high as wide. It also has lines and blocks that join those in the next cell: `─│┌┐└┘├┤┬┴┼`, the same thick and double, `╭╮╰╯`, `▁` to `█`, `▏` to `▉`, `▀▐■` and `░▒▓` |

| `Font`, an interface | Notes |
|---|---|
| `draw`, `center`, `right`, `width`, `height`, `line_height`, `wrap`, `picture` | a `Face`, or a font of SDL: [`load_font` and `builtin_font`](../sdl/sdl3.md#fonts). `std:game/scene`, `std:2d/popups` and `loki:ui` take any of them |

| `Face` | Notes |
|---|---|
| `void draw(string s, float x, float y, int color = 0xffffff, float alpha = 1, float scale = 1)` | `x`, `y`: the top left of the first line. `\n` starts a new line. `scale` is for a letter that grows for a moment |
| `void center(...)`, `right(...)` | the same, with `x` in the middle or at the right end of each line |
| `float width(string s)`, `height(string s)`, `line_height()` | in pixels: the longest line; all lines; one line |
| `string wrap(string s, float wide)` | with line breaks |
| `Texture! picture(string s)` | one line, in white, without outline and shadow |
| `float size`, `capital`, `line`, `above` | how high a capital is; from one line to the next; from the top of a line to that of its capitals |
| `texture.Image image`, `map[int]Glyph glyphs` | the letters in white, and where each is, by code point. 0 is the box |
| `void free()` | gives its texture back |

| `Look`, a struct | Notes |
|---|---|
| `float weight` | how thick the strokes are, as a part of the size (0.1) |
| `float wide`, `round`, `slant` | 1 is normal; the corners, 0 to 1 (1); 0.2 leans to the right |
| `float gap`, `line` | between letters (0.1) and from line to line (1.3), as a part of the size |
| `float advance`, `bool slash_zero` | every letter takes this part of the size, and wide ones are squeezed (0: each its own); a line through the 0 |
| `float contrast` | how much thinner level strokes are than upright ones, 0 to 1 (0) |
| `float serif` | how far the feet reach (0: none) |
| `int outline`, `outline_color` | pixels around the letters; `0xRRGGBB` |
| `float shadow`, `int shadow_color` | pixels to the right and down |

All letters take about 0.03 seconds at a size of 18, 0.05 at 32 and 0.6 at 72 with an outline. Digits are all equally wide.
