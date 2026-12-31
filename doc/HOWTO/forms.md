# HOWTO — Forms in the Terminal and in a Window

`std:ui/forms` asks for the fields of a struct and checks the answers. The same form runs in a terminal and, with `std:ui/forms_ui`, in a window. The calls are in [API — `std:ui/forms`](../API/std/ui.md#stduiforms). `examples/ui/forms` has one form in both.

## A Struct Is Enough

```c
import "std:ui/forms";

enum Mode { Coop "All together", Versus }

struct Server {
    @needed string name;
    @range(1024, 65535) int port;
    @label("Players") @range(2, 64) @help("Without the host") int max_players;
    @secret string password;
    Mode mode;
    bool friendly_fire;
    @skip int id;                       // not asked for, and stays as it is
}

void! main() {
    Server s = try forms.edit(Server{ .name = "Home", .port = 7777, .max_players = 8 });
    print(s);
}
```

`edit` shows the values it is given, and gives back a changed copy. The first one stays as it was, also if it is a class. Escape or Cancel is an error of the kind `.Closed`:

```c
Server s = forms.edit(server) catch (e) { return; };
```

Fields that are text, numbers, `bool` or an enum are asked for. Others, such as lists, stay as they are. A label is made from the name: `max_players` is "Max players". An enum shows the descriptions of its members: "All together" and "Versus" here.

## In a Window

```c
import "std:ui/forms_ui";

Server s = try forms_ui.edit(server);           // opens a window and waits
```

This is for programs that have no window yet. A game that draws its own frames draws the form in each of them, between other widgets of `loki:ui`:

```c
forms.Form form = forms.form_of(server);
...
if (ctx.begin_window("server", "Server", ui.rect(40, 40, 480, 420))) {
    if (!form.done && forms_ui.draw(ctx, form) && form.accepted) server = forms.answers(form, server);
    ctx.end_window();
}
```

## Without a Struct

```c
forms.Form f = forms.form("Sign up")
    .text("user", "User").needed()
    .text("pass", "Password").secret().range(8, 100)
    .choice("color", "Colour", ["Red", "Green", "Blue"])
    .toggle("news", "Send me news");
if (try f.run()) print(f.text_of("user"), f.text_of("color"), f.is_on("news"));
```

`needed`, `range`, `help`, `secret` and `rule` are about the field before them. `f.intro = "..."` puts a text above the fields, and `f.ok` and `f.cancel` are what the buttons say.

## Rules of Your Own

A rule gets the text of a field, and gives what is wrong with it, or `""`:

```c
forms.Form f = forms.form_of(server);
f.field("name").rule = s => taken(s) ? "somebody has that name" : "";
if (try f.run()) server = forms.answers(f, server);
```

A problem shows when you go on to the next field, and goes away as soon as it is solved. OK works only without any.

## Tests

A form needs no screen. `update` takes the keys, as in [a game on a grid](grid-games.md):

```c
test "the port is checked" {
    forms.Form f = forms.form_of(Server{ .name = "a", .port = 80, .max_players = 2 });
    f.accept();
    assert(!f.done && f.field("port").problem != "");
}
```
