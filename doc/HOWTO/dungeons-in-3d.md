# HOWTO — Dungeons in 3D

`std:3d/grid3d` turns a map of characters into rooms that one can walk through: walls, floors, ceilings, pillars, doors that slide up, and lamps. It also says what is in the way of a hero, a shot or a look. `sdl:g3d` puts pictures into them that turn to the player, so monsters and things can come from [`std:art/sprites`](sprites.md). The calls are in [API — `std:3d/grid3d`](../API/std/3d.md#std3dgrid3d) and [API — `sdl:g3d`](../API/sdl/g3d.md#billboards).

`apps/dungeon/dungeon.loki` is a whole game with all of this: six floors from a seed, five weapons and a king at the end.

## A Dungeon to Walk and Shoot In

```c
import "loki:texture";
import "sdl:g3d";
import "sdl:input";
import "sdl:textures";
import "std:game/procgen";
import "std:art/shiny";
import "std:art/sprites";
import "std:vec3";
import "std:game/weather";
import "std:3d/camera3d";
import "std:3d/grid3d";
import "std:3d/player3d";
import "std:3d/shooter3d";
import "std:3d/world";

const int SEED = 7;
struct Blob { vec3.Vec3 pos; int hp; }

world.World w;
world.Scene scene;
grid3d.Grid place;
g3d.Mesh[] meshes = [];
g3d.Material[] looks = [];                      // one for each mesh
g3d.Mesh door;
g3d.Material wood;
Texture picture;
g3d.Mesh bulb;
grid3d.Lamp[] lamps = [];
player3d.Walker hero;
camera3d.Rig rig = camera3d.rig();
g3d.Camera cam;
Blob[] blobs = [];
shooter3d.System shots;
shooter3d.Gun staff = shooter3d.gun(shooter3d.arcane_staff());
shooter3d.Renderer gfx;
float clock;

g3d.Material! stuff(texture.Recipe r) {
    textures.Maps m = try textures.maps(r, 256);
    return g3d.mapped(m.color, m.normal, m.glow);
}

bool! init() {
    w = try world.open("Dungeon", 1280, 720, weather.temperate());
    w.indoors = true;                           // no sky, sun or rain: lamps, and
    w.gloom = 0x0c0a14;                         // this colour far away

    procgen.Map level = procgen.rooms(48, 36, SEED);
    place = grid3d.on(level);
    for (procgen.Room r : level.places) place.rise(r, 4);               // corridors stay 3 high
    for (procgen.Spot s : level.scatter("lamps", 5)) place.lamp(place.at(s, 2.2));

    g3d.Material bricks = try stuff(shiny.bricks());
    g3d.Material cobbles = try stuff(shiny.cobbles());
    wood = try stuff(shiny.planks());
    for (grid3d.Piece p : place.pieces()) {
        g3d.Mesh m = g3d.mesh(p.vertices, p.indices);
        if (p.what == .Door) { door = m; continue; }                    // drawn once for each door
        meshes.push(m);
        looks.push(p.what == .Floor ? cobbles : p.what == .Ceiling ? wood : bricks);
    }

    bulb = g3d.sphere(0.12, 16);
    picture = try textures.of(sprites.monster_of(.Blob, 6, 20).image());
    for (procgen.Spot s : level.scatter("blobs", 3, 30)) blobs.push(Blob{place.at(s), 40});

    hero = player3d.walker(player3d.first_person(), player3d.on_grid(place), place.at(level.start));
    shots = shooter3d.system(shooter3d.on_grid(place), SEED, targets);
    gfx = shooter3d.renderer();
    scene = world.Scene{.lights = lights, .solid = solid, .see_through = glow, .over = sparks};
    input.set_relative_mouse(true);
    return true;
}

shooter3d.Target[] targets() {
    shooter3d.Target[] all = [];
    for (int i, Blob b : blobs) if (b.hp > 0) all.push(shooter3d.Target{.id = i, .pos = b.pos, .radius = 0.5, .height = 1.2});
    return all;
}

float axis(Key plus, Key minus) { return (key_down(plus) ? 1.0 : 0.0) - (key_down(minus) ? 1.0 : 0.0); }

bool frame(float dt) {
    Event ev = {};
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
        if (ev.type == .MouseMove) hero.look(-ev.dx * 0.0025, -ev.dy * 0.0025);
    }
    clock += dt;
    hero.update(player3d.Walk{.ahead = axis(.W, .S), .right = axis(.D, .A), .jump = key_down(.Space), .sprint = key_down(.LShift)}, dt);
    place.update(dt, [hero.pos]);               // opens and closes the doors
    lamps = place.lamps_near(hero.eye(), 5, dt);

    vec3.Vec3 eye = hero.eye();
    vec3.Vec3 aim = vec3.from_angles(hero.yaw, hero.pitch);
    staff.trigger(shots, eye.along(aim, 0.4), eye, aim, mouse_down(1), dt);
    shots.update(dt);
    for (shooter3d.Impact i : shots.take_impacts()) if (i.target_id >= 0) blobs[i.target_id].hp -= int(i.damage);

    cam = rig.update(camera3d.first_person(eye, hero.yaw, hero.pitch, hero.tilt), dt);
    w.update(dt, cam);
    w.render(cam, scene);
    present();
    return true;
}

void lights() {
    g3d.ambient(190, 180, 230, 0.4);
    // sdl:g3d has 8 lamps at a time: 5 for the walls, 1 for the hero, 2 for what flies about
    for (grid3d.Lamp l : lamps) g3d.point_light(l.pos.x, l.pos.y, l.pos.z, l.red(), l.green(), l.blue(), l.light(), l.range);
    g3d.point_light(cam.x, cam.y, cam.z, 255, 214, 170, 0.5, 8);
    gfx.draw_lights(shots, 2);
}

void solid() {
    for (int i, g3d.Mesh m : meshes) g3d.draw(m, g3d.Transform{}, looks[i]);
    for (grid3d.Door d : place.doors) g3d.draw(door, g3d.Transform{.x = d.pos.x, .y = d.pos.y, .z = d.pos.z, .yaw = d.yaw}, wood);
    g3d.Material fire = g3d.material(255, 190, 110);
    fire.unlit = true;
    for (grid3d.Lamp l : place.lamps) g3d.draw(bulb, g3d.at(l.pos.x, l.pos.y, l.pos.z), fire);
    g3d.Material pixels = g3d.textured(picture);
    pixels.smooth = false;
    for (Blob b : blobs) if (b.hp > 0) g3d.billboard(g3d.Board{.x = b.pos.x, .y = b.pos.y, .z = b.pos.z, .h = 1.2 + sin(clock * 3) * 0.05}, pixels);
    gfx.draw_solid(shots, clock);
}

void glow() { gfx.draw_glow(shots, clock); }
void sparks() { gfx.draw_particles(shots); }
void shutdown() { w.free(); }
```

Column `x` and row `y` of the map are at `place.at(spot)`, and `place.spot(pos)` goes back. So `std:game/nav` works as it does in 2D: ask it for the next cell with `place.spot(monster)`, and walk towards the `at` of that.

## Rooms That Differ

Do this between `on` and `pieces`:

- `place.rise(room, 4.2)`: a higher ceiling. A room that is higher than its corridors feels large.
- `place.paint(room, 1)`: another skin. Each `Piece` says which `skin` it is for, so look its material up in a list.
- `grid3d.on(level, grid3d.shape() with { cell = 3, high = 3.5 })`: other sizes. `shade` makes the corners darker, `roof = false` leaves out the ceilings, and `solid`, `doors` and `posts` name other characters.

Pillars are the letter `I` in the map: `level.set(x, y, 'I')` before `on`. For `std:game/nav` they are floor, so give them a price: `ground.price('I', 8)`.

A door opens for whoever is in the list that `update` gets. Put the monsters into it, if they may open doors, and set `door.locked = true` for one that needs a key.

## Monsters That Look at You

`g3d.billboard` stands a picture up in the world and turns it to the camera. `x y z` is the middle of its lower edge, so it stands on the floor. Give it `h`, and its width follows from the picture.

```c
import "sdl:g3d";
import "std:art/sprites";

// One of many in a sheet, that looks the way it walks
void draw_monster(sprites.Part p, Texture sheet, float x, float z, bool to_the_left) {
    g3d.Material m = g3d.textured(sheet);
    m.smooth = false;                               // pixels stay sharp
    g3d.billboard(g3d.Board{.x = x, .z = z, .h = 1.6, .sx = p.x, .sy = p.y, .sw = p.w, .sh = p.h, .flip = to_the_left}, m);
}
```

- Draw them with the solid things. What is clear in the picture is left out, and it casts a shadow in its shape.
- Life comes from code: a little higher and narrower with each breath, a hop with each step, flat on the floor when it is dead. `draw_foe` in `apps/dungeon` does all three.
- For a hit, draw it for a tenth of a second from a white copy, `sprite.silhouette()`, with `unlit = true`.

## Smoke, Ghosts and Glows

What one can see through has to be drawn after the solid things, and from far to near. `g3d.sort()` takes care of the order: until `g3d.sorted()` or `end()`, see-through things wait and are then drawn in the right one. `std:3d/world` does that around `see_through`, so there draw them as they come.

```c
import "sdl:g3d";

// A puff of smoke; age from 0 to 1. cloud is a texture with a soft edge
void puff(Texture cloud, float x, float y, float z, float age) {
    g3d.Material m = g3d.textured(cloud);
    m.blend = true;                                 // its alpha is how much one sees through
    m.unlit = true;
    m.a = int(200 * (1 - age));
    g3d.billboard(g3d.Board{.x = x, .y = y + age, .z = z, .h = 0.5 + age, .round = true, .spin = age * 90}, m);
}
```

A sprite with hard edges needs no `blend`. A ghost is a sprite with `m.a = 130`. `round` turns a picture up and down as well: right for smoke and explosions, wrong for whoever stands on the ground.

## Who Sees Whom

`place.sees(eye, other)` is false when there is a wall or a closed door between the two. `place.ray(from, dir, most)` also says what it hit and where. Both are quick, but a hundred monsters don't need to look sixty times a second: let each look every quarter of one, and not all in the same frame.

## If Something Is Wrong

- **It is too dark.** `lights` needs an `ambient`, and only what is near a lamp has light: 5 of them light up at a time. Give the hero one to carry.
- **Lamps go on and off at a distance.** `lamps_near` fades them, but needs to be called once in each frame, with its `dt`. If it still shows in long halls, a lower `w.gloom_to`, such as 25 (and `w.gloom_from = 3`), hides it.
- **A monster is stuck in a wall.** It moves through `place.move(pos, vel, radius, height, dt)`, or with a `Walker` of its own, but its start is wrong: `place.open(x, y)` says whether there is room.
- **A large monster can't get through the door.** Doorways are 2.3 high: `shape() with { door = 2.8 }`.
