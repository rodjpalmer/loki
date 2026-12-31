# API — `loki/sdl3` global (window, input, drawing, text, textures, sound)

Everything here is available in every script with **no import**: the runner and any host that calls
`loki_sdl3.register(vm)` add it as a prelude before loading your code. The module versions of this
library live behind prefixes — see [sdl:input](input.md), [sdl:gamepad](gamepad.md),
[sdl:audio](audio.md), [sdl:desktop](desktop.md), [sdl:files](files.md),
[sdl:gpu](gpu.md), [sdl:g3d](g3d.md) and [sdl:effects](effects.md).

Source of truth: `CORE_PRELUDE` in [`loki/sdl3/core.odin`](../../../loki/sdl3/core.odin).

How to drive it: [HOWTO — a window and the frame loop](../../HOWTO/window-and-loop.md),
[HOWTO — drawing](../../HOWTO/drawing.md), [HOWTO — text and fonts](../../HOWTO/text-and-fonts.md),
[HOWTO — input](../../HOWTO/input.md).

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

class Event {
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

class Font    { ... }     // see Fonts
class Texture { int id; int w; int h; }
class Sound   { int id; }
```

`Key` values are SDL scancodes, so they follow the physical key, not your layout. Use
`input.key_name(k)` for the label a user's keyboard shows.

---

## Window

| Signature | Notes |
|---|---|
| `bool   sdl_available()` | whether this script has SDL3: `true` if it defines `frame`, imports `sdl:*`, `loki:audio` or `loki:ui_sdl`, or calls something else on this page. Asking doesn't load SDL3, so a module can ask on behalf of any script. It doesn't say whether a window is open |
| `void!  window_open(string title, int w, int h)` | returns `Error` if SDL could not start |
| `void!  window_open_3d(string title, int w, int h)` | also creates the GPU device (Vulkan) for `sdl:gpu` / `sdl:g3d` |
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

More input (relative mouse, cursors, modifiers, touch): [sdl:input](input.md).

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
| `void set_clip_rect(float x, float y, float w, float h)` | restricts subsequent 2D drawing to a pixel rect |
| `void clear_clip_rect()` | removes the clip rectangle |
| `void fill_rounded_rect(float x, float y, float w, float h, float radius)` | smooth rounded rect via `SDL_RenderGeometry` |
| `void draw_rounded_rect(float x, float y, float w, float h, float radius, float thickness = 1)` | rounded outline |
| `void fill_circle(float cx, float cy, float radius)` | filled circle |
| `void draw_circle(float cx, float cy, float radius, float thickness = 1)` | circle outline |
| `void fill_triangle(float x1, float y1, float x2, float y2, float x3, float y3)` | filled triangle |
| `void fill_gradient_rect(float x, float y, float w, float h, int r1, int g1, int b1, int a1, int r2, int g2, int b2, int a2, bool horizontal = false)` | vertical or horizontal linear RGBA gradient |

## Fonts

From a TTF or OTF file with SDL3_ttf, for any language and with colour emoji, or the built-in one. Both have the same methods as a [`font.Face`](../std/core.md#stdartfont) of `std:art/font`, so one can take the place of another. How to use them: [HOWTO — text and fonts](../../HOWTO/text-and-fonts.md).

| Signature | Notes |
|---|---|
| `Font! load_font(string path, float size)` | TTF/OTF; returns `.NotFound` / `.Failed` on error |
| `Font builtin_font()` | SDL's 8x8 letters, in lines 12 pixels high: **ASCII only** |
| `void add_fallback_font(Font f, Font fallback)` | used for characters `f` lacks (CJK, emoji) |

| `Font` | Notes |
|---|---|
| `void draw(string s, float x, float y, int color = 0xffffff, float alpha = 1, float scale = 1)` | `x`, `y`: the top left of the first line. `\n` starts a new one. `scale` is for letters that grow for a moment |
| `void center(...)`, `right(...)` | the same, with `x` in the middle or at the right end of each line |
| `float width(string s)`, `height(string s)`, `line_height()` | in pixels: the longest line; all lines; one line |
| `string wrap(string s, float wide)` | with line breaks |
| `Texture! picture(string s)` | one line, in white, for materials and the GPU |
| `void free()` | the same as `free_font(f)` |

They draw in the colour they are given, not in that of `set_color`, and leave that as it is. Loki ships no font files: [`std:art/font`](../std/core.md#stdartfont) makes letters by code, for Western European languages.

The calls below that, each for one kind of font only and in the colour of `set_color`:

| Signature | Notes |
|---|---|
| `void draw_text(string s, float x, float y)` | the built-in letters; `y` is the top of the letters themselves |
| `void draw_string(Font f, string s, float x, float y)`, `draw_string_wrapped(Font f, string s, float x, float y, int width)` | a font of `load_font` |
| `int string_width(Font f, string s)` | of a font of `load_font` |
| `Texture! render_text_texture(Font f, string s)` | `null`: the built-in letters |

## Textures (SDL3_image: PNG, JPG, BMP, ...)

| Signature | Notes |
|---|---|
| `Texture! load_texture(string path)` | returns `.NotFound` / `.Failed` on error |
| `Texture! create_canvas(int w, int h)` | offscreen RGBA32 render-target `Texture` (usable in 2D and as a 3D `sdl:g3d` material texture) |
| `Texture! texture_from_bytes(binary rgba, int w, int h)` | from pixels in memory: 4 bytes each, red first, from the top left. `.Invalid` if there aren't `w * h * 4` |
| `void! update_texture(Texture t, binary rgba, int x = 0, int y = 0, int w = 0, int h = 0)` | new pixels in a part of it, or in all of it. For textures from `texture_from_bytes` and `create_canvas` |
| `void! mipmap_texture(Texture t)` | makes smaller copies, which keep it calm far away in 3D. Once is enough: `update_texture` renews them. For a canvas, call it again after drawing. Does nothing in a 2D window |
| `void repeat_texture(Texture t, bool repeat)` | in 3D, past its edges: `true` (the default) starts again, `false` goes on with the last pixel |
| `void set_target(Texture t)` | redirects 2D drawing to a canvas texture (`null` restores the window backbuffer) |
| `void free_texture(Texture t)` | |
| `void draw_texture(Texture t, float x, float y, float w, float h)` | whole image into a box |
| `void draw_texture_ex(Texture t, float sx, float sy, float sw, float sh, float x, float y, float w, float h, float angle, bool flip_x)` | source rect, destination box, rotation in degrees |
| `void tint_texture(Texture t, int r, int g, int b, int a)` | multiplies the image by a colour |
| `void smooth_texture(Texture t, bool smooth)` | filtering on or off (crisp pixels) |

A GPU render target's `.texture` is an ordinary `Texture`, so 3D output draws with these calls.

### Generated Textures

```c
import "sdl:textures";
```

Textures from the recipes of [`loki:texture`](../media/texture.md) and [`std:art/shiny`](../std/core.md#stdartshiny). See [HOWTO — generated textures](../../HOWTO/generated-textures.md).

| Signature | Notes |
|---|---|
| `Texture! image(texture.Recipe r, int w, int h)` | one picture |
| `Texture! tile(texture.Recipe r, int size)` | repeats without a seam. Has mipmaps |
| `Texture! chunk(texture.Recipe r, int cx, int cy, int size)` | a piece of an endless plane. Has mipmaps and doesn't repeat |
| `Maps! maps(texture.Recipe r, int size)` | the same as `tile`, as three textures for `g3d.mapped`: `.color`, `.normal` and `.glow`. See [HOWTO — 3D effects](../../HOWTO/3d-effects.md) |
| `Maps! maps_of(texture.Maps m, bool repeats)` | the same from pictures made before. `repeats`: false for chunks |
| `void free_maps(Maps m)` | |
| `Texture! of(texture.Image i)` | a picture made before, perhaps in another thread |
| `void! update(Texture t, texture.Image i)` | a new picture of the same size in an old texture |
| `Animation! animate(texture.Recipe r, int size, int count = 16, float seconds = 2, bool later = false)` | a tile that moves, as `count` textures with mipmaps. One frame if the recipe doesn't move |
| `Animation! animate_maps(...)` | the same with maps. Those that stay the same from frame to frame are shared |

`Animation`: make it once, show it as often as you like. Showing it costs no more than a still texture.

| Field or method | Notes |
|---|---|
| `Maps at(float now)` | the textures for this time in seconds. Made by `animate`, only `.color` is there |
| `bool! more()` | for one made with `later`: `animate` painted only the first frame, and each call takes what another thread has painted. Call it in every frame; it gives false when all are there. Until then `at` gives the first |
| `bool ready()`, `Maps[] frames`, `int count`, `float seconds` | |
| `void free()` | all its textures |

## Sound (WAV and OGG Vorbis; for mixing use `sdl:audio`)

| Signature | Notes |
|---|---|
| `Sound! load_sound(string path)` | WAV or OGG Vorbis; returns `.NotFound` / `.Failed` on error |
| `void free_sound(Sound s)` | |
| `void play_sound(Sound s)` | restarts it |
| `void stop_sound(Sound s)` | |
| `void sound_volume(Sound s, float gain)` | 1 is the file's own level |

## Errors

`window_open`, `window_open_3d`, `load_texture`, `load_font`, and `load_sound` return `T!` results rather than raising, so handle them with `try` or `catch`:

```c
void load_fonts() {
    Font ui = load_font("font.ttf", 18) catch (e) {
        print("no font:", e.message);
        return;
    };
}
```
