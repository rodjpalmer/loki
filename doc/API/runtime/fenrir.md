# API — Bundles (`.fenrir`)

`loki -bundle critter` makes one file, `critter.fenrir`, of a program: its scripts and its assets. Everybody who has `loki` can run it, on every system, and it can't do anything to their computer.

```sh
loki -bundle critter              # critter.fenrir, from the folder critter
loki critter.fenrir               # runs it
loki critter.fenrir level2 -easy  # with arguments, for sys.args()
```

For a program that needs no `loki`, and that isn't locked, there is [`loki-tp`](loki_tp.md).

How to use it: [HOWTO — give your program away](../../HOWTO/give-it-away.md). Source: [`tools/loki/bundle.odin`](../../../tools/loki/bundle.odin) and [`loki/bundle.odin`](../../../loki/bundle.odin).

## Making One

`loki -bundle [options] folder` or `script.loki`. The script is found as by [the runner](runner.md#folders).

| Option | Notes |
|---|---|
| `-o:FILE` | the file to make. Default: the name of the folder or script, in the folder that you are in |
| `-collection:name=dir` | an import collection, if the program uses one besides `std` |

It has

- the script, and everything that it imports: from its folder, from folders next to that (`import "../shared/hud"`), and from collections such as `std:`
- the folder `assets` next to the script, with `assets/skeleton`
- `meta.toml`, if there is one

and not `state`, scripts that nobody imports, and files outside of `assets`: a program that reads `"level.txt"` from the folder it starts in has to read it with [`app.assets`](../sys/app.md) instead.

The program is compiled first, so an error in it stops the bundle. None of its code runs. The scripts are in there as you wrote them, where anybody can read them. The same program always gives the same file.

`id` in `meta.toml` names the folder where the program keeps its state on the computer of the user. Choose one that nobody else has, and never change it:

```toml
id = "rod.critter"      # letters, digits, ".", "-" and "_"
```

Without one it is the name of the bundle, which other programs may have too.

## Running One

A bundle is locked in [the bastion](bastion.md):

| | |
|---|---|
| `app.assets` | works, read from the bundle: nothing is unpacked |
| `app.state` | works, in a folder of the user (below) |
| `app.system`, and plain paths in `loki:fs`, `sdl:files`, `load_texture`... | `.Denied` |
| the network, other programs, environment variables, machine code, clipboard, file dialogs | `.Denied` |
| windows, drawing, sound, input, `spawn`, `sys.exit` | work |

You can allow more, for one run, with the [options of the bastion](bastion.md#rules):

```sh
loki -bastion:allow-net=api.example.com:443 critter.fenrir   # this host
loki -bastion:allow=system critter.fenrir                    # everything: only if you trust it
```

The other options of [the runner](runner.md#options) work too, such as `-check`, `-test`, `-fps:N` and `-no-jit`. A bundle isn't reloaded when its file changes, and has no prompt (`-i`).

Its state is in

| System | Folder |
|---|---|
| Windows | `%LOCALAPPDATA%\loki\<id>\state` |
| Linux | `~/.local/share/loki/<id>/state` |
| macOS | `~/Library/Application Support/loki/<id>/state` |

or where `-state:DIR` says. That option works for a script and a folder as well.

`loki` doesn't check who made a bundle. Two bundles with the same `id` share their state, so one can read what the other saved.

## The File

It is a zip file:

| | |
|---|---|
| `fenrir.toml` | `format = 1`, `main` (the script) and `id` |
| `meta.toml` | as you wrote it |
| `scripts/` | the scripts |
| `collections/std/` | what it uses of `std`, and the same for other collections |
| `assets/` | the assets |

## Tests

`bench/tests/fenrir.sh [runner]`, part of `bench/tests/run.sh`. [What works where](../../../bench/features.md) runs every feature, example and test as a bundle too.
