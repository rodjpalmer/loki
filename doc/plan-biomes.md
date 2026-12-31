# Plan: Random Biomes

A draft. Of the modules below only `std:life/fauna_genes` is there; for `std:life/genes` there is a prototype, at the [end](#the-prototype-of-stdlifegenes). The entries in [todo.md](../todo.md) say what comes first.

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
| `std:life/genes` | the shared part: a table of loci, and from it reading, writing, crossing, mutating, similarity, hex and ACGT text | new, taken out of `std:life/fauna_genes` |
| `std:life/fauna_genes` | animals | done |
| `std:life/texture_genes` | textures from 3 `u64`s | new |
| `std:life/flora_genes` | plants from 3 `u64`s | new |
| `std:life/biome` | 3 `u64`s, and all of the above from them | new |

A chromosome is a table, one row for a locus, lowest bits first. Reading, writing, crossing and mutating are then the same few lines for every kind of life:

```c
genes.Locus[] FORM = genes.table([ {"kind", 4, .Choice}, {"height", 4, .Amount}, {"leaf_hue", 4, .Wheel}, ... ]);
```

**Checked against `std:life/fauna_genes`** as it is on 2026-12-31, with a prototype of 60 lines and tables for its 25 + 21 + 18 loci. All names, places and values are the same, and with the same dice so were 4,000 of 4,000 crossings and 4,000 of 4,000 mutations, bit for bit, with the JIT and without. What it takes:

- Three kinds: `Amount` (blends, drifts by steps), `Choice` (one of), `Wheel` (hues: inherited whole, but drift by steps).
- `showy`, for what changes more often in a dramatic mutation (tail tip, ears, horns, horn size, crest), and `top`, for a choice where chance leaves out the last values (`base_behavior`: 5).
- An own function for three loci: `body_plan` (can be locked), `surface` (exotic or not), `tex_effects` (flips one bit).

What stays in each module: what a gene means (`to_spec`, `from_spec`), good random ones (`random`, `random_wild`), `similarity`, `describe`. That is most of the 2,000 lines of `std:life/fauna_genes`. The table replaces about 350 of them, and about 250 more (bits, HSV, hex, ACGT, evolution) can be shared. So it is worth it for the new modules, and moving `std:life/fauna_genes` over can wait. When it does, no genome changes.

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
2. **`std:life/genes`**, with tests of its own.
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
3. **Who does what?** Suggested: animals stay in the other session. `genes`, `texture_genes`, `flora_genes` and `biome` go on a branch of their own, and only read `std:life/fauna_genes`.

## The Prototype of `std:life/genes`

```c
import "loki:math";
enum Kind { Amount, Choice, Wheel }        // more or less; one of; a hue (inherited whole, but drifts by steps)
class Locus {
    string name; int bits; Kind kind;
    int top;                                // the highest value that chance picks. 0: all bits
    bool showy;                             // changes more often in a dramatic mutation
    int(int, math.Rng, Drift) own;          // its own way to mutate
    int at;                                 // its lowest bit, set by `table`
    int most;
}
struct Drift { float rate, drama; bool lock, exotic; }
Locus[] table(Locus[] l) {
    int at = 0;
    for (Locus x : l) { x.at = at; at += x.bits; x.most = (1 << x.bits) - 1; if (x.top == 0) x.top = x.most; }
    assert(at == 64, format("{} bits", at));
    return l;
}
int read(u64 c, Locus l) { return int((c >> l.at) & u64(l.most)); }
u64 write(u64 c, Locus l, int v) { return (c & ~(u64(l.most) << l.at)) | ((u64(v) & u64(l.most)) << l.at); }
int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }
int extreme(math.Rng rng, int m) {
    if (m <= 2) return rng.next_int(0, m);
    int edge = clampi(int(float(m) * 0.30 + 0.5), 1, m / 2);
    float r = rng.next_float();
    if (r < 0.35) return rng.next_int(0, edge);
    if (r < 0.70) return rng.next_int(m - edge, m);
    return rng.next_int(edge, m - edge);
}
u64 cross(Locus[] t, u64 a, u64 b, math.Rng rng, bool blend = true) {
    u64 o = u64(0);
    for (Locus l : t) {
        int x = read(a, l); int y = read(b, l); int v = 0;
        if (blend && l.kind == .Amount) {
            float r = rng.next_float();
            if (r < 0.45) v = x; else if (r < 0.90) v = y;
            else { int delta = rng.next_int(-2, 2); v = clampi((x + y) / 2 + delta, 0, l.most); }
        } else v = rng.next_bool() ? x : y;
        o = write(o, l, v);
    }
    return o;
}
u64 mutate(Locus[] t, u64 c, math.Rng rng, Drift d) {
    float showy = clamp(d.rate + d.drama * 0.25, 0.0, 1.0);
    for (Locus l : t) {
        int v = read(c, l);
        if (l.own != null) { c = write(c, l, l.own(v, rng, d)); continue; }
        if (rng.next_float() >= (l.showy ? showy : d.rate)) continue;
        if (l.kind == .Choice) v = rng.next_int(0, l.top);
        else if (d.drama > 0.0 && rng.next_float() < d.drama) v = extreme(rng, l.most);
        else if (rng.next_float() < 0.75) { int delta = rng.next_bool() ? 1 : -1; v = clampi(v + delta, 0, l.most); }
        else v = rng.next_int(0, l.most);
        c = write(c, l, v);
    }
    return c;
}
```

The tables that gave the same bits as `std:life/fauna_genes`. `A` is an `Amount`, `C` a `Choice` (name, bits, `top`, `showy`), `W` a `Wheel`; `own` sets the function of a locus. The order is that of the bits, lowest first.

```c
int plan(int v, math.Rng rng, genes.Drift d) { return !d.lock && rng.next_float() < d.rate ? rng.next_int(0, 5) : v; }
int surface(int v, math.Rng rng, genes.Drift d) {
    if (rng.next_float() >= d.rate) return v;
    return d.exotic ? rng.next_int(0, 15) : rng.next_int(0, 4);
}
int effects(int v, math.Rng rng, genes.Drift d) {
    if (rng.next_float() >= d.rate) return v;
    int bit = rng.next_int(0, d.exotic ? 4 : 3);
    return int(u64(v) ^ (u64(1) << bit));
}

genes.Locus[] body = genes.table([
    own(C("body_plan", 3), plan), A("scale", 4), A("length_ratio", 3), A("bulk", 4), A("limb_len", 4), A("limb_thick", 4),
    A("limb_asym", 3), A("neck_ratio", 3), A("head_ratio", 3), A("snout_len", 3), A("tail_len", 3), A("tail_thick", 3),
    C("tail_tip", 3, 0, true), C("ears", 3, 0, true), C("horns", 3, 0, true), A("horn_size", 2, true),
    C("hooves", 1), C("hooked_beak", 1), C("dorsal_fin", 1), C("scutes", 1), C("mandibles", 1), C("elytra", 1),
    C("leg_pairs", 2), A("spine_segments", 2), C("dorsal_crest", 3, 0, true)]);
genes.Locus[] coat = genes.table([
    W("primary_hue", 5), A("primary_sat", 2), A("primary_val", 3), W("secondary_hue", 4), A("secondary_sat", 2), A("secondary_val", 3),
    W("accent_hue", 4), A("accent_sat", 2), A("accent_val", 3), C("belly_tone", 3), C("eye_color", 3),
    C("pattern", 3), A("pattern_scale", 2), A("pattern_contrast", 2), own(C("surface", 4), surface),
    A("tex_scale", 3), A("tex_relief", 3), A("gloss", 3), own(C("tex_effects", 5), effects), A("effect_cover", 2), C("tex_seed", 3)]);
genes.Locus[] behavior = genes.table([
    C("base_behavior", 3, 5), A("speed_gene", 4), A("agility", 4), A("boldness", 4), A("curiosity", 4), A("sociality", 4),
    A("personal_space", 4), A("stamina", 4), A("vigilance", 4), A("aggression", 4), C("diet", 3), C("circadian", 3),
    C("preferred_habitat", 3), A("cruise_alt", 3), C("gait_pref", 3), A("thermal_pref", 3), A("vocal_pitch", 3), C("quirk_seed", 4)]);
```

What to know when it is built:

- **The dice decide.** To give the same bits, `cross` and `mutate` must ask for random numbers in exactly this order: once whether a gene changes, then how. A blend takes a third number only in the last tenth.
- **`drama` is for the body only.** `fauna_genes.mutate` changes coat and behaviour with `drama = 0`.
- **The check to keep as a test:** random genomes from one seed, crossed and mutated by both, with `rate` 0 to 0.9, `drama` 0 to 1, `lock` and `exotic` on and off, blended and not; and every locus read by name and compared with `decode_body`, `decode_coat` and `decode_behavior`.
- **Hues stop at the ends:** a drifting `Wheel` is held between 0 and its highest value, as in `fauna_genes`, so reds stick. Going round from 31 to 0 is better, but changes what a seed gives. Do it in both at once.
- **To move over from `fauna_genes`:** `clampi`, `get_bits`, `put_bits`, `norm_u`, `map_u`, `quant_u`, `rand_u64`, `popcount64`, the HSV functions, hex, ACGT, and the frame of the evolution. The structs `BodyGenes`, `CoatGenes` and `BehaviorGenes` can stay as they are; only what reads and writes them gets shorter.
