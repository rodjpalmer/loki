// 2D vector primitives, clip rects, offscreen canvas textures, text-to-texture,
// and batched 2D GPU overlay drawing for loki/sdl3 (used by loki:ui_sdl and
// any script that wants rounded shapes, gradients, clipping, or GPU HUDs).
package loki_sdl3

import "base:runtime"
import "core:c"
import "core:math"
import loki ".."
import SDL "vendor:sdl3"
import TTF "vendor:sdl3/ttf"

// ---------------------------------------------------------------------------
// 2D SDL_Renderer primitives (added to global prelude in core.odin)
// ---------------------------------------------------------------------------

@(private)
register_core_ui2d :: proc(vm: ^loki.VM) {
	bind_main(vm, "set_clip_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			rect := SDL.Rect{
				x = c.int(math.floor(num(a[0]))),
				y = c.int(math.floor(num(a[1]))),
				w = c.int(math.ceil(max(num(a[2]), 0))),
				h = c.int(math.ceil(max(num(a[3]), 0))),
			}
			_ = SDL.SetRenderClipRect(r, &rect)
		}
		return {}
	})
	bind_main(vm, "clear_clip_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			_ = SDL.SetRenderClipRect(r, nil)
		}
		return {}
	})
	bind_main(vm, "fill_rounded_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			sdl_fill_rounded_rect(r, num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), current_fcolor(r))
		}
		return {}
	})
	bind_main(vm, "draw_rounded_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			sdl_stroke_rounded_rect(r, num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), max(num(a[5]), 1), current_fcolor(r))
		}
		return {}
	})
	bind_main(vm, "fill_circle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			sdl_fill_circle(r, num(a[0]), num(a[1]), num(a[2]), current_fcolor(r))
		}
		return {}
	})
	bind_main(vm, "draw_circle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			sdl_stroke_circle(r, num(a[0]), num(a[1]), num(a[2]), max(num(a[3]), 1), current_fcolor(r))
		}
		return {}
	})
	bind_main(vm, "fill_triangle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			col := current_fcolor(r)
			verts := [3]SDL.Vertex{
				{position = {num(a[0]), num(a[1])}, color = col},
				{position = {num(a[2]), num(a[3])}, color = col},
				{position = {num(a[4]), num(a[5])}, color = col},
			}
			_ = SDL.RenderGeometry(r, nil, &verts[0], 3, nil, 0)
		}
		return {}
	})
	bind_main(vm, "fill_gradient_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if r := renderer_or_raise(vm); r != nil {
			x, y, w, h := num(a[0]), num(a[1]), num(a[2]), num(a[3])
			if w <= 0 || h <= 0 do return {}
			c1 := SDL.FColor{f32(byte_of(a[4])) / 255, f32(byte_of(a[5])) / 255, f32(byte_of(a[6])) / 255, f32(byte_of(a[7])) / 255}
			c2 := SDL.FColor{f32(byte_of(a[8])) / 255, f32(byte_of(a[9])) / 255, f32(byte_of(a[10])) / 255, f32(byte_of(a[11])) / 255}
			horiz := a[12].b
			tl := c1
			tr := c2 if horiz else c1
			bl := c1 if horiz else c2
			br := c2
			verts := [4]SDL.Vertex{
				{position = {x, y}, color = tl},
				{position = {x + w, y}, color = tr},
				{position = {x + w, y + h}, color = br},
				{position = {x, y + h}, color = bl},
			}
			idx := [6]c.int{0, 1, 2, 0, 2, 3}
			_ = SDL.RenderGeometry(r, nil, &verts[0], 4, &idx[0], 6)
		}
		return {}
	})
	bind_main(vm, "create_canvas", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		if r == nil do return {}
		w := c.int(max(a[0].i, 1))
		h := c.int(max(a[1].i, 1))
		t := SDL.CreateTexture(r, .RGBA32, .TARGET, w, h)
		if t == nil do return sdl_failed(vm, "create_canvas")
		_ = SDL.SetTextureBlendMode(t, SDL.BLENDMODE_BLEND)
		_ = SDL.SetTextureScaleMode(t, .LINEAR)
		return texture_handle(vm, t)
	})
	bind_main(vm, "set_target", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		if r == nil do return {}
		if a[0].kind != .Struct || handle_id(a[0]) == 0 {
			_ = SDL.SetRenderTarget(r, nil)
			return {}
		}
		t := texture(vm, a[0])
		if t == nil do return {}
		_ = SDL.SetRenderTarget(r, t)
		return {}
	})
	bind_main(vm, "render_text_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := renderer_or_raise(vm)
		if r == nil do return {}
		s := loki.as_string(a[1])
		if len(s) == 0 {
			surf := SDL.CreateSurface(1, 1, .RGBA32)
			if surf == nil do return sdl_failed(vm, "render_text_texture")
			defer SDL.DestroySurface(surf)
			t := SDL.CreateTextureFromSurface(r, surf)
			if t == nil do return sdl_failed(vm, "render_text_texture")
			_ = SDL.SetTextureBlendMode(t, SDL.BLENDMODE_BLEND)
			return texture_handle(vm, t)
		}
		if a[0].kind == .Struct && handle_id(a[0]) != 0 {
			f := font(vm, a[0])
			if f == nil do return {}
			surf := TTF.RenderText_Blended(f, raw_data(s), c.size_t(len(s)), SDL.Color{255, 255, 255, 255})
			if surf == nil do return sdl_failed(vm, "render_text_texture")
			defer SDL.DestroySurface(surf)
			t := SDL.CreateTextureFromSurface(r, surf)
			if t == nil do return sdl_failed(vm, "render_text_texture")
			_ = SDL.SetTextureBlendMode(t, SDL.BLENDMODE_BLEND)
			_ = SDL.SetTextureScaleMode(t, .LINEAR)
			return texture_handle(vm, t)
		}
		// Fallback: crisp embedded 8x8 ASCII bitmap font rendered to white RGBA32 surface.
		surf := render_builtin_8x8_surface(s)
		if surf == nil do return sdl_failed(vm, "render_text_texture")
		defer SDL.DestroySurface(surf)
		t := SDL.CreateTextureFromSurface(r, surf)
		if t == nil do return sdl_failed(vm, "render_text_texture")
		_ = SDL.SetTextureBlendMode(t, SDL.BLENDMODE_BLEND)
		_ = SDL.SetTextureScaleMode(t, .NEAREST)
		return texture_handle(vm, t)
	})
}

@(private)
current_fcolor :: proc(r: ^SDL.Renderer) -> SDL.FColor {
	cr, cg, cb, ca: u8
	_ = SDL.GetRenderDrawColor(r, &cr, &cg, &cb, &ca)
	return SDL.FColor{f32(cr) / 255, f32(cg) / 255, f32(cb) / 255, f32(ca) / 255}
}

// Generates a counter-clockwise perimeter of a rounded rectangle into temp memory.
@(private)
rounded_rect_perimeter :: proc(x, y, w, h, radius: f32) -> [dynamic][2]f32 {
	pts := make([dynamic][2]f32, 0, 36, context.temp_allocator)
	r := clamp(radius, 0, min(w, h) * 0.5)
	if r < 0.5 {
		append(&pts, [2]f32{x, y}, [2]f32{x + w, y}, [2]f32{x + w, y + h}, [2]f32{x, y + h})
		return pts
	}
	segs := clamp(int(math.ceil(r * 0.75)), 3, 12)
	// Four corners: top-left, top-right, bottom-right, bottom-left (clockwise in y-down)
	corners := [4][3]f32{
		{x + r,     y + r,     math.PI},           // top-left: pi -> 1.5*pi
		{x + w - r, y + r,     1.5 * math.PI},     // top-right: 1.5*pi -> 2*pi
		{x + w - r, y + h - r, 0},                 // bottom-right: 0 -> 0.5*pi
		{x + r,     y + h - r, 0.5 * math.PI},     // bottom-left: 0.5*pi -> pi
	}
	for c_info in corners {
		cx, cy, a0 := c_info[0], c_info[1], c_info[2]
		for i := 0; i <= segs; i += 1 {
			a := a0 + (f32(i) / f32(segs)) * (0.5 * math.PI)
			append(&pts, [2]f32{cx + math.cos(a) * r, cy + math.sin(a) * r})
		}
	}
	return pts
}

@(private)
sdl_fill_rounded_rect :: proc(r: ^SDL.Renderer, x, y, w, h, radius: f32, col: SDL.FColor) {
	if w <= 0 || h <= 0 do return
	if radius < 0.5 {
		rect := SDL.FRect{x, y, w, h}
		_ = SDL.RenderFillRect(r, &rect)
		return
	}
	pts := rounded_rect_perimeter(x, y, w, h, radius)
	n := len(pts)
	if n < 3 do return
	verts := make([dynamic]SDL.Vertex, 0, n + 1, context.temp_allocator)
	append(&verts, SDL.Vertex{position = {x + w * 0.5, y + h * 0.5}, color = col})
	for p in pts do append(&verts, SDL.Vertex{position = {p.x, p.y}, color = col})
	idx := make([dynamic]c.int, 0, n * 3, context.temp_allocator)
	for i := 0; i < n; i += 1 {
		next := (i + 1) % n
		append(&idx, 0, c.int(i + 1), c.int(next + 1))
	}
	_ = SDL.RenderGeometry(r, nil, raw_data(verts), c.int(len(verts)), raw_data(idx), c.int(len(idx)))
}

@(private)
sdl_stroke_rounded_rect :: proc(r: ^SDL.Renderer, x, y, w, h, radius, thick: f32, col: SDL.FColor) {
	if w <= 0 || h <= 0 || thick <= 0 do return
	t := min(thick, min(w, h) * 0.5)
	outer := rounded_rect_perimeter(x, y, w, h, radius)
	inner := rounded_rect_perimeter(x + t, y + t, max(w - 2 * t, 0), max(h - 2 * t, 0), max(radius - t, 0))
	if len(outer) != len(inner) {
		// Fall back to identical segment count using outer normals
		inner = make([dynamic][2]f32, len(outer), context.temp_allocator)
		cx, cy := x + w * 0.5, y + h * 0.5
		for p, i in outer {
			dx, dy := cx - p.x, cy - p.y
			d := math.sqrt(dx * dx + dy * dy)
			if d > 0.001 {
				inner[i] = {p.x + dx / d * t, p.y + dy / d * t}
			} else {
				inner[i] = p
			}
		}
	}
	n := len(outer)
	if n < 3 do return
	verts := make([dynamic]SDL.Vertex, 0, n * 2, context.temp_allocator)
	for i := 0; i < n; i += 1 {
		append(&verts, SDL.Vertex{position = {outer[i].x, outer[i].y}, color = col})
		append(&verts, SDL.Vertex{position = {inner[i].x, inner[i].y}, color = col})
	}
	idx := make([dynamic]c.int, 0, n * 6, context.temp_allocator)
	for i := 0; i < n; i += 1 {
		j := (i + 1) % n
		o0, i0 := c.int(i * 2), c.int(i * 2 + 1)
		o1, i1 := c.int(j * 2), c.int(j * 2 + 1)
		append(&idx, o0, o1, i1, o0, i1, i0)
	}
	_ = SDL.RenderGeometry(r, nil, raw_data(verts), c.int(len(verts)), raw_data(idx), c.int(len(idx)))
}

@(private)
sdl_fill_circle :: proc(r: ^SDL.Renderer, cx, cy, rad: f32, col: SDL.FColor) {
	if rad <= 0 do return
	segs := clamp(int(math.ceil(rad * 1.5)), 12, 48)
	verts := make([dynamic]SDL.Vertex, 0, segs + 1, context.temp_allocator)
	append(&verts, SDL.Vertex{position = {cx, cy}, color = col})
	for i := 0; i < segs; i += 1 {
		a := (f32(i) / f32(segs)) * math.TAU
		append(&verts, SDL.Vertex{position = {cx + math.cos(a) * rad, cy + math.sin(a) * rad}, color = col})
	}
	idx := make([dynamic]c.int, 0, segs * 3, context.temp_allocator)
	for i := 0; i < segs; i += 1 {
		j := (i + 1) % segs
		append(&idx, 0, c.int(i + 1), c.int(j + 1))
	}
	_ = SDL.RenderGeometry(r, nil, raw_data(verts), c.int(len(verts)), raw_data(idx), c.int(len(idx)))
}

@(private)
sdl_stroke_circle :: proc(r: ^SDL.Renderer, cx, cy, rad, thick: f32, col: SDL.FColor) {
	if rad <= 0 || thick <= 0 do return
	r_in := max(rad - thick, 0)
	segs := clamp(int(math.ceil(rad * 1.5)), 12, 48)
	verts := make([dynamic]SDL.Vertex, 0, segs * 2, context.temp_allocator)
	for i := 0; i < segs; i += 1 {
		a := (f32(i) / f32(segs)) * math.TAU
		ca, sa := math.cos(a), math.sin(a)
		append(&verts, SDL.Vertex{position = {cx + ca * rad, cy + sa * rad}, color = col})
		append(&verts, SDL.Vertex{position = {cx + ca * r_in, cy + sa * r_in}, color = col})
	}
	idx := make([dynamic]c.int, 0, segs * 6, context.temp_allocator)
	for i := 0; i < segs; i += 1 {
		j := (i + 1) % segs
		o0, i0 := c.int(i * 2), c.int(i * 2 + 1)
		o1, i1 := c.int(j * 2), c.int(j * 2 + 1)
		append(&idx, o0, o1, i1, o0, i1, i0)
	}
	_ = SDL.RenderGeometry(r, nil, raw_data(verts), c.int(len(verts)), raw_data(idx), c.int(len(idx)))
}

// ---------------------------------------------------------------------------
// Batched 2D GPU overlay inside sdl:gpu (reuses MESH_VERT + MESH_FRAG)
// ---------------------------------------------------------------------------

@(private)
GPU2D_Cmd :: struct {
	first:       u32,
	count:       u32,
	tex:         ^SDL.GPUTexture,
	smooth:      bool,
	has_scissor: bool,
	scissor:     SDL.Rect,
}

@(private)
GPU2D :: struct {
	ready:       bool,
	vert:        ^SDL.GPUShader,
	frag:        ^SDL.GPUShader,
	pipe:        int,
	vbuf:        int,
	active:      bool,
	target_id:   int,
	clear:       bool,
	clear_color: SDL.FColor,
	has_scissor: bool,
	scissor:     SDL.Rect,
	verts:       [dynamic]f32, // 12 floats per vertex matching MESH_VERT
	cmds:        [dynamic]GPU2D_Cmd,
}

@(private)
gpu2d: GPU2D

@(private)
gpu2d_release :: proc() {
	if state.gpu != nil {
		if gpu2d.vert != nil do SDL.ReleaseGPUShader(state.gpu, gpu2d.vert)
		if gpu2d.frag != nil do SDL.ReleaseGPUShader(state.gpu, gpu2d.frag)
	}
	delete(gpu2d.verts)
	delete(gpu2d.cmds)
	gpu2d = {}
}

@(private)
gpu2d_ensure :: proc(vm: ^loki.VM) -> bool {
	if gpu2d.ready do return true
	if no_gpu(vm) do return false
	gpu2d.vert = make_shader(MESH_VERT, .VERTEX, 0, 1)
	gpu2d.frag = make_shader(MESH_FRAG, .FRAGMENT, 1, 2)
	if gpu2d.vert == nil || gpu2d.frag == nil {
		loki.vm_raise(vm, "gpu 2d: built-in shaders: %s", string(SDL.GetError()))
		return false
	}
	attrs := make([]SDL.GPUVertexElementFormat, 4, runtime.heap_allocator())
	attrs[0], attrs[1], attrs[2], attrs[3] = .FLOAT3, .FLOAT3, .FLOAT2, .FLOAT4
	gpu2d.pipe = add_pipeline(Pipeline_Kind{
		vertex      = gpu2d.vert,
		fragment    = gpu2d.frag,
		attributes  = attrs,
		primitive   = .TRIANGLELIST,
		cull        = .NONE,
		depth_test  = false,
		depth_write = false,
		blend       = 1,
		wireframe   = false,
	})
	gpu2d.ready = true
	return true
}

@(private)
gpu2d_push_tri :: proc(tex: ^SDL.GPUTexture, smooth: bool, x0, y0, u0, v0: f32, c0: [4]f32, x1, y1, u1, v1: f32, c1: [4]f32, x2, y2, u2, v2: f32, c2: [4]f32) {
	t := tex if tex != nil else gpu.white
	first := u32(len(gpu2d.verts) / FLOATS_PER_VERTEX)
	append(&gpu2d.verts,
		x0, y0, 0,  0, 0, 1,  u0, v0,  c0.r, c0.g, c0.b, c0.a,
		x1, y1, 0,  0, 0, 1,  u1, v1,  c1.r, c1.g, c1.b, c1.a,
		x2, y2, 0,  0, 0, 1,  u2, v2,  c2.r, c2.g, c2.b, c2.a,
	)
	if len(gpu2d.cmds) > 0 {
		last := &gpu2d.cmds[len(gpu2d.cmds) - 1]
		if last.tex == t && last.smooth == smooth && last.has_scissor == gpu2d.has_scissor &&
		   (!gpu2d.has_scissor || last.scissor == gpu2d.scissor) &&
		   last.first + last.count == first {
			last.count += 3
			return
		}
	}
	append(&gpu2d.cmds, GPU2D_Cmd{
		first = first, count = 3, tex = t, smooth = smooth,
		has_scissor = gpu2d.has_scissor, scissor = gpu2d.scissor,
	})
}

@(private)
gpu2d_color :: proc(r, g, b, a: loki.Value) -> [4]f32 {
	return {f32(byte_of(r)) / 255, f32(byte_of(g)) / 255, f32(byte_of(b)) / 255, f32(byte_of(a)) / 255}
}

@(private)
register_gpu_ui2d :: proc(vm: ^loki.VM) {
	bind_main(vm, "gpu.scissor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		r := SDL.Rect{x = c.int(a[0].i), y = c.int(a[1].i), w = c.int(max(a[2].i, 0)), h = c.int(max(a[3].i, 0))}
		SDL.SetGPUScissor(gpu.pass, r)
		return {}
	})
	bind_main(vm, "gpu.clear_scissor", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !in_pass(vm) do return {}
		t := &gpu.targets[gpu.pass_target - 1]
		SDL.SetGPUScissor(gpu.pass, SDL.Rect{x = 0, y = 0, w = c.int(t.w), h = c.int(t.h)})
		return {}
	})

	bind_main(vm, "gpu.begin_2d", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d_ensure(vm) do return {}
		id := handle_id(a[0])
		if !target_valid(vm, id) do return {}
		if gpu2d.active {
			loki.vm_raise(vm, "gpu.begin_2d: already in a 2D batch (call gpu.end_2d() first)")
			return {}
		}
		gpu2d.active = true
		gpu2d.target_id = id
		gpu2d.clear = a[1].b
		gpu2d.clear_color = SDL.FColor{num(a[2]), num(a[3]), num(a[4]), num(a[5])}
		gpu2d.has_scissor = false
		clear_dynamic_array(&gpu2d.verts)
		clear_dynamic_array(&gpu2d.cmds)
		return {}
	})

	bind_main(vm, "gpu.ui_clip", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		gpu2d.has_scissor = true
		gpu2d.scissor = SDL.Rect{
			x = c.int(math.floor(num(a[0]))),
			y = c.int(math.floor(num(a[1]))),
			w = c.int(math.ceil(max(num(a[2]), 0))),
			h = c.int(math.ceil(max(num(a[3]), 0))),
		}
		return {}
	})
	bind_main(vm, "gpu.ui_clear_clip", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		gpu2d.has_scissor = false
		return {}
	})

	bind_main(vm, "gpu.ui_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		x, y, w, h := num(a[0]), num(a[1]), num(a[2]), num(a[3])
		if w <= 0 || h <= 0 do return {}
		c := gpu2d_color(a[4], a[5], a[6], a[7])
		gpu2d_push_tri(nil, false, x, y, 0, 0, c, x + w, y, 1, 0, c, x + w, y + h, 1, 1, c)
		gpu2d_push_tri(nil, false, x, y, 0, 0, c, x + w, y + h, 1, 1, c, x, y + h, 0, 1, c)
		return {}
	})
	bind_main(vm, "gpu.ui_rounded_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		x, y, w, h, rad := num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4])
		if w <= 0 || h <= 0 do return {}
		c := gpu2d_color(a[5], a[6], a[7], a[8])
		pts := rounded_rect_perimeter(x, y, w, h, rad)
		cx, cy := x + w * 0.5, y + h * 0.5
		n := len(pts)
		for i := 0; i < n; i += 1 {
			p0, p1 := pts[i], pts[(i + 1) % n]
			gpu2d_push_tri(nil, false, cx, cy, 0, 0, c, p0.x, p0.y, 0, 0, c, p1.x, p1.y, 0, 0, c)
		}
		return {}
	})
	bind_main(vm, "gpu.ui_rounded_outline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		x, y, w, h, rad, thick := num(a[0]), num(a[1]), num(a[2]), num(a[3]), num(a[4]), max(num(a[5]), 1)
		if w <= 0 || h <= 0 do return {}
		t := min(thick, min(w, h) * 0.5)
		c := gpu2d_color(a[6], a[7], a[8], a[9])
		outer := rounded_rect_perimeter(x, y, w, h, rad)
		inner := rounded_rect_perimeter(x + t, y + t, max(w - 2 * t, 0), max(h - 2 * t, 0), max(rad - t, 0))
		if len(outer) != len(inner) {
			inner = make([dynamic][2]f32, len(outer), context.temp_allocator)
			cx, cy := x + w * 0.5, y + h * 0.5
			for p, i in outer {
				dx, dy := cx - p.x, cy - p.y
				d := math.sqrt(dx * dx + dy * dy)
				inner[i] = {p.x + dx / d * t, p.y + dy / d * t} if d > 0.001 else p
			}
		}
		n := len(outer)
		for i := 0; i < n; i += 1 {
			j := (i + 1) % n
			o0, i0, o1, i1 := outer[i], inner[i], outer[j], inner[j]
			gpu2d_push_tri(nil, false, o0.x, o0.y, 0, 0, c, o1.x, o1.y, 0, 0, c, i1.x, i1.y, 0, 0, c)
			gpu2d_push_tri(nil, false, o0.x, o0.y, 0, 0, c, i1.x, i1.y, 0, 0, c, i0.x, i0.y, 0, 0, c)
		}
		return {}
	})
	bind_main(vm, "gpu.ui_circle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		cx, cy, rad := num(a[0]), num(a[1]), num(a[2])
		if rad <= 0 do return {}
		c := gpu2d_color(a[3], a[4], a[5], a[6])
		segs := clamp(int(math.ceil(rad * 1.5)), 12, 48)
		for i := 0; i < segs; i += 1 {
			a0 := (f32(i) / f32(segs)) * math.TAU
			a1 := (f32(i + 1) / f32(segs)) * math.TAU
			gpu2d_push_tri(nil, false, cx, cy, 0, 0, c, cx + math.cos(a0) * rad, cy + math.sin(a0) * rad, 0, 0, c, cx + math.cos(a1) * rad, cy + math.sin(a1) * rad, 0, 0, c)
		}
		return {}
	})
	bind_main(vm, "gpu.ui_circle_outline", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		cx, cy, rad, thick := num(a[0]), num(a[1]), num(a[2]), max(num(a[3]), 1)
		if rad <= 0 do return {}
		r_in := max(rad - thick, 0)
		c := gpu2d_color(a[4], a[5], a[6], a[7])
		segs := clamp(int(math.ceil(rad * 1.5)), 12, 48)
		for i := 0; i < segs; i += 1 {
			a0 := (f32(i) / f32(segs)) * math.TAU
			a1 := (f32(i + 1) / f32(segs)) * math.TAU
			c0, s0 := math.cos(a0), math.sin(a0)
			c1, s1 := math.cos(a1), math.sin(a1)
			o0x, o0y, i0x, i0y := cx + c0 * rad, cy + s0 * rad, cx + c0 * r_in, cy + s0 * r_in
			o1x, o1y, i1x, i1y := cx + c1 * rad, cy + s1 * rad, cx + c1 * r_in, cy + s1 * r_in
			gpu2d_push_tri(nil, false, o0x, o0y, 0, 0, c, o1x, o1y, 0, 0, c, i1x, i1y, 0, 0, c)
			gpu2d_push_tri(nil, false, o0x, o0y, 0, 0, c, i1x, i1y, 0, 0, c, i0x, i0y, 0, 0, c)
		}
		return {}
	})
	bind_main(vm, "gpu.ui_triangle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		c := gpu2d_color(a[6], a[7], a[8], a[9])
		gpu2d_push_tri(nil, false, num(a[0]), num(a[1]), 0, 0, c, num(a[2]), num(a[3]), 0, 0, c, num(a[4]), num(a[5]), 0, 0, c)
		return {}
	})
	bind_main(vm, "gpu.ui_gradient_rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		x, y, w, h := num(a[0]), num(a[1]), num(a[2]), num(a[3])
		if w <= 0 || h <= 0 do return {}
		c1 := gpu2d_color(a[4], a[5], a[6], a[7])
		c2 := gpu2d_color(a[8], a[9], a[10], a[11])
		horiz := a[12].b
		tl := c1
		tr := c2 if horiz else c1
		bl := c1 if horiz else c2
		br := c2
		gpu2d_push_tri(nil, false, x, y, 0, 0, tl, x + w, y, 1, 0, tr, x + w, y + h, 1, 1, br)
		gpu2d_push_tri(nil, false, x, y, 0, 0, tl, x + w, y + h, 1, 1, br, x, y + h, 0, 1, bl)
		return {}
	})
	bind_main(vm, "gpu.ui_line", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		x0, y0, x1, y1 := num(a[0]), num(a[1]), num(a[2]), num(a[3])
		thick := max(num(a[4]), 1) * 0.5
		dx, dy := x1 - x0, y1 - y0
		d := math.sqrt(dx * dx + dy * dy)
		if d < 0.001 do return {}
		nx, ny := -dy / d * thick, dx / d * thick
		c := gpu2d_color(a[5], a[6], a[7], a[8])
		gpu2d_push_tri(nil, false, x0 + nx, y0 + ny, 0, 0, c, x1 + nx, y1 + ny, 0, 0, c, x1 - nx, y1 - ny, 0, 0, c)
		gpu2d_push_tri(nil, false, x0 + nx, y0 + ny, 0, 0, c, x1 - nx, y1 - ny, 0, 0, c, x0 - nx, y0 - ny, 0, 0, c)
		return {}
	})
	bind_main(vm, "gpu.ui_texture", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		tex := gpu_texture_of(vm, a[0])
		if tex == nil do return {}
		x, y, w, h := num(a[1]), num(a[2]), num(a[3]), num(a[4])
		if w <= 0 || h <= 0 do return {}
		c := gpu2d_color(a[5], a[6], a[7], a[8])
		smooth := a[9].b
		gpu2d_push_tri(tex, smooth, x, y, 0, 0, c, x + w, y, 1, 0, c, x + w, y + h, 1, 1, c)
		gpu2d_push_tri(tex, smooth, x, y, 0, 0, c, x + w, y + h, 1, 1, c, x, y + h, 0, 1, c)
		return {}
	})

	bind_main(vm, "gpu.end_2d", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if !gpu2d.active do return {}
		gpu2d.active = false
		id := gpu2d.target_id
		if !target_valid(vm, id) do return {}
		if len(gpu2d.verts) == 0 && !gpu2d.clear do return {}

		// Flush renderer first so any newly created TTF text textures are uploaded.
		_ = SDL.FlushRenderer(state.renderer)

		// Upload all batched UI vertices in one copy pass before opening the render pass.
		if len(gpu2d.verts) > 0 {
			bytes := u32(len(gpu2d.verts) * 4)
			if gpu2d.vbuf == 0 {
				gpu2d.vbuf = create_buffer({.VERTEX}, raw_data(gpu2d.verts), bytes)
			} else {
				update_buffer(&gpu.buffers[gpu2d.vbuf - 1], raw_data(gpu2d.verts), bytes)
			}
		}

		if !begin_pass(vm, id, gpu2d.clear, gpu2d.clear_color) do return {}
		defer end_pass()

		if len(gpu2d.verts) == 0 || gpu2d.vbuf == 0 do return {}
		t := &gpu.targets[id - 1]
		p := pipeline_variant(gpu2d.pipe, t.samples)
		vb := gpu.buffers[gpu2d.vbuf - 1].buf
		if p == nil || vb == nil do return {}

		SDL.BindGPUGraphicsPipeline(gpu.pass, p)
		w, h := f32(max(t.w, 1)), f32(max(t.h, 1))
		ortho := Mat4{
			2 / w, 0,      0, -1,
			0,     -2 / h, 0,  1,
			0,     0,      1,  0,
			0,     0,      0,  1,
		}
		identity := Mat4(1)
		obj := Object_UBO{mvp = ortho, model = identity, normal = identity}
		SDL.PushGPUVertexUniformData(gpu.cmd, 0, &obj, size_of(Object_UBO))
		scene := Scene_UBO{}
		SDL.PushGPUFragmentUniformData(gpu.cmd, 0, &scene, size_of(Scene_UBO))
		mu := Material_UBO{color = {1, 1, 1, 1}, params = {1, 0, 32, 0}} // unlit
		SDL.PushGPUFragmentUniformData(gpu.cmd, 1, &mu, size_of(Material_UBO))
		bind_vertex_buffer(vb)

		full_rect := SDL.Rect{x = 0, y = 0, w = c.int(t.w), h = c.int(t.h)}
		for cmd in gpu2d.cmds {
			if cmd.has_scissor {
				sx := clamp(cmd.scissor.x, 0, full_rect.w)
				sy := clamp(cmd.scissor.y, 0, full_rect.h)
				ex := clamp(cmd.scissor.x + cmd.scissor.w, 0, full_rect.w)
				ey := clamp(cmd.scissor.y + cmd.scissor.h, 0, full_rect.h)
				if ex <= sx || ey <= sy do continue
				SDL.SetGPUScissor(gpu.pass, SDL.Rect{x = sx, y = sy, w = ex - sx, h = ey - sy})
			} else {
				SDL.SetGPUScissor(gpu.pass, full_rect)
			}
			bind_fragment_texture(0, cmd.tex, cmd.smooth)
			SDL.DrawGPUPrimitives(gpu.pass, cmd.count, 1, cmd.first, 0)
		}
		return {}
	})
}

// ---------------------------------------------------------------------------
// Crisp 8x8 ASCII bitmap font (32..126) for render_text_texture(null, s)
// ---------------------------------------------------------------------------

@(private)
FONT_8X8 := [95][8]u8{
	{0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00}, // ' '
	{0x18,0x3C,0x3C,0x18,0x18,0x00,0x18,0x00}, // '!'
	{0x6C,0x6C,0x24,0x00,0x00,0x00,0x00,0x00}, // '"'
	{0x6C,0x6C,0xFE,0x6C,0xFE,0x6C,0x6C,0x00}, // '#'
	{0x18,0x3E,0x60,0x3C,0x06,0x7C,0x18,0x00}, // '$'
	{0x00,0xC6,0xCC,0x18,0x30,0x66,0xC6,0x00}, // '%'
	{0x38,0x6C,0x38,0x76,0xDC,0xCC,0x76,0x00}, // '&'
	{0x18,0x18,0x30,0x00,0x00,0x00,0x00,0x00}, // '''
	{0x0C,0x18,0x30,0x30,0x30,0x18,0x0C,0x00}, // '('
	{0x30,0x18,0x0C,0x0C,0x0C,0x18,0x30,0x00}, // ')'
	{0x00,0x66,0x3C,0xFF,0x3C,0x66,0x00,0x00}, // '*'
	{0x00,0x18,0x18,0x7E,0x18,0x18,0x00,0x00}, // '+'
	{0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x30}, // ','
	{0x00,0x00,0x00,0x7E,0x00,0x00,0x00,0x00}, // '-'
	{0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x00}, // '.'
	{0x06,0x0C,0x18,0x30,0x60,0xC0,0x80,0x00}, // '/'
	{0x3C,0x66,0x6E,0x76,0x66,0x66,0x3C,0x00}, // '0'
	{0x18,0x38,0x18,0x18,0x18,0x18,0x7E,0x00}, // '1'
	{0x3C,0x66,0x06,0x1C,0x30,0x60,0x7E,0x00}, // '2'
	{0x3C,0x66,0x06,0x1C,0x06,0x66,0x3C,0x00}, // '3'
	{0x0C,0x1C,0x3C,0x6C,0x7E,0x0C,0x0C,0x00}, // '4'
	{0x7E,0x60,0x7C,0x06,0x06,0x66,0x3C,0x00}, // '5'
	{0x1C,0x30,0x60,0x7C,0x66,0x66,0x3C,0x00}, // '6'
	{0x7E,0x66,0x0C,0x18,0x18,0x18,0x18,0x00}, // '7'
	{0x3C,0x66,0x66,0x3C,0x66,0x66,0x3C,0x00}, // '8'
	{0x3C,0x66,0x66,0x3E,0x06,0x0C,0x38,0x00}, // '9'
	{0x00,0x18,0x18,0x00,0x00,0x18,0x18,0x00}, // ':'
	{0x00,0x18,0x18,0x00,0x00,0x18,0x18,0x30}, // ';'
	{0x0C,0x18,0x30,0x60,0x30,0x18,0x0C,0x00}, // '<'
	{0x00,0x00,0x7E,0x00,0x7E,0x00,0x00,0x00}, // '='
	{0x30,0x18,0x0C,0x06,0x0C,0x18,0x30,0x00}, // '>'
	{0x3C,0x66,0x06,0x0C,0x18,0x00,0x18,0x00}, // '?'
	{0x3C,0x66,0x6E,0x6A,0x6E,0x60,0x3C,0x00}, // '@'
	{0x18,0x3C,0x66,0x66,0x7E,0x66,0x66,0x00}, // 'A'
	{0x7C,0x66,0x66,0x7C,0x66,0x66,0x7C,0x00}, // 'B'
	{0x3C,0x66,0x60,0x60,0x60,0x66,0x3C,0x00}, // 'C'
	{0x78,0x6C,0x66,0x66,0x66,0x6C,0x78,0x00}, // 'D'
	{0x7E,0x60,0x60,0x7C,0x60,0x60,0x7E,0x00}, // 'E'
	{0x7E,0x60,0x60,0x7C,0x60,0x60,0x60,0x00}, // 'F'
	{0x3C,0x66,0x60,0x6E,0x66,0x66,0x3E,0x00}, // 'G'
	{0x66,0x66,0x66,0x7E,0x66,0x66,0x66,0x00}, // 'H'
	{0x3C,0x18,0x18,0x18,0x18,0x18,0x3C,0x00}, // 'I'
	{0x1E,0x0C,0x0C,0x0C,0x0C,0x6C,0x38,0x00}, // 'J'
	{0x66,0x6C,0x78,0x70,0x78,0x6C,0x66,0x00}, // 'K'
	{0x60,0x60,0x60,0x60,0x60,0x60,0x7E,0x00}, // 'L'
	{0xC6,0xEE,0xFE,0xD6,0xC6,0xC6,0xC6,0x00}, // 'M'
	{0x66,0x76,0x7E,0x7E,0x6E,0x66,0x66,0x00}, // 'N'
	{0x3C,0x66,0x66,0x66,0x66,0x66,0x3C,0x00}, // 'O'
	{0x7C,0x66,0x66,0x7C,0x60,0x60,0x60,0x00}, // 'P'
	{0x3C,0x66,0x66,0x66,0x6A,0x6C,0x36,0x00}, // 'Q'
	{0x7C,0x66,0x66,0x7C,0x6C,0x66,0x66,0x00}, // 'R'
	{0x3C,0x66,0x60,0x3C,0x06,0x66,0x3C,0x00}, // 'S'
	{0x7E,0x18,0x18,0x18,0x18,0x18,0x18,0x00}, // 'T'
	{0x66,0x66,0x66,0x66,0x66,0x66,0x3C,0x00}, // 'U'
	{0x66,0x66,0x66,0x66,0x66,0x3C,0x18,0x00}, // 'V'
	{0xC6,0xC6,0xC6,0xD6,0xFE,0xEE,0xC6,0x00}, // 'W'
	{0x66,0x66,0x3C,0x18,0x3C,0x66,0x66,0x00}, // 'X'
	{0x66,0x66,0x66,0x3C,0x18,0x18,0x18,0x00}, // 'Y'
	{0x7E,0x06,0x0C,0x18,0x30,0x60,0x7E,0x00}, // 'Z'
	{0x3C,0x30,0x30,0x30,0x30,0x30,0x3C,0x00}, // '['
	{0xC0,0x60,0x30,0x18,0x0C,0x06,0x02,0x00}, // '\'
	{0x3C,0x0C,0x0C,0x0C,0x0C,0x0C,0x3C,0x00}, // ']'
	{0x10,0x38,0x6C,0xC6,0x00,0x00,0x00,0x00}, // '^'
	{0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xFF}, // '_'
	{0x30,0x18,0x0C,0x00,0x00,0x00,0x00,0x00}, // '`'
	{0x00,0x00,0x3C,0x06,0x3E,0x66,0x3E,0x00}, // 'a'
	{0x60,0x60,0x7C,0x66,0x66,0x66,0x7C,0x00}, // 'b'
	{0x00,0x00,0x3C,0x60,0x60,0x60,0x3C,0x00}, // 'c'
	{0x06,0x06,0x3E,0x66,0x66,0x66,0x3E,0x00}, // 'd'
	{0x00,0x00,0x3C,0x66,0x7E,0x60,0x3C,0x00}, // 'e'
	{0x1C,0x30,0x7C,0x30,0x30,0x30,0x30,0x00}, // 'f'
	{0x00,0x00,0x3E,0x66,0x66,0x3E,0x06,0x3C}, // 'g'
	{0x60,0x60,0x7C,0x66,0x66,0x66,0x66,0x00}, // 'h'
	{0x18,0x00,0x38,0x18,0x18,0x18,0x3C,0x00}, // 'i'
	{0x0C,0x00,0x1C,0x0C,0x0C,0x0C,0x6C,0x38}, // 'j'
	{0x60,0x60,0x66,0x6C,0x78,0x6C,0x66,0x00}, // 'k'
	{0x38,0x18,0x18,0x18,0x18,0x18,0x3C,0x00}, // 'l'
	{0x00,0x00,0xEC,0xFE,0xD6,0xC6,0xC6,0x00}, // 'm'
	{0x00,0x00,0x7C,0x66,0x66,0x66,0x66,0x00}, // 'n'
	{0x00,0x00,0x3C,0x66,0x66,0x66,0x3C,0x00}, // 'o'
	{0x00,0x00,0x7C,0x66,0x66,0x7C,0x60,0x60}, // 'p'
	{0x00,0x00,0x3E,0x66,0x66,0x3E,0x06,0x06}, // 'q'
	{0x00,0x00,0x7C,0x66,0x60,0x60,0x60,0x00}, // 'r'
	{0x00,0x00,0x3E,0x60,0x3C,0x06,0x7C,0x00}, // 's'
	{0x30,0x30,0x7C,0x30,0x30,0x30,0x1C,0x00}, // 't'
	{0x00,0x00,0x66,0x66,0x66,0x66,0x3E,0x00}, // 'u'
	{0x00,0x00,0x66,0x66,0x66,0x3C,0x18,0x00}, // 'v'
	{0x00,0x00,0xC6,0xC6,0xD6,0xFE,0x6C,0x00}, // 'w'
	{0x00,0x00,0x66,0x3C,0x18,0x3C,0x66,0x00}, // 'x'
	{0x00,0x00,0x66,0x66,0x66,0x3E,0x06,0x3C}, // 'y'
	{0x00,0x00,0x7E,0x0C,0x18,0x30,0x7E,0x00}, // 'z'
	{0x0E,0x18,0x18,0x70,0x18,0x18,0x0E,0x00}, // '{'
	{0x18,0x18,0x18,0x00,0x18,0x18,0x18,0x00}, // '|'
	{0x70,0x18,0x18,0x0E,0x18,0x18,0x70,0x00}, // '}'
	{0x76,0xDC,0x00,0x00,0x00,0x00,0x00,0x00}, // '~'
}

@(private)
render_builtin_8x8_surface :: proc(s: string) -> ^SDL.Surface {
	n := len(s)
	if n == 0 do n = 1
	w := c.int(n * 8)
	h := c.int(8)
	surf := SDL.CreateSurface(w, h, .RGBA32)
	if surf == nil do return nil
	_ = SDL.ClearSurface(surf, 0, 0, 0, 0)
	pixels := ([^]u8)(surf.pixels)
	pitch := int(surf.pitch)
	for ci := 0; ci < len(s); ci += 1 {
		ch := s[ci]
		if ch < 32 || ch > 126 do ch = '?'
		glyph := FONT_8X8[ch - 32]
		for row := 0; row < 8; row += 1 {
			bits := glyph[row]
			for col := 0; col < 8; col += 1 {
				if (bits & (0x80 >> u8(col))) != 0 {
					off := row * pitch + (ci * 8 + col) * 4
					pixels[off + 0] = 255
					pixels[off + 1] = 255
					pixels[off + 2] = 255
					pixels[off + 3] = 255
				}
			}
		}
	}
	return surf
}
