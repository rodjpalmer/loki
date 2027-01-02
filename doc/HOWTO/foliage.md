# HOWTO — Procedural 3D L-System Trees & Foliage (`std:life/foliage`)

`std:life/foliage` generates 3D trees, conifers, palms, weeping willows, bushes, ferns, coral, giant mushrooms, cyberpunk wire-trees, vines, and lightning bolts from stochastic 3D L-systems with zero external model or image assets. Every function and type is listed in [API — `std:life/foliage`](../API/std/life.md#stdlifefoliage).

See [examples/3d/foliage/foliage.loki](../../examples/3d/foliage/foliage.loki) for an interactive 3D studio browsing 13 example forms, live LOD switching, leaf-style overrides, procedural bark & alpha-cutout leaf textures, trunk colliders, mixed forest grove instancing, and `.obj` export.

## 1. One-Line Trees in `sdl:g3d`

`std:life/foliage` has no SDL dependency of its own — it runs identically in the VM, JIT, bundles, `loki-tp`, and background `spawn()` worker threads. Each generated `Plant` outputs `wood` and `leaves` `MeshData` already packed in `g3d.mesh()`'s 12-float vertex layout (`x y z nx ny nz u v r g b a`):

```c
import "std:life/foliage";
import "sdl:g3d";

foliage.Plant p = foliage.generate(foliage.wide_branching_spec(), 42);
g3d.Mesh trunk  = g3d.mesh(p.wood.vertices, p.wood.indices);
g3d.Mesh canopy = g3d.mesh(p.leaves.vertices, p.leaves.indices);

// Draw inside a g3d pass using vertex colors (white material tints 1:1):
g3d.draw(trunk,  g3d.Transform{.x = 4, .z = -6}, g3d.material(255, 255, 255));
g3d.draw(canopy, g3d.Transform{.x = 4, .z = -6}, g3d.material(255, 255, 255));
```

## 2. Procedural Bark & Alpha-Cutout Leaf Textures

For richer shading without shipping `.png` files, pair `std:life/foliage` with its built-in `loki:texture` recipes (or any recipe from `std:art/shiny`):

```c
import "std:life/foliage";
import "sdl:textures";
import "sdl:g3d";

textures.Maps bark = try textures.maps(foliage.bark_recipe(0x9A8C7C, 0xEBE2D4), 128);
Texture cards      = try textures.image(foliage.leaf_card_recipe(0xA0B89A, 0xFFFFFF), 128, 128);

g3d.Material wood_mat = g3d.mapped(bark.color, bark.normal, null);
g3d.Material leaf_mat = g3d.textured(cards);
leaf_mat.smooth = true;
leaf_mat.cut = 0.5;
```

Because `sdl:g3d` leaves out pixels whose alpha is no more than the material's `cut`, `leaf_card_recipe()` and `frond_recipe()` render crisp leaf silhouettes with full depth sorting and cast real shadows.

## 3. Customizing Species & Writing Your Own L-System Rules

Code-built growth forms such as `wide_branching_spec()` and `tiered_branching_spec()` return a mutable `foliage.Spec` you can tweak before calling `foliage.generate(sp, seed, lod)`. Named plant genomes are optional data under `std/prefab/flora`.

```c
// Autumn oak using crossed alpha-cutout leaf cards instead of low-poly clumps
foliage.Spec autumn = foliage.wide_branching_spec();
autumn.leaf_style     = .Cards;
autumn.leaf_color     = 0xC84218;
autumn.leaf_color_alt = 0xE89A24;
foliage.Plant tree    = foliage.generate(autumn, 108, 0);
```

Or define a completely new plant from scratch using the 3D turtle alphabet (`F`, `f`, `+ -`, `& ^`, `\ /`, `|`, `~`, `[ ]`, `!`, `"`, `L`, `W`):

```c
foliage.Spec bonsai = foliage.Spec{
    .name           = "bonsai",
    .axiom          = "F~+F~X",
    .rules          = [
        foliage.Rule{.sym = "X", .replacement = "[&+FX][\\-FX]~FL", .weight = 0.65},
        foliage.Rule{.sym = "X", .replacement = "[/-FX][^FX]FL",    .weight = 0.35},
    ],
    .iterations     = 3,
    .step_len       = 0.45,
    .len_decay      = 0.76,
    .radius         = 0.14,
    .radius_decay   = 0.68,
    .angle          = 38.0,
    .angle_jitter   = 0.28,
    .tropism        = 0.12,
    .root_flare     = 1.6,
    .wood_color     = 0x4E3626,
    .leaf_color     = 0xE87A9A,
    .leaf_color_alt = 0xFFC0D4,
    .leaf_style     = .Clump,
    .leaves_at_tips = true,
    .leaf_size      = 0.36,
    .leaf_count     = 3,
};
foliage.Plant p = foliage.generate(bonsai, 7, 0);
```

## 4. Forests, LODs, Colliders & `.obj` Export

* **Fast forest instancing:** Generate 3–6 seeded variants once at startup with `foliage.forest_variants(foliage.tiered_branching_spec(), 5, 100, 1)`, bake their `g3d.Mesh` handles, and draw them across hundreds of positions with varied `yaw` and `scale`. `foliage.forest_stream` makes the same ones one at a time, so that a loading screen can move on in between.
* **Built-in LODs:** Pass `lod = 0` (close-up), `lod = 1` (mid-range), or `lod = 2` (distant forest). Higher LODs cut iterations and cylinder sides while gently enlarging canopy pieces so the silhouette stays intact at a fraction of the triangles.
* **Collision & attachments:** Every `Plant` exposes `p.colliders` (trunk capsule segments), `p.segments` (the full 3D branch skeleton), and `p.tips` (branch tip positions and directions for attaching lanterns, fruit, glowing spores, or fireflies).
* **Wavefront `.obj` export:** Call `foliage.to_obj(p)` to serialize both `wood` and `leaves` groups to standard `.obj` text for inspection or external tools.
