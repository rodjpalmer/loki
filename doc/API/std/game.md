# API — Standard Library: Games (`std:game/*`)

For 2D and 3D games, written in Loki, in [`std/game`](../../../std/game).

See also: [Core (`std:*`)](core.md), [Life (`std:life/*`)](life.md), [Art (`std:art/*`)](art.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:game/actions`](#stdgameactions) | "jump", "fire", "move": named actions from keys, mouse and gamepad |
| [`std:game/scene`](#stdgamescene) | title, game, pause, game over, with fades; menus for keys, mouse and gamepad |
| [`std:game/saves`](#stdgamesaves) | settings, high scores and saved games, in the user's folder |
| [`std:game/procgen`](#stdgameprocgen) | maps from a seed: rooms and corridors, caves, mines; props and enemies with room between them |
| [`std:game/nav`](#stdgamenav) | routes on a grid, flows for crowds, who sees what |
| [`std:game/weather`](#stdgameweather) | the hour, seasons, sun and moon, weather and its colours; needs no window |

## `std:game/actions`

```c
import "std:game/actions";
import "sdl:gamepad";           // for the names of its buttons
```

What the player wants, by name, whatever it is done with. How to use it: [HOWTO — 2D games](../../HOWTO/2d-games.md). It suits 3D games just as well.

| `Map`, from `map_of(int pad = 0)` | Notes |
|---|---|
| `void keys(string name, Key[] ks)`, `mouse_button(name, int b)`, `button(name, gamepad.Button b, float way = 1)` | what does it. Each call adds more. `way` -1: the left or upper end of an axis |
| `void axis(string name, Key[] less, Key[] more)`, `stick(name, gamepad.Axis a, float way = 1)` | from -1 to 1 |
| `void push(string name, gamepad.Axis a, float way = 1)` | a stick pushed one way, or a trigger, as a button |
| `void clear(string name)` | forgets what does it, to bind it anew |
| `void event(Event ev)` | every event of `poll_event`, so that a tap shorter than a frame counts |
| `void update(float dt)` | once in every tick, or in every frame |
| `bool down(string name)`, `pressed(name)`, `released(name)`, `float held(name)` | now; since the last update; for how many seconds |
| `float value(string name)`, `Vec2 direction(string x, string y)` | -1 to 1; two axes, no longer than 1 |
| `bool take(string name, float within = 0.12)` | pressed at most so many seconds ago? True once for each press |
| `string label(string name)` | what to press: `"Space"`, `"Left Shift"`, or `"South"` after the gamepad was used |
| `float dead` | a dead zone on top of that of `sdl:gamepad` (0) |
| `key`, `mouse`, `held_button`, `stick_at` | the functions it asks: replace them for tests, replays and computer players |

| `Grace`, from `grace(float time = 0.1)` | something that stays true a little longer than it is |
|---|---|
| `void update(bool now, float dt)`, `bool ok()`, `void spend()` | the ground just after the edge. `spend` when it is used |

## `std:game/scene`

```c
import "std:game/scene";
```

Which part of a game is on, and menus. How to use it: [HOWTO — title, pause and menus](../../HOWTO/scenes-and-menus.md). Example: `apps/platformer`. Only drawing needs a window.

| `Stage<T>`, from `stage<T>(T first, Cover cover = .Fade)`, with an `enum` of yours for `T` | Notes |
|---|---|
| `bool update(float dt)` | true once when a new one comes on, and at the start: set it up then |
| `void go(T to)` | fades out, and in again. The same one: from its beginning |
| `void open(T top)`, `close()` | one on top of the other, without a fade |
| `T now`, `bool shows(T what)` | the one on top; also those below it |
| `bool leaving`, `float dark`, `age` | during a fade out; how much is covered, 0 to 1; seconds since `now` came on |
| `void draw()` | the fade. After everything else |
| `float seconds`, `Cover cover`, `int color`, `Vec2 eye` | of each half (0.35); `Fade`, `Iris`, `Wipe`; `0xRRGGBB`; where the iris closes, as a part of the window |

| `Menu`, from `menu(font.Font face, int pad = 0)` | Notes |
|---|---|
| `Entry add(string id, string text)` | to press |
| `Entry range(string id, string text, int value, int least, int most)` | a number |
| `Entry onoff(string id, string text, bool on)` | off or on |
| `Entry choice(string id, string text, string[] choices, int value = 0)` | one of several |
| `string update(float dt)` | the `id` that was pressed or changed, `"back"`, or `""` |
| `int value(string id)`, `bool on(string id)`, `Entry entry(string id)` | |
| `void open()` | before it shows again: the first entry, and keys that are down don't count until they are let go. The first `update` does it, if you don't |
| `void draw(float x, float y, float alpha = 1)`, `float height()` | `x`: the middle, `y`: the top of the first line |
| `bool moved`, `int at` | another entry was chosen in the last update; which one is, or -1 |
| `int color`, `chosen`, `grey`, `float line` | `0xRRGGBB`; pixels from one entry to the next |
| `actions.Map does` | its keys: "up", "down", "less", "more", "ok", "back", "click" |

`Entry`: `string id`, `text`, `int value`, `bool off` (grey, can't be chosen), `string[] choices`.

## `std:game/saves`

```c
import "std:game/saves";
```

Settings, high scores and saved games, as JSON files. How to use it: [HOWTO — file IO](../../HOWTO/file-io.md#settings-and-saved-games). Example: `apps/platformer`. It needs no window.

| `Store`, from `store(string studio, string game)` or `store_in(string dir)` | Notes |
|---|---|
| `T load<T>(string name, T fresh)` | what was saved. `fresh` if there is nothing or it is damaged; fields that the file lacks come from `fresh`, too, also in structs in it, but not entries of maps, as those may have been taken out |
| `bool save(string name, Any value)` | anything [`loki:json`](../sys/serial.md) can write. False if it couldn't |
| `bool has(string name)`, `int when(string name)` | when it was saved, in seconds since 1970, or 0 |
| `string[] names(string start = "")` | all that begin like this, sorted |
| `void remove(string name)` | |
| `string problem`, `dir` | what went wrong the last time, or `""`; the folder |

`store` uses the folder that the system has for this user and game. In [a bundle](../runtime/fenrir.md), which may not use that, it is `state` of the program, as `app.state` of [`loki:app`](../sys/app.md) (`dir` is then `state:/`). `store_in` uses any other folder. Names are letters, digits, `-` and `_`. The file before the last is kept as `.old`, and loaded if the newest is damaged; a damaged one is kept as `.bad`.

| `Scores`, from `scores(int most = 10, bool low = false)` | Notes |
|---|---|
| `int add(float value, string name = "")` | its place, 0 for the first, or -1 if it isn't among the best |
| `int place(float value)` | the same, without adding it |
| `Score[] all` | the best first: `float value`, `string name` |

`low`: the lowest is the best, as for times.

## `std:game/procgen`

```c
import "std:game/procgen";
```

Maps made up from a seed. How to use it: [HOWTO — maps from a seed](../../HOWTO/maps-from-a-seed.md). Example: `examples/games/procgen`. It needs no window. The same seed and settings give the same map with every backend and on every system, and every open cell can be reached from every other.

| Signature | Notes |
|---|---|
| `Map rooms(int w, int h, int seed, Rooms like = dungeon())` | rooms and corridors (BSP) |
| `Map caves(int w, int h, int seed, Caves like = cave())` | caves (a cellular automaton) |
| `Map mines(int w, int h, int seed, Mines like = mine())` | passages (a drunken walk) |
| `Map of(string[] rows, int seed = 0)`, `blank(int w, int h, int seed = 0)` | drawn by hand; all rock |
| `Vec2[] points(float w, float h, float apart, int seed)` | points in a rectangle, none closer than `apart` to another and no large gaps (Poisson disk) |

| Settings | Notes |
|---|---|
| `Rooms`, from `dungeon()` | `int least` (4), `most` (11): cells along a side; `int wide` (1): corridors; `float loops` (0.25): more corridors than needed, for each room; `float doors` (0.6): how many of the places for one have a door |
| `Caves`, from `cave()` | `float fill` (0.45): rock before smoothing, 0.4 is wide and 0.5 tight; `int passes` (5): less is rougher; `int least` (20): smaller caves are filled in |
| `Mines`, from `mine()` | `float open` (0.3): how much is dug away; `float straight` (0.85): how often a digger goes on the same way; `int walk` (40): steps until the next one begins |

Change one with `with`: `procgen.cave() with { fill = 0.5 }`.

| `Map` | Notes |
|---|---|
| `int w`, `h`, `seed`, `int[] cells` | row by row, as characters: `WALL` is `#`, `FLOOR` is `.`, `DOOR` is `+`. The outermost are always `WALL` |
| `Spot start`, `goal` | far apart: in the middle of rooms, or anywhere in caves and mines |
| `Room[] places`, `Link[] links` | of `rooms` only: `x`, `y`, `w`, `h`, `center()`, `has(spot)`, `gap(room)`; and which two (`a`, `b`) have a corridor |
| `Spot[] scatter(string what, float apart, int most = all, bool(Spot) fits = null)` | cells of floor, none closer than `apart` to another. Each name has dice of its own |
| `int[] steps(Spot from)` | how far it is to each cell, as `cells`; -1 where there is no way |
| `int cell(int x, int y)`, `bool open(x, y)`, `void set(x, y, int cell)` | `WALL` outside |
| `int walls(int x, int y)` | how many of its four neighbours are rock: 3 is a dead end |
| `int room_at(Spot s)` | its place in `places`, or -1 |
| `string[] rows()` | as text, for `physics2d.tiles(level.rows(), 16)` or `print` |
| `void join(int least = 0)`, `place_ends()` | after you changed it: tunnels to what isn't connected; a new `start` and `goal` |

`Spot`: `int x`, `y`, `float away(Spot o)`, `int away2(Spot o)` (squared).

| Seeds | Notes |
|---|---|
| `int sub(int seed, string what)`, `math.Rng dice(int seed, string what)` | a seed, or dice, for one part of a game: the others stay as they were when it changes |
| `T pick<T>(T[] from, math.Rng r)`, `void shuffle<T>(T[] all, math.Rng r)`, `bool chance(math.Rng r, float p)` | |

An 80 by 80 map takes about 20 ms, one of 160 by 160 up to 200 ms.

## `std:game/nav`

```c
import "std:game/nav";
```

Finding the way on a grid of cells, and what can be seen from one. How to use it: [HOWTO — chasing, fleeing and seeing](../../HOWTO/finding-the-way.md). Example: `examples/games/nav`. It needs no window. Cells are the `Spot`s of [`std:game/procgen`](#stdgameprocgen).

| Makes a `Ground` | Notes |
|---|---|
| `Ground on(procgen.Map level, string solid = "#", string dark = "#+")` | `solid`: nobody walks there. `dark`: nobody sees through it |
| `Ground grid(int[] cells, int w, string solid = "#", string dark = "#+")` | also for `physics2d.Tiles`: `nav.grid(tiles.cells, tiles.w)` |
| `Ground text(string[] rows, string solid = "#", string dark = "#+")` | |

| `Ground` | Notes |
|---|---|
| `Spot[] route(Spot from, Spot to, int most = 0)` | the cheapest way (A*), the next step first, without `from`. Empty: no way, or none of at most `most` steps |
| `Flow flow(Spot to, int most = 0)`, `flow_to(Spot[] all, int most = 0)` | the way from everywhere to one place, or to the nearest of some |
| `Eyes eyes(int far)` | for somebody who sees that many cells |
| `bool sees(Spot a, Spot b)`, `Spot[] line(Spot a, Spot b)` | is nothing dark in between; the cells of a line, with both ends. The same from `b` to `a` |
| `bool eight` | slanted steps too, never past the corner of a wall. They cost 1.4 |
| `void price(int cell, int to)` | what a step onto all cells of a kind costs: 1, more for mud, 0 for a wall |
| `void change(Spot s, int to, bool is_dark)` | one cell: a door, a wall that breaks |
| `void enter(Spot s)`, `leave(s)`, `move(from, to)`, `bool taken(s)` | where somebody stands. `route` goes round them, `next` waits |
| `int w`, `h`, `int[] cost`, `bool[] dark`, `bool open(int x, int y)` | |

| `Flow` | Notes |
|---|---|
| `Spot next(Spot from)` | the next step; `from` itself if none is nearer and free |
| `Vec2 way(Vec2 pos, float size)` | a direction, 1 long, for what moves freely; `size` is that of a cell. 0 at the goal |
| `Iter<Spot> path(Spot from)` | the cells from there to the goal, with both, one after the other. It ends early where somebody stands in the way |
| `float distance(Spot s)` | in steps, -1 where there is no way |
| `void update(Spot to)`, `update_to(Spot[] all)` | after the goal has moved, or the ground has changed |
| `Flow fleeing()` | where to run from it |

| `Eyes` | Notes |
|---|---|
| `void look(Spot from)` | works out what is seen, walls too (symmetric shadow casting). After each step, and when a door opens |
| `bool sees(Spot s)`, `knows(Spot s)` | now; ever |
| `Iter<Spot> visible()` | all that is seen now |
| `bool[] now`, `known`, `int[] lit` | cell by cell; the places of those that are seen now |

On a cave of 80 by 80 cells: `route` across all of it takes 2 to 5 ms, a flow 7 ms, with `eight` 16 ms, `look` 0.03 ms, `next` 0.002 ms.

## `std:game/weather`

```c
import "std:vec3";
import "std:game/weather";
```

What time it is, where sun and moon are, and what the weather does. It needs no window. How to use it: [HOWTO — sky and weather](../../HOWTO/sky-and-weather.md). +x is east and -z north. Colours are `0xRRGGBB`.

| `Weather`, from `weather(Climate climate, int seed = 1)` | Notes |
|---|---|
| `bool update(float dt, Vec3 eye = vec3.zero())` | every frame. True when a new day begins |
| `void set(Kind k, bool at_once = false, float seconds = 5)` | turns to this weather and stays with it. `at_once`: as if it had been so for some time |
| `void free()` | lets it change by itself again |
| `Strike strike(Vec3 eye, float distance = 0)` | lightning, now. 0: somewhere |
| `void refresh()` | works `air` out again after you changed something |
| `Clock clock`, `Climate climate`, `Kind kind`, `bool changes` | |
| `Atmosphere air` | what one sees of it now |
| `float turning` | seconds that a change takes when it comes by itself (40) |
| `float temperature`, `wetness`, `puddles`, `snow_cover` | degrees Celsius, and 0 to 1 |
| `float flashes` | how bright lightning is, 0 to 1. 0: only bolts and thunder |
| `Strike[] strikes`, `thunder` | seen or still to be heard; those whose thunder came in this update |

`Kind` is `Clear`, `Cloudy`, `Overcast`, `Foggy`, `Rain`, `Storm`, `Snow`, `Sandstorm` or `Ash`.

| `Clock`, from `clock(float hour = 9, float day = 20, float day_minutes = 24, float latitude = 45, float year = 120)` | Notes |
|---|---|
| `float hour`, `day`, `year`, `latitude` | 0 to 24; days since spring began; days in a year; degrees |
| `float hour_seconds`, `bool paused` | how long an hour takes, and whether it stands still |
| `bool skip(float hours)` | on, or back. True when midnight has passed |
| `Season season()`, `float season_t()`, `float moon()`, `string text()` | `Spring`..`Winter`; 0 to 4; phase: 0 new, 0.5 full; `"06:30"` |
| `Vec3 sun_at(Clock c)`, `moon_at(c)` | directions to them |
| `float hour_at(Clock c, float height, bool evening = false)` | when the sun is so high (a sine: 0 at the horizon) |

| `Climate` | Notes |
|---|---|
| `temperate()`, `nordic()`, `desert()`, `tropical()`, `volcanic()`, `cyberpunk()`, `synthwave()`, `alien()` | to start from |
| `haze(string name, int color)` | air of one colour without a sky: under water, in a cave |
| `float warm`, `seasons`, `daily` | the middle of the year, and how much warmer it is in summer and in the afternoon |
| `float[] odds` | of each `Kind` |
| `Palette day`, `dusk`, `night` | `zenith`, `horizon` (and fog), `ground`, `sun`, `ambient`, `cloud`, `shade`, `sun_power`, `ambient_power` |
| `stars`, `nebula`, `nebula_color`, `sun_size`, `sun_glow`, `moon_size`, `moon`, `stripes`, `starry`, `closed` | |

| `Atmosphere`, a struct | Notes |
|---|---|
| `int zenith`, `horizon`, `ground`, `cloud`, `shade`, `sun`, `light`, `ambient`, `fog` | colours |
| `Vec3 light_dir`, `float light_power`, `ambient_power` | the light that casts shadows: of the sun or, at night, the moon |
| `float daylight`, `sun_height` | 0 by night to 1: lamps go on at about 0.3; a sine |
| `float clouds`, `fog_amount`, `rain`, `snow`, `dust`, `ash`, `wind`, `Vec3 wind_dir` | 0 to 1 |
| `float wetness`, `puddles`, `snow_cover`, `temperature`, `stars`, `moon_phase`, `flash` | |

`Atmosphere atmosphere(Clock c, Climate k, Mood m)` works one out for any moment, with `mood_of(Kind k)`. `mix(a, b, t)` and `shaded(color, t)` are for colours.
