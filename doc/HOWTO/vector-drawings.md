# HOWTO — Vector Drawings

For diagrams, maps, dials, logos and toys that should be sharp at every size, and whose parts can be moved and clicked, use [`loki:vector`](../API/media/vector.md). You make a tree of shapes once and change it later. For letters on a screen or sprites in a game, the drawing calls and [`std:art/sprites`](../API/std/art.md#stdartsprites) are quicker.

`examples/2d/vector/vector.loki` is a small landscape whose parts you can drag and turn.

## Draw It

```c
import "loki:vector";
import "std:art/font";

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

[`std:ui/vector_ui`](../API/media/vector.md#stduivector_ui) shows it, zooms with the wheel and looks around by dragging:

```c
import "std:ui/vector_ui";

vector_ui.View view = vector_ui.view(s);

bool frame(float dt) {
    Event e = {};
    while (poll_event(e)) {
        if (e.type == .Quit) return false;
        view.feed(e);
    }
    view.show(0, 0, window_width(), window_height());
    present();
    return true;
}
```

Change what you like in the tree at any time: it is drawn again only if something is different. Between the widgets of `loki:ui`, write `view.widget(ctx, 300)` instead of `feed` and `show`.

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

Give an `id` to each thing, such as the group that a house is made of. The view then tells what happens to it:

```c
house.id = "house";
view.can_move = true;       // dragging a thing moves it

if (view.clicked != null) print("clicked", view.clicked.id);
if (view.dropped != null) save_places();
```

- `hovered` is what the mouse is on. To let it glow, change it, and change back the one before.
- Set `ignored` for backgrounds and texts that shouldn't be in the way.
- Without a view, `s.pick(x, y)` finds the shape at a place of the scene.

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

## From an SVG File

Draw it in Inkscape or another editor, give names to the parts there, and make them move here:

```c
vector.Scene s = try vector.load_svg(try app.assets.read_text("mill.svg"), font.letters());
if (s.skipped.len > 0) print("left out:", s.skipped);
vector.Node sails = s.find("sails");
...
sails.angle += 40 * dt;
```

It turns around the `0, 0` of its group, so put what turns into `<g id="sails" transform="translate(100 60)">` and draw it around zero. `examples/2d/svg/svg.loki` does this, and shows any file that you drop on it.
