# API — `std:geo` and `std:slippy`

Places on the earth, and a map of the world to drag and zoom, made of the tiles of a web map. Source of truth: [`std/geo.loki`](../../../std/geo.loki) and [`std/slippy.loki`](../../../std/slippy.loki).

How to use it: [HOWTO — maps of the world](../../HOWTO/world-maps.md). A whole program: [`apps/atlas`](../../../apps/atlas/atlas.loki).

## `std:geo`

Needs no window. `Place{float lat, lon}` is in degrees, with north and east counting up. `Spot{float x, y}` is the same place on the usual map of the web (Mercator), from 0 to 1, with (0, 0) at the top left. `Tile{int z, x, y}` is a square of it: zoom `z` has 2^z by 2^z of them.

| Signature | Notes |
|---|---|
| `Spot spot(Place p)`, `Place place(Spot s)` | there and back. The map ends at 85.05° north and south |
| `Tile tile_at(Place p, int z)` | |
| `float distance(Place a, Place b)`, `float length(Place[] way)` | in metres |
| `float metres_per_pixel(float lat, float zoom)` | |
| `string written(Place p, int digits = 4)` | `"52.5200° N, 13.4050° E"` |
| `string written_length(float metres)` | `"350 m"`, `"2.4 km"` |

## `std:slippy`

Needs SDL3 and a network.

| Signature | Notes |
|---|---|
| `Source streets()`, `outdoors()`, `from_space()` | OpenStreetMap; CyclOSM, with hills and contour lines; Blue Marble of NASA |
| `Source{string id, name, url, credit, int least, most, bool dark}` | any other: `url` has `{z}`, `{x}` and `{y}`, `id` names the folder of its tiles |
| `View view(Source source, string agent)` | `agent` names your program and a way to reach you, as those who run the servers ask |

| `View` | Notes |
|---|---|
| `void go(Place p, float zoom)`, `void look_at(Place[] places)` | there at once; all of these, as large as fits |
| `void zoom_by(float steps)`, `void move(float dx, float dy)` | softly; by pixels |
| `Place middle()`, `float zoom` | what it shows. Zoom 0 is the world in 256 pixels, and each step doubles it |
| `void set_source(Source s)` | another map of the same place |
| `Pin[] pins` | `Pin{Place at, string name, int color}`; the name shows under the mouse |
| `Track[] tracks` | `Track{Place[] way, int color, float width}`, in pixels. To change its `way`, put in a new `Track` |
| `bool can_zoom`, `can_pan` | |
| `Place mouse`, `bool inside` | where the mouse is, and whether it is on the map |
| `bool clicked`, `Pin hovered`, `clicked_pin` | since the last frame. A pin is null if there is none |
| `Place to_place(float px, float py)`, `vector.Point to_pixel(Place p)` | from the top left of the map |
| `int tiles.waiting`, `string tiles.problem` | tiles that are still missing; why the last one failed, or `""` |
| `void close()` | ends its two threads |

In a window call `feed(Event e)` for each event and `show(x, y, w, h, dt, covered = false)` once a frame; `covered` says that something else has the mouse, such as `ctx.wants_mouse`. Between the widgets of [`loki:ui`](ui.md) call `ui.Rect widget(ctx, dt, height = 300)` instead of both. `input(px, py, over_it, pressed, turned, dt, w, h)` is one frame of the mouse without a window, for tests.

| Signature | Notes |
|---|---|
| `Gpx! read_gpx(string text, int color = 0xd6336c)` | a file of a walk or ride: `string name`, `Track[] tracks`, `Pin[] pins`, `Place[] places()` |

Tiles are kept in [`app.state`](../sys/app.md), under `tiles/`, for one to two months, and work without a network after that first time. Two threads fetch them, the middle of the map first; until one is there, a part of a coarser one fills its place. The credit and a scale are always drawn: the maps are free on the condition that the credit is seen. Don't fetch regions in advance, which OpenStreetMap forbids.

A [bundle](../runtime/fenrir.md) has to ask for the hosts in its `meta.toml`, for example `net = ["tile.openstreetmap.org:443"]`.
