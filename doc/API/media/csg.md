# API — `loki:csg` (OpenSCAD-Style CSG, TrenchBroom `.map` Loader, Physics & Exports)

Pure, zero-SDL-dependency `f64` Constructive Solid Geometry engine and Quake / TrenchBroom `.map` level loader with direct `sdl:g3d` mesh output, Wavefront `.obj` & binary `.stl` export, exact raycasting, convex-brush sphere collision, Quake-style capsule `move_and_slide`, and trigger volume queries. Source of truth: [`loki/csg/`](../../../loki/csg/) (`core.odin`, `boolean.odin`, `collide.odin`, `export.odin`, `map.odin`, `module.odin`).

How to use it: [HOWTO — CSG and TrenchBroom Maps](../../HOWTO/csg-and-maps.md).

```c
import "loki:csg";
```

Right-handed Y-up coordinates (matching `sdl:g3d`), angles in degrees. All transforms and booleans return new `Solid` handles and chain cleanly with `|>`.

## Types

| Type | Fields |
|---|---|
| `csg.Solid` | `int id, polygons`; `float min_x, min_y, min_z, max_x, max_y, max_z` |
| `csg.MeshData` | `string material`; `float[] vertices` (12 floats/vertex for `g3d.mesh`); `int[] indices`; `int vertex_count, triangle_count` |
| `csg.Map` | `int id, entity_count, brush_count`; `float scale, min_x..max_z` |
| `csg.Entity` | `int index`; `string classname`; `float x, y, z, angle`; `bool has_brushes`; `int brush_count`; `float min_x..max_z`; `map[string]string props` |
| `csg.Hit` | `bool hit`; `float t, x, y, z, nx, ny, nz`; `string material`; `int entity_index, brush_index` |
| `csg.Slide` | `float x, y, z, vx, vy, vz`; `bool on_ground, on_wall, on_ceiling`; `float nx, ny, nz`; `string hit_material` |

## OpenSCAD Primitives & 2D→3D Extrude / Revolve

| Signature | Notes |
|---|---|
| `Solid box(float w, float h, float d, string material = "default")` | Axis-aligned box centered at origin |
| `Solid cube(float size, string material = "default")` | Cube centered at origin |
| `Solid sphere(float radius, int segments = 16, string material = "default")` | Watertight UV sphere |
| `Solid cylinder(float radius, float height, int segments = 20, string material = "default")` | Y-axis cylinder centered at origin |
| `Solid frustum(float r_bottom, float r_top, float height, int segments = 20, string material = "default")` | Tapered cylinder / frustum |
| `Solid cone(float radius, float height, int segments = 20, string material = "default")` | Cone pointing up (`+Y`) |
| `Solid torus(float radius, float tube, int segments = 20, int sides = 12, string material = "default")` | Horizontal torus |
| `Solid prism(float radius, float height, int sides = 6, string material = "default")` | N-sided regular prism |
| `Solid polyhedron(float[] points, int[] faces, int[] face_sizes, string material = "default")` | Custom mesh (`points` = `x,y,z` triples; `faces` = vertex indices; `face_sizes` = vertex count per face) |
| `Solid from_planes(float[] planes, string material = "default", float uv_scale = 1.0)` | Convex solid from outward half-space planes (`nx, ny, nz, w` quads) |
| `float[] circle(float radius, int segments = 24)`, `float[] rect(float w, float h)` | 2D CCW point lists (`x, y` pairs) |
| `Solid linear_extrude(float[] points2d, float height, float twist = 0.0, float scale_top = 1.0, int slices = 1, string material = "default")` | Extrudes convex or concave 2D polygon along Y with optional twist & taper |
| `Solid rotate_extrude(float[] points2d, float angle = 360.0, int segments = 24, string material = "default")` | Revolves a 2D `(radius, y)` profile around Y (auto-caps when `angle < 360`) |

## Pipeable Transforms, Booleans & Convex Hull

| Signature | Notes |
|---|---|
| `Solid translate(Solid s, float x, float y, float z)` | Moves solid |
| `Solid rotate(Solid s, float pitch, float yaw, float roll)` | Rotates in degrees (around X, Y, Z matching `sdl:g3d`) |
| `Solid scale(Solid s, float k)`, `Solid scale_xyz(Solid s, float sx, float sy, float sz)` | Uniform or per-axis scaling |
| `Solid mirror(Solid s, float nx, float ny, float nz)` | Mirrors across plane through origin (flips winding to stay outward) |
| `Solid paint(Solid s, string material, int r = 255, int g = 255, int b = 255, int a = 255)` | Tags material name and vertex color tint |
| `Solid box_uv(Solid s, float scale = 1.0)` | Recomputes planar/box UVs across all faces |
| `Solid shape_union(Solid a, Solid b)` | Boolean union `A ∪ B` |
| `Solid difference(Solid a, Solid b)` | Boolean subtraction `A \ B` |
| `Solid intersection(Solid a, Solid b)` | Boolean intersection `A ∩ B` |
| `Solid simplify(Solid s)` | The same shape in fewer polygons: joins neighbours that lie in one plane and have the same material, colour and texture mapping. The booleans, `hull` and the ends of `linear_extrude` do it by themselves; use it on a `polyhedron` or a solid from a map |
| `Solid shape_union_all(Solid[] solids)` | Merges an array of solids |
| `Solid hull(Solid[] solids)` | Exact 3D convex hull wrapping all input solids |
| `void free_solid(Solid s)` | Releases a solid handle |

Spawned functions can make solids too. A solid or map can only be used by the function that made it, so send its `MeshData` through the queue, not the `Solid`; anything else is a runtime error. Each keeps its solids until they are freed.

A face that a cut doesn't change stays whole, and the pieces of the others are joined where they can be. A box that is moved with `translate` takes its texture along, so its sides don't join those of the box beside it; call `box_uv` on the result, or on both, for a texture that runs on.

## `sdl:g3d` Mesh Extraction & `.obj` / Binary `.stl` Exports

| Signature | Notes |
|---|---|
| `MeshData[] to_parts(Solid s)` | Batches triangles by `material` name; pass each part to `g3d.mesh(p.vertices, p.indices)`. Closed, without cracks where a long edge meets two short ones |
| `MeshData to_mesh_data(Solid s)` | Flattens all polygons into a single `MeshData` |
| `void! export_obj(Solid s, string path)` | Exports Wavefront `.obj` with `v`/`vt`/`vn` and `usemtl` material groups (Bastion `.Fs_Mutate` checked) |
| `void! export_stl(Solid s, string path)` | Exports standard Binary `.stl` ready for 3D printing slicers (Bastion `.Fs_Mutate` checked) |

## Quake / TrenchBroom `.map` Loader

Supports both **Valve 220** (TrenchBroom default) and **Standard Quake** formats. Automatically converts Quake Z-up coordinates to Loki Y-up (`(x, y, z) -> (x*scale, z*scale, -y*scale)`), preserves exact Valve 220 UV projection, and honors tool textures (`skip`/`nodraw`/`caulk` = invisible, `clip`/`playerclip` = collision-only, `trigger` / `trigger_*` = trigger volume only, `origin` = brush entity pivot).

| Signature | Notes |
|---|---|
| `Map! load_map(string path, float scale = 0.03125, float tex_size = 64.0, bool csg_merge = false)` | Loads a `.map` file (`scale = 1/32` ≈ 32 Quake units/m; `csg_merge = true` removes hidden interior brush faces) |
| `Map! parse_map(string text, float scale = 0.03125, float tex_size = 64.0, bool csg_merge = false)` | Parses `.map` text directly from a string |
| `void free_map(Map m)` | Frees map geometry & brush data |
| `Entity[] map_entities(Map m, string classname = "")` | Lists all entities (or filters by `classname`, e.g. `"light"`, `"info_player_start"`) |
| `MeshData[] map_parts(Map m, int entity_index = 0)` | Material-batched `MeshData[]` for `worldspawn` (`0`), any brush entity, or all entities (`-1`) |
| `Solid map_entity_solid(Map m, int entity_index = 0)` | Extracts an entity's visible geometry as a `csg.Solid` (for CSG ops or export) |
| `void! export_map_obj(Map m, string path, int entity_index = -1)`, `void! export_map_stl(...)` | Exports map (or one entity) to `.obj` / binary `.stl` |

## Raycast & Collision Physics

| Signature | Notes |
|---|---|
| `Hit raycast_solid(Solid s, float ox, float oy, float oz, float dx, float dy, float dz, float max_dist = 1000.0)` | The first face a ray meets. From inside it is the back of one: the normal points along the ray |
| `Hit collide_solid(Solid s, float x, float y, float z, float radius)` | Pushes a ball out of a solid, the shortest way, also from deep inside. `x, y, z` is where it ends up. Holes, windows and arches are open |
| `Slide slide_solid(Solid s, float x, float y, float z, float vx, float vy, float vz, float radius, float height, float dt, float step_height = 0.5)` | `move_and_slide` against a solid |
| `bool contains(Solid s, float x, float y, float z)` | Is this point inside? Needs a closed solid |
| `Hit raycast_map(Map m, float ox, float oy, float oz, float dx, float dy, float dz, float max_dist = 1000.0, bool include_triggers = false)` | Exact convex-brush slab raycast returning hit position, outward normal, texture `material`, `entity_index`, and `brush_index` |
| `Hit collide_sphere(Map m, float x, float y, float z, float radius)` | Resolves sphere penetration against all solid & `clip` brushes (exact face/edge/corner closest point); `x, y, z` holds the resolved center |
| `Slide move_and_slide(Map m, float x, float y, float z, float vx, float vy, float vz, float radius, float height, float dt, float step_height = 0.5)` | Quake-style sub-stepped vertical capsule slide (feet at `x, y, z`) with automatic stair step-up and ground/wall/ceiling flags |
| `int[] triggers_at(Map m, float x, float y, float z, float radius)` | Returns entity indices of all overlapping `trigger` volumes |
