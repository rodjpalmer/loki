# API — `loki/sdl3` global (window, input, drawing, text, textures, sound)

Everything here is available in every script with **no import**: the runner and any host that calls
`loki_sdl3.register(vm)` add it as a prelude before loading your code. The module versions of this
library live behind prefixes — see [sdl:input](sdl_input.md), [sdl:gamepad](sdl_gamepad.md),
[sdl:audio](sdl_audio.md), [sdl:desktop](sdl_desktop.md), [sdl:files](sdl_files.md),
[sdl:gpu](sdl_gpu.md) and [sdl:g3d](sdl_g3d.md).

Source of truth: `CORE_PRELUDE` in [`loki/sdl3/core.odin`](../../loki/sdl3/core.odin).

How to drive it: [HOWTO — a window and the frame loop](../HOWTO/window-and-loop.md),
[HOWTO — drawing](../HOWTO/drawing.md), [HOWTO — text and fonts](../HOWTO/text-and-fonts.md),
[HOWTO — input](../HOWTO/input.md).

---

## Types

```c
enum Key { Unknown = 0, A = 4, ... Z, Num1..Num0, Return = 40, Escape, Backspace, Tab, Space,
           Minus = 45, Equals, LeftBracket, RightBracket, Backslash, Semicolon = 51, Apostrophe,
           Grave, Comma, Period, Slash, F1 = 58 .. F12, Insert = 73, Home, PageUp, Delete, End,
           PageDown, Right, Left, Down, Up, LCtrl = 224, LShift, LAlt, LGui, RCtrl, RShift, RAlt, RGui }

enum EventType { None, Quit, KeyDown, KeyUp, MouseDown, MouseUp, MouseMove, MouseWheel, Text,
                 Resized, TextEditing, GamepadAdded, GamepadRemoved, GamepadDown, GamepadUp,
                 GamepadAxis, TouchDown, TouchUp, TouchMove, FileDropped, FocusGained, FocusLost,
                 Dialog }

enum Blend { None, Alpha, Add, Multiply }

struct Event {
    EventType type;
    Key       key;        // KeyDown, KeyUp
    bool      repeat;     // KeyDown: auto-repeat
    int       button;     // MouseDown/MouseUp: 1 left, 2 middle, 3 right
    float     x, y;       // mouse or finger position in pixels; MouseWheel: scroll amount
    float     dx, dy;     // MouseMove, TouchMove: motion since the last event
    string    text;       // Text, TextEditing; FileDropped: path; Dialog: chosen paths, one per line
    int       w, h;       // Resized
    int       id;         // Gamepad*: pad index; Touch*: finger; Dialog: its id
    int       control;    // GamepadDown/Up: a gamepad.Button; GamepadAxis: an Axis
    float     value;      // GamepadAxis: -1..1 (triggers 0..1); Touch*: pressure 0..1
}

struct Font    { int id; int height; }   // null when load_font failed
struct Texture { int id; int w; int h; } // null on failure
struct Sound   { int id; }               // null on failure
```

`Key` values are SDL scancodes, so they follow the physical key, not your layout. Use
`input.key_name(k)` for the label a user's keyboard shows.

---

## Window

| Signature | Notes |
|---|---|
| `bool   window_open(string title, int w, int h)` | false if SDL could not start; see `sdl_error()` |
| `bool   window_open_3d(string title, int w, int h)` | also creates the GPU device (Vulkan) for `sdl:gpu` / `sdl:g3d` |
| `void   window_close()` | |
| `void   window_title(string title)` | |
| `int    window_width()` | logical pixels; `desktop.pixel_width()` gives physical ones |
| `int    window_height()` | |
| `void   set_vsync(bool on)` | the runner turns it off when you cap fps with `-fps:N` or `set_fps(N)` |
| `void   show_cursor(bool on)` | |
| `void   text_input(bool on)` | on-screen keyboard / IME |

## Input (basics)

| Signature | Notes |
|---|---|
| `bool  poll_event(Event e)` | drains the queue; **false when empty**. `e` is filled in for you |
| `bool  key_down(Key k)` | held right now, polled — fine inside `tick()` |
| `float mouse_x()`, `float mouse_y()` | window pixels |
| `bool  mouse_down(int button)` | 1 left, 2 middle, 3 right |

More input (relative mouse, cursors, modifiers, touch): [sdl:input](sdl_input.md).

## Time

| Signature | Notes |
|---|---|
| `float time()` | seconds since SDL started |
| `void  sleep(int ms)` | thread-safe; spawned functions may use it |

## Drawing (in the current colour)

Coordinates are pixels, y down. Nothing appears until `present()`. Drawing without a window is a runtime error.

| Signature | Notes |
|---|---|
| `void set_color(int r, int g, int b, int a)` | 0..255 each |
| `void set_blend(Blend mode)` | `.Alpha` is on from the start. `.None` ignores alpha, `.Add` brightens, `.Multiply` darkens |
| `void set_scale(float sx, float sy)` | scales everything drawn after it |
| `void clear()` | clears to the current colour |
| `void present()` | shows the frame; also flushes an open GPU pass |
| `void draw_point(float x, float y)` | |
| `void draw_line(float x1, float y1, float x2, float y2)` | 1 px wide |
| `void draw_rect(float x, float y, float w, float h)` | outline |
| `void fill_rect(float x, float y, float w, float h)` | solid |
| `void draw_text(string s, float x, float y)` | SDL's built-in 8x8 font: **ASCII only** |

## Fonts (SDL3_ttf — any language, colour emoji with a fallback)

| Signature | Notes |
|---|---|
| `Font load_font(string path, float size)` | TTF/OTF; **null on failure**, reason in `sdl_error()` |
| `void free_font(Font f)` | |
| `void add_fallback_font(Font f, Font fallback)` | used for characters `f` lacks (CJK, emoji) |
| `void draw_string(Font f, string s, float x, float y)` | in the current colour |
| `void draw_string_wrapped(Font f, string s, float x, float y, int width)` | wraps at `width` pixels |
| `int  string_width(Font f, string s)` | pixels; for the built-in font use `char_count(s) * 8` |

Loki ships no fonts. Put a `font.ttf` next to your script and fall back to `draw_text` when it is
missing — see [HOWTO — text and fonts](../HOWTO/text-and-fonts.md).

## Textures (SDL3_image: PNG, JPG, BMP, ...)

| Signature | Notes |
|---|---|
| `Texture load_texture(string path)` | **null on failure** |
| `void free_texture(Texture t)` | |
| `void draw_texture(Texture t, float x, float y, float w, float h)` | whole image into a box |
| `void draw_texture_ex(Texture t, float sx, float sy, float sw, float sh, float x, float y, float w, float h, float angle, bool flip_x)` | source rect, destination box, rotation in degrees |
| `void tint_texture(Texture t, int r, int g, int b, int a)` | multiplies the image by a colour |
| `void smooth_texture(Texture t, bool smooth)` | filtering on or off (crisp pixels) |

A GPU render target's `.texture` is an ordinary `Texture`, so 3D output draws with these calls.

## Sound (WAV; for mixing use `sdl:audio`)

| Signature | Notes |
|---|---|
| `Sound load_sound(string path)` | **null on failure** |
| `void free_sound(Sound s)` | |
| `void play_sound(Sound s)` | restarts it |
| `void stop_sound(Sound s)` | |
| `void sound_volume(Sound s, float gain)` | 1 is the file's own level |

## Errors

| Signature | Notes |
|---|---|
| `string sdl_error()` | why the last SDL call failed; read it right after a failure |

`load_texture`, `load_font` and `load_sound` return `null` rather than raising, so check them:

```c
void load_fonts() {
    Font ui = load_font("font.ttf", 18);          // null when there is no font file
    if (ui == null) print("no font:", sdl_error());
}
```
