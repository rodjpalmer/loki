# HOWTO — Tracks and Curves

`std:spline` makes smooth curves from a few points: race tracks, camera moves, patrol routes. Every call is in [API — `std:spline`](../API/std/core.md#stdspline). `examples/speed` is a whole racing game built on one: a banked circuit, computer pilots and weapons.

## Moving along a Curve

`path` measures a curve, so that equal distances take equal time.

```c
import "std:vec3";
import "std:spline";

void main() {
    spline.Curve route = spline.closed([
        vec3.of(0, 0, 0), vec3.of(20, 4, 0), vec3.of(20, 0, 20), vec3.of(0, 2, 20),
    ]);
    spline.Path path = spline.path(route, 200);     // 200 equal steps
    for (float distance = 0; distance < 30; distance += 10) {
        spline.Frame f = path.at(distance);         // pos, and the directions forward, right and up
        print(distance, f.pos.str(), "facing", f.forward.str());
    }
}
```

A closed path goes round for ever: `path.at(path.length + 5)` is `path.at(5)`. For one with two ends, use `spline.open`.

## Drawing a Road

A road is a row of flat pieces from one frame to the next. `f.offset(side, height)` is a place beside the middle. `bank` leans the road into its turns.

```c
import "sdl:gpu";
import "sdl:g3d";
import "std:vec3";
import "std:spline";

Event ev = {};
gpu.Target view;
spline.Path track;
g3d.Mesh road;
g3d.Mesh car;
float distance = 0;

g3d.Mesh make_road(spline.Path path, float half) {
    g3d.Builder b = g3d.Builder{};
    int n = path.frames.len;
    for (int i = 0; i < n; i++) {
        spline.Frame f = path.frames[i];
        spline.Frame g = path.frames[(i + 1) % n];
        int shade = i / 4 % 2 == 0 ? 70 : 95;
        b.color(shade, shade, shade + 20);
        // counter-clockwise as seen from above
        vec3.Vec3 p = f.offset(-half, 0);
        vec3.Vec3 q = f.offset(half, 0);
        vec3.Vec3 r = g.offset(half, 0);
        vec3.Vec3 s = g.offset(-half, 0);
        b.quad(p.x, p.y, p.z, q.x, q.y, q.z, r.x, r.y, r.z, s.x, s.y, s.z);
    }
    return b.mesh();
}

bool! init() {
    try window_open_3d("Track", 1000, 600);
    view = try gpu.window_target(4);
    track = spline.path(spline.closed([
        vec3.of(0, 2, 0), vec3.of(60, 2, 0), vec3.of(90, 10, -40), vec3.of(40, 6, -80), vec3.of(-30, 2, -50),
    ]), 240);
    track.bank(15, 0.5, 10);            // 15 radians for a turn of 1, at most 0.5
    road = make_road(track, 5);
    car = g3d.box(2, 1, 4);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    distance += 30 * dt;

    // the car, on the right side of the road and turned the way it goes
    spline.Frame f = track.at(distance);
    vec3.Vec3 p = f.offset(2, 0.8);
    g3d.Transform place = g3d.facing(p.x, p.y, p.z, f.forward.x, f.forward.y, f.forward.z, f.up.x, f.up.y, f.up.z);

    // the camera behind it leans with the road
    vec3.Vec3 eye = track.at(distance - 14).offset(0, 5);
    g3d.Camera cam = g3d.Camera{.x = eye.x, .y = eye.y, .z = eye.z, .tx = p.x, .ty = p.y, .tz = p.z, .roll = place.roll};

    g3d.begin(view, cam, 20, 24, 40);
    g3d.draw(road, g3d.Transform{}, g3d.material(255, 255, 255));
    g3d.draw(car, place, g3d.material(230, 90, 60));
    g3d.end();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}
```

## Where Something Is on the Track

`nearest` goes the other way, from a place in the world to the path. Use it to count laps, to find who leads, or to see that a car left the road.

```c
import "std:vec3";
import "std:spline";

class Car {
    vec3.Vec3 pos;
    int near;                   // where on the track it was last time
    float distance;
    int lap;
}

void find_place(spline.Path track, Car car, float half) {
    spline.Near n = track.nearest(car.pos, car.near);
    if (track.gap(car.distance, n.distance) > 0 && n.distance < car.distance) car.lap++;    // over the line
    car.near = n.index;
    car.distance = n.distance;
    if (abs(n.side) > half) print("off the road by", abs(n.side) - half);
}
```

Another way is to let the car live on the track: keep its distance along it and its offset to the side, and ask the path for the place in the world only to draw it. That is what `examples/speed/race.loki` does. Steering against a turn is then a matter of `track.turn(i)`, and nothing can fall through the road.

## Loops

Where a track goes upside down, up can't stay near the sky. Ask for directions that are handed on from step to step:

```c
import "std:vec3";
import "std:spline";

spline.Path coaster(vec3.Vec3[] points) {
    return spline.path(spline.closed(points), 500, spline.Up.Carried);
}
```
