# HOWTO — Input

There are two ways to read input. Ask whether a key is down for things that go on while it's held, such as walking. Use events for things that happen once per press, such as jumping.

The calls are in [API — `loki/sdl3`](../API/sdl3.md), [API — `sdl:input`](../API/sdl_input.md) and [API — `sdl:gamepad`](../API/sdl_gamepad.md). Each example is a whole script.

## Held Keys and the Mouse

```c
Event ev = {};
float x = 300;
float y = 200;

bool! init() { try window_open("Held", 640, 480); return true; }

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;

    if (key_down(.W)) y -= 200 * dt;
    if (key_down(.S)) y += 200 * dt;
    if (key_down(.A)) x -= 200 * dt;
    if (key_down(.D)) x += 200 * dt;
    if (mouse_down(1)) {                            // 1 left, 2 middle, 3 right
        x = mouse_x();
        y = mouse_y();
    }

    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    fill_rect(x, y, 20, 20);
    present();
    return true;
}
```

`Key` names are positions on the keyboard, not letters: `.W` is the same place on every layout.

## Events

`poll_event` fills in the event you give it, and returns `false` when there are no more. Make one `Event` and use it for all of them.

```c
Event ev = {};

bool! init() {
    try window_open("Events", 640, 480);
    text_input(true);                               // ask for Text events
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        switch (ev.type) {
            case .Quit:
                return false;
            case .KeyDown:
                if (ev.key == .Escape) return false;
                if (ev.key == .Space && !ev.repeat) print("jump");
            case .MouseDown:
                print("button", ev.button, "at", ev.x, ev.y);
            case .MouseWheel:
                print("scrolled", ev.y);
            case .Text:
                print("typed", ev.text);            // any language
        }
    }
    set_color(0, 0, 0, 255);
    clear();
    present();
    return true;
}
```

A held key sends `KeyDown` again and again. `ev.repeat` is true for the extra ones.

## Actions by Name

`std:2d/actions` puts keys, mouse and gamepad behind names, and also helps with jumps that are pressed a little early or late. See [2D games](2d-games.md).

```c
import "std:2d/actions";
import "sdl:gamepad";

Event ev = {};
actions.Map does;
float x = 300;

bool! init() {
    try window_open("Actions", 640, 480);
    does = actions.map_of();
    does.axis("move", [.A, .Left], [.D, .Right]);
    does.stick("move", .LeftX);
    does.keys("fire", [.Space]);
    does.button("fire", .West);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        does.event(ev);
    }
    does.update(dt);
    x += does.value("move") * 200 * dt;
    if (does.pressed("fire")) print("bang");

    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    fill_rect(x, 240, 20, 20);
    present();
    return true;
}
```

## Gamepads

Pads are numbered from 0. Buttons are named by position: `South` is A on an Xbox pad and Cross on a PlayStation one.

```c
import "sdl:gamepad";

Event ev = {};
float x = 300;

bool! init() { try window_open("Gamepad", 640, 480); return true; }

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .GamepadAdded) print("pad", ev.id, gamepad.name(ev.id));
        if (ev.type == .GamepadDown && ev.control == int(gamepad.Button.South)) {
            gamepad.rumble(ev.id, 0.5, 0.5, 100);
        }
    }
    if (gamepad.connected(0)) {
        x += gamepad.axis(0, .LeftX) * 300 * dt;    // -1 to 1; the dead zone is already applied
        if (gamepad.down(0, .RightShoulder)) x += 600 * dt;
    }
    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    fill_rect(x, 200, 20, 20);
    present();
    return true;
}
```

## Looking Around with the Mouse

For a first-person camera you want how far the mouse moved, not where it is. Relative mode hides the cursor and keeps it from leaving the window.

```c
import "sdl:input";

Event ev = {};
float yaw = 0;
float pitch = 0;

bool! init() {
    try window_open("Look", 640, 480);
    input.set_relative_mouse(true);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Escape) return false;
        if (ev.type == .MouseMove) {
            yaw += ev.dx * 0.1;
            pitch = clamp(pitch - ev.dy * 0.1, -89, 89);
        }
    }
    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    draw_text("yaw " + string(yaw) + " pitch " + string(pitch), 10, 10);
    present();
    return true;
}
```
