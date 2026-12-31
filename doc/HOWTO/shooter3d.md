# HOWTO — 3D Weapons & Projectiles (`std:3d/shooter3d`)

`std:3d/shooter3d` is a data-driven 3D weapons engine supporting **hitscan**, **continuous beams**, and **physical projectiles** — where bullets, shotguns, railguns, laser beams, laser projectiles, lightning guns, rockets, plasma orbs, and bouncing sticky goo guns are all defined purely through settings on `shooter3d.Weapon`. Every function and field is listed in [API — `std:3d/shooter3d`](../API/std/3d.md#std3dshooter3d).

See [examples/3d/shooter/shooter.loki](../../examples/3d/shooter/shooter.loki) for a complete playable 3D firing range combining `std:3d/shooter3d`, `std:3d/world`, `std:3d/player3d`, `std:3d/camera3d`, `std:audio/mixer`, `std:art/shiny`, and `loki:csg` with all 27 presets plus a custom weapon built in one line. The arena and the dummies to shoot at are in [range.loki](../../examples/3d/shooter/range.loki).

## 1. Quick Start in a 3D Game (`std:3d/world` or `sdl:g3d`)

```c
import "std:3d/shooter3d";
import "std:audio/mixer";

shooter3d.System   guns = shooter3d.system(shooter3d.on_map(level), 42, live_targets);
shooter3d.Gun      gun  = shooter3d.gun(shooter3d.railgun());
shooter3d.Renderer gfx  = shooter3d.renderer();
shooter3d.Audio    sfx  = shooter3d.attach_audio();   // optional, after mixer.init()

// In frame(dt):
shooter3d.FireResult fr = gun.trigger(guns, muzzle, eye, aim_dir, mouse_down(1), dt);
if (fr.fired) {
    rig.hit(fr.camera_shake);
    sfx.play_fire(gun.weapon, clock);
}
guns.update(dt);

for (shooter3d.Impact imp : guns.take_impacts()) {
    if (imp.target_id >= 0) apply_damage(imp.target_id, imp.damage, imp.dir.scale(imp.knockback));
}
```

Inside your `std:3d/world.Scene` callbacks (or inside `g3d.begin ... g3d.end`):
* `lights`: `gfx.draw_lights(guns, 5)`
* `solid`: `gfx.draw_solid(guns, clock)` (rockets, sticky goo globs, shards)
* `see_through`: `gfx.draw_glow(guns, clock)` (laser bolts, plasma spheres, beams, railgun spirals, lightning arcs, shockwaves)
* `over`: `gfx.draw_particles(guns)` (GPU `effects.Burst` sparks, smoke, goo splatters, explosions)

## 2. Building New Weapons Purely From Settings

Start from any preset (or a blank `shooter3d.Weapon{}`) and override fields with `with { ... }`:

```c
// Tri-barrel bouncing magenta plasma shotgun
shooter3d.Weapon tri_plasma = shooter3d.plasma() with {
    name        = "tri_bounce_plasma",
    pellets     = 3,
    spread_deg  = 4.2,
    bounces     = 3,
    bounce_damp = 0.88,
    color_core  = 0xFFF0FF,
    color_outer = 0xFF22D8,
    fire_rate   = 3.2,
};

// Arcing cluster-mine goo launcher
shooter3d.Weapon lava_goo = shooter3d.goo() with {
    name          = "lava_goo",
    pellets       = 3,
    spread_deg    = 5.5,
    color_core    = 0xFFEE88,
    color_outer   = 0xFF4810,
    stick_time    = 3.0,
    splash_radius = 4.0,
    splash_damage = 55.0,
};
```

## 3. Pluggable Collision & Targets

`shooter3d.system` takes any `Raycaster` (`shooter3d.Hit(vec3.Vec3 from, vec3.Vec3 dir, float max_dist)`) and an optional `TargetSource` (`shooter3d.Target[]()`):

* `shooter3d.on_map(csg.Map m)` — TrenchBroom `.map` levels
* `shooter3d.on_solid(csg.Solid s)` — OpenSCAD CSG solids
* `shooter3d.on_grid(grid3d.Grid g)` — the rooms of [`std:3d/grid3d`](dungeons-in-3d.md)
* `shooter3d.on_ground(shooter3d.Ground height_at)`, a `float(float x, float z)` — procedural heightmap terrain
* `shooter3d.on_plane(float y)` — flat floor (great for arenas and headless tests)

Targets are spheres (`height <= radius * 2`) or vertical capsules (`height > radius * 2`). Splash damage (`splash_radius > 0`) automatically checks every target within range with linear distance falloff and chain-detonates any stuck goo globs inside the blast radius.
