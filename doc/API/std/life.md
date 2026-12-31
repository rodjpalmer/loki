# API — Standard Library: Living Things (`std:life/*`)

Animals and plants, written in Loki, in [`std/life`](../../../std/life). None of them needs a window.

See also: [Core (`std:*`)](core.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:life/fauna`](#stdlifefauna) | procedural 3D animals & wildlife over `std:3d/rig` + `loki:sdf` (5 body plans, 25 presets with painted coats, LOD 0–2, behaviours) |
| [`std:life/fauna_genes`](#stdlifefauna_genes) | 192-bit 3-chromosome procedural genetics (`body`, `coat`, `behavior`) over `std:life/fauna` + `std:art/shiny` |
| [`std:life/foliage`](#stdlifefoliage) | procedural 3D L-system trees, plants, fronds & bark/leaf textures |

## `std:life/fauna`

```c
import "std:life/fauna";
```

Procedural 3D animal & wildlife generator built on `std:3d/rig` and `loki:sdf` (with smooth 4-bone LBS skinning and rigid accents) with zero SDL dependency. Generates seamless SDF `MeshData` parts (12 floats/vertex matching `g3d.mesh`), vertex-coloured with counter-shading, baked SDF AO, and procedural coat/scale/plumage patterns (`Solid`, `Dorsal`, `Striped`, `Spotted`, `Banded`, `Calico`, `Patched`, `Points`).

| API | Notes |
|---|---|
| `enum BodyPlan` | `Quadruped`, `Avian`, `Aquatic`, `Sprawling`, `Arthropod` |
| `enum Pattern`, `HornStyle`, `EarStyle`, `Behavior`, `Habitat` | traits, markings, biomes, and AI states |
| `Spec`, `Animal`, `Part`, `MeshData` | `Animal.sk` (`rig.Rig`), `Animal.parts`, `set_root`, `animate`, `total_triangles()` |
| `Animal build(Spec spec)` | SDF-sculpted body + smooth LBS skinning + CSG/rigid accents, deterministic `seed` and `lod` (`0`..`2`) |
| `SurfaceKind` & `surface_recipe(kind, seed)` | `Fur`, `Feathers`, `FishScales`, `ReptileSkin`, `Chitin`, `Wool` → matching `std:art/shiny` normal-map recipe |
| `Animal.deform_part(i)` & `Animal.free()` | returns deformed 12-float vertices for `g3d.update_mesh` and releases `sdf.Skin` handles |
| `texture.Recipe coat(Spec spec)` | the whole skin as one picture: surface, colours and markings. With `spec.coated = true` before `build`, the mesh keeps only belly and shade in its colours and wraps this picture once around (`Part.coated`); paint it with `textures.maps`. Without it the markings are colours of the corners, as coarse as the mesh |
| `HornStyle`, `float horn_size` | `Curved`, `Antler`, `Tusks`, `RhinoHorn`, `Triple`, `Crown`, `Cattle`, `Hooked` |
| 25 presets | `wolf`, `deer`, `bear`, `fox`, `horse`, `eagle`, `crow`, `robin`, `shark`, `trout`, `koi`, `lizard`, `crocodile`, `snake`, `beetle`, `ant`, `spider`, `cow`, `sheep`, `goat`, `chamois`, `ibex`, `boar`, `gull`, `duck` (+ `*_spec`, `preset_names()`, `from_name(name, seed, lod)`) |
| `habitat_species(Habitat, seed, lod)`, `spec_for_taxon(taxon, seed, lod)` | maps biomes and GBIF/iNaturalist family names (`Canidae`, `Cervidae`, `Accipitridae`, `Salmonidae`, etc.) |
| `string preset_for(string taxon)` | the preset that looks like a latin species, genus or family, `""` if none does. `spec_for_taxon` always gives one |
| `Agent agent(Animal, home, initial, seed)` | `update(dt, neighbors, threat, has_threat, ground)` — `Graze`, `Wander`, `Flock` (boids), `Swim`, `Perch`, `Flee` |

## `std:life/fauna_genes`

```c
import "std:life/fauna_genes";
```

192-bit 3-chromosome procedural genetics over `std:life/fauna` and `std:art/shiny` with zero SDL dependency. Every bit pattern decodes losslessly (`encode(decode(g)) == g`) to a valid animated 3D creature, material recipe, and AI temperament.

| API | Notes |
|---|---|
| `struct Genome { u64 body; u64 coat; u64 behavior; }` | 3 independent 64-bit chromosomes; swap freely (`g with { coat = other.coat }`) |
| `decode_body` / `encode_body`, `decode_coat` / `encode_coat`, `decode_behavior` / `encode_behavior`, `decode` / `encode` | lossless bit-exact gene access (`BodyGenes`, `CoatGenes`, `BehaviorGenes`, `Decoded`) |
| `to_hex` / `from_hex`, `to_codons` / `from_codons` | 48-hex-digit and 96-base ACGT serialization (with `u64_*` single-chromosome helpers) |
| `to_spec(g, lod, name)`, `from_spec(spec)`, `preset(name)`, `preset_names()`, `build(g, lod)` | bridges all 17 `std:life/fauna` species and arbitrary genomes into `fauna.Animal` |
| `surface_recipe(g, seed)`, `bump_strength(g)`, `texture_key(g)` | builds `std:art/shiny` normal-map recipes with scaling, gloss, and combinable effects (`wet`, `mossy`, `snowy`, `weathered`, `scorched`); `texture_key` caches identical maps |
| `spawn_agent(g, animal, home, seed)` | applies `behavior` genes (`speed_scale`, `turn_rate`, `boldness`, `aggression`, `cohesion`, `separation`, `roam_radius`, `fear_radius`, `rest_bias`, `glide_bias`, `preferred_gait`) onto `fauna.Agent` |
| `diet`, `circadian`, `preferred_habitat`, `vocal_pitch`, `thermal_pref`, `describe`, `describe_behavior` | ecological metadata and readable summaries |
| `random`, `random_for_habitat`, `crossover`, `crossover_point`, `mutate`, `mutate_bits`, `breed` | deterministic `math.Rng` variation with `lock_plan` and `exotic_surfaces` toggles |
| `bit_distance`, `similarity`, `compatible`, `evolve_generation(pop, score, rng, ...)` | Hamming distance (`0..192`), weighted phenotypic similarity (`0..1`), and elitist tournament evolution |

## `std:life/foliage`

```c
import "std:life/foliage";
```

Procedural 3D L-system trees, conifers, palms, willows, bushes, ferns, coral, mushrooms, cyberpunk wire-trees, vines, and lightning bolts with zero external assets. Pure Loki (no SDL dependency), so it runs in the VM, JIT, bundles, `loki-tp`, and background `spawn()` worker threads. How to use it: [HOWTO — foliage](../../HOWTO/foliage.md). Example: [`examples/3d/foliage/foliage.loki`](../../../examples/3d/foliage/foliage.loki).

Each generated `Plant` emits `MeshData` (`vertices` as 12 floats/vertex `x y z nx ny nz u v r g b a` and `indices`, ready for `g3d.mesh(p.wood.vertices, p.wood.indices)`), plus `segments`, `tips`, `colliders`, and bounding box metadata.

### Built-in Species & Generation

| Signature | Notes |
|---|---|
| `Plant oak(int seed = 1, int lod = 0)` | broad deciduous oak (`Clump` canopy) |
| `Plant birch(...)`, `pine(...)`, `palm(...)`, `willow(...)` | tall white-bark birch, whorled conifer, curved frond palm, drooping weeping willow |
| `Plant bush(...)`, `fern(...)`, `dead_tree(...)`, `coral(...)` | dense shrub, ground frond rosette, gnarled snag, branching reef coral |
| `Plant mushroom(...)`, `cyber_tree(...)`, `vine(...)`, `lightning(...)` | domed mushroom cluster (`Caps`), angular neon conduit tree (`Nodes`), leafy vine (`Cards`), jagged electric bolt |
| `string[] species_names()` | all 13 built-in species names |
| `Spec spec(string name)` | customizable `Spec` for any named species (`oak_spec()`, `pine_spec()`, etc. also available directly); the oak if there is none. `Spec! try_spec(string name)` fails with `.NotFound` instead |
| `Plant species(string name, int seed = 1, int lod = 0)` | generate any built-in species by name |
| `string expand(Spec spec, int seed = 1, int lod = 0)` | stochastic L-system string expansion (`max_symbols` capped) |
| `Plant generate(Spec spec, int seed = 1, int lod = 0)` | full 3D turtle + foliage geometry builder (`lod = 0` high, `1` medium, `2` low) |
| `Plant[] forest_variants(Spec spec, int count, int base_seed = 1, int lod = 0)` | generates `count` seeded variants for instanced forests |
| `Iter<Plant> forest_stream(Spec spec, int count, int base_seed = 1, int lod = 0)` | the same, one after the other: a loading screen can move on between two |
| `string to_obj(Plant p, string name = "")` | exports `wood` and `leaves` groups as Wavefront `.obj` text |

### `LeafStyle` & Procedural Texture Recipes

`enum LeafStyle`: `None`, `Clump` (low-poly puff clusters), `Cards` (double-sided crossed quads), `Fronds` (arching V-folded ribbons), `Nodes` (geometric crystal/energy tips), `Caps` (domed mushroom caps with underside gills).

| Signature | Notes |
|---|---|
| `texture.Recipe bark_recipe(int dark = 0x3A2516, int light = 0x6E4E34, int seed = 0)` | seamless vertical bark recipe for `wood` meshes |
| `texture.Recipe leaf_card_recipe(int dark = 0x225420, int light = 0x68AC38, int seed = 0)` | alpha-cutout organic leaf cluster for `LeafStyle.Cards` (`alpha == 0` outside edges for `g3d` cutout) |
| `texture.Recipe frond_recipe(int dark = 0x266624, int light = 0x6AB03A, int seed = 0)` | alpha-cutout serrated frond blade for `LeafStyle.Fronds` |

### Turtle Alphabet (for custom `Spec` rules)

`F` forward + wood tube segment (with tapering, tropism, gravity, and seamless cylindrical UVs) · `f` forward without wood · `+`/`-` yaw · `&`/`^` pitch · `\`/`/` roll · `|` turn 180° · `~` organic 3D wiggle · `[`/`]` push/pop branch stack · `!` shrink radius · `"` shrink step length · `L` emit foliage · `W` emit radial whorl.
