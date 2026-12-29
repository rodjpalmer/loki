# HOWTO — Maps from a Seed

`std:procgen` makes up levels: rooms with corridors, caves and mines. One number, the seed, stands for the whole level: the same seed gives the same level again, on every system. The calls are in [API — `std:procgen`](../API/std/core.md#stdprocgen).

`examples/procgen/procgen.loki` shows them all, with the call that makes each. Space takes the next seed, Up and Down change a setting. `examples/roguelike` is a whole game on such maps, with eight floors, and `examples/dungeon` one that [walks through them in 3D](dungeons-in-3d.md).

## A Level

```c
import "std:procgen";

void main() {
    int seed = 7;
    procgen.Map level = procgen.rooms(64, 30, seed);        // or caves(), mines()
    level.set(level.start.x, level.start.y, '<');
    level.set(level.goal.x, level.goal.y, '>');
    for (string row : level.rows()) print(row);
}
```

`#` is rock, `.` floor and `+` a door. A map is always whole: every open cell can be reached, and the outermost cells are rock. `start` and `goal` are far apart, for the player and the stairs.

For a new level on each run, throw a die for the seed, and show it somewhere: `int seed = rand_int(1, 999999);`. Someone who finds a good one can then tell others. For the next floor of the same dungeon, use `procgen.sub(seed, "floor 2")`.

## Which One

| | looks like | good for |
|---|---|---|
| `rooms` | rectangles, corridors, doors | dungeons, space stations, cellars. Rooms can have a purpose |
| `caves` | round halls with pillars | open fights, digging, islands (with water for rock) |
| `mines` | a net of narrow passages | getting lost, ambushes |

Each has settings, and a function that gives the usual ones. Change what you want with `with`:

```c
procgen.Map a = procgen.rooms(64, 40, seed, procgen.dungeon() with { wide = 2, loops = 0 });   // one way to anywhere
procgen.Map b = procgen.caves(64, 40, seed, procgen.cave() with { fill = 0.5 });               // tight
procgen.Map c = procgen.mines(64, 40, seed, procgen.mine() with { straight = 0.5 });           // halls, too
```

## Monsters, Gold and Torches

At random, things come in heaps, with nothing for a long way between them. `scatter` keeps them apart, and still fills the whole map:

```c
import "std:procgen";

struct Rat { procgen.Spot at; int health; }

void main() {
    procgen.Map level = procgen.rooms(64, 30, 7);

    // at least 6 cells between two rats, no more than 20, and none near the player
    Rat[] rats = [];
    for (procgen.Spot s : level.scatter("rats", 6, 20, fn(procgen.Spot s) -> bool { return s.away(level.start) > 10; }))
        rats.push(Rat{s, 3});

    procgen.Spot[] torches = level.scatter("torches", 5, 100, fn(procgen.Spot s) -> bool { return level.walls(s.x, s.y) == 1; });
    procgen.Spot[] chests = level.scatter("chests", 8, 6, fn(procgen.Spot s) -> bool { return level.walls(s.x, s.y) >= 2 && level.room_at(s) >= 0; });

    for (Rat r : rats) level.set(r.at.x, r.at.y, 'r');
    for (procgen.Spot s : torches) level.set(s.x, s.y, 'i');
    for (procgen.Spot s : chests) level.set(s.x, s.y, '$');
    for (string row : level.rows()) print(row);
}
```

- The function says which cells will do: `walls` is 1 along a wall, 2 in a corner or a corridor, 3 in a dead end.
- The name gives each its own dice. More rats don't move the chests. That also means that a rat may stand on a chest; if it shouldn't, ask for it in `fits`.
- `scatter` only takes floor, so call it for all of them before you `set` other cells.

Rooms can also be used one by one: `level.places` has their corners and sizes, and `level.links` which of them have a corridor between them. A shop goes into a room with only one link, a hoard into the one that is the most steps from the start.

## How Far

`steps` gives the way to every cell at once, counted in steps, not as the crow flies:

```c
int[] far = level.steps(level.start);
int to_goal = far[level.goal.y * level.w + level.goal.x];
```

With it, danger can grow with the distance: `far[s.y * level.w + s.x] * 5 / to_goal` is 0 to 5, for the strength of the monster at `s`. For monsters that come after you, and for what you see, there is [`std:nav`](finding-the-way.md).

## To Walk In

`rows()` is what [`std:2d/physics2d`](2d-games.md) reads, so the level is solid with one more line:

```c
import "std:procgen";
import "std:2d/physics2d";
import "std:2d/camera2d";
import "std:vec2";

const float SIZE = 16;
procgen.Map level;
physics2d.World land;
physics2d.Body hero;
camera2d.Camera cam;
Event ev = {};

bool! init() {
    try window_open("A cave", 1280, 720);
    level = procgen.caves(64, 40, 3);
    land = physics2d.world(physics2d.tiles(level.rows(), SIZE));
    hero = physics2d.body(level.start.x * SIZE + 3, level.start.y * SIZE + 3, 10, 10);
    cam = camera2d.top_down(200);
    return true;
}

void tick() {
    float dt = 1.0 / 60;
    float x = (key_down(.D) ? 1.0 : 0.0) - (key_down(.A) ? 1.0 : 0.0);
    float y = (key_down(.S) ? 1.0 : 0.0) - (key_down(.W) ? 1.0 : 0.0);
    hero.vel = vec2.of(x, y).normalized().scale(90);
    hero.move(land, dt);
    cam.update(hero.box.center(), hero.vel, dt);
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(30, 26, 38, 255);
    clear();
    camera2d.View v = cam.begin(window_width(), window_height(), tick_alpha());
    for (int y = 0; y < level.h; y++) for (int x = 0; x < level.w; x++) {
        if (!level.open(x, y)) continue;
        physics2d.Box b = v.box(land.tiles.box_of(x, y));
        set_color(120, 108, 100, 255);
        fill_rect(b.x, b.y, b.w + 1, b.h + 1);
    }
    physics2d.Box b = v.box(hero.box);
    set_color(255, 220, 90, 255);
    fill_rect(b.x, b.y, b.w, b.h);
    present();
    return true;
}
```

A body that is as large as a cell gets stuck at corners: make it smaller, or the corridors `wide = 2`.

## Without Cells

Trees in a meadow, stars and houses need no map. `points` scatters them in a rectangle:

```c
for (vec2.Vec2 p : procgen.points(200, 200, 6, procgen.sub(seed, "trees"))) plant(p.x - 100, p.y - 100);
```

## Your Own Maps

`procgen.of(rows)` takes a level drawn as text, and `procgen.blank(w, h)` one to dig into with `set`. Then `join()` digs tunnels to whatever isn't connected yet, and `place_ends()` finds a start and a goal. This makes an open yard in the middle of a cave:

```c
procgen.Map level = procgen.caves(64, 40, seed);
for (int y = 15; y < 25; y++) for (int x = 24; x < 40; x++) level.set(x, y, procgen.FLOOR);
level.join();
level.place_ends();
```

## If Something Is Wrong

- **All levels of an old saved game look different.** A setting or the size has changed, or one of your own dice is used in another order. Save the seed *and* the settings, and use `procgen.dice(seed, "name")` for each part of the game instead of one for all.
- **The game stops for a moment when a level is made.** A map of 80 by 80 takes about 20 ms, 160 by 160 up to 200 ms. Make it while the screen is dark, in [the fade between two scenes](scenes-and-menus.md).
