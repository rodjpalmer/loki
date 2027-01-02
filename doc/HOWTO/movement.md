# HOWTO — Movement in 3D Games

`std:3d/player3d` moves what the player steers: a **`Walker`** on foot, in first or third person, a **`Pilot`** in the air, a **`Racer`** on a track and a **`Boat`** on the water. Every setting is in [API — `std:3d/player3d`](../API/std/3d.md#std3dplayer3d). `examples/3d/scenes/playground.loki` has all of them in one landscape, with everything and with the basics (key B); `examples/3d/csg/csg.loki`, `apps/daft` and `apps/explorer` are built on it.

It draws nothing and reads no keys. You give it what the player wants, as numbers from -1 to 1, and it gives you a place, some angles and a list of what happened. So a gamepad, a computer player or a test can steer it too.

## Walking Through a Level

```c
import "sdl:gpu";
import "sdl:g3d";
import "sdl:input";
import "loki:csg";
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/player3d";

gpu.Target view;
g3d.Mesh room;
player3d.Walker hero;
camera3d.Rig rig = camera3d.rig();

bool! init() {
    try window_open_3d("Walk", 960, 600);
    view = try gpu.window_target(4);
    csg.Solid level = csg.box(30, 1, 30) |> csg.translate(0, -0.5, 0) |> csg.shape_union(csg.box(4, 1.5, 4) |> csg.translate(0, 0.75, -8));
    csg.MeshData mesh = csg.to_parts(level)[0];
    room = g3d.mesh(mesh.vertices, mesh.indices);
    hero = player3d.walker(player3d.first_person(), player3d.on_solid(level), vec3.of(0, 0, 5));
    input.set_relative_mouse(true);
    return true;
}

float axis(Key plus, Key minus) { return (key_down(plus) ? 1.0 : 0.0) - (key_down(minus) ? 1.0 : 0.0); }

bool frame(float dt) {
    Event ev = {};
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
        if (ev.type == .MouseMove) hero.look(-ev.dx * 0.0025, -ev.dy * 0.0025);
    }
    hero.update(player3d.Walk{
        .ahead = axis(.W, .S), .right = axis(.D, .A), .jump = key_down(.Space),
        .sprint = key_down(.LShift), .crouch = key_down(.LCtrl), .dash = key_down(.LAlt),
    }, dt);

    camera3d.Shot shot = camera3d.first_person(hero.eye(), hero.yaw, hero.pitch, hero.tilt);
    g3d.begin(view, rig.update(shot, dt), 150, 190, 220);
    g3d.sun(-0.5, -1, -0.3, 255, 244, 224, 0.9);
    g3d.draw(room, g3d.Transform{}, g3d.material(200, 180, 150));
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

Hand over the keys that are *held*; the Walker finds out itself when one is new. For third person, take `player3d.third_person()` and `camera3d.third_person(hero.place(), hero.yaw, hero.pitch)`, and draw the body at `hero.place()`, turned by `hero.facing` and `hero.tall` high.

Draw at `place()` and `eye()`, not at `pos`: a Walker moves in steps of 1/120 s, and these two even it out for the frame.

## Everything, the Basics, and In Between

The settings are a plain struct in `can`. **A setting of 0 or `false` switches its feature off**, and it then costs nothing. Start from everything and take away, or from the basics and add:

```c
import "std:3d/player3d";

// a heavy soldier: no tricks, but swims and gets tired
player3d.Walking soldier = player3d.first_person() with { jumps = 1, slide = 0, dash = 0, wall_run = 0, wall_jump = 0, stamina = 4 };

// only walking, falling and bumping into things, and then jumps
player3d.Walking simple = player3d.basic_walk() with { jump = 7 };

void power_up(player3d.Walker hero) { hero.can.jumps = 2; }     // at any time
```

| | The basics | Everything | Others |
|---|---|---|---|
| On foot | `basic_walk()` | `first_person()`, `third_person()` | `arena()`: Quake, with jumps that get faster |
| Flying | `basic_flight()` | `full_flight()` | `stunt_flight()`: loops and rolls |
| Racing | `basic_race()` | `full_race()` | `hover_race()`: floats, and turns with air brakes |
| On the water | `basic_boat()` | `full_boat()` | |

## The World It Moves In

A `World` answers the models' questions. `on_map(csg.Map)`, `on_solid(csg.Solid)`, [`on_grid(grid3d.Grid)`](dungeons-in-3d.md), `on_land(height_function)` and `flat()` make one. Add what else there is; what stays `null` doesn't exist:

```c
import "std:vec3";
import "std:3d/player3d";

float hills(float x, float z) { return sin(x * 0.1) * 3 + cos(z * 0.13) * 2; }

player3d.World island() {
    player3d.World w = player3d.on_land(hills);
    w.water = p => -1;                              // a sea at -1
    w.current = p => vec3.of(0.4, 0, 0);
    w.ladder = p => vec3.distance(p, vec3.of(4, p.y, 0)) < 0.6 && p.y < 6;
    return w;
}
```

A game with a world of its own, such as blocks, writes the `move` function: it moves something upright by `vel * dt` and tells what it touched. `through_blocks` in `apps/daft/daft.loki` is one.

## Swimming

With `water` in the World and `swim` above 0, a Walker wades, swims at the surface, dives and comes up again. In first and third person it swims where it looks; `jump` goes up and `crouch` down. `buoyancy` lifts it without a key, and a `current` carries it. With `breath`, `air` runs from 1 to 0 under water, and then a `Choke` event comes every second: what that does is up to the game. `under` is true with the eyes below the surface, for a blue screen and dull sounds.

## Sounds, Dust and Damage

After each `update`, `events` holds what happened. `force` says how hard:

```c
import "std:3d/player3d";

float health = 100;

void react(player3d.Walker hero) {
    for (player3d.Event e : hero.events) {
        match (e.what) {
            case .Step: print("a footstep");
            case .Land: print("dust", e.force);
            case .Hurt: health -= e.force * 3;
            case .Splash: print("splash", e.force);
            default: {}
        }
    }
}
```

## Flying

```c
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/player3d";

player3d.World sky = player3d.on_land((x, z) => 0);
player3d.Pilot plane = player3d.pilot(player3d.full_flight(), sky, vec3.of(0, 40, 0));

camera3d.Shot fly(player3d.Stick stick, float dt) {
    plane.update(stick, dt);
    if (plane.heard(.Crash)) plane.put(vec3.of(0, 40, 0), 0);
    return camera3d.flight(plane.place(), plane.forward, plane.bank).wider(plane.hurry);
}
```

Draw it along `forward`, leaning by `roll`: that has the barrel roll in it, and `bank` hasn't. With `loops` on, use `camera3d.chase(pos, plane.forward, plane.up)`, as there is no fixed up any more. A hard touch is a `Crash` and a soft one a `Bump`; the game decides what they mean.

## Racing

```c
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/player3d";

player3d.Racer car = player3d.racer(player3d.full_race(), player3d.flat(), vec3.zero());

camera3d.Shot drive(player3d.Wheel wheel, vec3.Vec3[] others, float dt) {
    car.others = others;                                        // for the slipstream
    car.update(wheel, dt);
    return camera3d.chase(car.body(), car.forward(), car.up).wider(car.hurry);
}
```

Hold the hand brake in a bend to drift; `charge` fills up, and at 1 letting go gives a push. `rough` in the World slows it down off the road, and `road` gives `assist` a direction to help with. Set `walls = true` when the World has a `move` besides its `ground`, to bump into things.

A computer driver is a few lines: aim at a place on the road ahead, and steer by the angle to it. See `drive_rival` in `examples/3d/scenes/playground.loki`.

## By Boat

A `Boat` asks its World for the `water`, waves and all, and for the `ground` where there are shores. [`std:3d/water`](water-and-snow.md) gives both:

```c
import "std:vec3";
import "std:3d/camera3d";
import "std:3d/player3d";
import "std:3d/water";

float bed(float x, float z) { return sin(x * 0.02) * 6 - 4; }
float clock = 0;
water.Surface lake = water.surface(bed, 0, water.lake());
player3d.World wet = player3d.World{ .ground = bed, .water = p => lake.height(p.x, p.z, clock) };
player3d.Boat boat = player3d.boat(player3d.full_boat(), wet, vec3.of(-78, 0, 0));

camera3d.Shot sail(player3d.Helm helm, float dt) {
    clock += dt;
    boat.update(helm, dt);
    return camera3d.chase(boat.place(), boat.forward(), vec3.up(), 9, 3).wider(boat.hurry);
}
```

Draw it along `forward()` with `up`. It stops where the water is shallower than its `draught`, slides along the shore, and leaps over steep waves: then `Splash` tells how hard it came down.

## Real Metres in a Small World

A world needn't be as large as it says. `apps/explorer` has real places at 1 : 5, and its walkers, cars and boats think in real metres: only the functions of their World multiply and divide, and where they are is divided by 5 to draw them. All speeds and sizes of `player3d` then stay right. `travel.loki` there also shows a `move` of one's own: houses, trunks, carved halls and cliffs as walls, the roofs as floors.

## When Not to Use It

`apps/speed` steers its ships along the track, by distance and side, which suits a track with loops and many ships; a `Racer` moves freely over the ground. For a 2D game, or real physics with things that tumble, this is not the module.
