The idea
A prefab is a named set of settings. Code keeps the systems (how to draw bricks, how to build a quadruped); std/prefabs holds the named examples (what "mossy cobbles" or "wolf" is).


std/prefabs.loki            the loader
std/prefabs/
  textures/   oldschool.toml natural.toml built.toml industrial.toml cyberpunk.toml decals.toml
  surfaces/   the texture genomes
  animals/    mammals.toml birds.toml fish.toml reptiles.toml insects.toml
  people/     humans.toml fantasy.toml
  plants/     trees.toml shrubs.toml grasses.toml ...
  buildings/  houses.toml towers.toml religious.toml ...
  biomes/     places.toml
  weapons/    climates/   sounds/   movement/
A texture and an animal would look like this:


[bricks]
in = "walls"              # the sub-category
relief = 1.0
[[bricks.layers]]
pattern = "Bricks"
across = 4
down = 8
colors = [0x7A3222, 0x9C4630, 0xB05A3C]

[mossy_bricks]
base = "bricks"           # start from another prefab
add = ["moss"]            # then apply effects that stay in code

[wolf]
plan = "Quadruped"
length = 1.35
ears = "Pointed"
primary = 0x76767A
In a program

texture.Recipe r = shiny.get("bricks", seed);
fauna.Spec s     = fauna.get("wolf");
string[] all     = shiny.names("walls");
Your own prefabs: a program's assets/prefabs/textures/*.toml is laid over the ones in std, so a game can add or replace prefabs without code. This also works under -bastion.
Wrong names: get stops with an error that suggests the closest name.
What moves and what stays
Moves to TOML	Stays as code
104 texture recipes that take only a seed	Layer helpers and effects: clouded, grimy, mossy, wet
Defaults of most of the other 62 recipes	Recipes whose arguments change the maths, such as checker(across, light, dark)
Animals and people: measurements, colours, behaviour, scientific names	Mesh builders, animation, gene encoding
Plants, buildings, surfaces: traits by name, turned into genes on load	Random generation and breeding
Biome places, climates, weapons, movement settings	Weather simulation, weapon and movement logic
Base values of the sound effects	Seed variations; the 128 MIDI instruments, which are recipes in code
UI themes and camera shots stay where they are.

What has to be built
Embedding. std is built into the VM, but only its .loki files. The .toml files must be included too, and in .fenrir bundles and loki-tp programs.
The loader. It loads a file the first time it is needed, and handles base, add, hex colours and the overlay.
A converter. It writes the TOML from today's presets, leaving out defaults, so nothing is retyped.
Loading speed is not a concern: loki:toml decoded 166 made-up recipes of four layers in 4.2 ms, with enum names and hex colours working.

Order
Embedding, loader and oldschool.toml as a trial, for you to judge the format.
The other textures. This is the biggest change: 223 calls outside std/art to update.
Animals and people.
Plants, buildings, surfaces and biomes.
Weapons, climates, movement and sounds.
In each step a test compares every prefab with the old function's result before the old function is deleted. Docs, ai.md and callers are updated in the same step.

The main cost
shiny.brciks() is a compile error today, but shiny.get("brciks") only fails when it runs. to solve this, every catagory gets a default built that is simple and stands out in the game - sine wave for audio, shocking pink tile for texture, shocking pink cube for model, etc etc

Decisions I'd make
No short functions left behind: shiny.bricks() goes away, so there is only one way to do it.
No formulas in the TOML: a prefab that needs maths stays in code.
std/life/alien.loki waits: it looks like work in progress from another session, so I'd convert it once you say it's finished.