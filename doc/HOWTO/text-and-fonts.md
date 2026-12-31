# HOWTO — Text and Fonts

A font draws text, measures it and breaks it into lines. There are three places to get one from, and all three have the same methods, so one can take the place of another:

| Font | For |
|---|---|
| `builtin_font()` | a quick label. 8 by 8 pixels a letter, ASCII only, nothing to load |
| `font.face(20)` | games and tools that ship no font file: letters made by code, in any size, weight and style |
| `try load_font("font.ttf", 20)` | your own TTF or OTF file, for every language |

```c
import "std:art/font";

Event ev = {};
font.Font small;                                    // any of the three
font.Font title;

bool! init() {
    try window_open("Text", 640, 480);
    small = load_font("font.ttf", 20) catch null;
    if (small == null) small = font.face(20);       // without the file: letters made by code
    title = font.face(48, font.serif());
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(30, 34, 48, 255);
    clear();
    float middle = window_width() / 2;
    title.center("Hello, Loki!", middle, 40, 0xffe27a);
    small.right("Score 1250", window_width() - 20, 10);
    string story = "A long text that goes on in the next line when it gets too wide for its room.";
    small.draw(small.wrap(story, 300), 20, 140, 0xd0d8f0);
    small.draw("fades", 20, 300, 0xffffff, 0.5);    // half see-through
    small.draw("BIG", 20, 340, 0xffffff, 1, 2);     // twice as large, for a moment
    present();
    return true;
}
```

- `x`, `y` is the top left of the line. `center` takes the middle of the line, and `right` its right end.
- A line is `line_height()` high, with the letters in the middle of it. The next one goes at `y + line_height()`. `\n` starts a new line by itself.
- `width(s)` and `height(s)` say how much room a text takes. To put it in the middle of a box: `f.center(s, box.x + box.w / 2, box.y + (box.h - f.height(s)) / 2)`.
- The colour is `0xRRGGBB` and goes with each call. The colour of `set_color` is for shapes.
- Make a font once, in `init`, not in every frame.

The calls are in [API — `std:art/font`](../API/std/core.md#stdartfont) and [API — `loki/sdl3`](../API/sdl/sdl3.md#fonts).

## Letters Made by Code

`std:art/font` makes its letters out of strokes, sharp at the size you ask for. It knows the letters of Western Europe. `examples/2d/fonts` lets you try everything below.

| Look | |
|---|---|
| `font.rounded()` | the normal one, also called `font.look()`: round corners, lines as thick everywhere |
| `font.sans()` | plain and a little squarer, for interfaces |
| `font.serif()` | thin and thick strokes, and feet: for titles and stories |
| `font.mono()` | every letter as wide as the next, for tables and code. It has the lines to draw boxes with |

Change any of them with `with`:

```c
import "std:art/font";

Event ev = {};
font.Face title;

bool! init() {
    try window_open("Letters", 960, 540);
    title = font.face(80, font.look() with { weight = 0.15, outline = 4, outline_color = 0x203468, shadow = 5 }, "Überfall!");
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(52, 62, 88, 255);
    clear();
    title.center("Überfall!", window_width() / 2, 60, 0xffe27a, 0.6 + 0.4 * sin(time() * 4));
    present();
    return true;
}
```

- For a large title, name the letters it needs, as above: all of them at 80 pixels with an outline take more than half a second, these few hundredths of one.
- An outline makes text readable on any background. On a plain one it only makes small letters heavier.
- `scale`, the last argument of `draw`, is for letters that jump for a moment: `small.draw(s, x, y, 0xffffff, 1, spring.value)`. For another size, make another face.
- A `font.Face` is a `font.Font` with more: `capital` is how high a capital is, and `above` how far below the top of the line it starts.

## Where Else a Font Goes

Whatever draws text takes any of the three:

- the menus of [`std:game/scene`](../API/std/core.md#stdgamescene): `scene.menu(font.face(30))`
- the popups of [`std:2d/popups`](../API/std/2d.md#std2dpopups): `pops.face = small`
- the widgets of [`loki:ui`](../API/media/ui.md): `ui_sdl.renderer_2d(small, font.face(16, font.mono()))`

## Emoji and Other Scripts

`load_font` reads TTF and OTF files, after the window is open. Loki doesn't come with any. Few fonts have every character, so add a second one for what the first lacks:

```c
Font ui;

void! load_fonts() {
    ui = try load_font("main.ttf", 24);
    add_fallback_font(ui, try load_font("emoji.ttf", 24));
    // ui.draw("Hello 🚀", 10, 10) now works
}
```

`text_width` is something else: it counts the cells of a terminal, not pixels.
