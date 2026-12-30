# HOWTO — Window and the Frame Loop

A game is a script with a `frame` function. The runner calls it again and again until it returns `false`. The functions the runner looks for are in [API — Runner](../API/runtime/runner.md).

Each example is a whole script. Run it with `loki name.loki`. `loki -init -game critter` makes a folder with one to begin with, and `loki critter` runs it.

## The Smallest Game

Open the window in `init`. The runner doesn't do it for you, and drawing without a window is a runtime error.

```c
Event ev = {};

bool! init() {
    try window_open("My game", 800, 600);           // an error is printed, and ends the program
    return true;                                    // so does false, without a message
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;         // the window's close button
        if (ev.type == .KeyDown && ev.key == .Escape) return false;
    }

    set_color(20, 20, 80, 255);
    clear();
    present();                                      // shows what you drew
    return true;                                    // keep going
}
```

Call `poll_event` every frame, even if you don't use the events. Otherwise the window stops responding.

## Moving Things

`dt` is the time since the last frame in seconds. Multiply speeds by it, and they stay the same at any frame rate.

```c
Event ev = {};
float x = 100;
float speed = 200;                                  // pixels a second

bool! init() { try window_open("Move", 800, 600); return true; }

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;

    if (key_down(.Right)) x += speed * dt;
    if (key_down(.Left)) x -= speed * dt;

    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 200, 0, 255);
    fill_rect(x, 280, 40, 40);
    present();
    return true;
}

void shutdown() { print("bye"); }                   // optional: runs last
```

## A Fixed Rate for Game Logic

`tick` runs 60 times a second however fast frames come, which suits physics and rules that must always play out the same way. Draw in `frame`, and use `tick_alpha` to smooth what moves between two ticks.

```c
Event ev = {};
float x = 0;
float last_x = 0;

bool! init() {
    set_tick_rate(30);                              // the default is 60
    try window_open("Ticks", 800, 600);
    return true;
}

void tick() {
    last_x = x;
    x += 5;
    if (x > 800) { x = 0; last_x = 0; }
}

bool frame(float dt) {
    while (poll_event(ev)) if (ev.type == .Quit) return false;
    set_color(0, 0, 0, 255);
    clear();
    set_color(255, 255, 255, 255);
    fill_rect(lerp(last_x, x, tick_alpha()), 280, 40, 40);
    present();
    return true;
}
```

## Frame Rate

Frames follow the display's refresh rate (vsync). To cap them instead, call `set_fps(30)` in the script or run `loki -fps:30 name.loki`. `set_fps(0)` goes back to vsync, and `fps()` tells you the measured rate.

## Changing Code While It Runs

Save the script and the game carries on with the new code. Globals keep their values, and `init` doesn't run again. After a runtime error the game waits for you to fix the script and save it.
