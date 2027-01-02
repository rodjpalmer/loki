// sdl:gpu - a thin layer over SDL_GPU: SPIR-V shaders, pipelines, vertex and
// index buffers, render targets and render passes. sdl:g3d is built on it.
//
// How it fits with the 2D renderer: window_open_3d() creates the GPU device
// and runs SDL's 2D renderer on it (SDL_CreateGPURenderer). 3D is drawn into
// render targets: GPU textures that the 2D renderer can also draw, so a
// target is shown with draw_texture(target.texture, ...), under or over 2D.
// Each pass has its own command buffer, submitted at end(), before the 2D
// renderer submits its frame at present(), so the GPU runs them in order.
package loki_sdl3

import "base:runtime"
import "core:mem"
import loki ".."
import SDL "vendor:sdl3"

GPU_MODULE :: `
// sdl:gpu - the GPU directly: your own shaders, pipelines and buffers.
// Needs window_open_3d(). For meshes, lights and a camera, see sdl:g3d.
//
//     import "sdl:gpu";
//     gpu.Shader vs = try gpu.load_shader("shaders/wave.vert.spv", gpu.Stage.Vertex, 0, 1);
//     gpu.Shader fs = try gpu.load_shader("shaders/wave.frag.spv", gpu.Stage.Fragment, 0, 0);
//     gpu.Pipeline p = gpu.create_pipeline(gpu.PipelineDesc{
//         .vertex = vs, .fragment = fs,
//         .attributes = [gpu.Format.Float3, gpu.Format.Float4],   // location 0, 1, ...
//         .depth_test = true, .depth_write = true });
//     gpu.Buffer tri = gpu.vertex_buffer([0, 0.5, 0, 1, 0, 0, 1,  ...]);
//     gpu.Target view = gpu.window_target(4);                    // 4x MSAA
//
//     gpu.begin(view, 0.1, 0.1, 0.15, 1);                       // clears
//     gpu.bind(p);
//     gpu.vertex_uniforms(0, mvp);                               // float[]: std140
//     gpu.draw(tri, 0, 3);
//     gpu.end();
//     draw_texture(view.texture, 0, 0, window_width(), window_height());
//
// Shaders are SPIR-V (compile GLSL with glslc or glslangValidator, see
// tools/shaders). SDL's binding rules for SPIR-V:
//   vertex:   samplers set 0, uniform buffers set 1
//   fragment: samplers set 2, uniform buffers set 3
// Uniform data is plain floats in std140 layout: pad vec3 to vec4.

enum Stage { Vertex, Fragment }
enum Format { Float, Float2, Float3, Float4 }
enum Primitive { Triangles, TriangleStrip, Lines, LineStrip, Points }
enum Cull { None, Front, Back }
enum BlendMode { Opaque, Alpha, Additive }

class Shader   { int id; }
class Pipeline { int id; }
class Buffer   { int id; int count; }               // count: numbers in it
class Target   { int id; int w; int h; Texture texture; }

class PipelineDesc {
    Shader vertex;
    Shader fragment;
    Format[] attributes;    // vertex layout: one per location, packed in this order
    Primitive primitive;
    Cull cull;              // triangles are counter-clockwise in front
    bool depth_test;
    bool depth_write;
    BlendMode blend;
    bool wireframe;
}

extern bool     available();          // a 3D window is open
extern string   driver();             // "vulkan"

extern Shader!   load_shader(string spv_path, Stage stage, int samplers, int uniform_buffers);
extern Pipeline! create_pipeline(PipelineDesc d);
extern Buffer   vertex_buffer(float[] data);
extern Buffer   vertex_buffer_bytes(binary data);        // raw packed f32/i32 bytes (e.g. from loki:data)
extern Buffer   index_buffer(int[] indices);
extern void     update_buffer(Buffer b, float[] data);   // vertex buffers; grows if needed
extern void     update_buffer_bytes(Buffer b, binary data);
extern void     free_shader(Shader s);
extern void     free_pipeline(Pipeline p);
extern void     free_buffer(Buffer b);

// targets: an image to draw into, with a depth buffer. msaa: 1, 2, 4 or 8
extern Target!  create_target(int w, int h, int msaa);
extern Target!  window_target(int msaa, float scale = 1.0);   // follows the window's size in pixels, times scale
extern void!    resize_target(Target t, int w, int h);
extern void     free_target(Target t);

// passes: everything between begin and end draws into the target
extern void     begin(Target t, float r, float g, float b, float a);   // clears colour and depth
extern void     begin_keep(Target t);                                   // keeps what's there
extern void     bind(Pipeline p);
extern void     vertex_uniforms(int slot, float[] data);
extern void     fragment_uniforms(int slot, float[] data);
extern void     texture(int slot, Texture t, bool smooth);              // fragment sampler slot
extern void     draw(Buffer vertices, int first, int count);
extern void     draw_indexed(Buffer vertices, Buffer indices, int count);
extern void     draw_instanced(Buffer vertices, Buffer indices, int count, int instances);
extern void     viewport(float x, float y, float w, float h);
extern void     scissor(int x, int y, int w, int h);
extern void     clear_scissor();
extern void     end();

// batched 2D GPU overlay pass (pixel coordinates, y down, alpha blended, MSAA-safe)
extern void     begin_2d(Target t, bool clear = false, float r = 0, float g = 0, float b = 0, float a = 0);
extern void     ui_clip(float x, float y, float w, float h);
extern void     ui_clear_clip();
extern void     ui_rect(float x, float y, float w, float h, int r, int g, int b, int a);
extern void     ui_rounded_rect(float x, float y, float w, float h, float radius, int r, int g, int b, int a);
extern void     ui_rounded_outline(float x, float y, float w, float h, float radius, float thickness, int r, int g, int b, int a);
extern void     ui_circle(float cx, float cy, float radius, int r, int g, int b, int a);
extern void     ui_circle_outline(float cx, float cy, float radius, float thickness, int r, int g, int b, int a);
extern void     ui_triangle(float x1, float y1, float x2, float y2, float x3, float y3, int r, int g, int b, int a);
extern void     ui_gradient_rect(float x, float y, float w, float h,
                                 int r1, int g1, int b1, int a1,
                                 int r2, int g2, int b2, int a2, bool horizontal = false);
extern void     ui_line(float x1, float y1, float x2, float y2, float thickness, int r, int g, int b, int a);
extern void     ui_texture(Texture t, float x, float y, float w, float h, int r, int g, int b, int a, bool smooth = true);
extern void     end_2d();
`

// Written in Loki: loki:texture makes the pictures, core.odin puts them on the screen.
@(private)
TEXTURES_MODULE :: `
// sdl:textures - textures from the recipes of loki:texture and std:art/shiny.
//
//     import "sdl:textures";
//     import "std:art/shiny";
//     Texture wall = try textures.tile(shiny.bricks(), 256);
//     g3d.Material m = g3d.textured(wall);

import "loki:texture";

// One picture: a title screen, a planet, a backdrop.
Texture! image(texture.Recipe r, int w, int h) { return try of(texture.image(r, w, h)); }
// Repeats without a seam: walls, floors, roads. Has mipmaps.
Texture! tile(texture.Recipe r, int size) {
    Texture t = try of(texture.tile(r, size));
    try mipmap_texture(t);
    return t;
}
// A piece of an endless plane, that fits to its neighbours: worlds that go on.
Texture! chunk(texture.Recipe r, int cx, int cy, int size) {
    Texture t = try of(texture.chunk(r, cx, cy, size));
    repeat_texture(t, false);       // or its edges would mix with those on the other side
    try mipmap_texture(t);
    return t;
}
// For g3d.mapped(): the light and shadow come from the shaders. The same recipe as tile().
class Maps { Texture color, normal, glow, orm, ao, height, emissive; }
Maps! maps(texture.Recipe r, int size) { return try maps_of(texture.tile_maps(r, size), true); }
Maps! pbr_maps(texture.Recipe r, int size) { return try maps_of(texture.tile_maps(r, size), true); }
// Pictures made before, perhaps by a worker. repeats: false for chunks.
Maps! maps_of(texture.Maps m, bool repeats) {
    Maps out = Maps{
        .color = try of(m.color), .normal = try of(m.normal), .glow = try of(m.glow),
        .orm = m.orm == null ? null : try of(m.orm),
        .ao = m.ao == null ? null : try of(m.ao),
        .height = m.height == null ? null : try of(m.height),
        .emissive = m.emissive == null ? null : try of(m.emissive),
    };
    for (Texture t : [out.color, out.normal, out.glow, out.orm, out.ao, out.height, out.emissive]) {
        if (t == null) continue;
        repeat_texture(t, repeats);
        try mipmap_texture(t);
    }
    return out;
}
void free_maps(Maps m) {
    for (Texture t : [m.color, m.normal, m.glow, m.orm, m.ao, m.height, m.emissive]) if (t != null) free_texture(t);
}

// A picture made before, perhaps by a worker.
Texture! of(texture.Image i) { return try texture_from_bytes(i.rgba, i.w, i.h); }
// A new picture in an old texture of the same size.
void! update(Texture t, texture.Image i) { try update_texture(t, i.rgba); }

// A recipe with layers that move, painted ahead as a loop of frames: showing it costs no more than a still one.
class Animation {
    Maps[] frames;              // normal and glow are null if made by animate()
    float  seconds;             // that one loop takes
    int    count;               // of the frames, when all are painted
    texture.Recipe recipe;
    int    size;
    bool   lit;
    int    id;                  // of its frame that the painter works on, or 0
    texture.Maps last;          // to share pictures that don't change

    bool ready() { return frames.len >= count; }
    // What to show now. Until all is painted, the first frame.
    Maps at(float now) {
        if (!ready() || seconds <= 0) return frames[0];
        return frames[int(wrap(now / seconds, 0, 1) * float(count)) % count];
    }
    // For one made with later: call it in every frame until it gives false. It never waits.
    bool! more() {
        if (ready()) return false;
        for (texture.Layer l : recipe.layers) if (l.pattern == .Custom) {   // a function stays in its thread
            try add(paint_frame(next()));
            return !ready();
        }
        if (painter == null) painter = spawn(paint_worker, null);
        Any msg = painter.try_recv();
        while (msg != null) {
            Painted p = Painted(msg);
            arrived[p.id] = p.maps;
            msg = painter.try_recv();
        }
        if (id == 0) {
            painter_ids++;
            id = painter_ids;
            painter.send(next());
        } else if (arrived.has(id)) {
            try add(arrived[id]);
            arrived.remove(id);
            id = 0;
        }
        return !ready();
    }
    Unpainted next() { return Unpainted{ .id = id, .recipe = recipe.at(float(frames.len) / float(count)), .size = size, .lit = lit }; }
    void! add(texture.Maps m) {
        bool first = frames.len == 0;
        Maps old = first ? Maps{} : frames[frames.len - 1];
        Maps f = Maps{};
        f.color = (!first && m.color.rgba == last.color.rgba) ? old.color : try calm(m.color);
        if (lit) {
            f.normal = (!first && m.normal.rgba == last.normal.rgba) ? old.normal : try calm(m.normal);
            f.glow   = (!first && m.glow.rgba == last.glow.rgba) ? old.glow : try calm(m.glow);
        }
        frames.push(f);
        last = ready() ? null : m;
    }
    void free() {
        Maps old = Maps{};
        for (Maps f : frames) {
            if (f.color != old.color) free_texture(f.color);
            if (f.normal != null && f.normal != old.normal) free_texture(f.normal);
            if (f.glow != null && f.glow != old.glow) free_texture(f.glow);
            old = f;
        }
        frames.clear();
        count = 0;
    }
}
Texture! calm(texture.Image i) {
    Texture t = try of(i);
    try mipmap_texture(t);
    return t;
}
// One thread paints for all animations, a frame of each at a time.
class Unpainted { int id; texture.Recipe recipe; int size; bool lit; }
class Painted { int id; texture.Maps maps; }
MessageQueue painter;
int painter_ids;
map[int]texture.Maps arrived;
texture.Maps paint_frame(Unpainted u) {
    return u.lit ? texture.tile_maps(u.recipe, u.size) : texture.Maps{ .color = texture.tile(u.recipe, u.size) };
}
void paint_worker(MessageQueue io, Any state) {
    while (true) {
        Any msg = io.recv();
        if (msg == null) return;
        Unpainted u = Unpainted(msg);
        if (!io.send(Painted{ .id = u.id, .maps = paint_frame(u) })) return;
    }
}
// For draw_texture and g3d.textured: show a.at(now).color. A recipe that doesn't move gets one frame.
// later: paints only the first one now; call more() for the others.
Animation! animate(texture.Recipe r, int size, int count = 16, float seconds = 2, bool later = false) {
    return try make_animation(r, size, count, seconds, later, false);
}
// For g3d.mapped: give the material the three textures of a.at(now).
Animation! animate_maps(texture.Recipe r, int size, int count = 16, float seconds = 2, bool later = false) {
    return try make_animation(r, size, count, seconds, later, true);
}
Animation! make_animation(texture.Recipe r, int size, int count, float seconds, bool later, bool lit) {
    Animation a = Animation{ .recipe = r, .size = size, .count = r.moves() ? imax(count, 1) : 1, .seconds = seconds, .lit = lit };
    try a.add(paint_frame(a.next()));
    while (!later && !a.ready()) try a.add(paint_frame(a.next()));
    return a;
}
`

@(private) COLOR_FORMAT :: SDL.GPUTextureFormat.R8G8B8A8_UNORM

@(private)
Pipeline_Kind :: struct {
	vertex, fragment: ^SDL.GPUShader,
	attributes:       []SDL.GPUVertexElementFormat, // heap
	primitive:        SDL.GPUPrimitiveType,
	cull:             SDL.GPUCullMode,
	depth_test:       bool,
	depth_write:      bool,
	blend:            int, // 0 opaque, 1 alpha, 2 additive
	wireframe:        bool,
	instanced:        int, // so many of the last attributes belong to a copy, not to a vertex: they come from a second buffer
}

@(private)
Pipeline_Data :: struct {
	kind:     Pipeline_Kind,
	variants: [2][SDL.GPUSampleCount]^SDL.GPUGraphicsPipeline, // made on first use with each sample count; the second for mirrors
	used:     bool,
}

@(private)
Buffer_Data :: struct {
	buf:   ^SDL.GPUBuffer,
	bytes: u32,
	usage: SDL.GPUBufferUsageFlags,
}

@(private)
Target_Data :: struct {
	color:      ^SDL.GPUTexture, // single-sample: sampled by shaders and the 2D renderer
	msaa:       ^SDL.GPUTexture, // multisampled colour, resolved into color (nil without MSAA)
	depth:      ^SDL.GPUTexture,
	w, h:       u32,
	samples:    SDL.GPUSampleCount,
	texture_id: int,             // index + 1 in core.odin's textures: the 2D view of color
	follows:    f32,             // window_target: this times the window's size (0: doesn't follow)
	used:       bool,
	shadow:     bool,            // g3d.shadow_target: its depth can be sampled
	sun:        Mat4,            // of begin_shadow: from the world to this picture
	sun_across, sun_along: f32,  // and how many units that shows, across and in depth
}

@(private)
Mipmaps :: struct {
	texture: ^SDL.GPUTexture,
	ready:   bool, // has a picture
	stale:   bool, // the picture has changed: fill_mipmaps
}

@(private)
GPU :: struct {
	depth_format: SDL.GPUTextureFormat,
	white:        ^SDL.GPUTexture,   // 1x1 white, for "no texture"
	smooth:       ^SDL.GPUSampler,
	nearest:      ^SDL.GPUSampler,
	smooth_clamped, nearest_clamped: ^SDL.GPUSampler,
	shaders:      [dynamic]^SDL.GPUShader,
	pipelines:    [dynamic]Pipeline_Data,
	buffers:      [dynamic]Buffer_Data,
	targets:      [dynamic]Target_Data,
	clamped:      map[int]bool,            // textures that don't repeat, by the same number as mipmaps
	mipmaps:      map[int]Mipmaps,         // of 2D textures, by index + 1 in core.odin's textures
	stale_mipmaps: bool,

	// the open pass
	cmd:          ^SDL.GPUCommandBuffer,
	pass:         ^SDL.GPURenderPass,
	pass_target:  int,               // targets index + 1
}

@(private)
gpu: GPU

@(private)
register_gpu :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:textures", TEXTURES_MODULE)
	loki.vm_add_module(vm, "sdl:gpu", GPU_MODULE)

	bind_main(vm, "gpu.available", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(state.gpu != nil)
	})
	bind_main(vm, "gpu.driver", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if state.gpu == nil do return loki.vm_string(vm, "")
		return loki.vm_string(vm, string(SDL.GetGPUDeviceDriver(state.gpu)))
	})

	bind_main(vm, "gpu.load_shader", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		code := load_file(vm, a[0])
		if code == nil do return load_failed(vm, a[0])
		defer SDL.free(raw_data(code))
		stage := SDL.GPUShaderStage.FRAGMENT if a[1].i == 1 else SDL.GPUShaderStage.VERTEX
		s := make_shader(code, stage, u32(max(a[2].i, 0)), u32(max(a[3].i, 0)))
		if s == nil do return sdl_failed(vm, loki.as_string(a[0]))
		append(&gpu.shaders, s)
		return new_handle(vm, "gpu.Shader", len(gpu.shaders))
	})

	bind_main(vm, "gpu.create_pipeline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		d := a[0]
		vs := shader_of(vm, field(d, "vertex"))
		fs := shader_of(vm, field(d, "fragment"))
		if vs == nil || fs == nil do return {}
		attrs := loki.as_slice(field(d, "attributes"))
		kind := Pipeline_Kind{
			vertex      = vs,
			fragment    = fs,
			attributes  = make([]SDL.GPUVertexElementFormat, len(attrs), runtime.heap_allocator()),
			primitive   = primitive_of(field_i(d, "primitive")),
			cull        = cull_of(field_i(d, "cull")),
			depth_test  = field_b(d, "depth_test"),
			depth_write = field_b(d, "depth_write"),
			blend       = field_i(d, "blend"),
			wireframe   = field_b(d, "wireframe"),
		}
		formats := [4]SDL.GPUVertexElementFormat{.FLOAT, .FLOAT2, .FLOAT3, .FLOAT4}
		for x, i in attrs do kind.attributes[i] = formats[clamp(loki.as_int(x), 0, 3)]
		id := add_pipeline(kind)
		// Build it now, so a mistake shows up here and not in the first draw.
		if pipeline_variant(id, ._1) == nil {
			return loki.vm_fail(vm, .Failed, "create_pipeline: %s", string(SDL.GetError()))
		}
		return new_handle(vm, "gpu.Pipeline", id)
	})

	bind_main(vm, "gpu.vertex_buffer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		data := floats_of(a[0])
		id := create_buffer({.VERTEX}, raw_data(data), u32(len(data) * 4))
		v := new_handle(vm, "gpu.Buffer", id)
		loki.struct_set(v, "count", loki.int_value(i64(len(data))))
		return v
	})
	bind_main(vm, "gpu.vertex_buffer_bytes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		bs := loki.as_bytes(a[0])
		id := create_buffer({.VERTEX}, raw_data(bs), u32(len(bs)))
		v := new_handle(vm, "gpu.Buffer", id)
		loki.struct_set(v, "count", loki.int_value(i64(len(bs) / 4)))
		return v
	})
	bind_main(vm, "gpu.index_buffer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		data := u32s_of(a[0])
		id := create_buffer({.INDEX}, raw_data(data), u32(len(data) * 4))
		v := new_handle(vm, "gpu.Buffer", id)
		loki.struct_set(v, "count", loki.int_value(i64(len(data))))
		return v
	})
	bind_main(vm, "gpu.update_buffer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		b := buffer_of(vm, a[0])
		if b == nil do return {}
		data := floats_of(a[1])
		update_buffer(b, raw_data(data), u32(len(data) * 4))
		loki.struct_set(a[0], "count", loki.int_value(i64(len(data))))
		return {}
	})
	bind_main(vm, "gpu.update_buffer_bytes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		b := buffer_of(vm, a[0])
		if b == nil do return {}
		bs := loki.as_bytes(a[1])
		update_buffer(b, raw_data(bs), u32(len(bs)))
		loki.struct_set(a[0], "count", loki.int_value(i64(len(bs) / 4)))
		return {}
	})
	bind_main(vm, "gpu.free_shader", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if state.gpu != nil && id >= 1 && id <= len(gpu.shaders) && gpu.shaders[id - 1] != nil {
			SDL.ReleaseGPUShader(state.gpu, gpu.shaders[id - 1])
			gpu.shaders[id - 1] = nil
		}
		return {}
	})
	bind_main(vm, "gpu.free_pipeline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(gpu.pipelines) do free_pipeline(&gpu.pipelines[id - 1])
		return {}
	})
	bind_main(vm, "gpu.free_buffer", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(gpu.buffers) do free_buffer(&gpu.buffers[id - 1])
		return {}
	})

	bind_main(vm, "gpu.create_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		id := create_target(u32(max(a[0].i, 1)), u32(max(a[1].i, 1)), int(a[2].i), 0)
		if id == 0 {
			return loki.vm_fail(vm, .Failed, "create_target: %s", string(SDL.GetError()))
		}
		return target_handle(vm, id)
	})
	bind_main(vm, "gpu.window_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if no_gpu(vm) do return {}
		scale := clamp(num(a[1]), 0.05, 4)
		w, h := window_pixels(scale)
		id := create_target(w, h, int(a[0].i), scale)
		if id == 0 {
			return loki.vm_fail(vm, .Failed, "window_target: %s", string(SDL.GetError()))
		}
		return target_handle(vm, id)
	})
	bind_main(vm, "gpu.resize_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if !target_valid(vm, id) do return {}
		if !resize_target(id, u32(max(a[1].i, 1)), u32(max(a[2].i, 1))) {
			return loki.vm_fail(vm, .Failed, "resize_target: %s", string(SDL.GetError()))
		}
		refresh_target_handle(vm, a[0], id)
		return {}
	})
	bind_main(vm, "gpu.free_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(gpu.targets) && gpu.targets[id - 1].used {
			if gpu.pass_target == id {
				loki.vm_raise(vm, "free_target: the target is being drawn into (call end() first)")
				return {}
			}
			free_target(&gpu.targets[id - 1])
		}
		return {}
	})

	bind_main(vm, "gpu.begin", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if begin_pass(vm, id, true, SDL.FColor{num(a[1]), num(a[2]), num(a[3]), num(a[4])}) {
			refresh_target_handle(vm, a[0], id)
		}
		return {}
	})
	bind_main(vm, "gpu.begin_keep", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if begin_pass(vm, id, false, {}) do refresh_target_handle(vm, a[0], id)
		return {}
	})
	bind_main(vm, "gpu.bind", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(gpu.pipelines) || !gpu.pipelines[id - 1].used {
			loki.vm_raise(vm, "invalid or freed pipeline")
			return {}
		}
		p := pipeline_variant(id, gpu.targets[gpu.pass_target - 1].samples)
		if p == nil {
			loki.vm_raise(vm, "bind: %s", string(SDL.GetError()))
			return {}
		}
		SDL.BindGPUGraphicsPipeline(gpu.pass, p)
		g3d_lost()
		return {}
	})
	bind_main(vm, "gpu.vertex_uniforms", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		data := floats_of(a[1])
		if len(data) > 0 do SDL.PushGPUVertexUniformData(gpu.cmd, u32(max(a[0].i, 0)), raw_data(data), u32(len(data) * 4))
		g3d_lost()
		return {}
	})
	bind_main(vm, "gpu.fragment_uniforms", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		data := floats_of(a[1])
		if len(data) > 0 do SDL.PushGPUFragmentUniformData(gpu.cmd, u32(max(a[0].i, 0)), raw_data(data), u32(len(data) * 4))
		g3d_lost()
		return {}
	})
	bind_main(vm, "gpu.texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		t := gpu_texture_of(vm, a[1])
		if t == nil do return {}
		bind_fragment_texture(u32(max(a[0].i, 0)), t, a[2].b, gpu.clamped[handle_id(a[1])])
		return {}
	})
	bind_main(vm, "gpu.draw", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		vb := buffer_of(vm, a[0])
		if vb == nil do return {}
		bind_vertex_buffer(vb.buf)
		SDL.DrawGPUPrimitives(gpu.pass, u32(max(a[2].i, 0)), 1, u32(max(a[1].i, 0)), 0)
		return {}
	})
	bind_main(vm, "gpu.draw_indexed", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		draw_indexed_native(vm, a[0], a[1], a[2].i, 1)
		return {}
	})
	bind_main(vm, "gpu.draw_instanced", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		draw_indexed_native(vm, a[0], a[1], a[2].i, a[3].i)
		return {}
	})
	bind_main(vm, "gpu.viewport", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		SDL.SetGPUViewport(gpu.pass, SDL.GPUViewport{x = num(a[0]), y = num(a[1]), w = num(a[2]), h = num(a[3]), min_depth = 0, max_depth = 1})
		return {}
	})
	bind_main(vm, "gpu.end", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		end_pass()
		return {}
	})
	register_gpu_ui2d(vm)
}

// --- lifetime -------------------------------------------------------------------------------

// The device exists: pick formats and make the shared objects.
@(private)
gpu_on_open :: proc() {
	dev := state.gpu
	gpu.depth_format = .D16_UNORM // always supported
	for f in ([]SDL.GPUTextureFormat{.D24_UNORM, .D32_FLOAT}) {
		if SDL.GPUTextureSupportsFormat(dev, f, .D2, {.DEPTH_STENCIL_TARGET, .SAMPLER}) { // sampled for shadows
			gpu.depth_format = f
			break
		}
	}
	gpu.smooth = SDL.CreateGPUSampler(dev, SDL.GPUSamplerCreateInfo{
		min_filter = .LINEAR, mag_filter = .LINEAR, mipmap_mode = .LINEAR,
		address_mode_u = .REPEAT, address_mode_v = .REPEAT, address_mode_w = .REPEAT,
		max_lod = 32, enable_anisotropy = true, max_anisotropy = 8, // sharp on ground seen from low down
	})
	gpu.nearest = SDL.CreateGPUSampler(dev, SDL.GPUSamplerCreateInfo{
		min_filter = .NEAREST, mag_filter = .NEAREST, mipmap_mode = .NEAREST,
		address_mode_u = .REPEAT, address_mode_v = .REPEAT, address_mode_w = .REPEAT,
		max_lod = 32,
	})
	gpu.smooth_clamped = SDL.CreateGPUSampler(dev, SDL.GPUSamplerCreateInfo{
		min_filter = .LINEAR, mag_filter = .LINEAR, mipmap_mode = .LINEAR,
		address_mode_u = .CLAMP_TO_EDGE, address_mode_v = .CLAMP_TO_EDGE, address_mode_w = .CLAMP_TO_EDGE,
		max_lod = 32, enable_anisotropy = true, max_anisotropy = 8,
	})
	gpu.nearest_clamped = SDL.CreateGPUSampler(dev, SDL.GPUSamplerCreateInfo{
		min_filter = .NEAREST, mag_filter = .NEAREST, mipmap_mode = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE, address_mode_v = .CLAMP_TO_EDGE, address_mode_w = .CLAMP_TO_EDGE,
		max_lod = 32,
	})
	gpu.white = SDL.CreateGPUTexture(dev, SDL.GPUTextureCreateInfo{
		type = .D2, format = COLOR_FORMAT, usage = {.SAMPLER},
		width = 1, height = 1, layer_count_or_depth = 1, num_levels = 1,
	})
	if gpu.white != nil {
		white := [4]u8{255, 255, 255, 255}
		upload_texture(gpu.white, &white, 1, 1)
	}
}

// Before the device goes away: release everything made on it.
@(private)
gpu_on_close :: proc() {
	if gpu.pass != nil do end_pass()
	gpu2d_release()
	g3d_release()
	effects_release()
	dev := state.gpu
	for &t in gpu.targets do free_target(&t)
	for _, m in gpu.mipmaps do SDL.ReleaseGPUTexture(dev, m.texture)
	delete(gpu.mipmaps)
	delete(gpu.clamped)
	for &p in gpu.pipelines do free_pipeline(&p)
	for &b in gpu.buffers do free_buffer(&b)
	for s in gpu.shaders {
		if s != nil do SDL.ReleaseGPUShader(dev, s)
	}
	if gpu.white != nil do SDL.ReleaseGPUTexture(dev, gpu.white)
	for s in ([]^SDL.GPUSampler{gpu.smooth, gpu.nearest, gpu.smooth_clamped, gpu.nearest_clamped}) {
		if s != nil do SDL.ReleaseGPUSampler(dev, s)
	}
	delete(gpu.targets)
	delete(gpu.pipelines)
	delete(gpu.buffers)
	delete(gpu.shaders)
	gpu = {}
}

// A pass left open when the frame is presented is ended, so its command
// buffer reaches the GPU before the 2D frame that may show its target.
@(private)
gpu_before_present :: proc(vm: ^loki.VM) {
	if gpu.pass != nil do end_pass()
}

// True if the texture is a target's image (owned by the target).
@(private)
gpu_owns_texture :: proc(texture_id: int) -> bool {
	for t in gpu.targets {
		if t.used && t.texture_id == texture_id do return true
	}
	return false
}

// --- shaders and pipelines ----------------------------------------------------------------

@(private)
make_shader :: proc(code: []u8, stage: SDL.GPUShaderStage, samplers, uniforms: u32) -> ^SDL.GPUShader {
	return SDL.CreateGPUShader(state.gpu, SDL.GPUShaderCreateInfo{
		code_size           = uint(len(code)),
		code                = raw_data(code),
		entrypoint          = "main",
		format              = {.SPIRV},
		stage               = stage,
		num_samplers        = samplers,
		num_uniform_buffers = uniforms,
	})
}

@(private)
add_pipeline :: proc(kind: Pipeline_Kind) -> int {
	for &p, i in gpu.pipelines {
		if !p.used {
			p = Pipeline_Data{kind = kind, used = true}
			return i + 1
		}
	}
	append(&gpu.pipelines, Pipeline_Data{kind = kind, used = true})
	return len(gpu.pipelines)
}

// The pipeline for a sample count, built on first use.
@(private)
pipeline_variant :: proc(id: int, samples: SDL.GPUSampleCount) -> ^SDL.GPUGraphicsPipeline {
	p := &gpu.pipelines[id - 1]
	// Only a mirror cuts off what is in front of its near plane, which is the
	// mirror itself. Elsewhere that is flattened onto the near plane, SDL's default.
	cuts := g3d.active && g3d.cuts
	made := &p.variants[int(cuts)][samples]
	if made^ != nil do return made^
	k := &p.kind

	attrs := make([]SDL.GPUVertexAttribute, len(k.attributes), context.temp_allocator)
	pitch: [2]u32
	for f, i in k.attributes {
		slot := 1 if i >= len(k.attributes) - k.instanced else 0
		attrs[i] = SDL.GPUVertexAttribute{location = u32(i), buffer_slot = u32(slot), format = f, offset = pitch[slot]}
		pitch[slot] += element_size(f)
	}
	vb := [2]SDL.GPUVertexBufferDescription{
		{slot = 0, pitch = pitch[0], input_rate = .VERTEX},
		{slot = 1, pitch = pitch[1], input_rate = .INSTANCE},
	}

	blend: SDL.GPUColorTargetBlendState
	switch k.blend {
	case 1:
		blend = {
			enable_blend = true,
			src_color_blendfactor = .SRC_ALPHA, dst_color_blendfactor = .ONE_MINUS_SRC_ALPHA, color_blend_op = .ADD,
			src_alpha_blendfactor = .ONE, dst_alpha_blendfactor = .ONE_MINUS_SRC_ALPHA, alpha_blend_op = .ADD,
		}
	case 2:
		blend = {
			enable_blend = true,
			src_color_blendfactor = .SRC_ALPHA, dst_color_blendfactor = .ONE, color_blend_op = .ADD,
			src_alpha_blendfactor = .ONE, dst_alpha_blendfactor = .ONE, alpha_blend_op = .ADD,
		}
	}
	color_target := SDL.GPUColorTargetDescription{format = COLOR_FORMAT, blend_state = blend}

	info := SDL.GPUGraphicsPipelineCreateInfo{
		vertex_shader   = k.vertex,
		fragment_shader = k.fragment,
		vertex_input_state = {
			vertex_buffer_descriptions = &vb[0],
			num_vertex_buffers         = 0 if len(attrs) == 0 else 2 if k.instanced > 0 else 1,
			vertex_attributes          = raw_data(attrs),
			num_vertex_attributes      = u32(len(attrs)),
		},
		primitive_type = k.primitive,
		rasterizer_state = {
			fill_mode  = SDL.GPUFillMode.LINE if k.wireframe else SDL.GPUFillMode.FILL,
			cull_mode  = k.cull,
			front_face = .COUNTER_CLOCKWISE,
			enable_depth_clip = cuts,
		},
		multisample_state = {sample_count = samples},
		depth_stencil_state = {
			compare_op         = .LESS_OR_EQUAL,
			enable_depth_test  = k.depth_test,
			enable_depth_write = k.depth_write,
		},
		target_info = {
			color_target_descriptions = &color_target,
			num_color_targets         = 1,
			depth_stencil_format      = gpu.depth_format,
			has_depth_stencil_target  = true,
		},
	}
	made^ = SDL.CreateGPUGraphicsPipeline(state.gpu, info)
	return made^
}

@(private)
element_size :: proc(f: SDL.GPUVertexElementFormat) -> u32 {
	#partial switch f {
	case .FLOAT:  return 4
	case .FLOAT2: return 8
	case .FLOAT3: return 12
	case .FLOAT4: return 16
	}
	return 0
}

@(private)
free_pipeline :: proc(p: ^Pipeline_Data) {
	if !p.used do return
	for made in p.variants do for v in made {
		if v != nil do SDL.ReleaseGPUGraphicsPipeline(state.gpu, v)
	}
	delete(p.kind.attributes, runtime.heap_allocator())
	p^ = {}
}

@(private)
primitive_of :: proc(i: int) -> SDL.GPUPrimitiveType {
	switch i {
	case 1: return .TRIANGLESTRIP
	case 2: return .LINELIST
	case 3: return .LINESTRIP
	case 4: return .POINTLIST
	}
	return .TRIANGLELIST
}

@(private)
cull_of :: proc(i: int) -> SDL.GPUCullMode {
	switch i {
	case 1: return .FRONT
	case 2: return .BACK
	}
	return .NONE
}

// --- buffers -----------------------------------------------------------------------------------

@(private)
create_buffer :: proc(usage: SDL.GPUBufferUsageFlags, data: rawptr, bytes: u32) -> int {
	b := Buffer_Data{usage = usage, bytes = max(bytes, 4)}
	b.buf = SDL.CreateGPUBuffer(state.gpu, SDL.GPUBufferCreateInfo{usage = usage, size = b.bytes})
	if b.buf != nil && bytes > 0 do upload_buffer(b.buf, data, bytes, false)
	for &x, i in gpu.buffers {
		if x.buf == nil {
			x = b
			return i + 1
		}
	}
	append(&gpu.buffers, b)
	return len(gpu.buffers)
}

// New contents; a bigger buffer replaces the old one. Cycling keeps draws
// already recorded with the old contents correct.
@(private)
update_buffer :: proc(b: ^Buffer_Data, data: rawptr, bytes: u32) {
	if bytes == 0 do return
	if bytes > b.bytes {
		SDL.ReleaseGPUBuffer(state.gpu, b.buf)
		b.bytes = max(bytes, b.bytes * 2)
		b.buf = SDL.CreateGPUBuffer(state.gpu, SDL.GPUBufferCreateInfo{usage = b.usage, size = b.bytes})
		if b.buf == nil do return
		upload_buffer(b.buf, data, bytes, false)
		return
	}
	upload_buffer(b.buf, data, bytes, true)
}

@(private)
free_buffer :: proc(b: ^Buffer_Data) {
	if b.buf != nil do SDL.ReleaseGPUBuffer(state.gpu, b.buf)
	b^ = {}
}

// Copies data to a GPU buffer in a command buffer of its own, submitted at
// once: earlier than the pass that uses it, so the GPU sees it in time.
@(private)
upload_buffer :: proc(buf: ^SDL.GPUBuffer, data: rawptr, bytes: u32, cycle: bool) {
	dev := state.gpu
	tb := SDL.CreateGPUTransferBuffer(dev, SDL.GPUTransferBufferCreateInfo{usage = .UPLOAD, size = bytes})
	if tb == nil do return
	defer SDL.ReleaseGPUTransferBuffer(dev, tb)
	p := SDL.MapGPUTransferBuffer(dev, tb, false)
	if p == nil do return
	mem.copy(p, data, int(bytes))
	SDL.UnmapGPUTransferBuffer(dev, tb)
	cmd := SDL.AcquireGPUCommandBuffer(dev)
	if cmd == nil do return
	cp := SDL.BeginGPUCopyPass(cmd)
	SDL.UploadToGPUBuffer(cp, SDL.GPUTransferBufferLocation{transfer_buffer = tb}, SDL.GPUBufferRegion{buffer = buf, size = bytes}, cycle)
	SDL.EndGPUCopyPass(cp)
	_ = SDL.SubmitGPUCommandBuffer(cmd)
}

@(private)
upload_texture :: proc(tex: ^SDL.GPUTexture, pixels: rawptr, w, h: u32) {
	dev := state.gpu
	bytes := w * h * 4
	tb := SDL.CreateGPUTransferBuffer(dev, SDL.GPUTransferBufferCreateInfo{usage = .UPLOAD, size = bytes})
	if tb == nil do return
	defer SDL.ReleaseGPUTransferBuffer(dev, tb)
	p := SDL.MapGPUTransferBuffer(dev, tb, false)
	if p == nil do return
	mem.copy(p, pixels, int(bytes))
	SDL.UnmapGPUTransferBuffer(dev, tb)
	cmd := SDL.AcquireGPUCommandBuffer(dev)
	if cmd == nil do return
	cp := SDL.BeginGPUCopyPass(cmd)
	SDL.UploadToGPUTexture(cp, SDL.GPUTextureTransferInfo{transfer_buffer = tb}, SDL.GPUTextureRegion{texture = tex, w = w, h = h, d = 1}, false)
	SDL.EndGPUCopyPass(cp)
	_ = SDL.SubmitGPUCommandBuffer(cmd)
}

// --- mipmaps ---------------------------------------------------------------------------------------
//
// The 2D renderer makes its textures with one level. For 3D, a texture can have
// a copy with all of them, which gpu_texture_of gives in its place.

@(private)
gpu_has_mipmaps :: proc(texture_id: int) -> bool { return texture_id in gpu.mipmaps }

@(private)
release_mipmaps :: proc(texture_id: int) {
	if m, ok := gpu.mipmaps[texture_id]; ok {
		SDL.ReleaseGPUTexture(state.gpu, m.texture)
		delete_key(&gpu.mipmaps, texture_id)
	}
}

// Makes the texture with mipmaps, or marks it as old. fill_mipmaps gives it its picture.
@(private)
make_mipmaps :: proc(texture_id: int, tex: ^SDL.Texture) -> bool {
	from := (^SDL.GPUTexture)(SDL.GetPointerProperty(SDL.GetTextureProperties(tex), SDL.PROP_TEXTURE_GPU_TEXTURE_POINTER, nil))
	if from == nil do return true // not on the GPU: a 2D window
	fw, fh: f32
	_ = SDL.GetTextureSize(tex, &fw, &fh)
	w, h := u32(fw), u32(fh)
	m, has := gpu.mipmaps[texture_id]
	if !has {
		levels := u32(1)
		for size := max(w, h); size > 1; size /= 2 do levels += 1
		m.texture = SDL.CreateGPUTexture(state.gpu, SDL.GPUTextureCreateInfo{
			type = .D2, format = COLOR_FORMAT, usage = {.SAMPLER, .COLOR_TARGET},
			width = w, height = h, layer_count_or_depth = 1, num_levels = levels,
		})
		if m.texture == nil do return false
		if gpu.mipmaps == nil do gpu.mipmaps = make(map[int]Mipmaps, runtime.heap_allocator())
	}
	m.stale = true
	gpu.mipmaps[texture_id] = m
	gpu.stale_mipmaps = true
	return true
}

// Copies the 2D textures that changed into theirs with mipmaps. Called after a
// present: the renderer keeps new pixels to itself until then, and before it a
// copy would be empty.
@(private)
fill_mipmaps :: proc() {
	if !gpu.stale_mipmaps do return
	cmd := SDL.AcquireGPUCommandBuffer(state.gpu)
	if cmd == nil do return // again at the next present
	gpu.stale_mipmaps = false
	for id, &m in gpu.mipmaps {
		if !m.stale do continue
		m.stale = false
		tex := textures[id - 1]
		from := (^SDL.GPUTexture)(SDL.GetPointerProperty(SDL.GetTextureProperties(tex), SDL.PROP_TEXTURE_GPU_TEXTURE_POINTER, nil))
		if from == nil do continue
		fw, fh: f32
		_ = SDL.GetTextureSize(tex, &fw, &fh)
		w, h := u32(fw), u32(fh)
		SDL.BlitGPUTexture(cmd, SDL.GPUBlitInfo{
			source = {texture = from, w = w, h = h}, destination = {texture = m.texture, w = w, h = h},
			load_op = .DONT_CARE, filter = .NEAREST,
		})
		if max(w, h) > 1 do SDL.GenerateMipmapsForGPUTexture(cmd, m.texture)
		m.ready = true
	}
	_ = SDL.SubmitGPUCommandBuffer(cmd)
}

// --- targets ---------------------------------------------------------------------------------------

@(private)
create_target :: proc(w, h: u32, msaa: int, follows: f32, shadow := false) -> int {
	t := Target_Data{w = w, h = h, follows = follows, used = true, shadow = shadow}
	t.samples = sample_count(msaa)
	if !make_target_textures(&t) {
		release_target_textures(&t)
		return 0
	}
	for &x, i in gpu.targets {
		if !x.used {
			x = t
			return i + 1
		}
	}
	append(&gpu.targets, t)
	return len(gpu.targets)
}

@(private)
sample_count :: proc(msaa: int) -> SDL.GPUSampleCount {
	want := SDL.GPUSampleCount._1
	switch {
	case msaa >= 8: want = ._8
	case msaa >= 4: want = ._4
	case msaa >= 2: want = ._2
	}
	// fall back to what the GPU can do for both formats
	for want != ._1 {
		if SDL.GPUTextureSupportsSampleCount(state.gpu, COLOR_FORMAT, want) &&
		   SDL.GPUTextureSupportsSampleCount(state.gpu, gpu.depth_format, want) {
			break
		}
		want = SDL.GPUSampleCount(int(want) - 1)
	}
	return want
}

@(private)
make_target_textures :: proc(t: ^Target_Data) -> bool {
	dev := state.gpu
	t.color = SDL.CreateGPUTexture(dev, SDL.GPUTextureCreateInfo{
		type = .D2, format = COLOR_FORMAT, usage = {.SAMPLER, .COLOR_TARGET},
		width = t.w, height = t.h, layer_count_or_depth = 1, num_levels = 1,
	})
	if t.color == nil do return false
	if t.samples != ._1 {
		t.msaa = SDL.CreateGPUTexture(dev, SDL.GPUTextureCreateInfo{
			type = .D2, format = COLOR_FORMAT, usage = {.COLOR_TARGET},
			width = t.w, height = t.h, layer_count_or_depth = 1, num_levels = 1, sample_count = t.samples,
		})
		if t.msaa == nil do return false
	}
	t.depth = SDL.CreateGPUTexture(dev, SDL.GPUTextureCreateInfo{
		type = .D2, format = gpu.depth_format, usage = {.DEPTH_STENCIL_TARGET, .SAMPLER} if t.shadow else {.DEPTH_STENCIL_TARGET},
		width = t.w, height = t.h, layer_count_or_depth = 1, num_levels = 1, sample_count = t.samples,
	})
	if t.depth == nil do return false

	// The 2D renderer's view of the colour texture, for draw_texture().
	props := SDL.CreateProperties()
	defer SDL.DestroyProperties(props)
	_ = SDL.SetNumberProperty(props, SDL.PROP_TEXTURE_CREATE_FORMAT_NUMBER, i64(SDL.GetPixelFormatFromGPUTextureFormat(COLOR_FORMAT)))
	_ = SDL.SetNumberProperty(props, SDL.PROP_TEXTURE_CREATE_ACCESS_NUMBER, i64(SDL.TextureAccess.STATIC))
	_ = SDL.SetNumberProperty(props, SDL.PROP_TEXTURE_CREATE_WIDTH_NUMBER, i64(t.w))
	_ = SDL.SetNumberProperty(props, SDL.PROP_TEXTURE_CREATE_HEIGHT_NUMBER, i64(t.h))
	_ = SDL.SetPointerProperty(props, SDL.PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER, t.color)
	view := SDL.CreateTextureWithProperties(state.renderer, props)
	if view == nil do return false
	_ = SDL.SetTextureScaleMode(view, .LINEAR)
	if t.texture_id > 0 {
		textures[t.texture_id - 1] = view // same id: handles the script holds stay valid
	} else {
		append(&textures, view)
		t.texture_id = len(textures)
	}
	return true
}

@(private)
release_target_textures :: proc(t: ^Target_Data) {
	dev := state.gpu
	if t.texture_id > 0 && textures[t.texture_id - 1] != nil {
		SDL.DestroyTexture(textures[t.texture_id - 1])
		textures[t.texture_id - 1] = nil
	}
	if t.color != nil do SDL.ReleaseGPUTexture(dev, t.color)
	if t.msaa != nil do SDL.ReleaseGPUTexture(dev, t.msaa)
	if t.depth != nil do SDL.ReleaseGPUTexture(dev, t.depth)
	t.color, t.msaa, t.depth = nil, nil, nil
}

@(private)
resize_target :: proc(id: int, w, h: u32) -> bool {
	t := &gpu.targets[id - 1]
	if t.w == w && t.h == h do return true
	release_target_textures(t)
	t.w, t.h = w, h
	return make_target_textures(t)
}

@(private)
free_target :: proc(t: ^Target_Data) {
	if !t.used do return
	effects_forget(t.texture_id)
	g3d_forget(t.texture_id)
	release_target_textures(t)
	t^ = {}
}

@(private)
target_valid :: proc(vm: ^loki.VM, id: int) -> bool {
	if id < 1 || id > len(gpu.targets) || !gpu.targets[id - 1].used {
		loki.vm_raise(vm, "invalid or freed render target")
		return false
	}
	return true
}

@(private)
target_handle :: proc(vm: ^loki.VM, id: int) -> loki.Value {
	v := new_handle(vm, "gpu.Target", id)
	refresh_target_handle(vm, v, id)
	return v
}

// Keeps the script's Target in step after a resize.
@(private)
refresh_target_handle :: proc(vm: ^loki.VM, v: loki.Value, id: int) {
	t := &gpu.targets[id - 1]
	loki.struct_set(v, "w", loki.int_value(i64(t.w)))
	loki.struct_set(v, "h", loki.int_value(i64(t.h)))
	tex := field(v, "texture")
	if tex.kind != .Struct {
		tex = loki.vm_new_struct(vm, "Texture")
		loki.struct_set(v, "texture", tex) // the target now owns the reference
	}
	loki.struct_set(tex, "id", loki.int_value(i64(t.texture_id)))
	loki.struct_set(tex, "w", loki.int_value(i64(t.w)))
	loki.struct_set(tex, "h", loki.int_value(i64(t.h)))
}

@(private)
window_pixels :: proc(scale: f32 = 1) -> (u32, u32) {
	w, h: i32
	if state.window != nil do _ = SDL.GetWindowSizeInPixels(state.window, &w, &h)
	return u32(max(f32(w) * scale + 0.5, 1)), u32(max(f32(h) * scale + 0.5, 1))
}

// --- passes --------------------------------------------------------------------------------------------

@(private)
begin_pass :: proc(vm: ^loki.VM, id: int, clear: bool, color: SDL.FColor) -> bool {
	if no_gpu(vm) || !target_valid(vm, id) do return false
	if gpu.pass != nil {
		loki.vm_raise(vm, "begin: a pass is already open (call end() first)")
		return false
	}
	t := &gpu.targets[id - 1]
	if t.follows > 0 {
		w, h := window_pixels(t.follows)
		if !resize_target(id, w, h) {
			loki.vm_raise(vm, "begin: %s", string(SDL.GetError()))
			return false
		}
	}
	// Textures the 2D renderer loaded may still be waiting for its next
	// submit; send its work first so they're on the GPU before we sample them.
	_ = SDL.FlushRenderer(state.renderer)

	gpu.cmd = SDL.AcquireGPUCommandBuffer(state.gpu)
	if gpu.cmd == nil {
		loki.vm_raise(vm, "begin: %s", string(SDL.GetError()))
		return false
	}
	load := SDL.GPULoadOp.CLEAR if clear else SDL.GPULoadOp.LOAD
	ct := SDL.GPUColorTargetInfo{clear_color = color, load_op = load}
	if t.msaa != nil {
		ct.texture = t.msaa
		ct.store_op = .RESOLVE_AND_STORE // keep the samples too, for begin_keep
		ct.resolve_texture = t.color
	} else {
		ct.texture = t.color
		ct.store_op = .STORE
	}
	dt := SDL.GPUDepthStencilTargetInfo{
		texture = t.depth, clear_depth = 1, load_op = load, store_op = .STORE,
		stencil_load_op = .DONT_CARE, stencil_store_op = .DONT_CARE,
	}
	gpu.pass = SDL.BeginGPURenderPass(gpu.cmd, &ct, 1, &dt)
	if gpu.pass == nil {
		_ = SDL.CancelGPUCommandBuffer(gpu.cmd)
		gpu.cmd = nil
		loki.vm_raise(vm, "begin: %s", string(SDL.GetError()))
		return false
	}
	gpu.pass_target = id
	return true
}

@(private)
end_pass :: proc() {
	g3d_flush() // sdl:g3d's batched lines
	SDL.EndGPURenderPass(gpu.pass)
	_ = SDL.SubmitGPUCommandBuffer(gpu.cmd)
	gpu.pass = nil
	gpu.cmd = nil
	gpu.pass_target = 0
}

@(private)
in_pass :: proc(vm: ^loki.VM) -> bool {
	if gpu.pass == nil {
		loki.vm_raise(vm, "no render pass: call begin() first")
		return false
	}
	return true
}

@(private)
pass_samples :: proc() -> SDL.GPUSampleCount {
	return gpu.targets[gpu.pass_target - 1].samples
}

@(private)
pass_aspect :: proc() -> f32 {
	t := &gpu.targets[gpu.pass_target - 1]
	return f32(t.w) / f32(max(t.h, 1))
}

@(private)
bind_vertex_buffer :: proc(buf: ^SDL.GPUBuffer) {
	binding := SDL.GPUBufferBinding{buffer = buf}
	SDL.BindGPUVertexBuffers(gpu.pass, 0, &binding, 1)
}

@(private)
bind_fragment_texture :: proc(slot: u32, t: ^SDL.GPUTexture, smooth: bool, clamped := false) {
	sampler := gpu.smooth if smooth else gpu.nearest
	if clamped do sampler = gpu.smooth_clamped if smooth else gpu.nearest_clamped
	b := SDL.GPUTextureSamplerBinding{texture = t, sampler = sampler}
	SDL.BindGPUFragmentSamplers(gpu.pass, slot, &b, 1)
}

@(private)
draw_indexed_native :: proc(vm: ^loki.VM, vv, iv: loki.Value, count, instances: i64) {
	if !in_pass(vm) do return
	vb := buffer_of(vm, vv)
	ib := buffer_of(vm, iv)
	if vb == nil || ib == nil do return
	bind_vertex_buffer(vb.buf)
	ibind := SDL.GPUBufferBinding{buffer = ib.buf}
	SDL.BindGPUIndexBuffer(gpu.pass, ibind, ._32BIT)
	SDL.DrawGPUIndexedPrimitives(gpu.pass, u32(max(count, 0)), u32(max(instances, 1)), 0, 0, 0)
}

// --- handles ---------------------------------------------------------------------------------------------

@(private)
no_gpu :: proc(vm: ^loki.VM) -> bool {
	if state.gpu == nil {
		loki.vm_raise(vm, "no GPU: open the window with window_open_3d()")
		return true
	}
	return false
}

@(private)
shader_of :: proc(vm: ^loki.VM, v: loki.Value) -> ^SDL.GPUShader {
	id := handle_id(v)
	if id < 1 || id > len(gpu.shaders) || gpu.shaders[id - 1] == nil {
		loki.vm_raise(vm, "invalid or freed shader")
		return nil
	}
	return gpu.shaders[id - 1]
}

@(private)
buffer_of :: proc(vm: ^loki.VM, v: loki.Value) -> ^Buffer_Data {
	id := handle_id(v)
	if id < 1 || id > len(gpu.buffers) || gpu.buffers[id - 1].buf == nil {
		loki.vm_raise(vm, "invalid or freed GPU buffer")
		return nil
	}
	return &gpu.buffers[id - 1]
}

// A script Texture as a GPU texture: a target's image, or a texture the 2D
// renderer loaded (with the GPU renderer, every texture is a GPU texture).
@(private)
gpu_texture_of :: proc(vm: ^loki.VM, v: loki.Value) -> ^SDL.GPUTexture {
	id := handle_id(v)
	for t in gpu.targets {
		if t.used && t.texture_id == id {
			if gpu.pass_target > 0 && gpu.targets[gpu.pass_target - 1].color == t.color {
				loki.vm_raise(vm, "a target can't be drawn with its own image")
				return nil
			}
			return t.color
		}
	}
	tex := texture(vm, v)
	if tex == nil do return nil
	if m, ok := gpu.mipmaps[id]; ok && m.ready do return m.texture
	p := SDL.GetPointerProperty(SDL.GetTextureProperties(tex), SDL.PROP_TEXTURE_GPU_TEXTURE_POINTER, nil)
	if p == nil {
		loki.vm_raise(vm, "this texture isn't on the GPU (open the window with window_open_3d())")
		return nil
	}
	return (^SDL.GPUTexture)(p)
}
