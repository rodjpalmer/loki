# HOWTO — Give Your Program Away

You have a folder with a game or a tool, and somebody else should run it. There are two ways:

| | Make it with | They need | It may touch their files |
|---|---|---|---|
| `critter.fenrir` | `loki -bundle critter` | `loki` | only its own state, and what they allow |
| `critter.exe` | `loki-tp critter` | nothing, or for a window the DLLs that come with it | yes, like any program |

References: [bundles](../API/runtime/fenrir.md), [`loki-tp`](../API/runtime/loki_tp.md), [`loki:app`](../API/sys/app.md). Example: [`examples/runtime/permissions`](../../examples/runtime/permissions/permissions.loki) asks for a server. The games and the tracker in [`apps`](../../apps) are made to be given away: `loki -bundle apps/roguelike`.

## The folder

`loki -init critter` makes it, with a script that runs. After a while it looks like this:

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
author = "Rod"
icon = "icon.png"
id = "rod.critter"
```

`id` names the folder for saved games on the computer of the player. Two programs with the same one share it, so put your own name in front. `name`, `version`, `author` and `icon` (a PNG) show in Windows on what `loki-tp` makes.

## Only use assets and state

A bundle sees nothing else of the computer, except what the user hands to it (below). So load from `app.assets` and save to `app.state`:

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
    builtin_font().draw(format("best: {}", best), 10.0, 10.0);
    return true;
}

void! save(int score) { try app.state.write_text("best.txt", string(score)); }
```

`std:game/saves` keeps [settings and saved games](file-io.md#settings-and-saved-games) in the state of a bundle by itself.

`load_texture("hero.png")` would work in your folder and give `.Denied` in the bundle.

## Make it, and try it

```sh
loki critter                  # your folder, not locked
loki -bastion critter         # your folder, locked like the bundle, telling what it isn't allowed
loki -bundle critter          # critter.fenrir
loki -state:try critter.fenrir
```

If the second line says `[bastion] denied ...`, the program reaches for something that a bundle doesn't have: use `app.assets` or `app.state` there, or ask for it ([below](#if-it-needs-more)). The last line runs it as others will, with new state, in the folder `try` instead of your own.

Whoever has Windows can run `loki -associate` once, and then start `critter.fenrir` with a double click.

For an executable, make a folder for it, as SDL3's DLLs go next to it:

```sh
mkdir out
loki-tp critter -o out/critter.exe
```

The assets are in the executable. Give away everything in `out`, for example as a zip. It runs on one kind of system, the one it was made on (Windows, Linux or macOS), and it isn't locked, so its users have to trust you. Its state is where that of the bundle is.

A new executable without a signature can look suspicious to a virus scanner: Windows Defender now and then takes one of `loki-tp` for a trojan (`Wacatac`, a guess of its machine learning) and removes it. Signing it helps, and so does [reporting it to Microsoft](https://www.microsoft.com/wdsi/filesubmission) as a mistake. A bundle doesn't have this problem.

## Files of the player

What the user names or picks is allowed, and needs nothing in `meta.toml`:

```c
int! main() {                                                   // loki shout.fenrir in.txt out.txt
    string[] files = sys.args();
    if (files.len != 2) { print("usage: shout in.txt out.txt"); return 2; }
    try app.system.write_text(files[1], upper(try app.system.read_text(files[0])));
    return 0;
}
```

In a window, show a dialog, and use the path that comes back:

```c
int picking = desktop.open_file_dialog("Pictures", "png;jpg", false);
...
if (e.type == .Dialog && e.id == picking && e.text != "") hero = try load_texture(e.text);
```

Files can be read and written, folders only read, and nothing next to them: see [the rules](../API/runtime/fenrir.md#files-of-the-user). [`examples/cli/words`](../../examples/cli/words/words.loki) is a tool that works like this.

## If it needs more

A program that talks to a server asks for it in `meta.toml`:

```toml
[bastion]
net = ["api.example.com:443"]
why = "To fetch the high scores"
```

`loki -check critter` tells what is missing here, with the line that needs it. `loki critter.fenrir` then shows the player what it wants, and why, before it starts. They can say yes, for once or for good, or no. The other things to ask for are in [the reference](../API/runtime/fenrir.md#asking-for-more). Ask for little: `system = true` unlocks everything, and warns the player about it.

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
loki -bastion -bastion:strict critter                        # the same with your folder
```
