# HOWTO — A Game on a Grid, in the Terminal and in a Window

Snake, a roguelike or a file browser need no pictures: a grid of letters and coloured squares is enough. With `std:ui/cells` you write such a program once, and it runs in a terminal and in a window. The calls are in [API — `std:ui/cells`](../API/std/core.md#stduicells).

`examples/ui/cells` has a menu, Snake and falling blocks: `loki examples/ui/cells` in the terminal, `loki examples/ui/cells/window.loki` in a window.

## The Game

The game is a class with two methods. It knows nothing about where it is shown. Put it into a file of its own, here `walk.loki`:

```c
import "std:ui/cells";

class Walk {
    int x, y;

    bool update(float dt, string[] keys) {
        for (string k : keys) {
            switch (k) {
                case "Left": x--;
                case "Right": x++;
                case "Up": y--;
                case "Down": y++;
                case "Escape": return false;            // the end
            }
        }
        x = clamp(x, 1, 38);
        y = clamp(y, 1, 18);
        return true;
    }

    void draw(cells.Grid g) {                           // the grid is empty each time
        g.box(0, 0, g.w, g.h, 0x5080C0);
        g.center(0, " Walk ", 0xFFFFFF);
        g.put(x, y, '@', 0xFFD040);
    }
}
```

## In the Terminal

```c
import "std:ui/cells";
import "walk.loki";

void! main() { try cells.play(walk.Walk{ .x = 5, .y = 5 }, 40, 20); }
```

Ctrl+C always ends it, and the terminal is as it was before, also after a runtime error.

## In a Window

```c
import "std:ui/cells_ui";
import "walk.loki";

cells_ui.Player player;
void! init() { player = try cells_ui.player(walk.Walk{ .x = 5, .y = 5 }, 40, 20, "Walk"); }
bool frame(float dt) { return player.frame(dt); }
```

These are two programs, as one that imports `std:ui/cells_ui` needs SDL3 and a terminal has none.

## Keys

`keys` has the keys that were pressed since the last `update`, in their order. One that is held comes again and again, first after a pause, as in a text field.

A terminal doesn't tell when a key is let go, so the grid doesn't either. For a game that moves a little in each step, keep the direction and let a key change it, as Snake does. A game in which you hold a key to run is better made with [`std:game/actions`](input.md).

If two quick presses must both count, keep them in a list and take one for each step: `examples/ui/cells/snake.loki` does this with its turns.

## Squares

A cell is twice as high as wide. There are two ways to get a square:

- `g.pixel(x, y, color)` colours half a cell. A grid of 40 x 20 has 40 x 40 of them. Snake is made of these.
- Two cells side by side, `g.fill(x * 2, y, 2, 1, color)`, are larger, and have room for letters. The falling blocks are made this way.

## Colours

`g.theme(themes.nord())` takes the colours of a theme, and the fields of the [palette](../API/media/themes.md) are the colours for everything else. See `look` in the examples.

## Tests

A grid needs no screen, so a test can press keys and look at the result:

```c
test "it stops at the wall" {
    Walk w = Walk{ .x = 2, .y = 5 };
    for (int i = 0; i < 9; i++) w.update(0.03, ["Left"]);
    cells.Grid g = cells.grid(40, 20);
    w.draw(g);
    assert(g.at(1, 5) == '@');
}
```

## Among Other Widgets

A `View` draws a grid anywhere in a window, also between the widgets of `loki:ui`:

```c
view.show(grid);                // only what changed is drawn again
...
ctx.label("Blocks");
view.widget(ctx);
```
