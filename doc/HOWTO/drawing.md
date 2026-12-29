# HOWTO — Drawing

Set a colour, draw, and call `present()` to show the result. Every call is in [API — `loki/sdl3`](../API/sdl/sdl3.md). For the window and the loop around the drawing, see [HOWTO — window and the frame loop](window-and-loop.md).

Each example is a whole script.

## Shapes

Positions are in pixels, with `(0, 0)` at the top left and y going down.

```c
Event ev = {};

bool! init() { try window_open("Shapes", 800, 600); return true; }

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;

    set_color(0, 0, 0, 255);            // red, green, blue, alpha: 0 to 255
    clear();                            // fills the window with the current colour

    set_color(255, 0, 0, 255);
    fill_rect(10, 10, 100, 100);        // x, y, width, height

    set_color(0, 255, 0, 255);
    draw_rect(120, 10, 100, 100);       // only the outline

    set_color(0, 0, 255, 255);
    draw_line(10, 120, 220, 200);       // from, to
    draw_point(230, 10);

    present();
    return true;
}
```

`clear` uses the current colour too, so set one before it.

## Transparency

An alpha below 255 lets what's behind show through. `set_blend` changes how colours combine:

- `.Alpha`: normal transparency, and the one you start with
- `.None`: ignores alpha
- `.Add`: brightens, for glows and light
- `.Multiply`: darkens, for shadows

```c
void draw_glow(float x, float y) {
    set_blend(.Add);
    set_color(255, 120, 0, 128);
    fill_rect(x, y, 100, 100);
    set_blend(.Alpha);                  // back to normal
}
```

## Scaling

`set_scale` multiplies every position and size after it, until you change it.

```c
void draw_big() {
    set_scale(2, 2);
    draw_rect(10, 10, 50, 50);          // appears at 20, 20 and is 100 wide
    set_scale(1, 1);
}
```

## Images

Load an image once, in `init`. `load_texture` reads PNG, JPG, BMP and others, and returns an error if it can't.

```c
Event ev = {};
Texture player;

bool! init() {
    try window_open("Images", 800, 600);
    player = load_texture("player.png") catch (e) {
        print("no image:", e.message);
        return true;                    // carry on without: player stays null
    };
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(40, 40, 60, 255);
    clear();

    if (player != null) {
        // all of it, in a box
        draw_texture(player, 100, 100, 64, 64);

        // part of it: source x, y, w, h; then the box; then degrees, and mirrored or not
        draw_texture_ex(player, 0, 0, 32, 32, 200, 100, 64, 64, 45, false);
    }
    present();
    return true;
}
```

Enlarged images have crisp pixels. Call `smooth_texture(player, true)` to blur them instead. `tint_texture(player, 255, 100, 100, 255)` multiplies an image by a colour.
