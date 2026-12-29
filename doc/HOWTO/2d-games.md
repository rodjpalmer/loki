# HOWTO — 2D games

Three modules do the groundwork of a game seen from the side or from above. They are written in Loki, and none of them draws anything.

| | |
|---|---|
| [`std:actions`](../API/std/core.md#stdactions) | what the player wants, by name: "jump", whether it comes from a key, the mouse or a gamepad |
| [`std:2d/physics2d`](../API/std/2d.md#std2dphysics2d) | boxes, circles and maps of tiles: walking, falling, shots, who touches whom |
| [`std:2d/camera2d`](../API/std/2d.md#std2dcamera2d) | what part of the world is on the screen |

Pictures for them come from [`std:sprites`](sprites.md), and sounds from [`std:audio/sfx`](arcade-sounds.md). [`std:2d/particles2d`](#sparks-dust-and-smoke) adds sparks and smoke, and [`std:tween`](#hits-that-are-felt) makes hits felt. [`std:scene`](scenes-and-menus.md) has the title, the pause and their menus. [`std:procgen`](maps-from-a-seed.md) makes up whole levels, and with [`std:nav`](finding-the-way.md) monsters find their way in them. `examples/platformer` is a whole game with all of them: four levels, enemies, platforms that move. Its rules are in `play.loki`, which has no window, so its tests can play every level to its end. Its music, a tune for each level, is in `tunes.loki`: see [A Tune as Text](music-synth.md#a-tune-as-text).

## A hero that runs and jumps

```c
import "std:actions";
import "std:2d/physics2d";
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
import "std:2d/physics2d";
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
import "std:2d/physics2d";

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
import "std:2d/physics2d";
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
import "std:2d/physics2d";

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

## A Camera

A world is larger than the window. A `Camera` goes after the hero, and the `View` it makes for each frame turns places in the world into pixels. This is the least of it, with the mouse as the hero's aim:

```c
import "std:actions";
import "std:2d/camera2d";
import "std:2d/physics2d";
import "std:vec2";

Event ev = {};
actions.Map does;
camera2d.Camera cam;
vec2.Vec2 hero;
vec2.Vec2 was;

bool! init() {
    try window_open("Camera", 960, 540);
    does = actions.map_of();
    does.axis("x", [.A, .Left], [.D, .Right]);
    does.axis("y", [.W, .Up], [.S, .Down]);
    does.mouse_button("fire", 1);
    cam = camera2d.top_down(300);                       // 300 units from top to bottom
    cam.bounds = physics2d.box(0, 0, 1600, 1200);       // the world: nothing outside is shown
    hero = vec2.of(200, 200);
    was = hero;
    return true;
}

void tick() {
    float dt = 1.0 / 60;
    does.update(dt);
    was = hero;
    vec2.Vec2 vel = does.direction("x", "y").scale(160);
    hero = hero.along(vel, dt);
    if (does.pressed("fire")) cam.hit(0.6);
    cam.update(hero, vel, dt);
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        does.event(ev);
        if (ev.type == .MouseWheel) cam.zoom = clamp(cam.zoom + ev.y * 0.1, 0.5, 2);
    }
    camera2d.View v = cam.begin(window_width(), window_height(), tick_alpha());

    set_color(24, 28, 40, 255);
    clear();
    camera2d.View far = cam.layer(0.4);                 // stars that move less
    set_color(90, 100, 130, 255);
    for (int i = 0; i < 300; i++) {
        vec2.Vec2 p = far.to_screen(vec2.of(i * 137 % 1600, i * 211 % 1200));
        fill_rect(p.x, p.y, 2, 2);
    }
    set_color(70, 110, 90, 255);
    for (int y = 0; y < 12; y++) for (int x = 0; x < 16; x++) {
        physics2d.Box tile = physics2d.box(x * 100 + 40, y * 100 + 40, 20, 20);
        if (!v.sees(tile)) continue;
        physics2d.Box b = v.box(tile);
        fill_rect(b.x, b.y, b.w, b.h);
    }
    vec2.Vec2 at = vec2.lerp(was, hero, tick_alpha());
    vec2.Vec2 aim = v.to_world(vec2.of(mouse_x(), mouse_y()));
    vec2.Vec2 tip = v.to_screen(at.along(aim.sub(at).normalized(), 16));
    vec2.Vec2 on = v.to_screen(at);
    set_color(255, 200, 80, 255);
    fill_circle(on.x, on.y, 8 * v.scale);
    draw_line(on.x, on.y, tip.x, tip.y);
    present();
    return true;
}
```

- Call `update` where the hero moves. In `tick`, hand `tick_alpha()` to `begin`, and draw the hero between two ticks too, or it will tremble.
- After a jump to another place, call `cut`, or the camera flies there. For the next room, `cam.enter(room)` glides over.
- Two players, or a boss: `cam.fit(camera2d.around([a, b], 40)); cam.update(middle, vec2.zero(), dt);` zooms out as far as it must.
- Layers line up with the world where the camera is at `home`. Hills that stand on the ground want it at the bottom of the level: see `begin` and `draw_back` in `examples/platformer/platformer.loki`.
- The text and hearts of a game don't move with the world: draw them last, in pixels.

## Sparks, Dust and Smoke

`std:2d/particles2d` shows that something happened. `examples/particles` has all kinds side by side.

```c
import "std:2d/camera2d";
import "std:2d/particles2d";
import "std:2d/physics2d";
import "std:vec2";

Event ev = {};
camera2d.Camera cam;
camera2d.View v;
physics2d.Tiles land;
particles2d.Particles fx;
particles2d.Trail smoke;
particles2d.Effect petals;
float clock;

bool! init() {
    try window_open("Click", 960, 540);
    land = physics2d.tiles(["", "", "", "", "", "", "", "    ####          ", "", "##################"], 16);
    cam = camera2d.locked(160);
    cam.update(vec2.of(144, 80), vec2.zero(), 0);
    v = cam.begin(960, 540);

    fx = particles2d.particles();
    fx.land = land;                                     // debris bounces off it
    smoke = fx.effect(.Smoke).trail(40);
    petals = fx.add(particles2d.plain(.Square, 1, 4, 6, 2, [0xffb0d0, 0xe07098]) with { gravity = 12, drag = 0.5, sway = 18 });
    return true;
}

void tick() {
    float dt = 1.0 / 60;
    clock += dt;
    smoke.follow(vec2.of(144 + cos(clock) * 90, 60 + sin(clock * 2) * 30), dt);     // behind something that moves
    petals.fill(physics2d.box(0, 0, 288, 4), 6 * dt);                               // about 6 a second
    fx.update(dt);
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type != .MouseDown) continue;
        vec2.Vec2 at = v.to_world(vec2.of(ev.x, ev.y));
        fx.burst(.Explosion, at);
        fx.burst(.Debris, at, 2);                       // twice as many
    }
    v = cam.begin(window_width(), window_height(), tick_alpha());
    set_color(30, 34, 52, 255);
    clear();
    set_color(90, 110, 150, 255);
    for (int y = 0; y < land.h; y++) for (int x = 0; x < land.w; x++) if (land.solid(x, y) == .Full) {
        physics2d.Box b = v.box(land.box_of(x, y));
        fill_rect(b.x, b.y, b.w, b.h);
    }
    fx.draw(v, tick_alpha());
    present();
    return true;
}
```

- A shot that hits a wall: `fx.spray(.Sparks, hit.at, hit.normal)` with the `Hit` of a ray.
- What breaks takes the colour of what it was: `fx.tinted(.Debris, pos, 0x9090a0)`. For blood of another colour, `fx.effect(.Splat).paint([0xff8080, 0xc02c40])`.
- Each kind is drawn after those that were used before it. For some behind the hero and some in front, use two `Particles`.
- A thousand of them take about a millisecond for each frame.
- Particles, a sound and `cam.hit` belong together. In `examples/platformer` the rules only say what happened, and one function, `show`, does all three.

## Hits that are Felt

[`std:tween`](../API/std/core.md#stdtween) and [`std:2d/popups`](../API/std/2d.md#std2dpopups) have the small things that make a game feel good. Here a box is hit with each click: everything stands still for a moment, the box is white and flat and wobbles back, and a number rises from it. The third hit in a row is a hard one, with slow motion.

```c
import "std:2d/camera2d";
import "std:2d/physics2d";
import "std:2d/popups";
import "std:tween";
import "std:vec2";

Event ev = {};
camera2d.Camera cam;
tween.Clock time;
popups.Popups pops;
tween.Spring squash;                                    // 0, and below 0 flat
tween.Flash white;
tween.Tween title;
tween.Tween drift;
int hits;

bool! init() {
    try window_open("Hit it", 960, 540);
    cam = camera2d.locked(160);
    cam.update(vec2.of(142, 80), vec2.zero(), 0);
    time = tween.clock();
    pops = popups.popups();
    squash = tween.spring(0, 3, 0.7);                   // three swings a second, and it swings for a while
    white = tween.flash();
    title = tween.tween(-40, 30, 0.6, .BackOut, 0.3);   // comes in from above, after 0.3 seconds
    drift = tween.sway(100, 184, 2);                    // there and back
    return true;
}

void hit() {
    hits++;
    bool hard = hits % 3 == 0;
    squash.kick(hard ? -0.6 : -0.35);
    white.hit();
    cam.hit(hard ? 0.8 : 0.3);
    pops.add(hard ? "-12" : "-3", vec2.of(drift.value, 70), hard ? 0xffd040 : 0xff6060, hard ? 14 : 8);
    time.stop(hard ? 0.12 : 0.05);
    if (hard) time.slow(0.25, 0.6);
}

void tick() {
    float dt = time.pass(1.0 / 60);
    if (dt <= 0) return;                                // the game stands still
    drift.update(dt);
    cam.update(vec2.of(142, 80), vec2.zero(), dt);
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .MouseDown) hit();
    }
    title.update(dt); squash.update(dt); white.update(dt); pops.update(dt);     // these go on

    camera2d.View v = cam.begin(window_width(), window_height(), time.alpha(tick_alpha()));
    set_color(30, 34, 52, 255);
    clear();
    float tall = clamp(1 + squash.value, 0.4, 1.6);
    float wide = 1 / tall;                              // as much of it as before
    physics2d.Box b = v.box(physics2d.box(drift.value - 12 * wide, 110 - 24 * tall, 24 * wide, 24 * tall));
    if (white.on()) set_color(255, 255, 255, 255); else set_color(230, 120, 70, 255);
    fill_rect(b.x, b.y, b.w, b.h);
    pops.draw(v);
    set_color(255, 255, 255, 255);
    draw_text("Click to hit it", 420, title.value);
    present();
    return true;
}
```

- `Tween` takes a time and arrives; `Spring` has no time, and you can push it or move its target whenever you like. Use a tween for titles and menus, a spring for what the game pushes around.
- A stop of 0.03 to 0.12 seconds is enough. Longer ones feel like a stutter.
- Give the scaled `dt` of `time.pass` to everything in the game, particles too, and the real one to what is above it: popups, titles, springs of the display.
- Popups use the plain letters of `draw_text`, unless you give them others: `pops.face = font.face(28)`, from [`std:font`](text-and-fonts.md#a-font-without-a-file).
- Coins that come quickly add up in one number: `pops.tally("coins", 1, pos, 0xffe26e)`.
- For a sprite in white, put its `silhouette()` in the sheet too, and draw that one while the flash is `on()`.

## Seen from above

Without gravity, a `Body` slides along walls in both directions, and `direction` gives a way that is no faster askew: `vec2.Vec2 way = does.direction("x", "y"); hero.vel = way.scale(120);`

Round things get round corners more easily. `roll` moves a circle, and with `bounce` it is a ball:

```c
import "std:2d/physics2d";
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
