# HOWTO — Maps of the World

[`std:slippy`](../API/media/maps.md) shows a map that you drag and zoom, with pins and tracks on it. [`std:geo`](../API/media/maps.md#stdgeo) reckons with places and works without a window. `loki apps/atlas` is a whole program with both.

## Show One

```c
import "std:geo";
import "std:slippy";

slippy.View world;

void! init() {
    try window_open("Berlin", 900, 600);
    world = slippy.view(slippy.streets(), "my-program/1.0 (me@example.com)");
    world.go(geo.Place{52.52, 13.405}, 12);
}

bool frame(float dt) {
    Event e = {};
    while (poll_event(e)) {
        if (e.type == .Quit) return false;
        world.feed(e);
    }
    world.show(0, 0, window_width(), window_height(), dt);
    present();
    return true;
}

void shutdown() { world.close(); }
```

The wheel, a double click and dragging work by themselves. The second argument of `view` tells those who run the server which program asks and how to reach you. They can block programs that don't.

## Pins and Clicks

```c
world.pins.push(slippy.Pin{.at = geo.Place{52.5163, 13.3777}, .name = "Brandenburg Gate", .color = 0xd6336c});

if (world.clicked_pin != null) print(world.clicked_pin.name);
else if (world.clicked) print(geo.written(world.mouse));
```

## A Walk from a File

Phones and watches write GPX files. This shows one, as large as fits:

```c
slippy.Gpx walk = try slippy.read_gpx(try app.system.read_text("walk.gpx"));
for (slippy.Track t : walk.tracks) world.tracks.push(t);
world.look_at(walk.places());
print(walk.name, geo.written_length(geo.length(walk.tracks[0].way)));
```

## Another Map

`slippy.outdoors()` has hills and contour lines, and `slippy.from_space()` is what satellites saw. Any server with tiles of 256 pixels works:

```c
slippy.Source mine = slippy.Source{.id = "mine", .name = "Mine", .url = "https://tiles.example.com/{z}/{x}/{y}.png", .credit = "© somebody", .most = 18};
world.set_source(mine);
```

Look up what its owners allow. Most want their credit seen, which the map does, and nobody wants whole regions fetched.

## Beside Buttons

In a program with [`loki:ui`](../API/media/ui.md) the map is a widget, `world.widget(ctx, dt, 400)`. Or it fills the window and the widgets lie on top: `world.show(0, 0, w, h, dt, ctx.wants_mouse)` leaves the mouse to them.
