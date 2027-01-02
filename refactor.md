# Procedural systems, prefabs and demos

## Current direction: domain factories and genetics

Current work: the 45 building and 21 texture starting genomes have moved from
their genetic systems into optional TOML under `std/prefab/building` and
`std/prefab/texture/genes`. `std:prefab/genetics` reads caller-supplied
collections and declares, but does not choose, the genetic system. The
building example owns a bundled copy and explicitly validates the declaration.
Its old `preset` APIs have been removed. The 37 plant starting genomes have
been captured under `std/prefab/flora` and the flora example now owns and loads
its copy. `flora_genes` no longer contains a named plant catalogue, and
`std:demo/flora_taxa` owns the optional demo specimens and taxonomy policy.
Named foliage lookup has also been removed from `std:life/foliage`; callers
provide explicit specs or their own named policy. Named trees, plants and grasses
belong under flora, parallel to fauna, covering both foliage and tuft-based
groundcover while retaining their separate low-level generators.

The building CSG constructor now lives in `std:3d/building` and accepts
explicit settings without genetics or prefab data. `building_genes.to_spec`
resolves a genome into those settings; its existing `build` delegates to the
same constructor. Named cultural ways and habitat policy remain in
`building_genes` and still need separation; this extraction does not migrate
them to optional data.

Selectable, stylised regional housing starting points are supplied separately
in `std/prefab/building/houses.toml`, decoded by `std:prefab/houses` into
builder specs. A consumer chooses the name; there is no geographical
classification. The buildings example bundles its own copy and shows it with
a code-built house on `H`, alongside its existing genetics views.

The fauna and fauna-genetics examples now load their own packaged copies of
the 25 TOML animal, bird, fish and insect descriptions, rather than calling
the core named catalogs. Explorer's birds also load app-owned bird specs.
Animal taxonomy mapping has moved from `fauna` into
optional `std:demo/fauna_taxa`; plant taxonomy and height policy are in
`std:demo/flora_taxa`. Explorer and the biome demo use both. The
`fauna` and `fauna_genes` no longer own named catalogs. To preserve the
existing biome and Explorer behavior without adding assets to examples, the
old code-built catalog now lives in `std:prefab/fauna/stock`; it duplicates the
TOML stock and still needs migration to explicitly supplied data. Generic
foliage growth forms replace named templates, and flora genetics also accepts
caller-supplied forms. Texture recipe construction is in the independent
`std:art/texture_surface`; genetics adapts genomes to its explicit spec.

Focused checks: the building, flora, fauna and fauna-genetics examples each
load their bundled stock under strict bastion. The optional genome collection
tests pass 4/4; a focused Explorer bird check passes and the building, flora
and texture genetic regression files, Explorer and biome assembler compile.
Their full regression suites were not run. Rebuild the runners before testing
the new prefab and demo modules in isolated VMs.

### Optional asset contract

Canonical prefab files are starting points, not implicit runtime dependencies.
Applications select and copy the data they need into their own `assets`; those
copies, not the builtin directories, are the shipped source of truth. They may
replace or omit them deliberately, and must not silently merge stock and
project data or fall back on an unknown name. Bundle and native builds include
the app's `assets`; isolated VMs embed module source, not prefab TOML. An app
must pass its chosen text or parsed values explicitly across worker/VM
boundaries. Consumers that use genetics must check the declared system, report
unsupported or invalid data, and then decode the genome using that system.
Applications that only use a model spec need not activate its genetics.
For reproducibility, version the owned data, genetic/generator implementation,
genome and relevant seeds together. Copy changes deliberately; focused tests
compare the example building, flora, fauna and texture copies to canonical stock.
The common packaging of worker/VM assets and migration of other examples
remain open.

The user has reprioritized the refactor around domain-oriented prefab modules.
Low-level generators remain independently usable. Parameterized factories are
code; named instances are TOML data parsed into their inputs. Optional genetics
must work without prefabs or named data and be separate from the low-level generator. Fauna
includes humans, aliens and other animals under the same general conventions;
plants, buildings and textures are separate domains. A project's own data or
assets must not require builtin stock.

Colour slice done: `std:art/color` owns normalized-float `RGB`, byte `RGBA`,
conversions, HSV, luminance and contrast. UI, its backends and consumers use
the shared types; `loki:themes` delegates shared calculations. In-memory UI
embeds the same colour source, so changing it needs a rebuild. Focused colour,
UI, isolated VM, prefab and native tests pass; Explorer's bundled tests pass
45/45. The older `ui`, `themes` and `forms_ui` test files are blocked by the
pre-existing `switch!` parse error in `loki:term`. Texture work remains separate.

**Texture gallery and prefabs:** the Shiny example now shows every
`loki:texture.Pattern` directly and browses 180 named TOML descriptions in 12
usage groups, including oldschool. The descriptions preserve the old catalog,
six organic recipes, and ten `real_*` recipes at seed zero, plus 12 standards
using newer patterns. Canonical files are in `std/prefab/texture`; the viewer
bundles matching copies in its assets. `std:prefab/texture` decodes
caller-supplied TOML without selecting stock. Factories remain independently
available in `std:art/shiny`. Its legacy world catalogs and biome kits now live
in optional `std:demo/biomes`; Explorer and Daft have migrated.

Prefab tests compare seed-zero color, normal and glow maps to all original
recipes, check new patterns, malformed data and bundled-copy consistency.
They pass in VM, no-JIT and native modes. The viewer passes no-JIT tests and
strict-bastion tests in both development and a bundle with all 12 collections;
its native binary also packages them and starts with SDL dummy video. Texture
regressions pass 28/28, Explorer set tests 17/17,
Daft block tests 4/4, and isolated VM tests 15/15 after rebuilding. Native
`loki-tp -test` of the game folder fails in generated game entrypoints;
compiling the normal native game works. Visual quality and interaction still
need a human review. Captured `.vary(seed)` is not guaranteed to match every
old factory's nonzero layer seeds. Independent ORM/AO/height maps remain open;
the viewer no longer presents aliased normal data as PBR maps.

Basic physical environments such as land, water and air may be reusable traits,
including combinations where appropriate. Specific biomes, habitat catalogs,
including forest, grassland and similar categories, species selection and world
assembly are optional policy, not core requirements.
Existing three-bit habitat values came from the old eight-category scheme:
preserve the bits, but do not silently reinterpret them as a new land/water/air
encoding. The eventual trait representation and genome compatibility remain open.

The existing whole-world assembler is now `std:demo/biome`, not a core life
module. Explorer, dungeon2, the biome example and tests explicitly import it.
Its named-content dependencies still need to be removed or made optional.
The biome and nature-adapter tests pass with and without JIT; the biome tests
also pass natively. Explorer's strict-bastion bundle passes all 45 tests, and
the rebuilt embedded-VM discovery test passes.

The first fauna experiment is `std:prefab/fauna/alien`: it decodes a
versioned TOML description into an alien `Spec`. Its caller supplies
the text and its source name; the module neither finds nor loads builtin data.
Common fauna TOML validation is extracted into `std:prefab/fauna/schema`
and shared by the human, alien and animal loaders.
The 13 legacy alien specs and their experimental starting genomes have been
converted into [`prefab/fauna/alien/`](std/prefab/fauna/alien/), not automatically bundled.
An optional `[genetics]` table declares `system` and optionally `genome`;
without it a prefab has no genetics. This is metadata, not an automatic import:
the consumer chooses supported systems and must reject unsupported ones.
Before removing the old code, tests compared all 13 TOML specs and genomes
against it. Apps must explicitly provide their chosen data.

**Alien slice:** the alien model has moved from `std:life/alien` to
`std:3d/alien`, and experimental genetics remains at `std:life/alien_genes`
independently of prefabs. Genetics currently imports the model for its explicit
specification and agent conversions; separating that adapter is still open.
Their named preset code has been removed.
The example and tests now read the TOML stock, and documentation and embedded
VM registration have been updated. The updated metadata and standalone
genetics pass focused VM (including no-JIT and strict bastion) and `loki-tp`
tests; the viewer and embedded-VM tests pass. Old imports break:
the user has authorized breaking APIs to establish clean boundaries.
The user considers most existing genetics poor proof-of-concept work; do not
freeze these designs or assume preserving their behavior is the goal. Human
genetics is the better starting point when designing the shared pattern.
The shared fauna API, asset replacement contracts, and builtin distribution in
bundles, workers and isolated VMs remain to be designed and verified.
Isolated VMs currently cannot import the alien builder because `loki:sdf` is
not available there; do not broaden isolation merely to load prefab data.

**Human slice done:** `std:3d/humanoid` builds explicit specifications, and
`std:life/humanoid_genes` works without prefabs. All ten original specs and
genomes were converted and compared before removing their named APIs; checksums
and genome values remain in `bench/tests/prefab_human.loki`. The shared-schema
reader accepts optional genetics metadata. The viewer reads
`std/prefab/fauna/human/` from the repository root; Explorer owns its nomad in
`apps/explorer/assets/fauna/human/nomad.toml`, read with `app.assets`.
The human tests pass in JIT, no-JIT and native modes, and Explorer's traveller
asset has been exercised in development, bastion, a strict-bastion bundle, and
native tests. Embedded VM module discovery passes after rebuilding.

**Other fauna in progress:** all 25 old animal specs and genomes have been
captured under `prefab/fauna/{animal,bird,fish,insect}/` and compared against
the old implementations. Spiders are under `animal`, not `insect`. The common
`prefab/fauna/animal` decoder uses the shared schema. Legacy catalog APIs and
callers still exist: the files are snapshots, not yet the source of truth.
The core-specific eight-habitat enum, built-in habitat species selection, and
unused `random_for_habitat` have been removed. Genetic affinity bits remain as
an application-defined integer, with no new interpretation assigned. Animal
snapshot and standalone tests pass with JIT, without JIT, and natively; the
existing fauna, genetics and biome regression tests also pass.
`std:life/fauna`, `fauna_genes` and `biome` still embed and select named
species. Explorer's birds, wildlife and nature adapter, biome construction,
fauna examples and tests use them. Finish extracting those dependencies and
make project-owned assets explicit.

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
- Preserve useful demo behavior where practical. The user has authorized breaking old APIs rather than retaining compatibility wrappers that compromise the new boundaries.
- Make changes one family at a time, with its callers, tests and documentation. Do not introduce a universal catalog, plugin system or configurable abstraction before a real use needs it.

## Inventory and boundaries

The inventory below describes the earlier state; recheck names, callers and counts as each family is migrated rather than relying on old estimates.

| Area and sources | Reusable system | Named content or demo policy to separate | Dependencies and cautions |
|---|---|---|---|
| [`std:3d/shooter3d`](std/3d/shooter3d.loki), [`weapon_catalog`](std/3d/weapon_catalog.loki) | `Weapon`, raycasts, firing, projectiles, gun state, rendering and audio hooks | Named weapons, alternate-fire pairings and the categorized ten-slot roster | `preset`, `try_preset` and `Gun.equip` apply catalog fields; `equip` overwrites supplied damage and selects an alternate by name. Move ranked damage, slots and category switching to the shooter demo, preserving its behavior. A game supplies its own weapon and optional alternate. |
| [`std:3d/weapons`](std/3d/weapons.loki), [`weapon_models`](std/3d/weapon_models.loki) | Viewmodel pose, animation, rendering, `ModelSpec`, parts and custom draw | Named weapon models and `for_weapon`'s name-based selection | The catalog contains 50 names; some models are procedural or use callbacks. A general model needs weapon-specific muzzle position, orientation and animation information. Do not assume every model is serializable as parts. |
| [`std:art/shiny`](std/art/shiny.loki) | `loki:texture` recipes and layer helpers, effects and parameterized maths | Named recipes, category lists, biome kits and moving/all catalogs | Preserve all fields, including normal, glow and animation behavior, and parameters such as `bricks(seed, across)`. A snapshot of default arguments is not a substitute for the parameterized function. |
| [`std:life/fauna`](std/life/fauna.loki), [`fauna_genes`](std/life/fauna_genes.loki) | Animal building, body plans, rigging, behavior and genome operations | Named species, habitat groupings and taxon-to-preset mappings | Genome presets derive from specs; surfaces use `shiny`. Preserve seed and LOD behavior and keep custom specs and genomes usable without a catalog. |
| [`std:3d/humanoid`](std/3d/humanoid.loki), [`humanoid_genes`](std/life/humanoid_genes.loki); [`std:3d/alien`](std/3d/alien.loki), [`alien genetics`](std/life/alien_genes.loki) | Builders, animation, genetics and configurable body parts | Named people and alien specs, aliases and starting genomes | Both have separate model, optional genetics and TOML descriptions. They still use shared life and texture modules. |
| [`std:life/foliage`](std/life/foliage.loki), [`flora_genes`](std/life/flora_genes.loki), [`tufts`](std/life/tufts.loki), [`std:3d/groundcover`](std/3d/groundcover.loki) | L-system expansion, mesh and tuft builders, genetics and cover placement | Species specs, named plant genomes and small-plant starting settings | Flora genetics uses oak, birch and other foliage specs as growth templates and modifies their rules. Separate these dependencies deliberately; do not make generation require an optional example catalog. |
| [`std:life/texture_genes`](std/life/texture_genes.loki), [`building_genes`](std/life/building_genes.loki), [`genes`](std/life/genes.loki) | Genome encoding, mutation, breeding, material/mesh construction | Named genomes and material or culture starting points | Genome codes and their interpretation are public behavior. Both texture and building generation use `shiny`; identify algorithmic surfaces separately from optional examples. |
| [`std:game/weather`](std/game/weather.loki), [`std:3d/player3d`](std/3d/player3d.loki) | Weather simulation and movement models | Named climates and walking, flying, racing and boating settings | Explicit custom settings must remain usable; weather state and movement logic are not prefab data. |
| [`std:audio/sfx`](std/audio/sfx.loki) | Sound rendering, playback and seeded variation | Named arcade sound base settings | Preserve enum-based use and seed variation; a project can construct its own `Sound`. |
| [`std:2d/particles2d`](std/2d/particles2d.loki), [`sdl:effects`](doc/API/sdl/effects.md) | Particle simulation and rendering | Named 2D looks and 3D particle starting settings | Audit both; move only settings that can be supplied independently of the rendering algorithms. |
| [`std:game/procgen`](std/game/procgen.loki), [`std:art/sprites`](std/art/sprites.loki) | Seeded map and sprite algorithms | Map starting settings, palettes and named sprite kinds | Most sprite shapes are code. Do not claim that every kind is a TOML recipe. |
| [`std:3d/rig`](std/3d/rig.loki) | Rig construction, IK and gait algorithms | Parameterized body-plan starting points | Audit whether any named data is genuinely useful to extract; these are primarily builders, not a catalog of records. |
| [`std:demo/biome`](std/demo/biome.loki) | Demo-oriented world assembly, not a core system | Places, matching choices and generation of a particular demo world | Explorer, the biome example, dungeon2 and tests use it. Do not design a generic biome framework to preserve it. |
| [`std:earth/nature`](std/earth/nature.loki) | Facts derived from real regions | Explorer's interpretation as a biome and selection of builtin plant/animal names | Separated: nature returns observations; Explorer owns the conversion. |

The General MIDI instruments, UI themes and camera shots are outside the initial prefab migration. This is a scope decision, not a claim that none contain data.

## First implementation: nature independent of biome

Done: `std:earth/nature` returns observations, and Explorer's `nature_biome` adapter makes its own `biome.Site`. `nature.site` is now fallible and `nature.kit` was removed. The independent nature tests passed in both VM modes and with `loki-tp` (11/11). The CSG API now uses `shape_union` and `shape_union_all`, removing the reserved `union` name collision; rerun the normal Explorer adapter and biome suite.

Before this step, [`nature.loki`](std/earth/nature.loki) constructed a `biome.Site`, exposed `kit`, and used `flora_genes.preset_for` and `fauna.preset_for` while reading observations. The latter could discard observations that had no matching builtin and replaced animal identities with prefab names. That was inappropriate for a source of facts.

1. Make nature's region-derived data independent of biome and prefab catalogs. Preserve observed species information and counts needed by consumers, and distinguish observed data from estimates and missing layers. Keep any shared type small and grounded in the region data, not in biome's needs.
2. Move the interpretation that selects builtins and constructs `biome.Site`/`Kit` into an Explorer/demo adapter. Map the same observations and apply the same fallbacks there so the existing real-place experience remains equivalent.
3. Update [`apps/explorer/biomes.loki`](apps/explorer/biomes.loki), any other callers, [`bench/tests/nature.loki`](bench/tests/nature.loki), relevant API/HOWTO docs and examples. Separate tests of region facts from tests of demo conversion.
4. Verify that nature has no dependency on biome, fauna/flora prefab catalogs or demo code; an unknown observed species is retained. Test full and missing region layers, repeated observations and deterministic ordering, and the Explorer adapter's existing outputs.

The later relocation of biome to `std:demo/biome` updated its consumers in
[`apps/explorer`](apps/explorer), [`examples/3d/biome`](examples/3d/biome),
[`apps/dungeon2`](apps/dungeon2) and tests.

## Rock builder and prefabs

Reusable rock solids are in `std:3d/rocks`: callers supply a `rocks.Spec` and
seed, and the module builds a CSG solid without loading named data or a
catalog. Optional named starting points are under `std/prefab/rocks`, decoded
by `std:prefab/rocks`; project assets supply the text explicitly. Named rock
descriptions do not choose a material catalogue or world placement.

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

The current priority is the domain-oriented prefab refactor described at the
top of this file, beginning with fauna. The earlier shooter-first and
texture-investigation ordering is superseded. After aliens, use human genetics
as the stronger reference for common fauna conventions, then migrate other
fauna, plants, buildings and textures. Separate generator templates from named
stock; do not replace parameterized formulas with frozen defaults. Revisit
biome after its consumers are separated.

For each family:

- Compare the old and new named values, names, categories, defaults and mappings before removing old implementations. Check representative seeds, parameters and LODs, generated outputs and deterministic behavior, not just one serialized value.
- Cover custom-only use and errors, and ensure the demo still behaves as before. Test any overlay or references only if explicitly supported.
- Exercise the relevant VM, JIT and `loki-tp` paths, plus bundles, isolated VMs and `-bastion` for loading changes. Preserve existing save/genome meaning unless an intentional migration is documented.
- Update callers, API and HOWTO documentation, `ai.md` and `handover.md` as appropriate. Decide compatibility and removal of old entry points per family.
