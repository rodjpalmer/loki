# HOWTO — Cameras

`std:3d/camera3d` has the cameras that 3D games need: first person, third person, racing, flying, orbit, isometric and more. Every call is in [API — `std:3d/camera3d`](../API/std/3d.md#std3dcamera3d). `examples/3d/cameras.loki` shows each one under a key of its own; `examples/speed` and `examples/noise_fly` are games built on it. [HOWTO — movement](movement.md) has the players that go with it.

There are two parts:

- A **`Shot`** says where the camera should be. It is a plain value, made by a preset from where the player is.
- A **`Rig`** goes after the shots it gets, one a frame: softly, with a glide when the preset changes, shaking, and in front of walls.

## A First Camera

```c
import "sdl:gpu";
import "sdl:g3d";
import "std:vec3";
import "std:3d/camera3d";

gpu.Target view;
g3d.Mesh cube;
g3d.Mesh ground;
camera3d.Rig rig = camera3d.rig();
vec3.Vec3 pos;
float yaw = 0;

bool! init() {
    try window_open_3d("Follow", 960, 600);
    view = try gpu.window_target(4);
    cube = g3d.cube(1);
    ground = g3d.plane(100, 100, 1);
    return true;
}

bool frame(float dt) {
    if (key_down(.A)) yaw += 2 * dt;            // a positive yaw turns left
    if (key_down(.D)) yaw -= 2 * dt;
    vec3.Vec3 forward = vec3.from_angles(yaw, 0);
    if (key_down(.W)) pos = pos.along(forward, 12 * dt);

    g3d.Camera cam = rig.update(camera3d.chase(pos, forward, vec3.up(), 7, 3), dt);

    g3d.begin(view, cam, 120, 160, 210);
    g3d.sun(-1, -2, -1, 255, 240, 220, 1);
    g3d.draw(ground, g3d.Transform{}, g3d.material(90, 130, 90));
    g3d.draw(cube, g3d.Transform{.x = pos.x, .y = 0.5, .z = pos.z, .yaw = yaw * 180 / PI}, g3d.material(220, 90, 60));
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

Angles are in radians, as in `std:vec3`. Only `fov` is in degrees, as in `sdl:g3d`.

## Which Preset

| For | Preset |
|---|---|
| shooters, dungeons | `first_person(eye, yaw, pitch)` |
| action and adventure | `third_person(feet, yaw, pitch)` |
| racing: it leans with the road | `chase(pos, forward, up)`; a negative `back` looks behind |
| flying: the horizon stays level, and it swings out of a turn | `flight(pos, forward, bank)`, `cockpit(pos, forward, bank)` |
| menus, showing a model, a wreck | `orbit(centre, angle, distance, height)` |
| strategy, building, roguelikes | `isometric(centre, size)`, `top_down(centre, height)` |
| 2.5D platformers | `side_on(pos)` |
| cut scenes, replays | `on_path(path, distance)`, `still(eye, target)` |
| spectators, looking round while you build | `flyer(pos)` |

A `Shot` is a struct, so any part can be changed:

```c
import "std:vec3";
import "std:3d/camera3d";

camera3d.Shot race_camera(vec3.Vec3 pos, vec3.Vec3 forward, vec3.Vec3 up, float speed) {
    // sees up to 24 degrees more at full speed
    camera3d.Shot shot = camera3d.chase(pos, forward, up).wider(speed / 170, 24);
    return shot with { far = 600, follow = 12 };        // sees further, follows more tightly
}
```

For a view without following or shaking, leave out the `Rig`: `camera3d.first_person(eye, yaw, pitch).camera()` is a `g3d.Camera`.

## Changing Cameras

Hand the rig another preset, and it glides over in `glide` seconds, 0.6 unless you change it:

```c
import "std:vec3";
import "std:3d/camera3d";

camera3d.Rig rig = camera3d.rig();
bool inside = false;

camera3d.Shot plane_camera(vec3.Vec3 pos, vec3.Vec3 forward, float bank) {
    return inside ? camera3d.cockpit(pos, forward, bank) : camera3d.flight(pos, forward, bank);
}

void respawn() { rig.cut(); }                   // no glide: the player is somewhere else now
void zoom_to_boss() { rig.glide_over(2); }      // the next shot takes 2 seconds, whatever it is
```

`rig.glide = 0` always cuts. A picture without perspective can't glide into one that has it, so there only the position moves.

## Walls and Ground

The camera doesn't know your world, so give it two functions:

```c
import "loki:csg";
import "std:vec3";
import "std:3d/camera3d";

camera3d.Rig rig = camera3d.rig();
csg.Map level;

void set_up() {
    // how far one can see from a towards b
    rig.sight = fn(vec3.Vec3 a, vec3.Vec3 b) -> float {
        vec3.Vec3 way = b.sub(a);
        vec3.Vec3 dir = way.normalized();
        csg.Hit hit = csg.raycast_map(level, a.x, a.y, a.z, dir.x, dir.y, dir.z, way.length());
        return hit.hit ? hit.t : way.length();
    };
    rig.ground = fn(float x, float z) -> float { return 0; };   // the height of the land there
    rig.clearance = 0.5;
}
```

A wall behind the player then pulls the camera in at once, and it comes out again slowly. That is for `third_person`, `chase` and `flight`; an isometric camera stands outside the walls on purpose. `walls` of a `Shot` switches it.

## Shaking

`rig.hit(1)` is an explosion, `rig.hit(0.3)` a bump. The hardest one counts, and it settles by itself. `shake_size` is how far the camera moves at most, and `rig.shot` is where it would be without the shaking.

## Clicking on the World

`pick` goes from a pixel into the world, the other way round from `g3d.project`:

```c
import "sdl:g3d";
import "std:vec3";
import "std:3d/camera3d";

// where on the ground the mouse points; false if at the sky
bool under_mouse(g3d.Camera cam, vec3.Vec3[] found) {
    camera3d.Ray ray = camera3d.pick(cam, float(mouse_x()), float(mouse_y()), float(window_width()), float(window_height()));
    float distance = ray.to_height(0);
    if (distance < 0) return false;
    found.push(ray.at(distance));
    return true;
}
```

For what stands on the ground, hand `ray.from` and `ray.dir` to `csg.raycast_map`.
