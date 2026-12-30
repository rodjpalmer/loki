# Plan: Random Biomes

A draft. Nothing of it is built yet.

**Goal:** 3 `u64`s describe a whole living world: its ground, rock and water, its plants, its animals, its sky. Every number gives a valid world, and the same number always gives the same one. It works for textures and plants as `std:genetics` does for animals.

## The Idea

One biome genome is the parent of everything. It doesn't store its species, it *makes* them:

```
biome.Genome (climate, palette, life)
   |-- matter genomes    ground, cliff, detail, shore, liquid   -> texture.Recipe  (std:shiny, loki:texture)
   |-- flora genomes     trees, bushes, ground cover            -> foliage.Spec, groundcover.Plant
   |-- animal genomes    grazers, hunters, birds, fish, insects -> genetics.Genome -> fauna.Spec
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
| `std:genes` | the shared part: a table of loci, and from it reading, writing, crossing, mutating, similarity, hex and ACGT text | new, taken out of `std:genetics` |
| `std:genetics` | animals | being built in the other session |
| `std:matter` | textures from 3 `u64`s | new |
| `std:flora` | plants from 3 `u64`s | new |
| `std:biome` | 3 `u64`s, and all of the above from them | new |

A chromosome is a table, one row for a locus, lowest bits first. Reading, writing, crossing and mutating are then the same few lines for every kind of life:

```c
genes.Locus[] FORM = genes.table([ {"kind", 4, .Choice}, {"height", 4, .Amount}, {"leaf_hue", 4, .Wheel}, ... ]);
```

**Checked against `std:genetics`** as it was on 2026-12-31, with a prototype of 60 lines and tables for its 25 + 21 + 18 loci. All names, places and values are the same, and with the same dice so were 4,000 of 4,000 crossings and 4,000 of 4,000 mutations, bit for bit. What it takes:

- Three kinds: `Amount` (blends, drifts by steps), `Choice` (one of), `Wheel` (hues: inherited whole, but drift by steps).
- `showy`, for what changes more often in a dramatic mutation (tail tip, ears, horns, horn size, crest), and `top`, for a choice whose last values are doubles (pattern, base behaviour).
- An own function for three loci: `body_plan` (can be locked), `surface` (exotic or not), `tex_effects` (flips one bit).

What stays in each module: what a gene means (`to_spec`, `from_spec`), good random ones (`random`, `random_wild`), `similarity`, `describe`. That is most of the 2,000 lines of `std:genetics`. The table replaces about 350 of them, and about 250 more (bits, HSV, hex, ACGT, evolution) can be shared. So it is worth it for the new modules, and moving `std:genetics` over can wait. When it does, no genome changes.

What `std:biome` finds there already: `preferred_habitat`, `thermal_pref`, `diet`, `circadian`, `sociality` (size of a herd), `vocal_pitch` (sounds). There is no gene for wetness; the habitat has to say it. `random_for_habitat` starts from the presets, which suits believable biomes; strange ones take `random_wild`.

## `std:matter`: Textures

| `u64` | Loci |
|---|---|
| `structure` | family (soil, sand, rock, plants, ice, crust, flesh, crystal, built), main pattern and its cells, second pattern, how they mix, warp, cracks, grains, layers of rock, seed |
| `colour` | base hue, harmony (near, opposite, three), saturation, darkest and lightest, colour of joints, spots |
| `surface` | relief, gloss, wetness, growth on top (moss, snow, rust, ash), glow and its colour, movement for liquids |

- `texture.Recipe recipe(Genome g)`. Recipes tile without a seam already, so every genome does.
- The family limits which patterns may meet. Without that most random textures are mud; this is where most of the tuning goes.
- `Genome from(string shiny_name)` for the recipes that fit, so evolution can start from `grass` or `lava`. Unlike the animals it can't be exact for all of them: hand-made recipes have layers that no gene describes.

## `std:flora`: Plants

| `u64` | Loci |
|---|---|
| `form` | kind (broadleaf, conifer, palm, willow, bush, fern, succulent, grass, reed, mushroom, coral, vine, crystal), height, trunk, taper, branching, angle, levels, bend towards light, hang, root flare |
| `leaf` | style, size, count, two colours, autumn, flowers, fruit, bark and its colours, spots, glow |
| `habit` | the heat, water, height and slope it likes, how dense, how clumped, shade, sway, how much single plants differ |

- `foliage.Spec to_spec(Genome g)` for large ones, `groundcover.Plant to_cover(Genome g)` for small ones. The kind picks the axiom and rules, the genes turn its knobs. Rules themselves are not random: most random L-systems are not plants.
- Every genome stays inside a budget (`max_symbols`, triangles). A test tries a thousand.
- The 13 species of `std:3d/foliage` convert to genomes. New kinds needed: succulent, reed, crystal.
- Leaves and bark take matter genomes, so a tree wears the palette of its biome.

## `std:biome`: All Together

| `u64` | Loci |
|---|---|
| `climate` | heat, wetness, height of the land, roughness, water level, kind of liquid, wind, weather, soil, day length and usual hour |
| `palette` | hue of ground, plants, rock, liquid and haze, harmony, saturation, contrast, light of the sun, glow |
| `life` | how rich, plants against animals, sizes, grazers against hunters, share of birds, water life and insects, how loud, strangeness, seed |

```c
biome.Genome g = biome.random(rng);                // or biome.from_code("...")
biome.Kit k = biome.kit(g);                        // species and recipes; no meshes yet
k.ground; k.cliff; k.shore; k.liquid;              // matter genomes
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

1. **Join `std:fauna`.** The other session and the branch `relief` both change it: 7 places clash, all small. In the genes:
   - Horns: 3 bits, and value 1 is a second "none", so `Cattle` can have it. `Hooked` has no place left: read it as `Curved`.
   - Patterns: `Patched` and `Points` take 6 and 7, which are doubles now. `mutate` and `random_wild` stop at 5 and need the new end.
   - `Wool` can take one of the five surface values that all mean "as the body plan has it".
   - A hue can't drift past the end from 31 to 0, so reds never cross over. `similarity` does treat hues as a circle.
2. **`std:genes`**, with tests of its own.
3. **`std:matter`**, with a contact sheet of random ones, to see what is ugly and limit it.
4. **`std:flora`**, the same way.
5. **`std:biome`**: kit, food, climate rules, presets, code.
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
3. **Who does what?** Suggested: animals stay in the other session. `genes`, `matter`, `flora` and `biome` go on a branch here, and only read `std:genetics`.
