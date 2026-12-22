# HOWTO — Text and Fonts

There are two ways to draw text: a built-in font for quick output, and your own font files for everything else. Every call is in [API — `loki/sdl3`](../API/sdl3.md).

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
