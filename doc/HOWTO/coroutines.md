# HOWTO — Scripts That Wait

Cutscenes, talks, waves of enemies, guards on patrol: all of them do one thing, wait, and do the next. Written with timers and a `state` they fall apart into many small pieces. With `std:coro` they are plain functions that are read from top to bottom:

```c
import "std:coro";

coro.Script opening(Door door) {
    say("It is dark.");
    yield coro.wait(1.5);                                       // seconds
    yield coro.until(fn() -> bool { return door.open; });
    yield walk_to(door);                                        // another script, to its end
    say("At last.");
}
```

`examples/heist` is a small game made this way: an opening that can be skipped, talks with answers, and four guards who walk, see you, run after you and give up. All calls are in [API — `std:coro`](../API/std/core.md#stdcoro).

## The First One

A script is a function with [`yield`](generators.md) that returns a `coro.Script`. It yields what it waits for. A `Group` runs them, from your own `tick()` or `frame()`:

```c
import "std:coro";

coro.Group scripts = coro.group();

coro.Script count_down() {
    for (int i = 3; i > 0; i--) { print(i); yield coro.wait(1); }
    print("Go!");
}

bool! init() {
    scripts.start(count_down());
    return true;
}

bool frame(float dt) {
    scripts.step(dt);
    return scripts.len() > 0;
}
```

There is no thread and no clock behind it. Without `step`, nothing happens, so the game's pause needs no work: don't step. For slow motion, step less.

| To wait | |
|---|---|
| `yield coro.wait(1.5);` | for some seconds |
| `yield coro.until(fits);` | until a function says so. It is asked in every step |
| `yield other();` | for another script |
| `yield coro.all([a(), b()]);` | for all of them, side by side |
| `yield coro.any([a(), b()]);` | for the first of them. The others are cancelled |
| `yield coro.over(2, fn(float t) { dark = t; });` | for two seconds, while `t` goes from 0 to 1 |
| `yield;` | until the next step |
| `yield task;` | for a script that runs already |

**Don't forget the `yield`.** `coro.wait(1);` alone makes something to wait for, and drops it. In the same way, `walk_to(door);` does nothing at all.

## Something Happens First

`any` is the most useful of them. A patrol goes on until the guard sees something:

```c
coro.Script duty() {                    // a method of Guard
    while (true) {
        yield coro.any([patrol(), coro.until(sees_him)]);
        yield hunt();
    }
}
coro.Script patrol() {
    for (int i = 0; true; i++) {
        yield walk(round[i % round.len]);
        yield look_around();
    }
}
```

`patrol` knows nothing about being interrupted. To find out which one it was, keep it: `coro.Any_Of one = coro.any([...]); yield one;`, and then `one.first` is 0, 1 and so on.

A wait that gives up after a while: `coro.Until u = coro.until(fits, 5); yield u; if (u.timed_out) ...`.

## A Cutscene That Can Be Skipped

Skipping is `any` too. A `defer` puts everything where it belongs, wherever the scene was at that moment:

```c
coro.Script story() {
    yield coro.any([opening(), coro.until(fn() -> bool { return skip; })]);
    begin();
}
coro.Script opening() {
    acting = true;
    defer { acting = false; bars = 0; hero.pos = START; }
    yield coro.over(0.5, fn(float t) { bars = t; });
    yield say("Mole", "There it is.");
}
```

`defer`s run at the end of a script, and also when it is cancelled: by `any`, by `task.cancel()`, or by `scripts.clear()`. Those of the innermost script run first.

## Talks

Letter by letter, and a press shows all of it:

```c
coro.Script say(string who, string text) {
    defer line = "";
    speaker = who; line = text;
    int all = char_count(text);
    yield coro.any([
        coro.over(all / 38.0, fn(float t) { letters = int(t * all); }),
        coro.until(pressed),
    ]);
    letters = all;
    yield;                              // or the same press would count again
    yield coro.until(pressed);
}
```

The script only sets `speaker`, `line` and `letters`. Drawing them is up to `frame()`. Keep it that way: a script says what is so, and the drawing code draws what is so. Scripts then run in tests without a window, as fast as they can:

```c
test "the opening ends" {
    coro.Group g = coro.group();
    coro.Task t = g.start(opening());
    for (int i = 0; i < 2000 && !t.done; i++) g.step(0.1);
    assert(t.done);
}
```

## Moving

`over` calls a function in each step, and always with a 1 at the end, so what moves arrives exactly:

```c
coro.Script step_to(vec2.Vec2 to) {
    vec2.Vec2 from = pos;
    yield coro.over(vec2.distance(from, to) / SPEED, fn(float t) { pos = vec2.lerp(from, to, t); });
}
```

A lambda gets copies of the variables around it, and can't change them. It can change globals, and in a method the fields of `this`, like `pos` here.

For what has no end, write the loop yourself. `coro.delta()` is how much time has passed since the script went on the last time:

```c
while (true) { angle += coro.delta() * 2; yield; }
```

## The Timing Is Exact

When a wait ends in the middle of a step, the rest of the step counts for the next one. Four times `wait(0.25)` is one second at 144 frames per second and at 20. A script never falls behind, and a slow frame doesn't make it late.

## Starting, Stopping, Pausing

```c
coro.Task t = scripts.start(opening()).then(fn() { print("over"); });
t.paused = true;                        // this one only
t.cancel();                             // runs its defers
if (t.done) ...
scripts.clear();                        // all of them: a new level
```

A script runs from the next `step` on, never inside `start`. Use a group for each thing that ends together: one for the story, one for the guards of a level.

**A new script for a new game.** Call the function again; one that is over can't be started again.

## If It Can Fail

A script that uses `try` returns `TryIter<coro.Wait>`. `coro.caught` makes a normal one of it, and says what to do with the error:

```c
TryIter<coro.Wait> load(fs.Path p) {
    yield;                              // so that "Loading" is seen first
    level = try read_level(p);
}

scripts.start(coro.caught(load(p), fn(Error e) { print(e.message); }));
```

## Your Own Waits

Anything with `bool next()` and `void close()` can be waited for. `next()` is called in each step, for as long as it gives `true`:

```c
class Heard {                           // until a sample is over
    int voice;
    bool next() { return audio.sample_playing(voice); }
    void close() {}
}
```

A generator that has nothing to do with scripts fits as well: `yield sorting(numbers);` takes one step of it in each frame, and ignores its values.

## If Something Is Wrong

- **Nothing happens.** The script wasn't started, the `yield` in front is missing, or nobody calls `step`.
- **It runs twice as fast.** The group is stepped in `tick()` and in `frame()`.
- **One press skips two lines.** Put a `yield;` between two waits for the same press.
- **It is gone after a hot reload.** Scripts in a global go on when other code changes. If you change a script that is running, that global begins anew, without its `defer`s. Start the story again if `scripts.len() == 0`, as `examples/heist` does.
- **It eats a whole step.** `while (true) { yield coro.wait(0); }` never waits. After 1000 rounds the group goes on with the next one. Use `yield;`.

Scripts are cheap: a thousand that wait take about 0.4 milliseconds in each step in `loki`, and a few microseconds as a program made by `loki-tp`. They all run one after the other, in one thread. For work that takes long, use [`spawn`](../API/runtime/core.md#spawned-functions), and wait for its message with `until`.
