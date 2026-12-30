# API — `std:region`, and the `.chunk` file

> Draft, for discussion. There is no code yet.

Pieces of the real world for games: heights, land cover, water, roads, buildings, names. A **chunk** is a tenth of a degree of latitude and longitude, 11 km from south to north and 11 km or less from west to east. A **region** is a folder with chunks that belong to a game. It goes into `assets`, and needs no network. `apps/geofetch` makes them.

```
zugspitze/
  region.toml           name, start, credits
  474_109.chunk
  474_110.chunk
```

## Chunks

The world is a fixed grid, the same for every region, so that chunks of any origin fit to each other and none is fetched twice.

- The key of a chunk is `row = floor(lat * 10)`, `col = floor(lon * 10)`: its south-west corner. `474_109` begins at 47.4° N, 10.9° E, and `-339_1512` at 33.9° S, 151.2° E. Rows go from -900 to 899, columns from -1800 to 1799. East of column 1799 comes -1800.
- Positions in a chunk are whole numbers from its south-west corner: `x` to the east and `y` to the north, from 0 to 1 000 000. One is a ten-millionth of a degree, about a centimetre, as in OpenStreetMap itself: `lat = (row * 1000000 + y) / 10000000`.
- What lies in several chunks:
  - **Grids** share the points on the edge, or have cells that end there.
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
| `cover` | grid of cells, 1200 x 1200 (every 1/12000°, 9 m) | see below | |
| `water` | areas | `sea`, `lake`, `river` | `level`, `name` |
| `streams` | lines | `river`, `canal`, `stream` | `width`, `name` |
| `roads` | lines | `motorway`, `main`, `street`, `track`, `path`, `rail`, `lift` | `width`, `level`, `name` |
| `buildings` | areas | `building`, `church`, `tower`, `hall` | `height`, `name` |
| `plants` | points, or lines | `tree`, `row`, `hedge` | `height` |
| `places` | points | `city`, `town`, `village`, `hamlet`, `peak`, `pass`, `hut` | `height`, `people`, `name` |

The `level` of water is how high its surface lies, in metres above the sea, the same in all chunks that a lake is in. The `level` of a road is 1 or more on a bridge and less than 0 in a tunnel.

### `cover`

What the ground is, everywhere, one answer for each place. There is no layer for woods: a wood is cover.

| Group | Kinds |
|---|---|
| woods | `forest` (not known which), `needle forest`, `leaf forest`, `mixed forest`, `mangrove` |
| low plants | `scrub`, `grass`, `moss`, `wetland` |
| fields | `crops`, `orchard`, `vineyard` |
| bare | `bare` (not known which), `rock`, `scree`, `sand` |
| others | `unknown`, `water`, `ice`, `urban`, `park` |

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
    {"id": "heights", "shape": "grid", "from": 0, "size": 171023, "full": 260642, "crc": 305419896,
     "origin": [{"credit": "...", "licence": "...", "source": "https://...", "taken": "2026-12-30"}],
     "grid": {"across": 361, "down": 361, "cells": false, "bytes": 2, "scale": 0.1, "base": 640.2, "low": 640.2, "high": 2936.4}},
    {"id": "cover", "shape": "grid", "...": "...",
     "grid": {"across": 1200, "down": 1200, "cells": true, "bytes": 1, "kinds": ["unknown", "grass", "needle forest"]}},
    {"id": "roads", "shape": "lines", "...": "...",
     "things": {"count": 512, "parts": 530, "points": 9120, "kinds": ["street", "path"], "numbers": ["width", "level"], "texts": ["name"]}}
  ]
}
```

- `from` and `size` are the bytes of the layer in the file, packed with zlib. `full` is its size unpacked, and `crc` the CRC-32 of the unpacked bytes.
- `origin` names everybody whose data is in the layer. The credits have to be shown somewhere in the game.

### A Grid

Unpacked it is `across * down` unsigned whole numbers of `bytes` bytes (1 or 2), in rows from south to north, each from west to east. Without `cells` the first and last of a row lie on the edges of the chunk, and the next chunk has them too. With `cells` each number stands for a square.

Each number is stored as the difference to the one before it in its row, modulo 256 or 65536; the first of a row as the difference to the first of the row before, and the very first as it is. The value is `number * scale + base`, or with `kinds` a place in that list.

### Points, Lines, Areas

Unpacked, these follow each other, with n = `count`, p = `parts` and q = `points`:

| What | Bytes | |
|---|---|---|
| i64 × n | the `id` of each thing | 0: none |
| i32 × (n + 1) | first part of each thing | begins with 0, never goes down, ends with p |
| i32 × (p + 1) | first point of each part | begins with 0, never goes down, ends with q |
| i32 × 2q | x and y of each point | the first point of a part as it is, each other as the difference to the one before |
| f32 × n for each of `numbers` | | NaN: unknown |
| i32 × (n + 1), then UTF-8, for each of `texts` | where each text begins in the bytes after it | begins with 0, never goes down, ends with the length |
| u16 × n | the kind of each thing, a place in `kinds` | |

An area's first part is its edge and the others are holes; the last point isn't the first again. A point has one part with one point.
