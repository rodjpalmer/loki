# Plan: Random Biomes

A draft. Of the modules below, [`std:life/genes` and `std:life/fauna_genes`](API/std/life.md#stdlifegenes) are done. The entries in [todo.md](../todo.md) say what comes first.

**Goal:** 3 `u64`s describe a whole living world: its ground, rock and water, its plants, its animals, its sky. Every number gives a valid world, and the same number always gives the same one. It works for textures and plants as `std:life/fauna_genes` does for animals.

## The Idea

One biome genome is the parent of everything. It doesn't store its species, it *makes* them:

```
biome.Genome (climate, palette, life)
   |-- texture genomes   ground, cliff, detail, shore, liquid   -> texture.Recipe  (std:art/shiny, loki:texture)
   |-- flora genomes     trees, bushes, ground cover            -> foliage.Spec, groundcover.Plant
   |-- animal genomes    grazers, hunters, birds, fish, insects -> fauna_genes.Genome -> fauna.Spec
   `-- sky               light, haze, weather, what floats in the air
```

What makes it one world and not a heap of random things is that climate and palette are handed down:

- **Colour:** one palette. Leaves, moss, haze and water come from it, and the coats of most animals lean towards the ground they stand on. A few are loud on purpose: poisonous, or showing off.
- **Climate:** cold gives thick fur, short ears and limbs, needles, snow on things. Heat gives long limbs, big ears, thorns, thick leaves. Wet gives moss, ferns, amphibians, gloss.
- **Food:** plants first, then grazers that eat them, then few hunters. A biome without plants has scavengers and insects. Sizes and counts follow.
- **Strangeness:** one gene from "could be on Earth" to "alien". It widens every range and unlocks glow, odd colours, crystal plants and animals of mixed parts.

## Modules

All without SDL, so they work in tests, in spawned functions and in `loki-tp`.

| Module | What | State |
|---|---|---|
| `std:life/genes` | the shared part: a struct with tags is a chromosome, and from it come reading, writing, crossing, mutating, similarity, hex and ACGT text | done |
| `std:life/fauna_genes` | animals | done |
| `std:life/texture_genes` | textures from 3 `u64`s | new |
| `std:life/flora_genes` | plants from 3 `u64`s | new |
| `std:life/biome` | 3 `u64`s, and all of the above from them | new |

A chromosome is a struct whose fields have tags, lowest bits first. Reading, writing, crossing and mutating are then the same few lines for every kind of life:

```c
struct Form { @bits(4) @choice @kind int kind; @bits(4) int height; @bits(5) @wheel int leaf_hue; ... }
const genes.Locus[] FORM = genes.table(type_of(Form));
```

What stays in each module: what a gene means (`to_spec`, `from_spec`), good random ones (`random`, `random_wild`), `similarity`, `describe`. `genes.colour` gives all of them the same range of colours.

What `std:life/biome` finds there already: `preferred_habitat`, `thermal_pref`, `diet`, `circadian`, `sociality` (size of a herd), `vocal_pitch` (sounds). There is no gene for wetness; the habitat has to say it. `random_for_habitat` starts from the presets, which suits believable biomes; strange ones take `random_wild`.

## `std:life/texture_genes`: Textures

| `u64` | Loci |
|---|---|
| `structure` | family (soil, sand, rock, plants, ice, crust, flesh, crystal, built), main pattern and its cells, second pattern, how they mix, warp, cracks, grains, layers of rock, seed |
| `colour` | base hue, harmony (near, opposite, three), saturation, darkest and lightest, colour of joints, spots |
| `surface` | relief, gloss, wetness, growth on top (moss, snow, rust, ash), glow and its colour, movement for liquids |

- `texture.Recipe recipe(Genome g)`. Recipes tile without a seam already, so every genome does.
- The family limits which patterns may meet. Without that most random textures are mud; this is where most of the tuning goes.
- `Genome from(string shiny_name)` for the recipes that fit, so evolution can start from `grass` or `lava`. Unlike the animals it can't be exact for all of them: hand-made recipes have layers that no gene describes.

## `std:life/flora_genes`: Plants

| `u64` | Loci |
|---|---|
| `form` | kind (broadleaf, conifer, palm, willow, bush, fern, succulent, grass, reed, mushroom, coral, vine, crystal), height, trunk, taper, branching, angle, levels, bend towards light, hang, root flare |
| `leaf` | style, size, count, two colours, autumn, flowers, fruit, bark and its colours, spots, glow |
| `habit` | the heat, water, height and slope it likes, how dense, how clumped, shade, sway, how much single plants differ |

- `foliage.Spec to_spec(Genome g)` for large ones, `groundcover.Plant to_cover(Genome g)` for small ones. The kind picks the axiom and rules, the genes turn its knobs. Rules themselves are not random: most random L-systems are not plants.
- Every genome stays inside a budget (`max_symbols`, triangles). A test tries a thousand.
- The 13 species of `std:life/foliage` convert to genomes. New kinds needed: succulent, reed, crystal.
- Leaves and bark take texture genomes, so a tree wears the palette of its biome.

## `std:life/biome`: All Together

| `u64` | Loci |
|---|---|
| `climate` | heat, wetness, height of the land, roughness, water level, kind of liquid, wind, weather, soil, day length and usual hour |
| `palette` | hue of ground, plants, rock, liquid and haze, harmony, saturation, contrast, light of the sun, glow |
| `life` | how rich, plants against animals, sizes, grazers against hunters, share of birds, water life and insects, how loud, strangeness, seed |

```c
biome.Genome g = biome.random(rng);                // or biome.from_code("...")
biome.Kit k = biome.kit(g);                        // species and recipes; no meshes yet
k.ground; k.cliff; k.shore; k.liquid;              // texture genomes
k.plants; k.animals;                               // genomes, each with how common it is
k.plants_at(x, z, height, slope, wet);             // which grow here, always the same answer
k.animals_at(x, z, height, slope, wet);            // herds and flocks
biome.describe(g);                                 // "cold violet moor with crystal reeds and small grazers"
```

- **Pins:** a game can fix any part: `kit(g, pins)` with its own species or a named `shiny` recipe. Hand-made and random mix.
- **Single ones differ:** an animal or tree is its species with a few small genes changed by its place.
- **Several biomes:** `biome.Atlas` lays them out by heat and wetness over an endless plane. Neighbours share a border where plants thin out and ground mixes.
- **Presets:** the 14 biomes of `shiny.biomes()` as genomes, to breed and mutate from.
- **A code to share:** 48 hex digits are a world. Changed rules give other worlds for the same code, so the text form starts with a version.

## Loading

Meshes and textures are what costs, not the genes. So a kit makes them on demand, in spawned functions, with a coarse stand-in first, and shares by key: twenty animals of a species are one mesh with a few poses. Moving the bones of every bird in three flocks took 15 ms a frame in `noise_fly`; with poses made ahead it no longer shows.

## Order

1. **Join the two versions of `std:life/fauna`:** done, and `std` has its folders.
2. **`std:life/genes`**, and `std:life/fauna_genes` on it: done.
3. **`std:life/texture_genes`**, with a contact sheet of random ones, to see what is ugly and limit it.
4. **`std:life/flora_genes`**, the same way.
5. **`std:life/biome`**: kit, food, climate rules, presets, code.
6. **`examples/3d/biome`**: a small valley with everything alive. Keys for a new one, mutate, breed two, copy the code.
7. **`apps/noise_fly`**: "Random" as a world, with its code in the menu.
8. **Real places:** the regions of `apps/geofetch` have climate, plants and animals. A genome from those makes a biome *like* the Zugspitze anywhere.

After 3, 4 and 5 there is something to look at and judge.

## Tests

- Any 192 bits give a valid result; reading and writing them gives the same bits.
- The same genome gives the same kit, in the VM, without the JIT and in `loki-tp`.
- Ground and plants are far enough apart in colour to be seen, animals too unless they hide.
- No food web without food; no plant over budget.

## To Decide

1. **Does a biome make its species, or list them?** Making them keeps a world at 3 numbers. A list allows evolution of a single species inside a world, but the world becomes a file. Suggested: make them, with pins for the rest.
2. **How strange is random by default?** Suggested: mostly believable, one in five alien, and a setting.
