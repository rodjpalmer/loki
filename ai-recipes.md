# Loki AI Recipes and Module API Index

Optional companion to [ai.md](ai.md). Pull in only the module reference or starter template needed for the task; the language rules live in `ai.md`.

## 9. Modules Cheat Sheet

Always import with `import "collection:path";` — access via the **last segment** (or alias with `import alias "collection:path";`).

### `std:` Core & Shared Game Modules

Folders: `std:life/` (`fauna`, `genes`, `fauna_genes`, `humanoid`, `humanoid_genes`, `texture_genes`, `flora_genes`, `building_genes`, `biome`, `tufts`, `foliage`), `std:art/` (`shiny`, `color`, `sprites`, `font`), `std:game/` (`actions`, `scene`, `saves`, `procgen`, `nav`, `weather`), `std:earth/` (`geo`, `tiles`, `terrain`, `places`, `region`, `nature`, `slippy`), `std:ui/` (`forms`, `forms_ui`, `cells`, `cells_ui`, `tui`, `themes_ui`, `vector_ui`), `std:audio/`, `std:2d/`, `std:3d/`, `std:prefab/`. Only `strings`, `slices`, `path`, `set`, `queue`, `signal`, `iter`, `coro`, `vec2`, `vec3`, `spline`, `timer`, `tween`, `lasm` are without a folder.

| Import | Prefix | Key API |
|---|---|---|
| `std:strings` | `strings.` | `trim`, `split`, `join`, `replace`, `starts_with`, `ends_with`, `contains`, `lines`, `words`, `pad_left`, `pad_right`, `pad_int`, `before`, `after` |
| `std:slices` | `slices.` | `index_of`, `contains`, `find`, `any`, `all`, `min_by`, `max_by`, `copy`, `concat`, `reversed`, `chunks`, `shuffled` |
| `std:path` | `path.` | `join`, `normalise`, `base`, `dir`, `ext`, `stem`, `with_ext`, `parts`, `is_absolute`, `relative`, `is_inside` |
| `std:set` / `std:queue` / `std:signal` | `set.` / `queue.` / `signal.` | `Set<T>`, `Queue<T>`, `PriorityQueue<T>`, `Signal<T>` |
| `std:iter` | `iter.` | Lazy `Iter<T>` steps: `of`, `range`, `where`, `each`, `take`, `skip`, `take_while`, `chain`, `zip`, `chunks`; sinks: `all`, `count`, `fold`, `any`, and with an error if there is none: `try iter.first(it)`, `try iter.find(it, x => x > 5)`; `flat_map`. For a `TryIter<T>`: `try_where`, `try_each`, `try_all`... |
| `std:coro` | `coro.` | Coroutine scripts (`coro.Script`): `wait(s)`, `until(cond)`, `over(s, void(float))`, `all([..])`, `any([..])`, `group()` (`start`/`step`/`clear`) |
| `std:vec2` / `std:vec3` / `std:spline` | `vec2.` / `vec3.` / `spline.` | 2D/3D vectors and smooth Catmull-Rom paths (`spline.closed`, `spline.path`) |
| `std:game/actions` | `actions.` | Input mapping: `map_of()`, `keys("jump", [.Space])`, `button("jump", .South)`, `update(dt)`, `pressed("jump")`, `down("jump")`, `value(...)` |
| `std:art/color` | `color.` | Colours as `0xRRGGBB`: `color.mix(a, b, t)`, `scaled(c, k)`, `tone(c, by)`, `turned(c, degrees)`, `nearest(palette, c)`, `name_of(c)`, `red(c)`/`green(c)`/`blue(c)`. As floats: `color.hsv(degrees, s, v)`, `color.rgb(r, g, b)`, `color.hex(c)`, then `.mix`, `.scaled`, `.packed()`. Don't name a parameter `color` where you use the module |
| `std:art/sprites` | `sprites.` | Procedural pixel art: `text(rows)`, `monster(seed)`, `ship(seed)`, `item(.Key)`, `.shaded().outlined()`, `sheet(all)` → `textures.of(s.image())` |
| `std:art/font` | `font.` | Procedural font (no `.ttf`): `f = font.face(24)`, `font.face(24, font.serif())`, also `font.sans()`, `font.mono()` (fixed width), `font.look() with { outline = 2 }`. Same methods as the fonts of SDL; `font.Font` is any of them, and `scene.menu(f)`, `pops.face = f`, `ui_sdl.renderer_2d(f)` take any |
| `std:ui/tui` | `tui.` | Terminal widgets: `t = tui.nord()`, `print(tui.box(t, text, "Title"))`, `tui.table(t, heads, rows)`, `tui.progress(t, 0.5)`, `tui.select(t, "Which?", choices)` |
| `std:ui/cells` | `cells.` | Grid games, terminal and window: a class with `bool update(float dt, string[] keys)` (`"Up"`, `"Space"`, `"a"`; false = end) and `void draw(cells.Grid g)` (`g.text(x, y, "hi", 0xFFFFFF)`, `g.put(x, y, '@')`, `g.fill`, `g.box`, `g.pixel`). Terminal: `void! main() { try cells.play(Walk{}, 40, 20); }` |
| `std:ui/cells_ui` | `cells_ui.` | The same in a window: `player = try cells_ui.player(Walk{}, 40, 20, "Title");` in `init`, `return player.frame(dt);` in `frame` |
| `std:ui/forms` | `forms.` | Asks for the fields of a struct in the terminal: `Server s = try forms.edit(Server{ .port = 7777 });`. Tags: `@label("Players")`, `@help("...")`, `@range(1, 64)`, `@needed`, `@secret`, `@skip`. In a window: `import "std:ui/forms_ui"; forms_ui.edit(...)` |
| `std:ui/themes_ui` | `themes_ui.` | Painter + theme dropdown switcher for `loki:ui` apps: `look = themes_ui.switcher("adwaita_dark");`, `look.apply(ctx);`, `look.draw(ctx)` / `look.draw_row(ctx, 26)` (no SDL needed) |
| `loki:themes` | `themes.` | Colours only (ints `0xRRGGBB`): `p = try themes.by_name("Nord")`, `p.bg`, `p.fg`, `p.accent`, `themes.all()`; then `tui.from_palette(p)` or `ui_themes.from_palette(p)` |
| `std:art/shiny` | `shiny.` | Procedural texture recipes for `loki:texture` (stone, brick, wood, rust, neon, biomes) |
| `std:game/procgen` | `procgen.` | Seeded maps: `rooms(w, h, seed)`, `caves`, `mines`, `m.start`, `m.goal`, `m.open(x, y)`, `m.rows()`, `m.scatter(tag, n)` |
| `std:game/nav` | `nav.` | Grid pathfinding: `g = nav.on(level)`, `g.route(from, to)`, `g.flow(target)`, `g.eyes(range)`, `g.sees(a, b)` |
| `std:game/scene` | `scene.` | `Stage<Place>` (`go`, `open`, `close`, `update`, `draw`) and `Menu` (`add`, `range`, `choice`, `onoff`, `update`, `draw`) |
| `std:game/saves` | `saves.` | `store("Studio", "Game")` (`load(key, default)`, `save(key, val)`), `scores(10)`. Works in a bundle too |
| `std:tween` / `std:timer` | `tween.` / `timer.` | `tween(from, to, s, .BackOut)`, `spring(at)`, `clock()` (`stop`/`slow`), countdown timers |
| `std:game/weather` | `weather.` | Time of day, seasons, weather state (`weather.temperate()`, `now.set(.Storm)`) |

### `std:2d/*`, `std:3d/*`, `std:audio/*` Subfolder Modules
| Import | Prefix | Key API |
|---|---|---|
| `std:2d/physics2d` | `physics2d.` | `world(tiles(rows, 16))`, `body(x, y, w, h)`, `hero.move(land, dt)`, `hero.ground`, `ray_box`, `grid` |
| `std:2d/camera2d` | `camera2d.` | `side_on(200)`, `cam.update(pos, vel, dt)`, `v = cam.begin(w, h, tick_alpha())`, `cam.layer(0.3)` |
| `std:2d/particles2d` | `particles2d.` | `particles()`, `burst(.Explosion, pos)`, `spray(.Sparks, at, normal)`, `update(dt)`, `draw(view, alpha)` |
| `std:2d/popups` | `popups.` | Rising damage/score numbers: `popups()`, `add("-3", pos, 0xff6060)` |
| `std:3d/world` | `world.` | 3D game scaffold: `w = try world.open("Game", 1280, 720, weather.temperate())`, `w.update(dt, cam)`, `w.render(cam, world.Scene{.solid = draw})` |
| `std:3d/camera3d` | `camera3d.` | `rig.update(camera3d.chase(pos, fwd, up), dt)` (first-person, chase, orbit, fly, iso) |
| `std:3d/player3d` | `player3d.` | `walker(first_person(), on_map(level), pos)`, `hero.update(player3d.Walk{.ahead = 1}, dt)` |
| `std:3d/grid3d` | `grid3d.` | 3D dungeons from `procgen.Map`: `place = grid3d.on(level)`, `place.pieces()`, `place.update(dt, [pos])` |
| `std:3d/shooter3d` / `std:3d/weapons` | `shooter3d.` / `weapons.` | Hitscan/beam/projectile 3D weapons + animated first-person viewmodels with ADS zoom |
| `std:3d/sky` / `std:3d/water` | `sky.` / `water.` | Dynamic sky/rain/lightning (`above.apply()`, `above.draw_weather()`); wave/depth water (`water.surface(...)`) |
| `std:life/foliage` / `std:3d/groundcover` | `foliage.` / `groundcover.` | Procedural L-system trees (`foliage.generate(foliage.wide_branching_spec(), seed)`); instanced grass/flowers (`groundcover.cover(height)`) |
| `std:life/fauna_genes` | `fauna_genes.` | Animals from 3 `u64`s: `g = fauna_genes.random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `a = fauna_genes.build(g)` (a `fauna.Animal`), `to_hex(g)`, `describe(g)`. Named starting descriptions and optional genomes live under `std/prefab/fauna`. |
| `std:3d/humanoid` | `humanoid.` | 3D people: `h = humanoid.build(humanoid.Spec{...})`; `h.animate(phase, speed, time)`; draw each of `h.parts` (`skinned`: `g3d.update_mesh` with `h.deform_part(i)`; else the matrix of its `bone`); `surface(part, h.spec)` is its texture; `agent(h, home)` wanders |
| `std:life/humanoid_genes` | `humanoid_genes.` | People from 3 `u64`s: `g = humanoid_genes.random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `h = humanoid_genes.build(g)` (a `humanoid.Human`), `to_hex(g)`, `describe(g)` |
| `std:3d/alien` | `alien.` | 3D alien lifeforms: `alien.build(alien.Spec{...})`; eleven body plans (grey, saurian, beast, arachnid, serpent, wyvern, medusa, ooze, crystal golem, starfish, treant); `a.animate(phase, speed, time)`; draw each of `a.parts` as for `humanoid`; `surface(part, a.spec)` is its texture; `agent(a, home)` wanders, hovers or oozes |
| `std:prefab/fauna/alien` | `prefab.` | Optional TOML instances: `d = try prefab.read(text, source)`; `d.spec` builds with `alien.build`, and `d.genome` is an optional genetic starting point. The caller supplies the text. |
| `std:life/alien_genes` | `alien_genes.` | Experimental aliens from 3 `u64`s: `random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `a = alien_genes.build(g)`, `to_hex(g)`, `describe(g)`, `evolve_generation(...)` |
| `std:life/texture_genes` | `texture_genes.` | Textures from 3 `u64`s: `g = texture_genes.random(rng)`, `breed(a, b, rng)`, `mutate(g, rng)`, `texture.tile(texture_genes.recipe(g), 256)`, `to_hex(g)`, `describe(g)`. Optional named genomes are in `std/prefab/texture/genes`. |
| `std:life/flora_genes` | `flora_genes.` | Plants from 3 `u64`s: `g = flora_genes.random(rng)`; named genomes are optional data under `std/prefab/flora`. The optional `std:demo/flora_taxa.preset_for("Picea abies")` maps a Latin name to a demo preset. `foliage.Plant p = flora_genes.build(g, seed)`; `cover.add(flora_genes.to_cover(g))` for the ground |
| `std:life/building_genes` | `building_genes.` | Buildings from 3 `u64`s: `g = building_genes.random(rng)` or `plain(.House, .Japanese)`; `building_genes.Building b = building_genes.build(g)`; `for (csg.MeshData m : b.parts) g3d.mesh(m.vertices, m.indices)` with the texture `building_genes.skin(m.material)`; `neighbour(g, rng)` for more of the same town. Optional named genomes are in `std/prefab/building`. For explicit construction without genomes, use `std:3d/building` and `building.house_spec()` / `building.build(spec)`. |
| `std:demo/biome` | `biome.` | A world from 3 `u64`s: `biome.Kit k = biome.kit(biome.random(rng))` or `biome.preset("savanna")`; `k.height(x, z)` (water at 0, `k.liquid` may be `null`), `k.land(x, z, size, cells)` (4 meshes, an entry may be `null`), `k.trees_in(cx, cz)`, `k.herds_in(cx, cz)`, `k.trees[i].genome`, `k.animals[i].genome`, `k.weather`, `k.town` (may be `null`); `biome.to_code(g)`, `biome.from_code(s)` |
| `std:life/genes` | `genes.` | Genes of your own: `struct Leaf { @bits(4) int size; @bits(5) @wheel int hue; @bits(3) @choice int kind; ... }` (64 bits), `const genes.Locus[] LEAF = genes.table(type_of(Leaf));`, `genes.cross(LEAF, a, b, rng)`, `genes.mutate(LEAF, c, rng, genes.Drift{ .rate = 0.1 })`, `genes.decode<Leaf>(LEAF, c)` |
| `std:audio/mixer` | `mixer.` | Buses: `mixer.init()`, `audio.route(TR, mixer.SFX)`, `mixer.update(dt)` (own tracks from `mixer.FIRST`) |
| `std:audio/gm` | `gm.` | General MIDI: `gm.play(clip)` plays any `.mid` from `audio.load_midi(path)`; `gm.program(n)` gives one of 128 instruments (from 0), `gm.name(n)` its name |
| `std:audio/sfx` / `std:audio/score` | `sfx.` / `score.` | One-call arcade SFX (`sfx.init()`, `sfx.play(.Jump)`); text-based music sequencer (`score.`) |
| `std:audio/vis` | `vis.` | Theme-aware audio visualizers & switcher: `r = vis.rack();`, `r.update(dt, beat, levels);`, `r.draw(x, y, w, h, pal);`, `r.draw_dropdown(ctx)` (over `audio.waveform`/`spectrum`/`peaks`/`tap`) |

### `loki:*` & `sdl:*` Built-in Modules
| Import | Prefix | Key API |
|---|---|---|
| `loki:app` | `app.` | Program files: `app.assets.path("hero.png")` (read-only, `assets/` next to script), `app.state.write_text(name, s)` / `read_text(name)` / `exists(name)` (`state/`), `.list("levels/*.txt")`; `app.system` = any path |
| `loki:fs` / `loki:io` | `fs.` / `io.` | `fs.local(path)`, `p.open("r")`, `p.create(name, "w")`, `io.text(f).read_all()` / `write_line(s)` |
| `loki:json` / `loki:pack` / `loki:toml` | `json.` / `pack.` / `toml.` | `encode(v)`, `json.encode_pretty(v)`, `T(try json.decode(text, type_of(T)))` |
| `loki:data` / `loki:stats` | `data.` / `stats.` | `data.open(path)` (SQLite), `data.column_table(...)`; `stats.mean`, `median`, `stddev`, `corr`, `histogram` |
| `loki:math` | `math.` | `noise2`, `fbm2`, `worley2`, `ease(.QuadOut, t)`, `rng(seed)` (`next_int`, `next_float`, `next_range`) |
| `loki:vector` | `vector.` | Sharp shapes in a tree: `s = vector.scene(400, 300, 0xffffff)`; `n = s.root.rect(x, y, w, h)` / `circle(x, y, r)` / `path("M0 0 L9 9")` / `line(x1, y1, x2, y2, width, color)` / `text(str, x, y, size, font.letters())` / `group(x, y)`; `n.fill = 0xff0000; n.stroke = 0; n.width = 2; n.angle = 45;`, no fill: `vector.NONE`; `s.image(w, h)` gives a `texture.Image` (`textures.of(img)` shows it), `s.pick(x, y)` the node there; `s = try vector.load_svg(text, font.letters())`, `s.find("id")`. In a window: `std:ui/vector_ui`: `v = vector_ui.view(s)`, per frame `v.feed(e)` for each event, `v.show(x, y, w, h)` (or `v.widget(ctx, height)` in `loki:ui`), then `v.clicked`, `v.hovered`, `v.moved` (node or null); wheel zooms, drag pans, `v.can_move = true` drags nodes |
| `std:earth/slippy` / `std:earth/geo` | `slippy.` / `geo.` | Web map: `v = slippy.view(tiles.streets(), "my-app/1.0 (mail)")` (`import "std:earth/tiles"`; or `outdoors()`, `from_space()`), `v.go(geo.Place{lat, lon}, 12)`; per frame `v.feed(e)` for each event, `v.show(x, y, w, h, dt)`; then `v.clicked`, `v.mouse` (Place), `v.clicked_pin`; `v.pins.push(slippy.Pin{.at = p, .name = "A", .color = 0xff0000})`; `slippy.read_gpx(text)`; `v.close()` at the end. `geo.distance(a, b)` in metres, `geo.written(p)` |
| `std:earth/terrain` | `terrain.` | Real heights, no window: `land = terrain.open("my-app/1.0 (mail)")`; `try land.height(geo.Place{47.42, 10.98})` in metres; `terrain.climb(try land.profile(way))` (`up`, `down`); `g = try land.grid(place, 8000, 257)`, `g.at(x, z)`; `land.close()` |
| `std:earth/region` | `region.` | Real world from files, no network: `r = try region.open("zugspitze")` (folder in assets, made by `loki apps/geofetch -- 47.42,10.98 --size 20 --out FOLDER`); metres, x east, z south: `r.height(x, z)`; `for (region.Chunk c : r.around(x, z, 3000))`; `t = try c.things("roads")` (also `buildings`, `water`, `streams`, `cover`, `places`), `t.count`, `t.kind(i)`, `r.line(c, t, i, 0)` = x, z, x, z..., `t.number(i, "width")` (NaN: unknown), `t.text(i, "name")`; `region.painted(try c.things("cover"), 256, 256)`; show `r.credits()` |
| `std:earth/nature` | `nature.` | Region observations without choosing models: `s = try nature.site(r)`; `s.plants`, `s.animals` have `latin`, `genus`, `family`, `kind`, `seen` and `chunk`; `s.climates`, ground shares and `has_*` flags distinguish what is known. Explorer's `nature_biome` adapter makes its own biome |
| `std:earth/places` | `places.` | `try places.find("Paris", "my-app/1.0 (mail)")`: `.name`, `.at` (Place), waits for the network |
| `loki:tokens` | `tokens.` | Mini languages: `tokens.Reader r = try tokens.read(src, tokens.rules(["let"], ["=", "+"]));`, then `r.accept("let")`, `try r.expect("=")`, `(try r.word()).text`, `(try r.take(.Int)).whole`, `r.done()`, `try r.fail("expected x")` |
| `loki:time` / `loki:uuid` | `time.` / `uuid.` | `time.now()`, `time.date(y, m, d)`, `.format(...)`, `.to_iso()`; `uuid.v4()`, `uuid.v7()` |
| `loki:encode` / `loki:compress` / `loki:regex` | `encode.` / `compress.` / `regex.` | `base64_*`, `hex_*`, `csv_*`, `sha256_hex`; `gzip_*`, `lz4_*`; `regex.compile(pat)` |
| `loki:sys` / `loki:argparse` / `loki:term` | `sys.` / `argparse.` / `term.` | `sys.args()`, `sys.env(k)`, `sys.exec(cmd)`; CLI parser; ANSI terminal control |
| `loki:http` / `loki:net` | `http.` / `net.` | `http.get(url)`, `http.post_json(url, v)`, `http.ws_connect(url)`; TCP/TLS (`loki:mqtt`, `nats`, `redis`) |
| `loki:audio` / `loki:texture` / `loki:csg` | `audio.` / `texture.` / `csg.` | Multi-track synth/FX, `.mid` files (`load_midi`, `play_midi(clip)`; `define(program, inst)`, `define_drum(key, inst)` say how they sound; channel 9 is drums; envelope `attack, hold, decay, sustain, release`, for strings, drums and FM only with `amp_env = true`; distorted guitar: `gm.program(30)`; `midi_notes(clip)`, `midi_pause(player)`, `midi_seek(player, beat)`); procedural textures; 3D CSG solids & TrenchBroom `.map` loader |
| `loki:ui` / `loki:ui_themes` / `loki:ui_sdl` | `ui.` / `ui_themes.` / `ui_sdl.` | Immediate-mode themed widgets (`ui.create`, `begin`/`end`, `begin_window`, `button`, `slider`, `textbox`) |
| `loki:vm` / `loki:asm` / `loki:markdown` | `vm.` / `asm.` / `markdown.` | Sandboxed child VMs; inline x86-64 JIT assembler; Markdown HTML/ANSI |
| `sdl:gpu` / `sdl:g3d` / `sdl:textures` | `gpu.` / `g3d.` / `textures.` | `gpu.window_target(4)`; 3D meshes/lighting/billboards/coats, what is off screen is skipped, `g3d.stats().drawn` counts draw calls; `textures.of(img)` |
| `sdl:effects` / `sdl:input` / `sdl:gamepad` | `effects.` / `input.` / `gamepad.` | Post-FX/particles; keyboard/mouse/cursor helpers; gamepad axes/buttons/rumble |
| `sdl:audio` / `sdl:desktop` / `sdl:files` | `audio.` / `desktop.` / `files.` | SDL audio; fullscreen/clipboard; native file dialogs |

---

## 10. Verified Starter Templates (Copy & Adapt)

### Template A: CLI Script (Files + JSON + `T!` + `test`)
```c
import "loki:fs";
import "loki:io";
import "loki:json";

struct Config {
    string name;
    int    port;
}

void! save_config(string folder, string file, Config cfg) {
    auto dir = try fs.local(folder);
    auto f = try dir.create(file, "w");
    defer f.close();
    try io.text(f).write(json.encode_pretty(cfg));
}

Config! load_config(string path) {
    auto p = try fs.local(path);
    auto f = try p.open("r");
    defer f.close();
    string raw = try io.text(f).read_all();
    return Config(try json.decode(raw, type_of(Config)));
}

void! main() {
    Config c = Config{.name = "demo", .port = 8080};
    string encoded = json.encode(c);
    Config decoded = Config(try json.decode(encoded, type_of(Config)));
    print(format("Loaded {} on port {}", decoded.name, decoded.port));
}

test "round-trip json" {
    Config c = Config{.name = "api", .port = 9000};
    Config out = Config(try json.decode(json.encode(c), type_of(Config)));
    assert(out == c);
}
```

### Template B: Data Query Pipeline & Stats
```c
import "loki:stats";

struct Score {
    string team;
    float  points;
}

void main() {
    Score[] rows = [
        Score{.team = "Red",  .points = 12.0},
        Score{.team = "Blue", .points = 25.0},
        Score{.team = "Red",  .points = 18.0},
        Score{.team = "Blue", .points = 31.0},
    ];

    float[] pts = from rows as r
        |> where r.points >= 15.0
        |> order r.points desc
        |> select r.points;

    print(format("filtered={} mean={:.2f}", pts.len, stats.mean(pts)));
}
```

### Template C: Zero-Asset 2D Game (`std:art/sprites` + `std:art/font` + `std:game/actions`)
```c
import "sdl:textures";
import "std:game/actions";
import "std:art/font";
import "std:art/sprites";

Event ev = {};
actions.Map does;
Texture hero_tex;
font.Face hud_font;
float px = 400.0;
float py = 300.0;

bool! init() {
    try window_open("Loki 2D", 800, 600);
    does = actions.map_of();
    does.axis("x", [.A, .Left], [.D, .Right]);
    does.axis("y", [.W, .Up], [.S, .Down]);
    sprites.Sprite s = sprites.ship(7, 16);
    hero_tex = try textures.of(s.image());
    smooth_texture(hero_tex, false);
    hud_font = font.face(22, font.look() with { outline = 2 });
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        does.event(ev);
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
    }
    does.update(dt);
    px = clamp(px + does.value("x") * 260.0 * dt, 32.0, float(window_width()) - 32.0);
    py = clamp(py + does.value("y") * 260.0 * dt, 32.0, float(window_height()) - 32.0);

    set_color(18, 22, 32, 255);
    clear();
    draw_texture(hero_tex, px - 32.0, py - 32.0, 64.0, 64.0);
    hud_font.draw("WASD / Arrows to fly, Esc to quit", 16.0, 16.0, 0xE6EBF5);
    present();
    return true;
}
```

### Template D: 3D App (`sdl:g3d` + `sdl:gpu`)
```c
import "sdl:gpu";
import "sdl:g3d";

gpu.Target   view;
g3d.Mesh     cube;
g3d.Material mat;
Event        ev = {};
float        angle = 0.0;

bool! init() {
    try window_open_3d("Loki 3D", 960, 600);
    view = try gpu.window_target(4);
    cube = g3d.box(1.5, 1.5, 1.5);
    mat  = g3d.material(230, 130, 75);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape)) return false;
    }
    angle += dt * 45.0;

    g3d.Camera cam = g3d.Camera{.x = 0.0, .y = 2.0, .z = 5.0, .tx = 0.0, .ty = 0.0, .tz = 0.0, .fov = 60.0};
    g3d.begin(view, cam, 16, 20, 34);
    g3d.sun(-0.4, -1.0, -0.3, 255, 245, 225, 1.0);
    g3d.ambient(70, 80, 100, 0.8);
    g3d.draw(cube, g3d.Transform{.yaw = angle, .pitch = angle * 0.5, .scale = 1.0}, mat);
    g3d.end();

    clear();
    draw_texture(view.texture, 0, 0, window_width(), window_height());
    present();
    return true;
}

void shutdown() {
    if (cube != null) g3d.free_mesh(cube);
}
```

### Template E: Themed UI App (`loki:ui` + `loki:ui_themes` + `loki:ui_sdl`)
```c
import "loki:ui";
import "loki:ui_themes";
import "loki:ui_sdl";

ui.Context ctx;
ui_sdl.HostSync host = ui_sdl.HostSync{};
Event ev = {};
int clicks = 0;
float volume = 0.7;

bool! init() {
    try window_open("Loki UI", 800, 500);
    ctx = ui.create(ui_sdl.renderer_2d(), ui_themes.modern_painter(), ui_themes.adwaita_dark());
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit || (ev.type == .KeyDown && ev.key == .Escape && !ctx.wants_text_input)) return false;
        ui_sdl.feed_event(ctx, ev);
    }
    set_color(20, 24, 32, 255);
    clear();

    ctx.begin(float(window_width()), float(window_height()), dt);
    if (ctx.begin_window("main", "Controls", ui.rect(24, 24, 320, 220))) {
        if (ctx.button("Click Me", ui.Variant.Primary)) clicks += 1;
        ctx.label(format("Clicks: {}", clicks));
        volume = ctx.slider("Volume", volume, 0.0, 1.0, "{:.0%}");
        ctx.end_window();
    }
    ctx.end();
    host.sync(ctx);
    present();
    return true;
}
```

### Template F: A Program in a Folder (rules with tests, a window, a saved best)
`apps/critter/meta.toml`
```toml
name = "Critter"
version = "1.0"
id = "me.critter"
```
`apps/critter/rules.loki`
```c
// No window and no keys in here, so that it can be tested
const float WIDTH = 640;

class Game {
    float x;
    int   points;

    void step(float way, float dt) {
        x += way * 200 * dt;
        if (x >= WIDTH) { x = 0; points++; }
        x = max(x, 0);
    }
}

test "a point for each crossing" {
    Game g = Game{};
    for (int i : 0..240) g.step(1, 1.0 / 60);
    assert(g.points == 1, string(g.points));
}
```
`apps/critter/critter.loki`
```c
import "std:art/font";
import "std:game/saves";
import "rules.loki";

rules.Game  game = rules.Game{};
saves.Store store;
font.Face   small;
Event       ev = {};
int         best;

bool! init() {
    try window_open("Critter", 640, 360);
    small = font.face(20);
    store = saves.store("Me", "Critter");
    best = store.load("best", 0);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type != .KeyDown) continue;
        match (ev.key) {
            case .Escape: return false;
            case .R:      game = rules.Game{};
        }
    }
    game.step((key_down(.Right) ? 1.0 : 0.0) - (key_down(.Left) ? 1.0 : 0.0), dt);
    if (game.points > best) { best = game.points; store.save("best", best); }

    set_color(20, 24, 36, 255);
    clear();
    set_color(255, 190, 80, 255);
    fill_circle(game.x, 200, 16);
    small.draw(format("{} points, best {}", game.points, best), 12, 10, 0xFFFFFF);
    present();
    return true;
}
```
