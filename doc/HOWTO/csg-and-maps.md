# HOWTO — OpenSCAD CSG & TrenchBroom `.map` Levels

`loki:csg` combines an OpenSCAD-inspired `f64` CSG modeler with a Quake / TrenchBroom `.map` loader, raycasting, Quake-style capsule collision, and `.obj` / binary `.stl` export. Every function is listed in [API — `loki:csg`](../API/csg.md).

See [examples/csg/arena.loki](../../examples/csg/arena.loki) for a complete playable 3D arena combining a TrenchBroom `.map` level, procedural `std:shiny` textures, an OpenSCAD CSG monument, first-person `move_and_slide` movement, raycasting, triggers, and live `.obj`/`.stl` export.

## 1. OpenSCAD-Style Parametric Modeling & Export

Build solids with primitives, 2D extrusions, pipeable transforms (`|>`), boolean operations, and 3D convex hulls, then render in `sdl:g3d` or export directly to `.obj` / binary `.stl`:

```c
import "loki:csg";

void! main() {
    // Flanged mechanical bracket with center bore and bolt holes
    csg.Solid flange = csg.hull([
        csg.cylinder(0.8, 0.3, 18, "steel") |> csg.translate(-1.6, 0, 0),
        csg.cylinder(0.8, 0.3, 18, "steel") |> csg.translate( 1.6, 0, 0)
    ]);

    csg.Solid part = flange
        |> csg.union(csg.cylinder(0.95, 1.8, 24, "brass") |> csg.translate(0, 0.9, 0))
        |> csg.difference(csg.cylinder(0.55, 2.6, 24, "brass") |> csg.translate(0, 0.9, 0))
        |> csg.difference(csg.cylinder(0.24, 1.0, 14, "steel") |> csg.translate(-1.6, 0, 0))
        |> csg.difference(csg.cylinder(0.24, 1.0, 14, "steel") |> csg.translate( 1.6, 0, 0));

    try csg.export_obj(part, "bracket.obj");
    try csg.export_stl(part, "bracket.stl"); // binary STL ready for 3D printing!
}
```

## 2. Converting CSG or `.map` Parts to `sdl:g3d`

`csg.to_parts(solid)` and `csg.map_parts(level, 0)` return `csg.MeshData[]` already in `g3d.mesh`'s 12-float vertex layout (`x y z nx ny nz u v r g b a`), grouped by material/texture name:

```c
import "loki:csg";
import "sdl:g3d";

g3d.Model build_model(csg.MeshData[] parts) {
    g3d.ModelPart[] mp = make(g3d.ModelPart[], 0);
    for (int i = 0; i < parts.len; i++) {
        g3d.Mesh mesh = g3d.mesh(parts[i].vertices, parts[i].indices);
        g3d.Material mat = g3d.material(210, 215, 225); // or resolve via std:shiny!
        mp.push(g3d.ModelPart{ .name = parts[i].material, .mesh = mesh, .material = mat });
    }
    return g3d.Model{ .parts = mp };
}
```

## 3. Loading a TrenchBroom `.map` with Player Physics & Raycasting

```c
import "loki:csg";

void! demo() {
    csg.Map level = try csg.load_map("examples/csg/arena.map", 1.0 / 32.0, 64.0, false);

    // Find info_player_start
    csg.Entity[] spawns = csg.map_entities(level, "info_player_start");
    float px = spawns.len > 0 ? spawns[0].x : 0.0;
    float py = spawns.len > 0 ? spawns[0].y : 1.0;
    float pz = spawns.len > 0 ? spawns[0].z : 0.0;

    // Step player capsule with gravity + stair step-up
    csg.Slide s = csg.move_and_slide(level, px, py, pz, 0.0, -9.8, -4.0, 0.45, 1.75, 1.0 / 60.0, 0.55);

    // Cast a laser from eye height forward
    csg.Hit hit = csg.raycast_map(level, s.x, s.y + 1.5, s.z, 0.0, 0.0, -1.0, 100.0);
    if (hit.hit) print("Aimed at:", hit.material, "dist:", hit.t);

    // Check trigger volumes (jump pads, doors, secrets)
    int[] trigs = csg.triggers_at(level, s.x, s.y + 0.9, s.z, 0.5);
    for (int i = 0; i < trigs.len; i++) print("Inside trigger entity:", trigs[i]);
}
```
