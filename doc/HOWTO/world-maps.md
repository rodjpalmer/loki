# HOWTO — Maps of the World

[`std:earth/slippy`](../API/std/earth.md) shows a map that you drag and zoom, with pins and tracks on it. [`std:earth/geo`](../API/std/earth.md#stdearthgeo) reckons with places and works without a window. `loki apps/atlas` is a whole program with both.

## Show One

```c
import "std:earth/geo";
import "std:earth/slippy";
import "std:earth/tiles";

slippy.View world;

void! init() {
    try window_open("Berlin", 900, 600);
    world = slippy.view(tiles.streets(), "my-program/1.0 (me@example.com)");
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

## How High It Is

[`std:earth/terrain`](../API/std/earth.md#stdearthterrain) knows the height of the ground everywhere. It needs no window, so it works in a tool too:

```c
terrain.Terrain land = terrain.open("my-program/1.0 (me@example.com)");
print(try land.height(geo.Place{47.4211, 10.9853}));                        // 2936: the Zugspitze
terrain.Climb c = terrain.climb(try land.profile(walk.tracks[0].way));
print(format("{:.0f} m up, {:.0f} m down", c.up, c.down));
```

`grid` gives a piece of the real world for a game, in metres from its middle:

```c
terrain.Grid g = try land.grid(geo.Place{47.42, 10.98}, 8000, 257);         // 8 by 8 km
float under = g.at(player.x, player.z);
```

These wait for the network the first time. In a program with a window, call `land.ready(places)` each frame until it is true, as `apps/atlas` does.

## A Piece of the World for a Game

A game should not ask servers while it runs. [`apps/geofetch`](../../apps/geofetch/geofetch.loki) fetches a region once, with roads, houses, woods and water, into files that you put into `assets`:

```
loki apps/geofetch                                                        a map to choose on
loki apps/geofetch -- 47.42,10.98 --size 20 --name Zugspitze --out mygame/assets/zugspitze
loki apps/geofetch -- Garmisch --full --out mygame/assets/garmisch        with trees, plants, rock and a picture
loki apps/geofetch -- info mygame/assets/garmisch                         what is in it, and whom to credit
loki apps/geofetch -- picture mygame/assets/garmisch map.png              a map of it
```

A chunk is a tenth of a degree, up to 11 km, takes about 20 seconds and 0.6 to 4 MB, most of it for a big city or the picture. If a server was busy, the same command again fetches only what is missing. `--only roads,buildings` makes these layers again, and `--layer rock=none` leaves one out.

[`std:earth/region`](../API/media/regions.md) reads them, in metres from the middle of the region:

```c
region.Region here = try region.open("zugspitze");
float under = here.height(player.x, player.z);
for (region.Chunk c : here.around(player.x, player.z, 3000)) {
    region.Things houses = try c.things("buildings");
    for (int i : 0..houses.count) {
        float tall = houses.number(i, "height");                            // not known for most
        build_house(here.line(c, houses, i, 0), is_nan(tall) ? 7.0 : tall);
    }
    region.Grid ground = region.painted(try c.things("cover"), 256, 256);   // what the ground is, as fine as you need
}
for (string s : here.credits()) print(s);                                   // has to be seen somewhere in the game
```

Trees of the right sort: [`std:earth/nature`](../API/std/earth.md#stdearthnature) reads the climate and the species, and gives a [biome](../API/std/life.md#stdlifebiome) with a plant for each. Where they stand says the kind of the ground, such as `needle forest`:

```c
biome.Kit k = nature.kit(here);
for (biome.Plant p : k.trees) {
    foliage.Plant tree = flora_genes.build(p.genome, 1, 2);                 // meshes: tree.wood, tree.leaves
    float scale = p.tall / tree.height;                                     // as high as it grows there
    bool needles = flora_genes.kind(p.genome) == .Conifer;
}
```

The region needs the layers for it: `--full`, or `--layer species=gbif --layer animals=gbif`. Without them the trees are those that are usual in its climate. If you have models of your own, look for one by the `latin` name in the layer `species`, then by `genus`, then `family`.

Animals: the layer `animals` has what people have seen there, by `latin`, `genus` and `family` with how often (`seen`). `fauna.preset_for(name)` of [`std:life/fauna`](../API/std/life.md#stdlifefauna) finds a body for each. `apps/explorer/wildlife.loki` makes herds and flocks of them.

## Fly over It

[`apps/explorer`](../../apps/explorer/explorer.loki) has any region to fly over, walk, drive and sail in. It comes with the Zugspitze, and finds others in its folder `state/places`:

```
loki apps/geofetch -- Sydney --size 20 --name Sydney --out apps/explorer/state/places/sydney
loki apps/explorer sydney
loki apps/explorer zugspitze fly 47.459,10.969                           without the title, and begins there
loki apps/explorer zugspitze walk                                    on foot; or: car, boat
```

`country.loki` there shows how to read a region into maps that are quick to ask, and `settle.loki` how to build land, trees, houses, roads and lakes from them, near and far.

## Another Map

`tiles.outdoors()` has hills and contour lines, and `tiles.from_space()` is what satellites saw. Any server with tiles of 256 pixels works:

```c
tiles.Source mine = tiles.Source{.id = "mine", .name = "Mine", .url = "https://tiles.example.com/{z}/{x}/{y}.png", .credit = "© somebody", .most = 18};
world.set_source(mine);
```

Look up what its owners allow. Most want their credit seen, which the map does, and nobody wants whole regions fetched.

## Beside Buttons

In a program with [`loki:ui`](../API/media/ui.md) the map is a widget, `world.widget(ctx, dt, 400)`. Or it fills the window and the widgets lie on top: `world.show(0, 0, w, h, dt, ctx.wants_mouse)` leaves the mouse to them.
