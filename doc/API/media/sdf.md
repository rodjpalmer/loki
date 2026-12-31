# API — `loki:sdf` (3D Signed Distance Fields, Surface Nets & Skinning)

Zero-SDL native 3D Signed Distance Field sculpting and Surface Nets meshing engine with smooth blending, smooth carving, baked SDF ambient occlusion, triplanar UVs, and fast native 4-bone Linear Blend Skinning (LBS). Source of truth: [`loki/sdf/`](../../../loki/sdf/) (`core.odin`, `module.odin`).

```c
import "loki:sdf";
```

Right-handed Y-up coordinates matching `sdl:g3d`, rotation angles in degrees (`Ry * Rx * Rz`). Transforms and booleans are pipeable with `|>`.

## Primitives

| Signature | Notes |
|---|---|
| `Field sphere(float radius)` | |
| `Field ellipsoid(float rx, float ry, float rz)` | smooth approximate ellipsoid |
| `Field box(float w, float h, float d, float round = 0)` | rounded box |
| `Field capsule(x1, y1, z1, x2, y2, z2, r1, r2 = -1)` | exact tapered round cone (`r2 < 0` uses `r1`) |
| `Field cylinder(float radius, float height, float round = 0)` | Y-axis cylinder |
| `Field torus(float radius, float tube)` | horizontal torus |
| `Field plane(nx, ny, nz, offset = 0)` | half-space |

## Transforms, Booleans & Colour

| Signature | Notes |
|---|---|
| `Field translate(Field f, x, y, z)` | |
| `Field rotate(Field f, yaw, pitch, roll)` | degrees, `Ry * Rx * Rz` |
| `Field scale(Field f, float k)` | uniform scale |
| `Field mirror_x(Field f)` | bilateral symmetry across `x = 0` (`abs(p.x)`) |
| `Field displace(Field f, amp, freq, int seed = 0)` | trigonometric surface noise |
| `Field unite(a, b)`, `subtract(a, b)`, `intersect(a, b)` | hard CSG-like booleans |
| `Field smooth_union(a, b, float k = 0.1)` | polynomial `smin` + smooth RGB colour blending |
| `Field smooth_subtract(a, b, float k = 0.08)` | smooth cavity carving (eye sockets, hollows) |
| `Field smooth_intersect(a, b, float k = 0.08)` | smooth intersection |
| `Field onion(Field f, float thickness)` | hollow shell |
| `Field grow(Field f, float by)` | everywhere thicker by so much, thinner below 0: clothes over a body, with `intersect` for where they end |
| `Field paint(Field f, r, g, b)` | solid RGB `0..255` |
| `Field paint_grad(Field f, top_r, top_g, top_b, bot_r, bot_g, bot_b, y_lo, y_hi)` | vertical dorsal/belly gradient |

## Meshing & 4-Bone Skinning

| Signature | Notes |
|---|---|
| `float eval(Field f, x, y, z)` | signed distance (`< 0` inside, `> 0` outside) |
| `MeshData mesh(Field f, min_x, min_y, min_z, max_x, max_y, max_z, int res = 40, float ao = 0.45, float uv_scale = 2.5)` | Surface Nets extraction with 2 Newton steps, 4-tap tetrahedron normals, 3-tap baked AO, and triplanar UVs (12 floats/vertex for `g3d.mesh`) |
| `Skin bind_skin(MeshData m, float[] bones, float smoothness = 0.14)` | `bones`: 8 floats per capsule `[bone_idx, x1, y1, z1, x2, y2, z2, radius]`; stores top 4 normalized weights per vertex |
| `float[] deform(Skin s, float[] skin_matrices)` | applies `N * 16` column-major `world * inv_bind` matrices to rest positions & normals (pass directly to `g3d.update_mesh`) |
| `free_field(Field f)`, `free_skin(Skin s)`, `clear()` | release handles |
