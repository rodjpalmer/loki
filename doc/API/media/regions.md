# API — `std:earth/region`, and the `.chunk` file

Pieces of the real world for games: heights, land cover, water, roads, buildings, names. A **chunk** is a tenth of a degree of latitude and longitude, 11 km from south to north and 11 km or less from west to east. A **region** is a folder with chunks that belong to a game. It goes into `assets`, and needs no network. `apps/geofetch` makes them.

```
zugspitze/
  region.toml           name, start, and which builder made which layer
  474_109.chunk
  474_110.chunk
```

## Using a Region

```c
import "std:earth/region";

region.Region here = try region.open("zugspitze");      // the folder in assets
float y = here.height(120, -300);                       // 120 m east and 300 m north of its start
for (region.Chunk c : here.around(0, 0, 5000)) {
    region.Things roads = try c.things("roads");
    for (int i : 0..roads.count) for (int p : 0..roads.parts(i)) build_road(roads.kind(i), here.line(c, roads, i, p));
}
for (string s : here.credits()) print(s);               // show them somewhere
```

`std:earth/region` needs no window and no network. Source of truth: [`std/earth/region.loki`](../../../std/earth/region.loki). A program that uses every layer: [`apps/geofetch/preview.loki`](../../../apps/geofetch/preview.loki). How to make regions: [HOWTO — maps of the world](../../HOWTO/world-maps.md).

| Signature | Notes |
|---|---|
| `Region! open(string folder)` | a folder in `assets` |
| `Region! open_from(binary!(string) reader)` | from anywhere: `reader` gives a file of the folder by its name |
| `Key key_of(geo.Place p)`, `string file_name(Key k)` | `Key{int row, col}` |
| `Chunk! read(binary file)`, `Chunk create(Key key, string made, string by)` | one chunk. `.Invalid` if the file is damaged |
| `string[] credits_of(Chunk c, string[] ids = [])` | whom to credit for one chunk |
| `int[] rounded(int[] points, int steps = 4)` | the corners of an outline whose `curve` is 1 |
| `Grid painted(Things areas, int across, int down)` | areas as a grid of cells, as fine as you need. The last area that covers a cell counts |
| `Grid grid_of(f32[] values, int across, int down, bool cells = false, string[] kinds = [])`, `Things things_of(string shape, string[] numbers = [], string[] texts = [])` | to make your own |

`Region`: metres count from its start, x to the east and z to the south.

| Field or method | Notes |
|---|---|
| `string name`, `geo.Place start`, `Plan plan` | from `region.toml` |
| `Point point(geo.Place p)`, `geo.Place place(float x, float z)` | there and back. `Point{float x, z}` |
| `Point chunk_size()` | in metres |
| `Chunk chunk(Key k)` | `null` if the region doesn't have it. It is read once and kept; `problem` says why one could not be read |
| `void forget(Key k)` | frees one that is far away |
| `Chunk[] around(float x, float z, float metres)` | those that are nearer than that, the nearest first |
| `float height(float x, float z)` | above the sea. 0 where there is no chunk |
| `float[] line(Chunk c, Things t, int i, int part)` | x, z, x, z... of a part of a thing. Curves become short lines |
| `string[] credits(string[] ids = [])` | of all chunks read so far, each once. `ids`: only of these layers |

`Chunk`: a layer is unpacked when it is asked for, and kept.

| Method | Notes |
|---|---|
| `bool has(string id)`, `Layer find(string id)` | |
| `Grid! grid(string id)`, `Things! things(string id)`, `texture.Image! picture(string id)` | one layer. `.NotFound` if the chunk doesn't have it. A picture has the north on top |
| `geo.Place place(int x, int y)` | of a position in the chunk |
| `put_grid(id, grid, origins, builder, exact = 0.1)`, `put_things(id, things, origins, builder)`, `put_picture(id, image, origins, builder)` | replace a layer. `exact`: steps that heights are rounded to |
| `binary write()` | the file |

| `Grid` | Notes |
|---|---|
| `f32[] values`, `int across, down`, `float low, high` | rows from south to north |
| `float at(float x, float y)` | x to the east and y to the north, from 0 to 1, between the four around it |
| `int nearest(x, y)`, `string kind(x, y)` | for grids of kinds |

| `Things` | Notes |
|---|---|
| `int count`, `string kind(int i)`, `int[] ids` | |
| `int parts(int i)`, `int[] points(int i, int part)`, `int[][] all_parts(int i)` | x, y, x, y... in units of the chunk |
| `float number(int i, string field)`, `string text(int i, string field)` | NaN and `""` if it isn't known |
| `void add(string kind, int id, int[][] parts, map[string]float n = {}, map[string]string t = {})` | |

## Chunks

The world is a fixed grid, the same for every region, so that chunks of any origin fit to each other and none is fetched twice.

- The key of a chunk is `row = floor(lat * 10)`, `col = floor(lon * 10)`: its south-west corner. `474_109` begins at 47.4° N, 10.9° E, and `-339_1512` at 33.9° S, 151.2° E. Rows go from -900 to 899, columns from -1800 to 1799. East of column 1799 comes -1800.
- Positions in a chunk are whole numbers from its south-west corner: `x` to the east and `y` to the north, from 0 to 1 000 000. One is a ten-millionth of a degree, about a centimetre, as in OpenStreetMap itself: `lat = (row * 1000000 + y) / 10000000`.
- What lies in several chunks:
  - **Grids** share the points on the edge, or have cells that end there. The outlines of `cover` may miss each other there by a cell (10 m).
  - **Lines and areas** are cut at the edge. An edge of an area with both ends at 0, or both at 1 000 000, is such a cut and no real shore. The parts in all chunks have the same `id`.
  - **Buildings and points** aren't cut. They are in the chunk of their south-west corner, and may stick out of it.

### In a Game

Degrees become metres with one `lat0` and `lon0` for the whole world, so that all chunks fit without gaps. With R = 6371008.8 m:

```
x =  (lon - lon0) * pi / 180 * R * cos(lat0)        to the east
z = -(lat - lat0) * pi / 180 * R                    to the south, as in sdl:g3d
```

Away from `lat0`, distances from west to east are off: at 47° by 1.7 % after 100 km.

## The Layers

A chunk has any of these. Programs may add others. These names always mean the same:

| Layer | Shape | Kinds | Fields |
|---|---|---|---|
| `heights` | grid of points, 361 x 361 (every 1/3600°, 31 m) | | metres above the sea |
| `cover` | areas | see below | `curve`, `species` |
| `canopy` | grid of cells, as fine as the builder likes | | how high the trees stand, in metres; 0: none |
| `species` | a table | `needle`, `leaf`, `palm`, `shrub`, `herb`, `grass`, `fern` | `seen`, `latin`, `genus`, `family` |
| `animals` | a table | `bird`, `mammal`, `reptile`, `amphibian`, `fish`, `insect`, `spider` | `seen`, `latin`, `genus`, `family` |
| `picture` | grid of cells with 3 bands | | red, green and blue, as seen from space |
| `climate` | a table of 12 | `january` to `december` | `warm` (°C), `rain` (mm a day), `wind` (m/s), `cloud` (%) |
| `rock` | 3 x 3 points | `limestone`, `sandstone`, `slate`, `granite`, `gneiss`, `basalt`, `volcanic`, `salt`, `loose`, `ice`, `unknown` | `name`, `age` |
| `water` | areas | `sea`, `lake`, `river` | `level`, `name` |
| `streams` | lines | `river`, `canal`, `stream` | `width`, `name` |
| `roads` | lines | `motorway`, `main`, `street`, `track`, `path`, `rail`, `lift`, `runway` | `width`, `level`, `name` |
| `buildings` | areas | `building`, `church`, `tower`, `hall` | `height`, `name` |
| `trees` | points | `tree` | `height`, `latin` |
| `hedges` | lines | `hedge`, `row` | `height`, `latin` |
| `places` | points | `city`, `town`, `village`, `hamlet`, `peak`, `pass`, `hut`, `airport`, `sight` | `height`, `people`, `name` |

The `level` of water is how high its surface lies, in metres above the sea, the same in all chunks that a lake is in; that of rivers isn't known. The `level` of a road is 1 or more on a bridge and less than 0 in a tunnel.

### `cover`

What the ground is, everywhere. There is no layer for woods: a wood is cover.

Areas may lie over each other, and **the last one counts**. So each place has one answer, and the first area is the whole chunk, for places that nothing else covers. A game that wants a grid paints one from them, as fine as it needs: coarse for the far view, a metre for walking.

**Curves:** where `curve` is 1, the points aren't the corners but the control points of quadratic Bézier curves, each from the middle of one side to the middle of the next. Such an outline is smooth at any size. Points on the edge of the chunk stay corners, so that neighbours fit. Fields and parks, which people measured, have 0; shapes traced from satellite pictures have 1.

`species` is the latin name if it is known, as for some planted woods.

| Group | Kinds |
|---|---|
| woods | `forest` (not known which), `needle forest`, `leaf forest`, `mixed forest`, `mangrove` |
| low plants | `scrub`, `grass`, `moss`, `wetland` |
| fields | `crops`, `orchard`, `vineyard` |
| bare | `bare` (not known which), `rock`, `scree`, `sand` |
| others | `unknown`, `water`, `ice`, `urban`, `park` |

### `species`

What grows in the chunk, for games that want the right trees. GBIF doesn't say how a plant grows, so `leaf` and `shrub` go by a list of the common genera; other woody plants count as `herb`. A game looks for a model by `latin`, then `genus`, then `family`, and last by the kind, which every generator has. `seen` is how often people reported it. That isn't how common it is: a rare orchid is reported more often than the spruces around it.

### `animals`

The wild animals that people have seen in the chunk, up to 40 birds and 15 to 25 of each other group. `fauna.preset_for(name)` of [`std:life/fauna`](../std/life.md#stdlifefauna) finds a body for a `latin` name, a `genus` or a `family`, in this order. Cattle, sheep and pets aren't in it: a game puts them on the grass of `cover`.

## Builders

`geofetch` makes each layer with a builder, and there can be several for the same layer. A file looks the same whichever made it, so a game doesn't have to know.

| Layer | Builder | In | From |
|---|---|---|---|
| `heights` | `terrarium` | simple | Terrain Tiles, 30 m |
| `cover` | `worldcover` | simple | OpenStreetMap over ESA WorldCover (10 m), traced and smoothed, with the larger clearings in woods |
| `water`, `streams`, `roads`, `buildings`, `places` | `osm` | simple | OpenStreetMap |
| `climate` | `power` | simple | NASA POWER, means of many years |
| `trees`, `hedges` | `osm` | full | OpenStreetMap |
| `picture` | `sentinel` | full | Sentinel-2 cloudless 2016 by EOX, 1024 x 1024 |
| `rock` | `macrostrat` | full | Macrostrat |
| `species`, `animals` | `gbif` | full | GBIF, records that are CC0 or CC BY |

The heights have single wrong points, hundreds of metres off, which the builder takes out. Some places have none: just west of 180° the sea is flat at 0.

Nobody makes `canopy` yet: the data of Meta and WRI has one height for each metre, but no smaller versions, and in rows as wide as 66 km, so that a chunk needs far more than its own share of the file.

`region.toml` has the choice, so that a region can be made again:

```toml
name = "Zugspitze"
start = [47.4211, 10.9853]
detail = "simple"           # or "full"

chunks = ["474_109"]

[layers]                    # what differs from that
species = "gbif"
buildings = "none"
```

A builder of your own is a class with `id()`, `version()` and `build(Work w)`, added to the list in [`apps/geofetch/builders.loki`](../../../apps/geofetch/builders.loki). `Work` fetches, tries again when a server is busy, and has what OpenStreetMap says about the chunk; `w.chunk` takes the layers with their credits.

## The File

Version 1. All numbers are little-endian. The parts follow each other without gaps:

| Bytes | What |
|---|---|
| 8 | `LOKIGEO` and a line feed (`4C 4F 4B 49 47 45 4F 0A`) |
| 4 | version, u32: 1 |
| 4 | `H`, the length of the header, u32 |
| `H` | the header: a JSON object in UTF-8 |
| the rest | the layers; their places count from here |

A reader ignores what it doesn't know: other keys, other layers, other `shape`s. The version only goes up when an old reader would read something wrong.

### The Header

```json
{
  "row": 474, "col": 109, "made": "2026-12-30", "by": "geofetch 1.0",
  "layers": [
    {"id": "heights", "shape": "grid", "from": 0, "size": 171023, "full": 260642, "crc": 305419896, "builder": "terrarium 1",
     "origin": [{"credit": "...", "licence": "...", "link": "https://...", "source": "https://...", "taken": "2026-12-30"}],
     "grid": {"across": 361, "down": 361, "cells": false, "bytes": 2, "bands": 1, "scale": 0.1, "base": 640.2, "low": 640.2, "high": 2936.4}},
    {"id": "cover", "shape": "areas", "...": "...",
     "things": {"count": 340, "parts": 415, "points": 20110, "kinds": ["grass", "needle forest"], "numbers": ["curve"], "texts": ["species"]}},
    {"id": "roads", "shape": "lines", "...": "...",
     "things": {"count": 512, "parts": 530, "points": 9120, "kinds": ["street", "path"], "numbers": ["width", "level"], "texts": ["name"]}}
  ]
}
```

- `from` and `size` are the bytes of the layer in the file, packed with zlib. `full` is its size unpacked, and `crc` the CRC-32 of the unpacked bytes.
- `shape` is `grid`, `points`, `lines`, `areas` or `table`. A table has things without any points.
- `builder` is what made the layer, and its version.
- `origin` names everybody whose data is in the layer: the `credit` word for word, the `licence`, a `link` to it, the `source` and the day it was `taken`. A program shows the credits of all layers that it uses.

### A Grid

With `bands` of 3 it is a picture: red, green and blue follow each other as three grids of `bytes` 1. Otherwise `bands` is 1 or missing.

Unpacked it is `across * down` unsigned whole numbers of `bytes` bytes (1 or 2), in rows from south to north, each from west to east. Without `cells` the first and last of a row lie on the edges of the chunk, and the next chunk has them too. With `cells` each number stands for a square.

Each number is stored as the difference to the one before it in its row, modulo 256 or 65536; the first of a row as the difference to the first of the row before, and the very first as it is. The value is `number * scale + base`, or with `kinds` a place in that list.

### Points, Lines, Areas, Tables

Unpacked, these follow each other, with n = `count`, p = `parts` and q = `points`:

| What | Bytes | |
|---|---|---|
| i64 × n | the `id` of each thing | 0: none. From OpenStreetMap: its number there * 4, plus 1 for a node, 2 for a way, 3 for a relation |
| i32 × (n + 1) | first part of each thing | begins with 0, never goes down, ends with p |
| i32 × (p + 1) | first point of each part | begins with 0, never goes down, ends with q |
| i32 × 2q | x and y of each point | the first point of a part as it is, each other as the difference to the one before |
| f32 × n for each of `numbers` | | NaN: unknown |
| i32 × (n + 1), then UTF-8, for each of `texts` | where each text begins in the bytes after it | begins with 0, never goes down, ends with the length |
| u16 × n | the kind of each thing, a place in `kinds` | |

An area's first part is its edge and the others are holes; the last point isn't the first again. A point has one part with one point.
