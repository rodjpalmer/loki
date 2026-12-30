# HOWTO — Text and Fonts

There are three ways to draw text: a built-in font for quick output, letters made by code for games that ship no files, and your own font files for every language. The calls are in [API — `loki/sdl3`](../API/sdl/sdl3.md) and [API — `std:font`](../API/std/core.md#stdfont).

## The Built-in Font

`draw_text` needs no setup. Its characters are 8 by 8 pixels, and it only knows ASCII: no accents, no emoji.

```c
Event ev = {};

bool! init() { try window_open("Text", 640, 480); return true; }

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    draw_text("Hello Loki!", 10, 10);

    set_scale(3, 3);                                // larger: 24 pixels
    draw_text("BIG", 10, 20);                       // at 30, 60
    set_scale(1, 1);
    present();
    return true;
}
```

## A Font Without a File

`std:font` makes its letters out of strokes, sharp at the size you ask for. You choose how thick, wide, round and slanted they are, and whether they have an outline and a shadow. It knows the letters of Western Europe. `examples/fonts` lets you try the settings.

```c
import "std:font";

Event ev = {};
font.Face small;
font.Face title;
int score = 1250;

bool! init() {
    try window_open("Letters", 960, 540);
    small = font.face(20);
    title = font.face(80, font.look() with { weight = 0.15, outline = 4, outline_color = 0x203468, shadow = 5 }, "Überfall!");
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(52, 62, 88, 255);
    clear();
    float middle = window_width() / 2;
    title.center("Überfall!", middle, 60, 0xffe27a);
    small.right(format("Score {}", score), window_width() - 20, 20);
    string story = "Räuber haben den großen Kuchen gestohlen. Hol ihn zurück, bevor sie ihn essen.";
    small.draw(small.wrap(story, 400), middle - 200, 200, 0xd0d8f0);
    small.center("Press any key", middle, 440, 0x90f0b0, 0.5 + 0.5 * sin(time() * 4));
    present();
    return true;
}
```

- Make each face once, in `init`. For a large title, name the letters it needs, as above: all of them at 80 pixels with an outline take more than half a second, these few hundredths of one.
- `x`, `y` is the top left of the first capital. `f.line` is the way to the next line.
- An outline makes text readable on any background. On a plain one it only makes small letters heavier.
- `scale`, the last argument, is for letters that jump for a moment: `small.draw(s, x, y, 0xffffff, 1, spring.value)`. For another size, make another face.
- The popups of [`std:2d/popups`](../API/std/2d.md#std2dpopups) take one too: `pops.face = small`.

For tables, code and anything in columns, `font.face(20, font.mono())` has letters that are all as wide, and the lines to draw boxes with.

## Your Own Font

`load_font` reads TTF and OTF files, and returns an error if it can't. Loki doesn't come with any fonts. Load after opening the window.

```c
Event ev = {};
Font ui;

bool! init() {
    try window_open("Fonts", 640, 480);
    ui = load_font("font.ttf", 24) catch (e) {
        print("no font:", e.message);
        return true;                                // carry on without: ui stays null
    };
    return true;
}

// Falls back to the built-in font when the file is missing.
void label(string s, float x, float y) {
    if (ui != null) draw_string(ui, s, x, y);
    else draw_text(s, x, y);
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    label("Hello, zoë!", 10, 10);
    if (ui != null) {
        draw_string_wrapped(ui, "A long text that continues on the next line when it gets too wide.", 10, 60, 300);
    }
    present();
    return true;
}
```

## Centring

`string_width` gives the width in pixels.

```c
void draw_centred(Font f, string s, float y) {
    draw_string(f, s, (window_width() - string_width(f, s)) / 2, y);
}
```

For the built-in font, the width is `char_count(s) * 8`. Don't use `text_width` here: it counts terminal cells.

## Emoji and Other Scripts

Few fonts have every character. Add a second font for the ones the first lacks:

```c
Font ui;

void! load_fonts() {
    ui = try load_font("main.ttf", 24);
    add_fallback_font(ui, try load_font("emoji.ttf", 24));
    // draw_string(ui, "Hello 🚀", 10, 10) now works
}
```
