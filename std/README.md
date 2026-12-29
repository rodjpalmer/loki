# std - the Loki standard collection

Reusable modules, imported with the `std:` prefix:

```c
import "std:strings";
import "std:vec2";
import t "std:timer";     // reached as t.every(...)
```

| module    | what's in it |
|-----------|--------------|
| `strings` | `repeat`, `pad_left`, `center`, `starts_with`, `contains`, `count`, `trim`, `split`, `lines`, `words`, `before`, `after`, `join`, `replace`... |
| `slices`  | `index_of`, `find`, `any`, `all`, `min_by`, `equal`, `concat`, `reversed`, `inserted`, `chunks`, `shuffled` |
| `path`    | `join`, `normalise`, `base`, `dir`, `ext`, `stem`, `with_ext`, `relative`, `is_absolute`, `is_inside` |
| `set`     | `Set<T>` with `add`, `has`, `remove`, `items`, `union`, `intersect`, `except`; `of` |
| `queue`   | `Queue<T>`, and `PriorityQueue<T>` for path finding and schedules |
| `signal`  | `Signal<T>` with `connect`, `once`, `disconnect`, `emit` |
| `vec2`    | `Vec2` with `add`, `sub`, `scale`, `dot`, `length`, `angle`, `normalized`, `rotated`, `reflect`, `str`; `of`, `zero`, `from_angle`, `distance`, `lerp`, `move_toward` |
| `vec3`    | `Vec3` with the same and `cross`, `project`, `reject`, `rotated` around an axis; `up`, `right`, `forward`, `from_angles` |
| `shiny`   | recipes for generated textures (`loki:texture`): stone, bricks, wood, rust, lava, circuits, neon... |
| `groundcover` | grass, rushes, reeds, flowers and more on the ground around the camera, in the wind |
| `water` | lakes and seas for `sdl:g3d`: `pond`, `lake`, `sea`, `storm`, `swamp`; a `Surface` around the camera that knows its depth, and `height` of the waves to float on |
| `foliage` | procedural 3D L-system trees, plants, fronds, coral, mushrooms, and bark/leaf textures |
| `actions` | named actions from keys, mouse and gamepad: `keys`, `axis`, `stick`, `pressed`, `value`, `take`, `label`; `grace` for the moment after an edge |
| `physics2d` | boxes, circles and maps of tiles for 2D games: a `Body` that slides and stands, `Block`s that carry it, rays, `roll` for balls, a `Grid` for crowds |
| `camera2d` | the camera of a 2D game: `side_on`, `top_down`, `locked`; follows, looks ahead, zooms, shakes, stays in bounds; parallax layers; screen to world and back |
| `sprites` | pixel art without files: from `text`, drawn by code, or a `monster`, `ship` or `item` from a seed; `shaded`, `outlined`, `dyed`, `limited` to a palette; a `sheet` of many |
| `scene`   | title, game, pause and game over: a `Stage` with fades and one on top of the other, and a `Menu` for keys, mouse and gamepad |
| `font`    | letters made by code: a `face(size, look)` with `draw`, `center`, `right`, `width`, `wrap`; weight, width, slant, outline and shadow |
| `particles2d` | sparks, dust, smoke, debris and more for 2D games: `burst`, `spray`, `trail`; 13 kinds, and `Look`s of your own |
| `mixer`   | buses for `loki:audio` (`MUSIC`, `AMBIENCE`, `SFX`, `LOUD`, `UI`), tracks with fixed numbers, `play`, `muffle`, `set_indoors`, `set_paused`, `set_listener` |
| `sfx`     | arcade sounds in one call: `play(.Jump)`, `play_at(.Hit, pos, view)`; 17 kinds, variations by seed, and `Sound` recipes of your own |
| `weather` | the hour, seasons, sun and moon, weather with rain, snow and storms, and its colours: `weather(climate, seed)`, `sun_at`, `hour_at`. Needs no window |
| `sky`     | shows and sounds `weather` with `sdl:g3d`: `update`, `apply`, `draw_weather`, `attach_audio` |
| `world`   | the frame of a 3D game: `open`, `update`, `render(camera, Scene{...})` with shadows, mirror, weather and bloom |
| `score`   | music as text for `loki:audio`: `hits`, `stabs`, `chord`, `line`, `roll`, `plays` |
| `spline`  | smooth `Curve`s through points, and `Path`s with even steps, directions, `nearest`, `turn` and `bank` |
| `player3d` | how things move in 3D: a `Walker` (first and third person: running, jumping, climbing, swimming...), a `Pilot` and a `Racer`, each from the basics to everything |
| `shooter3d` | data-driven 3D weapons (hitscan, beams, projectiles, 9 presets, configurable 3D renderer & `std:mixer` audio) |
| `weapons`   | animated 3D first-person weapon viewmodels (Left/Center/Right handedness, recoil, reload, switch, walk bob, procedural parts & custom hooks) |
| `camera3d` | cameras for `sdl:g3d`: `first_person`, `third_person`, `chase`, `flight`, `cockpit`, `orbit`, `isometric`, `top_down`...; a `Rig` that follows, glides, shakes and stays out of walls; `pick` |
| `timer`   | `Timer` with `tick`, `reset`, `progress`, `remaining`; `every`, `after` |
| `tween`   | game feel: a `Tween` along a curve, a `Spring`, a `Clock` that stops at hits and slows down, a `Flash`, `Popups` for damage and coins |

Built-ins such as `sqrt`, `clamp`, `char_count` and `upper` need no import:
they are part of every module.

## Your own collections

Any folder of `.loki` files can be a collection. The `loki` runner takes
`-collection:name=dir`; a host calls `loki.vm_add_collection(vm, "name", "dir")`.
Then `import "name:module";` loads `dir/module.loki`. Subfolders work too:
`import "name:ai/pathfinding";` is reached as `pathfinding.`.
