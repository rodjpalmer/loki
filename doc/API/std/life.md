# API — Standard Library: Living Things (`std:life/*`)

Animals, plants and what people build, written in Loki. None of the modules here needs a window.

See also: [Core (`std:*`)](core.md), [Art (`std:art/*`)](art.md), [Game (`std:game/*`)](game.md), [Earth (`std:earth/*`)](earth.md), [UI (`std:ui/*`)](ui.md), [2D (`std:2d/*`)](2d.md), [3D (`std:3d/*`)](3d.md), [Audio (`std:audio/*`)](audio.md).

| Module | Description |
|---|---|
| [`std:life/fauna`](#stdlifefauna) | procedural 3D animals & wildlife over `std:3d/rig` + `loki:sdf` (5 body plans, 25 presets with painted coats, LOD 0–2, behaviours) |
| [`std:prefab/fauna/animal`](#stdprefabfaunaanimal) | optional TOML descriptions for the shared animal model |
| [`std:life/genes`](#stdlifegenes) | how genes work for any kind of life: a struct with tags is a chromosome of 64 bits |
| [`std:life/fauna_genes`](#stdlifefauna_genes) | 192-bit 3-chromosome procedural genetics (`body`, `coat`, `behavior`) over `std:life/fauna` + `std:art/shiny` |
| [`std:3d/humanoid`](#std3dhumanoid) | people over `std:3d/rig` + `loki:sdf`, with configurable faces, hair, clothing and animation |
| [`std:prefab/fauna/human`](#stdprefabfaunahuman) | optional human TOML descriptions |
| [`std:life/humanoid_genes`](#stdlifehumanoid_genes) | those people from three `u64`s (`body`, `looks`, `behavior`), to breed, mutate and describe |
| [`std:3d/alien`](#std3dalien) | alien model factory over `std:3d/rig` + `loki:sdf`, with eleven body plans |
| [`std:prefab/fauna/alien`](#stdprefabfaunaalien) | optional TOML descriptions for the alien factory |
| [`std:life/alien_genes`](#stdlifealien_genes) | experimental alien genetics, independent of prefab descriptions |
| [`std:life/texture_genes`](#stdlifetexture_genes) | textures from three `u64`s: random ones, their children, and glowing ones from elsewhere |
| [`std:life/flora_genes`](#stdlifeflora_genes) | plants from three `u64`s: trees, cactus, coral, grass, their children, and where they grow |
| [`std:life/building_genes`](#stdlifebuilding_genes) | houses, shops, towers, castles and temples of 32 cultures from three `u64`s, cut with `loki:csg` |
| [`std:demo/biome`](#stddemobiome) | whole worlds from three `u64`s: land, water, plants, animals, weather and a town that belong together |
| [`std:life/tufts`](#stdlifetufts) | the shapes of small plants for `std:3d/groundcover` |
| [`std:life/foliage`](#stdlifefoliage) | procedural 3D L-system trees, plants, fronds & bark/leaf textures |

## Optional prefab data

The files under `std/prefab/` are starting points, not automatically bundled stock. Copy the files an application chooses into its own `assets`; bundles and native applications include those copies. To replace them, change the app-owned files explicitly. Do not silently merge them with builtins.

Prefab readers accept caller-supplied TOML. If a consumer uses genetics, it must check the declared `genetics.system` and decode the genome with that system; a model-only consumer can ignore genetics. Isolated VMs embed module source, not these data files, so pass chosen data to them explicitly. Version the data, generator, genome and seeds together for reproducible results. Some legacy fauna and flora catalogs are still being migrated; see [refactor.md](../../../refactor.md).

## `std:life/fauna`

```c
import "std:life/fauna";
```

Procedural 3D animal & wildlife generator built on `std:3d/rig` and `loki:sdf` (with smooth 4-bone LBS skinning and rigid accents) with zero SDL dependency. Generates seamless SDF `MeshData` parts (12 floats/vertex matching `g3d.mesh`), vertex-coloured with counter-shading, baked SDF AO, and procedural coat/scale/plumage patterns (`Solid`, `Dorsal`, `Striped`, `Spotted`, `Banded`, `Calico`, `Patched`, `Points`).

| API | Notes |
|---|---|
| `enum BodyPlan` | `Quadruped`, `Avian`, `Aquatic`, `Sprawling`, `Arthropod` |
| `enum Pattern`, `HornStyle`, `EarStyle`, `Behavior` | traits, markings and AI states |
| `Spec`, `Animal`, `Part`, `MeshData` | `Animal.sk` (`rig.Rig`), `Animal.parts`, `set_root`, `animate`, `total_triangles()` |
| `Animal build(Spec spec)` | SDF-sculpted body + smooth LBS skinning + CSG/rigid accents, deterministic `seed` and `lod` (`0`..`2`) |
| `SurfaceKind` & `surface_recipe(kind, seed)` | `Fur`, `Feathers`, `FishScales`, `ReptileSkin`, `Chitin`, `Wool` → matching `std:art/shiny` normal-map recipe |
| `MeshData Animal.pose(string[] but = [])` | the animal as it stands now, as one mesh, without the parts named. For herds: make a few poses once, instead of moving the bones of each animal in each frame |
| `Animal.deform_part(i)` & `Animal.free()` | returns deformed 12-float vertices for `g3d.update_mesh` and releases `sdf.Skin` handles |
| `texture.Recipe coat(Spec spec)` | the whole skin as one picture: surface, colours and markings. With `spec.coated = true` before `build`, the mesh keeps only belly and shade in its colours and wraps this picture once around (`Part.coated`); paint it with `textures.maps`. Without it the markings are colours of the corners, as coarse as the mesh |
| `HornStyle`, `float horn_size` | `Curved`, `Antler`, `Tusks`, `RhinoHorn`, `Triple`, `Crown`, `Cattle`, `Hooked` |
| 25 presets | `wolf`, `deer`, `bear`, `fox`, `horse`, `eagle`, `crow`, `robin`, `shark`, `trout`, `koi`, `lizard`, `crocodile`, `snake`, `beetle`, `ant`, `spider`, `cow`, `sheep`, `goat`, `chamois`, `ibex`, `boar`, `gull`, `duck` (+ `*_spec`, `preset_names()`, `from_name(name, seed, lod)`) |
| Optional taxonomy mapping | `std:demo/fauna_taxa.preset_for(taxon)` maps a Latin name, genus or family to a demo animal name, or `""` if none matches. The application chooses how to resolve that name. |
| `Agent agent(Animal, home, initial, seed)` | `update(dt, neighbors, threat, has_threat, ground)` — `Graze`, `Wander`, `Flock` (boids), `Swim`, `Perch`, `Flee` |

## `std:prefab/fauna/animal`

`animal.read(text, source)` parses a caller-supplied version-1 TOML description,
with a `[spec]` and optional `[genetics]` table. `decode` returns the model
spec alone. The genetic system is metadata, not an automatic import. Converted
species descriptions are under `std/prefab/fauna/animal`, `bird`, `fish` and
`insect`; these snapshots are not automatically bundled. The legacy named
catalog is still used by existing fauna and biome callers while migration is
in progress.

## `std:life/genes`

A chromosome is a `u64`, and a struct says what its bits mean. From that come reading, writing, crossing, mutating and comparing, for every kind of life. The same dice give the same child in the VM, without the JIT and from `loki-tp`.

```c
import "loki:math";
import "std:life/genes";

struct Leaf {
    @bits(3) @choice(5) int shape;      // one of 0 to 5
    @bits(4) int size;                  // more or less: blends, and drifts by steps
    @bits(5) @wheel int hue;            // goes round: 31 is next to 0
    @bits(32) int more;
    @bits(20) int rest;                 // 64 bits in all, the first field lowest
}
const genes.Locus[] LEAF = genes.table(type_of(Leaf));

math.Rng rng = math.rng(7);
u64 child = genes.cross(LEAF, genes.random(rng), genes.random(rng), rng);
child = genes.mutate(LEAF, child, rng, genes.Drift{ .rate = 0.08 });
float size = genes.span(genes.decode<Leaf>(LEAF, child).size, 15, 0.2, 1.5);
```

| Tag | Meaning |
|---|---|
| `@bits(n)` | how many bits, 1 to 32. Every field needs it, and is an `int` |
| none | an amount: a child can land between its parents, mutation goes by steps |
| `@choice`, `@choice(n)` | one of several things without an order; chance picks 0 to `n` only |
| `@wheel` | a hue: inherited whole, drifts by steps, all the way round |
| `@flags` | bits that are on or off for themselves |
| `@plain(n)` | chance picks 0 to `n`, and more only with `Drift.exotic`. For flags: the number of the highest bit |
| `@kind` | what it is at heart, such as a body plan: stays as it is with `Drift.lock` |
| `@showy` | changes more often the more `Drift.drama` there is |

| Signature | Notes |
|---|---|
| `Locus[] table(Type t)` | the genes of a struct. `Locus`: `name`, `kind`, `at` (lowest bit), `bits`, `most`, `top`, `plain`, `whole`, `showy` |
| `T decode<T>(Locus[] t, u64 c)`, `u64 encode<T>(Locus[] t, T genes)` | all genes at once, without loss for all 2^64 values |
| `Locus find(t, string name)`, `int read(u64 c, Locus l)`, `u64 write(u64 c, Locus l, int v)` | one gene. `find` gives `null` if there is none |
| `u64 random(rng)`, `int extreme(rng, int most)` | any chromosome; a value that is mostly near one of the ends |
| `u64 cross(t, a, b, rng, blend = true)` | each gene from one of the two |
| `u64 mutate(t, c, rng, Drift d)` | `Drift{ rate, drama, lock, exotic }`. `rate`: how often each gene changes; `drama`: how often by a leap to an end |
| `u64[] splice(a, b, int at)`, `flip(c, rng, flips = 1)`, `int distance(a, b)` | for several chromosomes: cut at one bit, turn bits over, count those that differ |
| `float likeness(t, a, b)`, `string[] differences(t, a, b)` | 0 to 1 by what the genes mean; the names of those that differ |
| `T[] evolve<T>(T[] pop, float(T) score, T(T, T) breed, rng, elite = 2)` | the next generation of anything |
| `string to_hex(c)`, `u64[]! from_hex(s, int count)`, `to_acgt`, `from_acgt` | as text, for any number of chromosomes |
| `float share(v, most)`, `span(v, most, lo, hi)`, `int nearest(x, lo, hi, most)` | a gene as 0 to 1, as a size, and back |
| `color.RGB colour(hue, hue_most, sat, val)`, `ColourGenes colour_genes(c, hue_most)` | the colours that all kinds of life share, of [`std:art/color`](art.md#stdartcolor) |

## `std:life/fauna_genes`

```c
import "std:life/fauna_genes";
```

192-bit 3-chromosome procedural genetics over `std:life/fauna` and `std:art/shiny` with zero SDL dependency. How the genes work is in [`std:life/genes`](#stdlifegenes). Every bit pattern decodes losslessly (`encode(decode(g)) == g`) to a valid animated 3D creature, material recipe, and AI temperament.

| API | Notes |
|---|---|
| `struct Genome { u64 body; u64 coat; u64 behavior; }` | 3 independent 64-bit chromosomes; swap freely (`g with { coat = other.coat }`) |
| `decode_body` / `encode_body`, `decode_coat` / `encode_coat`, `decode_behavior` / `encode_behavior`, `decode` / `encode` | lossless bit-exact gene access (`BodyGenes`, `CoatGenes`, `BehaviorGenes`, `Decoded`). `BODY`, `COAT` and `BEHAVIOR` are their tables for `genes.differences` and the like; `all(g)` and `of(c)` go to three `u64`s and back |
| `to_hex` / `from_hex`, `to_codons` / `from_codons` | 48-hex-digit and 96-base ACGT serialization |
| `to_spec(g, lod, name)`, `from_spec(spec)`, `preset(name)`, `preset_names()`, `build(g, lod)` | bridges all 25 `std:life/fauna` species and arbitrary genomes into `fauna.Animal`. `from_spec` finds the nearest genome: sizes come back within some percent |
| `surface_recipe(g, seed)`, `bump_strength(g)`, `texture_key(g)` | builds `std:art/shiny` normal-map recipes with scaling, gloss, and combinable effects (`wet`, `mossy`, `snowy`, `weathered`, `scorched`); `texture_key` caches identical maps |
| `default_behavior(g)` | what it does all day, as far as its body can: only birds flock and perch, only fish swim |
| `spawn_agent(g, animal, home, seed)` | applies `behavior` genes (`speed_scale`, `turn_rate`, `boldness`, `aggression`, `cohesion`, `separation`, `roam_radius`, `fear_radius`, `rest_bias`, `glide_bias`, `preferred_gait`) onto `fauna.Agent` |
| `diet`, `circadian`, `preferred_habitat`, `vocal_pitch`, `thermal_pref`, `describe`, `describe_behavior` | ecological metadata and readable summaries; habitat is an application-defined integer code. Older genomes retain codes from the previous eight-habitat scheme; no land/water/air mapping is implied |
| `random`, `crossover`, `crossover_point`, `mutate`, `mutate_bits`, `breed` | deterministic `math.Rng` variation with `lock_plan` and `exotic_surfaces` toggles |
| `bit_distance`, `similarity`, `compatible`, `evolve_generation(pop, score, rng, ..., drama)` | Hamming distance (`0..192`), weighted phenotypic similarity (`0..1`), and elitist tournament evolution |

## `std:3d/humanoid`

```c
import "std:3d/humanoid";
```

People, sculpted with `loki:sdf` onto a skeleton of `std:3d/rig`. It needs no SDL. A person is a list of parts (head, eyes, hair, hands, top, skirt, belt, boots, ...), each of one stuff, with its colours in the corners of its mesh. Skin is only made where one sees it. [examples/3d/humanoid](../../../examples/3d/humanoid/humanoid.loki) draws them.

```c
humanoid.Human own = humanoid.build(humanoid.Spec{ .height = 1.70, .frame = .Feminine, .hair = .Bun, .garment = .Dress,
    .fabric = .Checked, .trim = .Shawl, .skin = color.rgb(214, 160, 128), .hair_color = color.rgb(90, 50, 30),
    .eye_color = color.rgb(80, 110, 80), .garment_color = color.rgb(70, 96, 120), .accent = color.rgb(200, 180, 140) });
```

| API | Notes |
|---|---|
| `class Spec` | sizes (`height` in metres; `bulk`, `shoulder`, `hip`, `limb_len`, `limb_thick`, `head_size`, `neck_len`, `nose`, `eyes`, `horn_size` around 1, and 0 is 1), the enums below, `garment_coverage` (0..1 how long it is, 0: as usual), `skin`, `hair_color`, `eye_color`, `garment_color`, `accent`, `seed`, `lod` |
| `enum Frame`, `Stance`, `Face` | `Masculine`, `Feminine`; `Upright`, `Relaxed`, `Hunched`, `Proud`; `Oval`, `Square`, `Long`, `Round`, `Sharp`, `Broad`, `Rugged`, `Delicate` |
| `enum HairStyle`, `Beard` | 16 of hair, `Bald` to `Shaved`; `None`, `Stubble`, `Moustache`, `Goatee`, `Short`, `Full`, `Long`, `Sides` |
| `enum Garment`, `Fabric`, `Trim` | `Wrap`, `Rags`, `Tunic`, `Dress`, `Robe`, `Coat`, `Armour`, `Ceremonial`; `Linen`, `Wool`, `Striped`, `Checked`, `Quilted`, `Patched`, `Silk`, `Felt`; `None`, `Hem`, `Border`, `Sash`, `Buttons`, `Shawl`, `Hood`, `Cloak` |
| `enum Accessory`, `Marks`, `Makeup` | `None`, `Hat`, `Staff`, `Spear`, `Satchel`, `Pack`, `Sword`, `Necklace`; freckles, scars, tattoos and the like; kohl, painted lips, stripes and the like |
| `enum EarShape`, `HornKind` | `Rounded`, `Pointed`, `Large`, `None`; `None`, `Nub`, `Curved`, `Ram` |
| `Human build(Spec)` | `lod` 0: 100,000 to 170,000 triangles, about a second. 1: a third of that. 2: about 10,000, for crowds, in a twentieth of a second |
| `Human` | `parts`, `sk` (`rig.Rig`), `hum` (`rig.Humanoid`), `set_root(pos, yaw, ...)`, `animate(phase, speed, time, has_look, look_target, ground)`, `deform_part(i)`, `total_triangles()`, `free()` |
| `class Part` | `name`, `stuff`, `mesh`, `specular`, `shininess`. If `skinned`, `deform_part(i)` gives the corners for `g3d.update_mesh`; if not, draw it with the matrix of `bone` |
| `texture.Recipe surface(Part, Spec)` | threads, hair, leather, metal: light and relief, nearly white. For `textures.maps(recipe, 256)` and `g3d.mapped` |
| `string surface_key(Part, Spec)` | parts with the same key can share those maps |
| `rig.Humanoid human_rig(...)` | only the skeleton. The height stays right whatever the limbs are |
| `Agent agent(Human, home, seed)` | `update(dt, ground)`: wanders near home, walks or runs, and animates |

## `std:prefab/fauna/human`

`human.read(text, source)` parses a caller-supplied version-1 TOML description,
with a `[spec]` and optional `[genetics]` table, using the same validation
conventions as [alien descriptions](#stdprefabfaunaalien). `decode` returns the
model spec alone. The genetic system is metadata, not an automatic import.
Ten converted examples are in [`std/prefab/fauna/human`](../../../std/prefab/fauna/human);
they are not automatically bundled. The viewer reads them from the repository
root. Explorer instead owns a copy of its nomad under `assets/fauna/human`.

## `std:life/humanoid_genes`

```c
import "std:life/humanoid_genes";
```

The people of `std:3d/humanoid` from three `u64`s, without SDL or prefab data. How genes work is in [`std:life/genes`](#stdlifegenes). Every number is a person, and `encode(decode(g)) == g`. Skin and hair have natural colours unless `skin_kind` is 6 or 7. Children are always dressed and carry no weapons.

```c
math.Rng rng = math.rng(7);
humanoid_genes.Genome g = humanoid_genes.breed(humanoid_genes.random(rng), humanoid_genes.random(rng), rng);
humanoid.Human h = humanoid_genes.build(g);
print(humanoid_genes.describe(g));      // "Sturdy man, with a shaved head and a short beard; in steel armour, with a spear"
```

| API | Notes |
|---|---|
| `struct Genome { u64 body; u64 looks; u64 behavior; }` | three independent chromosomes (`g with { looks = other.looks }`) |
| `BodyGenes`, `LooksGenes`, `BehaviorGenes`, `Decoded` | sizes, face, hair, beard, ears, horns, age, stance; colours, garment, fabric, trim, makeup, accessory; how they behave. `decode_body` / `encode_body` and so on, `decode` / `encode`. `BODY`, `LOOKS` and `BEHAVIOR` are their tables for `std:life/genes`; `all(g)` and `of(c)` go to three `u64`s and back |
| `to_hex` / `from_hex`, `to_codons` / `from_codons` | 48 hex digits (with dashes), or 96 letters of ACGT |
| `build(g, lod)`, `to_spec(g, lod, name)` | the person, or only the `humanoid.Spec` |
| `from_spec(spec)` | the genome nearest to a supplied spec: sizes come back within some percent |
| `random(rng, exotic)`, `random_wild(rng)` | plain people, or strange ones with horns, pointed ears and any colour of skin |
| `crossover`, `crossover_point`, `mutate`, `mutate_bits`, `breed`, `evolve_generation` | as in `fauna_genes`: the same `rng` gives the same children |
| `bit_distance`, `similarity`, `compatible` | 0..192, 0..1 by what one sees, the same shape |
| `temperament`, `vocation`, `height`, `speed`, `boldness`, `aggression`, `sociality`, `curiosity`, `vocal_pitch`, `thermal_pref` | single traits (`enum Shape`, `Age`, `Temper`, `Vocation`) |
| `spawn_agent(g, human, home, seed)` | a wandering `humanoid.Agent` that behaves as its genes say |
| `describe`, `describe_behavior` | a line of text each |

## `std:3d/alien`

```c
import "std:3d/alien";
```

Alien lifeforms, sculpted with `loki:sdf` onto `std:3d/rig` skeletons: eleven body plans, from a grey humanoid and a reptilian biped through a carapaced quadruped, an arachnid, a serpent, a wyvern, to a hovering medusa, an ooze, a crystal golem, a starfish and a treant. It needs no SDL. An alien is a list of parts (a body, eyes, and for a wyvern wings), each of one `stuff`, with its colours in the corners of its mesh. [examples/3d/alien](../../../examples/3d/alien/alien.loki) draws them.

```c
alien.Spec s = alien.Spec{ .plan = .Arachnid, .seed = 1, .lod = 2, .height = 0.9, .eyes = 8 };
alien.Alien a = alien.build(s);
a.set_root(pos, yaw);
a.animate(phase, speed, time);
for (alien.Part p : a.parts) { /* skinned: g3d.update_mesh with a.deform_part(i); else draw_matrix at p.bone */ }
```

| API | Notes |
|---|---|
| `enum AlienPlan` | `Grey`, `Saurian`, `Beast`, `Arachnid`, `Serpent`, `Wyvern`, `Medusa`, `Ooze`, `Crystal`, `Starfish`, `Treant` |
| `enum HornKind`, `Stuff` | horns; what a part is made of — `Skin`, `Chitin`, `Eyes`, `Slime`, `Crystal`, `Bark`, `Membrane`, `Horn`, `Glow` — and `surface(part, spec)` is its texture |
| `Spec` | `plan`, proportions (`height`, `bulk`, `limb_len`, `limb_thick`, `head_size`), features (`eyes`, `limbs`, `tentacles`, `horns`, `horn_size`, `plating`, `glow`, `markings`), palette (`skin`, `accent`, `glow_color`, `eye_color`) |
| `Alien build(Spec spec)` | the creature. `Alien` has `parts`, `sk` (`rig.Rig`), `set_root(pos, yaw, ...)`, `animate(phase, speed, time)`, `deform_part(i)`, `total_triangles()`, `free()` |
| `Agent agent(Alien a, vec3 home, int seed)` | `update(dt, ground)` — loiters near home, and walks, flies, hovers or oozes as its body plan does |

## `std:prefab/fauna/alien`

This optional module parses a caller-supplied TOML string into an alien `Spec`.
It does not find files or load builtin stock. The version-1 description has
`version = 1`, a `[spec]` table, and an optional `[genetics]` table. If present,
`genetics.system` is required and `genetics.genome` is optional:

```toml
version = 1
[genetics]
system = "std:life/alien_genes"
genome = "1086B2440333A533-016D1644AF23809B-791569ECCC1C5E54"
[spec]
name = "spider"
plan = "Arachnid"
```

The system identifier is metadata, not an automatic import or dispatch. A
consumer chooses which systems it supports and how to interpret a genome.
Name and plan are required; unspecified fields have the same zero values as a
code-built spec. Unknown fields, invalid values and invalid enum names are
errors; TOML errors retain their instigator.

```c
import prefab "std:prefab/fauna/alien";

prefab.Description d = try prefab.read(text, "spider.toml");
alien.Alien a = alien.build(d.spec);
```

`decode(text, source)` returns just the `Spec`. `read(text, source)` also
returns the optional genetics system and genome strings (empty if absent).
The 13 converted examples are in
[`std/prefab/fauna/alien`](../../../std/prefab/fauna/alien); apps must copy or
otherwise supply the files they choose. They are not automatically bundled.
The alien viewer reads that source folder from the repository root.

## `std:life/alien_genes`

```c
import "loki:math";
import "std:3d/alien";
import "std:life/alien_genes";
```

Experimental genetics for `std:3d/alien`, without SDL or prefab dependencies. It converts genomes directly to and from the model's specifications; no named catalog or TOML is needed. How genes work is in [`std:life/genes`](#stdlifegenes). Every number is a creature, and `encode(decode(g)) == g`. The genome format is not yet a stable compatibility contract.

```c
math.Rng rng = math.rng(7);
alien_genes.Genome g = alien_genes.random(rng);
alien_genes.Genome child = alien_genes.breed(g, alien_genes.random(rng), rng);
alien.Alien a = alien_genes.build(child);
print(alien_genes.describe(g));         // "medusa, with 8 eyes, ... glowing ..."
```

| API | Notes |
|---|---|
| `Genome` | `{ u64 body; looks; behavior; }` — three independent 64-bit chromosomes, swappable |
| `decode_body` / `encode_body`, `decode_looks` / `encode_looks`, `decode_behavior` / `encode_behavior`, `decode` / `encode` | lossless, for all 192 bits. `BODY`, `LOOKS` and `BEHAVIOR` are their tables; `all(g)` and `of(c)` go to three `u64`s and back |
| `to_hex` / `from_hex`, `to_codons` / `from_codons` | 48 hex digits (50 characters) and 96 bases |
| `to_spec(g, lod, name)`, `from_spec(spec)`, `build(g, lod)` | the creature, only its `alien.Spec`, or built |
| `random(rng, exotic)`, `random_wild(rng)` | strangers — plain or wild |
| `crossover`, `crossover_point`, `mutate`, `mutate_bits`, `breed`, `evolve_generation` | as in `humanoid_genes`: the same `rng` gives the same children |
| `bit_distance`, `similarity`, `compatible` | 0..192, 0..1 by what one sees, the same body plan |
| `temperament`, `role`, `plan_of`, `eye_count`, `height`, `speed`, `boldness`, `aggression`, `sociality`, `curiosity`, `vocal_pitch`, `thermal_pref`, `glow` | single traits (`enum Temper`, `Age`, `Role`) |
| `spawn_agent(g, alien, home, seed)` | a wandering `alien.Agent` that behaves as its genes say |
| `describe`, `describe_behavior` | a line of text each |

## `std:life/texture_genes`

```c
import "loki:math";
import "loki:texture";
import "std:life/texture_genes";

math.Rng rng = math.rng(7);
texture_genes.Genome g = texture_genes.random(rng);
texture.Image img = texture.tile(texture_genes.recipe(g), 256);
print(texture_genes.describe(g), texture_genes.to_hex(g));
texture_genes.Genome child = texture_genes.breed(g, texture_genes.random(rng), rng);
```

Textures from three `u64`s, made of the layers of [`loki:texture`](../media/texture.md). Every value gives one, they repeat without a seam, and no window is needed; with one, `sdl:textures` makes `maps(texture_genes.recipe(g), 256)` for 3D. How the genes work is in [`std:life/genes`](#stdlifegenes). [examples/2d/texture_genes](../../../examples/2d/texture_genes/texture_genes.loki) shows random ones to choose and breed.

| API | Notes |
|---|---|
| `struct Genome { u64 structure; u64 colour; u64 surface; }` | what it is made of and its patterns; its colours; relief, gloss, what grows on it, water, glow, movement. Swap them freely |
| `enum Family` | `Soil`, `Sand`, `Gravel`, `Rock`, `Strata`, `Turf`, `Moss`, `Litter`, `Ice`, `Snow`, `Crust`, `Flesh`, `Scales`, `Crystal`, `Built`, `Liquid`. It limits which patterns may meet. Only liquids, and lights with a pulse, move |
| `texture.Recipe recipe(g)` | the texture |
| `Genome random(rng, family = -1, strange = 0.2)` | `strange` is how often one has colours and lights that its family doesn't have on Earth, 0 to 1. `family`: `int(Family.Rock)`, or any |
| `Genome natural(g, rng)` | the same patterns in colours of Earth, without glow |
| Optional texture genomes | 21 named examples are in `std/prefab/texture/genes/genomes.toml`; decode caller-supplied TOML with `std:prefab/genetics`, check `genetics.system`, then use `texture_genes.from_hex` |
| `Genome like(recipe, family, style, cells, colour = -1)`, `coloured(g, recipe, colour = -1)` | a plain one in the colours of a recipe, or of one `0xRRGGBB`; the same for one you have |
| `crossover(a, b, rng, blend)`, `mutate(g, rng, rate, lock_family, drama)`, `breed(a, b, rng, rate, lock_family, drama)` | as for animals. The family stays unless `lock_family` is false |
| `similarity(a, b)` | 0 to 1 by what the genes mean |
| `decode(g)`, `encode(d)`, `all(g)`, `of(c)`, `to_hex(g)`, `from_hex(s)` | without loss. `STRUCTURE`, `COLOUR` and `SURFACE` are the tables of genes |
| `int tone(g)`, `Palette palette(colour_genes)`, `string describe(g)` | its main colour for maps and distance; all its colours; "glowing violet crystal under snow" |

A tile of 128 pixels takes 2 to 7 ms.

## `std:life/flora_genes`

```c
import "loki:math";
import "std:life/flora_genes";
import "std:life/foliage";

math.Rng rng = math.rng(7);
flora_genes.Genome g = flora_genes.random(rng);
foliage.Plant tree = flora_genes.build(g, 42);          // the 42nd of its kind
print(flora_genes.describe(g), tree.height, flora_genes.to_hex(g));
flora_genes.Genome child = flora_genes.breed(g, flora_genes.preset("palm"), rng);
```

Plants from three `u64`s. The large ones are grown by [`std:life/foliage`](#stdlifefoliage), the small ones are tufts for [`std:3d/groundcover`](3d.md#std3dgroundcover). Every value gives a plant within a budget of triangles, and no window is needed. The kind has the rules of growth, and the genes turn their knobs. How genes work is in [`std:life/genes`](#stdlifegenes). [examples/3d/flora](../../../examples/3d/flora/flora.loki) shows random ones to choose and breed, and meadows of them.

| API | Notes |
|---|---|
| `struct Genome { u64 form; u64 leaf; u64 habit; }` | how it grows; leaves, flowers, bark and colours; where it likes to grow and how much single ones differ. Swap them freely |
| `enum Kind` | `Broadleaf`, `Conifer`, `Palm`, `Willow`, `Bush`, `Fern`, `Succulent`, `Cactus`, `Mushroom`, `Coral`, `Vine`, `Crystal`, `Grass`, `Reed`, `Flower`, `Snag`. Most have several styles: oak, birch, umbrella, column |
| `foliage.Plant build(g, seed = 0, lod = 0, autumn = 0)` | one plant, with flowers or fruit among its leaves. `seed`: which one of its kind. `autumn` 0 to 1 colours those that aren't evergreen |
| `foliage.Spec to_spec(g, autumn = 0)` | only the spec, to change it before `foliage.generate` |
| `tufts.Plant to_cover(g)` | for `groundcover.Cover.add`: grass, reeds and flowers, or a small one of any other kind |
| `Genome random(rng, kind = -1, strange = 0.2)`, `natural(g, rng)` | `strange` is how often one has colours and shapes from elsewhere. `kind`: `int(Kind.Palm)`, or any |
| `Genome preset(name)`, `preset_names()` | 37 plain ones: `oak`, `maple`, `spruce`, `cactus`, `reeds`... |
| `flora_taxa.preset_for(taxon)` | optional `std:demo/flora_taxa` policy for matching a Latin name, genus or family to a demo plant name; `""` if none matches |
| `flora_taxa.tall(preset)` | optional demo estimate of metres that a named plant grows on Earth. The meshes of `build` are smaller: scale them by `tall(name) / plant.height` |
| `Genome like(kind, style, leaf, bark, warmth, water, autumn, bloom, bloom_colour)`, `dressed(g, leaf, bark)` | a plain one of your own; one in other colours, `0xRRGGBB`, such as `texture_genes.tone(t)` |
| `Genome single(g, seed)` | one of the species, a little different, by its gene `vary`. `build` does it itself |
| `float suits(g, warmth, water, altitude, slope)` | 0 to 1: how well it does at a place. All from 0 to 1; water above 0.95 is under water |
| `texture.Recipe bark(g)`, `float glow(g)`, `int tone(g)`, `Palette palette(leaf_genes, autumn)` | nearly white, as the mesh has the colours; for `g3d.Material.glow`; its colour from far away; all its colours |
| `crossover`, `mutate`, `breed`, `similarity`, `decode`, `encode`, `all`, `of`, `to_hex`, `from_hex`, `describe` | as for textures. The kind stays unless `lock_kind` is false. `FORM`, `LEAF` and `HABIT` are the tables of genes |

A tree takes 1 to 16 ms and has 1,000 to 8,000 triangles, a willow up to 13,000: keep the plants you made, and draw them many times.

## `std:life/building_genes`

```c
import "loki:csg";
import "loki:math";
import "std:life/building_genes";

math.Rng rng = math.rng(7);
building_genes.Genome g = building_genes.random(rng, int(building_genes.Use.Temple));
building_genes.Building b = building_genes.build(g);
for (csg.MeshData m : b.parts) print(m.material, m.triangle_count);       // g3d.mesh(m.vertices, m.indices)
print(building_genes.describe(g), b.high, building_genes.to_hex(g));
building_genes.Genome there = building_genes.moved(g, .Japanese);         // the same one in another country
```

Buildings from three `u64`s: sixteen uses in the ways of 28 cultures of the Earth and four of fantasy. Every value gives a building, and no window is needed. Walls, windows and doors are cut with [`loki:csg`](../media/csg.md). It stands around 0, 0 on `y = 0` with its door to `+z`, one unit is a metre, and it reaches 1.5 m into the ground, for slopes. How genes work is in [`std:life/genes`](#stdlifegenes). [examples/3d/buildings](../../../examples/3d/buildings/buildings.loki) shows random ones to choose and breed, one building in 24 cultures, whole towns, and selectable regional house prefabs and a code-built house (`H`).

| API | Notes |
|---|---|
| `struct Genome { u64 plan; u64 style; u64 skin; }` | whose it is, what for, its size, wings and towers; where it differs from its culture; colours, lit windows and ruin. Swap them freely |
| `enum Culture` | `English`, `Nordic`, `Alpine`, `Hanseatic`, `Mediterranean`, `Greek`, `Roman`, `Gothic`, `French`, `Russian`, `Ottoman`, `Arab`, `Persian`, `Sahel`, `African`, `Egyptian`, `Mughal`, `Dravidian`, `Thai`, `Tibetan`, `Chinese`, `Japanese`, `Oceanic`, `Maya`, `Pueblo`, `Colonial`, `Deco`, `Modern`, and from `EARTH` on `Elven`, `Dwarven`, `Orcish`, `Cyber` |
| `enum Use` | `Hut`, `House`, `Manor`, `Shop`, `Inn`, `Workshop`, `Barn`, `Tower`, `Castle`, `Hall`, `Palace`, `Temple`, `Shrine`, `Market`, `Gate`, `Monument` |
| `Building build(g, lod = 0, rooms = false, solids = false)` | `lod` 0: all, 1: without trimmings, 2: only the masses. `rooms`: hollow, with open doors and windows. `solids`: keeps them for collisions |
| `building.Spec to_spec(g)` | resolve a genome into editable settings for [`std:3d/building`](3d.md#std3dbuilding); the constructor itself does not require genetics |
| `class Building` | `csg.MeshData[] parts`, one for each material; `Lamp[] lamps` with `x, y, z, colour`; `wide, deep, high`, centred; `triangles`; `solids` for `csg.collide_solid`, until `free()`. They belong to the function that made them |
| `string[] materials()`, `texture.Recipe skin(material)`, `float tile_size(material)` | the 21 materials that parts can have. Textures are nearly white, as the meshes have the colours: a whole town shares them. `lit` and `glow` are for `g3d.Material.glow` |
| `Genome random(rng, use = -1, culture = -1, strange = 0.2)`, `natural(g, rng)` | `strange` is how often one is from fantasy, or mixes the ways of several |
| `Genome moved(g, culture)` | the same building, as others would make it |
| `Genome neighbour(g, rng, use = -1)` | another one of the same town: its culture and colours in another size. Without a `use` mostly houses and shops |
| `float suits(culture, warmth, water, altitude)` | 0 to 1: how much a place is like its home, with the numbers of `flora_genes.suits` |
| Optional building genomes | 45 named examples are in `std/prefab/building/genomes.toml`; decode caller-supplied TOML with `std:prefab/genetics`, check `genetics.system`, then use `building_genes.from_hex` |
| `Genome plain(use, culture, seed = 5)`, `like(use, culture, shape, width, floors, rise, towers, tiers)` | with all genes in the middle; with those that show most |
| `int tone(g)` | the colour of its walls, for maps |
| `crossover`, `mutate`, `breed`, `similarity`, `decode`, `encode`, `all`, `of`, `to_hex`, `from_hex`, `describe` | as for plants. The use stays unless `lock_use` is false. `PLAN`, `STYLE` and `SKIN` are the tables of genes |

A house takes 5 to 20 ms and has 500 to 3,000 triangles, a palace up to 300 ms and 20,000: build large ones in a spawned function, or with `lod` 1. `parts` can be sent to another function, `solids` can't.

## `std:demo/biome`

A whole world from three numbers: land, ground, water, plants, animals, weather and a town, all of which belong together. Climate and colours are handed down to the other modules of `std:life`, which make the species. No window. To walk through some: [`examples/3d/biome`](../../../examples/3d/biome/biome.loki).

```c
import "std:demo/biome";

biome.Kit k = biome.kit(biome.random(math.rng(7)));
print(biome.describe(k.genome), biome.to_code(k.genome));   // "hot savanna with ponds and a village", "1.001F..."
float y = k.height(x, z);                                   // the land; its water stands at 0
for (biome.Spot s : k.trees_in(cx, cz)) plant(k.trees[s.species].genome, s.x, s.y, s.z);
```

| Signature | Notes |
|---|---|
| `struct Genome { u64 climate, palette, life; }` | heat, wetness, shape of the land, liquid, sky; colours of ground, leaves, rock, liquid, haze; how much grows and lives there, how strange it is, who lives there. `decode`, `encode`, `all`, `of` as in the other modules |
| `Kit kit(Genome g)` | in 1 to 3 ms, and as good in a spawned function: a kit made there of the same genome is the same |
| `Genome random(rng, float strange = 0.2)` | `strange`: how often it is out of this world. `natural(g, rng)`: the same climate on Earth |
| `Genome preset(string name, int seed = 1)`, `string[] preset_names()` | `forest meadow taiga snowy alps steppe savanna desert canyon swamp jungle coast volcanic seabed crystal_cave mushroom geyser glowwood violet_moor` |
| `crossover`, `mutate`, `breed`, `similarity`, `to_hex`, `from_hex` | as in the other modules. `mutate(..., exotic = true)`: a biome of Earth may become a strange one |
| `string to_code(g)`, `Genome! from_code(string s)` | to share a world: 48 letters behind the `VERSION` of the rules. Fails for a code of other rules, as it would be another world |
| `string describe(g)` | in words |

| `Kit` | |
|---|---|
| `Colours colours`, `float strange`, `string name` | |
| `texture_genes.Genome ground, patches, cliff, shore` | the shore is also the bed of the water |
| `Pool liquid` | `null`: none. `kind` (`.Water .Ice .Slime .Lava .Glow .Milk`), `shallow`, `deep`, `clear`, `waves`, `glow`: for `g3d.Water` |
| `Plant[] trees`, `Plant[] covers` | for `flora_genes.build` and `flora_genes.to_cover` |
| `Animal[] animals` | `genome`, `name`, `role` (`.Grazer .Hunter .Bird .Swimmer .Crawler`), `herd`. No hunters without grazers, no grazers without plants |
| `weather.Climate weather`, `float snow_from` | for `std:3d/world`; and the height above which snow lies (9999: nowhere) |
| `Town town` | `null`: nobody lives here. `culture`, its middle, `reach`, and `House[] houses` (`genome`, `x y z yaw`) |
| `float start_x, start_z` | a dry and gentle place to begin at |
| `height(x, z)`, `slope(x, z)`, `wetness(x, z)`, `altitude(h)`, `warmth_at(h)` | of the endless land |
| `float[] mix(x, z)` | how much of ground, patches, cliff and shore a place shows |
| `Land[] land(x, z, size, cells, tile = 4)` | that as four meshes, to draw one after the other with `g3d.Material.blend`; `null` where there is none of it |
| `Spot[] trees_in(cx, cz, size = 16)`, `Herd[] herds_in(cx, cz, size = 64)` | what stands and lives on a square, always the same |
| `float cover_at(i, x, z)` | the density of `covers[i]` for `groundcover.Cover.add` |

`float[] places(spots, species, look)` makes the numbers for `g3d.copies`. `Land land(height, x, z, size, cells, tile, share, lift)` is a mesh of any land.

**Real places:** a `Site` is the biome's interpretation of a place on Earth. [`std:earth/nature`](earth.md#stdearthnature) supplies independent region observations; Explorer's `nature_biome` adapter turns them into a biome site. One can also be made by hand:

```c
biome.Site s = biome.Site{ .name = "Lapland", .latitude = 68, .altitude = 300, .relief = 300, .woods = 0.4, .water = 0.05 };
biome.Kit k = biome.kit_at(s);                  // k.trees: spruce, Scots pine, birch, larch
```

| API | Notes |
|---|---|
| `class Site` | `name, latitude, altitude, relief` (metres), `warm, rain` (12 months: °C, mm a day), `wind, cloud`, the shares `water, woods, fields, towns`, `sea`, `plants` and `animals` by latin names, the most common first. Months that are empty follow from latitude and altitude |
| `Genome genome_at(Site s)` | of an invented land with this climate and relief; `to_code` works as for any other |
| `Kit kit_at(Site s)` | the same with the plants and animals of the site, or those usual in its climate. `Plant.tall` is how many metres each grows to |
| `s.mean()`, `swing()`, `rainfall()`, `heat()`, `wet()` | the year in short, and the genes that follow |
| `s.warmth(up)`, `s.snow_line(season = 0)` | how warm it is `up` metres above the sea, 0 to 1 as `flora_genes.suits` has it; and from where snow lies, `season` from -1 (winter) to 1 |

A code only has the genome: the species of a real place aren't in it.

A kit is only a class: change what you like. `k.town = null; k.animals.push(...); k.liquid.waves = 2;`

**Several at once:** `Atlas atlas(Genome[] all, float size = 700, int seed = 1)` lays them over an endless land, each where it is as warm and wet as it likes. `shares(x, z)` says how much of each there is, `at(x, z)` which has most, and `height`, `trees_in` and `cover_at` go over softly from one to the next. Towns are left out.

## `std:life/tufts`

The shapes that ground cover is made of, without a window: `Plant` and `Shape`, which `std:3d/groundcover` uses under the same names. [Its page](3d.md#std3dgroundcover) describes them.

| API | Notes |
|---|---|
| `class Plant` | meshes `near` and `far`, and how it stands: `each`, `small`, `big`, `fade`, `sway`, `vary`, `sink`, `glow` |
| `Shape tuft(seed, blades, radius, height, width, bow, parts, low, high)` | blades of different sizes |
| `Shape shape(seed)` | an empty one, with `blade(...)`, `leaf(...)`, `spindle(...)`, `corner(...)`, `face(...)` |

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

`enum LeafStyle`: `None`, `Clump` (low-poly puff clusters), `Cards` (double-sided crossed quads), `Fronds` (arching V-folded ribbons), `Nodes` (geometric crystal/energy tips), `Caps` (domed mushroom caps with underside gills), `Boughs` (a tier of boughs that hang down around the stem, `leaf_size` times as wide as a step is long there: spruce and fir).

| Signature | Notes |
|---|---|
| `texture.Recipe bark_recipe(int dark = 0x3A2516, int light = 0x6E4E34, int seed = 0)` | seamless vertical bark recipe for `wood` meshes |
| `texture.Recipe leaf_card_recipe(int dark = 0x225420, int light = 0x68AC38, int seed = 0)` | alpha-cutout organic leaf cluster for `LeafStyle.Cards` (`alpha == 0` outside edges for `g3d` cutout) |
| `texture.Recipe frond_recipe(int dark = 0x266624, int light = 0x6AB03A, int seed = 0)` | alpha-cutout serrated frond blade for `LeafStyle.Fronds` |

### Turtle Alphabet (for custom `Spec` rules)

`F` forward + wood tube segment (with tapering, tropism, gravity, and seamless cylindrical UVs) · `f` forward without wood · `+`/`-` yaw · `&`/`^` pitch · `\`/`/` roll · `|` turn 180° · `~` organic 3D wiggle · `[`/`]` push/pop branch stack · `!` shrink radius · `"` shrink step length · `L` emit foliage · `W` emit radial whorl.
