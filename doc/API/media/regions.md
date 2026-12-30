# API — `std:region`, and the `.region` file

A piece of the real world in one file: heights, water, roads, buildings, names. A game puts it into its `assets` and needs no network. [`apps/geofetch`](../../../apps/geofetch/geofetch.loki) makes them. Source of truth: [`std/region.loki`](../../../std/region.loki), and for the format the second half of this page.

How to use it: [HOWTO — maps of the world](../../HOWTO/world-maps.md#a-piece-of-the-world-for-a-game).

## `std:region`

Needs no window and no network.

```c
import "loki:app";
import "std:region";

region.Region r = try region.read(try app.assets.read("zugspitze.region"));
region.Grid ground = try r.grid("heights");
print(ground.at(1200, -300));                       // metres above the sea
region.Things roads = try r.things("roads");
for (int i : 0..roads.count) print(roads.kind(i), roads.text(i, "name"), roads.points(i, 0));
```

Places in it are metres from the middle: x to the east, z to the south, as in [`sdl:g3d`](../sdl/g3d.md).

| Signature | Notes |
|---|---|
| `Region! read(binary file)` | `.Invalid` for a damaged file. Layers are unpacked when you ask for them |
| `Region create(string name, Place middle, float width, float height)` | an empty one, in metres |

| `Region` | Notes |
|---|---|
| `string name`, `made`, `by`, `Place middle`, `float width`, `height` | |
| `Layer[] layers`, `bool has(string id)`, `string[] credits()` | the credits have to be shown somewhere in the game |
| `Grid! grid(string id)`, `Things! things(string id)` | one layer. `.NotFound` if it isn't in the file |
| `void! put_grid(string id, Grid g, Origin o, float exact = 0.1)`, `void! put_things(string id, Things t, Origin o)` | adds a layer, or replaces it. `exact`: numbers are rounded to steps of this, or coarser if they would not fit |
| `binary write()` | the file |
| `Place place(float x, float z)`, `Spot spot(Place p)` | between metres and degrees |
| `Origin{string credit, licence, source, taken}` | whose data it is, where from, and the day |

| `Grid` | Notes |
|---|---|
| `f32[] values`, `int across`, `down`, `float step`, `low`, `high` | rows from north to south; `step` metres between two |
| `string[] classes` | for land cover: what the numbers 0, 1... mean |
| `float at(float x, float z)`, `int nearest(float x, float z)` | between the four around it; the class there |
| `Grid coarser(int times)` | the mean of so many by so many: for what is far away |

| `Things` | Notes |
|---|---|
| `string shape` | `"points"`, `"lines"`, `"areas"` or `"none"`, a table |
| `int count`, `string kind(int i)`, `string[] kinds` | |
| `int parts(int i)`, `float[] points(int i, int part)` | x, z, x, z... An area's first part is its edge, the others are holes. The last point isn't the first again |
| `float number(int i, string field)`, `string text(int i, string field)` | NaN and `""` if unknown |
| `Things things_of(string shape, string[] kinds, string[] numbers, string[] texts)` | makes an empty one, to fill with |
| `void! add(string kind, float[][] parts, map[string]float numbers = {}, map[string]string texts = {})` | |

## The Layers

A program may add others. These names always mean the same:

| Layer | Shape | Kinds | Fields |
|---|---|---|---|
| `heights` | grid | | metres above the sea |
| `cover` | grid | `none`, `water`, `forest`, `scrub`, `grass`, `crops`, `bare`, `snow`, `urban`, `wetland` | |
| `water` | areas | `lake`, `river` | `name` |
| `streams` | lines | `river`, `canal`, `stream` | `width`, `name` |
| `woods` | areas | `wood`, `orchard`, `scrub` | |
| `roads` | lines | `motorway`, `main`, `street`, `track`, `path`, `rail`, `lift` | `width`, `level`, `name` |
| `buildings` | areas | `building`, `church`, `tower`, `hall` | `height`, `name` |
| `places` | points | `city`, `town`, `village`, `hamlet`, `peak`, `pass`, `hut` | `height`, `people`, `name` |

`level` is 1 or more on a bridge and less than 0 in a tunnel. The sea is no area: it is where `heights` are 0 or less.

## The File

Version 1. All numbers are little-endian. The parts follow each other without gaps:

| Bytes | What |
|---|---|
| 8 | `LOKIGEO` and a line feed (`4C 4F 4B 49 47 45 4F 0A`) |
| 4 | version, u32: 1 |
| 4 | `H`, the length of the header, u32 |
| `H` | the header: a JSON object in UTF-8 |
| the rest | the layers; their places count from here |

A reader ignores what it doesn't know: other keys, other layers, other `kind`s of layers. The version only goes up when an old reader would read something wrong.

### The Header

```json
{
  "name": "Zugspitze", "made": "2026-12-30", "by": "geofetch 1.0",
  "middle": {"lat": 47.4211, "lon": 10.9853}, "width": 40000, "height": 40000,
  "layers": [
    {"id": "heights", "kind": "grid", "from": 0, "size": 2411023, "full": 4004001, "crc": 305419896,
     "origin": {"credit": "...", "licence": "...", "source": "https://...", "taken": "2026-12-30"},
     "grid": {"across": 1415, "down": 1415, "step": 28.3, "bytes": 2, "scale": 0.1, "base": 640.2, "low": 640.2, "high": 2936.4, "classes": []}},
    {"id": "roads", "kind": "things", "from": 2411023, "size": 40233, "full": 96210, "crc": 19088743,
     "origin": {"credit": "...", "licence": "...", "source": "https://...", "taken": "2026-12-30"},
     "things": {"shape": "lines", "count": 512, "parts": 530, "points": 9120, "unit": 0.1, "kinds": ["street", "path"],
                "numbers": ["width", "level"], "texts": ["name"]}}
  ]
}
```

- `width` and `height` are metres from edge to edge, `middle` is at x = 0, z = 0.
- `from` and `size` are the bytes of the layer in the file, packed with zlib. `full` is its size unpacked, and `crc` the CRC-32 of the unpacked bytes.

### From Metres to Degrees

With R = 6371008.8 m, the middle at `lat0` and `lon0`, and angles in degrees:

```
lat = lat0 - z / R * 180 / pi
lon = lon0 + x / (R * cos(lat0)) * 180 / pi
```

Rows and columns of a grid are therefore lines of latitude and longitude. North of the middle, distances from west to east come out a little too long, and south of it too short: 0.7 % at the edge of 80 km at 47°. A region is meant to be 1 to 100 km wide, and not at the poles.

### A Grid

Unpacked it is `across * down` whole numbers of `bytes` bytes (1 or 2, unsigned), in rows from north to south, each from west to east. The first is at x = -(across - 1) / 2 * step, z = -(down - 1) / 2 * step.

Each number is stored as the difference to the one before it in its row, modulo 256 or 65536; the first of a row is stored as the difference to the first of the row above, and the very first as it is. The value is `number * scale + base`. If `classes` isn't empty, the number is a place in that list.

### Things

Unpacked, these follow each other, with n = `count`, p = `parts` and q = `points`:

| What | Bytes | |
|---|---|---|
| i32 × (n + 1) | first part of each thing | begins with 0, never goes down, ends with p |
| i32 × (p + 1) | first point of each part | begins with 0, never goes down, ends with q |
| i32 × 2q | x and z of each point, in `unit` metres | the first point of a part as it is, each other as the difference to the one before |
| f32 × n for each of `numbers` | | NaN: unknown |
| i32 × (n + 1), then UTF-8, for each of `texts` | where each text begins in the bytes after it | begins with 0, never goes down, ends with the length |
| u16 × n | the kind of each thing, a place in `kinds` | |

Points have one part with one point, `none` has no parts. Areas are cut off at the edge of the region, and so are lines.
