# API — `sdl:g3d`

3D without writing shaders. Needs `window_open_3d`. Source of truth: [`loki/sdl3/g3d.odin`](../../loki/sdl3/g3d.odin).

How to use it: [HOWTO — 3D basics](../HOWTO/3d-basics.md).

```c
import "sdl:gpu";       // for gpu.Target, what you draw into
import "sdl:g3d";
```

Call these with the module's name in front: `g3d.cube(1)`. Right-handed, y up, angles in degrees, colours 0..255.

## Types

A field left at 0 means the default in brackets, so `g3d.Camera{}` and `g3d.Transform{}` work as they are.

| `g3d.Camera` | Notes |
|---|---|
| `float x, y, z` | where it is |
| `float tx, ty, tz` | what it looks at |
| `float fov` | vertical field of view (60) |
| `float near, far` | clip distances (0.1 and 1000) |
| `bool ortho`, `float size` | orthographic, and the height it then sees (10) |

| `g3d.Transform` | Notes |
|---|---|
| `float x, y, z` | position |
| `float yaw, pitch, roll` | around y, then x, then z |
| `float scale` | (1) |
| `float sx, sy, sz` | scale for each axis (`scale`) |

| `g3d.Material` | Notes |
|---|---|
| `int r, g, b, a` | `a`: 0 is opaque; below 255 blends. Draw those last, far to near |
| `Texture texture`, `bool smooth` | optional image, and whether to filter it |
| `bool unlit` | ignore the lights |
| `float specular`, `float shininess` | highlight strength 0..1, and size from 8 broad to 128 tight (32) |
| `bool wireframe` | |

`g3d.Mesh` has `vertices` and `triangles`, which are counts.

`g3d.Model` holds `ModelPart[] parts`, where each `g3d.ModelPart` has `string name`, `Mesh mesh`, and `Material material`.

| Signature | Notes |
|---|---|
| `Material material(int r, int g, int b)` | lit and opaque, with a little shine |
| `Material textured(Texture t)` | |
| `Transform at(float x, float y, float z)` | |

## Meshes

Centred on the origin.

| Signature | Notes |
|---|---|
| `Mesh cube(float size)` | |
| `Mesh box(float w, float h, float d)` | |
| `Mesh plane(float w, float d, float uv_repeat)` | flat, facing up. `uv_repeat`: how often a texture repeats |
| `Mesh sphere(float radius, int segments)` | 16 to 64 segments |
| `Mesh cylinder(float radius, float height, int segments)` | |
| `Mesh mesh(float[] vertices, int[] indices)` | your own: 12 floats a vertex, `x y z nx ny nz u v r g b a`, with colours 0..1 |
| `Mesh! load_obj(string path)` | a Wavefront `.obj`; returns `.NotFound` / `.Invalid` on error |
| `Mesh! load_gltf_mesh(string path)` | a glTF 2.0 (`.gltf`/`.glb`) flattened into one `Mesh` (with node world transforms and base-color tints baked in) |
| `Model! load_gltf(string path)` | a glTF 2.0 (`.gltf`/`.glb`) preserving parts, PBR base colors, and embedded/external textures |
| `void draw_model(Model m, Transform t)` | draws all parts of a `Model` inside a `g3d` pass |
| `void free_model(Model m)` | frees all part meshes in a `Model` |
| `void free_mesh(Mesh m)` | |

## Drawing

Draw between `begin` and `end`. Lights and fog go back to their defaults at every `begin`.

| Signature | Notes |
|---|---|
| `void begin(gpu.Target t, Camera c, int r, int g, int b)` | clears to the colour |
| `void begin_keep(gpu.Target t, Camera c)` | draws over what's there |
| `void end()` | |
| `void draw(Mesh m, Transform t, Material mat)` | |
| `void line(float x1, float y1, float z1, float x2, float y2, float z2, int r, int g, int b)` | |
| `void grid(float size, int cells, int r, int g, int b)` | on the ground, centred |
| `void sun(float dx, float dy, float dz, int r, int g, int b, float intensity)` | `dx dy dz`: the direction it shines |
| `void ambient(int r, int g, int b, float intensity)` | |
| `void point_light(float x, float y, float z, int r, int g, int b, float intensity, float range)` | up to 8 |
| `void fog(int r, int g, int b, float start, float end)` | |

The result is in the target: show it with `draw_texture(view.texture, ...)`.

## Positions and Matrices

| Signature | Notes |
|---|---|
| `float[] project(Camera c, gpu.Target t, float x, float y, float z)` | where a point lands in the target, as `[x, y]` in pixels. `[-1, -1]` if it's behind the camera |
| `float[] view_projection(Camera c, gpu.Target t)` | 16 floats, column-major, for your own shaders |
| `float[] model_matrix(Transform t)` | |
| `float[] mvp(Camera c, gpu.Target t, Transform model)` | |
