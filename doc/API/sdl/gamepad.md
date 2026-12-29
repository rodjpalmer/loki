# API — `sdl:gamepad`

Xbox, PlayStation, Switch and other controllers. Source of truth: [`loki/sdl3/gamepad.odin`](../../../loki/sdl3/gamepad.odin).

How to use it: [HOWTO — input](../../HOWTO/input.md).

```c
import "sdl:gamepad";
```

Call these with the module's name in front: `gamepad.down(0, .South)`. Up to 8 pads are numbered 0 to 7 in the order they connect. A pad keeps its number until it's unplugged.

| Signature | Notes |
|---|---|
| `int count()` | connected pads |
| `bool connected(int pad)` | |
| `string name(int pad)` | |
| `bool down(int pad, Button b)` | held right now |
| `float axis(int pad, Axis a)` | sticks -1..1, where down is +1; triggers 0..1 |
| `void set_deadzone(float d)` | sticks read 0 below this. Default 0.15 |
| `bool rumble(int pad, float low, float high, int ms)` | strengths 0..1 |
| `bool set_led(int pad, int r, int g, int b)` | |

## Enums

```c
enum Button {
    South, East, West, North, Back, Guide, Start, LeftStick, RightStick,
    LeftShoulder, RightShoulder, Up, Down, Left, Right, Misc1,
    RightPaddle1, LeftPaddle1, RightPaddle2, LeftPaddle2, Touchpad,
}

enum Axis { LeftX, LeftY, RightX, RightY, LeftTrigger, RightTrigger }
```

Face buttons are named by position: `South` is A on an Xbox pad and Cross on a PlayStation one.

## Events

`poll_event` reports `GamepadAdded`, `GamepadRemoved`, `GamepadDown`, `GamepadUp` and `GamepadAxis`. `Event.id` is the pad, `Event.control` the button or axis as an `int`, and `Event.value` the axis position.
