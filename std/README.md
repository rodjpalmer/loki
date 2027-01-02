# std - the Loki standard collection

Reusable modules, imported with the `std:` prefix:

```c
import "std:strings";
import "std:2d/physics2d";       // reached as physics2d.
import "std:art/font";           // reached as font.
import "std:3d/shooter3d";       // reached as shooter3d.
import "std:audio/mixer";        // reached as mixer.
import t "std:timer";            // reached as t.every(...)
```

What every kind of program uses is at the top, the rest in folders. A new folder also needs a row in `STD_FOLDERS` of `loki/modules/vm.odin`, which builds `std` into the program.

## For Everything (`std/`)

| module    | what's in it |
|-----------|--------------|
| `strings` | `repeat`, `pad_left`, `center`, `starts_with`, `contains`, `count`, `trim`, `split`, `lines`, `words`, `before`, `after`, `join`, `replace`... |
| `slices`  | `index_of`, `find`, `any`, `all`, `min_by`, `equal`, `concat`, `reversed`, `inserted`, `chunks`, `shuffled` |
| `path`    | `join`, `normalise`, `base`, `dir`, `ext`, `stem`, `with_ext`, `relative`, `is_absolute`, `is_inside` |
| `set`     | `Set<T>` with `add`, `has`, `remove`, `items`, `union`, `intersect`, `except`; `of` |
| `queue`   | `Queue<T>`, and `PriorityQueue<T>` for path finding and schedules |
| `signal`  | `Signal<T>` with `connect`, `once`, `disconnect`, `emit` |
| `iter`    | lazy steps on what a function with `yield` returns: `of`, `range`, `where`, `each`, `take`, `skip`, `take_while`, `chain`, `zip`, `chunks`; `all`, `count`, `fold` |
| `coro`    | scripts that wait, for cutscenes and enemies: `wait`, `until`, `over`, `all`, `any`; a `Group` runs them, a `Task` can be cancelled |
| `vec2`    | `Vec2` with `add`, `sub`, `scale`, `dot`, `length`, `angle`, `normalized`, `rotated`, `reflect`, `str`; `of`, `zero`, `from_angle`, `distance`, `lerp`, `move_toward` |
| `vec3`    | `Vec3` with the same and `cross`, `project`, `reject`, `rotated` around an axis; `up`, `right`, `forward`, `from_angles` |
| `spline`  | smooth `Curve`s through points, and `Path`s with even steps, directions, `nearest`, `turn` and `bank` |
| `timer`   | `Timer` with `tick`, `reset`, `progress`, `remaining`; `every`, `after` |
| `tween`   | game feel: a `Tween` along a curve, a `Spring`, a `Clock` that stops at hits and slows down, a `Flash` |
| `lasm`    | programmatic emitter for Loki VM bytecode (`.lasm`): `module()`, `Fn`, `Module`, `quote`, `num_f` |

## Living Things (`std/life/`)

| module             | what's in it |
|--------------------|--------------|
| `life/fauna`       | procedural 3D animals & wildlife over `std:3d/rig` + `loki:sdf` (LBS skinning, 5 body plans, 25 legacy presets with painted coats, LOD 0–2 and behaviours); optional taxonomy mapping in `demo/fauna_taxa` |
| `life/genes`       | how genes work for any kind of life: a struct with tags (`@bits`, `@choice`, `@wheel`...) is a chromosome of 64 bits; `cross`, `mutate`, `evolve`, `likeness`, hex and ACGT |
| `life/fauna_genes` | 192-bit 3-chromosome procedural genetics (`body`, `coat`, `behavior`) for `std:life/fauna` & `std:art/shiny`: lossless encode/decode, hex/ACGT codons, breeding, mutation, evolution |
| `life/humanoid` | people from a `Spec` or 10 presets, with faces, hair, beards, clothes and what they carry; `animate`, wandering `Agent`s |
| `life/humanoid_genes` | those people from three `u64`s: breeding, mutation, `describe` |
| `life/texture_genes` | textures from three `u64`s for `loki:texture`: sixteen families from soil to liquid, `random`, `breed`, `mutate`, `describe`, `to_spec`; optional named genomes in `prefab/texture/genes`. Explicit construction is in `art/texture_surface` |
| `life/flora_genes` | plants from three `u64`s for `life/foliage` and `3d/groundcover`: sixteen kinds, `random`, `breed`, `suits`; named genomes in `prefab/flora` |
| `life/building_genes` | buildings from three `u64`s: sixteen uses, 32 cultures; `random`, `plain`, `moved`, `neighbour`, `breed`, `to_spec`; optional named genomes in `prefab/building`. Explicit construction is in `3d/building`, with regional house starting points in `prefab/building/houses.toml` and `prefab/houses` |
| `life/biome` | whole worlds from three `u64`s: land, water, species, weather, a town; `random`, `preset`, `breed`, `to_code`, `Atlas` |
| `life/tufts`       | the shapes of small plants: blades, leaves, ears |
| `life/foliage`     | procedural 3D L-system trees, plants, fronds, coral, mushrooms, and bark/leaf textures |

## Pictures and Letters (`std/art/`)

| module        | what's in it |
|---------------|--------------|
| `art/shiny`   | recipes for generated textures (`loki:texture`): stone, bricks, wood, rust, lava, circuits, neon... |
| `art/color`   | mix, lighten, turn and name colours, as `0xRRGGBB` or three floats |
| `art/sprites` | pixel art without files: from `text`, drawn by code, or a `monster`, `ship` or `item` from a seed; `shaded`, `outlined`, `dyed`, `limited` to a palette; a `sheet` of many |
| `art/font`    | letters made by code: a `face(size, look)` with `draw`, `center`, `right`, `width`, `wrap`; weight, width, slant, outline and shadow |

## For Every Kind of Game (`std/game/`)

| module         | what's in it |
|----------------|--------------|
| `game/actions` | named actions from keys, mouse and gamepad: `keys`, `axis`, `stick`, `pressed`, `value`, `take`, `label`; `grace` for the moment after an edge |
| `game/scene`   | title, game, pause and game over: a `Stage` with fades and one on top of the other, and a `Menu` for keys, mouse and gamepad |
| `game/saves`   | settings, high scores and saved games: a `Store` with `load`, `save`, `names`, that survives missing and damaged files; `Scores` |
| `game/procgen` | maps from a seed: `rooms` and corridors, `caves`, `mines`, all of it reachable; `scatter` for props and enemies, `steps`, start and goal; `points` without cells |
| `game/nav`     | finding the way on a grid: `route` (A*), a `Flow` for crowds that chase or flee, `Eyes` for what is seen and remembered, `line`, `sees` |
| `game/weather` | the hour, seasons, sun and moon, weather with rain, snow and storms, and its colours: `weather(climate, seed)`, `sun_at`, `hour_at`. Needs no window |

## The Real World (`std/earth/`)

| module          | what's in it |
|-----------------|--------------|
| `earth/geo`     | places on the earth: `distance`, `length` of a way, the map of the web (`spot`, `place`, `tile_at`), `written` |
| `earth/tiles`   | squares of web maps, fetched politely and kept: `store`, `fetch` a region, `read`; needs no window |
| `earth/terrain` | how high the ground is anywhere: `height`, `profile` of a way, `climb`, a `grid` for a game |
| `earth/places`  | finds places by their names |
| `earth/nature`  | what grows and lives in a region, as a biome: `kit`, `site` |
| `earth/region`  | pieces of the real world for games, from files: heights, land cover, water, roads, buildings, names and more |
| `earth/slippy`  | a map of the world from web tiles, to drag and zoom: `Pin`s, `Track`s, `read_gpx`; a view for a window or `loki:ui` |

## Terminals and Windows (`std/ui/`)

| module         | what's in it |
|----------------|--------------|
| `ui/forms`     | asks for the fields of a struct, or for any list of values, in the terminal: `edit`, `Form`; checks them by the tags of the fields |
| `ui/forms_ui`  | the same forms in a window |
| `ui/cells`     | a grid of letters and coloured squares, for games and tools that run in a terminal (`play`) and in a window |
| `ui/cells_ui`  | shows such a grid in a window: `player` |
| `ui/tui`       | themed boxes, tables, menus and bars for the terminal |
| `ui/themes_ui` | reusable painter and theme combo dropdown for `loki:ui` apps: `switcher()`, `apply(ctx)`, `draw(ctx)`, `draw_row(ctx)` |
| `ui/vector_ui` | shows a drawing of `loki:vector` in a window: zoom, looking around, clicks |

## Audio (`std/audio/`)

| module        | what's in it |
|---------------|--------------|
| `audio/mixer` | buses for `loki:audio` (`MUSIC`, `AMBIENCE`, `SFX`, `LOUD`, `UI`), tracks with fixed numbers, `play`, `muffle`, `set_indoors`, `set_paused`, `set_listener` |
| `audio/sfx`   | arcade sounds in one call: `play(.Jump)`, `play_at(.Hit, pos, view)`; 17 kinds, variations by seed, and `Sound` recipes of your own |
| `audio/score` | music as text for `loki:audio`: `hits`, `stabs`, `chord`, `line`, `roll`, `plays` |
| `audio/vis`   | theme-aware audio visualization plugins (`Spectrum`, `Scope`, `Mirror`, `Radial`, `Vector`, `Meters`, `Waterfall`) and `Rack` switcher |

## 2D Games (`std/2d/`)

| module           | what's in it |
|------------------|--------------|
| `2d/camera2d`    | the camera of a 2D game: `side_on`, `top_down`, `locked`; follows, looks ahead, zooms, shakes, stays in bounds; parallax layers; screen to world and back |
| `2d/physics2d`   | boxes, circles and maps of tiles for 2D games: a `Body` that slides and stands, `Block`s that carry it, rays, `roll` for balls, a `Grid` for crowds |
| `2d/particles2d` | sparks, dust, smoke, debris and more for 2D games: `burst`, `spray`, `trail`; 13 kinds, and `Look`s of your own |
| `2d/popups`      | numbers and words that rise and fade: `add`, and `tally` for coins that come quickly |

## 3D Games (`std/3d/`)

| module           | what's in it |
|------------------|--------------|
| `3d/camera3d`    | cameras for `sdl:g3d`: `first_person`, `third_person`, `chase`, `flight`, `cockpit`, `orbit`, `isometric`, `top_down`...; a `Rig` that follows, glides, shakes and stays out of walls; `pick` |
| `3d/player3d`    | how things move in 3D: a `Walker` (first and third person: running, jumping, climbing, swimming...), a `Pilot` and a `Racer`, each from the basics to everything |
| `3d/grid3d`      | maps of `std:game/procgen` as rooms in 3D: walls, ceilings, pillars, sliding doors, lamps; `move`, `ray` and `sees` in them |
| `3d/shooter3d`   | data-driven 3D weapons (hitscan, beams, projectiles, 27 presets, homing, charge-up, alt-fire/Shock Combo, configurable 3D renderer & `std:audio/mixer` audio) |
| `3d/weapons`     | animated 3D first-person weapon viewmodels (Left/Center/Right handedness, ADS zoom, recoil, reload, switch, walk bob, procedural parts & custom hooks) |
| `3d/groundcover` | grass, rushes, reeds, flowers and more on the ground around the camera, in the wind |
| `3d/water`       | lakes and seas for `sdl:g3d`: `pond`, `lake`, `sea`, `storm`, `swamp`; a `Surface` around the camera that knows its depth, and `height` of the waves to float on |
| `3d/sky`         | shows and sounds `weather` with `sdl:g3d`: `update`, `apply`, `draw_weather`, `attach_audio` |
| `3d/world`       | the frame of a 3D game: `open`, `update`, `render(camera, Scene{...})` with shadows, mirror, weather and bloom |
| `3d/rig`         | bone trees, quaternions, `Mat4`, FK, 2-bone IK, foot planting, look-at, squash/stretch, breathing, recoil, humanoid & animal gaits |

Built-ins such as `sqrt`, `clamp`, `char_count` and `upper` need no import:
they are part of every module.

## Your own collections

Any folder of `.loki` files can be a collection. The `loki` runner takes
`-collection:name=dir`; a host calls `loki.vm_add_collection(vm, "name", "dir")`.
Then `import "name:module";` loads `dir/module.loki`. Subfolders work too:
`import "name:ai/pathfinding";` is reached as `pathfinding.`.
