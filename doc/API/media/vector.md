# API — `loki:vector`

Drawings of shapes that stay sharp at any size: paths with curves and holes, lines with joins and dashes, gradients, texts and pictures. They live in a tree that you go on changing, and that knows what is under the mouse. Built into every VM; it draws into a [`texture.Image`](texture.md) and needs no window. Source of truth: [`loki/vector.loki`](../../../loki/vector.loki).

How to use it: [HOWTO — vector drawings](../../HOWTO/vector-drawings.md).

```c
import "loki:vector";

vector.Scene s = vector.scene(400, 300, 0xffffff);
vector.Node sun = s.root.circle(80, 60, 30);
sun.fill = 0xffcc00;
texture.Image i = s.image(800, 600);    // twice as large, and as sharp
vector.Node hit = s.pick(85, 62);       // sun
```

`x` goes to the right and `y` down. Angles are in degrees, clockwise. Colours are `0xRRGGBB`, or `vector.NONE`.

## `vector.Scene`

| Member | Notes |
|---|---|
| `Scene scene(float w, float h, int background = NONE)` | makes one. `0, 0` to `w, h` is what shows |
| `Node root` | the group that everything is in |
| `int background` | `NONE`: see-through |
| `texture.Image image(int wide, int high)` | the scene as large as it fits, in the middle. The same `Image` again as long as nothing has changed, so compare it with the last one before you make a texture |
| `texture.Image draw_with(int wide, int high, Matrix view)` | with your own way from the scene to the pixels, to zoom into a part |
| `Matrix fit(float wide, float high)` | the way that `image` uses. Its `inverse()` turns the mouse into a place in the scene |
| `Node pick(float x, float y, float slack = 0)` | the top node there, or null. `slack`: how far beside a line still counts |
| `Node find(string id)` | the first with this `id`, or null |

## `vector.Node`

Made by the group it goes into. The last one is on top. All fields can be changed at any time.

| Method | Notes |
|---|---|
| `Node group(float x = 0, float y = 0)` | holds others, and moves, turns, fades and clips them as one |
| `Node rect(float x, float y, float w, float h, float round = 0)` | `x, y` is its top left |
| `Node circle(float x, float y, float radius)`, `ellipse(float x, float y, float w, float h)` | `x, y` is the middle. Both have `w` and `h` |
| `Node path(string d)` | the text of a path in SVG. A wrong one ends the program; for text from outside use `read` |
| `Node shape_of(Path p)` | a `Path` |
| `Node line(float x1, float y1, float x2, float y2, float width = 1, int color = 0)` | |
| `Node polyline(float[] points, float width = 1, int color = 0)`, `polygon(float[] points)` | through `x, y, x, y, ...` |
| `Node text(string words, float x, float y, float size, Letters letters, Align align = .Left)` | `font.letters()` of [`std:art/font`](../std/art.md#stdartfont) makes the letters. `x, y` is the top of the first line, at its left, middle or right end. `fill` is its colour |
| `Node image(texture.Image i, float x, float y, float w = 0, float h = 0)` | a rect that shows a picture |
| `Node add(Node n)` | moves a node into this group, on top |
| `void remove()`, `to_front()`, `to_back()`, `int place()` | in its group |
| `Iter<Node> all()` | this one and all below it, back to front |
| `Node find(string id)` | |
| `Box bounds()` | the box around what it paints, in the scene. Doesn't mind clips |
| `Point to_scene(float x, float y)`, `from_scene(float x, float y)` | between its own places and those of the scene |
| `Matrix local()`, `world()` | the way to its group, and to the scene |

| Field | Notes |
|---|---|
| `x`, `y`, `angle`, `scale_x`, `scale_y` | where it is in its group. It turns and grows around `x, y`. `set_scale(k)` sets both. A path begins at `0, 0`: its numbers are its own |
| `Matrix matrix` | for anything else, such as `vector.skewed(20)`. Goes before the others |
| `w`, `h`, `round`, `Path shape`, `words`, `size`, `align`, `letters` | what it is, depending on its `kind` |
| `id`, `parent`, `children` | |
| `bool hidden`, `bool ignored` | not there at all; there, but not for `pick` |
| `float opacity` | of all of it as one: nothing shines through from behind another part |
| `Path clip` | only what is inside of it shows, and can be picked |
| `int fill`, `float fill_alpha`, `Gradient fill_gradient` | black at first. The gradient goes before the colour |
| `texture.Image picture`, `Box part` | stretched over the shape, any shape. `part` is a piece of it, in its pixels |
| `bool even_odd` | what is inside twice is outside: holes |
| `int stroke`, `float stroke_alpha`, `Gradient stroke_gradient`, `float width` | the line around it. `NONE` at first |
| `Cap cap`, `Join join`, `float miter` | ends: `.Butt`, `.Round`, `.Square`. Corners: `.Miter`, `.Round`, `.Bevel` |
| `float[] dash`, `float dash_offset` | a line, a gap, a line... |

## `vector.Path`

`vector.Path{}.move(0, 0).line(50, 0).curve(80, 0, 80, 40, 50, 40).close()`: each method gives the path back.

| Method | Notes |
|---|---|
| `move(x, y)`, `line(x, y)`, `close()` | |
| `quad(cx, cy, x, y)` | a curve to `x, y` that is pulled to `cx, cy` |
| `curve(ax, ay, bx, by, x, y)` | a Bézier curve: leaves towards `a`, comes from `b` |
| `arc(rx, ry, x, y, large = false, clockwise = true, angle = 0)` | a piece of an ellipse, as in SVG |
| `rect(x, y, w, h, round = 0)`, `ellipse(cx, cy, rx, ry)`, `circle(cx, cy, radius)` | whole shapes, beside what is there already |
| `lines(float[] points, bool closed = false)` | |

`Path! read(string d)` makes one of the text of a path in SVG, with all its commands. The error says where: `path: a number should be at 8`.

## Gradients and Matrices

| Function | Notes |
|---|---|
| `Gradient linear(int[] colors, x1 = 0, y1 = 0, x2 = 0, y2 = 1)` | top to bottom. `0, 0` is the top left of the shape and `1, 1` its bottom right |
| `Gradient radial(int[] colors, x = 0.5, y = 0.5, radius = 0.5)` | from the middle to the edge |
| `Matrix identity()`, `moved(x, y)`, `scaled(x, y)`, `rotated(degrees)`, `skewed(x, y = 0)` | `a.mul(b)` does `b` first. `apply(x, y)` gives a `Point`, `inverse()` the way back |

A `Gradient` has more fields: `places` and `alphas` for each colour, `spread` (`.Pad`, `.Reflect`, `.Repeat`), `absolute` for numbers in the units of the node, and a `matrix`.

## SVG

```c
vector.Scene s = try vector.load_svg(try app.assets.read_text("map.svg"), font.letters());
s.find("france").fill = 0xff8040;
```

| Signature | Notes |
|---|---|
| `Scene! load_svg(string text, Letters letters = null)` | the drawing as a tree, with the `id`s of the file. `letters` draw its texts; without them they are left out |
| `string[] skipped` of `Scene` | what the file has, but this can't do |
| `int color(string s)` | `"#fa0"`, `"rgb(255, 170, 0)"`, `"hsl(40, 100%, 50%)"` or `"orange"` as `0xRRGGBB`, or `NONE` |

It knows groups, all shapes and paths, `<use>`, `<symbol>`, transforms, linear and radial gradients, `<clipPath>`, `<text>` with `<tspan>`, units, and looks from attributes, `style="..."` and `<style>` with plain selectors (`path`, `.a`, `#b`, `path.a`). A broken path is left out, and listed too.

Not there: filters, masks, patterns, markers, pictures inside, text on a path, the fonts of the file, scripts and animation.

- A group or shape that is only moved has `x` and `y`. Any other transform is in `matrix`, and `x`, `y`, `angle` and the scale come on top of it.
- Nodes don't inherit: what a group hands down is worked out while reading. To recolour a group, go through `group.all()`.
- Errors are `.Invalid` and say where: `svg: line 2: </svg> doesn't fit to what is open`.

## `std:ui/vector_ui`

Shows a scene in a window or between the widgets of [`loki:ui`](ui.md), and says what the mouse does there. The wheel zooms at the mouse and dragging looks around. A module by itself, as it needs SDL3. Source of truth: [`std/ui/vector_ui.loki`](../../../std/ui/vector_ui.loki).

```c
import "std:ui/vector_ui";

vector_ui.View view = vector_ui.view(scene);
// in each frame:
while (poll_event(e)) view.feed(e);
view.show(0, 0, window_width(), window_height());
if (view.clicked != null) print(view.clicked.id);
```

The mouse finds the nearest node with an `id`, going up from the shape under it, or else that shape. So give an `id` to the group of a house, and its door is the house.

| `View` | Notes |
|---|---|
| `void feed(Event e)`, `show(float x, float y, float w, float h)` | in a plain window: the wheel, and one frame of it. The window's drawing calls go on as usual |
| `ui.Rect widget(ui.Context ctx, float height = 240, bool border = true)` | instead of both, between other widgets: as wide as the row |
| `Node hovered`, `held` | under the mouse; what it went down on, while it is down |
| `Node clicked`, `moved`, `dropped` | for one frame: let go without dragging; dragged a bit; let go after dragging |
| `Point mouse` | where it is in the scene |
| `bool can_zoom`, `can_pan`, `can_move` | on, on and off. With `can_move`, dragging a thing moves it |
| `float slack` | how many pixels beside a line still count (3) |
| `float zoom`, `x`, `y`, `least`, `most` | 1 shows all of it; the place in the middle; limits of the zoom (0.5 to 40) |
| `void reset()`, `look_at(Box b)` | everything; only a part, such as `node.bounds()` |
| `void free()` | gives its texture back |

A new texture is only made after a change.

## Speed

The tiger of Ghostscript, 480 shapes, took 6 ms to read and 18 ms to draw at 700 × 700. A picture is drawn by the processor, all of it again when something has changed. At 1280 × 720 that took about 10 ms with 300 circles of 80 pixels, and 6 ms with ten of 600; a drawing that hasn't changed took about 1 ms or less. So diagrams, maps and panels can move in every frame. For thousands of moving things use [sprites](../std/art.md#stdartsprites).
