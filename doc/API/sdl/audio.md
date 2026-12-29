# API — `sdl:audio`

Plays up to 48 sounds at once, each with its own volume, pitch, pan and looping. WAV and OGG Vorbis files. Source of truth: [`loki/sdl3/audio.odin`](../../../loki/sdl3/audio.odin).

```c
import "sdl:audio";
```

Call these with the module's name in front: `audio.play(boom)`. `audio.Sound` is a different type from the global `Sound` that `load_sound` returns.

## Types

| Type | Notes |
|---|---|
| `audio.Sound` | a loaded file. `length` is in seconds |
| `audio.Voice` | one playing copy of a sound. Once it ends, calls on it do nothing, so it's safe to keep |

## Sounds

| Signature | Notes |
|---|---|
| `bool available()` | false if there's no audio device |
| `Sound! load(string path)` | WAV or OGG Vorbis; returns `.NotFound` / `.Failed` on error |
| `void free(Sound s)` | |
| `Voice play(Sound s)` | |
| `Voice play_ex(Sound s, float volume, float pitch, float pan, bool loop)` | pan: -1 left, 0 centre, 1 right |

## Voices

| Signature | Notes |
|---|---|
| `void set_volume(Voice v, float volume)` | 0..1; more amplifies |
| `void set_pitch(Voice v, float pitch)` | 1 normal, 2 an octave up, 0.5 an octave down |
| `void pause(Voice v)`, `void resume(Voice v)` | |
| `void fade_out(Voice v, float seconds)` | then stops |
| `void stop(Voice v)` | |
| `bool playing(Voice v)` | |

Pan and looping are set by `play_ex` and can't change while a voice plays.

## Everything

| Signature | Notes |
|---|---|
| `void stop_all()` | |
| `void set_master_volume(float volume)` | |

## Music

One track at a time. It loops, and starting another crossfades.

| Signature | Notes |
|---|---|
| `void play_music(Sound s, float volume, float fade_in)` | `fade_in` in seconds |
| `void stop_music(float fade_out)` | seconds |
| `void set_music_volume(float volume)` | |
