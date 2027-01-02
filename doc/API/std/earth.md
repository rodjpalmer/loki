# API — Standard Library: The Real World (`std:earth/*`)

Places on the earth, squares of web maps, heights of the ground, and a map of the world to drag and zoom, written in Loki, in [`std/earth`](../../../std/earth). Only `slippy` needs a window.

How to use it: [HOWTO — maps of the world](../../HOWTO/world-maps.md). A whole program: [`apps/atlas`](../../../apps/atlas/atlas.loki).

See also: [Core (`std:*`)](core.md), [Life (`std:life/*`)](life.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:earth/geo`](#stdearthgeo) | places, how far they are apart, the squares of web maps |
| [`std:earth/tiles`](#stdearthtiles) | fetches squares of web maps and keeps them |
| [`std:earth/terrain`](#stdearthterrain) | how high the ground is, anywhere |
| [`std:earth/places`](#stdearthplaces) | finds places by their names |
| [`std:earth/slippy`](#stdearthslippy) | a map of the world to drag and zoom, with pins and tracks |
| [`std:earth/region`](../media/regions.md) | pieces of the real world for games, from files that `apps/geofetch` makes |
| [`std:earth/nature`](#stdearthnature) | observations of climate, ground, plants and animals in a region |

## `std:earth/geo`

Needs no window. `Place{float lat, lon}` is in degrees, with north and east counting up. `Spot{float x, y}` is the same place on the usual map of the web (Mercator), from 0 to 1, with (0, 0) at the top left. `Tile{int z, x, y}` is a square of it: zoom `z` has 2^z by 2^z of them.

| Signature | Notes |
|---|---|
| `Spot spot(Place p)`, `Place place(Spot s)` | there and back. The map ends at 85.05° north and south |
| `Tile tile_at(Place p, int z)` | |
| `float distance(Place a, Place b)`, `float length(Place[] way)` | in metres |
| `Place moved(Place p, float east, float south)` | so many metres away, up to some hundred kilometres |
| `Place[] evenly(Place[] way, int count)` | places along a way with the same distance between all of them |
| `float metres_per_pixel(float lat, float zoom)` | |
| `string written(Place p, int digits = 4)` | `"52.5200° N, 13.4050° E"` |
| `string written_length(float metres)` | `"350 m"`, `"2.4 km"` |

## `std:earth/tiles`

Fetches squares of a map and keeps them. Needs a network, but no window.

| Signature | Notes |
|---|---|
| `Source streets()`, `outdoors()`, `from_space()` | OpenStreetMap; CyclOSM, with hills and contour lines; Blue Marble of NASA |
| `Source heights()` | the height of the ground, packed into colours for `std:earth/terrain` |
| `Source{string id, name, url, credit, int least, most, bool dark, regions, lasting, int at_once}` | any other: `url` has `{z}`, `{x}` and `{y}`, `id` names the folder of its tiles, `regions` allows whole regions, `lasting` keeps tiles for good, `at_once` is how many connections (2) |
| `Store store(Source source, string agent)` | `agent` names your program and a way to reach you, as those who run the servers ask |

| `Store` | Notes |
|---|---|
| `Tile[] covering(Place north_west, Place south_east, int z)` | all tiles of a region |
| `void! fetch(Tile[] all, void(int, int) said = null)` | waits until all are here; `said` hears how many are, of how many. `.Denied` for more than one tile if the source doesn't allow regions, as OpenStreetMap doesn't. 4096 at most |
| `binary! read(Tile t)`, `string find(Tile t)` | the file; its name in `app.state`, or `""` |
| `void tick()`, `string want(Tile t)` | for programs with a window: `tick` once a frame, then `want` gives the name, or `""` and asks for the tile |
| `string problem` | why the last one failed, or `""` |
| `void forget(Tile t)`, `void close()` | for a damaged one; ends the threads |

Tiles are kept in [`app.state`](../sys/app.md), under `tiles/`: lasting ones for good, others for one to two months. [`texture.decode`](../media/texture.md) reads their pixels.

## `std:earth/terrain`

How high the ground is, anywhere. Needs a network the first time, but no window.

| Signature | Notes |
|---|---|
| `Terrain open(string agent, int zoom = 12)` | 12 has a height every 38 m at the equator, and each level more halves that. 15 is the most, and more than 14 rarely shows more |
| `Climb climb(float[] heights, float least = 5)` | `float up, down, low, high`. Changes of less than `least` metres don't count |

| `Terrain` | Notes |
|---|---|
| `float! height(Place p)` | metres above the sea, or below |
| `float[]! profile(Place[] way, int count = 200)` | along a way, evenly |
| `Grid! grid(Place middle, float metres, int across, void(int, int) said = null)` | a square for a game: `f32[] heights` in rows from the north, `int across`, `float step`, `low`, `high`, and `float at(float x, float z)` in metres from the middle, x to the east and z to the south |
| `bool ready(Place[] all)` | for programs with a window: true when `height` at all of them won't wait. If not, they are asked for |
| `void close()` | |

The data is 5 to 30 m fine on land, by region, so sharp peaks are some metres low, and it is much coarser under the sea. Show `tiles.heights().credit` with it.

## `std:earth/places`

Finds places by their names with Nominatim, the search of OpenStreetMap. It waits for the network, so a program with a window asks in a thread, as [`apps/atlas`](../../../apps/atlas/atlas.loki) does. Its server is run by volunteers: ask when the user asks and not at every key, at most once a second, and show "© OpenStreetMap contributors". Source of truth: [`std/earth/places.loki`](../../../std/earth/places.loki).

| Signature | Notes |
|---|---|
| `Found[]! find(string what, string agent, int most = 8)` | `Found{string name; geo.Place at; geo.Place[] corners}`: the best first. The corners, south-west and north-east, are for `View.look_at`. `agent` as for tiles |
| `Found[]! read(string text)` | an answer that you fetched yourself |
| `string for_url(string s)` | text for the query of an address |

## `std:earth/slippy`

Needs SDL3 and a network.

| Signature | Notes |
|---|---|
| `View view(tiles.Source source, string agent)` | `agent` as in `std:earth/tiles` |

| `View` | Notes |
|---|---|
| `void go(Place p, float zoom)`, `void look_at(Place[] places)` | there at once; all of these, as large as fits |
| `void zoom_by(float steps)`, `void move(float dx, float dy)` | softly; by pixels |
| `Place middle()`, `float zoom` | what it shows. Zoom 0 is the world in 256 pixels, and each step doubles it |
| `void set_source(tiles.Source s)` | another map of the same place |
| `Pin[] pins` | `Pin{Place at, string name, int color}`; the name shows under the mouse |
| `Track[] tracks` | `Track{Place[] way, int color, float width}`, in pixels. To change its `way`, put in a new `Track` |
| `bool can_zoom`, `can_pan` | |
| `Place mouse`, `bool inside` | where the mouse is, and whether it is on the map |
| `bool clicked`, `Pin hovered`, `clicked_pin` | since the last frame. A pin is null if there is none |
| `Place to_place(float px, float py)`, `vector.Point to_pixel(Place p)` | from the top left of the map |
| `int pictures.waiting`, `string pictures.store.problem` | tiles that are still missing; why the last one failed, or `""` |
| `string also` | credit for other data that you show on it |
| `void close()` | ends its two threads |

In a window call `feed(Event e)` for each event and `show(x, y, w, h, dt, covered = false)` once a frame; `covered` says that something else has the mouse, such as `ctx.wants_mouse`. Between the widgets of [`loki:ui`](../media/ui.md) call `ui.Rect widget(ctx, dt, height = 300)` instead of both. `input(px, py, over_it, pressed, turned, dt, w, h)` is one frame of the mouse without a window, for tests.

| Signature | Notes |
|---|---|
| `Gpx! read_gpx(string text, int color = 0xd6336c)` | a file of a walk or ride: `string name`, `Track[] tracks`, `Pin[] pins`, `Place[] places()` |

What was seen works without a network later. Two threads fetch the tiles, the middle of the map first; until one is there, a part of a coarser one fills its place. The credit and a scale are always drawn: the maps are free on the condition that the credit is seen.

A [bundle](../runtime/fenrir.md) has to ask for the hosts in its `meta.toml`, for example `net = ["tile.openstreetmap.org:443"]`.

## `std:earth/nature`

Observations from a region of [`std:earth/region`](../media/regions.md). Needs no window, network, biome or builtin models.

```c
region.Region r = try region.open("zugspitze");
nature.Site s = try nature.site(r);
for (nature.Observation p : s.plants) print(p.latin, p.genus, p.family, p.seen);
```

| Signature | Notes |
|---|---|
| `Site! site(region.Region r)` | observations from the region; returns an error if a listed chunk or its layer cannot be read |
| `Site` | `name`, `latitude`, `longitude`; `altitude`, `relief`; ground shares `water`, `woods`, `fields`, `towns`; `sea`; flags `has_heights`, `has_cover`, `has_water`, `has_species`, `has_animals`; `Climate[] climates`; `Observation[] plants`, `animals` |
| `Observation` | source `chunk`, `kind`, `latin`, `genus`, `family`, `seen`; missing `seen` is NaN |
| `Climate` | source `chunk` and `warm`, `rain`, `wind`, `cloud` arrays; missing values are NaN |
| `LAYERS` | the layers it reads besides `heights`, `cover` and `water`, for `r.credits()`: `climate`, `species`, `animals` |

Heights and land cover come from the starting chunk, or the first if it is absent. Other observations come from all chunks, in the region's chunk and row order; repeated and unrecognized species are retained. Empty arrays and the flags distinguish missing layers from observations. Nothing is guessed or mapped to a model. `--layer species=gbif` of `apps/geofetch` adds species observations. Explorer's `nature_biome` adapter makes its own model choices and climate estimates.
