# API — The Bastion

A gate between scripts and the system. Files, imports, the network, other programs, environment variables, machine code, the clipboard and dialogs all go through it, whichever module a script uses. Without a policy there is nothing in between, and a script can do what the program can. With one, everything is denied except what a rule allows.

How to use it: [HOWTO — limit what a script can do](../../HOWTO/sandbox.md). Example: [`examples/runtime/sandbox`](../../../examples/runtime/sandbox/sandbox.loki).

[Bundles](fenrir.md) always run in the bastion, and [ask the user](fenrir.md#the-question) for what they need besides. `loki -bastion critter` runs a folder [in the same way](fenrir.md#trying-one). For anything else there are three places to set a policy:

| Where | How |
|---|---|
| the runner | `loki -bastion:root=game -bastion:allow-net=api.example.com:443 main.loki` |
| a script, for the VMs it makes | `vm.exec(source, vm.Options{ .policy = "{ root: 'mods' }" })`, see [`loki:vm`](vm.md) |
| a host, in Odin | `loki_bastion.apply(vm, profile)`, or `loki.vm_set_bastion` for rules of your own: see [below](#in-odin) |

Policies only get narrower. Functions started with `spawn` have the policy of the script that starts them. A VM made by a script has the policy of that script *and* its own.

## Rules

| Rule | Runner option | Allows |
|---|---|---|
| `"root": "dir"` | `-bastion:root=DIR` | files in this folder. It becomes `/`, the only disk that the script knows. Without it there are no files at all |
| `"read": ["/assets"]` | `-bastion:read=PATHS` | only these files and folders in the root. Without `write` nothing can be written |
| `"write": ["/saves"]` | `-bastion:write=PATHS` | writing only these, and reading them. Without `read` everything in the root can be read |
| `"net": ["host:443"]` | `-bastion:allow-net=HOSTS` | connecting to these, see [hosts](#hosts) |
| `"listen": ["localhost:8080"]` | `-bastion:allow-listen=HOSTS` | listening on these |
| `"env": ["LANG", "GAME_*"]` | `-bastion:allow-env=NAMES` | reading these environment variables. Others look unset |
| `"exec": ["git"]` | `-bastion:allow-exec=PROGRAMS` | running these programs, exactly as `sys.exec` names them. They aren't limited themselves |
| `"clipboard": true` | `-bastion:allow=clipboard` | reading and changing the clipboard |
| `"desktop": true` | `-bastion:allow=desktop` | opening web pages, and showing file dialogs |
| `"asm": true` | `-bastion:allow=asm` | running machine code with [`loki:asm`](asm.md) |
| `"set_env": true` | `-bastion:allow=set_env` | changing environment variables |
| `"system": true` | `-bastion:allow=system` | everything, as if there were no bastion |
| `"exit": true` | always | `sys.exit()`. Off by default for a VM made by a script, as it would end that too |
| `"spawn": false` | | off: no `spawn` |
| `"log": true` | `-bastion:log` | prints what is denied to stderr |

- `-bastion:strict` allows only computing and printing. Any other `-bastion:` option starts from there too.
- `-bastion:policy=FILE` reads the rules from a JSON file. `root` is relative to the file. Comments and `'single quotes'` are fine.
- Lists on the command line are separated by commas, and add up. Paths may leave out the first `/`: Git Bash turns `/saves` into something else.
- `exec`, `asm`, `set_env` and `system` could reach outside the root, so they can't be combined with one.
- A mistake in a policy, such as a rule that doesn't exist, is an error: the script doesn't run.

## What a Script Notices

A function that can fail returns an error with the kind `.Denied`. One that can't gives what it gives when there is nothing: `files.exists` is `false`, `sys.env` is `""`. One without a result, such as `sys.exit` or `spawn`, stops the script with a runtime error.

## The Root

- `/` is the root folder, and `..` stops there. `sys.cwd()` and `sys.chdir()` work inside it, for this script only.
- Refused, on every system: paths with a drive or a `:`, names that end in a dot or space, Windows device names such as `NUL`, and everything behind a link or junction.
- Errors and `fs` objects show paths inside the root, never the real one.
- It counts for `loki:fs`, `sdl:files`, imports, databases (also `ATTACH` and `VACUUM INTO`), column tables, fonts, images, sounds, shaders, 3D models and the files these name, and what `loki:asm` writes.
- Imports from a collection, such as `std:`, work even if its folder is outside.
- `files.save_dir()` is a folder in the root.
- `app.assets` and `app.state` of [`loki:app`](../sys/app.md) are there for a [bundle](fenrir.md), and in a VM whose host gives them; for a script or folder that `loki` runs with rules they aren't. They follow no rules: `assets` can be read, `state` also written, and neither can be left.
- A [bundle](fenrir.md#files-of-the-user) may also use the files that the user names or picks. Scripts with rules of their own may not.
- A name in an SQL `ATTACH` starts at the root, also after `sys.chdir()`.

Keep Loki itself out of a root that can be written: a script could replace the program or its libraries.

## Hosts

| Item | Allows |
|---|---|
| `api.example.com` | this name, whatever address it has, also in the local network |
| `*.example.com`, `*` | matching names, but only at public addresses |
| `localhost` | this computer, by that name |
| `10.0.0.0/8`, `127.0.0.1`, `[::1]` | scripts that give an address in this range instead of a name |

Add `:443` for one port. The address is checked after the name is looked up, so a name can't lead somewhere else. Link-local addresses such as `169.254.169.254`, where clouds keep the keys of a machine, need an item with the address.

`loki:http`, `loki:nats`, `loki:redis` and `loki:mqtt` all connect through this.

## Limits

- It doesn't limit time or memory: a script can loop for ever.
- It is a gate in the same process, not a wall around it. Against code that attacks Loki itself, use what the system offers too: a user without rights, or a container.

## In Odin

```odin
import loki_bastion "loki/bastion"

p := loki_bastion.make_profile()
if err := loki_bastion.read(p, `{ "root": "mods" }`); err != "" { /* ... */ }
if err := loki_bastion.apply(vm, p); err != "" { /* ... */ }        // after vm_add_collection, before vm_load
```

`loki_bastion.deny_all(vm)` leaves only computing and printing. `vm.bastion == nil` is the raw system.

For rules of your own, such as asking the user or keeping a list of what scripts do, give a procedure. It is called from every thread that runs scripts:

```odin
loki.vm_set_bastion(vm, {
	check = proc(b: ^loki.Bastion, r: loki.Request) -> bool {
		fmt.println(r.op, r.what)
		return r.op == .Fs_Stat || r.op == .Fs_Open
	},
})
```

With `takes_files = true` in the bastion or in the profile, the host can let a script use more files while it runs: `vm_give(vm, path)` for one that the user named. File dialogs are then allowed (`.Pick`), and what the user picks there or drops on the window is given by itself.

A native procedure that reaches the system says so where it is bound, with `vm_guard(vm, .Proc_Exec, 0, "my.run")` or `vm_guard_path(vm, "my.load", .Fs_Open, 0)`. One that finds out more by itself asks with `vm_path` or `vm_allows`. The path that it gets may be of a file packed in a zip, so read it with `vm_file_read`, `vm_file_stat` and `vm_file_list` ([`loki/pack.odin`](../../../loki/pack.odin)).

`vm_set_app(vm, assets, state)` gives a VM the two folders of [`loki:app`](../sys/app.md), also a locked one. `vm_set_app_pack(vm, pack, state)` takes the assets from a zip file, opened with `pack_open(path)`: all loaders read from it, and nothing is unpacked to disk. Source of truth: [`loki/bastion.odin`](../../../loki/bastion.odin), [`loki/root.odin`](../../../loki/root.odin) and [`loki/bastion/bastion.odin`](../../../loki/bastion/bastion.odin).
