# API — `loki:texture`

Pictures made from recipes: layers of patterns and noise, painted on top of each other. A core module: every VM has it, and it needs no window. Source of truth: `TEXTURE_MODULE` in [`loki/texture_mod.odin`](../../../loki/texture_mod.odin).

```c
import "loki:texture";
```

Ready-made recipes (stone, bricks, rust, neon...) are in [`std:art/shiny`](../std/art.md#stdartshiny), and [`sdl:textures`](../sdl/sdl3.md#generated-textures) puts them on the screen. How to use them together: [HOWTO — generated textures](../../HOWTO/generated-textures.md).

| Signature | Notes |
|---|---|
| `Image image(Recipe r, int w, int h)` | one picture. Its height is one tile; a wider one shows more of the plane |
| `Layer pattern(Pattern kind, Layer args)` | one scalar pattern node with its arguments; recipes compose the returned layers. Existing `Layer{ .pattern = ..., ... }` literals still work |
| `Image tile(Recipe r, int size)` | `size` x `size` pixels that repeat without a seam |
| `Image chunk(Recipe r, int cx, int cy, int size)` | a piece of an endless plane. It fits to its neighbours, `cx + 1` and so on |
| `Image[] frames(Recipe r, int size, int count)`, `Maps[] frames_maps(Recipe r, int size, int count)` | tiles that follow each other as a loop, for recipes with layers that move |
| `Image! decode(binary file)` | the picture in a PNG or JPEG file |
| `Maps image_maps(Recipe r, int w, int h)`, `Maps tile_maps(Recipe r, int size)`, `Maps chunk_maps(Recipe r, int cx, int cy, int size)` | the same recipe for a surface that shaders light, painted once |
| `Image relief(float[] heights, int w, int h, float step, float strength = 1)` | a normal map from heights of your own, `w` * `h` of them row by row, `step` apart: a mountain keeps its ridges on a coarse mesh |

The same recipe always gives the same picture. Large pictures are painted by several threads.

`Ramp`, `Radial`, `Conic` and `Xor` start again at every tile, so with most settings you see where. All other patterns have no seam, except a `Custom` one that isn't made to repeat.

`texture.Image` has `int w, h` and `binary rgba` (4 bytes a pixel, from the top left), `int color(int x, int y)` as `0xRRGGBB` and `int alpha(int x, int y)`.

`texture.Maps` has three of them, for `g3d.mapped`:

| Field | Notes |
|---|---|
| `Image color` | without the painted light of the relief |
| `Image normal` | the heights as directions, as steep as `relief` makes them look. Green is up, as in glTF. Alpha: how shiny the surface is |
| `Image glow` | what shines by itself, on black |

## `texture.Recipe`

| Field or method | Notes |
|---|---|
| `Layer[] layers` | painted in order, starting from black |
| `float relief` | light from the top left on the layers' heights. 0 is none, 1 is normal |
| `int seed` | other random choices |
| `float time` | for layers that move: 0 to 1 is one loop. At 0 nothing has moved yet, so it is the still picture |
| `Recipe at(float time)` | the same at another time |
| `bool moves()` | true if a layer moves |
| `Recipe vary(int seed)` | the same with another seed |
| `Recipe plus(Layer l)` | the same with one more layer on top |

## `texture.Layer`

Fields left at 0 mean the default. Sizes are in cells, so a pattern looks the same at every size of picture.

| Field | Default | Notes |
|---|---|---|
| `Pattern pattern` | `.Solid` | see below |
| `int across`, `int down` | 4, `across` | cells in one tile. `Xor` and `Plasma`: 1. For `Stripes`, `Waves` and `Ramp` 0 is really 0 and negative `down` leans the opposite way (exact seamless diagonals) |
| `int octaves`, `float gain` | 4, 0.5 | of noise: levels of detail, and how strong each is against the one before. For `Rings`: concentric rings per cell |
| `float width` | by pattern | of lines, joints, dots or stripes |
| `float soft` | one pixel | how far edges fade |
| `float jitter` | by pattern | irregularity of `Cells`, `Cracks`, `Dots`, uneven brick offsets and `Fibers`; `Circuit`: how many lines |
| `float warp`, `int warp_across` | 0, `across` | bends the pattern by noise, up to `warp` cells; the noise has `warp_across` cells |
| `int seed` | 0 | layers with the same pattern, cells and seed lie exactly on each other |
| `bool per_cell` | | one random value for each cell in place of its shape: bricks of different colours |
| `float low`, `float high` | 0, 1 | stretches the values between them to 0..1 |
| `float power` | 1 | above 1 darkens the middle, below 1 brightens it |
| `bool invert` | | after `low`, `high` and `power` |
| `int steps`, `bool dither` | | only so many different values, and mixes them in a fine pattern |
| `int[] colors` | | `0xRRGGBB`, spread from 0 to 1. One colour is painted where the value is high. None: black to white |
| `Blend blend` | `.Mix` | `Multiply`, `Screen`, `Add`, `Overlay`; with `Alpha` the value makes the picture see-through |
| `float amount` | 1 | how much of the layer |
| `bool mask` | | isn't painted itself: the next layer shows only where this one is high. Several in a row count together |
| `float height` | 0 | raises the surface where the value is high, for the relief. Negative cuts into it |
| `bool bare` | | paints nothing: only its height and `dull` count |
| `float glow` | 0 | only in maps: it shines by itself where it is painted, this bright. Layers painted over it cover the light |
| `float dull` | 0 | only in maps: takes away the shine where the value is high, 1 being all of it. Below 0 gives it back |
| `float shift_x`, `float shift_y` | 0, 0 | offsets the pattern in cell units (stays seamless on tiles and chunks) |
| `float angle` | 0 | rotates the pattern around the tile's center in degrees |
| `float move_x`, `float move_y` | 0, 0 | cells it goes in one loop. See below |
| `float churn` | 0 | whole turns of what is random in it, in one loop |
| `float pulse` | 0 | only in maps: its `glow` fades by this much and comes back, 0 to 1 |
| `float(float, float) custom` | | for `Pattern.Custom` (tile coordinates) or `Pattern.CustomTiles` (coordinates within each cell) |

### Layers that Move

A recipe is always painted at one time of its loop, `time`. The end of a loop fits to its start, and a tile has no seam at any time, because all motion goes in whole steps:

- **`move_x`, `move_y`** are rounded to what repeats, but never to nothing. A regular pattern goes whole cells (`Checker`, and `down` in brick bonds and `Hexagons`, two). What is random goes whole tiles, that is `across` or `down` cells: `Noise`, `Ridged`, `Billow`, `ValueNoise`, the `Voronoi` signals, `Grain`, `Cells`, `Cracks`, `Truchet`, `Circuit`, uneven brick offsets, `ArcPavement`, `RandomWeave`, `Fibers`, `Scratches`, `Runes`, `IChing`, everything with `per_cell`, and `Dots` and `Rings` with `jitter`. Chunks of a random pattern that moves fit to their neighbours, but their loop doesn't close.
- **`churn`** keeps a layer where it is. Clouds boil, and so does the noise of `warp`; the middles of `Cells`, `Cracks` and of `Dots` with `jitter` drift about; values of `per_cell` and `Grain` go up and down, so lights blink. `Rings` run outwards, `Conic` turns, `Plasma` flows. Below 0 it goes the other way. It works for chunks too.
- Layers that lie on each other, such as a mask and its colours, need the same motion.
- A `Custom` layer doesn't move by itself: make its function for each time.

| `texture.Pattern` | Value |
|---|---|
| `Solid` | 1 everywhere |
| `Checker`, `Stripes`, `Waves`, `TriangleWave` | hard squares, hard stripes, sine stripes, triangle stripes |
| `Ramp`, `Radial`, `Conic` | gradients: in a line, from the middle, around it |
| `Xor`, `Plasma` | the tricks of old demos |
| `Bricks`, `UnevenBricks`, `UnevenBricks2`, `UnevenBricks3`, `SkewedBricks`, `SkewedUnevenBricks`, `Tiles`, `Hexagons`, `Beehive` | brick bonds, skewed or varied row offsets, square tiles, hexagonal cells and honeycomb outlines |
| `Dots` | 1 inside |
| `Rings` | concentric rings inside each cell (`octaves` = ring count, `width` = thickness, `jitter` = offset) |
| `Cells`, `Cracks` | random cells: high in their middles; the lines between them |
| `Truchet`, `Circuit` | lines that wind; lines with corners, and pads where they end |
| `ArcPavement`, `Cairo` | repeating arc and diagonal tile joints |
| `Weave`, `RandomWeave`, `DiagonalWeave`, `Mesh` | over-under, seeded over-under, diagonal and regular crosshatch lines |
| `Fibers`, `Runes`, `IChing`, `Scratches` | seeded strands, abstract glyph strokes, broken trigram strokes and short scratches |
| `Noise`, `Ridged`, `Billow` | clouds, mountain ridges, puffs |
| `Grain` | a random value for every cell |
| `Custom` | your own function. It gets a place, where 1 is one tile, and gives 0 to 1. It runs once for each pixel, in Loki, so it is much slower than the others |
| `ValueNoise` | smooth interpolation of seeded random values at grid corners; `churn` animates those values |
| `VoronoiF1`, `VoronoiF2` | Euclidean distance to the nearest, respectively second-nearest, seeded point. F1 is clamped to 1; F2 is divided by 2 then clamped |
| `VoronoiGap` | F2 minus F1, clamped to 0..1: dark at cell boundaries |
| `VoronoiFacet` | `1 - max(abs(dx), abs(dy))` to the nearest Euclidean site, clamped to 0..1; piecewise planar height for angular facets |
| `CustomTiles` | calls `.custom` once per pixel with coordinates local to the repeating cell |

The Voronoi distances use grid-cell coordinates (one unit per cell on each axis), even when `across` and `down` differ. Their `jitter` defaults to 1, as with `Cells`, and `per_cell` instead returns the nearest site's seeded value. All four use the same sites for matching seed and dimensions. `ValueNoise` is a single smooth lattice, not fractal gradient `Noise`; `octaves` and `gain` do not affect it.

`per_cell` is for patterns with cells: `Checker`, `Stripes`, `Waves`, `Ramp`, the brick/tile patterns, `Dots`, `Cells`, `Cracks` and the `Voronoi` signals.

Each layer produces one scalar signal, not several independent outputs. `pattern(kind, args)` constructs a layer for that signal; recipes compose signals into color, height and glow through ordinary layers. `CustomTiles` takes a scalar callback rather than an arbitrary image input, so it does not expose the several map outputs of a graph node.

A picture of no pixels or of more than 64 million, or a `Custom` layer without its function, is a mistake in the script: a runtime error.
