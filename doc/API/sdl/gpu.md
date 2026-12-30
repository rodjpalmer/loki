# API — `sdl:gpu`

The GPU directly: your own shaders, pipelines and buffers. Needs `window_open_3d`. For meshes, lights and a camera, see [`sdl:g3d`](g3d.md). Source of truth: [`loki/sdl3/gpu.odin`](../../../loki/sdl3/gpu.odin).

```c
import "sdl:gpu";
```

Call these with the module's name in front: `gpu.begin(...)`. `examples/3d/scenes/scene.loki` uses a shader of its own.

## Types

```c
enum Stage { Vertex, Fragment }
enum Format { Float, Float2, Float3, Float4 }
enum Primitive { Triangles, TriangleStrip, Lines, LineStrip, Points }
enum Cull { None, Front, Back }
enum BlendMode { Opaque, Alpha, Additive }

class Shader   { int id; }
class Pipeline { int id; }
class Buffer   { int id; int count; }      // count: numbers in it
class Target   { int id; int w; int h; Texture texture; }

class PipelineDesc {
    Shader vertex;
    Shader fragment;
    Format[] attributes;    // one per location, packed in this order
    Primitive primitive;
    Cull cull;              // triangles are counter-clockwise in front
    bool depth_test;
    bool depth_write;
    BlendMode blend;
    bool wireframe;
}
```

## Shaders and Pipelines

| Signature | Notes |
|---|---|
| `bool available()` | a 3D window is open |
| `string driver()` | `"vulkan"` |
| `Shader! load_shader(string spv_path, Stage stage, int samplers, int uniform_buffers)` | a compiled SPIR-V file. The numbers say how many of each the shader uses |
| `Pipeline! create_pipeline(PipelineDesc d)` | |
| `void free_shader(Shader s)`, `void free_pipeline(Pipeline p)` | |

Compile GLSL to SPIR-V with the scripts in `tools/shaders`. Bindings follow SDL's rules: vertex samplers in set 0 and uniforms in set 1, fragment samplers in set 2 and uniforms in set 3.

## Buffers

| Signature | Notes |
|---|---|
| `Buffer vertex_buffer(float[] data)` | |
| `Buffer vertex_buffer_bytes(binary data)` | raw packed `f32`/`i32` bytes (e.g. from `loki:data` `batch.pack_f32()`) |
| `Buffer index_buffer(int[] indices)` | |
| `void update_buffer(Buffer b, float[] data)` | vertex buffers only. Grows if needed |
| `void update_buffer_bytes(Buffer b, binary data)` | vertex buffers only, raw packed bytes. Grows if needed |
| `void free_buffer(Buffer b)` | |

## Targets

An image to draw into, with a depth buffer. `msaa` is 1, 2, 4 or 8. `texture` is an ordinary `Texture`: draw it with `draw_texture`, or use it in a material.

| Signature | Notes |
|---|---|
| `Target! create_target(int w, int h, int msaa)` | |
| `Target! window_target(int msaa, float scale = 1)` | follows the window's size in pixels, times `scale`: 0.5 is quicker and less sharp |
| `void! resize_target(Target t, int w, int h)` | |
| `void free_target(Target t)` | |

## Drawing

Everything between `begin` and `end` draws into the target.

| Signature | Notes |
|---|---|
| `void begin(Target t, float r, float g, float b, float a)` | clears the colour (0..1) and depth |
| `void begin_keep(Target t)` | keeps what's there |
| `void bind(Pipeline p)` | |
| `void vertex_uniforms(int slot, float[] data)` | std140 layout: pad a vec3 to a vec4 |
| `void fragment_uniforms(int slot, float[] data)` | |
| `void texture(int slot, Texture t, bool smooth)` | for the fragment shader |
| `void draw(Buffer vertices, int first, int count)` | |
| `void draw_indexed(Buffer vertices, Buffer indices, int count)` | |
| `void draw_instanced(Buffer vertices, Buffer indices, int count, int instances)` | |
| `void viewport(float x, float y, float w, float h)` | |
| `void scissor(int x, int y, int w, int h)`, `void clear_scissor()` | hardware scissor rect inside an open pass |
| `void end()` | |

## Batched 2D GPU Overlay

Draws pixel-space (y-down, alpha-blended, MSAA-safe) 2D vector primitives and textures directly into a `gpu.Target` in a single batched vertex buffer upload (used by [`loki:ui_sdl`](../media/ui.md) `GpuRenderer`):

| Signature | Notes |
|---|---|
| `void begin_2d(Target t, bool clear = false, float r = 0, float g = 0, float b = 0, float a = 0)` | starts recording a 2D GPU batch on `t` |
| `void ui_clip(float x, float y, float w, float h)`, `void ui_clear_clip()` | scissor clipping for subsequent batched draws |
| `void ui_rect(x, y, w, h, r, g, b, a)` | solid rectangle |
| `void ui_rounded_rect(x, y, w, h, radius, r, g, b, a)` | smooth rounded rectangle |
| `void ui_rounded_outline(x, y, w, h, radius, thickness, r, g, b, a)` | rounded rectangle outline |
| `void ui_circle(cx, cy, radius, r, g, b, a)` | filled circle |
| `void ui_circle_outline(cx, cy, radius, thickness, r, g, b, a)` | circle outline |
| `void ui_triangle(x1, y1, x2, y2, x3, y3, r, g, b, a)` | filled triangle |
| `void ui_gradient_rect(x, y, w, h, r1, g1, b1, a1, r2, g2, b2, a2, horizontal = false)` | linear RGBA gradient |
| `void ui_line(x1, y1, x2, y2, thickness, r, g, b, a)` | thick anti-clipped line quad |
| `void ui_texture(Texture t, x, y, w, h, r, g, b, a, smooth = true)` | tinted textured quad (icons, `render_text_texture`, canvases) |
| `void end_2d()` | uploads the vertex buffer and executes the GPU render pass |
