# API — `sdl:g3d`

3D without writing shaders. Needs `window_open_3d`. Source of truth: [`loki/sdl3/g3d.odin`](../../../loki/sdl3/g3d.odin).

How to use it: [HOWTO — 3D basics](../../HOWTO/3d-basics.md).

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
| `float roll` | tilts the camera, in degrees, the way a `Transform`'s `roll` does |

| `g3d.Transform` | Notes |
|---|---|
| `float x, y, z` | position |
| `float yaw, pitch, roll` | around y, then x, then z |
| `float scale` | (1) |
| `float sx, sy, sz` | scale for each axis (`scale`) |

| `g3d.Material` | Notes |
|---|---|
| `int r, g, b, a` | `a`: 0 is opaque; below 255 blends. Draw those last, [far to near](#see-through-things) |
| `bool blend` | what the texture has between clear and solid is see-through too: smoke, glows, stained glass. Drawn like an `a` below 255. Without it, a texture only has holes |
| `Texture texture`, `bool smooth` | optional image, and whether to filter it |
| `bool unlit` | ignore the lights |
| `float specular`, `float shininess` | highlight strength 0..1, and size from 8 broad to 128 tight (32) |
| `bool wireframe` | |
| `float cut` | leaves out what has this alpha or less, 0 to 1 (0: only what is wholly see-through). About 0.5 for leaves and fences whose texture has mipmaps, which would grow solid far away |
| `bool pbr` | opt-in GGX/PBR surface lighting; legacy materials stay on the existing shader |
| `float roughness`, `float metallic` | PBR roughness 0..1 and metallic 0..1 (0.5 and 0) |
| `float ior`, `float clearcoat`, `float clearcoat_roughness` | dielectric IOR and clearcoat amount/roughness |
| `Texture orm_map` | AO/roughness/metallic texture in RGB; glTF/Occlusion-Roughness-Metallic layout |
| `Texture ao_map`, `height_map`, `emissive_map` | optional independent AO, height and emissive textures |
| `float height_scale` | how strongly `height_map` affects the PBR surface |

### Effects of a Material

All are off when left at 0. A material that uses none of them is drawn by the same shader as ever and costs nothing more. How to use them: [HOWTO — 3D effects](../../HOWTO/3d-effects.md).

| More of `g3d.Material` | Notes |
|---|---|
| `Texture normal_map`, `float bump` | light falls on the surface as if it had this shape, and how strong that is (1). Green up, as in glTF and OpenGL. Its alpha says how shiny each place is: highlights and reflections |
| `Texture glow_map`, `float glow` | what shines by itself, and how bright (1 with a map). `glow` without a map makes all of the material shine in its own colour |
| `float reflect` | how much it reflects, 0 to 1. More at a flat angle. Reflects what `environment` gives, or else the sky colour of `begin` |
| `float blur` | of the reflections, 0 to 1 |
| `Texture mirror` | reflects this instead, on flat ground: the `.texture` of a target that `begin_mirror` has drawn |
| `float slide_u`, `float slide_v` | moves the normal and glow maps over the surface, 1 being the whole picture. Two copies of the normal map cross then, as waves do |
| `float fade_from`, `float fade_to` | it dissolves with the distance to the camera, between these two. Give it an `a` below 255, such as 254: for fine detail that lies over something plainer, so that nobody sees where it begins |
| `float rim` | light in the fine hairs of the outline, 0 to 1, most against the sun: fur, wool, moss, cloth |
| `float bare` | how much less of [`coat` and `wet`](#snow-sand-and-wetness) it gets, 0 to 1. 1: none, for what moves or is indoors |

`g3d.Mesh` has `vertices` and `triangles`, which are counts.

`g3d.Model` holds `ModelPart[] parts`, where each `g3d.ModelPart` has `string name`, `Mesh mesh`, and `Material material`.

| Signature | Notes |
|---|---|
| `Material material(int r, int g, int b)` | lit and opaque, with a little shine |
| `Material textured(Texture t)` | from a file, a canvas, or [generated](../../HOWTO/generated-textures.md). `mipmap_texture` keeps it calm far away |
| `Material mapped(Texture color, Texture normal, Texture glow = null)` | with a normal and a glow map, from files or [`textures.maps`](sdl3.md#generated-textures). Any of them can be `null` |
| `Material mapped_pbr(Texture albedo, Texture orm, Texture normal = null, Texture ao = null, Texture height = null, Texture emissive = null)` | opt-in PBR material. `orm` packs AO in R, roughness in G and metallic in B |
| `Transform at(float x, float y, float z)` | |
| `Transform facing(float x, float y, float z, float dx, float dy, float dz, float ux = 0, float uy = 1, float uz = 0)` | turned so that its front points along `dx dy dz`, and its top as near to `ux uy uz` as that allows |

The front of a `Transform` is -z, the way an unturned camera looks. To point the top of a mesh somewhere, such as the tip of a `cone`, give that direction as `ux uy uz` and one at right angles to it as `dx dy dz`.

## Meshes

Centred on the origin.

| Signature | Notes |
|---|---|
| `Mesh cube(float size)` | |
| `Mesh box(float w, float h, float d)` | |
| `Mesh plane(float w, float d, float uv_repeat)` | flat, facing up. `uv_repeat`: how often a texture repeats |
| `Mesh sphere(float radius, int segments)` | 16 to 64 segments |
| `Mesh cylinder(float radius, float height, int segments)` | |
| `Mesh cone(float radius, float height, int segments)` | point up |
| `Mesh capsule(float radius, float height, int segments)` | a cylinder with round ends, which are part of `height` |
| `Mesh ring(float inner, float outer, int segments)` | flat, facing up, and seen only from there. `inner` 0 makes a disc |
| `Mesh torus(float radius, float tube, int segments, int sides = 12)` | lying down. `radius` goes to the middle of the tube. `.pitch = 90` stands it up |
| `Mesh mesh(float[] vertices, int[] indices)` | your own: 12 floats a vertex, `x y z nx ny nz u v r g b a`, with colours 0..1 |
| `void update_mesh(Mesh m, float[] vertices)` | replaces the vertex buffer in place (must match vertex count; e.g. `sdf.deform`) |
| `Mesh! load_obj(string path)` | a Wavefront `.obj`; returns `.NotFound` / `.Invalid` on error |
| `Mesh! load_gltf_mesh(string path)` | a glTF 2.0 (`.gltf`/`.glb`) flattened into one `Mesh` (with node world transforms and base-color tints baked in) |
| `Model! load_gltf(string path, bool maps = false)` | a glTF 2.0 (`.gltf`/`.glb`) preserving parts, PBR base colors, and embedded/external textures. With `maps` also its normal maps and what glows (emissive) |
| `void draw_model(Model m, Transform t)` | draws all parts of a `Model` inside a `g3d` pass |
| `void draw_model_matrix(Model m, float[] matrix)` | draws a `Model` with a column-major 16-float matrix (same layout as `model_matrix`) |
| `void free_model(Model m)` | frees all part meshes in a `Model` |
| `void free_mesh(Mesh m)` | |

### Meshes of your own

`g3d.Builder` puts a mesh together piece by piece. Everything has the last colour that was set, or white, so one mesh can have many colours and be drawn at once. That is much quicker than many small meshes.

```c
g3d.Builder b = g3d.Builder{};
b.color(255, 80, 200);
b.quad(0, 0, 0,   1, 0, 0,   1, 1, 0,   0, 1, 0);
b.color(80, 200, 255);
b.face(0, 1, 0,   1, 1, 0,   0.5, 1.6, 0);
g3d.Mesh house = b.mesh();
```

| Method of `g3d.Builder` | Notes |
|---|---|
| `void color(int red, int green, int blue, int alpha = 255)` | for what comes after it. The material's colour is multiplied by it |
| `void face(x1, y1, z1, x2, y2, z2, x3, y3, z3)` | a flat triangle, seen from the side where its corners go counter-clockwise |
| `void quad(x1, y1, z1, ... x4, y4, z4)` | the same with four corners |
| `int vertex(float x, float y, float z, float nx, float ny, float nz, float u = 0, float v = 0)` | a corner and its normal, for smooth shapes. Gives its index |
| `void triangle(int i, int j, int k)` | three of those, in any order: seen from the side the normals point to |
| `Mesh mesh()` | a mesh of what is there so far |
| `void clear()` | |

## Drawing

Draw between `begin` and `end`. Lights and fog go back to their defaults at every `begin`.

| Signature | Notes |
|---|---|
| `void begin(gpu.Target t, Camera c, int r, int g, int b)` | clears to the colour |
| `void begin_keep(gpu.Target t, Camera c)` | draws over what's there |
| `void begin_mirror(gpu.Target t, Camera c, float height, int r, int g, int b)` | the scene as a flat mirror at this height shows it, for `.mirror` of a material. Draw the scene in it, then again in a pass of its own with the same camera. What is below the mirror is cut off, and what has this target as its mirror is left out |
| `void environment(Texture panorama, float strength = 1, bool visible = false)` | what `.reflect` shows: a picture of the world all around, twice as wide as high, with the horizon in the middle. `mipmap_texture` it for `.blur`. `visible` also draws it as the sky: then call it right after `begin` |
| `void end()` | |
| `void draw(Mesh m, Transform t, Material mat)` | |
| `void draw_matrix(Mesh m, float[] matrix, Material mat)` | draws with a column-major 16-float matrix (supports rotated children under non-uniformly scaled parents, e.g. `std:3d/rig`) |
| `void line(float x1, float y1, float z1, float x2, float y2, float z2, int r, int g, int b)` | |
| `void grid(float size, int cells, int r, int g, int b)` | on the ground, centred |
| `void sun(float dx, float dy, float dz, int r, int g, int b, float intensity)` | `dx dy dz`: the direction it shines |
| `void ambient(int r, int g, int b, float intensity)` | |
| `void point_light(float x, float y, float z, int r, int g, int b, float intensity, float range)` | up to 8 |
| `void fog(int r, int g, int b, float start, float end)` | |

### Many Copies

One mesh, thousands of times, in one call: grass, stones, trees, a crowd. [`std:3d/groundcover`](../std/3d.md#std3dgroundcover) grows meadows with it. How to use it: [HOWTO — grass, reeds and flowers](../../HOWTO/groundcover.md#many-of-anything).

| Signature | Notes |
|---|---|
| `Copies copies(float[] places)` | 8 floats for each: `x y z`, `yaw` in degrees, `size`, and `r g b` from 0 to 1, by which its colours are multiplied. `count` is how many there are |
| `void draw_copies(Mesh m, Copies c, Material mat, float sway = 0, float fade = 0)` | `sway`: how far the top goes in the wind, as a share of its height. `fade`: how far they are seen; they shrink away before that. 0: anywhere. Skipped when none of them can be in the picture |
| `void free_copies(Copies c)` | |
| `void wind(float dx, float dz, float strength, float time)` | where it blows to: for what has `sway`. 0 is still and 1 fresh |
| `void press(int i, float x, float y, float z, float radius)` | what has `sway` bends away from here. `i` from 0 to 7; a radius of 0 is nobody |

`wind` and `press` hold for all passes until they are called again. Copies take every material, cast shadows and are seen in mirrors like any mesh.

### Billboards

A picture that turns to the camera: monsters, things, plants, explosions. How to use them: [HOWTO — dungeons in 3D](../../HOWTO/dungeons-in-3d.md#monsters-that-look-at-you).

| Signature | Notes |
|---|---|
| `void billboard(Board b, Material mat)` | shows `mat.texture`. Light falls on it as on something round. What is clear in the picture is left out, also of its shadow |

| `class Board` | Notes |
|---|---|
| `float x, y, z` | the middle of its lower edge. If `round`: its middle |
| `float w, h` | its size. 0: from the other one, by the shape of the picture; both 0: 1 high |
| `int sx, sy, sw, sh` | the part of the texture, in pixels, as a `sprites.Part` has it. `sw` and `sh` 0: all of it |
| `bool flip` | left and right the other way round |
| `bool round` | turns up and down, too: smoke, flares. Otherwise it stays upright |
| `float spin` | with `round`: turned like a clock's hand, in degrees |

### See-through Things

They have to be drawn after the solid ones, and from far to near.

| Signature | Notes |
|---|---|
| `void sort()` | from here on, see-through things wait. Solid ones are drawn at once, as ever |
| `void sorted()` | draws those that wait, far to near. `end()` does it too |

A thing is as far away as the middle of its mesh, so cut large ones that go through each other into pieces. All copies of one `draw_copies` count as one thing. `std:3d/world` sorts what its `see_through` draws.

### Water

Waves, shallows, foam along the shore, rings, and the sky in it. [`std:3d/water`](../std/3d.md#std3dwater) has lakes and seas ready made, and makes the meshes. How to use it: [HOWTO — water, snow and rain](../../HOWTO/water-and-snow.md).

| Signature | Notes |
|---|---|
| `void draw_water(Mesh m, Transform t, Water w, float time)` | after everything solid. The mesh is flat and only moved, not turned or scaled; `u` of its corners is how deep it is there, in units, with 0 at the shore. Nothing in a `begin_shadow` pass or in its own mirror |
| `void splash(float x, float z, float time, float size = 1)` | rings that spread from here, in all water. The last 8 are seen. `time` as for `draw_water` |

| `g3d.Water`, a class | Notes |
|---|---|
| `int deep`, `int shallow` | its colours, `0xRRGGBB` |
| `float clear` | how far down one can see (0: 3) |
| `float depth` | how deep it is everywhere. 0: the mesh knows |
| `float waves`, `float length` | how high they go above the level, and from one to the next (0: 8). They get lower where it is shallow |
| `float to_x`, `float to_z`, `float speed` | where they go (0, 0: to +x), and how fast (0: 1, as real ones) |
| `float ripples` | small ones on top, about 0 to 1 |
| `float foam` | along the shore, down to this depth. High waves have some too |
| `float reflect`, `Texture mirror` | how much it reflects, 0 to 1: `environment` or the sky colour of `begin`, or this mirror at its level |

### Snow, Sand and Wetness

They lie on everything lit that is drawn after the call, until `end`, whatever its material; `bare` of a material keeps them off.

| Signature | Notes |
|---|---|
| `void coat(Coat c)` | what lies on all that looks up. `null`: nothing any more |
| `Coat snow(float amount)`, `sand(amount)`, `moss(amount)`, `ash(amount)` | 0 to 1 |
| `void wet(float amount, float puddles = 0)` | darker and shining, and how much of the flat ground is puddles, each 0 to 1 |

| `g3d.Coat`, a class | Notes |
|---|---|
| `int r, g, b`, `float amount`, `float shine` | |
| `float steep` | the steepest that it lies on: 0 only flat ground, 1 walls too (0: 0.6) |
| `float from`, `float over` | starts at this height, and all of it is there so many units higher. 0: at any height |
| `float size` | of the patches that it comes in (0: 1.5) |

### Sky

A sky that is worked out for every pixel, with sun, moon, stars, clouds and lightning. [`std:3d/sky`](../std/3d.md#std3dsky) fills it in for every hour and weather. How to use it: [HOWTO — sky and weather](../../HOWTO/sky-and-weather.md).

| Signature | Notes |
|---|---|
| `void draw_sky(Sky s, float time)` | right after `begin` or `begin_mirror` |
| `void paint_sky(gpu.Target t, Sky s, float time)` | outside of a pass: the whole of it as a picture, twice as wide as high, for `environment(t.texture)` |

| `g3d.Sky`, a class. Colours are `0xRRGGBB` | Notes |
|---|---|
| `int zenith`, `horizon`, `ground` | give `fog` the colour of the horizon |
| `float haze` | how far up the horizon's colour goes, 0 to 1 (0: 0.5) |
| `int sun`, `glow`, `float sun_dx`, `sun_dy`, `sun_dz` | of its disc and of the air around it; the direction it shines, as for `sun` |
| `float sun_size`, `sun_glow`, `stripes` | radius in degrees (0: no disc); 0 to 1; bars across a big sun |
| `int moon`, `float moon_dx`, `moon_dy`, `moon_dz`, `moon_size`, `moon_phase` | phase: 0 new, 0.5 full |
| `float stars`, `nebula`, `int nebula_color` | 0 to 1 |
| `float clouds`, `cloud_size`, `int cloud`, `cloud_shade` | how much of the sky, 0 to 1; their size (0: 1); where the sun is on them, and below |
| `float cloud_x`, `cloud_z` | where they have drifted to |
| `float flash`, `flash_x`, `flash_y`, `flash_z` | lightning behind the clouds, 0 to 1, and the direction to it |

### Shadows

The sun casts shadows in the passes that ask for them. Other passes are drawn as ever. How to use them: [HOWTO — 3D effects](../../HOWTO/3d-effects.md#shadows).

| Signature | Notes |
|---|---|
| `gpu.Target! shadow_target(int size)` | the picture that shadows are found with, `size` x `size` pixels: 1024 to 4096. Free it with `gpu.free_target` |
| `void begin_shadow(gpu.Target t, float dx, float dy, float dz, float x, float y, float z, float size)` | draw what casts shadows, and `end()`. `dx dy dz`: the direction of the light, as for `sun`. Covers a square of `size` units around `x y z`, and what is up to four times that far towards the sun |
| `void shadows(gpu.Target t, float strength = 1, float soft = 0)` | in the pass that shows the scene, before what the shadows fall on. `soft`: the width of their edges, in units |

Everything that is drawn casts a shadow, also `unlit` things, but not what is see-through, wireframes, lines and particles. `environment` and `shadows` do nothing in a `begin_shadow` pass, so the same function can draw both. Lamps (`point_light`) cast none. A target that `shadow_target` didn't make is a runtime error.

The result is in the target: show it with `draw_texture(view.texture, ...)`. [`sdl:effects`](effects.md) adds dust, rain and sparks to a pass, and bloom to the result.

## What is left out

A draw call whose mesh is outside the picture is skipped, in every pass: for a camera, a mirror, and the square of `begin_shadow`. So a game needn't check that itself, but a mesh is drawn as a whole as soon as a corner of the box around it may show. Cut large land into pieces, and join small ones: each draw call costs time on the CPU, about a microsecond, whatever its size.

| Signature | Notes |
|---|---|
| `Stats stats()` | since it was last asked: `drawn` and `skipped`, both draw calls, and `triangles` drawn. Ask once a frame |

## Positions and Matrices

| Signature | Notes |
|---|---|
| `float[] project(Camera c, gpu.Target t, float x, float y, float z)` | where a point lands in the target, as `[x, y]` in pixels. `[-1, -1]` if it's behind the camera |
| `float[] view_projection(Camera c, gpu.Target t)` | 16 floats, column-major, for your own shaders |
| `float[] model_matrix(Transform t)` | |
| `float[] mvp(Camera c, gpu.Target t, Transform model)` | |
