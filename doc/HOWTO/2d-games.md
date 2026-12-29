# HOWTO — 2D games

Two modules do the groundwork of a game seen from the side or from above. Both are written in Loki, and neither draws anything.

| | |
|---|---|
| [`std:actions`](../API/std.md#stdactions) | what the player wants, by name: "jump", whether it comes from a key, the mouse or a gamepad |
| [`std:physics2d`](../API/std.md#stdphysics2d) | boxes, circles and maps of tiles: walking, falling, shots, who touches whom |

`examples/platformer` is a whole game with them: four levels, enemies, platforms that move. Its rules are in `play.loki`, which has no window, so its tests can play every level to its end.

## A hero that runs and jumps

```c
import "std:actions";
import "std:physics2d";
import "std:vec2";
import "sdl:gamepad";

Event ev = {};
actions.Map does;
physics2d.World land;
physics2d.Body hero;
actions.Grace ground;
vec2.Vec2 was;                  // where the hero was a tick ago

bool! init() {
    try window_open("Jump", 640, 320);
    does = actions.map_of();
    does.axis("move", [.A, .Left], [.D, .Right]);
    does.stick("move", .LeftX);
    does.keys("jump", [.Space, .W, .Up]);
    does.button("jump", .South);

    land = physics2d.world(physics2d.tiles([
        "#                  #",
        "#                  #",
        "#                  #",
        "#         =====    #",      // = only holds who falls on it
        "#                  #",
        "#    ==            #",
        "#             ##   #",
        "#             ##   #",
        "####################",
        "####################",
    ], 32));
    hero = physics2d.body(64, 100, 20, 28);
    ground = actions.grace(0.1);
    was = hero.box.center();
    return true;
}

void tick() {                   // 60 times a second, however fast the frames come
    float dt = 1.0 / 60;
    does.update(dt);
    was = hero.box.center();

    hero.vel.x = move_toward(hero.vel.x, does.value("move") * 220, 2000 * dt);
    if (ground.ok() && does.take("jump", 0.12)) {
        ground.spend();
        hero.vel.y = -620;
    }
    if (!does.down("jump") && hero.vel.y < -240) hero.vel.y = -240;     // a short press is a small jump
    hero.vel.y = min(hero.vel.y + 1800 * dt, 640);
    hero.move(land, dt);
    ground.update(hero.ground, dt);
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        does.event(ev);
    }
    set_color(30, 34, 52, 255);
    clear();
    physics2d.Tiles t = land.tiles;
    set_color(110, 130, 180, 255);
    for (int y = 0; y < t.h; y++) for (int x = 0; x < t.w; x++) {
        if (t.solid(x, y) == .Full) fill_rect(x * 32, y * 32, 32, 32);
        if (t.solid(x, y) == .OneWay) fill_rect(x * 32, y * 32, 32, 8);
    }
    vec2.Vec2 at = vec2.lerp(was, hero.box.center(), tick_alpha());     // smooth between two ticks
    set_color(255, 200, 80, 255);
    fill_rect(at.x - 10, at.y - 14, 20, 28);
    present();
    return true;
}
```

- Call `update` once in every `tick`, or once in every `frame` if you have no ticks, but not in both. `pressed` is true until the next one.
- `take("jump", 0.12)` also says yes to a press of up to 0.12 seconds ago, so a jump that is pressed just before landing isn't lost. It says so once.
- `grace(0.1)` goes on saying that the hero stands for a moment after the edge. Without the two, players say that the game ignores them.
- Add gravity even while the hero stands: that is how `move` finds the ground.

## Things for the player to press

`label` names a key or button of an action: the gamepad's if that was used last.

```c
import "std:actions";
import "sdl:gamepad";

void main() {
    actions.Map does = actions.map_of();
    does.keys("open", [.E, .Return]);
    does.button("open", .West);
    print(does.label("open"), "opens the door");        // E opens the door
    does.clear("open");                                 // other keys, from a menu
    does.keys("open", [.F]);
    print(does.label("open"), "opens the door");        // F opens the door
}
```

- A stick or trigger that should act as a button is a `push`: `does.push("crouch", .LeftY)`, and `does.push("look_up", .LeftY, -1)` for the other way.
- Two players: `actions.map_of(1)` listens to the second gamepad.
- The names are looked up as you use them. One that was never bound stops the script with "no action is called ...".

A `Map` asks four functions what is held down: `key`, `mouse`, `held_button` and `stick_at`. Replace them to play back a recording, to let the computer play, or for a test:

```c
import "std:actions";

test "space jumps" {
    actions.Map does = actions.map_of();
    does.keys("jump", [.Space]);
    does.key = fn(Key k) -> bool { return k == .Space; };
    does.update(1.0 / 60);
    assert(does.pressed("jump"));
}
```

## Levels from text

`tiles` reads one character for each tile. `#` is solid and `=` only from above; name others if you like. All characters stay in `cell`, so coins, spikes and starting places can be in the same text.

```c
import "std:physics2d";
import "std:vec2";

void main() {
    physics2d.Tiles t = physics2d.tiles([
        "P  oo  B ",
        "####^^###",
    ], 16, "#B", "=");                                  // B is solid too

    vec2.Vec2 start = vec2.zero();
    for (int y = 0; y < t.h; y++) for (int x = 0; x < t.w; x++) {
        if (t.cell(x, y) == 'P') start = t.box_of(x, y).center();
    }
    print("starts at", start.str());

    physics2d.Box hero = physics2d.around(vec2.of(72, 18), 10, 14);
    print("on the spikes:", t.touches(hero, '^'));

    physics2d.Hit h = t.ray(start, vec2.of(400, 0));    // a shot to the right
    if (h.hit && t.cell(h.tile_x, h.tile_y) == 'B') t.set(h.tile_x, h.tile_y, 0, .Empty);
    print("B is gone:", t.solid(7, 0) == .Empty);
}
```

Left and right of the map are walls, and above and below it is open. `t.beside = .Empty` opens the sides too.

## Platforms that move

A `Block` is solid like a tile, but may be anywhere and go anywhere. Move all of them with `go`, then the bodies: who stands on one goes along, and who is in its way is pushed.

```c
import "std:physics2d";

void main() {
    physics2d.World land = physics2d.world();           // no tiles
    physics2d.Block lift = physics2d.Block{.box = physics2d.box(0, 100, 48, 8), .one_way = true};
    land.blocks.push(lift);
    physics2d.Body hero = physics2d.body(10, 86, 10, 14);

    float dt = 1.0 / 60;
    for (int i = 0; i < 120; i++) {
        lift.go(lift.box.x + 1, 100 - 40 * sin(i * 0.05));
        hero.vel.y += 900 * dt;
        hero.move(land, dt);
    }
    print("still on it:", hero.on == lift, hero.box.x);
}
```

`hero.crushed` says that a block pushed it against something. `hero.drop = true` lets it fall through whatever is only solid from above.

## Shots, enemies and crowds

A shot is a ray for the way it goes in one tick, so it hits however fast it is. Ask the tiles first, then who is nearer:

```c
import "std:physics2d";
import "std:vec2";

void main() {
    physics2d.Tiles walls = physics2d.tiles(["       #", "       #"], 16);
    physics2d.Box[] enemies = [physics2d.box(60, 4, 12, 12), physics2d.box(90, 4, 12, 12)];
    vec2.Vec2 from = vec2.of(8, 10);
    vec2.Vec2 way = vec2.of(300, 0);

    physics2d.Hit wall = walls.ray(from, way);
    float t = wall.hit ? wall.t : 1.0;
    int got = -1;
    for (int i = 0; i < enemies.len; i++) {
        physics2d.Hit h = physics2d.ray_box(from, way, enemies[i]);
        if (h.hit && h.t <= t) { t = h.t; got = i; }
    }
    print("hit enemy", got, "at", from.along(way, t).str());
    print("one sees the other:", walls.sees(from, enemies[1].center()));
}
```

With hundreds of things, asking each about each takes too long. A `Grid` only looks at neighbours. Fill it anew in every tick:

```c
import "std:physics2d";

void main() {
    physics2d.Grid near = physics2d.grid(32);           // about twice as wide as most things
    physics2d.Box[] all = [];
    for (int i = 0; i < 500; i++) all.push(physics2d.box(rand() * 2000, rand() * 2000, 16, 16));

    near.clear();
    for (physics2d.Box b : all) near.add(b);            // numbers 0, 1, 2 ...
    print("touch each other:", near.pairs().len);
    print("in the blast:", near.at(physics2d.box(900, 900, 200, 200)).len);
}
```

## Seen from above

Without gravity, a `Body` slides along walls in both directions, and `direction` gives a way that is no faster askew: `vec2.Vec2 way = does.direction("x", "y"); hero.vel = way.scale(120);`

Round things get round corners more easily. `roll` moves a circle, and with `bounce` it is a ball:

```c
import "std:physics2d";
import "std:vec2";

void main() {
    physics2d.World room = physics2d.world(physics2d.tiles([
        "##########",
        "#        #",
        "#   ##   #",
        "#        #",
        "##########",
    ], 16));
    physics2d.Circle ball = physics2d.Circle{30, 30, 5};
    vec2.Vec2 vel = vec2.of(150, 90);
    int hits = 0;
    for (int i = 0; i < 300; i++) {
        physics2d.Rolled r = physics2d.roll(room, ball, vel, 1.0 / 60, 1);      // 0 slides, 1 bounces
        ball = r.circle;
        vel = r.vel;
        if (r.hit) hits++;
    }
    print("it bounced", hits, "times and is as fast as before:", vel.length());
}
```
