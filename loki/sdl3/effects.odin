// sdl:effects - what floats in the air of a sdl:g3d scene (dust, snow, rain,
// sparks) and what is done to a finished picture (bloom, grading, grain).
//
// Particles have no state: shaders/particles.vert works out where each one is
// from its number and the time, so nothing is stored or sent to the GPU but a
// few numbers. Pictures are worked on in passes over the whole target, each
// with a triangle that covers it.
package loki_sdl3

import "base:runtime"
import "core:math"
import loki ".."
import SDL "vendor:sdl3"

EFFECTS_MODULE :: `
// sdl:effects - dust, snow, rain and sparks, and bloom over the finished picture.
// Needs window_open_3d().
//
//     import "sdl:gpu";
//     import "sdl:g3d";
//     import "sdl:effects";
//     effects.Particles air = effects.dust();
//     effects.Post look = effects.Post{ .bloom = 0.8, .vignette = 0.4 };
//
//     g3d.begin(view, cam, 10, 10, 20);
//     ...                                              // what's solid first
//     effects.particles(air, time);
//     g3d.end();
//     draw_texture(effects.apply(look, view, time), 0, 0, window_width(), window_height());
//
// Fields left at 0 mean the default in brackets. All of it runs on the GPU.

import "gpu";

// A box of particles that is always around the camera and has no end: they stay
// where they are when the camera moves, and new ones come in on the other side.
class Particles {
    int   count;            // (500)
    float size;             // of one, from its middle to its edge (0.02)
    float wide, high;       // of the box (20, and as high as wide)
    float vx, vy, vz;       // where they drift to, units a second
    float swirl;            // how far each wanders about its way
    float stretch;          // draws them out along their way, by this many seconds of it: rain
    float twinkle;          // how much their light comes and goes, 0..1
    int   r, g, b, a;       // (white; a: 255)
    bool  light;            // adds to what's behind it, as sparks do; otherwise covers it, as snow does
    int   seed;
}

// Things thrown from one place, all at once: sparks, splashes, smoke.
class Burst {
    float x, y, z;          // where
    float vx, vy, vz;       // which way, units a second
    float spread;           // and how fast to all sides
    float gravity;          // pulls them down, units a second squared: 9.8 on earth, below 0 they rise
    float drag;             // of the air: how much of their speed goes in a second, 0 (none) to 10
    float life;             // seconds until the last has gone (1)
    int   count;            // (100)
    float size;             // (0.03)
    float stretch;          // as above
    int   r, g, b, a;       // (white; a: 255)
    bool  light;
    int   seed;
}

// Particles to begin with: change their fields.
Particles dust(int count = 600)   { return Particles{ .count = count, .size = 0.012, .wide = 12.0, .high = 6.0, .vx = 0.05, .vy = 0.02, .swirl = 0.35, .twinkle = 0.6, .r = 255, .g = 236, .b = 200, .a = 130, .light = true }; }
Particles snow(int count = 3000)  { return Particles{ .count = count, .size = 0.035, .wide = 26.0, .high = 14.0, .vx = 0.4, .vy = -1.3, .vz = 0.2, .swirl = 0.4, .r = 245, .g = 248, .b = 255, .a = 235 }; }
Particles rain(int count = 4000)  { return Particles{ .count = count, .size = 0.009, .wide = 24.0, .high = 14.0, .vx = 1.0, .vy = -15.0, .stretch = 0.045, .r = 170, .g = 190, .b = 215, .a = 120 }; }
Particles embers(int count = 300) { return Particles{ .count = count, .size = 0.03, .wide = 16.0, .high = 9.0, .vx = 0.2, .vy = 0.9, .swirl = 0.7, .twinkle = 0.8, .r = 255, .g = 130, .b = 40, .a = 255, .light = true }; }
Burst     sparks(float x, float y, float z, int seed = 0) {
    return Burst{ .x = x, .y = y, .z = z, .vy = 2.5, .spread = 4.0, .gravity = 9.8, .drag = 0.8, .life = 1.2, .count = 120, .size = 0.025, .stretch = 0.05, .r = 255, .g = 180, .b = 70, .a = 255, .light = true, .seed = seed };
}

// In a g3d pass, after everything solid. time: in seconds, from any start.
extern void particles(Particles p, float time);
extern void burst(Burst b, float age);              // age: seconds since it began. Draws nothing before and after its life

// What to do with a finished picture. Everything left at 0 is off.
class Post {
    float bloom;            // light spreads from what is bright: 1 is a lot
    float threshold;        // of bloom: how bright that has to be, 0..1 (0.7; below 0: everything)
    float spread;           // of bloom: how far it goes, 0..1 (0.6)
    float vignette;         // darker corners, 0..1
    float saturation;       // -1 is grey, 0 as it is, 1 twice as colourful
    float contrast;         // 0 as it is, 1 twice as much
    float aberration;       // red and blue come apart towards the edges, 0..1 and more
    float grain;            // noise of a film, 0..1
    float scanlines;        // lines of an old screen, 0..1
    float wobble;           // waves, as under water, 0..1
    int   r, g, b;          // colours everything (0 0 0: doesn't)
}

// The picture of a target, changed: a texture to draw in its place. The target stays as it
// is, and the texture is the same one every time, so this can be done in every frame.
extern Texture apply(Post p, gpu.Target t, float time = 0.0);
`

@(private) PARTICLES_VERT :: #load("shaders/particles.vert.spv")
@(private) PARTICLES_FRAG :: #load("shaders/particles.frag.spv")
@(private) BLOOM_DOWN_FRAG :: #load("shaders/bloom_down.frag.spv")
@(private) BLOOM_UP_FRAG :: #load("shaders/bloom_up.frag.spv")
@(private) FINISH_FRAG :: #load("shaders/finish.frag.spv")

@(private)
Particles_UBO :: struct {
	view_projection: Mat4,
	eye, right, up, place, drift, box, velocity, burst, color, look: [4]f32,
}

@(private)
Finish_UBO :: struct {
	a, b, tint, size: [4]f32,
}

@(private) BLOOM_LEVELS :: 6

// What apply() makes for one target, kept for the next frame. Targets, by id.
@(private)
Post_Data :: struct {
	out:   int,
	bloom: [BLOOM_LEVELS]int, // each half the size of the one before
}

@(private)
Effects :: struct {
	particle_vert, particle_frag, screen, down, up, finish: ^SDL.GPUShader,
	particles_over, particles_light: int, // gpu.pipelines ids
	bloom_down, bloom_up, finished:  int,
	posts: map[int]Post_Data,             // by the texture_id of the target they're of
}

@(private)
effects: Effects

@(private)
register_effects :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:effects", EFFECTS_MODULE)

	bind_main(vm, "effects.particles", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := a[0]
		if !in_g3d(vm) || p.kind != .Struct || g3d.casting do return {}
		time := loki.as_float(a[1])
		wide := or(field_f(p, "wide"), 20)
		box := Vec3{wide, or(field_f(p, "high"), wide), wide}
		velocity := Vec3{field_f(p, "vx"), field_f(p, "vy"), field_f(p, "vz")}
		u := Particles_UBO{
			box      = {box.x, box.y, box.z, or(field_f(p, "size"), 0.02)},
			velocity = {velocity.x, velocity.y, velocity.z, field_f(p, "stretch")},
			look     = {clamp(field_f(p, "twinkle"), 0, 1), 0, 0, 0},
		}
		u.up.w = field_f(p, "swirl")
		u.place.w = f32(math.mod(time, 3600))
		for i in 0 ..< 3 {
			// in f64 and without whole boxes, so that they don't jitter far away or after hours
			u.place[i] = f32(wrap(f64(g3d.eye[i]) / f64(box[i]), 1))
			u.drift[i] = f32(wrap(f64(velocity[i]) * time / f64(box[i]), 4))
		}
		draw_particles(vm, p, &u, 500)
		return {}
	})
	bind_main(vm, "effects.burst", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		b := a[0]
		if !in_g3d(vm) || b.kind != .Struct || g3d.casting do return {}
		age, life := num(a[1]), or(field_f(b, "life"), 1)
		if age < 0 || age >= life do return {}
		u := Particles_UBO{
			box      = {1, 1, 1, or(field_f(b, "size"), 0.03)},
			place    = {field_f(b, "x"), field_f(b, "y"), field_f(b, "z"), age},
			velocity = {field_f(b, "vx"), field_f(b, "vy"), field_f(b, "vz"), field_f(b, "stretch")},
			burst    = {field_f(b, "spread"), field_f(b, "gravity"), max(field_f(b, "drag"), 0), life},
		}
		u.right.w = 1
		draw_particles(vm, b, &u, 100)
		return {}
	})
	bind_main(vm, "effects.apply", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		id := handle_id(a[1])
		if no_gpu(vm) || !target_valid(vm, id) do return {}
		if a[0].kind != .Struct {
			loki.vm_raise(vm, "effects.apply: the Post is null")
			return {}
		}
		if gpu.pass != nil {
			loki.vm_raise(vm, "effects.apply: a pass is still open (call end() first)")
			return {}
		}
		out := apply_post(a[0], id, num(a[2]))
		if out == 0 {
			loki.vm_raise(vm, "effects.apply: %s", string(SDL.GetError()))
			return {}
		}
		t := &gpu.targets[out - 1]
		v := new_handle(vm, "Texture", t.texture_id)
		loki.struct_set(v, "w", loki.int_value(i64(t.w)))
		loki.struct_set(v, "h", loki.int_value(i64(t.h)))
		return v
	})
}

@(private="file")
or :: proc(v, default: f32) -> f32 { return v if v != 0 else default }

@(private="file")
wrap :: proc(v, size: f64) -> f64 { return v - math.floor(v / size) * size }

@(private="file")
shader_once :: proc(s: ^^SDL.GPUShader, code: []u8, stage: SDL.GPUShaderStage, samplers, uniforms: u32) -> bool {
	if s^ == nil do s^ = make_shader(code, stage, samplers, uniforms)
	return s^ != nil
}

// --- particles ------------------------------------------------------------------------------------

// The count, colour and seed are the same fields in both classes.
@(private="file")
draw_particles :: proc(vm: ^loki.VM, p: loki.Value, u: ^Particles_UBO, default_count: int) {
	if effects.particles_over == 0 {
		if !shader_once(&effects.particle_vert, PARTICLES_VERT, .VERTEX, 0, 1) ||
		   !shader_once(&effects.particle_frag, PARTICLES_FRAG, .FRAGMENT, 0, 0) {
			loki.vm_raise(vm, "effects: built-in shaders: %s", string(SDL.GetError()))
			return
		}
		kind := Pipeline_Kind{vertex = effects.particle_vert, fragment = effects.particle_frag, depth_test = true}
		kind.blend = 1
		effects.particles_over = add_pipeline(kind)
		kind.blend = 2
		effects.particles_light = add_pipeline(kind)
	}
	pipeline := pipeline_variant(effects.particles_light if field_b(p, "light") else effects.particles_over, pass_samples())
	if pipeline == nil {
		loki.vm_raise(vm, "effects: %s", string(SDL.GetError()))
		return
	}
	count := field_i(p, "count")
	if count == 0 do count = default_count
	if count < 0 do return
	color := [4]f32{f32(field_i(p, "r")), f32(field_i(p, "g")), f32(field_i(p, "b")), f32(field_i(p, "a"))}
	if color.rgb == {} do color.rgb = 255
	if color.a == 0 do color.a = 255
	for &c in color do c = clamp(c / 255, 0, 1)

	view := g3d.view
	u.view_projection = g3d.viewproj
	u.eye = {g3d.eye.x, g3d.eye.y, g3d.eye.z, f32(field_i(p, "seed") & 0xffff)}
	u.right.xyz = {view[0, 0], view[0, 1], view[0, 2]}
	u.up.xyz = {view[1, 0], view[1, 1], view[1, 2]}
	u.color = color
	SDL.BindGPUGraphicsPipeline(gpu.pass, pipeline)
	SDL.PushGPUVertexUniformData(gpu.cmd, 0, u, size_of(Particles_UBO))
	SDL.DrawGPUPrimitives(gpu.pass, 6, u32(min(count, 1_000_000)), 0, 0)
	g3d.scene_dirty = true
}

// --- the finished picture --------------------------------------------------------------------------

// The target with the changed picture, or 0.
@(private="file")
apply_post :: proc(p: loki.Value, of: int, time: f32) -> int {
	if effects.finished == 0 {
		if !shader_once(&effects.screen, SCREEN_VERT, .VERTEX, 0, 0) ||
		   !shader_once(&effects.down, BLOOM_DOWN_FRAG, .FRAGMENT, 1, 1) ||
		   !shader_once(&effects.up, BLOOM_UP_FRAG, .FRAGMENT, 1, 1) ||
		   !shader_once(&effects.finish, FINISH_FRAG, .FRAGMENT, 2, 1) {
			return 0
		}
		effects.bloom_down = add_pipeline(Pipeline_Kind{vertex = effects.screen, fragment = effects.down})
		effects.bloom_up = add_pipeline(Pipeline_Kind{vertex = effects.screen, fragment = effects.up, blend = 2})
		effects.finished = add_pipeline(Pipeline_Kind{vertex = effects.screen, fragment = effects.finish})
	}
	w, h := gpu.targets[of - 1].w, gpu.targets[of - 1].h
	key := gpu.targets[of - 1].texture_id
	if effects.posts == nil do effects.posts = make(map[int]Post_Data, runtime.heap_allocator())
	post := effects.posts[key]
	defer effects.posts[key] = post
	if !sized(&post.out, w, h) do return 0

	bloom := max(field_f(p, "bloom"), 0)
	levels := 0
	if bloom > 0 {
		lw, lh := w, h
		for levels < BLOOM_LEVELS && min(lw, lh) >= 4 {
			lw, lh = lw / 2, lh / 2
			if !sized(&post.bloom[levels], lw, lh) do return 0
			levels += 1
		}
	}

	_ = SDL.FlushRenderer(state.renderer) // for a target that the 2D renderer has drawn in
	cmd := SDL.AcquireGPUCommandBuffer(state.gpu)
	if cmd == nil do return 0
	ok := true
	source := gpu.targets[of - 1].color
	if levels > 0 {
		threshold := or(field_f(p, "threshold"), 0.7)
		from, fw, fh := source, w, h
		for i in 0 ..< levels {
			t := &gpu.targets[post.bloom[i] - 1]
			step := [4]f32{1 / f32(fw), 1 / f32(fh), min(threshold, 0.99) if i == 0 else -1, 0}
			ok &&= over_target(cmd, t, effects.bloom_down, {from, nil}, &step, size_of(step), false)
			from, fw, fh = t.color, t.w, t.h
		}
		// back up: each level gets the wider light of the smaller one, as much as spread says
		spread := clamp(or(field_f(p, "spread"), 0.6), 0, 1)
		for i := levels - 2; i >= 0; i -= 1 {
			small := &gpu.targets[post.bloom[i + 1] - 1]
			step := [4]f32{1 / f32(small.w), 1 / f32(small.h), 0, spread}
			ok &&= over_target(cmd, &gpu.targets[post.bloom[i] - 1], effects.bloom_up, {small.color, nil}, &step, size_of(step), true)
		}
	}
	tint := [3]f32{f32(field_i(p, "r")), f32(field_i(p, "g")), f32(field_i(p, "b"))} / 255
	if tint == {} do tint = 1
	u := Finish_UBO{
		a    = {bloom if levels > 0 else 0, field_f(p, "vignette"), max(field_f(p, "saturation"), -1), field_f(p, "contrast")},
		b    = {field_f(p, "aberration"), field_f(p, "grain"), field_f(p, "scanlines"), field_f(p, "wobble")},
		tint = {tint.r, tint.g, tint.b, math.mod(time, 3600)},
		size = {f32(w), f32(h), 0, 0},
	}
	light := gpu.targets[post.bloom[0] - 1].color if levels > 0 else gpu.white
	ok &&= over_target(cmd, &gpu.targets[post.out - 1], effects.finished, {source, light}, &u, size_of(u), false)
	ok &&= SDL.SubmitGPUCommandBuffer(cmd)
	return post.out if ok else 0
}

// A target of this size, made or changed if need be.
@(private="file")
sized :: proc(id: ^int, w, h: u32) -> bool {
	if id^ != 0 do return resize_target(id^, w, h)
	id^ = create_target(w, h, 1, 0)
	return id^ != 0
}

// One pass over all of a target.
@(private="file")
over_target :: proc(cmd: ^SDL.GPUCommandBuffer, t: ^Target_Data, pipeline: int, from: [2]^SDL.GPUTexture, uniforms: rawptr, size: u32, keep: bool) -> bool {
	p := pipeline_variant(pipeline, ._1)
	if p == nil do return false
	ct := SDL.GPUColorTargetInfo{texture = t.color, load_op = .LOAD if keep else .DONT_CARE, store_op = .STORE}
	dt := SDL.GPUDepthStencilTargetInfo{texture = t.depth, load_op = .DONT_CARE, store_op = .DONT_CARE, stencil_load_op = .DONT_CARE, stencil_store_op = .DONT_CARE}
	pass := SDL.BeginGPURenderPass(cmd, &ct, 1, &dt)
	if pass == nil do return false
	SDL.BindGPUGraphicsPipeline(pass, p)
	bindings := [2]SDL.GPUTextureSamplerBinding{{texture = from[0], sampler = gpu.smooth_clamped}, {texture = from[1], sampler = gpu.smooth_clamped}}
	SDL.BindGPUFragmentSamplers(pass, 0, raw_data(bindings[:]), 2 if from[1] != nil else 1)
	SDL.PushGPUFragmentUniformData(cmd, 0, uniforms, size)
	SDL.DrawGPUPrimitives(pass, 3, 1, 0, 0)
	SDL.EndGPURenderPass(pass)
	return true
}

// --- lifetime ---------------------------------------------------------------------------------------

// The target with this image is being freed: its other pictures go too.
@(private)
effects_forget :: proc(texture_id: int) {
	post, ok := effects.posts[texture_id]
	if !ok do return
	delete_key(&effects.posts, texture_id)
	if post.out > 0 do free_target(&gpu.targets[post.out - 1])
	for id in post.bloom do if id > 0 do free_target(&gpu.targets[id - 1])
}

// Called before the GPU objects are released (gpu_on_close). Targets and pipelines go with gpu.*.
@(private)
effects_release :: proc() {
	for s in ([]^SDL.GPUShader{effects.particle_vert, effects.particle_frag, effects.screen, effects.down, effects.up, effects.finish}) {
		if s != nil do SDL.ReleaseGPUShader(state.gpu, s)
	}
	delete(effects.posts)
	effects = {}
}
