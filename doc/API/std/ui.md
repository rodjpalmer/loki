# API — Standard Library: Terminals and Windows (`std:ui/*`)

Forms, grids of letters, themes and widgets, written in Loki, in [`std/ui`](../../../std/ui).

See also: [Core (`std:*`)](core.md), [Life (`std:life/*`)](life.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:ui/forms`](#stduiforms) | asks for the fields of a struct and checks them, in a terminal |
| [`std:ui/forms_ui`](#stduiforms_ui) | the same in a window |
| [`std:ui/cells`](#stduicells) | a grid of letters and coloured squares: games and tools for a terminal |
| [`std:ui/cells_ui`](#stduicells_ui) | the same in a window |
| [`std:ui/tui`](#stduitui) | themed boxes, tables, menus and bars for the terminal |
| [`std:ui/themes_ui`](#stduithemes_ui) | a painter and a dropdown of themes for `loki:ui` |
| [`std:ui/vector_ui`](../media/vector.md#stduivector_ui) | shows a drawing of `loki:vector`, with zoom, looking around and clicks |

## `std:ui/forms`

Asks for the fields of a struct, or for any list of values, in the terminal. How to use it: [HOWTO — forms](../../HOWTO/forms.md). Example: `examples/ui/forms`.

```c
import "std:ui/forms";
```

| Signature | Notes |
|---|---|
| `T! edit<T>(T value, string title = "")` | asks for the fields of a struct or class that are text, numbers, `bool` or an enum, and gives a changed copy. `.Closed` if it was left without OK, `.Invalid` without a terminal |
| `Form form_of<T>(T value, string title = "")`, `T answers<T>(Form f, T value)` | the two halves of `edit`: a form for it, and the copy with its answers |
| `Form form(string title)` | an empty one, to add fields to |

| Tag of a field | Notes |
|---|---|
| `@label("Players")`, `@help("...")` | instead of the name of the field; shown while it is asked for |
| `@range(2, 64)` | of a number, or how long a text is |
| `@needed`, `@secret`, `@skip` | not empty; shown as dots; not asked for |

| `Form` | Notes |
|---|---|
| `Form text(string name, string label, string value = "")`, `whole(...)`, `number(...)`, `toggle(...)` | adds a field for text, an `int`, a `float` or a `bool`, and gives the form, so that they can be written in a row |
| `Form choice(string name, string label, string[] choices, int value = 0)` | one of several |
| `Form needed()`, `range(float lo, float hi)`, `help(string text)`, `secret()`, `rule(Rule r)` | about the last field. A `Rule` is `string(string text)`: what is wrong, or `""` |
| `string text_of(string name)`, `int_of`, `float_of`, `bool is_on(name)`, `int chosen_of(name)` | the answers |
| `bool! run()` | shows it in the terminal and waits. `true`: left with OK |
| `bool done`, `accepted` | it was left; with OK |
| `bool check()`, `void accept()`, `void leave()` | looks at all fields; what OK does; what Cancel does |
| `Field field(string name)` | with `label`, `help`, `rule`, `problem`, `text`, ... |
| `themes.Palette look`, `string title`, `intro`, `ok`, `cancel` | the colours, from [`loki:themes`](../media/themes.md), what the frame says, text above the fields, and what the buttons say |

`string[] wrap(string s, int wide)` breaks a text into lines, and `string cut(string s, int n)` shortens it with a `…`.

A `Form` is a `Game` of [`std:ui/cells`](#stduicells): `update(dt, keys)` and `draw(grid)`.

## `std:ui/forms_ui`

The forms of [`std:ui/forms`](#stduiforms) in a window, with the widgets of [`loki:ui`](../media/ui.md). A module by itself, as it needs SDL3.

```c
import "std:ui/forms_ui";
```

| Signature | Notes |
|---|---|
| `bool draw(ui.Context ctx, forms.Form form)` | the fields and buttons, where the next widget would go. Call it in each frame. `true` when the form is done |
| `T! edit<T>(T value, string title = "")`, `bool! run(forms.Form form)` | as in `std:ui/forms`, for a program that doesn't draw frames of its own: opens a window if there is none, and waits |

## `std:ui/cells`

A grid of letters and coloured squares, for games and tools that look like a terminal. The same program runs in a terminal, with `cells.play`, and in a window, with [`std:ui/cells_ui`](#stduicells_ui). How to use it: [HOWTO — a game on a grid](../../HOWTO/grid-games.md). Example: `examples/ui/cells`, with Snake and falling blocks.

```c
import "std:ui/cells";
```

| Signature | Notes |
|---|---|
| `Grid grid(int w, int h, int fg = 0xD0D0D0, int bg = 0x000000)` | in cells. All colours are `0xRRGGBB` |
| `void! play(Game game, int w, int h, int fps = 30)` | runs a game in the terminal until its `update` gives `false`, or on Ctrl+C. `.Invalid` if this isn't a terminal. Afterwards the screen is as it was, also after a runtime error |

| `Game`, an interface | Notes |
|---|---|
| `bool update(float dt, string[] keys)` | the keys pressed since the last time: `"Up"`, `"Down"`, `"Left"`, `"Right"`, `"Enter"`, `"Escape"`, `"Space"`, `"Backspace"`, `"Tab"`, `"Delete"`, `"Home"`, `"End"`, `"PageUp"`, `"PageDown"`, or a letter as it was typed: `"a"`, `"A"`. A key that is held comes again and again; when it is let go isn't known, as a terminal doesn't say it. `false`: the end |
| `void draw(Grid g)` | on an empty grid each time |

A cell is twice as high as wide. `pixel` colours half of one, which is a square: a grid of 40 x 20 has 40 x 40 pixels. What is outside of the grid is left out.

| `Grid` | Notes |
|---|---|
| `void put(int x, int y, rune letter, int color = KEEP, int back = KEEP)` | without `back`, what is behind it stays. Letters that need two cells (emoji, Chinese) become a `?` |
| `int text(int x, int y, string s, int color = KEEP, int back = KEEP)` | with line breaks; gives the `x` after the last letter |
| `void center(int y, string s, ...)`, `right(int x, int y, string s, ...)` | in the middle of the grid; so that it ends at `x` |
| `void fill(int x, int y, int wide, int high, int color)` | |
| `void box(int x, int y, int wide, int high, int color = KEEP, int back = KEEP, themes.Border style = Single)` | lines around a part of it |
| `void pixel(int x, int y, int color)`, `pixels(x, y, wide, high, color)` | `y` counts half cells |
| `int pixel_at(int x, int y)`, `rune at(int x, int y)`, `string row(int y)` | what is there, for games and tests |
| `void clear()`, `void theme(themes.Palette p)` | all empty; the colours of a theme of [`loki:themes`](../media/themes.md), from the next `clear` on |
| `int w`, `h`, `fg`, `bg` | |

`Screen` turns a grid into text for a terminal, `term.write(screen.show(g, term.width(), term.height()))`, and sends only the cells that changed. `play` does this for you.

## `std:ui/cells_ui`

Shows a grid of [`std:ui/cells`](#stduicells) in a window, with the letters of `font.mono()`. A module by itself, as it needs SDL3.

```c
import "std:ui/cells_ui";
```

| Signature | Notes |
|---|---|
| `Player! player(cells.Game game, int w, int h, string title, int high = 32, int fps = 30)` | opens a window if there is none, with cells `high` pixels high. Then `player.frame(dt)` in each frame, until it gives `false`. The window can have any size: the cells grow with it |
| `string key_name(Event e)` | the name that `Game.update` has for a key, or `""` |

| `View` | Notes |
|---|---|
| `void show(cells.Grid g)` | takes over the cells that changed |
| `void resize(int high)`, `void fit(int w, int h, float wide, float high)` | how high a cell is, in pixels; as large as there is room for `w` x `h` cells |
| `void draw(float x, float y)` | in the window |
| `ui.Rect widget(ui.Context ctx)` | between the other widgets of [`loki:ui`](../media/ui.md), with `ui_sdl.renderer_2d`. Gives the place it has |
| `int cell_w`, `cell_h`, `Texture texture`, `void free()` | |

## `std:ui/tui`

Themed widgets for the terminal, in 24-bit colour, on top of [`loki:term`](../sys/term.md).

```c
import "std:ui/tui";

tui.Theme t = tui.gruvbox_dark();
print(tui.box(t, "Build complete.", "Loki"));
print(tui.table(t, ["Module", "State"], [["loki:term", tui.success(t, "READY")]]));
int i = tui.select(t, "Which one?", ["First", "Second"]);
```

The widgets return text, which can have several lines. `w = 0` is the width of the terminal.

| Signature | Notes |
|---|---|
| `string box(Theme t, string content, string title = "", int pad_x = 1, int min_width = 0)` | with a shadow if the theme has one |
| `string table(Theme t, string[] headers, string[][] rows)` | cells may have colours already |
| `string progress(Theme t, float fraction, int bar_width = 28, string label = "")` | 0 to 1 |
| `string rule(Theme t, string title = "", int w = 0)` | a line across |
| `string header_bar(Theme t, string left, string right = "", int w = 0)`, `status_bar(...)` | the first and the last line of a screen |
| `string menu(Theme t, string title, string[] choices, int selected, int min_width = 30)` | draws a menu |
| `int select(Theme t, string title, string[] choices, int initial = 0)` | shows one on the whole screen and waits: the index, or -1 for Esc |
| `string badge(Theme t, string s, BadgeKind kind = BadgeKind.Accent)` | `Accent`, `Success`, `Warning`, `Danger`, `Muted` |
| `string button(Theme t, string label, bool hovered = false, bool pressed = false, bool primary = false)` | a button to draw; `primary` is in the accent colour |
| `string text(Theme t, string s)`, `muted`, `accent`, `highlight`, `success`, `warning`, `danger` | text in a colour of the theme |
| `string paint(string s, Rgb fg, Rgb bg, bool bold = false, bool dim = false)` | in any colours: `tui.rgb(r, g, b)`, `tui.hex(0x83A598)` |
| `void fill_screen(Theme t)` | the background of the theme everywhere |

Themes: `apple2_green`, `plasma`, `amber`, `dos_blue`, `turbo_c`, `norton`, `c64`, `ibm3270`, `gruvbox_dark`, `gruvbox_light`, `linux_classic`, `everforest_dark`, `nord`, `catppuccin_mocha`, `catppuccin_latte`, `solarized_dark`, `solarized_light`, `tokyo_night`, `kanagawa`, `dracula`, `monokai`, `one_dark`, `rose_pine`, `vt100_white`, `eink_light`, `wordperfect`, `cga`, `cga_red_green`, `hercules`, `zx_spectrum`, `teletext`, `amstrad_cpc`, `gameboy`, and for people who don't see well `contrast_dark` and `contrast_light`. `all_themes()` has them all.

Their colours are in [`loki:themes`](../media/themes.md). `from_palette(themes.Palette p)` makes a theme from any of the 52 there, so also from those of windows: `tui.from_palette(try themes.by_name("Windows 95"))`.

The colours of buttons and fields are `surface`, `surface_hover` and `surface_active`, with `fg` on them (`pressed_fg` on the last), and `accent`, `accent_hover` and `accent_active`, with `accent_fg` on them. Change a theme with `with`:

```c
tui.Theme mine = tui.nord() with { accent = tui.hex(0x83A598), shadow = true };
```

Example: [`examples/cli/term/tui_themes_demo.loki`](../../../examples/cli/term/tui_themes_demo.loki) shows every theme.

## `std:ui/themes_ui`

Reusable painter and theme dropdown switcher for [`loki:ui`](../media/ui.md) apps, backed by [`loki:themes`](../media/themes.md) and `loki:ui_themes`. Picking a painter selects its paired palette and updates `ctx`; picking a theme keeps the chosen painter and updates `ctx`. No SDL dependency.

```c
import "std:ui/themes_ui";

themes_ui.Switcher look = themes_ui.switcher("adwaita_dark", "", t => t with { row_height = 26 });
look.apply(ctx);                     // in init()
// in frame():
if (look.draw(ctx)) { ... }          // stacked painter + theme dropdowns
if (look.draw_row(ctx, 26)) { ... }  // side-by-side in a toolbar
```

| Signature | Notes |
|---|---|
| `Switcher switcher(string want_theme = "adwaita_dark", string want_painter = "", Adjust tweak = null, string prefix = "themes_ui")` | builds a switcher with all 14 built-in painters and all 52 palettes; `tweak` (`ui.Theme(ui.Theme)`) adjusts every applied theme |
| `void add(Look look)` | appends a custom painter (`Look{.id, .name, .palette, .painter}`) to the painter dropdown |
| `void select(string want_theme = "", string want_painter = "")` | selects a theme and painter (empty or unknown `want_painter` picks the palette's matching painter) |
| `void apply(ui.Context ctx)` | calls `ctx.set_painter(...)` and `ctx.set_theme(...)` with `adjust` applied |
| `bool draw(ui.Context ctx)`, `bool draw_row(ui.Context ctx, float height = 0.0)` | renders stacked or 2-column painter + theme dropdowns and applies changes; returns `true` when either changed |
| `bool draw_painter(ui.Context ctx)`, `bool draw_theme(ui.Context ctx)` | renders just one of the two dropdowns |
| `string painter_id()`, `painter_name()`, `theme_id()`, `theme_name()` | current selection ids and labels (e.g. for saving to settings); `palette` and `base_theme` hold the active `themes.Palette` and unadjusted `ui.Theme` |
| `Look[] default_looks()`, `string painter_id_for(themes.Palette p)` | the built-in painter table and palette-to-painter lookup |
