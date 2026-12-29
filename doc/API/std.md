# API — Standard Library (`std`)

Small modules written in Loki, in the [`std`](../../std) folder. Call their functions with the module's name in front: `strings.trim(s)`. Example: [`examples/pathfinding`](../../examples/pathfinding/pathfinding.loki) uses `queue`, `set`, `signal` and `strings`.

| | |
|---|---|
| [`std:strings`](#stdstrings) | cutting, joining and padding text |
| [`std:slices`](#stdslices) | finding, reversing, shuffling |
| [`std:path`](#stdpath) | the text of file paths |
| [`std:set`](#stdset) | `Set<T>` |
| [`std:queue`](#stdqueue) | `Queue<T>`, `PriorityQueue<T>` |
| [`std:signal`](#stdsignal) | `Signal<T>`, for events |
| [`std:vec2`](#stdvec2) | 2D vectors |
| [`std:vec3`](#stdvec3) | 3D vectors |
| [`std:spline`](#stdspline) | smooth curves through points: tracks, camera moves |
| [`std:3d/camera3d`](#std3dcamera3d) | cameras for 3D games: first person, chase, flying, orbit, isometric |
| [`std:3d/player3d`](#std3dplayer3d) | movement for 3D games: on foot, in the air and on the road |
| [`std:3d/grid3d`](#std3dgrid3d) | maps of `std:procgen` in 3D: walls, doors, pillars, lamps, and what bumps into them |
| [`std:3d/shooter3d`](#std3dshooter3d) | data-driven 3D weapons: hitscan, beams, projectiles, configurable rendering & audio |
| [`std:3d/weapons`](#std3dweapons) | animated 3D first-person weapon viewmodels: Left/Center/Right, recoil, reload, switch, walk bob |
| [`std:actions`](#stdactions) | "jump", "fire", "move": named actions from keys, mouse and gamepad |
| [`std:2d/physics2d`](#std2dphysics2d) | boxes, circles and tile maps to run, fall, shoot and bump into |
| [`std:2d/camera2d`](#std2dcamera2d) | what of a 2D world is on the screen: follows, zooms, shakes; layers |
| [`std:2d/particles2d`](#std2dparticles2d) | sparks, dust, smoke, debris: bursts, trails and rings |
| [`std:2d/popups`](#std2dpopups) | numbers and words that rise and fade: damage, points, coins |
| [`std:sprites`](#stdsprites) | pixel art from text, by code, and monsters, ships and items from a seed |
| [`std:procgen`](#stdprocgen) | maps from a seed: rooms and corridors, caves, mines; props and enemies with room between them |
| [`std:nav`](#stdnav) | routes on a grid, flows for crowds, who sees what |
| [`std:scene`](#stdscene) | title, game, pause, game over, with fades; menus for keys, mouse and gamepad |
| [`std:saves`](#stdsaves) | settings, high scores and saved games, in the user's folder |
| [`std:font`](#stdfont) | letters made by code, in any size and weight, with outline and shadow |
| [`std:shiny`](#stdshiny) | recipes for generated textures: stone, bricks, rust, neon |
| [`std:3d/groundcover`](#std3dgroundcover) | grass, rushes, reeds and flowers around the camera |
| [`std:3d/water`](#std3dwater) | lakes and seas that know how deep they are, and waves to float on |
| [`std:3d/foliage`](#std3dfoliage) | procedural 3D L-system trees, plants, fronds & bark/leaf textures |
| [`std:audio/mixer`](#stdaudiomixer) | buses for music, ambience, effects, loud things and menus, and tracks with fixed numbers |
| [`std:weather`](#stdweather) | the hour, seasons, sun and moon, weather and its colours; needs no window |
| [`std:3d/sky`](#std3dsky) | shows and sounds that: sky, light, fog, rain, lightning |
| [`std:3d/world`](#std3dworld) | the frame of a 3D game: shadows, mirror, picture, bloom |
| [`std:audio/sfx`](#stdaudiosfx) | arcade sounds in one call: jump, laser, coin, explosion... |
| [`std:audio/score`](#stdaudioscore) | music written as text, for `loki:audio` |
| [`std:timer`](#stdtimer) | countdowns for games |
| [`std:tween`](#stdtween) | values that glide or bounce, a stop at a hit, slow motion, flashes |

## `std:strings`

```c
import "std:strings";
```

| Signature | Notes |
|---|---|
| `string repeat(string s, int n)` | |
| `string pad_left(string s, int width, string fill)` | padding on the left, up to `width` characters |
| `string pad_right(string s, int width, string fill)` | |
| `string center(string s, int width, string fill)` | |
| `string pad_int(int n, int width)` | leading zeros: `pad_int(7, 3)` is `"007"` |
| `bool starts_with(string s, string prefix)` | |
| `bool ends_with(string s, string suffix)` | |
| `bool contains(string s, string sub)` | |
| `int count(string s, string sub)` | without overlaps |
| `int find_last(string s, string sub)` | byte index of the last one, or -1 |
| `int find_from(string s, string sub, int from)` | byte index at or after `from`, or -1 |
| `string trim(string s)`, `trim_start(s)`, `trim_end(s)` | without spaces, tabs and newlines at both ends, or at one |
| `bool is_blank(string s)` | nothing but those |
| `string without_prefix(string s, string prefix)`, `without_suffix(s, suffix)` | `s` itself if it doesn't have it |
| `string before(string s, string sep)`, `after(s, sep)` | around the first `sep`. Without one: all of `s`, and `""` |
| `string capitalize(string s)` | first character in upper case |
| `string[] lines(string s)` | ends with `\n` or `\r\n`; both are left out |
| `string[] words(string s)` | however much space is between them |
| `string[] split(string s, string sep)` | |
| `string join(string[] parts, string sep)` | |
| `string replace(string s, string from, string to)` | every `from` |

## `std:slices`

```c
import "std:slices";
```

None of these change the slice they are given. Filtering, mapping, sorting and grouping are in the language: comprehensions, `sort()` and queries.

| Signature | Notes |
|---|---|
| `int index_of<T>(T[] xs, T x)`, `bool contains(xs, x)` | -1 if it isn't there |
| `int find<T>(T[] xs, fn(T) -> bool f)` | index of the first that `f` is true for, or -1 |
| `bool any(xs, f)`, `bool all(xs, f)` | |
| `int min_by<T>(T[] xs, fn(T) -> float score)`, `max_by(xs, score)` | index of the lowest or highest, or -1 |
| `bool equal(a, b)` | the same values in the same order |
| `T[] copy(xs)`, `concat(a, b)`, `reversed(xs)` | |
| `T[] inserted(xs, int i, T x)` | with `x` at index `i` |
| `T[][] chunks(xs, int n)` | parts of `n`; the last may be shorter |
| `T[] shuffled(xs)` | the same order again after the same `rand_seed()` |

## `std:path`

```c
import "std:path";
```

Works on the text only and never looks at the disk; that is what [`loki:fs`](fs.md) is for. Both `/` and `\` are separators, and results have `/`, which every system understands.

| Signature | Notes |
|---|---|
| `string join(string a, string b, string c = "", string d = "")`, `join_all(string[] parts)` | normalised. What comes before an absolute part is dropped, empty parts are skipped |
| `string normalise(string p)` | without `.`, `..` and doubled separators where possible: `"a/./b/../c"` is `"a/c"`. What is left of `"a/.."` is `"."` |
| `string base(string p)`, `string dir(string p)` | `"b.txt"` and `"a"` of `"a/b.txt"`. `dir("b.txt")` is `"."` |
| `string ext(string p)`, `string stem(string p)` | `".gz"` and `"a.tar"` of `"x/a.tar.gz"`. `".profile"` has no extension |
| `string with_ext(string p, string extension)` | `with_ext("a.txt", ".md")` is `"a.md"` |
| `string[] parts(string p)` | the names, without the root |
| `bool is_absolute(string p)` | `/x`, `C:\x`, `\\server\share` |
| `string relative(string base_dir, string p)` | `relative("a/b", "a/c")` is `"../c"`. Both absolute or both relative |
| `bool is_inside(string base_dir, string p)` | by the names only: a link can still lead out. To keep a script in a folder, use a [bastion](bastion.md) |

## `std:set`

```c
import "std:set";
set.Set<string> tags = set.of(["new", "red"]);
set.Set<int> none = set.Set<int>{};
```

`T` can be whatever can be a key of a map. A set is a class: a second variable is the same set.

| Method of `set.Set<T>` | Notes |
|---|---|
| `bool add(T x)`, `bool remove(T x)` | false if it was there already, or wasn't |
| `void add_all(T[] xs)`, `void clear()` | |
| `bool has(T x)`, `int len()` | |
| `T[] items()` | in the order they were added |
| `Set<T> union(other)`, `intersect(other)`, `except(other)`, `copy()` | new sets |
| `bool equals(other)`, `is_subset(other)` | the order doesn't matter |

## `std:queue`

```c
import "std:queue";
queue.PriorityQueue<string> jobs = queue.PriorityQueue<string>{};
```

| Method of `queue.Queue<T>` | Notes |
|---|---|
| `void push(T x)`, `T pop()`, `T peek()`, `int len()`, `void clear()` | first in, first out. Taking from the front doesn't move the rest, as `remove(0)` of a slice does |

| Method of `queue.PriorityQueue<T>` | Notes |
|---|---|
| `void push(T x, float priority)` | |
| `T pop()`, `T peek()`, `float peek_priority()` | the lowest priority; of equals, the one that came first |
| `int len()`, `void clear()` | |

`pop` and `peek` of an empty queue are a runtime error.

## `std:signal`

```c
import "std:signal";
class Player { int hp; signal.Signal<int> hurt; }

void main() {
    Player p = Player{ .hp = 10, .hurt = signal.Signal<int>{} };
    int id = p.hurt.connect(fn(int amount) { print("ouch", amount); });
    p.hurt.emit(3);
    p.hurt.disconnect(id);
}
```

| Method of `signal.Signal<T>` | Notes |
|---|---|
| `int connect(fn(T) f)` | a function, a lambda or a bound method (`hud.on_hurt`). Gives the number for `disconnect` |
| `int once(fn(T) f)` | only for the next `emit` |
| `bool disconnect(int id)`, `void clear()`, `int len()` | |
| `void emit(T value)` | calls them in the order they were connected |

A listener may connect and disconnect while it is called: one that is taken out isn't called any more, a new one hears from the next `emit`. For more than one value, make a struct of them. Between threads, use message queues.

## `std:vec2`

```c
import "std:vec2";
```

| Signature | Notes |
|---|---|
| `Vec2 of(float x, float y)` | |
| `Vec2 zero()` | |
| `Vec2 from_angle(float radians)` | length 1 |
| `float distance(Vec2 a, Vec2 b)`, `float distance2(a, b)` | `distance2` is squared, and quicker to compare |
| `Vec2 lerp(Vec2 a, Vec2 b, float t)` | from `a` to `b` as `t` goes from 0 to 1 |
| `Vec2 move_toward(Vec2 cur, Vec2 target, float max_delta)` | without passing it |

`vec2.Vec2` has the fields `x` and `y`, and these methods. They return new vectors: `p = p.add(v)`.

| Method | Notes |
|---|---|
| `Vec2 add(Vec2 o)`, `Vec2 sub(Vec2 o)` | |
| `Vec2 scale(float k)`, `Vec2 negated()` | |
| `Vec2 mul(Vec2 o)` | by component |
| `Vec2 along(Vec2 dir, float k)` | `add(dir.scale(k))`: a step along a direction |
| `float dot(Vec2 o)` | |
| `float cross(Vec2 o)` | its sign tells which side `o` is on |
| `float length()`, `float length2()` | `length2` is squared |
| `float angle()` | radians |
| `Vec2 normalized()` | length 1 |
| `Vec2 limited(float longest)` | no longer than that |
| `Vec2 rotated(float radians)` | from x towards y |
| `Vec2 reflect(Vec2 normal)` | bounced off a surface. `normal` has length 1 |
| `string str()` | `"(1.0, 2.0)"` |

## `std:vec3`

```c
import "std:vec3";
```

Right-handed with y up, as in [`sdl:g3d`](sdl_g3d.md). Angles are in radians.

| Signature | Notes |
|---|---|
| `Vec3 of(float x, float y, float z)` | |
| `Vec3 zero()`, `Vec3 one()` | |
| `Vec3 up()`, `Vec3 right()`, `Vec3 forward()` | y, x and -z: `forward` is where an unturned camera looks |
| `Vec3 from_angles(float yaw, float pitch)` | the direction of a `g3d.Transform` with these, but in radians. Length 1 |
| `float distance(Vec3 a, Vec3 b)`, `float distance2(a, b)` | `distance2` is squared, and quicker to compare |
| `Vec3 lerp(Vec3 a, Vec3 b, float t)` | |
| `Vec3 move_toward(Vec3 cur, Vec3 target, float max_delta)` | without passing it |

`vec3.Vec3` has the fields `x`, `y` and `z`. The methods return new vectors.

| Method | Notes |
|---|---|
| `Vec3 add(Vec3 o)`, `Vec3 sub(Vec3 o)`, `Vec3 scale(float k)`, `Vec3 negated()` | |
| `Vec3 mul(Vec3 o)` | by component |
| `Vec3 along(Vec3 dir, float k)` | `add(dir.scale(k))`: a step along a direction |
| `float dot(Vec3 o)`, `Vec3 cross(Vec3 o)` | `right.cross(forward)` is up, and `forward.cross(up)` is right |
| `float length()`, `float length2()` | `length2` is squared |
| `Vec3 normalized()` | length 1. The zero vector stays zero |
| `Vec3 limited(float longest)` | no longer than that |
| `Vec3 project(Vec3 o)` | the part that points along `o` |
| `Vec3 reject(Vec3 normal)` | the rest: flattened onto the plane with that normal |
| `Vec3 reflect(Vec3 normal)` | bounced off a surface. `normal` has length 1 |
| `Vec3 rotated(Vec3 axis, float radians)` | counter-clockwise as seen from the tip of `axis`, which has length 1 |
| `float angle_to(Vec3 o)` | 0 to `PI` |
| `string str()` | `"(1.0, 2.0, 3.0)"` |

## `std:spline`

```c
import "std:vec3";
import "std:spline";
```

How to use it: [HOWTO — tracks and curves](../HOWTO/tracks-and-curves.md).

A `Curve` is smooth (Catmull-Rom) and goes through all of its points.

| Signature | Notes |
|---|---|
| `Curve closed(vec3.Vec3[] points)`, `Curve open(vec3.Vec3[] points)` | with or without a way back to the first point |
| `Path path(Curve c, int steps, Up up = .World)` | measures a curve and cuts it into equal steps |

| Method of `spline.Curve` | Notes |
|---|---|
| `vec3.Vec3 at(float t)` | `t` goes from 0 to 1. The points are equally far apart in `t`, not in distance |
| `vec3.Vec3 tangent(float t)` | the direction there, length 1 |
| `int segments()` | the pieces between points |

A `Path` works in distances: `at(10)` and `at(11)` are one unit apart, so things move along it steadily. It also knows which way is right and up. With `spline.Up.World`, up stays as near to y as it can, as for a road. With `spline.Up.Carried` it turns only as much as the path does, which loops and rollercoasters need.

| `spline.Path` | Notes |
|---|---|
| `Frame[] frames`, `float length`, `float spacing`, `bool is_closed` | |
| `Frame at(float distance)` | a closed path goes round again, an open one stops at its ends |
| `Near nearest(vec3.Vec3 p, int hint = -1)` | the place on the path nearest to a point. `hint` is the `index` it found last time: it then looks only near there, which is quicker and stays on the right part where a path crosses itself |
| `float gap(float from_distance, float to_distance)` | the short way round a closed path; negative is backwards |
| `float turn(int i)` | how sharply it turns at a frame, in radians per unit: right is positive. `1 / turn` is the radius |
| `float climb(int i)` | the same upwards: positive in a dip, negative over a crest |
| `void bank(float strength, float most, float smooth)` | leans it into its turns: `strength` radians for a `turn` of 1, at most `most`, evened out over `smooth` units |
| `void lean(int i, float radians)` | leans one frame to the right |
| `float place(float distance)`, `int index(float distance)` | the distance brought onto the path, and the frame before it |

| `spline.Frame` | Notes |
|---|---|
| `vec3.Vec3 pos`, `forward`, `right`, `up` | directions have length 1 |
| `vec3.Vec3 offset(float side, float height)` | a place beside it and above it |

`spline.Near` has `float distance`, `float side` (right of the path is positive), `float height` and `int index`.

## `std:3d/camera3d`

```c
import "std:vec3";
import "std:3d/camera3d";
```

Cameras for [`sdl:g3d`](sdl_g3d.md). How to use them: [HOWTO — cameras](../HOWTO/cameras.md). Angles are in radians: a yaw of 0 looks along -z and a positive one turns left, a positive pitch looks up. `fov` is in degrees. `forward` has length 1.

| Presets | Notes |
|---|---|
| `Shot first_person(Vec3 eye, float yaw, float pitch, float lean = 0)` | `lean` tilts the head to the right |
| `Shot third_person(Vec3 pos, float yaw, float pitch, float back = 4.5, float height = 1.7, float shoulder = 0.5)` | `pos` at the feet; `shoulder` moves the camera to the right |
| `Shot chase(Vec3 pos, Vec3 forward, Vec3 up, float back = 10.5, float height = 3.7)` | behind a vehicle, leaning with `up`. A negative `back` looks behind |
| `Shot flight(Vec3 pos, Vec3 forward, float bank, float back = 10.5, float height = 2.9)` | behind something that flies; `bank` from -1 left to 1 right |
| `Shot cockpit(Vec3 pos, Vec3 forward, float bank, float tilt = 0)` | `tilt`: how far the horizon turns at a bank of 1 |
| `Shot orbit(Vec3 centre, float angle, float distance, float height)` | at an angle of 0 it stands at +z |
| `Shot isometric(Vec3 centre, float size = 20, float yaw = PI / 4, float pitch = -0.615)` | no perspective; `size` is the height of the picture in the world |
| `Shot top_down(Vec3 centre, float height = 20, float yaw = 0)` | the top of the picture is where `yaw` looks |
| `Shot side_on(Vec3 pos, float distance = 14, float height = 1.5)` | x to the right |
| `Shot on_path(spline.Path path, float distance, float height = 2, float ahead = 12)` | rides along it, looking `ahead` |
| `Shot still(Vec3 eye, Vec3 target)` | |
| `Flyer flyer(Vec3 pos, float yaw = 0, float pitch = 0, float speed = 12)` | flies through anything: `turn(left, upwards)`, `move(dt, ahead, right, upwards = 0)`, `shot()` |

| `Shot`, a struct | Notes |
|---|---|
| `Vec3 eye`, `target`, `up` | |
| `Vec3 anchor` | what it belongs to: following, gliding and walls are measured from here |
| `float fov`, `near`, `far` | |
| `float size` | above 0: no perspective, and the height it sees |
| `float follow` | how fast a `Rig` goes after it, as the rate of `math.damp`; 0 is at once |
| `bool walls` | stays in front of walls: `third_person`, `chase` and `flight` |
| `Kind kind` | the preset: `.Chase`, `.Orbit`...; `.Own` for a shot you make yourself |
| `Shot wider(float hurry, float degrees = 20)` | sees more at speed; `hurry` from 0 to 1 |
| `Vec3 forward()`, `g3d.Camera camera()` | |

| `Rig`, from `rig()` | Notes |
|---|---|
| `g3d.Camera update(Shot want, float dt)` | the camera for this frame |
| `float glide` | seconds from one `kind` to another (0.6); 0 cuts |
| `void glide_over(float seconds)`, `void cut()` | how the next shot is reached |
| `void hit(float force)`, `float shake` | shakes it, 0 to 1 |
| `float shake_size`, `float settle` | how far it moves (0.5), and how much of `shake` goes in a second (1.5) |
| `fn(Vec3, Vec3) -> float sight` | how far one can see from a point towards another. `null`: no walls |
| `float margin` | how far the camera stays in front of a wall (0.3) |
| `fn(float, float) -> float ground` | the height of the ground at x and z. `null`: none. Not for shots from the anchor itself, such as `first_person` |
| `float clearance` | how far above it the camera stays (1) |
| `Shot shot` | what the last `update` showed, before the shaking |

| Other | Notes |
|---|---|
| `Ray pick(g3d.Camera cam, float x, float y, float w, float h)` | what is under a pixel of a picture `w` by `h` |
| `Ray`: `from`, `dir`, `Vec3 at(float distance)`, `float to_height(float y)` | `to_height`: how far to flat ground at `y`, or -1 |
| `float roll_of(Vec3 dir, Vec3 up)` | the `roll` of a `g3d.Camera` that brings `up` to the top of the picture |

## `std:3d/player3d`

```c
import "std:vec3";
import "std:3d/player3d";
```

How things move in 3D games: a `Walker`, a `Pilot` and a `Racer`. How to use them: [HOWTO — movement](../HOWTO/movement.md). Metres, seconds and radians; a yaw of 0 looks along -z and a positive one turns left, a positive pitch looks up. It handles the same at any frame rate.

| Settings and models | Notes |
|---|---|
| `Walking basic_walk()`, `first_person()`, `third_person()`, `arena()` | the basics; everything, twice; and Quake |
| `Flying basic_flight()`, `full_flight()`, `stunt_flight()` | `stunt_flight`: with `loops` |
| `Racing basic_race()`, `full_race()`, `hover_race()` | |
| `Walker walker(Walking can, World world, Vec3 pos, float yaw = 0)` | `pos` at the feet |
| `Pilot pilot(Flying can, World world, Vec3 pos, float yaw = 0)` | `pos` in its middle |
| `Racer racer(Racing can, World world, Vec3 pos, float yaw = 0)` | `pos` on the ground under it |

All three have `can` (the settings; change them at any time), `world`, `pos`, `vel`, `update(input, dt)`, `place()` (where to draw it this frame), `events` and `heard(What what)`. The two that fly and drive are put somewhere with `put(Vec3 at, float yaw)`, a Walker with `put(Vec3 at)`.

### The World

| `World`, a class | Notes |
|---|---|
| `World on_map(csg.Map m)`, `on_solid(csg.Solid s)`, `on_grid(grid3d.Grid g)`, `on_land(fn(float, float) -> float height)`, `flat(float y = 0)` | make one |
| `Mover move` | `fn(Vec3 pos, Vec3 vel, float radius, float height, float dt, float step) -> Moved`: moves something upright, and climbs steps up to `step`. A Walker needs it |
| `fn(float, float) -> float ground` | height of the land at x and z. Enough for a Pilot and a Racer |
| `fn(Vec3) -> float water` | height of the surface here, or `NOWHERE` |
| `fn(Vec3) -> Vec3 current`, `wind` | what carries a swimmer, and a Pilot |
| `fn(Vec3) -> bool ladder` | is there something to climb here? |
| `fn(Vec3) -> float rough` | for the Racer: 0 road, 1 deep sand |
| `fn(Vec3) -> Vec3 road` | which way the road goes, for `assist` |

`Moved` has `Vec3 pos`, `vel`, `normal` and `bool ground`, `wall`, `ceiling`. `slope_at(world, x, z)`, `right_of(yaw)`, `level(v)` and `yaw_of(dir)` are small helpers.

### Events

`struct Event { What what; float force; }`, for sounds, effects and damage. `force` is a speed for `Land`, `Splash`, `Bump` and `Crash`.

| Model | `What` |
|---|---|
| `Walker` | `Jump`, `AirJump`, `WallJump`, `Land`, `Hurt`, `Step`, `Tired`, `Crouch`, `Stand`, `Slide`, `Climb`, `WallRun`, `Dash`, `Dodge`, `Pound`, `Splash`, `Dive`, `Surface`, `Stroke`, `Leave`, `Choke` |
| `Pilot` | `Bump`, `Crash`, `Stall`, `Boost`, `Empty`, `Spin` |
| `Racer` | `Bump`, `Crash`, `Boost`, `Empty`, `Drift`, `DriftBoost`, `TakeOff`, `Land`, `Jump`, `Gear`, `Draft` |

### On Foot

| `Walker` | Notes |
|---|---|
| `void look(float left, float upwards)` | turns the head, in radians |
| `float yaw`, `pitch`, `facing`, `tilt` | where it looks, where its body looks, and the tilt of the head |
| `Vec3 eye()` | for the camera, with crouching, leaning and bobbing |
| `Gait gait` | `Ground`, `Air`, `Slide`, `WallRun`, `Climb`, `Dash`, `Dodge`, `Ladder`, `Swim` |
| `bool on_ground`, `gliding`, `pounding`, `under` | `under`: the eyes are under water |
| `float tall`, `energy`, `air`, `depth` | its height now; for sprinting and for breathing, 0 to 1; metres of water over the feet |
| `void push(Vec3 by)` | throws it: jump pads, explosions |
| `void lock_on(Vec3 at)`, `unlock()` | keeps its eyes on something, and walks round it |
| `float speed()`, `bool dodging()` | |

`struct Walk`, the input: `float ahead`, `right`, `up` (swimming), `lean`; `bool jump`, `sprint`, `crouch`, `prone`, `dash`, `dodge`.

| `Walking`: 0 is off | Notes |
|---|---|
| **the basics** | |
| `float speed` | metres a second |
| `float gravity` |  |
| `float radius, height, eye` | of the body, and how high the eyes are |
| `float step` | stairs up to this high are walked up, and down |
| **running** | |
| `float accel` | how fast it gets going, 0: at once |
| `float friction` | how fast it stops without a key, 0: at once |
| `float air_control` | share of `accel` in the air, 0: none, it flies on as it jumped |
| `float bunny` | above 0: Quake's air movement, where jumps on the beat get faster, up to this speed |
| `float fall_max` | the fastest fall |
| `float sprint` | times `speed` |
| `float stamina, stamina_back` | seconds of sprinting, and until it is all back. 0: never tired |
| **down low** | |
| `float crouch, crouch_speed` | height, and share of `speed` |
| `float prone, prone_speed` |  |
| `float slide, slide_time` | speed of a slide, from sprinting into a crouch |
| **jumping** | |
| `float jump` | speed upwards |
| `float jump_cut` | share of it that is left when the key is let go early |
| `int jumps` | 2: also once in the air |
| `bool hop` | jumps again as long as the key is held |
| `float coyote, buffer` | seconds a jump may come late, after an edge, or early, before landing |
| `float wall_run` | seconds along a wall |
| `float wall_jump` | speed away from it |
| `float climb, climb_time` | how high a ledge it pulls itself up to |
| `float glide` | speed of falling with the jump key held |
| `float pound` | speed downwards, from crouching in the air |
| **bursts** | |
| `float dash, dash_time, dash_wait` |  |
| `float dodge, dodge_time` | a roll: low, and `dodging` |
| **where it is** | |
| `float ladder` | speed |
| `float swim, swim_sprint` | speed, and times that |
| `float water_drag` | how fast it does what the keys say in water |
| `float buoyancy` | up (above 0) or down (below 0) without a key |
| `float breath` | seconds. 0: needs none |
| `float wade` | share of `speed` in water up to the chest |
| **the head and the body** | |
| `float lean` | how far to the side it can look round a corner |
| `float bob` | of the head, in metres |
| `float stride` | metres between two footsteps, for the Step event |
| `float soft_eyes` | evens out stairs and crouching, as in math.damp |
| `float turn` | how fast the body turns to where it goes, 0: it looks where the camera looks |
| `float fall_safe` | lands harder than this: Hurt |

### In the Air

| `Pilot` | Notes |
|---|---|
| `Vec3 forward`, `up`, `right()` | |
| `float yaw`, `pitch`, `bank`, `roll` | `bank`: -1 left to 1 right, as `camera3d.flight` wants it. `roll`: radians, with a barrel roll in it, to draw it |
| `float speed`, `throttle`, `energy`, `hurry` | `energy`: for the boost. `hurry`: 0 to 1 over its usual speed |
| `bool boosting`, `stalling`, `hovering`, `float spinning` | |

`struct Stick`, the input: `float turn`, `climb`, `roll` (with `loops`), `thrust`, `strafe`; `bool boost`, `brake`, `hover`; `int spin` (-1 or 1).

| `Flying`: 0 is off | Notes |
|---|---|
| **the basics** | |
| `float speed` | it always flies this fast, if nothing else is on |
| `float turn, climb` | radians a second |
| `float radius` | of its body, for walls and the ground |
| **how it handles** | |
| `float respond` | how fast it does what the stick says, 0: at once |
| `float pitch_max` | steepest, 0: 0.8. See `loops` |
| `float auto_level` | how fast it goes back to level without a stick |
| `float bank` | how far it leans into a turn. Only looks |
| `bool loops` | flies in all directions, upside down too. `turn` then rolls and pulls round |
| `float roll_rate` | with `loops`, radians a second |
| **speed** | |
| `float accel` | how fast the speed changes, 0: at once |
| `float slowest, fastest` | the throttle goes between them. 0: no throttle |
| `float brake` | the share of the speed that is left with the brake on; above 0 |
| `float boost, boost_time, boost_back` | added speed, seconds of it (0: for ever), and until it is all back |
| `float dive` | faster downwards and slower upwards, metres a second squared |
| `float stall` | under this speed the nose drops and it falls |
| `float gravity` | of that fall |
| **tricks** | |
| `float strafe` | speed to the sides |
| `float spin_time, spin_shift` | a barrel roll: seconds, and metres to the side |
| `float hover` | speed when it stands in the air like a helicopter |
| **the world** | |
| `float cushion` | height over the ground from which the air pushes it up |
| `float ceiling` | no higher than this. 0: anywhere |
| `float wind` | share of the world's wind that carries it |

### On the Road

| `Racer` | Notes |
|---|---|
| `float yaw`, `Vec3 forward()`, `up`, `body()` | `body()`: its middle, on its springs |
| `float ahead`, `slip` | speed along its nose, and sideways |
| `bool on_ground`, `drifting`, `boosting` | |
| `float charge`, `energy`, `drafting`, `hurry` | 0 to 1: the drift, the turbo, the slipstream and the share of its top speed |
| `int gear`, `float revs` | for the engine's sound |
| `float dip`, `lean`, `squat`, `wheel` | what the springs and the front wheels do, to draw it |
| `Vec3[] others` | who else is on the road, for the slipstream |
| `bool walls` | with both `ground` and `move` in the World: ask `move` for walls |
| `void push(Vec3 by)` | |

`struct Wheel`, the input: `float gas`, `brake` (0 to 1; drives backwards once it stands), `steer`, `left`, `right` (air brakes); `bool hand_brake`, `turbo`, `jump`.

| `Racing`: 0 is off | Notes |
|---|---|
| **the basics** | |
| `float top` | speed |
| `float accel, brake` | metres a second squared |
| `float steer` | radians a second |
| `float reverse` | speed backwards |
| `float radius` |  |
| **how it drives** | |
| `float coast` | how fast it slows down without gas |
| `float steer_soft` | how fast the wheels turn, as in math.damp. 0: at once |
| `float steer_fall` | share of the steering that is gone at top speed |
| `float grip` | how fast it stops sliding sideways. 0: it never slides |
| `float drift` | the grip while drifting, less than `grip` |
| `float drift_steer` | and the steering, times |
| `float drift_boost, drift_time` | speed for a drift held for this long |
| `float hand_brake` | metres a second squared, and the back breaks out |
| `float air_brakes` | radians a second that one of them turns it, slowing it down |
| `float turbo, turbo_time, turbo_back` | added speed, seconds of it, and until it is all back |
| `float draft` | share of `top` it gains right behind somebody |
| `float rough` | share of `top` that is left on the worst ground. 0: the ground doesn't matter |
| `int gears` | 0: none |
| **up and down** | |
| `float gravity` | 0: it sticks to the ground |
| `float hover` | floats this high |
| `float jump` | speed upwards |
| `float air_steer` | share of the steering in the air |
| `float springs` | how stiff its springs are: it dips, leans and bounces |
| **help** | |
| `float assist` | turns it along the road, radians a second |
| `float bounce` | share of the speed into a wall that it comes back with |

## `std:actions`

```c
import "std:actions";
import "sdl:gamepad";           // for the names of its buttons
```

What the player wants, by name, whatever it is done with. How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md). It suits 3D games just as well.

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
| `string label(string name)` | what to press: `"Space"`, or `"South"` after the gamepad was used |
| `float dead` | a dead zone on top of that of `sdl:gamepad` (0) |
| `key`, `mouse`, `held_button`, `stick_at` | the functions it asks: replace them for tests, replays and computer players |

| `Grace`, from `grace(float time = 0.1)` | something that stays true a little longer than it is |
|---|---|
| `void update(bool now, float dt)`, `bool ok()`, `void spend()` | the ground just after the edge. `spend` when it is used |

## `std:2d/physics2d`

```c
import "std:2d/physics2d";
import "std:vec2";
```

For games in which things move by rules, not by weight: nothing topples over. How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md). y is down, a `Box` is its upper left corner and its size, and any unit will do. It needs no window.

| Shapes | Notes |
|---|---|
| `struct Box { float x, y, w, h; }`, from `box(x, y, w, h)` or `around(Vec2 center, w, h)` | `right()`, `bottom()`, `center()`, `moved(dx, dy)`, `grown(by)`, `has(Vec2 p)`, `overlaps(Box o)` |
| `struct Circle { float x, y, r; }` | `box()` |
| `Touch touch_boxes(Box a, Box b)`, `touch_circles(a, b)`, `touch_circle_box(c, b)` | `hit`, and the way out for the first one: `normal` times `depth` |
| `Hit ray_box(Vec2 from, Vec2 way, Box b)`, `ray_circle(from, way, c)`, `sweep_box(Box a, Vec2 way, Box b)` | `hit`, `t` (0 to 1 of `way`), `at`, `normal` |

| `Tiles`, from `tiles(string[] rows, float size, string full = "#", string one_way = "=")` or `blank(int w, int h, float size)` | Notes |
|---|---|
| `int cell(int x, int y)`, `Solid solid(x, y)`, `void set(x, y, int cell, Solid s)` | what is there, and what it means: `Empty`, `Full`, `OneWay` |
| `bool touches(Box b, int cell)`, `blocked(Box b)` | on a tile of this kind; in a full one |
| `Hit ray(Vec2 from, Vec2 way)`, `bool sees(Vec2 a, Vec2 b)` | the first full tile, with `tile_x` and `tile_y`; nothing between them |
| `int at(float x)`, `Box box_of(int x, int y)`, `float width()`, `height()` | from place to tile and back |
| `float free_x(Box b, float dx)`, `free_y(Box b, float dy, bool drop = false)` | how much of the way is free |
| `int w`, `h`, `float size`, `Solid beside` | `beside`: left and right of the map (`Full`). Above and below it is open |

| `World`, from `world(Tiles tiles = null)` | Notes |
|---|---|
| `Tiles tiles`, `Block[] blocks` | |
| `Block{.box = b, .one_way = false}`, `void go(float x, float y)` | a platform, door or crate, and where it is next. Before the bodies move |

| `Body`, from `body(float x, float y, float w, float h)` | Notes |
|---|---|
| `void move(World w, float dt)` | by `vel`, along what is in its way, however fast it is. Add gravity yourself, also on the ground |
| `Box box`, `Vec2 vel` | |
| `bool ground`, `ceiling`, `left`, `right`, `crushed`, `Block on` | what it touched in the last move |
| `bool drop` | falls through what is `OneWay` |
| `float nudge` | a head that misses the edge of a tile by so little slips past it (0) |

| Other | Notes |
|---|---|
| `Rolled roll(World w, Circle c, Vec2 vel, float dt, float bounce = 0)` | moves a circle: `circle`, `vel`, `hit`, `normal` |
| `Grid`, from `grid(float size)`: `clear()`, `int add(Box b)`, `int[] at(Box b)`, `Pair[] pairs()` | who overlaps whom among many. The numbers are those `add` returned: 0, 1, 2... |

## `std:2d/camera2d`

```c
import "std:2d/camera2d";
import "std:2d/physics2d";
import "std:vec2";
```

What part of a 2D world is on the screen. How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md#a-camera). It draws nothing and needs no window.

| `Camera`, from | Notes |
|---|---|
| `side_on(float view)` | run and jump: looks ahead, and stays calm when jumping on the spot. `view`: how much of the world shows from top to bottom, whatever the window |
| `top_down(float view)` | a little ahead in all directions |
| `locked(float view)` | is where its target is |

| Its members | Notes |
|---|---|
| `void update(Vec2 target, Vec2 vel, float dt)` | once in every tick, or in every frame. `vel`: units a second, for looking ahead |
| `View begin(float width, float height, float alpha = 1)` | in every frame, with the size of the window, and `tick_alpha()` if `update` is in `tick` |
| `View layer(float share)` | after `begin`, for parallax: 0 stands still, 1 is the world, more is in front of it |
| `Vec2 home` | where the layers line up with the world (0, 0) |
| `float zoom`, `zoom_speed` | where it zooms to, and how fast (4) |
| `void fit(Box b, float closest = 1)` | sets `zoom` so that all of a box shows: before `update`. `Box around(Vec2[] points, float margin = 0)` makes one |
| `Box bounds`, `void enter(Box room)` | shows nothing outside. `enter` glides over to other bounds |
| `void hit(float force)`, `float shake`, `shake_size`, `settle` | shakes it, 0 to 1; units at 1, and how much goes in a second (1.5) |
| `void cut()` | the next `update` is there at once |
| `Vec2 follow`, `slack`, `float ahead`, `ahead_most` | how fast it follows, as the rate of `math.damp` (0: at once); how far the target may go before it does; seconds that it looks ahead, and units at most |
| `bool crisp` | only whole pixels for a unit, for pixel art |
| `Vec2 pos`, `float at_zoom` | where it is |

| `View`, a struct | Notes |
|---|---|
| `Vec2 to_screen(Vec2 p)`, `to_world(Vec2 p)` | the second is for the mouse |
| `Box box(Box b)` | on the screen, in whole pixels: no lines between tiles |
| `Box seen()`, `bool sees(Box b)` | the part of the world that shows |
| `float x`, `y`, `scale`, `w`, `h` | where 0, 0 of the world is, and pixels for each unit |

## `std:2d/particles2d`

```c
import "std:2d/particles2d";
```

Bursts, trails and rings for 2D games, drawn through a `View` of [`std:2d/camera2d`](#std2dcamera2d). How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md#sparks-dust-and-smoke). Example: `examples/particles`. Only `draw` needs a window. For 3D there is [`sdl:effects`](sdl_effects.md).

| `Particles`, from `particles(float scale = 1)` | Notes |
|---|---|
| `void burst(Kind k, Vec2 pos, float much = 1)` | `much` times as many |
| `void spray(Kind k, Vec2 pos, Vec2 way, float much = 1)` | to one side |
| `void tinted(Kind k, Vec2 pos, int color, float much = 1)` | times a colour |
| `Effect effect(Kind k)`, `add(Look l)` | the one of a kind; one of your own. They are drawn in the order in which they were first used |
| `void update(float dt)` | once in every tick, or in every frame |
| `void draw(View view, float alpha = 1)` | `tick_alpha()`, if `update` is in `tick` |
| `physics2d.Tiles land` | what debris bounces off, or `null` |
| `int count()`, `void clear()` | |

`scale` 1 fits tiles 16 units wide. `Kind`: `Dust`, `Sparks`, `Fire`, `Smoke`, `Debris`, `Glitter`, `Ring`, `Splash`, `Splat`, `Bubbles`, `Confetti`, `Magic`, `Explosion` (smoke, fire, sparks and a ring).

| `Effect` | Notes |
|---|---|
| `void burst(Vec2 pos, float much = 1, Vec2 push = zero)`, `spray(pos, way, much = 1, float cone = 1.4)`, `tinted(pos, color, much = 1)` | `push`: a speed that all get on top |
| `void fill(Box area, float much = 1)` | anywhere in a box: rain, fireflies |
| `Trail trail(float rate = 30)` | so many a second: `follow(pos, dt, push)` in every update, `stop()` where it ends |
| `Look look`, `void paint(int[] colors)` | may be changed; the colours only with `paint` |
| `int most` | never more than this (600) |

| `Look`, a struct, from `look(Kind k)` or `plain(Shape shape, int count, float speed, float life, float size, int[] colors)` | Notes |
|---|---|
| `Shape shape` | `Square`, `Round`, `Streak`, `Ring`, `Star` |
| `int count`, `float speed`, `uneven`, `angle`, `cone`, `around` | in a burst; units a second, and how much they differ (0 to 1); the way, and how wide, in radians; how far from the middle they begin |
| `float gravity`, `drag`, `sway`, `bounce` | below 0 they rise; how much speed goes in a second; to and fro; off `land`, 0 to 1 |
| `float life`, `size`, `grow` | seconds; at the start, and how much more at the end |
| `int[] colors`, `float solid`, `fade`, `bool glow` | over their life; how opaque; the part of their life in which they fade; brightens what is behind, for dark scenes |

## `std:2d/popups`

```c
import "std:2d/popups";
```

Numbers and words that rise from where something happened, and fade. How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md#hits-that-are-felt). Example: `examples/platformer`. Only `draw` needs a window.

| `Popups`, from `popups(float scale = 1)` | Notes |
|---|---|
| `Popup add(string text, Vec2 at, int color = 0xffffff, float high = 0)` | rises from there and fades. Without a `face` ASCII only. `high`: of the letters, in units |
| `Popup tally(string name, int amount, Vec2 at, int color = 0xffffff, float high = 0)` | adds to the one of that name, if it still shows: "+1", "+2" |
| `void update(float dt)`, `void draw(camera2d.View view)`, `void clear()` | |
| `float life`, `rise`, `size`, `int most` | seconds; units, for all of them; letters, 8 units high at a scale of 1; the oldest makes room (60) |
| `font.Face face` | the letters, from [`std:font`](#stdfont). `null`: those of `draw_text` |

## `std:sprites`

```c
import "std:sprites";
```

Pixel art without image files. How to use it: [HOWTO — sprites](../HOWTO/sprites.md). Example: `examples/sprites`. It needs no window; [`textures.of(s.image())`](sdl3.md#generated-textures) makes a texture. Colours are `0xRRGGBB`.

| Signature | Notes |
|---|---|
| `Sprite text(string[] rows, int[] palette = PICO8)` | a character for each cell: `0`-`9`, `a`-`z` are places in the palette, all else is clear |
| `Sprite blank(int w, int h)` | to draw into |
| `Sprite monster(int seed, int size = 16)`, `monster_of(Monster kind, int seed, int size = 16)` | `Blob`, `Walker`, `Flyer`, `Crawler`, `Ghost` |
| `Sprite ship(int seed, int size = 16)` | from above, its nose up |
| `Sprite item(Item kind, int seed = 0, int size = 16)` | `Sword`, `Axe`, `Staff`, `Shield`, `Potion`, `Key`, `Gem`, `Ring`, `Coin`, `Heart`, `Scroll`, `Bomb`, `Star`, `Chest`, `Apple`, `Mushroom` |
| `Sheet sheet(Sprite[] all, int wide = 256)` | all in one picture: `image`, and `parts` with `x`, `y`, `w`, `h` in the same order |

| `Sprite` | Notes |
|---|---|
| `texture.Image image()`, `string[] rows()` | a picture; as `text` reads it |
| `int w`, `h`, `int[] cells`, `colors` | row by row, each a place in `colors` or `CLEAR` |
| `int[] flat` | colours that `shaded` leaves alone |
| `int color_at(int x, int y)`, `bool clear_at(x, y)`, `int at(x, y)` | `CLEAR` outside too |

| Draws into it | Notes |
|---|---|
| `void dot(int x, int y, int color)`, `over(x, y, color)` | `over`: only where something is. `CLEAR` rubs out |
| `void box(int x, int y, int bw, int bh, int color)`, `ellipse(cx, cy, rx, ry, color)`, `line(x1, y1, x2, y2, color, int thick = 1)`, `triangle(x1, y1, x2, y2, x3, y3, color)` | |
| `void stamp(Sprite s, int x, int y)`, `mirror()` | another one on top; the left half again on the right |

| Returns a new one | Notes |
|---|---|
| `Sprite shaded(float strength = 0.3, int depth = 0)` | light from the upper left. `depth`: cells from the edge to the plain colour, 0 by its size |
| `Sprite outlined(int color = INK)` | 2 wider and higher. With `CLEAR`, a dark tone of what is next to it |
| `Sprite flipped()`, `upended()`, `turned()` | left and right, top and bottom, a quarter clockwise |
| `Sprite scaled(int by)`, `padded(int by)`, `moved(int dx, int dy)`, `copy()` | |
| `Sprite swapped(int from, int to)`, `with_palette(int[] palette)`, `limited(int[] palette)` | one colour; all, place by place; each to the nearest one |
| `Sprite dyed(float turn)`, `silhouette(int color = 0xffffff)`, `recolored(fn(int) -> int f)` | all hues turned, 0 to 1; one colour; your own |

`PICO8`, `SWEETIE` (16 colours each) and `POCKET` (4) are palettes. `hsv(h, s, v)`, `to_hsv(color)`, `hue_turned(color, turn)`, `tone(color, by)` (lighter up to 1, darker down to -1) and `nearest(palette, color)` are for colours.

## `std:procgen`

```c
import "std:procgen";
```

Maps made up from a seed. How to use it: [HOWTO — maps from a seed](../HOWTO/maps-from-a-seed.md). Example: `examples/procgen`. It needs no window. The same seed and settings give the same map with every backend and on every system, and every open cell can be reached from every other.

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
| `Spot[] scatter(string what, float apart, int most = all, fn(Spot) -> bool fits = null)` | cells of floor, none closer than `apart` to another. Each name has dice of its own |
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

## `std:nav`

```c
import "std:nav";
```

Finding the way on a grid of cells, and what can be seen from one. How to use it: [HOWTO — chasing, fleeing and seeing](../HOWTO/finding-the-way.md). Example: `examples/nav`. It needs no window. Cells are the `Spot`s of [`std:procgen`](#stdprocgen).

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
| `float distance(Spot s)` | in steps, -1 where there is no way |
| `void update(Spot to)`, `update_to(Spot[] all)` | after the goal has moved, or the ground has changed |
| `Flow fleeing()` | where to run from it |

| `Eyes` | Notes |
|---|---|
| `void look(Spot from)` | works out what is seen, walls too (symmetric shadow casting). After each step, and when a door opens |
| `bool sees(Spot s)`, `knows(Spot s)` | now; ever |
| `bool[] now`, `known`, `int[] lit` | cell by cell; the places of those that are seen now |

On a cave of 80 by 80 cells: `route` across all of it takes 2 to 5 ms, a flow 7 ms, with `eight` 16 ms, `look` 0.03 ms, `next` 0.002 ms.

## `std:scene`

```c
import "std:scene";
```

Which part of a game is on, and menus. How to use it: [HOWTO — title, pause and menus](../HOWTO/scenes-and-menus.md). Example: `examples/platformer`. Only drawing needs a window.

| `Stage<T>`, from `stage<T>(T first, Cover cover = .Fade)`, with an `enum` of yours for `T` | Notes |
|---|---|
| `bool update(float dt)` | true once when a new one comes on, and at the start: set it up then |
| `void go(T to)` | fades out, and in again. The same one: from its beginning |
| `void open(T top)`, `close()` | one on top of the other, without a fade |
| `T now`, `bool shows(T what)` | the one on top; also those below it |
| `bool leaving`, `float dark`, `age` | during a fade out; how much is covered, 0 to 1; seconds since `now` came on |
| `void draw()` | the fade. After everything else |
| `float seconds`, `Cover cover`, `int color`, `Vec2 eye` | of each half (0.35); `Fade`, `Iris`, `Wipe`; `0xRRGGBB`; where the iris closes, as a part of the window |

| `Menu`, from `menu(font.Face face, int pad = 0)` | Notes |
|---|---|
| `Entry add(string id, string text)` | to press |
| `Entry range(string id, string text, int value, int least, int most)` | a number |
| `Entry onoff(string id, string text, bool on)` | off or on |
| `Entry choice(string id, string text, string[] choices, int value = 0)` | one of several |
| `string update(float dt)` | the `id` that was pressed or changed, `"back"`, or `""` |
| `int value(string id)`, `bool on(string id)`, `Entry entry(string id)` | |
| `void open()` | before it shows again: the first entry, and keys that are down don't count until they are let go. The first `update` does it, if you don't |
| `void draw(float x, float y, float alpha = 1)`, `float height()` | `x`: the middle, `y`: the top |
| `bool moved`, `int at` | another entry was chosen in the last update; which one is, or -1 |
| `int color`, `chosen`, `grey`, `float line` | `0xRRGGBB`; pixels from one entry to the next |
| `actions.Map does` | its keys: "up", "down", "less", "more", "ok", "back", "click" |

`Entry`: `string id`, `text`, `int value`, `bool off` (grey, can't be chosen), `string[] choices`.

## `std:saves`

```c
import "std:saves";
```

Settings, high scores and saved games, as JSON files. How to use it: [HOWTO — file IO](../HOWTO/file-io.md#settings-and-saved-games). Example: `examples/platformer`. It needs no window.

| `Store`, from `store(string studio, string game)` or `store_in(string dir)` | Notes |
|---|---|
| `T load<T>(string name, T fresh)` | what was saved. `fresh` if there is nothing or it is damaged; fields that the file lacks come from `fresh`, too |
| `bool save(string name, Any value)` | anything [`loki:json`](serial.md) can write. False if it couldn't |
| `bool has(string name)`, `int when(string name)` | when it was saved, in seconds since 1970, or 0 |
| `string[] names(string start = "")` | all that begin like this, sorted |
| `void remove(string name)` | |
| `string problem`, `dir` | what went wrong the last time, or `""`; the folder |

`store` uses the folder that the system has for this user and game; `store_in` any other. Names are letters, digits, `-` and `_`. The file before the last is kept as `.old`, and loaded if the newest is damaged; a damaged one is kept as `.bad`.

| `Scores`, from `scores(int most = 10, bool low = false)` | Notes |
|---|---|
| `int add(float value, string name = "")` | its place, 0 for the first, or -1 if it isn't among the best |
| `int place(float value)` | the same, without adding it |
| `Score[] all` | the best first: `float value`, `string name` |

`low`: the lowest is the best, as for times.

## `std:font`

```c
import "std:font";
```

A font of strokes, without a file. How to use it: [HOWTO — text and fonts](../HOWTO/text-and-fonts.md#a-font-without-a-file). Example: `examples/fonts`. It knows ASCII, Latin-1, `€ Œ œ Ÿ`, the usual dashes and quotation marks, `…`, `•` and four arrows; anything else is a box. Only drawing needs a window.

| Signature | Notes |
|---|---|
| `Face face(float size, Look look = look(), string letters = "")` | `size` in pixels; a capital is 0.7 of it high. `letters`: only these, which is quicker |
| `Look look()` | the normal one, to change with `with` |

| `Face` | Notes |
|---|---|
| `void draw(string s, float x, float y, int color = 0xffffff, float alpha = 1, float scale = 1)` | `x`, `y`: the left of the first letter and the top of the capitals. `\n` starts a new line. `scale` is for a letter that grows for a moment |
| `void center(...)`, `right(...)` | the same, with `x` in the middle or at the right end of each line |
| `float width(string s)`, `height(string s)` | in pixels: the longest line; all lines |
| `string wrap(string s, float wide)` | with line breaks |
| `float size`, `capital`, `line` | how high a capital is; from one line to the next |
| `texture.Image image`, `map[int]Glyph glyphs` | the letters in white, and where each is, by code point. 0 is the box |
| `void free()` | gives its texture back |

| `Look`, a struct | Notes |
|---|---|
| `float weight` | how thick the strokes are, as a part of the size (0.1) |
| `float wide`, `round`, `slant` | 1 is normal; the corners, 0 to 1 (1); 0.2 leans to the right |
| `float gap`, `line` | between letters (0.1) and from line to line (1.3), as a part of the size |
| `int outline`, `outline_color` | pixels around the letters; `0xRRGGBB` |
| `float shadow`, `int shadow_color` | pixels to the right and down |

All letters take about 0.03 seconds at a size of 18, 0.05 at 32 and 0.6 at 72 with an outline. Digits are all equally wide.

## `std:shiny`

```c
import "std:shiny";
```

Recipes and pipeable combinators for [`loki:texture`](texture.md). How to use them: [HOWTO — generated textures](../HOWTO/generated-textures.md). Each returns a `texture.Recipe` that works as a picture, a tile or chunks of an endless plane. Colours are `0xRRGGBB`. `examples/shiny` shows them all. In [maps](sdl3.md#generated-textures) for 3D, `lava`, `stained_glass`, `circuits`, `neon_grid`, `windows`, `hologram`, `hex_armor`, `data_rain`, `starfield`, `nebula`, and `retro_grid` emit self-lit glow.

Nearly forty of them move when they are shown with [`textures.animate`](sdl3.md#generated-textures) or `texture.frames`: water, lava, sludge and foam, `plasma` and its friends, neon, `circuits`, `hologram`, `data_rain`, screens and lamps, `starfield`, `nebula`, `warp_core`. `moving()` lists them. As still pictures they look as always.

### Ready-Made Recipes (6 Main Categories, 33 Sub-Categories)

| Category | Sub-Categories & Recipes |
|---|---|
| **Old School** (`oldschool`) | **`demoscene`**: `xor`, `plasma`, `moire`, `tunnel_rings`, `copper_bars` · **`pixel`**: `dithered`, `pixel_bricks`, `pixel_grass`, `pixel_stone`, `pixel_water`, `pixel_wood` · **`vector`**: `checker`, `retro_grid`, `synth_horizon`, `wire_hex` · **`arcade`**: `crt_phosphor`, `dot_matrix` |
| **Natural** (`natural`) | **`forest`**: `grass`, `foliage`, `bark`, `birch_bark`, `wood`, `dirt`, `forest_floor`, `moss`, `autumn_leaves` · **`snowy`**: `snow`, `packed_snow`, `tundra`, `ice`, `glacier`, `alpine_rock` · **`desert`**: `sand`, `dunes`, `red_sand`, `sandstone`, `cracked_clay`, `salt_flat` · **`scrubland`**: `scrub`, `savanna_grass`, `gravel`, `steppe_earth` · **`swamp`**: `mud`, `peat`, `duckweed`, `reed_bed`, `water` · **`jungle`**: `jungle_floor`, `bamboo`, `palm_bark`, `foliage` · **`coast`**: `wet_sand`, `pebble_beach`, `coral_reef`, `sea_foam`, `sand`, `water` · **`volcanic`**: `lava`, `basalt`, `obsidian`, `ash`, `magma_crust`, `stone` (+ `marble`, `scales`, `clouds`) · **`seabed`**: `sea_floor`, `reef_rock`, `coral_reef`, `kelp`, `caustic_water` · **`crystal_cave`**: `cave_floor`, `crystal`, `flowstone`, `glow_pool` · **`mushroom`**: `mycelium`, `mushroom_gills`, `spotted_caps`, `spore_slime` · **`canyon`**: `red_sand`, `strata`, `sandstone`, `cracked_clay`, `muddy_river` · **`geyser`**: `mineral_crust`, `travertine`, `salt_flat`, `hot_spring` · **`glowwood`**: `glow_moss`, `bark`, `light_roots`, `luminous_water` |
| **Built** (`built`) | **`masonry`**: `bricks`, `concrete`, `cobbles`, `limestone`, `terracotta`, `cinderblock` · **`roofing`**: `shingles`, `clay_tiles`, `thatch` · **`streets`**: `asphalt`, `road_stripes`, `sidewalk`, `pavers` · **`interiors`**: `planks`, `parquet`, `tiles`, `checker_tile`, `fabric`, `carpet`, `wallpaper`, `plaster`, `stained_glass` |
| **Industrial** (`industrial`) | **`metals`**: `metal`, `brushed_brass`, `galvanized`, `rust`, `corrugated`, `diamond_plate` · **`heavy`**: `panels`, `riveted_hull`, `hazard`, `caution_floor`, `pipes` · **`machinery`**: `vent_grate`, `mesh_fence`, `heat_sink`, `control_panel` · **`hazards`**: `oil_slick`, `toxic_sludge`, `slag` |
| **Cyberpunk** (`cyberpunk`) | **`neon_city`**: `neon_grid`, `windows`, `data_rain`, `billboard`, `wet_asphalt` · **`tech`**: `circuits`, `hologram`, `solar_panel`, `server_rack`, `motherboard` · **`armor`**: `carbon_fiber`, `hex_armor`, `energy_shield`, `chrome_hull` · **`space`**: `starfield`, `nebula`, `alien_hive`, `warp_core` |
| **Decals** (`decals`) | **`damage`**: `scorch_mark`, `crater`, `bullet_hole`, `crack_decal` · **`weather`**: `frost_edge`, `grime_streaks`, `water_puddle`, `moss_patch` · **`signage`**: `target_ring`, `hazard_badge` |

### Recipe Combinators (`Recipe -> Recipe`)

Pipe any recipe through combinators with `|>`: `shiny.bricks(4) |> shiny.mossy(0.4) |> shiny.wet(0.3)`.

| Signature | Notes |
|---|---|
| `mossy(Recipe r, float cover = 0.4, int seed = 0)` | adds raised, matte moss patches |
| `snowy(Recipe r, float cover = 0.45, int seed = 0)` | dusts the surface with sparkling snow |
| `wet(Recipe r, float cover = 0.4, int seed = 0)` | adds darkened, high-shine puddles (`dull < 0`) |
| `rusted(Recipe r, float wear = 0.45, int seed = 0)` | layers oxidized rust over any surface |
| `scorched(Recipe r, float amount = 0.5, int seed = 0)` | soot darkening + glowing ember cracks |
| `weathered(Recipe r, float age = 0.5, int seed = 0)` | grime, micro-cracks, and edge dulling |
| `tinted(Recipe r, int color, float amount = 0.35)` | multiplies a color tint onto the recipe |
| `posterize(Recipe r, int steps = 6, bool dither = true)` | quantizes all color layers for a crisp retro palette |

### Catalogs, Sub-Categories & `BiomeSet` Kits

| Signature | Notes |
|---|---|
| `string[] categories()` | `["oldschool", "natural", "built", "industrial", "cyberpunk", "decals"]` |
| `string[] subcategories(string main_cat)` | sub-category names for a main category (e.g. `"natural"` → 14 biomes) |
| `Named[] category(string name, int seed = 0)` | all recipes in any main category or sub-category (`Named` has `name`, `recipe`) |
| `texture.Recipe pick(string cat_or_sub, int seed = 0)` | deterministically picks a recipe from any category or sub-category |
| `Named[] moving(string name = "all", int seed = 0)` | those of a category, a sub-category or `"all"` that move |
| `Named[] all(int seed = 0)` | every unique recipe across all categories |
| `string[] biomes()` | `["forest", "snowy", "desert", "scrubland", "swamp", "jungle", "coast", "volcanic", "seabed", "crystal_cave", "mushroom", "canyon", "geyser", "glowwood"]` |
| `BiomeSet biome(string name, int seed = 0)` | matched 4-texture kit `{ name, ground, cliff, detail, liquid }` for any biome or theme (`oldschool`, `industrial`, `cyberpunk`, `urban`) |

### Layer Building Blocks

These return a `texture.Layer`, for recipes of your own:

| Signature | Notes |
|---|---|
| `clouded(int across, int[] colors, int octaves = 5)` | colours over noise |
| `speckled(int across, float amount)` | fine grain |
| `brushed(int down, float amount)` | long marks from left to right |
| `patches(int across, float cover, int seed = 0)` | a mask: the next layer shows only in patches |
| `cracked(int across, int color, float amount = 1)` | thin lines, cut into the surface |
| `grimy(int across, float amount)` | dirt and age |

## `std:audio/mixer`

```c
import "loki:audio";
import "std:audio/mixer";
```

Five buses and a few tracks of [`loki:audio`](audio.md#buses) that always have the same numbers, so that modules and a game don't take each other's tracks. How to use it: [HOWTO — a mixer for a game](../HOWTO/music-synth.md#a-mixer-for-a-game).

| Tracks | Constants | For |
|---|---|---|
| 0-4 | `MUSIC`, `AMBIENCE`, `SFX`, `LOUD`, `UI` | the buses. `MUSIC` and `AMBIENCE` make room for `LOUD`; `UI` is never pushed down or muffled |
| 5-7 | `WIND`, `RAIN`, `THUNDER` | the weather, on `AMBIENCE`. For thunder `MUSIC` steps back a little |
| 8-15 | `POOL`, `POOL_SIZE` of them | short sounds that overlap, on `SFX` |
| 16 and up | `FIRST` | your own: `const int TR_ENGINE = mixer.FIRST;` |

A bus is a track, so `audio.channel_volume`, `fade_track`, `mute_track`, `level` and `add_fx` work on it. Route a track of your own with `audio.route(TR_ENGINE, mixer.SFX)`; if you don't, it plays straight into the master.

| Signature | Notes |
|---|---|
| `void init(float duck = 1)` | first of all: makes the buses, with the tracks below `FIRST` as new. `duck`, 0 to 1: how much `MUSIC` and `AMBIENCE` make room |
| `void update(float dt)` | every frame, also in a pause: muffling comes and goes in a moment, not at once |
| `void send(int first, int count, int bus)` | routes several tracks that follow each other |
| `int play(audio.MidiClip clip, int first = -1, bool loop = false, float bpm = 0, float volume = 1, float fade_in = 0)` | as `audio.play_midi`, on your tracks from `first` on, which you have routed. -1: on 16 tracks of its own that play into `MUSIC`. Returns the player |
| `void muffle(int bus, float amount)` | as if from behind a wall or under water, 0 to 1. Not `UI` |
| `void set_indoors(float amount)` | 0 to 1: `AMBIENCE` is muffled and softer, `LOUD` a little |
| `void set_paused(bool on)` | `MUSIC` and `AMBIENCE` are muffled |
| `void set_listener(Vec3 pos, Vec3 forward)` | where the ears are, for `audio.fx_spatial`: the camera's eye and where it looks |

When several ask for a bus to be muffled, it is as muffled as the one that asks for most.

## `std:audio/sfx`

```c
import "std:audio/mixer";
import "std:audio/sfx";
```

The sounds of arcade games, from recipes instead of files. How to use it: [HOWTO — arcade sounds](../HOWTO/arcade-sounds.md). Example: `examples/sfx`. It plays through [`std:audio/mixer`](#stdaudiomixer), on its tracks `POOL + 2` to `POOL + 4`.

| Signature | Notes |
|---|---|
| `void init(int seed = 0)` | after `mixer.init()`: makes all sounds. `seed`: another set of them |
| `int play(Kind k, float volume = 1, float pan = 0, float semitones = 0)` | the voice, or -1 if it came too soon after the last |
| `int play_at(Kind k, Vec2 pos, camera2d.View view, float volume = 1)` | left or right by its place on the screen, softer outside; -1 if too far away |
| `Sound sound(Kind k, int seed = 0)`, `varied(Sound s, int seed, float much = 0.5)` | the recipe: 0 is the plain one, others are variations |
| `Sound plain(audio.Wave wave, float from, float to, float hold, float decay, float volume)` | to begin one of your own |
| `Clip clip(Sound s)` | works it out: some milliseconds |
| `Clip of(Kind k)`, `void use(Kind k, Sound s)` | the clip of a kind; another sound in its place |
| `float[] render(Sound s)`, `float length_of(Sound s)` | the samples, `RATE` (24000) a second; seconds |

`Kind`: `Jump`, `Land`, `Laser`, `Coin`, `Hit`, `Hurt`, `Explosion`, `Crumble`, `PowerUp`, `Heal`, `Blip`, `Confirm`, `Deny`, `Footstep`, `Whoosh`, `Lose`, `Win`.

`Clip`: `play(volume, pan, semitones)`, `play_at(pos, view, volume)`, `stop(float fade = 0.05)`, `free()`, `Sound sound`.

| `Sound`, a struct | Notes |
|---|---|
| `audio.Wave wave`, `float duty` | `Square`, `Saw`, `Triangle`, `Sine`, or `Off` for noise alone |
| `float from`, `to`, `bend` | Hz at the start and the end; `bend` below 1 gets there soon, above 1 late |
| `int[] notes`, `float step` | semitones above that, one after the other, and seconds for each |
| `float vibrato`, `vibrato_rate` | semitones, Hz |
| `float attack`, `hold`, `decay`, `punch` | seconds; louder at first |
| `float noise`, `thump` | 0 to 1: how much noise is in it, and a deep knock under it |
| `float bright`, `dull`, `thin` | a filter that goes from Hz to Hz; takes away what is below so many Hz |
| `float volume`, `int bus` | 0 to 1; `mixer.SFX`, `mixer.LOUD` or `mixer.UI` |
| `float vary`, `climb` | semitones: up or down by chance; higher each time if they come quickly |
| `float gap`, `int most` | seconds until it may start again, and how many are heard at once |

## `std:audio/score`

```c
import "loki:audio";
import "std:audio/score";
```

Writes drum patterns, chords and melodies into the [`MidiClip`s of `loki:audio`](audio.md#standard-midi-mid--inline-midi-snippets), which `audio.play_midi` plays. How to make a tune of it: [HOWTO — a tune as text](../HOWTO/music-synth.md#a-tune-as-text).

A **pattern** has one character for each step: `X` loud, `x` normal, `o` soft, anything else silence. A **plan** has one for every few bars: `x` where a part plays. `at` and `beats` are in beats from the start of the clip, and a step is a sixteenth (`0.25`) unless you say otherwise.

| Signature | Notes |
|---|---|
| `void hits(audio.MidiClip clip, int channel, int note, float at, string pattern, float loud = 1, float step = 0.25)` | one note wherever the pattern has a letter |
| `void stabs(audio.MidiClip clip, int channel, int[] notes, float at, string pattern, float loud = 0.8, float step = 0.25)` | a chord instead |
| `void chord(audio.MidiClip clip, int channel, int[] notes, float at, float beats, float loud = 0.7)` | several notes together, once |
| `void line(audio.MidiClip clip, int channel, int[] notes, float at, float step = 0.5, int shift = 0, float loud = 0.8)` | a melody, one number a step: a note, `0` for a rest, `1` to hold the note before it. `shift` in semitones |
| `void roll(audio.MidiClip clip, int channel, int note, float at, float beats, float loud = 0.85)` | quarters, then eighths, then sixteenths, louder and louder |
| `bool plays(string plan, int bar, int bars = 4)` | whether a part plays in this bar, with `bars` bars to a character; the plan goes round |
| `float loudness(string pattern, int step)` | `0..1`; the pattern goes round |

## `std:timer`

```c
import "std:timer";
```

| Signature | Notes |
|---|---|
| `Timer every(float seconds)` | fires again and again |
| `Timer after(float seconds)` | fires once |

A timer doesn't call anything. Advance it yourself and act when `tick` says so: `if (spawn_clock.tick(dt)) add_enemy();`.

| Method of `timer.Timer` | Notes |
|---|---|
| `bool tick(float dt)` | moves it on by `dt` seconds. True when it fires |
| `void reset()` | starts over |
| `float progress()` | 0 at the start, 1 when it fires |
| `float remaining()` | seconds |

## `std:tween`

```c
import "std:tween";
```

What makes a game feel good. How to use it: [HOWTO — 2D games](../HOWTO/2d-games.md#hits-that-are-felt). Example: `examples/platformer`. It needs no window. The result is the same at any frame rate.

| `Tween` | Notes |
|---|---|
| `Tween tween(float from, float to, float seconds, math.Ease curve = .QuadOut, float delay = 0)` | from one value to another. The curves are those of [`loki:math`](math.md) |
| `Tween sway(float from, float to, float seconds, math.Ease curve = .SineInOut)` | there and back, again and again |
| `float update(float dt)`, `float value`, `bool done` | moves it on, and gives the value |
| `void go(float target, float time = 0)` | from where it is now to somewhere else. 0: as long as the last time |
| `void restart()` | with its delay |
| `float from`, `to`, `seconds`, `delay`, `math.Ease curve`, `bool loops`, `back` | may be changed. `back`: every other time the way back |

| `Spring`, from `spring(float at, float speed = 3, float bounce = 0.6)` | Notes |
|---|---|
| `float update(float dt)`, `float value`, `vel` | goes to `target`, past it, and settles |
| `float target` | may change at any time |
| `void kick(float far)` | a push that takes it about so far |
| `void set(float to)`, `bool still(float within = 0.001)` | there at once; whether it has settled |
| `float speed`, `bounce` | swings a second; 0 goes straight there, towards 1 it swings for long |

| `Clock`, from `clock()` | Notes |
|---|---|
| `float pass(float dt)` | how much of `dt` passes in the game: 0 while it stands still |
| `void stop(float seconds)` | stands still. The longest of several counts |
| `void slow(float times, float seconds)` | slow motion for so many real seconds, then back to full speed |
| `float alpha(float tick_alpha)`, `bool stopped()` | `alpha` is what to draw with, so that nothing trembles in a stop |
| `float now`, `void clear()` | seconds of the game; back to normal |

| `Flash`, from `flash(float seconds = 0.12)` | Notes |
|---|---|
| `void hit()`, `void update(float dt)`, `bool on()` | draw it in white while `on` |
| `float amount()`, `bool blinks(float times = 8)` | from 1 down to 0; on and off, so many times a second |

## `std:weather`

```c
import "std:vec3";
import "std:weather";
```

What time it is, where sun and moon are, and what the weather does. It needs no window. How to use it: [HOWTO — sky and weather](../HOWTO/sky-and-weather.md). +x is east and -z north. Colours are `0xRRGGBB`.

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

## `std:3d/sky`

```c
import "std:weather";
import "std:3d/sky";
```

Shows `std:weather` with [`sdl:g3d`](sdl_g3d.md#sky), and plays it through [`std:audio/mixer`](#stdaudiomixer).

| `Sky`, from `Sky! sky(weather.Weather now, float far = 260)` | Notes |
|---|---|
| `void update(float dt, Vec3 eye = vec3.zero())` | every frame, outside of a pass: updates `now` too |
| `void apply(bool fancy = true)` | right after `g3d.begin` or `begin_mirror`: sky, light, fog, reflections, wet and white ground, wind. `false`: only sky, light and fog |
| `void draw_weather()` | last in the pass: bolts, rain, snow, dust, ash. `draw_bolts()`: only those |
| `void refresh()` | after you changed `now` while the game stands still |
| `weather.Weather now`, `g3d.Sky look`, `gpu.Target around` | `around`: the sky as a picture |
| `float far`, `murk` | where the fog ends in clear weather, and how much of that is left in the thickest (0.16) |
| `float sun_gain`, `ambient_gain`, `flakes` | times what the weather says. `flakes` 0: nothing falls |
| `g3d.Coat coat` | what `snow_cover` puts down |
| `void free()` | |

| Other | Notes |
|---|---|
| `Audio attach_audio(float volume = 1)` | wind, rain and thunder on their tracks of `std:audio/mixer`. After `mixer.init()` |
| `void update(Atmosphere a, Strike[] thunder)` of it | every frame: `heard.update(above.now.air, above.now.thunder)`. Fields `wind`, `rain`, `thunder`: how loud |
| `void dress(g3d.Sky s, Climate k, Atmosphere a)` | the colours of a moment, for a sky of your own |
| `g3d.Mesh bolt(int seed)` | one high, its foot at 0 |

## `std:3d/world`

```c
import "std:weather";
import "std:3d/world";
```

Puts the passes of a 3D game together, under a sky of `std:3d/sky`. Example: [HOWTO — sky and weather](../HOWTO/sky-and-weather.md#a-whole-games-frame).

| `World`, from `World! open(string title, int w, int h, Climate climate, int seed = 1)`, or `World! world(Climate climate, int seed = 1, int msaa = 4)` in an open window | Notes |
|---|---|
| `void update(float dt, g3d.Camera cam)` | time, weather, and after `hear()` its sounds, `mixer.set_listener` and `mixer.update` |
| `void render(g3d.Camera cam, Scene s)` | all passes, and onto the window. Then draw the HUD and call `present()` |
| `Texture draw(g3d.Camera cam, Scene s)` | the same, but returns the picture |
| `void hear(float volume = 1)` | wind, rain and thunder. After `mixer.init()` |
| `void free()` | |
| `sky.Sky above`, `sky.Audio heard` | |
| `bool fancy` | `false`: no shadows, mirror, wet ground or `post` |
| `bool paused` | hours and weather stand still |
| `bool indoors` | a cellar, a dungeon: no sky, weather, sun or shadows, only the lamps of `Scene.lights` |
| `int gloom`, `float gloom_from`, `gloom_to` | indoors: the colour (`0xRRGGBB`) that all goes over into, and from where to where (4 and 32 metres) |
| `bool shadows`, `float shadow_size`, `shadow_ahead`, `shadow_soft`, `int shadow_pixels` | how wide the square with shadows is (120), and how far before the eye its middle (35) |
| `Ground ground` | `fn(float x, float z) -> float`: the height of the land, to put the shadows around. `null`: the eye's |
| `bool mirror`, `float mirror_height` | draws the scene upside down too, into `below.texture` |
| `effects.Post post` | `null`: none |
| `Pass pass` | `Shadow`, `Mirror` or `Picture`, for functions that draw less in some |

| `Scene`: functions `fn() -> void`, or `null` | Drawn |
|---|---|
| `lights` | after the sky, in all passes but the shadows' |
| `solid` | in every pass |
| `cutouts`, `see_through` | in the picture: grass; what one sees through, water first, the rest in any order: it is [sorted](sdl_g3d.md#see-through-things) |
| `over` | in the picture, after the rain |

## `std:3d/water`

```c
import "sdl:g3d";
import "std:vec3";
import "std:3d/water";
```

Water around the camera for [`sdl:g3d`](sdl_g3d.md#water). How to use it: [HOWTO — water, snow and rain](../HOWTO/water-and-snow.md). Units are metres. `Field` is `fn(float x, float z) -> float`.

| `Surface`, from `surface(Field ground, float level, g3d.Water water, float far = 200, float size = 32, int cells = 16, int budget = 2)` | Notes |
|---|---|
| `void update(Vec3 eye)` | every frame: makes the water that comes near, `budget` pieces at a time, and forgets what is far away |
| `void fill(Vec3 eye)` | all that is seen from there, at once |
| `void draw(float time)` | in a `g3d` pass, after everything solid |
| `float height(float x, float z, float time)` | of the water there with its waves: for boats and swimmers |
| `float depth(float x, float z)` | of the still water, below 0 on land |
| `bool growing()` | whether more pieces are to come |
| `void clear()` | makes everything again, and takes the meshes off the graphics card |
| `g3d.Water water` | change it at any time |
| `float far`, `size`, `int cells` | how far it goes, how large a piece is, which is one draw call, and its squares each way |

`ground` is the height of the land; `null` is deep water everywhere. Pieces without water aren't drawn.

| Other | Notes |
|---|---|
| `g3d.Water pond()`, `lake()`, `sea()`, `storm()`, `swamp()` | to start from: `water.sea() with { waves = 0.3 }` |
| `float height_at(g3d.Water w, float x, float z, float time, float depth = 1000)` | how much the waves lift the water there, as `draw_water` shows them |
| `Sheet sheet(Field ground, float level, float x, float z, float size, int cells)` | one square: `vertices` and `indices` for `g3d.mesh`, to draw at `x, level, z`, and `deepest` |

## `std:3d/groundcover`

```c
import "std:vec3";
import "std:3d/groundcover";
```

Plants low on the ground, around the camera, for [`sdl:g3d`](sdl_g3d.md#many-copies). How to use it: [HOWTO — grass, reeds and flowers](../HOWTO/groundcover.md). Units are metres. `Field` is `fn(float x, float z) -> float`.

| `Cover`, from `cover(Field height, float size = 12, int budget = 1500, int seed = 1)` | Notes |
|---|---|
| `Layer add(Plant plant, Field density = null)` | a kind of plant, and how much of it grows where: 0 to 1. `null`: everywhere |
| `void update(Vec3 eye)` | every frame: grows land that comes near, about `budget` tufts at a time, and forgets what is far away |
| `void fill(Vec3 eye)` | all that is seen from there, at once |
| `void draw()` | in a `g3d` pass. Call `g3d.wind` and `g3d.press` for it to move |
| `int count()`, `bool growing()` | tufts there are, and whether more are to come |
| `void clear()`, `void free()` | grows everything again; also takes the meshes off the graphics card |
| `float size` | of a piece of land, which is one draw call for each kind of plant |

| Plants | Notes |
|---|---|
| `Plant grass(int r = 116, int g = 160, int b = 70, float height = 0.42)` | the colour of the tips |
| `lawn()`, `dry_grass()`, `clover()`, `wheat()` | |
| `rushes()`, `reeds()`, `seagrass()` | for wet meadows, shallow water and under it |
| `flowers(int r = 244, int g = 242, int b = 236, int petals = 7)`, `heather(int r = 172, int g = 92, int b = 158)` | |
| `fibres(int r = 60, int g = 230, int b = 255)` | they shine |

| `Plant`, a class | Notes |
|---|---|
| `Shape near`, `far` | the mesh of a tuft, and one with fewer triangles for further away (`null`: always `near`) |
| `float each` | tufts on a square metre, where the density is 1 |
| `float small`, `big` | sizes |
| `float fade`, `sway` | as in `g3d.draw_copies` |
| `float vary` | how much the colour changes over the land, 0 to 1 |
| `float sink`, `glow` | metres that the roots are in the ground; shines by itself |

| Densities | Notes |
|---|---|
| `Field patches(float metres, float amount = 0.5, int seed = 1)` | patches of about that size, on that share of the land |
| `Field between(Field height, float low, float high, float soft = 0.3)` | where the land is between two heights |
| `Field gentle(Field height, float steepest = 0.7)` | not on slopes, in metres up on a metre along |
| `Field both(Field a, Field b)`, `except(Field a, Field b)` | a and b; a but not b |

| Other | Notes |
|---|---|
| `Shape tuft(int seed, int blades, float radius, float height, float width, float bow, int parts, Vec3 low, Vec3 high)` | blades of different sizes, from the colour `low` at the root to `high`. `bow`: how far they bend over |
| `Shape shape(int seed)` | an empty one, with `blade(...)`, `leaf(...)`, `spindle(...)` and `mesh()` |
| `Vec3 rgb(int r, int g, int b)` | a colour for these |
| `float[] places(Plant p, Field height, Field density, int cx, int cz, float size, int seed = 1)` | what grows on one square, for `g3d.copies` |

## `std:3d/foliage`

```c
import "std:3d/foliage";
```

Procedural 3D L-system trees, conifers, palms, willows, bushes, ferns, coral, mushrooms, cyberpunk wire-trees, vines, and lightning bolts with zero external assets. Pure Loki (no SDL dependency), so it runs in the VM, JIT, `loki-c`, `loki-tp`, and background `spawn()` worker threads. How to use it: [HOWTO — foliage](../HOWTO/foliage.md). Example: [`examples/foliage/foliage.loki`](../../examples/foliage/foliage.loki).

Each generated `Plant` emits `MeshData` (`vertices` as 12 floats/vertex `x y z nx ny nz u v r g b a` and `indices`, ready for `g3d.mesh(p.wood.vertices, p.wood.indices)`), plus `segments`, `tips`, `colliders`, and bounding box metadata.

### Built-in Species & Generation

| Signature | Notes |
|---|---|
| `Plant oak(int seed = 1, int lod = 0)` | broad deciduous oak (`Clump` canopy) |
| `Plant birch(...)`, `pine(...)`, `palm(...)`, `willow(...)` | tall white-bark birch, whorled conifer, curved frond palm, drooping weeping willow |
| `Plant bush(...)`, `fern(...)`, `dead_tree(...)`, `coral(...)` | dense shrub, ground frond rosette, gnarled snag, branching reef coral |
| `Plant mushroom(...)`, `cyber_tree(...)`, `vine(...)`, `lightning(...)` | domed mushroom cluster (`Caps`), angular neon conduit tree (`Nodes`), leafy vine (`Cards`), jagged electric bolt |
| `string[] species_names()` | all 13 built-in species names |
| `Spec spec(string name)` | customizable `Spec` for any named species (`oak_spec()`, `pine_spec()`, etc. also available directly) |
| `Plant species(string name, int seed = 1, int lod = 0)` | generate any built-in species by name |
| `string expand(Spec spec, int seed = 1, int lod = 0)` | stochastic L-system string expansion (`max_symbols` capped) |
| `Plant generate(Spec spec, int seed = 1, int lod = 0)` | full 3D turtle + foliage geometry builder (`lod = 0` high, `1` medium, `2` low) |
| `Plant[] forest_variants(Spec spec, int count, int base_seed = 1, int lod = 0)` | generates `count` seeded variants for instanced forests |
| `string to_obj(Plant p, string name = "")` | exports `wood` and `leaves` groups as Wavefront `.obj` text |

### `LeafStyle` & Procedural Texture Recipes

`enum LeafStyle`: `None`, `Clump` (low-poly puff clusters), `Cards` (double-sided crossed quads), `Fronds` (arching V-folded ribbons), `Nodes` (geometric crystal/energy tips), `Caps` (domed mushroom caps with underside gills).

| Signature | Notes |
|---|---|
| `texture.Recipe bark_recipe(int dark = 0x3A2516, int light = 0x6E4E34, int seed = 0)` | seamless vertical bark recipe for `wood` meshes |
| `texture.Recipe leaf_card_recipe(int dark = 0x225420, int light = 0x68AC38, int seed = 0)` | alpha-cutout organic leaf cluster for `LeafStyle.Cards` (`alpha == 0` outside edges for `g3d` cutout) |
| `texture.Recipe frond_recipe(int dark = 0x266624, int light = 0x6AB03A, int seed = 0)` | alpha-cutout serrated frond blade for `LeafStyle.Fronds` |

### Turtle Alphabet (for custom `Spec` rules)

`F` forward + wood tube segment (with tapering, tropism, gravity, and seamless cylindrical UVs) · `f` forward without wood · `+`/`-` yaw · `&`/`^` pitch · `\`/`/` roll · `|` turn 180° · `~` organic 3D wiggle · `[`/`]` push/pop branch stack · `!` shrink radius · `"` shrink step length · `L` emit foliage · `W` emit radial whorl.

## `std:3d/grid3d`

```c
import "std:procgen";
import "std:3d/grid3d";
```

A map of characters as rooms in 3D. How to use it: [HOWTO — dungeons in 3D](../HOWTO/dungeons-in-3d.md). Example: `examples/dungeon`. It draws nothing itself and needs no window. Metres; the floor is at 0, and the middle of cell `x`, `y` at `(x + 0.5) * cell` and `(y + 0.5) * cell`. Outside of the map all is rock.

| Signature | Notes |
|---|---|
| `Grid on(procgen.Map level, Shape like = shape())` | |
| `Grid grid(int[] cells, int w, Shape like = shape())` | from any cells, `w` in a row |
| `Shape shape()` | change it with `with { ... }`: `cell` (2.5), `high` (3), `door` (2.3, the height of doorways), `post` (0.38, radius of a pillar), `tile` (2.5 metres for one texture), `shade` (0.5, darker corners), `roof`, and the characters `solid` (`"#"`), `doors` (`"+"`), `posts` (`"I"`) |

| `Grid` | Notes |
|---|---|
| `void rise(Room r, float high)`, `paint(Room r, int skin)` | a ceiling of its own; another material. Before `pieces` |
| `Piece[] pieces()` | `What what`, `int skin`, `float[] vertices`, `int[] indices`, for `g3d.mesh`: one for each kind and skin. That of `.Door` is a single door, to be drawn at the place of each |
| `Vec3 at(Spot s, float y = 0)`, `Spot spot(Vec3 p)` | from the map into the world, and back |
| `bool open(int x, int y)`, `float ceiling(int x, int y)` | no rock; how high it is (0 in rock) |
| `Door[] doors`, `Door door_at(int x, int y)` | `door_at`: `null` if there is none |
| `Lamp lamp(Vec3 pos, int color = 0xffa850, float power = 1.4, float range = 9, float flicker = 0.25)` | adds one to `Lamp[] lamps` |
| `Lamp[] lamps_near(Vec3 eye, int most, float dt)` | the ones that matter here, for `g3d.point_light`. They fade in and out: call it once in each frame |
| `void update(float dt, Vec3[] who)` | opens the doors for those who are near, and closes them again |
| `Moved move(Vec3 pos, Vec3 vel, float radius, float height, float dt)` | moves something upright that slides along walls. `Vec3 pos`, `vel`, `normal`, `bool ground`, `wall`, `ceiling` |
| `Hit ray(Vec3 from, Vec3 dir, float most = 200)` | `bool hit`, `float dist`, `Vec3 pos`, `normal`, `What what`, `int x`, `y` |
| `bool sees(Vec3 a, Vec3 b)` | no wall or closed door in between. Pillars don't count |
| `void look()` | reads the characters again, after you have changed cells. Doors that are new start closed |

| | |
|---|---|
| `enum What` | `Wall`, `Floor`, `Ceiling`, `Post`, `Door`; `name_of(what)` is what the `material` of a `shooter3d.Hit` says |
| `class Door` | `int x`, `y`, `Vec3 pos` (of its middle now), `float yaw` (degrees), `float open` (0 to 1), `bool locked`, `moving` |
| `class Lamp` | `Vec3 pos`, `int color`, `float power`, `range`, `flicker`, `lit` (0 to 1), `now`; `red()`, `green()`, `blue()`, `light()` for `point_light` |

`player3d.on_grid(place)` and `shooter3d.on_grid(place)` make it the world of a `Walker` and of a `System`.

## `std:3d/shooter3d`

```c
import "std:3d/shooter3d";
```

Data-driven 3D weapons engine for hitscan, continuous beams, and physical projectiles, with configurable `sdl:g3d` + `sdl:effects` rendering and optional `std:audio/mixer` procedural sound effects. How to use it: [HOWTO — shooter3d](../HOWTO/shooter3d.md). Example: [`examples/shooter/shooter.loki`](../../examples/shooter/shooter.loki).

### Presets & Configuration

All 27 presets return a plain `Weapon` value struct you can customize with `with { ... }`:

| Signature | Mode / Visual / Trail |
|---|---|
| `bullet()`, `shotgun()`, `railgun()`, `minigun()`, `sniper()`, `shock_rifle()`, `gauss_cannon()` | `Hitscan`: tracer rifle, 10-pellet spread, piercing `Spiral` railgun, rapid 18 rps minigun, piercing sniper, Shock Combo beam, hold-to-charge Gauss Cannon (`charge_time`) |
| `laser_beam()`, `lightning_gun()`, `cryo_beam()` | `Beam`: continuous red laser, animated jagged `Lightning` arc, ice-cyan cryo ray |
| `laser_bolt()`, `rocket()`, `plasma()`, `goo()`, `grenade_launcher()`, `flak_cannon()`, `nailgun()`, `crossbow()`, `flamethrower()`, `sonic_cannon()`, `bfg()`, `cluster_mortar()`, `homing_missile()`, `needler()`, `shock_orb()`, `arcane_staff()`, `fireball_tome()` | `Projectile`: bouncing bolts/grenades/flak shards, sticky goo/crossbow/needler/cluster mortar, rising flames, knockback `Ring` pulse, giant BFG, `homing` missiles/staff/needler, and combo-detonable `shock_orb` |
| `string[] preset_names()`, `Weapon preset(string name)`, `bool has_alt_preset(string)`, `Weapon alt_preset(string)` | list/look up all 27 presets and paired alt-fire modes (e.g. `shock_rifle` ↔ `shock_orb`, `flak_cannon` ↔ `flak_shell`, `shotgun` ↔ `double_barrel`) |

Enums controlling behavior & rendering: `FireMode` (`Hitscan`, `Beam`, `Projectile`), `VisualKind` (`None`, `Bolt`, `Sphere`, `Rocket`, `Glob`, `Ring`, `Shard`), `TrailKind` (`None`, `Line`, `Beam`, `Spiral`, `Lightning`, `Smoke`, `Droplets`), `SoundKind`.

### Simulation, Raycasters, Renderer & Audio

| Signature | Notes |
|---|---|
| `Raycaster on_map(csg.Map m)`, `on_solid(csg.Solid s)`, `on_grid(grid3d.Grid g)`, `on_ground(fn(float, float) -> float)`, `on_plane(float y = 0)` | world geometry raycasters; combine with `with_targets(ray, target_source)` |
| `Hit ray_target(vec3.Vec3 from, vec3.Vec3 dir, float max_dist, Target t)` | exact ray vs sphere / vertical capsule `Target` |
| `System system(Raycaster ray, int seed = 1, TargetSource targets = null)` | simulation state: `fire`, `fire_from`, `update(dt)` (handles homing, bounce, stick, Shock Combos), `take_impacts()`, `clear()` |
| `Gun gun(Weapon w)` | magazine, reload, hold-to-charge (`charge`, `charging`), ADS spread tightening (`set_ads`), and alt-fire (`toggle_alt`, `set_alt`, `current`, `equip_pair`, `alt_trigger`) wrapper |
| `Renderer renderer()` | configurable `sdl:g3d` + `sdl:effects` renderer: `draw_lights`, `draw_solid`, `draw_glow`, `draw_particles`, `draw_all`, `free` |
| `Audio attach_audio(int sfx_track = mixer.POOL, int loud_track = mixer.POOL + 1)` | procedural weapon fire (`play_fire`) and explosion (`play_explosion`) sounds routed through `std:audio/mixer` with mono limiting |

## `std:3d/weapons`

```c
import "std:3d/weapons";
```

Configurable, extendable 3D first-person weapon viewmodel framework paired with [`std:3d/shooter3d`](#std3dshooter3d). Provides switchable `Hand` orientations (`Right`, `Center`, `Left`), procedural 3D weapon models for all 27 `shooter3d` presets (plus custom `Part[]` or `CustomDraw` callbacks), movement wobble (walk bob, idle sway, strafe tilt, look sway, landing dip), firing recoil, charge glow (`set_charge`), muzzle flash, choreographed magazine-drop reload, and holster/draw switching. Simulation is pure data (`Pose`) with zero GPU calls until `Renderer.draw`. Example: [`examples/shooter/shooter.loki`](../../examples/shooter/shooter.loki).

| Signature | Notes |
|---|---|
| `enum Hand`: `Right`, `Center`, `Left` | `hand_name(Hand)`, `next_hand(Hand)` |
| `enum PartShape`: `Box`, `Cylinder`, `Cone`, `Sphere`, `Capsule`, `Ring` | procedural primitive shapes for `ModelSpec.parts` |
| `enum PartRole`: `Body`, `Slide`, `Barrel`, `Magazine`, `GlowCore`, `Coil`, `Tank` | role-tagged parts animate automatically (slide kickback, mag drop on reload, barrel spin, glow pulse) |
| `AnimConfig default_anim()` | tunable offsets, bob, sway, recoil, reload tilt/mag drop, and switch speed (customize with `with { ... }`) |
| `for_weapon(shooter3d.Weapon)` + 24 `*_model(...)` constructors | built-in procedural 3D weapon models (`rifle`, `shotgun`, `railgun`, `minigun`, `grenade`, `flak`, `sniper`, `nailgun`, `crossbow`, `flamethrower`, `cryo`, `sonic`, `bfg`, `needler`, `shock`, `staff`, `tome`, `gauss`, etc.) |
| `ViewModel viewmodel(ModelSpec initial, Hand hand = .Right)` | methods: `set_hand(h, instant)`, `cycle_hand()`, `set_aiming(on)`, `fov(hip_fov)`, `sensitivity(hip_fov)`, `set_model(m)`, `switch_to(m, dur)`, `on_fire(w)`, `on_reload(dur)`, `set_charge(c)`, `Pose update(eye, aim_dir, up, Motion, dt)` |
| `Renderer renderer()` | `draw(ViewModel, Pose)` (call in `solid` pass) and `draw_flash(Pose)` (call in `see_through` pass); `free()` |
