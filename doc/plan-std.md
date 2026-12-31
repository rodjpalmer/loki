# Plan: A Tidy `std`

A draft. Nothing of it is done yet.

`std` has 58 modules, 39 of them loose at the top. After this 14 are left there, the ones that every kind of program uses.

## The Folders

| Folder | Modules | New there |
|---|---|---|
| `std:` | `strings` `slices` `path` `set` `queue` `signal` `iter` `coro` `timer` `tween` `vec2` `vec3` `spline` `lasm` | |
| `std:life/` | `fauna`, `foliage`, **`genes`**, **`fauna_genes`** (was `genetics`), later `flora_genes`, `texture_genes`, `biome` | `foliage` from `3d/` |
| `std:art/` | `shiny` `sprites` `font` | all |
| `std:game/` | `actions` `scene` `saves` `procgen` `nav` `weather` | all |
| `std:earth/` | `geo` `tiles` `terrain` `places` `region` `slippy` | all |
| `std:ui/` | `forms` `forms_ui` `cells` `cells_ui` `tui` `themes_ui` `vector_ui` | all |
| `std:2d/` | `camera2d` `physics2d` `particles2d` `popups` | |
| `std:3d/` | `camera3d` `player3d` `grid3d` `shooter3d` `weapons` `groundcover` `water` `sky` `world` `rig` | `rig` |
| `std:audio/` | `mixer` `sfx` `score` `gm` `vis` | |

26 modules move. A module keeps its name in code, as that is the last part of its path: `import "std:art/font";` is still `font.face(...)`. So for 25 of them only the import line changes. Only `genetics` gets a new name.

## The Names

- `std:life/genes` is how genes work: bits, tables of loci, crossing, mutation, hex and ACGT.
- `std:life/fauna_genes` is what they mean for an animal. Then `flora_genes` for plants and `texture_genes` for textures (`std:matter` in the plan for biomes), so what a module is about comes first, and `_genes` says which kind of module it is.
- `std:life/biome` is made of all of them.

## Why These

- `foliage` needs no window and grows from rules and a seed: it is to `flora_genes` what `fauna` is to `fauna_genes`. `groundcover` and `water` draw with `g3d`, so they stay in `3d/`.
- `rig` is for people and machines as much as for animals, so it goes to `3d/`.
- `earth/` and not `world/`, as there is `3d/world` already.
- `sprites`, `font`, `tween`, `actions` and `scene` had moved out of `2d/` because 3D games use them too. That stays true: `art/` and `game/` are for both.
- `lasm` waits at the top for a second module about languages, such as a tokenizer.

## A Bug to Fix First

An isolated VM, and one in a bundle or a native executable, gets `std` from what is built into the program. That list has only the top folder: there `std:2d/camera2d`, `std:audio/score` and all of `3d/` can't be found today. Moving modules would hide 26 more. `add_std` in `loki/modules/vm.odin` has to go through the folders, and `bench/tests` needs a test that every module of `std` is known to an isolated VM. (Those that need SDL are still refused there, as they should be.)

## What Changes

| | |
|---|---|
| `.loki` files | 147, with 235 imports |
| docs, snippets, scripts | 43, with about 420 mentions |
| engine | `loki/modules/vm.odin` only; the loader and the VS Code plugin know folders already |

- `git mv`, so that the history stays with the files.
- A script changes imports, docs, snippets of the plugin, `bench` and `ai.md` from one table of old and new names, and then looks for old names that are left.
- `doc/API/std/core.md` (1,000 lines) gets split the same way: `core`, `life`, `art`, `game`, `earth`, `ui`. `std/README.md` and `doc/API/README.md` get the new tables.
- No old names are kept. A `.fenrir` made before has its own copy of `std` and goes on working.

## Order

1. The bug, with its test.
2. All moves and the rename in one commit, by script. All suites, `loki-tp`, format.
3. The docs, split and checked.
4. `std:life/genes`, and `fauna_genes` on top of it: the prototype has already given the same bits.
5. Then the plan for biomes goes on with `texture_genes`.

Steps 1 to 3 touch almost every file, so no other session should have work open. They are one branch and one merge.
