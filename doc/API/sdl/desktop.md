# API — `sdl:desktop`

The clipboard, message boxes, file dialogs, the window's place on the screen, and facts about the system. Source of truth: [`loki/sdl3/desktop.odin`](../../../loki/sdl3/desktop.odin).

```c
import "sdl:desktop";
```

Call these with the module's name in front: `desktop.set_fullscreen(true)`.

## Clipboard

| Signature | Notes |
|---|---|
| `string clipboard()` | its text |
| `void set_clipboard(string text)` | |
| `bool has_clipboard()` | |
| `bool may_use_clipboard()` | `false` in a [bundle](../runtime/fenrir.md) that didn't ask for it, or was refused. Then `clipboard()` gives `""`, and `set_clipboard` is a runtime error: ask this first |

## Message Boxes

These wait for an answer. `MessageKind` is `Info`, `Warning` or `Error`.

| Signature | Notes |
|---|---|
| `void message(MessageKind kind, string title, string text)` | |
| `int ask(MessageKind kind, string title, string text, string[] buttons)` | the button's index, -1 if closed |

## File Dialogs

These don't wait. They return an id, and the choice arrives later as a `Dialog` event with that `id`: `Event.text` holds the paths, one per line, or `""` if cancelled. Patterns look like `"png;jpg"`; `""` is any file.

| Signature | Notes |
|---|---|
| `int open_file_dialog(string filter_name, string patterns, bool many)` | `many`: allow several files |
| `int save_file_dialog(string filter_name, string patterns, string default_path)` | |
| `int folder_dialog(bool many)` | |

A script that is [locked](../runtime/bastion.md) needs the rule `desktop` to show them. A [bundle](../runtime/fenrir.md#files-of-the-user) doesn't, and may use exactly what the user picks: files to read and write, folders to read.

## Window

| Signature | Notes |
|---|---|
| `void set_fullscreen(bool on)`, `bool fullscreen()` | borderless, at the desktop's resolution |
| `void set_window_size(int w, int h)`, `void set_min_size(int w, int h)` | |
| `void set_window_position(int x, int y)`, `void center_window()` | |
| `void set_resizable(bool on)`, `void maximize()` | |
| `void set_opacity(float opacity)` | 0..1 |
| `void! set_icon(string image_path)` | |
| `int pixel_width()`, `int pixel_height()` | more than `window_width()` on high-DPI screens |

## Display

The one the window is on.

| Signature | Notes |
|---|---|
| `int display_width()`, `int display_height()` | |
| `float display_scale()` | the desktop's zoom: 1.0, 1.5, 2.0 |
| `float refresh_rate()` | Hz, 0 if unknown |

## System

| Signature | Notes |
|---|---|
| `void! open_url(string url)` | in the default browser |
| `string platform()` | `"Windows"`, `"macOS"`, `"Linux"` |
| `string locale()` | `"en_AU"`, `"fr"`; `""` if unknown |
| `int battery()` | percent, -1 if unknown or there is none |
| `bool on_battery()` | |
