# HOWTO — Sprites without Image Files

`std:art/sprites` makes pixel art in three ways: from rows of text, drawn by code, and made up from a seed. All of them can be shaded, outlined and recoloured. The calls are in [API — `std:art/sprites`](../API/std/core.md#stdartsprites).

`examples/2d/sprites/sprites.loki` shows hundreds of them. Point at one, and it shows the call that makes it. `apps/platformer` has its hero as text and everything else from seeds.

## On the Screen

A `Sprite` knows nothing of windows. `image()` makes a picture of it, and `sdl:textures` a texture of that.

```c
import "std:art/sprites";
import "sdl:textures";

Event ev = {};
Texture foe;
int seed = 1;

bool! init() {
    try window_open("A monster", 640, 480);
    try meet();
    return true;
}

bool! meet() {
    if (foe != null) free_texture(foe);
    foe = try textures.of(sprites.monster(seed, 16).image());
    smooth_texture(foe, false);                         // crisp when it is drawn larger
    return true;
}

bool! frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Space) { seed++; try meet(); }
    }
    set_color(74, 88, 104, 255);
    clear();
    draw_texture(foe, 192, 112, 256, 256);              // 16 pixels, each 16 times as large
    builtin_font().draw("Space: another one", 20, 20);
    present();
    return true;
}
```

Draw them at a whole number of times their size, or some pixels come out wider than others.

## From Text

Each character is a cell. `0` to `9` and `a` to `f` are the 16 colours of PICO-8, and everything else is clear.

```c
import "std:art/sprites";

void main() {
    sprites.Sprite heart = sprites.text([
        ".88.88.",
        "8788888",
        "8888888",
        ".88888.",
        "..888..",
        "...8...",
    ]);
    sprites.Sprite ready = heart.shaded().outlined();
    print(ready.w, "x", ready.h);                       // the outline makes it 2 larger
    for (string row : heart.dyed(0.5).rows()) print(row);

    // colours of your own: 0, 1, 2 ...
    sprites.Sprite flag = sprites.text(["0011", "0011", "2...", "2..."], [0xd03030, 0xf0f0f0, 0x705030]);
    print(flag.color_at(0, 0) == 0xd03030);
}
```

| Characters | PICO-8 | | |
|---|---|---|---|
| `0` black | `1` dark blue | `2` dark purple | `3` dark green |
| `4` brown | `5` dark grey | `6` light grey | `7` white |
| `8` red | `9` orange | `a` yellow | `b` green |
| `c` blue | `d` lavender | `e` pink | `f` peach |

- For a hero that walks, keep the upper half once and join it with different legs: `LEGS` in `apps/platformer/platformer.loki`.
- `sprites.SWEETIE` and `sprites.POCKET` are other palettes, for the second argument.

## Made Up from a Seed

The same number always gives the same picture, on every system. So a save file only needs the number.

```c
import "std:art/sprites";

void main() {
    sprites.Sprite any = sprites.monster(42);                   // of any kind, 16 x 16
    sprites.Sprite bat = sprites.monster_of(.Flyer, 7, 24);     // Blob, Walker, Flyer, Crawler, Ghost
    sprites.Sprite ship = sprites.ship(3, 24).turned();         // its nose is up; turned, it is on the right
    sprites.Sprite key = sprites.item(.Key, 2);                 // Sword, Potion, Gem, Chest, Mushroom ...
    print(any.w, bat.w, ship.w, key.w);
}
```

- Let `examples/2d/sprites` help you choose: try many, and write down the numbers you like.
- They are square, and the size is with the outline. 12 to 32 suits them; below 10 the faces get lost.
- Sprites for one level look like a family with the same palette: `.limited(sprites.SWEETIE)`.

## Variations

What changes a whole sprite returns a new one, so one drawing gives many:

```c
import "std:art/sprites";

void main() {
    sprites.Sprite foe = sprites.monster(12);
    sprites.Sprite blue_team = foe.dyed(0.6);                   // turns all hues
    sprites.Sprite hit = foe.silhouette();                      // white, for a moment after a hit
    sprites.Sprite left = foe.flipped();
    sprites.Sprite dead = foe.upended().limited([0x404048, 0x707078, 0xa0a0a8]);
    print(sprites.sheet([foe, blue_team, hit, left, dead]).parts.len);
}
```

`shaded()` puts light on what faces up and to the left. Do it before `outlined()`, or the line is shaded instead of the edge. Colours in `flat` are left alone: eyes, windows, lamps.

## Drawn by Code

```c
import "std:art/sprites";

void main() {
    sprites.Sprite s = sprites.blank(16, 16);
    s.ellipse(7.5, 10, 6, 5, 0x4cae4c);                 // 7.5 is the middle of 16
    s.triangle(1, 6, 7, 8, 2, 0, 0x4cae4c);             // an ear, on the left
    s.dot(5, 9, 0xffffff);
    s.mirror();                                         // and all of it on the right too
    s.line(5, 13, 10, 13, 0x203020);
    s.flat = [0xffffff, 0x203020];
    for (string row : s.shaded().outlined().rows()) print(row);
}
```

`dot` and the shapes draw anywhere, `over` only on top of what is there, and the colour `sprites.CLEAR` rubs out.

## Many of Them

Put all sprites of a game in one `sheet`, and draw parts of its texture. That is faster than a texture for each, and there is only one to free.

```c
import "std:art/sprites";
import "sdl:textures";

Event ev = {};
sprites.Sheet sheet;
Texture tex;
float clock;

bool! init() {
    try window_open("A crowd", 960, 540);
    sprites.Sprite[] all = [];
    for (int i = 0; i < 40; i++) all.push(sprites.monster(i));
    sheet = sprites.sheet(all);
    tex = try textures.of(sheet.image);
    smooth_texture(tex, false);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    clock += dt;
    set_color(40, 46, 60, 255);
    clear();
    for (int i, sprites.Part p : sheet.parts) {
        float hop = abs(sin(clock * 4 + i)) * 12;
        draw_texture_ex(tex, p.x, p.y, p.w, p.h, 40 + i % 10 * 90, 40 + i / 10 * 120 - hop, p.w * 4, p.h * 4, 0, i % 2 == 1);
    }
    present();
    return true;
}
```

Making one takes about a millisecond. Do it when a level loads, not in every frame.

In a 3D game, `g3d.billboard` stands them up in the world: [monsters that look at you](dungeons-in-3d.md#monsters-that-look-at-you).
