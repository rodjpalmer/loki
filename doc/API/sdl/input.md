# API — `sdl:input`

Mouse modes, cursors, modifier keys and touch. The basics (`key_down`, `mouse_x`, `poll_event`) need no import: see [sdl3.md](sdl3.md). Source of truth: [`loki/sdl3/input.odin`](../../../loki/sdl3/input.odin).

How to use it: [HOWTO — input](../../HOWTO/input.md).

```c
import "sdl:input";
```

Call these with the module's name in front: `input.shift()`. Positions are in window pixels.

## Mouse

| Signature | Notes |
|---|---|
| `void set_relative_mouse(bool on)` | hides and locks the cursor; motion keeps arriving in `Event.dx` and `dy` |
| `bool relative_mouse()` | is it on? |
| `void warp_mouse(float x, float y)` | moves the cursor |
| `void set_cursor(Cursor c)` | |
| `bool capture_mouse(bool on)` | keeps mouse events coming while dragging outside the window |

`Cursor` is one of `Default`, `Text`, `Wait`, `Crosshair`, `Progress`, `ResizeNWSE`, `ResizeNESW`, `ResizeEW`, `ResizeNS`, `Move`, `NotAllowed`, `Pointer`.

## Keyboard

| Signature | Notes |
|---|---|
| `bool shift()`, `bool ctrl()`, `bool alt()` | held right now |
| `bool gui()` | the Windows or Command key |
| `string key_name(Key k)` | what this keyboard layout calls the key: `"Q"` on AZERTY for `Key.A` |
| `void text_area(float x, float y, float w, float h)` | where the windows of an input method appear |

## Touch

The fingers on the screen now, from 0 to `touch_count() - 1`. They're also reported as `TouchDown`, `TouchUp` and `TouchMove` events.

| Signature | Notes |
|---|---|
| `int touch_count()` | |
| `float touch_x(int i)`, `float touch_y(int i)` | |
| `float touch_pressure(int i)` | 0..1 |
