# API — `loki:themes`

The colours of 52 themes, without anything that draws: modern ones, classics from the Apple II to Mac OS X, and two for people who don't see well. [`std:ui/tui`](../std/ui.md#stduitui) and [`loki:ui_themes`](ui.md#draw-plugins--themes-lokiui_themes) make their themes from them, so a program can look the same in a terminal and in a window. It needs no window. Source: [`loki/ui/themes.loki`](../../../loki/ui/themes.loki).

```c
import "loki:themes";
import "loki:ui_themes";
import "std:ui/tui";

themes.Palette p = try themes.by_name("Gruvbox Dark");

tui.Theme t = tui.from_palette(p);                  // in a terminal
ui.Theme u = ui_themes.from_palette(p);             // in a window
ui.Painter painter = ui_themes.painter_for(p);      // and what draws it
```

| Signature | Notes |
|---|---|
| `Palette! by_name(string name)` | by its name or id, in any case: `"Tokyo Night"`, `"tokyo_night"`. `.NotFound` if there is none |
| `Palette[] all()` | every theme, for a list to choose from |
| `Palette[] of_kind(Kind wanted)` | `Kind.Modern`, `Kind.Classic` or `Kind.Contrast` |
| `Palette nord()`... | each theme has a function with its id as the name |
| `float contrast(int a, int b)` | how well one colour can be read on the other: 1 not at all, 4.5 well, 21 is black on white |
| `int text_on(int color)` | black or white, whichever can be read better on it |
| `float luminance(int color)` | how bright it is to the eye, 0 to 1 |
| `int mix(int a, int b, float t)` | from `a` (0) to `b` (1) |
| `color.hex(c).red()`, `.green()`, `.blue()` | the channels of `0xRRGGBB`, 0 to 255, from [`std:art/color`](../std/art.md#stdartcolor) |

## `Palette`

A value `struct`, so `with` makes one of your own: `themes.nord() with { accent = 0xFF8800 }`. All colours are ints, `0xRRGGBB`.

| Field | Notes |
|---|---|
| `string id`, `string name` | `"gruvbox_dark"`, and `"Gruvbox Dark"` to show |
| `Kind kind` | `Modern`, `Classic`, `Contrast` |
| `Border border_style`, `bool shadow` | `Single`, `Double`, `Rounded` or `Heavy`: how its boxes look |
| `bg`, `panel` | the screen behind it all, and the boxes on it |
| `fg`, `muted`, `highlight` | text, text that matters less, and more. `fg` can be read on `panel` and `surface`, but in a few classics not on `bg`: C64, Turbo C, Turbo Vision |
| `border`, `title_bg`, `title_fg` | |
| `success`, `warning`, `danger` | |
| `surface`, `surface_hover`, `surface_active` | buttons and fields: as they are, under the pointer, and pressed. The text on them is `fg`, and `pressed_fg` on the last |
| `accent`, `accent_hover`, `accent_active` | the same for the main button, and for what is chosen. The text on them is `accent_fg` |
| `bool dark()` | is it light text on a dark screen? |

## Themes

| Kind | Ids |
|---|---|
| `Modern` | `gruvbox_dark`, `gruvbox_light`, `everforest_dark`, `nord`, `catppuccin_mocha`, `catppuccin_latte`, `solarized_dark`, `solarized_light`, `tokyo_night`, `kanagawa`, `dracula`, `monokai`, `one_dark`, `rose_pine`, `eink_light`, `adwaita_dark`, `adwaita_light`, `hud` |
| `Classic` | `linux_classic`, `apple2_green`, `plasma`, `amber`, `vt100_white`, `dos_blue`, `turbo_c`, `norton`, `c64`, `ibm3270`, `wordperfect`, `cga`, `cga_red_green`, `hercules`, `zx_spectrum`, `teletext`, `amstrad_cpc`, `gameboy`, `mac_classic`, `win31`, `win95`, `retro`, `winxp`, `platinum`, `aqua`, `motif`, `cde`, `nextstep`, `beos`, `amiga`, `gem`, `turbo_vision` |
| `Contrast` | `contrast_dark`, `contrast_light` |

`apple2_green`, `amber`, `nord`, `turbo_vision`, `contrast_dark` and `contrast_light` are in both libraries; some of their colours in a window are different, and `ui_themes.by_name` has them as they are there.
