# HOWTO — Title, Pause and Menus

A game is more than its levels: it begins with a title, it can be paused, and it ends. [`std:game/scene`](../API/std/game.md#stdgamescene) keeps track of which of them is on, fades from one to the next, and has menus for keys, mouse and gamepad. `apps/platformer` uses all of it, `examples/2d/sdl/sdl.loki` is the shortest whole game with it, and `apps/roguelike`, `apps/loderunner`, `apps/speed`, `apps/noise_fly` and `apps/daft` have their titles, pauses and ends from it too.

## Which One is On

Give your places an `enum`. A `Stage` knows the one that is on.

```c
import "std:art/font";
import "std:game/scene";

enum Place { Title, Game, Pause, Over }

Event ev = {};
scene.Stage<Place> stage;
scene.Menu menu;
font.Face small;
font.Face large;
bool quit;
int speed = 3;
float x;                        // the whole game: a ball that must not reach the right edge
int score;

bool! init() {
    try window_open("Stop the ball", 960, 540);
    small = font.face(26);
    large = font.face(72, font.look() with { weight = 0.15 }, "Stop the ballPausedOver");
    stage = scene.stage<Place>(.Title);
    if (stage.update(0)) enter();                       // a frame may come before the first tick
    return true;
}

// Something new is on, and everything is dark
void enter() {
    switch (stage.now) {
        case .Title: title_menu();
        case .Game:  x = 0; score = 0;
        case .Over:
            menu = scene.menu(small);
            menu.add("play", "Once more");
            menu.add("title", "Enough");
    }
}

void title_menu() {
    menu = scene.menu(small);
    menu.add("play", "Play");
    menu.range("speed", "Speed", speed, 1, 9);
    menu.add("quit", "Quit");
}

void tick() {
    float dt = 1.0 / 60;
    if (stage.update(dt)) enter();
    if (stage.leaving) return;                          // on its way to somewhere else
    if (stage.now == .Game) {
        x += speed * 100 * dt;
        if (x > window_width()) stage.go(.Over);
        return;
    }
    switch (menu.update(dt)) {                          // "" as long as nothing was chosen
        case "play":  stage.go(.Game);
        case "speed": speed = menu.value("speed");
        case "title": stage.go(.Title);
        case "back":  if (stage.now == .Pause) stage.close();
        case "quit":  quit = true;
    }
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type != .KeyDown || stage.now != .Game || stage.leaving) continue;
        if (ev.key == .Space) { score++; x = 0; }
        if (ev.key == .Escape) {
            stage.open(.Pause);                         // on top of the game, at once
            menu = scene.menu(small);
            menu.add("back", "Continue");
            menu.add("title", "Give up");
            menu.open();                                // so that this Escape doesn't close it again
        }
    }
    if (quit) return false;
    set_color(38, 44, 70, 255);
    clear();
    float mid = window_width() / 2;
    if (stage.shows(.Game)) {                           // below the pause, too
        set_color(255, 140, 80, 255);
        fill_circle(x, 270, 20);
        small.draw(format("Space stops it: {}", score), 20, 20);
    }
    switch (stage.now) {
        case .Title: large.center("Stop the ball", mid, 100, 0xffe26e);
        case .Pause: large.center("Paused", mid, 100);
        case .Over:  large.center("Over", mid, 100); small.center(format("{} times", score), mid, 190);
    }
    if (stage.now != .Game) menu.draw(mid, 270);
    stage.draw();                                       // last: the fade
    present();
    return true;
}
```

- `go` fades out, changes, and fades in. `update` returns `true` once in between: that is the place to load a level, as nobody sees it.
- `go` to the place that is already on begins it again: the next level, or a restart.
- `open` puts one on top without a fade, and `close` takes it away. The one below stays as it was, if you don't move it on: only `stage.now` should get time and keys.
- While `stage.leaving`, take no input, or a second key press comes in between.

## Fades

`scene.stage<Place>(.Title, .Iris)` closes a circle, `.Wipe` goes from left to right, and `.Fade` just gets dark. `stage.seconds` and `stage.color` change them.

The circle can close around the hero. Tell it where the hero is before `stage.draw()`, as a part of the window: `stage.eye = vec2.of(p.x / v.w, p.y / v.h)`, with `p` from the `to_screen` of the camera's view.

## Menus

| | |
|---|---|
| `menu.add("play", "Play")` | an entry to press |
| `menu.range("music", "Music", 8, 0, 10)` | a number: left and right change it |
| `menu.onoff("shake", "Shaking", true)` | `menu.on("shake")` |
| `menu.choice("level", "Level", ["Hill", "Cave"])` | `menu.value("level")` is 0 or 1 |

`update` returns the first text of the entry that was pressed or changed, and `"back"` for Escape or the gamepad's East button. Give an entry that isn't there yet `menu.entry("load").off = true`.

- It listens to the arrow keys and WASD, Return and Space, the D-pad, the left stick and South, and to the mouse. `menu.does` is a `Map` of [`std:game/actions`](2d-games.md#things-for-the-player-to-press), with the names "up", "down", "less", "more", "ok", "back" and "click", if you want others.
- For sounds: `if (menu.moved) sfx.play(.Blip);`, and `.Confirm` when `update` returned something.
- A key that chooses "Continue" may also be the one that jumps. After `stage.close()`, forget it: `does.take("jump", 1)`.
- A menu keeps its values, but a new one doesn't know the old ones: keep settings in variables of your own, and give them to each menu that shows them. [`std:game/saves`](file-io.md#settings-and-saved-games) keeps them until the next time.

## In a 3D game

It is the same: draw the menu and `stage.draw()` after the picture, before `present()`. What a 3D game has to stop as well:

```c
bool paused = stage.now == .Pause;
float step = paused ? 0.0 : min(dt, 0.05);      // for all that moves in the game
input.set_relative_mouse(stage.now == .Game);   // when it changes: a menu needs the pointer
w.paused = paused;                              // the World of std:3d/world: hours and weather
mixer.set_paused(paused);                       // the music goes on, as if from another room
w.update(min(dt, 0.05), cam);                   // not `step`: this also mixes the sound
```

- Behind a title, let the game play itself: the autopilot of `apps/noise_fly` flies, and `apps/speed` races computer pilots.
- `case .FocusLost:` is a good moment to open the pause.
- If your game has a file called `scene.loki`, give the module another name: `import stages "std:game/scene";`, and then `stages.Stage<Place>`.
