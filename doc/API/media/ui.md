# API — `loki:ui`, `loki:ui_themes`, `loki:ui_sdl`

A simple, fully themable immediate-mode widget library inspired by **microui** (Z-ordered floating windows, command-buffer replay, row/column layouts) and **GTK** (composable `vbox`/`hbox`/`panel`/`tabs`/`header` containers, value-struct themes, and a separate pluggable paint engine).

Architecture is cleanly split into three decoupled layers:

1. **`loki:ui`** (`loki/ui/ui.loki`) — Backend-agnostic widget & layout engine, `Theme` value struct, `Renderer` interface, and `Painter` draw-plugin interface. Works without SDL3.
2. **`loki:ui_themes`** (`loki/ui/ui_themes.loki`) — Separate pluggable draw plugins (modern, minimal, and classics from the Apple II to Mac OS X), theme presets made from the colours in [`loki:themes`](themes.md), and JSON theme load/save.
3. **`loki:ui_sdl`** (`loki/ui/ui_sdl.loki`) — Pluggable SDL3 renderer backends for 2D, 2D HUD over 3D, offscreen `Texture` canvases (diegetic 3D panels), and direct batched `sdl:gpu` passes, plus SDL event & host sync.

```c
import "loki:ui";
import "loki:ui_themes";
import "loki:ui_sdl";
```

Examples: [`examples/ui/ui_demo.loki`](../../../examples/ui/ui_demo.loki) (2D showcase + custom draw plugin) and [`examples/ui/ui_3d_demo.loki`](../../../examples/ui/ui_3d_demo.loki) (all 3 renderers in one 3D scene).

---

## Core Value Types & Enums (`loki:ui`)

```c
struct Color { u8 r, g, b, a; }          // 4-byte inline POD
struct Rect  { float x, y, w, h; }       // .contains(px, py), .inset(pad), .intersect(other)
struct WidgetState { bool hovered, active, focused, disabled, checked; Variant variant; }

enum Align      { Start, Center, End }
enum Variant    { Default, Primary, Secondary, Danger, Success, Ghost }
enum CursorHint { Default, Pointer, Text, ResizeEW, ResizeNS, ResizeNWSE, Move }
enum KeyCode    { None, Backspace, Delete, Left, Right, Up, Down, Home, End,
                  Return, Tab, Escape, Space, Copy, Paste, Cut, SelectAll }
```

| Helper | Notes |
|---|---|
| `ui.rgba(r, g, b, a = 255)`, `ui.rgb(r, g, b)` | Clamped 0..255 |
| `ui.hex(0xRRGGBB, a = 255)` | Hex color constructor |
| `ui.with_alpha(c, a)`, `ui.lerp_color(a, b, t)`, `ui.brighten(c, delta)` | Pure color transforms |
| `ui.rect(x, y, w, h)` | `Rect` helper |
| `ui.default_theme()` | Balanced dark `Theme` value struct |
| `ui.create(Renderer r, Painter p = null, Theme t = default_theme())` | Creates a `ui.Context` |

### `ui.Theme` (value `struct`)

Because `Theme` is a value `struct`, you can tweak any field cleanly with `with`:

```c
ui.Theme my_theme = ui_themes.adwaita_dark() with {
    accent = ui.hex(0xFF6B6B),
    radius = 10.0,
};
ctx.set_theme(my_theme);
```

Fields:
- **Palette (`Color`):** `bg`, `panel`, `surface`, `surface_hover`, `surface_active`, `accent`, `accent_hover`, `accent_active`, `text`, `text_muted`, `text_on_accent`, `border`, `border_focus`, `title_bg`, `title_bg_inactive`, `title_text`, `scrollbar_bg`, `scrollbar_thumb`, `danger`, `success`, `warning`, `shadow`.
- **Metrics (`float`):** `radius`, `window_radius`, `border_width`, `padding`, `spacing`, `row_height`, `title_height`, `scrollbar_size`, `slider_height`, `slider_knob`, `checkbox_size`, `focus_ring`.

---

## Pluggable Interfaces (`loki:ui`)

### `ui.FontFace`, `ui.TextFace`, and `ui.FaceFont` (shared top-left-origin font interface)

`loki:ui` uses a single **top-left-of-line-cell** origin convention for all text, matching SDL `Font` directly. `std:font.Face` uses the **top of capitals** as its origin, so wrap it with `ui.face_font(f)` when passing it to a renderer. `FaceFont` exposes the full row pitch (`f.line`) as `line_height()` and shifts `draw()` down by `round((f.line - f.capital) / 2)` so capitals stay centered in widgets, accents stay inside the row, and `font.mono()` box-drawing lines join seamlessly.

- `interface FontFace`: `float width(string s)`, `float line_height()`, `void draw(string s, float x, float y, Color c)`
- `interface TextFace`: `float width(string s)`, `float height(string s)`, `void draw(string s, float x, float y, int color, float alpha, float scale)` (matches `std:font.Face`)
- `ui.face_font(TextFace f)` -> `FaceFont` (returns `null` if `f == null`)

### `ui.Renderer` (backend plugin)

Implement these methods on any `class` to plug in a new renderer backend (2D, 3D, GPU, terminal, or headless test mock):

- `begin_frame(float width, float height)`, `end_frame()`
- `push_clip(Rect r)`, `pop_clip()`
- `fill_rect(Rect r, Color c)`, `stroke_rect(Rect r, Color c, float thickness)`
- `fill_rounded_rect(Rect r, float radius, Color c)`, `stroke_rounded_rect(Rect r, float radius, Color c, float thickness)`
- `fill_gradient_rect(Rect r, Color c1, Color c2, bool horizontal)`
- `fill_circle(float cx, float cy, float radius, Color c)`, `stroke_circle(float cx, float cy, float radius, Color c, float thickness)`
- `fill_triangle(float x1, float y1, float x2, float y2, float x3, float y3, Color c)`
- `draw_line(float x1, float y1, float x2, float y2, Color c)`
- `draw_text(string text, float x, float y, Color c)`
- `float measure_text(string text)`, `float line_height()`
- `draw_image(Any image, Rect dst, Color tint)`

### `ui.MonoRenderer` (optional second font interface)

Implement these methods on a `Renderer` to supply a separate monospace font for Markdown fenced code blocks, inline `` `code` `` spans, and `ctx.terminal` (with exact row-height alignment so box-drawing glyphs join seamlessly across lines). Renderers that don't implement `MonoRenderer` automatically fall back to `draw_text` / `measure_text` / `line_height`.

- `draw_mono(string text, float x, float y, Color c)`
- `float measure_mono(string text)`, `float mono_line_height()`

### `ui.Painter` (separate draw plugin / theme engine)

Every widget delegates all visual styling to `ctx.painter`. Swap at any time via `ctx.set_painter(plugin)`:

- `string name()`
- `draw_window`, `draw_panel`, `draw_separator`, `draw_label`, `draw_button`, `draw_checkbox`, `draw_toggle`, `draw_radio`, `draw_slider`, `draw_progress`, `draw_textbox`, `draw_header`, `draw_tab`, `draw_dropdown`, `draw_dropdown_popup`, `draw_dropdown_item`, `draw_scrollbar`, `draw_tooltip`, `draw_badge`.

You can compose over an existing painter (e.g., hold `ui_themes.ModernPainter base` and override just `draw_button` and `draw_window`) — see `NeonPainter` in `examples/ui/ui_demo.loki`.

---

## `ui.Context` Methods

### Frame & Configuration
| Signature | Notes |
|---|---|
| `set_renderer(Renderer r)`, `set_painter(Painter p)`, `set_theme(Theme t)` | Hot-swappable between frames |
| `begin(float width, float height, float dt = 0.016)` | Starts a UI frame |
| `end()` | Sorts windows by Z, draws deferred dropdowns/tooltips on top, replays into `Renderer` |
| `feed_mouse_move(x, y)`, `feed_mouse_button(btn, down)`, `feed_wheel(dx, dy)` | Backend-agnostic pointer input |
| `feed_key(KeyCode k, bool shift = false, bool ctrl = false)`, `feed_text(string s)` | Chronologically ordered keyboard & UTF-8 text input |
| `feed_clipboard(string text)`, `string take_clipboard_out()` | Clipboard bridge |

Useful state flags on `ctx`: `wants_mouse`, `wants_keyboard`, `wants_text_input`, `changed`, `submitted`, `cursor`, `last_widget_rect`, `last_widget_hovered`. Metric helpers: `measure_text(s)`, `line_height()`, `measure_mono(s)`, `mono_line_height()`.

### Windows & Containers
| Signature | Notes |
|---|---|
| `bool begin_window(string id, string title, Rect initial, int flags = WIN_NONE)` / `end_window()` | Draggable, resizable, collapsible, scrollable Z-ordered window (`WIN_NO_TITLE`, `WIN_NO_MOVE`, `WIN_NO_RESIZE`, `WIN_NO_COLLAPSE`, `WIN_NO_SCROLL`, `WIN_NO_FRAME`, `WIN_FIXED`). Call `end_window()` only when `begin_window` returns `true` |
| `begin_area(Rect bounds, float padding = -1, bool clip = true)` / `end_area()` | Docked region (toolbars, status bars, diegetic screens) |
| `begin_vbox(float spacing = -1)` / `end_vbox()` | GTK-style vertical box |
| `begin_hbox(float height = 0, float spacing = -1, float[] widths = ...)` / `end_hbox()` | GTK-style horizontal box |
| `begin_panel(string id, string title = "", float height = 160, bool scroll = true)` / `end_panel()` | Framed, optionally scrollable container |
| `row(float[] widths, float height = 0)`, `columns(int n, float height = 0)`, `reset_row(float height = 0)` | microui-style rows (`>0` fixed px, `0` auto-share, `<0` remaining minus `|w|`) |
| `push_id(id)` / `pop_id()`, `push_disabled(bool)` / `pop_disabled()`, `push_variant(Variant)` / `pop_variant()` | Scoped stacks |

### Widgets
| Signature | Notes |
|---|---|
| `label(text, align = Start)`, `muted_label(text, align = Start)`, `colored_label(text, Color, align = Start)` | Single-line text |
| `badge(text, variant = Primary)`, `separator()`, `spacer(float size = 8)` | Status pills & layout dividers |
| `bool button(string label, Variant variant = Default)` | Supports `"Text##hidden_id"` |
| `bool checkbox(string label, bool value)` | Returns updated `bool` |
| `bool toggle(string label, bool value)` | GTK-style pill switch |
| `bool radio(string label, bool selected)` | Returns `true` when clicked |
| `float slider(string label, float value, float lo, float hi, string fmt = "{:.2f}")` | Drag + Left/Right arrow keys |
| `int slider_int(string label, int value, int lo, int hi)` | Integer slider |
| `progress(float ratio, string label = "")` | 0..1 progress bar |
| `string textbox(string id, string value, string placeholder = "")` | UTF-8 grapheme editing, caret, Home/End, Ctrl+C/V/X/A, Enter (`ctx.submitted`) |
| `bool header(string label, bool default_open = false)` | Collapsible section / GTK Expander |
| `int tabs(string id, string[] labels, int selected)` | GTK Notebook tab bar |
| `int dropdown(string id, string[] options, int selected)` | ComboBox with deferred overlay popup |
| `Color color_picker(string id, Color col)` | RGBA sliders + live swatch |
| `image(Any texture, float height = 96, Color tint = white)` | Draws any backend texture |
| `tooltip(string text)` | Deferred floating tooltip for the previous widget |

---

## Draw Plugins & Themes (`loki:ui_themes`)

| Function / Class | Description |
|---|---|
| `ui_themes.modern_painter()` / `ModernPainter` | GTK4/Adwaita-inspired: soft shadows, rounded corners, subtle button sheen, pill toggles, focus rings |
| `ui_themes.classic_painter()` / `ClassicPainter` | 90s workstation / GTK2 / microui: crisp 1px raised/sunken 3D bevels, square chrome |
| `ui_themes.minimal_painter()` / `MinimalPainter` | Translucent flat wireframe HUD style for 3D overlays and diegetic screens |
| `mac_classic_painter()`, `win31_painter()`, `motif_painter()`, `apple2_painter()`, `amiga_painter()`, `turbo_vision_painter()` | Mac System 1 to 7, Windows 3.1, X11 Motif, Apple II, Amiga Workbench 1.3, Turbo Vision. Themes: `mac_classic()`, `win31()`, `motif()` or `cde()`, `apple2()` or `apple2_amber()`, `amiga()`, `turbo_vision()` |
| `win95_painter()`, `winxp_painter()`, `aqua_painter()`, `platinum_painter()`, `gem_painter()` | Windows 95, Windows XP, Mac OS X Aqua, Mac OS 8 and 9, Atari ST. Themes: `win95()`, `winxp()`, `aqua()`, `platinum()`, `gem()` |
| `SkinPainter` | makes all widgets from a few functions: how a window, a raised `face`, a sunken `well`, a `bar` and a `group` look, and the colour of text (`ink`). For a look of your own; the five above are made with it |
| `ui_themes.nextstep()`, `beos()` | palettes for `classic_painter()` |
| `ui_themes.contrast_dark()`, `contrast_light()` | for people who don't see well: text with a contrast of 7 to 1 or more, thick borders and focus rings. For `modern_painter()` and `classic_painter()` |
| `ui_themes.adwaita_dark()`, `adwaita_light()`, `dark()`, `light()`, `nord()`, `retro()`, `hud()` | Built-in `ui.Theme` presets |
| `ui.Theme! by_name(string name)` | any of the 52 themes of [`loki:themes`](themes.md), by its name or id. If it has a function here, it is the same theme |
| `ui.Theme from_palette(themes.Palette p)` | a theme with these colours |
| `ui.Painter painter_for(themes.Palette p)` | the painter that goes with it: `win95_painter()` for Windows 95, `classic_painter()` for a terminal of the eighties, else `modern_painter()` |
| `string to_json(ui.Theme t)`, `ui.Theme! from_json(string text)` | JSON theme export & import via `loki:json` |

---

## SDL3 Pluggable Renderers (`loki:ui_sdl`)

| Type / Function | Context | Notes |
|---|---|---|
| `ui_sdl.sdl_font(Font font = null)` -> `SdlFont` | Font wrapper | Adapts an SDL3_ttf `Font` (or `null` for the built-in 8×8 font) to top-left-origin `ui.FontFace` |
| `ui_sdl.face_font(ui.TextFace f)` -> `ui.FaceFont` | Font wrapper | Convenience alias for `ui.face_font(f)` (wraps `std:font.Face` to top-left-origin `ui.FontFace`) |
| `ui_sdl.renderer_2d(ui.FontFace font = null, ui.FontFace mono = null)` -> `Renderer2D` | 2D windows & 2D HUD over 3D | Uses SDL3 `RenderGeometry` rounded shapes, gradients, clipping, and any `ui.FontFace` (falls back to built-in 8×8 font when `font == null`). Optional `mono` powers Markdown code and `ctx.terminal` with row-aligned `font.mono()` box joins |
| `ui_sdl.canvas_renderer(int w, int h, ui.FontFace font = null, Color clear = transparent, ui.FontFace mono = null)` -> `CanvasRenderer!` | Offscreen `Texture` (2D & diegetic 3D panels) | Renders UI to an offscreen `Texture` (`cr.texture`) usable on any `sdl:g3d` mesh (`g3d.textured(cr.texture)`). Includes `feed_uv(ctx, u, v, down)`, `resize(w, h)`, `free()` |
| `ui_sdl.gpu_renderer(gpu.Target target, Font font = null, bool clear = false, Color clear_color = transparent, Font mono_font = null)` -> `GpuRenderer` | Direct `sdl:gpu` / `sdl:g3d` `Target` | Single batched GPU vertex buffer upload per frame via `gpu.begin_2d` / `gpu.end_2d`, MSAA-safe, hardware scissor clipping, bounded text-texture cache (`free()` on shutdown; supports separate `mono_font`) |
| `ui_sdl.app(Painter painter = null, Theme theme = default_theme(), ui.FontFace font = null, float scale = 1.0, ui.FontFace mono = null)` -> `App` | 2D app scaffold | Wraps `ui.Context`, `Renderer2D`, `HostSync`, and event polling |
| `ui_sdl.feed_event(ui.Context ctx, Event ev)` | Input bridge | Translates SDL mouse, wheel, keyboard, text, and Ctrl+C/V/X/A clipboard events |
| `ui_sdl.HostSync` (`.sync(ctx)`) | Host sync | Automatically syncs OS clipboard output, `text_input(bool)` IME state, and `sdl:input.set_cursor` |
