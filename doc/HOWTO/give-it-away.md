# HOWTO — Give Your Program Away

You have a folder with a game or a tool, and somebody else should run it. There are two ways:

| | Make it with | They need | It may touch their files |
|---|---|---|---|
| `critter.fenrir` | `loki -bundle critter` | `loki` | only its own state, and what they allow |
| `critter.exe` | `loki-tp critter` | the folder `assets` next to it, and SDL3's DLLs for a window | yes, like any program |

References: [bundles](../API/runtime/fenrir.md), [`loki-tp`](../API/runtime/loki_tp.md), [`loki:app`](../API/sys/app.md). Example: [`examples/permissions`](../../examples/permissions/permissions.loki) asks for a server.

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

A program that talks to a server asks for it in `meta.toml`:

```toml
[bastion]
net = ["api.example.com:443"]
why = "To fetch the high scores"
```

`loki critter.fenrir` then shows the player what it wants, and why, before it starts. They can say yes, for once or for good, or no. The other things to ask for are in [the reference](../API/runtime/fenrir.md#asking-for-more). Ask for little: `system = true` unlocks everything, and warns the player about it.

Players who say no still run your program, so handle the error:

```c
net.Connection c = net.connect("api.example.com", 443) catch (e) {
    if (e.kind == .Denied) print("Playing offline: loki -ask critter.fenrir asks again");
    return;
};
```

To try it without being asked, for example in a test, answer with options:

```sh
loki -bastion:allow-net=api.example.com:443 critter.fenrir
loki -bastion:strict critter.fenrir                          # no to everything
```
