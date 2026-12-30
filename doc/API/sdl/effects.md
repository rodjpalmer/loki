# API — `sdl:effects`

Dust, snow, rain and sparks in a [`sdl:g3d`](g3d.md) scene, and bloom, grading and grain over a finished picture. All of it runs on the GPU. Needs `window_open_3d`. Source of truth: [`loki/sdl3/effects.odin`](../../../loki/sdl3/effects.odin).

How to use it: [HOWTO — 3D effects](../../HOWTO/3d-effects.md). `examples/3d/effects` shows everything at once, and switches each part on and off.

```c
import "sdl:effects";
```

A program that doesn't use this module pays nothing for it: its shaders are only made at the first call. Bumps, glowing pictures and reflections belong to a material: see [`g3d.Material`](g3d.md#effects-of-a-material).

## Particles

Call these in a `g3d` pass, after everything solid. They don't move anything themselves: where a particle is follows from the time you give, so there is nothing to update.

| Signature | Notes |
|---|---|
| `void particles(Particles p, float time)` | what floats around the camera, wherever it goes. `time` in seconds, from any start |
| `void burst(Burst b, float age)` | what is thrown from one place. `age`: seconds since it began. Draws nothing before 0 and after its life |

These make some to begin with. Change their fields as you like.

| Signature | Notes |
|---|---|
| `Particles dust(int count = 600)` | specks in the light |
| `Particles snow(int count = 3000)` | |
| `Particles rain(int count = 4000)` | |
| `Particles embers(int count = 300)` | glowing, and rising |
| `Burst sparks(float x, float y, float z, int seed = 0)` | another `seed`, other sparks |

A field left at 0 means the default in brackets.

| `effects.Particles` | Notes |
|---|---|
| `int count` | (500) up to a million |
| `float size` | from the middle to the edge of one (0.02) |
| `float wide, high` | of the box around the camera that they fill (20, and as high as wide). They fade towards its sides |
| `float vx, vy, vz` | where they drift to, in units a second. Some are slower and some faster |
| `float swirl` | how far each wanders about its way |
| `float stretch` | draws each out along its way, by this many seconds of it |
| `float twinkle` | how much their light comes and goes, 0 to 1 |
| `int r, g, b, a` | (white, 255) |
| `bool light` | adds to what is behind, as sparks do. Otherwise covers it, as snow does |
| `int seed` | |

| `effects.Burst` | Notes |
|---|---|
| `float x, y, z` | where it starts |
| `float vx, vy, vz`, `float spread` | which way, and how fast to all sides on top of that |
| `float gravity` | units a second squared: 9.8 on earth. Below 0 they rise |
| `float drag` | of the air: 0 is none, 10 stops them almost at once |
| `float life` | seconds until the last one has gone (1) |
| `int count`, `float size`, `float stretch` | (100, 0.03, 0) |
| `int r, g, b, a`, `bool light`, `int seed` | as above |

They hide behind solid things but don't bounce off them, and the lights and fog of the scene don't change them.

## The Finished Picture

| Signature | Notes |
|---|---|
| `Texture apply(Post p, gpu.Target t, float time = 0)` | the target's picture, changed. Call it after `g3d.end()` and draw what it gives instead of `t.texture` |

The target stays as it is. The texture belongs to it: it is the same one at every call, follows the target's size, and goes with `gpu.free_target`. `time` moves the grain and the waves.

| `effects.Post` | Everything left at 0 is off |
|---|---|
| `float bloom` | light spreads from what is bright. 0.5 is clear to see, 1 is a lot |
| `float threshold` | of bloom: how bright that has to be, 0 to 1 (0.7). Below 0: everything |
| `float spread` | of bloom: how far it goes, 0 to 1 (0.6) |
| `float vignette` | darker corners, 0 to 1 |
| `float saturation` | -1 is grey, 1 twice as colourful |
| `float contrast` | 1 is twice as much |
| `float aberration` | red and blue come apart towards the edges |
| `float grain` | noise of a film |
| `float scanlines` | lines of an old screen |
| `float wobble` | waves, as under water |
| `int r, g, b` | colours the picture (0, 0, 0: doesn't) |

Bloom costs most, as it works on six smaller pictures. The rest is one pass together.

`particles` and `burst` outside of a `g3d` pass, and `apply` inside of one, are mistakes in the script: runtime errors.
