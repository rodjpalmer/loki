# API — Bundles (`.fenrir`)

`loki -bundle critter` makes one file, `critter.fenrir`, of a program: its scripts and its assets. Everybody who has `loki` can run it, on every system, and it can't do anything to their computer that they don't allow.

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

### Asking for More

A program that needs more than its assets and state asks for it in `meta.toml`:

```toml
[bastion]
net = ["api.example.com:443"]     # connect to these
clipboard = true
why = "To fetch the high scores"  # shown to the user, in quotes
```

| Key | Asks to |
|---|---|
| `net` | connect to these [hosts](bastion.md#hosts) |
| `listen` | accept connections on these: `["localhost:8080"]` |
| `clipboard` | read and change the clipboard |
| `desktop` | show file dialogs and open web pages |
| `system` | do everything, as if there were no lock: all files, other programs, environment variables, machine code. The user sees a warning |
| `why` | nothing: one or two sentences for the user, who sees 200 characters |

Ask for as little as you can. `loki -bundle` prints what the program asks for, and stops at a mistake. There can be 16 requests, and a host has at most 100 plain letters.

The answer can be no, and then the program runs without it: what was refused gives `.Denied`, so handle that. `meta.toml` does nothing for the program in its folder, which isn't locked.

## Running One

A bundle is locked in [the bastion](bastion.md):

| | |
|---|---|
| `app.assets` | works, read from the bundle: nothing is unpacked |
| `app.state` | works, in a folder of the user (below) |
| `app.system`, and plain paths in `loki:fs`, `sdl:files`, `load_texture`... | `.Denied` |
| the network, other programs, environment variables, machine code, clipboard, file dialogs | `.Denied` |
| windows, drawing, sound, input, `spawn`, `sys.exit` | work |

### The Question

If the program [asks for more](#asking-for-more), `loki` asks you before any of its code runs, in the terminal, or in a window if there is none:

```text
╭─────────────── critter wants more than its own files ────────────────╮
│                                                                      │
│  critter.fenrir (id rod.critter) runs locked in: it can't do what    │
│  you say no to.                                                      │
│                                                                      │
│  It says: "To fetch the high scores"                                 │
│                                                                      │
│  Connect to api.example.com:443  [ ] no                              │
│  Read and change the clipboard   [ ] no                              │
│  Remember this                   just this time                      │
│                                                                      │
│                                                Run      Don't run    │
│  api.example.com:443                                                 │
╰──────────────────────────────────────────────────────────────────────╯
```

- Everything starts at no: Enter all the way runs it, locked. The space bar says yes. Escape doesn't run it, and `loki` ends with exit code 1.
- "Remember this: for this file" keeps the answer in `allowed`, next to the program's `state` (below), where the program can't reach it. It belongs to exactly this file: a new version asks again, and so does another program with the same `id`.
- `loki -ask critter.fenrir` forgets the answer, and asks again.
- Without a terminal and without a screen the answer is no, with a message.
- `-check` and `-dis` don't ask, as they run nothing. `-test` does.

With one of the [options of the bastion](bastion.md#rules), other than `-bastion:log`, there is no question. They are the whole answer, for this run, and also go before a remembered one:

```sh
loki -bastion:allow-net=api.example.com:443 critter.fenrir   # this host
loki -bastion:strict critter.fenrir                          # nothing more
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

`loki` doesn't check who made a bundle. Two bundles with the same `id` share their state, so one can read what the other saved. What you allowed one of them is not allowed to the other.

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
