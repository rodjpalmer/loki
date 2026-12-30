# HOWTO — Vector Drawings

For diagrams, maps, dials, logos and toys that should be sharp at every size, and whose parts can be moved and clicked, use [`loki:vector`](../API/media/vector.md). You make a tree of shapes once and change it later. For letters on a screen or sprites in a game, the drawing calls and [`std:sprites`](../API/std/core.md) are quicker.

`examples/2d/vector/vector.loki` is a small landscape whose parts you can drag and turn.

## Draw It

```c
import "loki:vector";
import "std:font";

vector.Scene s = vector.scene(200, 120, 0xffffff);

vector.Node box = s.root.rect(20, 20, 70, 40, 6);
box.fill = 0xd0e4ff;
box.stroke = 0x305080;
box.width = 2;

vector.Node arrow = s.root.path("M90 40 H140 m-8 -5 l8 5 l-8 5");
arrow.fill = vector.NONE;
arrow.stroke = 0x305080;
arrow.width = 2;

s.root.text("Start", 55, 30, 14, font.letters(), .Middle);
```

The numbers are your own, not pixels: this drawing is 200 wide, in a window of any size.

## Show It in a Window

```c
import "sdl:textures";

texture.Image now = s.image(window_width(), window_height());
if (now != last) {                          // something has changed
    if (shown != null) free_texture(shown);
    shown = try textures.of(now);
    last = now;
}
draw_texture(shown, 0, 0, window_width(), window_height());
```

`image` works out by itself whether anything is different, so change what you like and call it in every frame.

## Put Things Together

A group is a small drawing of its own, with its own `0, 0`:

```c
vector.Node dial = s.root.group(150, 80);
dial.circle(0, 0, 25).fill = 0xf0f0f0;
vector.Node needle = dial.line(0, 0, 0, -20, 2, 0xc03030);

needle.angle = 45;      // turns around the middle of the dial
dial.opacity = 0.5;     // fades all of it as one
dial.set_scale(1.5);
```

Put what turns at the `0, 0` it should turn around: a path around its own zero, moved with `x` and `y`.

## Find What Is under the Mouse

```c
vector.Point at = s.fit(window_width(), window_height()).inverse().apply(mouse_x(), mouse_y());
vector.Node n = s.pick(at.x, at.y, 2);
if (n != null) n.fill = 0xffe080;
```

- `pick` gives the smallest part. To get the group that it is in, go up with `n.parent`.
- Set `ignored` for backgrounds and texts that shouldn't be in the way.
- The last number helps to hit thin lines.

## Holes, Clips and Pictures

```c
vector.Node ring = s.root.shape_of(vector.Path{}.circle(0, 0, 20).circle(0, 0, 12));
ring.even_odd = true;                               // the inner one is a hole

vector.Node face = s.root.circle(60, 60, 30);
face.picture = photo;                               // a round picture

dial.clip = vector.Path{}.rect(0, 0, 100, 100, 8);   // nothing sticks out of this
```

## Without a Window

A scene gives a `texture.Image`, so it also works in tools and tests, and as a texture in 3D: `g3d.textured(try textures.of(s.image(512, 512)))`.
