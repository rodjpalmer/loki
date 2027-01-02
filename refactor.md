# Procedural systems, prefabs and demos

## Aim

The procedural systems have grown around examples. Separate the reusable machinery from the named things made with it, and from the choices made by a demo. Prefabs are rapid-development helpers, not a framework that a finished project must use. A game can start with the builtins, copy and change them, supply its own files or code, or use none of them.

| Layer | Owns | May depend on |
|---|---|---|
| Systems | Public types, builders, simulation, rendering and algorithms; settings supplied by the caller | Other reusable systems, not demo code or builtin catalogs |
| Prefabs | Optional named starting points, data files and procedural convenience constructors | Systems |
| `std:demo/` | Shared example assembly: browsers, switching between groups, default controls and demo setups | Systems and prefabs |
| An application | Its own choices, content and specialized implementations | Whichever of the above it chooses |

`std:demo/` is optional, not another core framework. Keep a choice in one example until a second example needs it. A useful algorithmic default is not necessarily a prefab: distinguish a growth rule needed by a generator from a named example made with that generator.

## Rules

- A system works with explicit settings and no builtin prefab catalog, loader, filesystem or demo policy. A project may use its own types and adapters where appropriate.
- Named builtin content is optional and discoverable. Project-owned content can be copied from it and changed without editing Loki. Do not silently layer project files over builtins: the project chooses the sources and any precedence.
- Put standalone, named data descriptions in TOML where they can represent the result faithfully. Keep algorithms, parameter-dependent maths, procedural constructors and callbacks in code. TOML is not a programming language.
- A file and a code helper are alternative ways of supplying data to the same system. Neither is compulsory; a generator must also accept a specification made directly in code.
- A missing name, bad file, missing reference or invalid value is an error with useful context, not a silent default. A conspicuous pink object or diagnostic sound can be an explicit development choice.
- Do not let a change to builtin content silently change a shipped project. A project can copy and own the data it uses; document what must also be versioned to reproduce a generated result.
- Preserve behavior in the demos during migration. Keep existing APIs as compatibility wrappers where practical; decide removal separately rather than deleting short constructors merely to have one spelling.
- Make changes one family at a time, with its callers, tests and documentation. Do not introduce a universal catalog, plugin system or configurable abstraction before a real use needs it.

## Inventory and boundaries

First task: inventory the current sources and decide what is system, optional content or demo policy. The inventory below is complete for the initial scope; recheck names, callers and counts as each family is migrated rather than relying on old estimates.

| Area and sources | Reusable system | Named content or demo policy to separate | Dependencies and cautions |
|---|---|---|---|
| [`std:3d/shooter3d`](std/3d/shooter3d.loki), [`weapon_catalog`](std/3d/weapon_catalog.loki) | `Weapon`, raycasts, firing, projectiles, gun state, rendering and audio hooks | Named weapons, alternate-fire pairings and the categorized ten-slot roster | `preset`, `try_preset` and `Gun.equip` apply catalog fields; `equip` overwrites supplied damage and selects an alternate by name. Move ranked damage, slots and category switching to the shooter demo, preserving its behavior. A game supplies its own weapon and optional alternate. |
| [`std:3d/weapons`](std/3d/weapons.loki), [`weapon_models`](std/3d/weapon_models.loki) | Viewmodel pose, animation, rendering, `ModelSpec`, parts and custom draw | Named weapon models and `for_weapon`'s name-based selection | The catalog contains 50 names; some models are procedural or use callbacks. A general model needs weapon-specific muzzle position, orientation and animation information. Do not assume every model is serializable as parts. |
| [`std:art/shiny`](std/art/shiny.loki) | `loki:texture` recipes and layer helpers, effects and parameterized maths | Named recipes, category lists, biome kits and moving/all catalogs | Preserve all fields, including normal, glow and animation behavior, and parameters such as `bricks(seed, across)`. A snapshot of default arguments is not a substitute for the parameterized function. |
| [`std:life/fauna`](std/life/fauna.loki), [`fauna_genes`](std/life/fauna_genes.loki) | Animal building, body plans, rigging, behavior and genome operations | Named species, habitat groupings and taxon-to-preset mappings | Genome presets derive from specs; surfaces use `shiny`. Preserve seed and LOD behavior and keep custom specs and genomes usable without a catalog. |
| [`std:life/humanoid`](std/life/humanoid.loki), [`humanoid_genes`](std/life/humanoid_genes.loki); [`alien`](std/life/alien.loki), [`alien_genes`](std/life/alien_genes.loki) | Builders, animation, genetics and configurable body parts | Named people and alien specs, aliases and starting genomes | Genome presets derive from specs; these builders also use other life and texture modules. Preserve their custom-spec paths. |
| [`std:life/foliage`](std/life/foliage.loki), [`flora_genes`](std/life/flora_genes.loki), [`tufts`](std/life/tufts.loki), [`std:3d/groundcover`](std/3d/groundcover.loki) | L-system expansion, mesh and tuft builders, genetics and cover placement | Species specs, named plant genomes and small-plant starting settings | Flora genetics uses oak, birch and other foliage specs as growth templates and modifies their rules. Separate these dependencies deliberately; do not make generation require an optional example catalog. |
| [`std:life/texture_genes`](std/life/texture_genes.loki), [`building_genes`](std/life/building_genes.loki), [`genes`](std/life/genes.loki) | Genome encoding, mutation, breeding, material/mesh construction | Named genomes and material or culture starting points | Genome codes and their interpretation are public behavior. Both texture and building generation use `shiny`; identify algorithmic surfaces separately from optional examples. |
| [`std:game/weather`](std/game/weather.loki), [`std:3d/player3d`](std/3d/player3d.loki) | Weather simulation and movement models | Named climates and walking, flying, racing and boating settings | Explicit custom settings must remain usable; weather state and movement logic are not prefab data. |
| [`std:audio/sfx`](std/audio/sfx.loki) | Sound rendering, playback and seeded variation | Named arcade sound base settings | Preserve enum-based use and seed variation; a project can construct its own `Sound`. |
| [`std:2d/particles2d`](std/2d/particles2d.loki), [`sdl:effects`](doc/API/sdl/effects.md) | Particle simulation and rendering | Named 2D looks and 3D particle starting settings | Audit both; move only settings that can be supplied independently of the rendering algorithms. |
| [`std:game/procgen`](std/game/procgen.loki), [`std:art/sprites`](std/art/sprites.loki) | Seeded map and sprite algorithms | Map starting settings, palettes and named sprite kinds | Most sprite shapes are code. Do not claim that every kind is a TOML recipe. |
| [`std:3d/rig`](std/3d/rig.loki) | Rig construction, IK and gait algorithms | Parameterized body-plan starting points | Audit whether any named data is genuinely useful to extract; these are primarily builders, not a catalog of records. |
| [`std:life/biome`](std/life/biome.loki) | Demo-oriented world assembly, not a core system | Places, matching choices and generation of a particular demo world | Explorer, the biome example, dungeon2 and tests use it. It may move to demo/shared-example code or go away. Do not design a generic biome framework to preserve it. |
| [`std:earth/nature`](std/earth/nature.loki) | Facts derived from real regions | Explorer's interpretation as a biome and selection of builtin plant/animal names | Separated: nature returns observations; Explorer owns the conversion. |

The General MIDI instruments, UI themes and camera shots are outside the initial prefab migration. This is a scope decision, not a claim that none contain data.

## First implementation: nature independent of biome

Done: `std:earth/nature` returns observations, and Explorer's `nature_biome` adapter makes its own `biome.Site`. `nature.site` is now fallible and `nature.kit` was removed. The independent nature tests passed in both VM modes and with `loki-tp` (11/11). The existing CSG `union` keyword conflict blocks the normal runner from loading biome; adapter tests passed in both VM modes (16/16) and Explorer checks passed using a session-only compatibility build, not a repository fix.

Before this step, [`nature.loki`](std/earth/nature.loki) constructed a `biome.Site`, exposed `kit`, and used `flora_genes.preset_for` and `fauna.preset_for` while reading observations. The latter could discard observations that had no matching builtin and replaced animal identities with prefab names. That was inappropriate for a source of facts.

1. Make nature's region-derived data independent of biome and prefab catalogs. Preserve observed species information and counts needed by consumers, and distinguish observed data from estimates and missing layers. Keep any shared type small and grounded in the region data, not in biome's needs.
2. Move the interpretation that selects builtins and constructs `biome.Site`/`Kit` into an Explorer/demo adapter. Map the same observations and apply the same fallbacks there so the existing real-place experience remains equivalent.
3. Update [`apps/explorer/biomes.loki`](apps/explorer/biomes.loki), any other callers, [`bench/tests/nature.loki`](bench/tests/nature.loki), relevant API/HOWTO docs and examples. Separate tests of region facts from tests of demo conversion.
4. Verify that nature has no dependency on biome, fauna/flora prefab catalogs or demo code; an unknown observed species is retained. Test full and missing region layers, repeated observations and deterministic ordering, and the Explorer adapter's existing outputs.

Do not delete or relocate biome in this step. Its consumers include [`apps/explorer`](apps/explorer), [`examples/3d/biome`](examples/3d/biome), [`apps/dungeon2`](apps/dungeon2) and tests; deal with each when its actual needs are clear.

## Shooter vertical slice

Status: in progress. `Gun.equip` now preserves the supplied `Weapon` and no longer derives
ranked damage or alternate fire by name. `equip_pair` / `gun_pair` provide explicit
primary-and-secondary weapons; the shooter demo supplies catalog alternates only while
selecting an arsenal. The next work remains to preserve this behavior in every caller and
add custom-only / catalog-only coverage.

After nature's dependency is corrected, use the shooter to prove the three layers end to end:

1. Let a gun consume exactly the supplied `Weapon` and optional alternate. Remove name-based catalog policy from the simulation path. Move the roster, ranked damage and ten-slot behavior into the demo, preserving its current category and slot switching.
2. Let the viewmodel consume a supplied `ModelSpec`; make builtin model selection optional. The demo can associate a builtin weapon with a builtin visual, but a game can choose either independently.
3. Prove a builtin shotgun helper, a project-owned prefab file and a custom code-built weapon/model through the same scaffold, without loading builtin catalogs for the custom case. Muzzle location, coordinate convention, animation hooks and ownership of loaded GPU resources must be explicit.
4. Update shooter examples and tests, including noncatalog weapons whose damage and alternate are not overwritten. Verify both demo behavior and custom-only use.

For illustration only, not an existing API:

```loki
// A project file, or an optional procedural helper:
weapons.ModelSpec model = try prefabs.load_model(app.assets, "shotgun.pfb");
weapons.ModelSpec other = prefabs.simple_shotgun(my_spec);
weapons.ViewModel view = weapons.viewmodel(model);
```

Decide the exact module names and signatures in the pilot. `.pfb` here means a proposed versioned TOML prefab description, not a new binary mesh format. A description can contain parts or reference a project model; glTF loading already exists. Callbacks and arbitrary executable code do not belong in the file.

## Files, catalogs and runtime

- Organize standalone builtin descriptions by family, for example `textures/`, `animals/`, `people/`, `aliens/`, `plants/`, `buildings/`, `weapons/`, `sounds/` and `climates/`. Group membership and demo rosters are catalog metadata, not a requirement on the generator. Decide the exact extension and schema with the pilot.
- The project chooses builtin and/or project sources. Define duplicate names, precedence, inheritance if needed, reference cycles, validation and ordering before offering them. Do not implement `base`/`add` or automatic overlays merely because the old sketch proposed them.
- Decode into the system's typed specification. Preserve enums, colors, defaults, fields omitted versus explicitly set to zero, nested values, references and schema version. Report file and field on errors.
- Provide a way to inspect, preview and copy builtin descriptions. Convert existing values rather than manually retyping them, but check whether seed, parameters, LOD, derived defaults or callback behavior require code instead of a snapshot.
- Project files under `app.assets` must work in development, `-bastion`, `.fenrir` and `loki-tp`. Define how optional builtin data is provided in each mode, including isolated VMs and spawned workers without app assets. [`loki/modules/vm.odin`](loki/modules/vm.odin) embeds std folders for isolated VMs but registers only `.loki` files; a new `std/demo` folder also needs registration.
- A custom-only project must run without loading a builtin pack and bundles should not require unused packs. Whether a Loki executable physically embeds optional data is a separate packaging decision. Cache only as needed and define instance/worker isolation and resource ownership.

## Migration and checks

The user wants a separate investigation of the existing textures implementation before its prefab refactor. This is a sidetrack, not approval to begin that migration. The next planned implementation slice remains the shooter unless reprioritized.

1. **Inventory and boundaries**: completed above; recheck each area before implementation.
2. **Nature**: completed as above; rerun the adapter and Explorer tests with the normal runner when the existing CSG keyword conflict is resolved.
3. **Shooter vertical slice**: separate simulation, optional weapon/model content and demo policy; prove builtin, file and custom-code paths.
4. **Texture pilot**: migrate a representative small group, including an animated recipe and a parameterized one. Judge the format, conversion, packaging and custom-only workflow before migrating the rest.
5. **Other families**: migrate incrementally in dependency order. Keep genuine generator templates in the system or provide them explicitly; do not replace formulas with frozen defaults. Revisit biome only after its consumers are separated.

For each family:

- Compare the old and new named values, names, categories, defaults and mappings before removing old implementations. Check representative seeds, parameters and LODs, generated outputs and deterministic behavior, not just one serialized value.
- Cover custom-only use and errors, and ensure the demo still behaves as before. Test any overlay or references only if explicitly supported.
- Exercise the relevant VM, JIT and `loki-tp` paths, plus bundles, isolated VMs and `-bastion` for loading changes. Preserve existing save/genome meaning unless an intentional migration is documented.
- Update callers, API and HOWTO documentation, `ai.md` and `handover.md` as appropriate. Decide compatibility and removal of old entry points per family.
