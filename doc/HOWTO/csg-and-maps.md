# HOWTO — OpenSCAD CSG & TrenchBroom `.map` Levels

`loki:csg` combines an OpenSCAD-inspired `f64` CSG modeler with a Quake / TrenchBroom `.map` loader, raycasting, Quake-style capsule collision, and `.obj` / binary `.stl` export. Every function is listed in [API — `loki:csg`](../API/media/csg.md).

See [examples/3d/csg/csg.loki](../../examples/3d/csg/csg.loki) for a complete playable 3D arena combining a TrenchBroom `.map` level, procedural `std:art/shiny` textures, an OpenSCAD CSG monument, first-person `move_and_slide` movement, raycasting, triggers, and live `.obj`/`.stl` export.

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
        |> csg.shape_union(csg.cylinder(0.95, 1.8, 24, "brass") |> csg.translate(0, 0.9, 0))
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
        g3d.Material mat = g3d.material(210, 215, 225); // or resolve via std:art/shiny!
        mp.push(g3d.ModelPart{ .name = parts[i].material, .mesh = mesh, .material = mat });
    }
    return g3d.Model{ .parts = mp };
}
```

## 3. Flying and Walking Through a Solid

`collide_solid`, `slide_solid`, `contains` and `raycast_solid` work on the solid itself, so an arch can be flown through without a list of boxes to collide with. The first call sorts the polygons into a tree. After that a ball costs a few microseconds, even against a building of 700 polygons.

Build a shape once and use it in many places. The mesh is drawn with a `g3d.Transform`, and the ball is taken to the solid instead of the solid to the ball:

```c
import "loki:csg";

class Gate {
    float x, y, z;
    float yaw;          // degrees
}

csg.Solid arch;

void make_arch() {
    arch = csg.box(10, 8, 3, "stone")
        |> csg.difference(csg.box(5, 5, 4, "stone") |> csg.translate(0, -1.5, 0))
        |> csg.difference(csg.cylinder(2.5, 4, 20, "stone") |> csg.rotate(90, 0, 0) |> csg.translate(0, 1, 0));
}

// Where a ball ends up beside a gate: `hit` says if it touched it
csg.Hit touch(Gate g, float x, float y, float z, float radius) {
    float c = cos(g.yaw * PI / 180);
    float s = sin(g.yaw * PI / 180);
    float dx = x - g.x;
    float dz = z - g.z;
    csg.Hit h = csg.collide_solid(arch, dx * c - dz * s, y - g.y, dx * s + dz * c, radius);
    if (!h.hit) return h;
    float hx = h.x;             // and back to the world
    float nx = h.nx;
    h.x = g.x + hx * c + h.z * s;
    h.y += g.y;
    h.z = g.z - hx * s + h.z * c;
    h.nx = nx * c + h.nz * s;
    h.nz = h.nz * c - nx * s;
    return h;
}

void main() {
    make_arch();
    Gate g = Gate{100, 4, 50, 30};
    print(touch(g, 100, 3, 50, 1.5).hit);       // false: through the middle
    print(touch(g, 103.5, 3, 48, 1.5).hit);     // true: into the pillar
}
```

A solid lives until `free_solid`. Every step of a chain makes one, so build shapes when the game starts, not in each frame.

### Many Copies: Prefabs

`apps/explorer/prefabs.loki` carves 27 buildings, gates and ruins this way, each in some tens of milliseconds, and fills an endless world with them:

- **Name materials after what they are** (`"wall"`, `"light"`, `"rock"`), and look up the picture for each name when you draw. The same shape then suits every set of textures.
- **Build it twice**, near and plain: give the function that builds it a `bool near`, and leave out rims, windows and pillars when it is false. The plain ones have about a third of the triangles.
- **Copy the mesh into the chunk** with a turn and a size (`MeshAcc.add_model` in `terrain.loki`), one mesh for each material of a chunk. That is one draw call for each, however many copies there are.
- **Collide with the one `Solid`**, as `touch` does above: `terrain.hits_prefab` turns the ship back into the solid's own coordinates.
- **In a thread:** a spawned function that builds chunks makes its own solids. It can't use those of the main script.
- **Test it.** The tests there check that every mesh is closed, and push a ball through each opening.

## 4. Loading a TrenchBroom `.map` with Player Physics & Raycasting

```c
import "loki:csg";

void! demo() {
    csg.Map level = try csg.load_map("examples/3d/csg/assets/arena.map", 1.0 / 32.0, 64.0, false);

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
