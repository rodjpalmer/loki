# API — `loki:term`

ANSI colors (16-color, 256-color, 24-bit TrueColor RGB), terminal detection & cursor control, raw keyboard input, and Text UI components (boxes, tables, horizontal rules, progress bars, spinners, prompts, and arrow-key menus). Zero extra DLLs, thread-safe; automatically enables VT100 processing and UTF-8 output on Windows. Source of truth: [`loki/term/term.odin`](../../../loki/term/term.odin).

```c
import "loki:term";

void main() {
    print(term.bold(term.green("READY")) + " " + term.rgb("truecolor", 255, 180, 60));
    print(term.box("All systems nominal", "Status", .Rounded, .Cyan));
    print(term.table(["Name", "HP"], [["Aria", term.green("95")], ["Orc", term.red("40")]]));
}
```

## Enums & Structs

- `term.Color`: `Default`, `Black`, `Red`, `Green`, `Yellow`, `Blue`, `Magenta`, `Cyan`, `White`, `BrightBlack`, `BrightRed`, `BrightGreen`, `BrightYellow`, `BrightBlue`, `BrightMagenta`, `BrightCyan`, `BrightWhite`
- `term.BoxStyle`: `Single`, `Double`, `Rounded`, `Heavy`, `Ascii`
- `term.Style`: `fg`, `bg`, `fg_r/g/b`, `has_fg_rgb`, `bg_r/g/b`, `has_bg_rgb`, `bold`, `dim`, `italic`, `underline`, `strike`, `reverse`
- `term.Key`: `string name` (`"Up"`, `"Down"`, `"Left"`, `"Right"`, `"Enter"`, `"Escape"`, `"Backspace"`, `"Tab"`, `"Delete"`, `"Home"`, `"End"`, `"PageUp"`, `"PageDown"`, `"Space"`, `"Char"`, `"Ctrl+C"`, `"EOF"`), `string text`, `bool ctrl`, `bool alt`

## Terminal Capabilities & Screen Control

Color output automatically respects `NO_COLOR`, `FORCE_COLOR`, and `is_tty()`, and can be overridden with `set_color_enabled`.

| Signature | Notes |
|---|---|
| `bool is_tty()` | `true` if stdout is an interactive terminal |
| `bool colors_enabled()` | `true` if ANSI styling is currently active |
| `void set_color_enabled(bool on)` | explicitly enable or disable ANSI escape codes |
| `int width()`, `int height()` | terminal columns and rows (falls back to `80`×`24` when piped) |
| `void write(string text)`, `void writeln(string text = "")` | direct stdout write |
| `void clear()`, `void clear_line()` | clear screen (and home cursor) or clear current line |
| `void move(int row, int col)` | move cursor to 1-based `(row, col)` |
| `void hide_cursor()`, `void show_cursor()` | toggle cursor visibility (pair with `defer term.show_cursor();`) |
| `void alt_screen(bool enter)` | enter/leave alternate screen buffer (pair with `defer term.alt_screen(false);`) |
| `void bell()` | terminal bell |
| `void full_screen(bool on)` | for a program that redraws the whole screen: the alternate screen, no cursor, and keys that aren't shown while they wait. Off again when the program ends, also after a runtime error or `sys.exit`. [`std:ui/cells`](../std/core.md#stduicells) does this for you |

## ANSI Styling & Measurement

| Signature | Notes |
|---|---|
| `Style style(Color fg = .Default, Color bg = .Default, bool bold = false, bool dim = false, bool italic = false, bool underline = false)` | build a `Style` |
| `string styled(string text, Style s)` | wrap `text` in combined SGR codes + reset |
| `string fg(string text, Color c)`, `string bg(string text, Color c)` | 16-color foreground / background |
| `string rgb(string text, int r, int g, int b)`, `string bg_rgb(string text, int r, int g, int b)` | 24-bit TrueColor |
| `string color256(string text, int code)`, `string bg256(string text, int code)` | 256-color palette (`0..255`) |
| `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white`, `gray`, `bold`, `dim`, `italic`, `underline`, `strike`, `reverse` | single-argument styling shorthands |
| `string strip_ansi(string text)` | remove ANSI CSI escape sequences |
| `int visible_width(string text)` | terminal cell width ignoring ANSI codes (handles wide Unicode/CJK/emoji) |

## Text UI Widgets & Input

| Signature | Notes |
|---|---|
| `string box(string content, string title = "", BoxStyle st = .Rounded, Color border_color = .Default, int pad_x = 1, int min_width = 0)` | ANSI-aware multiline bordered box |
| `string rule(string title = "", Color color = .BrightBlack, int w = 0)` | horizontal divider line (`w = 0` uses `width()`) |
| `string table(string[] headers, string[][] rows, BoxStyle st = .Rounded, Color header_color = .Cyan, Color border_color = .BrightBlack)` | auto-sized ANSI-aware multi-column table |
| `string progress_bar(float fraction, int bar_width = 30, string label = "", Color fill_color = .Green)` | `0.0..1.0` progress bar (`[█████░░░░░]  50%`) |
| `string spinner_frame(int tick, string label = "", Color color = .Cyan)` | Braille spinner frame (`⠋`..`⠏`) |
| `Key read_key()`, `bool key_available()` | raw single-keypress input (restores console/termios mode on return) |
| `Key wait_key(int ms)` | the next key, but waits no longer than this. Its `name` is `""` if there was none |
| `string! read_line(string prompt = "")` | reads a line from stdin (returns `.End` on EOF) |
| `bool confirm(string question, bool default_yes = true)` | interactive `[Y/n]` or `[y/N]` prompt |
| `int select(string prompt, string[] choices, Color accent = .Cyan)` | interactive arrow-key (`↑`/`↓`, `j`/`k`, `Enter`, `Esc`) menu; returns index or `-1` |
