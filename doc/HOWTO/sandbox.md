# HOWTO — Limit What a Script Can Do

A script can normally do everything you can: read your files, connect anywhere, run programs. When you didn't write it, or it handles data from someone else, give it a policy. The rules are in [API — The Bastion](../API/runtime/bastion.md).

## Run a Script You Don't Trust

```sh
loki -bastion:strict puzzle.loki
```

It can compute and print, and that is all.

## Give It a Folder

```sh
loki -bastion:root=game main.loki
```

`game` is now the whole disk: the script itself is `game/main.loki`, and `/saves/1.txt` is `game/saves/1.txt`. To let it write only its saves:

```sh
loki -bastion:root=game -bastion:read=/ -bastion:write=saves main.loki
```

## Let It Connect

```sh
loki -bastion:root=bot -bastion:allow-net=api.example.com:443 -bastion:allow-env=BOT_TOKEN bot.loki
```

## Find Out What It Needs

`-bastion:log` prints everything that is denied:

```sh
loki -bastion:log bot.loki
[bastion] denied Env_Read BOT_TOKEN
[bastion] denied Net_Connect api.example.com:443
```

Once you know, put the rules in a file next to the script and run it with `-bastion:policy=bot.json`:

```json
{
    "root": ".",
    "read": ["/"],
    "write": ["/data"],
    "net": ["api.example.com:443"],
    "env": ["BOT_TOKEN"]
}
```

## Limit a Plugin

A program can load plugins with rules of their own. This one gets the current folder, read-only:

```c
import "loki:vm";

void main() {
    vm.Options readonly = vm.Options{ .policy = "{ root: '.', read: ['/'] }" };
    string plugin = `
        import "loki:fs";
        int! main() {
            fs.LocalPath here = try fs.local("/");
            print(here.path);                                 // /
            try here.create("mine.txt", "w");
            return 1;
        }
    `;
    vm.exec(plugin, readonly) catch (e) { print(e.message); };  // mine.txt: this script may not use it
}
```

Better is a folder in the state of the program, as in [`examples/runtime/sandbox`](../../examples/runtime/sandbox/sandbox.loki): `.root = app.state.path("mods/notes")` also works when the program is [a bundle](../API/runtime/fenrir.md), which can't use the current folder.

If the program has a policy itself, the plugin can't get around it: both count.

A plugin that needs no files or network at all is simpler with `.isolated = true`, see [plugins](plugins.md): it can't even import the modules for them.
