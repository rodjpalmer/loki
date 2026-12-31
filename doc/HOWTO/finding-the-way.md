# HOWTO — Chasing, Fleeing and Seeing

`std:game/nav` finds ways on maps made of cells: for one that walks to a place, for a crowd that comes after you, and for what can be seen from where you stand. The calls are in [API — `std:game/nav`](../API/std/game.md#stdgamenav). `examples/games/nav/nav.loki` has sixty rats in a dark dungeon to try it with, and `apps/roguelike` is a [whole game](#a-whole-game) on it.

## The Ground

It begins with a `Ground`, which knows where one can walk and what blocks the view. It is made from a level of [`std:game/procgen`](maps-from-a-seed.md), from the tiles of `std:2d/physics2d`, or from text:

```c
nav.Ground a = nav.on(level);
nav.Ground b = nav.grid(land.tiles.cells, land.tiles.w);
nav.Ground c = nav.text(rows, "#~", "#+");      // `~` is water: not walked on, but seen across
```

Rock (`#`) stops both. A door (`+`) can be walked through, but not seen through, until you open it: `a.change(door, 1, false)`.

## One Way

```c
import "std:game/nav";
import "std:game/procgen";

void main() {
    procgen.Map level = procgen.rooms(60, 24, 2);
    nav.Ground ground = nav.on(level);
    procgen.Spot[] way = ground.route(level.start, level.goal);
    print(format("{} steps, the first one to {}", way.len, way[0]));
    for (procgen.Spot s : way) level.set(s.x, s.y, '*');
    for (string row : level.rows()) print(row);
}
```

- `way[0]` is the next step. The slice is empty when there is no way.
- `ground.eight = true` allows slanted steps.
- `ground.price('~', 4)` makes a swamp four times as slow: a way through it is taken only if the way round is longer.
- For a monster that shouldn't come from the other end of the map, give the most steps: `ground.route(rat, hero, 15)`.

## A Crowd

A route for each of a hundred rats is a hundred searches. A `Flow` is one: it knows for every cell how far it is to the goal, and each rat only looks at the cells next to it. Update it when the goal has moved to another cell, not in every frame.

```c
import "std:game/nav";
import "std:game/procgen";

void main() {
    procgen.Map level = procgen.caves(60, 24, 3);
    nav.Ground ground = nav.on(level);
    procgen.Spot hero = level.start;
    nav.Flow scent = ground.flow(hero);
    procgen.Spot[] rats = level.scatter("rats", 5, 12, s => s != hero);
    for (procgen.Spot r : rats) ground.enter(r);            // they don't walk through each other

    int bites = 0;
    for (int turn = 0; turn < 40; turn++) {
        for (int i = 0; i < rats.len; i++) {
            procgen.Spot to = scent.next(rats[i]);
            if (to == hero) { bites++; continue; }          // next to the hero: an attack, not a step
            ground.move(rats[i], to);
            rats[i] = to;
        }
        // if the hero moves: scent.update(hero);
    }
    print(format("{} bites", bites));
}
```

`enter`, `move` and `leave` tell the ground where somebody stands. Don't forget `leave` when a rat dies. A rat that finds its next step taken waits; one that uses `route` goes round.

`flow_to` leads to the nearest of several places: the exits, all the gold, both players.

## Running Away

`scent.fleeing()` makes a flow for those who are afraid. They don't just go to the neighbour that is farthest away, which ends in the next corner: they leave a dead end as long as there is time, and run where it is far from you in the end. Make it again after each `update`.

```c
nav.Flow fear = scent.fleeing();
procgen.Spot to = rat.health < 2 ? fear.next(rat.at) : scent.next(rat.at);
```

## Without Turns

In a game where all walk about freely, ask for a direction, and let [`std:2d/physics2d`](2d-games.md) do the walking:

```c
rat.body.vel = scent.way(rat.body.box.center(), 16).scale(60);      // 16: the size of a tile
rat.body.move(land, dt);
```

`way` aims at the middle of the next cell, so a body smaller than a cell gets round every corner. It is 0 in the hero's own cell; when a rat is as near as that, go straight for the hero. Rats that all follow the same flow end up in one line, one on top of the other: push them apart a little, as `tick` in `examples/games/nav` does.

In 3D it is the same, with `x` and `z`.

## What Is Seen

```c
nav.Eyes eyes = ground.eyes(8);         // once, with how far they see
...
eyes.look(hero);                        // after each step
```

Then draw each cell in one of three ways: bright if `eyes.sees(s)`, dark if it is only known from before (`eyes.knows(s)`), and not at all otherwise. Draw monsters only where `sees` is true.

It works both ways: if you see the floor where a rat stands, it sees you. So one look by the hero is enough to know who notices, however many there are:

```c
for (int i, Rat r : rats) if (eyes.sees(r.at)) rats[i].awake = true;      // r is a copy, if Rat is a struct
```

For two places without the hero, there is `ground.sees(a, b)`. For an arrow, `ground.line(a, b)` has the cells that it flies through; stop at the first one that is `taken`.

## A Whole Game

`apps/roguelike` is a game in turns with all of this. Some of its ways are worth taking over:

- **Rules without a window.** `rules.loki` has one function, `act(want)`, that takes a turn and leaves a list of what happened. The other file draws, and turns that list into sounds and sparks. So a test can play whole games in a few seconds, with a simple bot, and tell whether they can be won.
- **Dice for each turn.** `luck = procgen.dice(seed, format("turn {}", turn))` at the start of a turn makes a game repeat itself exactly, and a saved game doesn't need the state of any dice. The floor isn't saved either, only what has changed on it.
- **Exploring by itself.** A flow to all known cells that have an unknown neighbour leads to the nearest place where there is something to see. Stop when a monster comes into sight.
- **Moving between two cells.** Monsters have `was` and `at`. For a tenth of a second after a turn they are drawn between the two.

## If Something Is Wrong

- **They walk through a wall that I built.** The ground is made from the cells as they were. Call `change` for what you alter later, and then `update` on the flows.
- **They stand still.** Someone is in the way, or never called `leave`: look at `ground.full`. Or `most` is too small, and `distance` is -1.
- **They see through closed doors.** The door has another character than `+`: name it in `dark`.
- **The game stutters when the hero walks.** On a large map, give the flow a `most`, such as 40 steps.
