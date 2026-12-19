// sdl:g3d - 3D scenes on top of sdl:gpu: meshes, a camera, lights and
// materials, drawn with the built-in shaders in shaders/ (embedded here).
package loki_sdl3

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import loki ".."
import SDL "vendor:sdl3"

G3D_MODULE :: `
// sdl:g3d - 3D without writing shaders. Needs window_open_3d().
//
//     import "sdl:gpu";
//     import "sdl:g3d";
//     gpu.Target view = gpu.window_target(4);
//     g3d.Mesh box = g3d.cube(1);
//     g3d.Camera cam = g3d.Camera{.x = 3, .y = 2, .z = 5};          // looks at 0,0,0
//
//     g3d.begin(view, cam, 20, 24, 32);                              // sky colour
//     g3d.draw(box, g3d.Transform{.y = 0.5, .yaw = t * 45}, g3d.material(220, 120, 60));
//     g3d.grid(10, 10, 80, 80, 90);
//     g3d.end();
//     draw_texture(view.texture, 0, 0, window_width(), window_height());
//     draw_text("HUD on top", 10, 10);                               // 2D as usual
//     present();
//
// Right-handed, y up, units are yours (metres work well). Angles in degrees.
// Struct fields left at 0 mean the defaults below, so Camera{} and
// Transform{} work as they are.

import "gpu";

struct Camera {
    float x, y, z;          // where it is
    float tx, ty, tz;       // what it looks at
    float fov;              // vertical field of view in degrees (0: 60)
    float near, far;        // clip distances (0: 0.1 and 1000)
    bool ortho;             // orthographic instead of perspective
    float size;             // ortho: the height it sees (0: 10)
}

struct Transform {
    float x, y, z;
    float yaw, pitch, roll; // degrees: around y, then x, then z
    float scale;            // 0: 1
    float sx, sy, sz;       // per-axis scale (0: use scale)
}

struct Material {
    int r, g, b, a;         // a: 0 means opaque; below 255 blends (draw those last, far to near)
    Texture texture;        // optional: from load_texture(), or a gpu.Target's .texture
    bool smooth;            // filter the texture (false: crisp pixels)
    bool unlit;             // ignore lights: flat colour
    float specular;         // highlight strength, 0..1
    float shininess;        // highlight size: 8 broad .. 128 tight (0: 32)
    bool wireframe;
}

struct Mesh { int id; int vertices; int triangles; }

struct ModelPart {
    string name;
    Mesh mesh;
    Material material;
}

struct Model {
    ModelPart[] parts;
}

extern Material  material(int r, int g, int b);     // lit, opaque, a little shine
extern Material  textured(Texture t);
extern Transform at(float x, float y, float z);

// meshes, centred on the origin
extern Mesh  cube(float size);
extern Mesh  box(float w, float h, float d);
extern Mesh  plane(float w, float d, float uv_repeat);  // flat on y = 0, facing up
extern Mesh  sphere(float radius, int segments);         // segments around (16..64)
extern Mesh  cylinder(float radius, float height, int segments);
extern Mesh  mesh(float[] vertices, int[] indices);      // 12 floats a vertex:
                                                          //   x y z  nx ny nz  u v  r g b a (0..1)
extern Mesh!  load_obj(string path);                     // Wavefront .obj
extern Mesh!  load_gltf_mesh(string path);               // glTF 2.0 (.gltf/.glb), flattened to one Mesh
extern Model! load_gltf(string path);                    // glTF 2.0 (.gltf/.glb), preserving parts, materials & textures
extern void   draw_model(Model m, Transform t);
extern void   free_model(Model m);
extern void   free_mesh(Mesh m);

// a pass: lights and fog reset to the defaults at every begin
extern void  begin(gpu.Target t, Camera c, int r, int g, int b);   // clears to the colour
extern void  begin_keep(gpu.Target t, Camera c);                     // draws over what's there
extern void  sun(float dx, float dy, float dz, int r, int g, int b, float intensity);  // the direction it shines
extern void  ambient(int r, int g, int b, float intensity);
extern void  point_light(float x, float y, float z, int r, int g, int b, float intensity, float range);  // up to 8
extern void  fog(int r, int g, int b, float start, float end);
extern void  draw(Mesh m, Transform t, Material mat);
extern void  line(float x1, float y1, float z1, float x2, float y2, float z2, int r, int g, int b);
extern void  grid(float size, int cells, int r, int g, int b);   // on the ground, centred
extern void  end();

// where a point lands in the target, in pixels: {x, y}, or {-1, -1} if it's behind the camera
extern float[] project(Camera c, gpu.Target t, float x, float y, float z);

// matrices for your own shaders (sdl:gpu) in a g3d pass: 16 floats, column-major
extern float[] view_projection(Camera c, gpu.Target t);
extern float[] model_matrix(Transform t);
extern float[] mvp(Camera c, gpu.Target t, Transform model);
`

@(private) MESH_VERT :: #load("shaders/mesh.vert.spv")
@(private) MESH_FRAG :: #load("shaders/mesh.frag.spv")

@(private) Mat4 :: matrix[4, 4]f32
@(private) Vec3 :: [3]f32

@(private) FLOATS_PER_VERTEX :: 12

@(private)
Object_UBO :: struct {
	mvp, model, normal: Mat4,
}

// std140: every member is a vec4.
@(private)
Scene_UBO :: struct {
	light_dir, light_color, ambient, camera_pos, fog_color, fog_range: [4]f32,
	point_pos:   [8][4]f32,
	point_color: [8][4]f32,
	counts:      [4]f32,
}

@(private)
Material_UBO :: struct {
	color, params: [4]f32,
}

@(private)
Mesh_Data :: struct {
	vbuf, ibuf: int, // gpu.buffers ids
	indices:    u32,
	used:       bool,
}

@(private)
G3D :: struct {
	ready:              bool,
	vert, frag:         ^SDL.GPUShader,
	solid, alpha, wire, lines: int, // gpu.pipelines ids
	meshes:             [dynamic]Mesh_Data,

	// the pass
	active:             bool,
	view, proj, viewproj: Mat4,
	scene:              Scene_UBO,
	scene_dirty:        bool,
	line_data:          [dynamic]f32,
	line_buffer:        int,        // gpu.buffers id
}

@(private)
g3d: G3D

@(private)
register_g3d :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:g3d", G3D_MODULE)

	loki.vm_bind(vm, "g3d.material", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := loki.vm_new_struct(vm, "g3d.Material")
		loki.struct_set(m, "r", loki.int_value(a[0].i))
		loki.struct_set(m, "g", loki.int_value(a[1].i))
		loki.struct_set(m, "b", loki.int_value(a[2].i))
		loki.struct_set(m, "a", loki.int_value(255))
		loki.struct_set(m, "smooth", loki.bool_value(true))
		loki.struct_set(m, "specular", loki.float_value(0.3))
		loki.struct_set(m, "shininess", loki.float_value(32))
		return m
	})
	loki.vm_bind(vm, "g3d.textured", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := loki.vm_new_struct(vm, "g3d.Material")
		for f in ([]string{"r", "g", "b", "a"}) do loki.struct_set(m, f, loki.int_value(255))
		loki.vm_retain(vm, a[0]) // struct_set takes a reference; the argument is borrowed
		loki.struct_set(m, "texture", a[0])
		loki.struct_set(m, "smooth", loki.bool_value(true))
		loki.struct_set(m, "specular", loki.float_value(0.2))
		loki.struct_set(m, "shininess", loki.float_value(32))
		return m
	})
	loki.vm_bind(vm, "g3d.at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t := loki.vm_new_struct(vm, "g3d.Transform")
		loki.struct_set(t, "x", loki.float_value(loki.as_float(a[0])))
		loki.struct_set(t, "y", loki.float_value(loki.as_float(a[1])))
		loki.struct_set(t, "z", loki.float_value(loki.as_float(a[2])))
		return t
	})

	bind_main(vm, "g3d.cube", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := num(a[0])
		return mesh_handle(vm, make_box(s, s, s))
	})
	bind_main(vm, "g3d.box", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_box(num(a[0]), num(a[1]), num(a[2])))
	})
	bind_main(vm, "g3d.plane", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_plane(num(a[0]), num(a[1]), num(a[2])))
	})
	bind_main(vm, "g3d.sphere", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_sphere(num(a[0]), int(clamp(a[1].i, 4, 256))))
	})
	bind_main(vm, "g3d.cylinder", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return mesh_handle(vm, make_cylinder(num(a[0]), num(a[1]), int(clamp(a[2].i, 3, 256))))
	})
	bind_main(vm, "g3d.mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		b: Builder
		b.verts = make([dynamic]f32, context.temp_allocator)
		b.idx = make([dynamic]u32, context.temp_allocator)
		append(&b.verts, ..floats_of(a[0]))
		append(&b.idx, ..u32s_of(a[1]))
		if len(b.verts) % FLOATS_PER_VERTEX != 0 {
			loki.vm_raise(vm, "g3d.mesh: vertices must have 12 floats each (got %d floats)", len(b.verts))
			return {}
		}
		n := u32(len(b.verts) / FLOATS_PER_VERTEX)
		for i in b.idx {
			if i >= n {
				loki.vm_raise(vm, "g3d.mesh: index %d is past the last vertex (%d)", i, n - 1)
				return {}
			}
		}
		return mesh_handle(vm, b)
	})
	bind_main(vm, "g3d.load_obj", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		size: uint
		data := SDL.LoadFile(cstr(a[0]), &size)
		if data == nil do return load_failed(vm, a[0])
		defer SDL.free(data)
		b, ok := parse_obj(string(([^]u8)(data)[:size]))
		if !ok do return loki.vm_fail(vm, .Invalid, "%s: not a usable .obj model", loki.as_string(a[0]))
		return mesh_handle(vm, b)
	})
	register_gltf(vm)
	bind_main(vm, "g3d.free_mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[0])
		if id >= 1 && id <= len(g3d.meshes) && g3d.meshes[id - 1].used {
			free_mesh(&g3d.meshes[id - 1])
		}
		return {}
	})

	bind_main(vm, "g3d.begin", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sky := SDL.FColor{f32(byte_of(a[2])) / 255, f32(byte_of(a[3])) / 255, f32(byte_of(a[4])) / 255, 1}
		g3d_begin(vm, a[0], a[1], true, sky)
		return {}
	})
	bind_main(vm, "g3d.begin_keep", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		g3d_begin(vm, a[0], a[1], false, {})
		return {}
	})
	bind_main(vm, "g3d.sun", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		d := linalg.normalize0(Vec3{num(a[0]), num(a[1]), num(a[2])})
		g3d.scene.light_dir = {d.x, d.y, d.z, 0}
		g3d.scene.light_color = colour4(a[3], a[4], a[5], num(a[6]))
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.ambient", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.scene.ambient = colour4(a[0], a[1], a[2], num(a[3]))
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.point_light", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		n := int(g3d.scene.counts.x)
		if n >= 8 {
			loki.vm_raise(vm, "g3d.point_light: at most 8 point lights per pass")
			return {}
		}
		g3d.scene.point_pos[n] = {num(a[0]), num(a[1]), num(a[2]), max(num(a[7]), 0.001)}
		g3d.scene.point_color[n] = colour4(a[3], a[4], a[5], num(a[6]))
		g3d.scene.counts.x = f32(n + 1)
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.fog", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		g3d.scene.fog_color = colour4(a[0], a[1], a[2], 1)
		g3d.scene.fog_color.w = 1 // on
		g3d.scene.fog_range = {num(a[3]), num(a[4]), 0, 0}
		g3d.scene_dirty = true
		return {}
	})
	bind_main(vm, "g3d.draw", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		id := handle_id(a[0])
		if id < 1 || id > len(g3d.meshes) || !g3d.meshes[id - 1].used {
			loki.vm_raise(vm, "invalid or freed mesh")
			return {}
		}
		draw_mesh(vm, &g3d.meshes[id - 1], transform_matrix(a[1]), a[2])
		return {}
	})
	bind_main(vm, "g3d.line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		c := colour4(a[6], a[7], a[8], 1)
		add_line({num(a[0]), num(a[1]), num(a[2])}, {num(a[3]), num(a[4]), num(a[5])}, c)
		return {}
	})
	bind_main(vm, "g3d.grid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		size := num(a[0])
		cells := int(clamp(a[1].i, 1, 1000))
		c := colour4(a[2], a[3], a[4], 1)
		half := size / 2
		for i in 0 ..= cells {
			p := -half + size * f32(i) / f32(cells)
			add_line({p, 0, -half}, {p, 0, half}, c)
			add_line({-half, 0, p}, {half, 0, p}, c)
		}
		return {}
	})
	bind_main(vm, "g3d.end", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_g3d(vm) do return {}
		end_pass() // draws the lines (g3d_flush) and submits
		return {}
	})
	bind_main(vm, "g3d.view_projection", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		vp, ok := target_viewproj(vm, a[0], a[1])
		if !ok do return {}
		return matrix_slice(vm, vp)
	})
	loki.vm_bind(vm, "g3d.model_matrix", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return matrix_slice(vm, transform_matrix(a[0]))
	})
	bind_main(vm, "g3d.mvp", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		vp, ok := target_viewproj(vm, a[0], a[1])
		if !ok do return {}
		return matrix_slice(vm, vp * transform_matrix(a[2]))
	})
	bind_main(vm, "g3d.project", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[1])
		if no_gpu(vm) || !target_valid(vm, id) do return {}
		t := &gpu.targets[id - 1]
		w, h := f32(t.w), f32(t.h)
		view, proj, _ := camera_matrices(a[0], w / max(h, 1))
		clip := proj * view * [4]f32{num(a[2]), num(a[3]), num(a[4]), 1}
		if clip.w <= 0 do return new_float_slice(vm, {-1, -1})
		ndc := clip.xy / clip.w
		return new_float_slice(vm, {(ndc.x * 0.5 + 0.5) * w, (0.5 - ndc.y * 0.5) * h})
	})
}

// --- lifetime -----------------------------------------------------------------------------------

// The built-in shaders and pipelines, made the first time they're needed.
@(private)
g3d_ensure :: proc(vm: ^loki.VM) -> bool {
	if g3d.ready do return true
	if no_gpu(vm) do return false
	g3d.vert = make_shader(MESH_VERT, .VERTEX, 0, 1)
	g3d.frag = make_shader(MESH_FRAG, .FRAGMENT, 1, 2)
	if g3d.vert == nil || g3d.frag == nil {
		loki.vm_raise(vm, "g3d: built-in shaders: %s", string(SDL.GetError()))
		return false
	}
	kind := proc(prim: SDL.GPUPrimitiveType, cull: SDL.GPUCullMode, blend: int, depth_write, wire: bool) -> Pipeline_Kind {
		attrs := make([]SDL.GPUVertexElementFormat, 4, runtime.heap_allocator())
		attrs[0], attrs[1], attrs[2], attrs[3] = .FLOAT3, .FLOAT3, .FLOAT2, .FLOAT4
		return Pipeline_Kind{
			vertex = g3d.vert, fragment = g3d.frag, attributes = attrs,
			primitive = prim, cull = cull, depth_test = true, depth_write = depth_write,
			blend = blend, wireframe = wire,
		}
	}
	g3d.solid = add_pipeline(kind(.TRIANGLELIST, .BACK, 0, true, false))
	g3d.alpha = add_pipeline(kind(.TRIANGLELIST, .BACK, 1, false, false))
	g3d.wire  = add_pipeline(kind(.TRIANGLELIST, .NONE, 0, true, true))
	g3d.lines = add_pipeline(kind(.LINELIST, .NONE, 0, true, false))
	g3d.ready = true
	return true
}

// Called before the GPU objects are released (gpu_on_close).
@(private)
g3d_release :: proc() {
	if g3d.vert != nil do SDL.ReleaseGPUShader(state.gpu, g3d.vert)
	if g3d.frag != nil do SDL.ReleaseGPUShader(state.gpu, g3d.frag)
	delete(g3d.meshes)
	delete(g3d.line_data)
	g3d = {} // pipelines and buffers live in gpu.*, released next
}

// --- passes -----------------------------------------------------------------------------------------

@(private)
g3d_begin :: proc(vm: ^loki.VM, target, camera: loki.Value, clear: bool, sky: SDL.FColor) {
	if !g3d_ensure(vm) do return
	if camera.kind != .Struct {
		loki.vm_raise(vm, "g3d.begin: the camera is null")
		return
	}
	id := handle_id(target)
	if !begin_pass(vm, id, clear, sky) do return
	refresh_target_handle(vm, target, id)
	view, proj, eye := camera_matrices(camera, pass_aspect())
	g3d.view, g3d.proj = view, proj
	g3d.viewproj = proj * view
	g3d.scene = Scene_UBO{
		light_dir   = {-0.4, -1, -0.3, 0},
		light_color = {1, 1, 1, 0},
		ambient     = {0.3, 0.3, 0.33, 0},
		camera_pos  = {eye.x, eye.y, eye.z, 1},
	}
	d := linalg.normalize0(g3d.scene.light_dir.xyz)
	g3d.scene.light_dir = {d.x, d.y, d.z, 0}
	g3d.scene_dirty = true
	clear_dynamic_array(&g3d.line_data)
	g3d.active = true
}

@(private)
in_g3d :: proc(vm: ^loki.VM) -> bool {
	if !g3d.active || gpu.pass == nil {
		loki.vm_raise(vm, "no 3D pass: call g3d.begin() first")
		return false
	}
	return true
}

@(private)
push_scene :: proc() {
	if !g3d.scene_dirty do return
	SDL.PushGPUFragmentUniformData(gpu.cmd, 0, &g3d.scene, size_of(Scene_UBO))
	g3d.scene_dirty = false
}

@(private)
draw_mesh :: proc(vm: ^loki.VM, m: ^Mesh_Data, model: Mat4, mat: loki.Value) {
	color := [4]f32{1, 1, 1, 1}
	params := [4]f32{0, 0.3, 32, 0}
	tex := gpu.white
	smooth := true
	wire := false
	if mat.kind == .Struct {
		a := field_i(mat, "a")
		color = {
			f32(clamp(field_i(mat, "r"), 0, 255)) / 255,
			f32(clamp(field_i(mat, "g"), 0, 255)) / 255,
			f32(clamp(field_i(mat, "b"), 0, 255)) / 255,
			f32(clamp(a, 0, 255)) / 255 if a != 0 else 1,
		}
		shininess := field_f(mat, "shininess")
		params = {1 if field_b(mat, "unlit") else 0, field_f(mat, "specular"), shininess if shininess > 0 else 32, 0}
		smooth = field_b(mat, "smooth")
		wire = field_b(mat, "wireframe")
		if t := field(mat, "texture"); t.kind == .Struct {
			tex = gpu_texture_of(vm, t)
			if tex == nil do return
		}
	}
	pipeline := g3d.solid
	if wire {
		pipeline = g3d.wire
	} else if color.a < 1 {
		pipeline = g3d.alpha
	}
	p := pipeline_variant(pipeline, pass_samples())
	if p == nil {
		loki.vm_raise(vm, "g3d: %s", string(SDL.GetError()))
		return
	}
	SDL.BindGPUGraphicsPipeline(gpu.pass, p)

	obj := Object_UBO{mvp = g3d.viewproj * model, model = model, normal = normal_matrix(model)}
	SDL.PushGPUVertexUniformData(gpu.cmd, 0, &obj, size_of(Object_UBO))
	g3d.scene_dirty = true // uniforms are per pipeline bind in some backends: push again
	push_scene()
	mu := Material_UBO{color = color, params = params}
	SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &mu, size_of(Material_UBO))
	bind_fragment_texture(0, tex, smooth)

	bind_vertex_buffer(gpu.buffers[m.vbuf - 1].buf)
	ib := SDL.GPUBufferBinding{buffer = gpu.buffers[m.ibuf - 1].buf}
	SDL.BindGPUIndexBuffer(gpu.pass, ib, ._32BIT)
	SDL.DrawGPUIndexedPrimitives(gpu.pass, m.indices, 1, 0, 0, 0)
}

@(private)
add_line :: proc(a, b: Vec3, c: [4]f32) {
	for p in ([2]Vec3{a, b}) {
		append(&g3d.line_data, p.x, p.y, p.z, 0, 1, 0, 0, 0, c.r, c.g, c.b, c.a)
	}
}

// End of a pass (from end_pass): draws the lines collected since begin.
@(private)
g3d_flush :: proc() {
	if !g3d.active do return
	g3d.active = false
	if len(g3d.line_data) == 0 do return
	bytes := u32(len(g3d.line_data) * 4)
	if g3d.line_buffer == 0 {
		g3d.line_buffer = create_buffer({.VERTEX}, raw_data(g3d.line_data), bytes)
	} else {
		update_buffer(&gpu.buffers[g3d.line_buffer - 1], raw_data(g3d.line_data), bytes)
	}
	buf := gpu.buffers[g3d.line_buffer - 1].buf
	p := pipeline_variant(g3d.lines, pass_samples())
	if buf == nil || p == nil do return
	SDL.BindGPUGraphicsPipeline(gpu.pass, p)
	identity := Mat4(1)
	obj := Object_UBO{mvp = g3d.viewproj, model = identity, normal = identity}
	SDL.PushGPUVertexUniformData(gpu.cmd, 0, &obj, size_of(Object_UBO))
	g3d.scene_dirty = true
	push_scene()
	mu := Material_UBO{color = {1, 1, 1, 1}, params = {1, 0, 32, 0}} // unlit: vertex colour
	SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &mu, size_of(Material_UBO))
	bind_fragment_texture(0, gpu.white, false)
	bind_vertex_buffer(buf)
	SDL.DrawGPUPrimitives(gpu.pass, u32(len(g3d.line_data) / FLOATS_PER_VERTEX), 1, 0, 0)
}

// --- matrices ----------------------------------------------------------------------------------------
//
// Right-handed, y up, camera looking down -z. Clip-space depth is 0..1, as
// SDL_GPU uses on every backend. Matrices are column-major, as GLSL expects.

@(private)
camera_matrices :: proc(cam: loki.Value, aspect: f32) -> (view, proj: Mat4, eye: Vec3) {
	eye = {field_f(cam, "x"), field_f(cam, "y"), field_f(cam, "z")}
	target := Vec3{field_f(cam, "tx"), field_f(cam, "ty"), field_f(cam, "tz")}
	if eye == target do eye.z += 1
	view = look_at(eye, target)
	near := field_f(cam, "near")
	far := field_f(cam, "far")
	if near <= 0 do near = 0.1
	if far <= near do far = max(1000, near * 10)
	if field_b(cam, "ortho") {
		size := field_f(cam, "size")
		if size <= 0 do size = 10
		proj = orthographic(size, aspect, near, far)
	} else {
		fov := field_f(cam, "fov")
		if fov <= 0 do fov = 60
		proj = perspective(math.to_radians(clamp(fov, 1, 179)), aspect, near, far)
	}
	return
}

@(private)
look_at :: proc(eye, target: Vec3) -> Mat4 {
	f := linalg.normalize(target - eye)
	up := Vec3{0, 1, 0}
	if abs(linalg.dot(f, up)) > 0.999 do up = {0, 0, -1} // looking straight up or down
	s := linalg.normalize(linalg.cross(f, up))
	u := linalg.cross(s, f)
	return Mat4{
		 s.x,  s.y,  s.z, -linalg.dot(s, eye),
		 u.x,  u.y,  u.z, -linalg.dot(u, eye),
		-f.x, -f.y, -f.z,  linalg.dot(f, eye),
		   0,    0,    0,  1,
	}
}

@(private)
perspective :: proc(fovy, aspect, near, far: f32) -> Mat4 {
	f := 1 / math.tan(fovy / 2)
	return Mat4{
		f / aspect, 0, 0,                    0,
		0,          f, 0,                    0,
		0,          0, far / (near - far),   near * far / (near - far),
		0,          0, -1,                   0,
	}
}

@(private)
orthographic :: proc(height, aspect, near, far: f32) -> Mat4 {
	w := height * aspect
	return Mat4{
		2 / w, 0,          0,                 0,
		0,     2 / height, 0,                 0,
		0,     0,          1 / (near - far),  near / (near - far),
		0,     0,          0,                 1,
	}
}

@(private)
rotation :: proc(yaw, pitch, roll: f32) -> Mat4 {
	cy, sy := math.cos(yaw), math.sin(yaw)
	cp, sp := math.cos(pitch), math.sin(pitch)
	cr, sr := math.cos(roll), math.sin(roll)
	ry := Mat4{cy, 0, sy, 0,  0, 1, 0, 0,  -sy, 0, cy, 0,  0, 0, 0, 1}
	rx := Mat4{1, 0, 0, 0,  0, cp, -sp, 0,  0, sp, cp, 0,  0, 0, 0, 1}
	rz := Mat4{cr, -sr, 0, 0,  sr, cr, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1}
	return ry * rx * rz
}

// Translation * rotation * scale; null means identity.
@(private)
transform_matrix :: proc(t: loki.Value) -> Mat4 {
	if t.kind != .Struct do return Mat4(1)
	s := field_f(t, "scale")
	if s == 0 do s = 1
	scale := Vec3{field_f(t, "sx"), field_f(t, "sy"), field_f(t, "sz")}
	for &c in scale {
		if c == 0 do c = s
	}
	r := rotation(math.to_radians(field_f(t, "yaw")), math.to_radians(field_f(t, "pitch")), math.to_radians(field_f(t, "roll")))
	m := r * Mat4{scale.x, 0, 0, 0,  0, scale.y, 0, 0,  0, 0, scale.z, 0,  0, 0, 0, 1}
	m[0, 3] = field_f(t, "x")
	m[1, 3] = field_f(t, "y")
	m[2, 3] = field_f(t, "z")
	return m
}

// The inverse-transpose of the upper 3x3, for normals under any scale.
@(private)
normal_matrix :: proc(m: Mat4) -> Mat4 {
	a := matrix[3, 3]f32{
		m[0, 0], m[0, 1], m[0, 2],
		m[1, 0], m[1, 1], m[1, 2],
		m[2, 0], m[2, 1], m[2, 2],
	}
	det := linalg.determinant(a)
	if abs(det) < 1e-12 do return Mat4(1)
	n := linalg.transpose(linalg.inverse(a))
	return Mat4{
		n[0, 0], n[0, 1], n[0, 2], 0,
		n[1, 0], n[1, 1], n[1, 2], 0,
		n[2, 0], n[2, 1], n[2, 2], 0,
		0,       0,       0,       1,
	}
}

@(private)
target_viewproj :: proc(vm: ^loki.VM, cam, target: loki.Value) -> (Mat4, bool) {
	id := handle_id(target)
	if no_gpu(vm) || !target_valid(vm, id) do return {}, false
	if cam.kind != .Struct {
		loki.vm_raise(vm, "the camera is null")
		return {}, false
	}
	t := &gpu.targets[id - 1]
	view, proj, _ := camera_matrices(cam, f32(t.w) / f32(max(t.h, 1)))
	return proj * view, true
}

// 16 floats, column by column (GLSL's mat4 layout).
@(private)
matrix_slice :: proc(vm: ^loki.VM, m: Mat4) -> loki.Value {
	out: [16]f32
	for col in 0 ..< 4 {
		for row in 0 ..< 4 do out[col * 4 + row] = m[row, col]
	}
	return new_float_slice(vm, out[:])
}

@(private)
colour4 :: proc(r, g, b: loki.Value, intensity: f32) -> [4]f32 {
	k := max(intensity, 0) / 255
	return {f32(byte_of(r)) * k, f32(byte_of(g)) * k, f32(byte_of(b)) * k, intensity}
}

// --- meshes ------------------------------------------------------------------------------------------

@(private)
Builder :: struct {
	verts: [dynamic]f32,
	idx:   [dynamic]u32,
}

@(private)
builder :: proc() -> Builder {
	return {make([dynamic]f32, context.temp_allocator), make([dynamic]u32, context.temp_allocator)}
}

@(private)
vertex :: proc(b: ^Builder, p, n: Vec3, u, v: f32, col := [4]f32{1, 1, 1, 1}) -> u32 {
	append(&b.verts, p.x, p.y, p.z, n.x, n.y, n.z, u, v, col.x, col.y, col.z, col.w)
	return u32(len(b.verts) / FLOATS_PER_VERTEX - 1)
}

@(private)
position :: proc(b: ^Builder, i: u32) -> Vec3 {
	o := int(i) * FLOATS_PER_VERTEX
	return {b.verts[o], b.verts[o + 1], b.verts[o + 2]}
}

// A triangle, wound counter-clockwise as seen from the side `outward`
// points to, whatever order the corners come in.
@(private)
triangle :: proc(b: ^Builder, i0, i1, i2: u32, outward: Vec3) {
	p0, p1, p2 := position(b, i0), position(b, i1), position(b, i2)
	if linalg.dot(linalg.cross(p1 - p0, p2 - p0), outward) < 0 {
		append(&b.idx, i0, i2, i1)
	} else {
		append(&b.idx, i0, i1, i2)
	}
}

// A flat quad from four corners in order around its edge.
@(private)
quad :: proc(b: ^Builder, c: [4]Vec3, n: Vec3, uv := [4][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}}) {
	i: [4]u32
	for k in 0 ..< 4 do i[k] = vertex(b, c[k], n, uv[k].x, uv[k].y)
	triangle(b, i[0], i[1], i[2], n)
	triangle(b, i[0], i[2], i[3], n)
}

@(private)
make_box :: proc(w, h, d: f32) -> Builder {
	b := builder()
	x, y, z := w / 2, h / 2, d / 2
	quad(&b, {{-x, -y, z}, {x, -y, z}, {x, y, z}, {-x, y, z}}, {0, 0, 1})       // front
	quad(&b, {{x, -y, -z}, {-x, -y, -z}, {-x, y, -z}, {x, y, -z}}, {0, 0, -1})   // back
	quad(&b, {{x, -y, z}, {x, -y, -z}, {x, y, -z}, {x, y, z}}, {1, 0, 0})        // right
	quad(&b, {{-x, -y, -z}, {-x, -y, z}, {-x, y, z}, {-x, y, -z}}, {-1, 0, 0})   // left
	quad(&b, {{-x, y, z}, {x, y, z}, {x, y, -z}, {-x, y, -z}}, {0, 1, 0})        // top
	quad(&b, {{-x, -y, -z}, {x, -y, -z}, {x, -y, z}, {-x, -y, z}}, {0, -1, 0})   // bottom
	return b
}

@(private)
make_plane :: proc(w, d, uv_repeat: f32) -> Builder {
	b := builder()
	x, z := w / 2, d / 2
	r := uv_repeat if uv_repeat > 0 else 1
	quad(&b, {{-x, 0, z}, {x, 0, z}, {x, 0, -z}, {-x, 0, -z}}, {0, 1, 0}, {{0, r}, {r, r}, {r, 0}, {0, 0}})
	return b
}

@(private)
make_sphere :: proc(radius: f32, segments: int) -> Builder {
	b := builder()
	rings := max(segments / 2, 2)
	for ring in 0 ..= rings {
		v := f32(ring) / f32(rings)
		phi := v * math.PI
		for seg in 0 ..= segments {
			u := f32(seg) / f32(segments)
			theta := u * 2 * math.PI
			n := Vec3{math.sin(phi) * math.cos(theta), math.cos(phi), math.sin(phi) * math.sin(theta)}
			_ = vertex(&b, n * radius, n, u, v)
		}
	}
	row := u32(segments + 1)
	for ring in 0 ..< rings {
		for seg in 0 ..< segments {
			a := u32(ring) * row + u32(seg)
			c := a + row
			mid := linalg.normalize0(position(&b, a) + position(&b, c + 1))
			if ring != 0 do triangle(&b, a, a + 1, c + 1, mid)           // no slivers at the poles
			if ring != rings - 1 do triangle(&b, a, c + 1, c, mid)
		}
	}
	return b
}

@(private)
make_cylinder :: proc(radius, height: f32, segments: int) -> Builder {
	b := builder()
	h := height / 2
	for seg in 0 ..< segments {
		t0 := f32(seg) / f32(segments) * 2 * math.PI
		t1 := f32(seg + 1) / f32(segments) * 2 * math.PI
		d0 := Vec3{math.cos(t0), 0, math.sin(t0)}
		d1 := Vec3{math.cos(t1), 0, math.sin(t1)}
		u0, u1 := f32(seg) / f32(segments), f32(seg + 1) / f32(segments)
		// side: smooth normals
		i0 := vertex(&b, d0 * radius + Vec3{0, -h, 0}, d0, u0, 1)
		i1 := vertex(&b, d1 * radius + Vec3{0, -h, 0}, d1, u1, 1)
		i2 := vertex(&b, d1 * radius + Vec3{0, h, 0}, d1, u1, 0)
		i3 := vertex(&b, d0 * radius + Vec3{0, h, 0}, d0, u0, 0)
		out := linalg.normalize0(d0 + d1)
		triangle(&b, i0, i1, i2, out)
		triangle(&b, i0, i2, i3, out)
		// caps
		for side in ([2]f32{1, -1}) {
			n := Vec3{0, side, 0}
			c := vertex(&b, {0, h * side, 0}, n, 0.5, 0.5)
			e0 := vertex(&b, d0 * radius + Vec3{0, h * side, 0}, n, 0.5 + d0.x / 2, 0.5 + d0.z / 2)
			e1 := vertex(&b, d1 * radius + Vec3{0, h * side, 0}, n, 0.5 + d1.x / 2, 0.5 + d1.z / 2)
			triangle(&b, c, e0, e1, n)
		}
	}
	return b
}

// Wavefront OBJ: v, vt, vn and f (polygons as fans; negative indices
// count from the end). Faces without normals get flat ones.
@(private)
parse_obj :: proc(text: string) -> (Builder, bool) {
	b := builder()
	ps := make([dynamic]Vec3, context.temp_allocator)
	ts := make([dynamic][2]f32, context.temp_allocator)
	ns := make([dynamic]Vec3, context.temp_allocator)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		l := strings.trim_space(line)
		fields := strings.fields(l, context.temp_allocator)
		if len(fields) == 0 do continue
		switch fields[0] {
		case "v":
			if len(fields) < 4 do return b, false
			append(&ps, Vec3{pf(fields[1]), pf(fields[2]), pf(fields[3])})
		case "vt":
			if len(fields) < 3 do return b, false
			append(&ts, [2]f32{pf(fields[1]), 1 - pf(fields[2])}) // OBJ's v goes up
		case "vn":
			if len(fields) < 4 do return b, false
			append(&ns, Vec3{pf(fields[1]), pf(fields[2]), pf(fields[3])})
		case "f":
			corners := make([dynamic]u32, context.temp_allocator)
			flat := false
			for corner in fields[1:] {
				parts := strings.split(corner, "/", context.temp_allocator)
				pi, ok := obj_index(parts[0], len(ps))
				if !ok do return b, false
				uv := [2]f32{0, 0}
				if len(parts) > 1 && parts[1] != "" {
					if ti, tok := obj_index(parts[1], len(ts)); tok do uv = ts[ti]
				}
				n := Vec3{0, 0, 0}
				if len(parts) > 2 && parts[2] != "" {
					if ni, nok := obj_index(parts[2], len(ns)); nok do n = ns[ni]
				} else {
					flat = true
				}
				append(&corners, vertex(&b, ps[pi], n, uv.x, uv.y))
			}
			if len(corners) < 3 do continue
			if flat {
				p0, p1, p2 := position(&b, corners[0]), position(&b, corners[1]), position(&b, corners[2])
				fnorm := linalg.normalize0(linalg.cross(p1 - p0, p2 - p0))
				for ci in corners {
					o := int(ci) * FLOATS_PER_VERTEX
					b.verts[o + 3], b.verts[o + 4], b.verts[o + 5] = fnorm.x, fnorm.y, fnorm.z
				}
			}
			for k in 1 ..< len(corners) - 1 do append(&b.idx, corners[0], corners[k], corners[k + 1])
		}
	}
	return b, len(b.idx) > 0
}

@(private)
pf :: proc(s: string) -> f32 {
	v, _ := strconv.parse_f32(s)
	return v
}

@(private)
obj_index :: proc(s: string, count: int) -> (int, bool) {
	i, ok := strconv.parse_int(s)
	if !ok do return 0, false
	if i < 0 do i = count + i + 1
	if i < 1 || i > count do return 0, false
	return i - 1, true
}

@(private)
mesh_handle :: proc(vm: ^loki.VM, b: Builder) -> loki.Value {
	if no_gpu(vm) do return {}
	if len(b.idx) == 0 {
		loki.vm_raise(vm, "g3d: the mesh has no triangles")
		return {}
	}
	m := Mesh_Data{used = true, indices = u32(len(b.idx))}
	m.vbuf = create_buffer({.VERTEX}, raw_data(b.verts), u32(len(b.verts) * 4))
	m.ibuf = create_buffer({.INDEX}, raw_data(b.idx), u32(len(b.idx) * 4))
	id := 0
	for x, i in g3d.meshes {
		if !x.used {
			g3d.meshes[i] = m
			id = i + 1
			break
		}
	}
	if id == 0 {
		append(&g3d.meshes, m)
		id = len(g3d.meshes)
	}
	v := new_handle(vm, "g3d.Mesh", id)
	loki.struct_set(v, "vertices", loki.int_value(i64(len(b.verts) / FLOATS_PER_VERTEX)))
	loki.struct_set(v, "triangles", loki.int_value(i64(len(b.idx) / 3)))
	return v
}

@(private)
free_mesh :: proc(m: ^Mesh_Data) {
	if m.vbuf > 0 do free_buffer(&gpu.buffers[m.vbuf - 1])
	if m.ibuf > 0 do free_buffer(&gpu.buffers[m.ibuf - 1])
	m^ = {}
}
