# HOWTO — Give Your Program Away

You have a folder with a game or a tool, and somebody else should run it. There are two ways:

| | Make it with | They need | It may touch their files |
|---|---|---|---|
| `critter.fenrir` | `loki -bundle critter` | `loki` | no, only its own state |
| `critter.exe` | `loki-tp critter` | the folder `assets` next to it, and SDL3's DLLs for a window | yes, like any program |

References: [bundles](../API/runtime/fenrir.md), [`loki-tp`](../API/runtime/loki_tp.md), [`loki:app`](../API/sys/app.md).

## The folder

```text
critter/
    critter.loki          the script, named after the folder
    meta.toml
    assets/hero.png       comes with the program
    assets/skeleton/      what state begins with
    state/                what the program saved here: stays with you
```

```toml
# meta.toml
name = "Critter"
version = "1.0"
id = "rod.critter"
```

`id` names the folder for saved games on the computer of the player. Two programs with the same one share it, so put your own name in front.

## Only use assets and state

A bundle sees nothing else of the computer. So load from `app.assets` and save to `app.state`:

```c
import "loki:app";

Texture hero;
int best = 0;

bool! init() {
    try window_open("Critter", 640, 480);
    hero = try load_texture(app.assets.path("hero.png"));
    if (app.state.exists("best.txt")) best = parse_int(try app.state.read_text("best.txt")) catch 0;
    return true;
}

bool! frame(float dt) {
    clear();
    draw_texture(hero, 100.0, 100.0, 64.0, 64.0);
    draw_text(format("best: {}", best), 10.0, 10.0);
    return true;
}

void! save(int score) { try app.state.write_text("best.txt", string(score)); }
```

`load_texture("hero.png")` would work in your folder and give `.Denied` in the bundle.

## Make it, and try it

```sh
loki critter                  # your folder, not locked
loki -bundle critter          # critter.fenrir
loki -state:try critter.fenrir
```

The last line runs it as others will: locked, and with new state, in the folder `try` instead of your own.

## If it needs more

A program that talks to a server can't, until the user allows it:

```sh
loki -bastion:allow-net=api.example.com:443 critter.fenrir
```

So handle the error, and say what is missing:

```c
net.Connection c = net.connect("api.example.com", 443) catch (e) {
    if (e.kind == .Denied) print("Start me with -bastion:allow-net=api.example.com:443 to play online");
    return;
};
```
