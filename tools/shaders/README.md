# Shaders for sdl:gpu

`sdl:gpu` loads SPIR-V. Write GLSL (`.vert`, `.frag`) and compile it:

```sh
tools/shaders/compile.sh examples/3d/assets/shaders      # Linux / macOS
tools\shaders\compile.bat examples\3d\assets\shaders     # Windows
```

Either script uses `glslc` or `glslangValidator`, both in the
[Vulkan SDK](https://vulkan.lunarg.com).

SDL_GPU's binding rules for SPIR-V:

| stage    | samplers (`sampler2D`) | uniform buffers |
|----------|------------------------|-----------------|
| vertex   | `set = 0`              | `set = 1`       |
| fragment | `set = 2`              | `set = 3`       |

`binding` is the slot you pass to `gpu.texture(slot, ...)`,
`gpu.vertex_uniforms(slot, ...)` and `gpu.fragment_uniforms(slot, ...)`, and
`gpu.load_shader(path, stage, samplers, uniform_buffers)` takes how many of
each the shader uses. The entry point is `main`.

Uniform data is a `float[]` in std140 layout: `mat4` is 16 floats
(column-major, as `g3d.mvp()` returns), `vec4` is 4, and a `vec3` or a lone
`float` still takes 4.

`examples/3d/assets/shaders/wave.vert` is a small example, and
`loki/sdl3/shaders` has the shaders behind `sdl:g3d` and `sdl:effects`.
