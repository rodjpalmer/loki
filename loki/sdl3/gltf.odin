// glTF 2.0 / .glb loader for sdl:g3d (vendor:cgltf).
package loki_sdl3

import "base:runtime"
import "core:math/linalg"
import "core:strings"
import loki ".."
import "vendor:cgltf"
import SDL "vendor:sdl3"
import IMG "vendor:sdl3/image"

@(private)
register_gltf :: proc(vm: ^loki.VM) {
	bind_main(vm, "g3d.load_gltf_mesh", load_gltf_mesh)
	bind_main(vm, "g3d.load_gltf", load_gltf_model)
	bind_main(vm, "g3d.draw_model", draw_gltf_model)
	bind_main(vm, "g3d.draw_model_matrix", draw_gltf_model_matrix)
	bind_main(vm, "g3d.free_model", free_gltf_model)
}

@(private)
gltf_fail :: proc(vm: ^loki.VM, path: string, res: cgltf.result) -> loki.Value {
	if res == .file_not_found {
		return loki.vm_fail(vm, .NotFound, "%s: glTF file not found", path)
	}
	return loki.vm_fail(vm, .Invalid, "%s: failed to load glTF (%v)", path, res)
}

@(private)
dir_of :: proc(path: string) -> string {
	i := strings.last_index_any(path, "/\\")
	if i < 0 do return ""
	return path[:i + 1]
}

// Opens a model and the files that it names. fail: an Error.
@(private)
gltf_open :: proc(vm: ^loki.VM, path: loki.Value) -> (data: ^cgltf.data, fail: loki.Value, ok: bool) {
	name, name_c := loki.as_string(path), cstr(path)
	opts := cgltf.options{file = {read = gltf_read, release = gltf_release, user_data = vm}}
	res: cgltf.result
	data, res = cgltf.parse_file(opts, name_c)
	if res != .success do return nil, gltf_fail(vm, name, res), false
	defer if !ok do cgltf.free(data)
	// The script must be allowed to read those too
	dir := dir_of(name)
	for b in data.buffers do if why, kind, may := gltf_may_read(vm, b.uri, dir); !may do return nil, loki.vm_fail(vm, kind, "%s: %s", name, why), false
	for i in data.images do if why, kind, may := gltf_may_read(vm, i.uri, dir); !may do return nil, loki.vm_fail(vm, kind, "%s: %s", name, why), false
	if res = cgltf.load_buffers(opts, data, name_c); res != .success do return nil, gltf_fail(vm, name, res), false
	return data, {}, true
}

@(private)
gltf_may_read :: proc(vm: ^loki.VM, uri: cstring, dir: string) -> (why: string, kind: loki.Error_Kind, ok: bool) {
	if uri == nil || strings.has_prefix(string(uri), "data:") do return "", {}, true
	why, kind, ok = loki.vm_path_from(vm, dir, gltf_name(uri))
	if ok && gltf_name(uri) != string(uri) do if w, k, plain := loki.vm_path_from(vm, dir, string(uri)); !plain && k == .Denied do return w, k, false
	return
}

// A name in a model without its %20.
@(private)
gltf_name :: proc(uri: cstring) -> string {
	decoded := strings.clone_to_cstring(string(uri), context.temp_allocator)
	_ = cgltf.decode_uri(([^]u8)(rawptr(decoded)))
	return string(decoded)
}

// For cgltf. size: how many bytes it wants, 0 for all; then how many it got.
@(private)
gltf_read :: proc "c" (_: ^cgltf.memory_options, file: ^cgltf.file_options, path: cstring, size: ^uint, data: ^rawptr) -> cgltf.result {
	context = runtime.default_context()
	bytes, err := loki.vm_file_read((^loki.VM)(file.user_data), string(path), runtime.heap_allocator())
	if err == .Not_Exist do return .file_not_found
	if err != nil do return .io_error
	if size^ > uint(len(bytes)) || len(bytes) == 0 {
		delete(bytes, runtime.heap_allocator())
		return .data_too_short
	}
	if size^ == 0 do size^ = uint(len(bytes))
	data^ = raw_data(bytes)
	return .success
}

@(private)
gltf_release :: proc "c" (_: ^cgltf.memory_options, _: ^cgltf.file_options, data: rawptr) {
	context = runtime.default_context()
	free(data, runtime.heap_allocator())
}

@(private)
gltf_node_world :: proc(node: ^cgltf.node) -> Mat4 {
	if node == nil do return linalg.MATRIX4F32_IDENTITY
	raw: [16]f32
	cgltf.node_transform_world(node, raw_data(raw[:]))
	// glTF matrices are column-major, matching Odin's matrix[4, 4]f32 layout.
	return transmute(Mat4)raw
}

@(private)
gltf_normal_matrix :: proc(world: Mat4) -> matrix[3, 3]f32 {
	m3 := matrix[3, 3]f32{
		world[0, 0], world[0, 1], world[0, 2],
		world[1, 0], world[1, 1], world[1, 2],
		world[2, 0], world[2, 1], world[2, 2],
	}
	det := linalg.determinant(m3)
	if abs(det) < 1e-8 do return linalg.MATRIX3F32_IDENTITY
	return linalg.transpose(linalg.inverse(m3))
}

@(private)
append_gltf_primitive :: proc(b: ^Builder, prim: ^cgltf.primitive, world: Mat4, tint: [4]f32) -> bool {
	if prim.type != .triangles do return false
	pos_acc := cgltf.find_accessor(prim, .position, 0)
	if pos_acc == nil || pos_acc.count == 0 do return false

	norm_acc := cgltf.find_accessor(prim, .normal, 0)
	uv_acc   := cgltf.find_accessor(prim, .texcoord, 0)
	col_acc  := cgltf.find_accessor(prim, .color, 0)

	nmat := gltf_normal_matrix(world)
	base_vert := u32(len(b.verts) / FLOATS_PER_VERTEX)
	vcount := int(pos_acc.count)

	for vi in 0 ..< vcount {
		p: [3]f32
		_ = cgltf.accessor_read_float(pos_acc, uint(vi), &p[0], 3)
		wp4 := world * [4]f32{p[0], p[1], p[2], 1}
		wp := Vec3{wp4.x, wp4.y, wp4.z}

		wn := Vec3{0, 1, 0}
		if norm_acc != nil {
			n: [3]f32
			_ = cgltf.accessor_read_float(norm_acc, uint(vi), &n[0], 3)
			wn = linalg.normalize0(nmat * Vec3{n[0], n[1], n[2]})
		}

		uv := [2]f32{0, 0}
		if uv_acc != nil {
			_ = cgltf.accessor_read_float(uv_acc, uint(vi), &uv[0], 2)
		}

		col := [4]f32{1, 1, 1, 1}
		if col_acc != nil {
			if col_acc.type == .vec4 {
				_ = cgltf.accessor_read_float(col_acc, uint(vi), &col[0], 4)
			} else {
				_ = cgltf.accessor_read_float(col_acc, uint(vi), &col[0], 3)
			}
		}
		col = {col.x * tint.x, col.y * tint.y, col.z * tint.z, col.w * tint.w}

		_ = vertex(b, wp, wn, uv.x, uv.y, col)
	}

	idx_start := len(b.idx)
	if prim.indices != nil && prim.indices.count > 0 {
		icount := int(prim.indices.count)
		for ii in 0 ..< icount {
			idx := cgltf.accessor_read_index(prim.indices, uint(ii))
			if int(idx) < vcount {
				append(&b.idx, base_vert + u32(idx))
			}
		}
	} else {
		for vi in 0 ..< vcount {
			append(&b.idx, base_vert + u32(vi))
		}
	}

	// Compute flat normals if the primitive did not supply a NORMAL attribute.
	if norm_acc == nil {
		for k := idx_start; k + 2 < len(b.idx); k += 3 {
			i0, i1, i2 := b.idx[k], b.idx[k + 1], b.idx[k + 2]
			p0, p1, p2 := position(b, i0), position(b, i1), position(b, i2)
			fn := linalg.normalize0(linalg.cross(p1 - p0, p2 - p0))
			for ci in ([3]u32{i0, i1, i2}) {
				o := int(ci) * FLOATS_PER_VERTEX
				b.verts[o + 3], b.verts[o + 4], b.verts[o + 5] = fn.x, fn.y, fn.z
			}
		}
	}

	return len(b.idx) > idx_start
}

@(private)
load_gltf_image :: proc(vm: ^loki.VM, img: ^cgltf.image, base_dir: string, cache: ^map[^cgltf.image]loki.Value) -> (loki.Value, bool) {
	if img == nil || state.renderer == nil do return {}, false
	if prev, ok := cache[img]; ok {
		loki.vm_retain(vm, prev)
		return prev, true
	}

	tex: ^SDL.Texture
	if img.buffer_view != nil && img.buffer_view.size > 0 {
		ptr := cgltf.buffer_view_data(img.buffer_view)
		if ptr != nil {
			io := SDL.IOFromConstMem(rawptr(ptr), img.buffer_view.size)
			if io != nil {
				surf := IMG.Load_IO(io, true)
				if surf != nil {
					defer SDL.DestroySurface(surf)
					tex = texture_from_surface(state.renderer, surf)
				}
			}
		}
	} else if img.uri != nil {
		uri := string(img.uri)
		if !strings.has_prefix(uri, "data:") {
			surf := load_image(vm, strings.concatenate({base_dir, gltf_name(img.uri)}, context.temp_allocator))
			if surf != nil {
				defer SDL.DestroySurface(surf)
				tex = texture_from_surface(state.renderer, surf)
			}
		}
	}
	if tex == nil do return {}, false
	_ = SDL.SetTextureScaleMode(tex, .LINEAR)
	val := texture_handle(vm, tex)
	loki.vm_retain(vm, val)
	cache[img] = val
	return val, true
}

@(private)
gltf_material_value :: proc(vm: ^loki.VM, mat: ^cgltf.material, base_dir: string, img_cache: ^map[^cgltf.image]loki.Value, maps: bool) -> loki.Value {
	m := loki.vm_new_struct(vm, "g3d.Material")
	r, g, b, a: i64 = 255, 255, 255, 255
	spec: f64 = 0.25
	shine: f64 = 32.0
	unlit := false

	if mat != nil {
		unlit = bool(mat.unlit)
		if mat.has_pbr_metallic_roughness {
			pbr := mat.pbr_metallic_roughness
			r = i64(clamp(pbr.base_color_factor[0], 0, 1) * 255 + 0.5)
			g = i64(clamp(pbr.base_color_factor[1], 0, 1) * 255 + 0.5)
			b = i64(clamp(pbr.base_color_factor[2], 0, 1) * 255 + 0.5)
			a = i64(clamp(pbr.base_color_factor[3], 0, 1) * 255 + 0.5)
			if mat.alpha_mode == .opaque do a = 255
			if mat.alpha_mode == .mask do loki.struct_set(m, "cut", loki.float_value(f64(mat.alpha_cutoff)))
			rough := clamp(f64(pbr.roughness_factor), 0, 1)
			spec = (1.0 - rough) * 0.6
			shine = 8.0 + (1.0 - rough) * 88.0
			loki.struct_set(m, "pbr", loki.bool_value(true))
			loki.struct_set(m, "roughness", loki.float_value(f64(rough)))
			loki.struct_set(m, "metallic", loki.float_value(f64(clamp(pbr.metallic_factor, 0, 1))))
			loki.struct_set(m, "ior", loki.float_value(1.5))
			loki.struct_set(m, "clearcoat", loki.float_value(0))
			loki.struct_set(m, "clearcoat_roughness", loki.float_value(0.08))
			if pbr.base_color_texture.texture != nil && pbr.base_color_texture.texture.image_ != nil {
				if tv, ok := load_gltf_image(vm, pbr.base_color_texture.texture.image_, base_dir, img_cache); ok {
					loki.struct_set(m, "texture", tv)
				}
			}
			if pbr.metallic_roughness_texture.texture != nil && pbr.metallic_roughness_texture.texture.image_ != nil {
				if tv, ok := load_gltf_image(vm, pbr.metallic_roughness_texture.texture.image_, base_dir, img_cache); ok {
					loki.struct_set(m, "orm_map", tv)
				}
			}
		}
	}
	if maps && mat != nil {
		if view := mat.normal_texture; view.texture != nil {
			if tv, ok := load_gltf_image(vm, view.texture.image_, base_dir, img_cache); ok {
				loki.struct_set(m, "normal_map", tv)
				loki.struct_set(m, "bump", loki.float_value(f64(view.scale)))
			}
		}
		if view := mat.occlusion_texture; view.texture != nil {
			if tv, ok := load_gltf_image(vm, view.texture.image_, base_dir, img_cache); ok {
				loki.struct_set(m, "ao_map", tv)
			}
		}
		strength := max(mat.emissive_factor[0], mat.emissive_factor[1], mat.emissive_factor[2])
		if view := mat.emissive_texture; view.texture != nil && strength > 0 {
			if tv, ok := load_gltf_image(vm, view.texture.image_, base_dir, img_cache); ok {
				loki.struct_set(m, "glow_map", tv)
				loki.struct_set(m, "glow", loki.float_value(f64(strength)))
				loki.struct_set(m, "emissive_map", tv)
			}
		}
	}
	loki.struct_set(m, "r", loki.int_value(r))
	loki.struct_set(m, "g", loki.int_value(g))
	loki.struct_set(m, "b", loki.int_value(b))
	loki.struct_set(m, "a", loki.int_value(a))
	loki.struct_set(m, "smooth", loki.bool_value(true))
	loki.struct_set(m, "unlit", loki.bool_value(unlit))
	loki.struct_set(m, "specular", loki.float_value(spec))
	loki.struct_set(m, "shininess", loki.float_value(shine))
	return m
}

@(private)
load_gltf_mesh :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if no_gpu(vm) do return {}
	path := loki.as_string(a[0])
	data, fail, ok := gltf_open(vm, a[0])
	if !ok do return fail
	defer cgltf.free(data)

	b := builder()
	used_nodes := false
	for &node in data.nodes {
		if node.mesh == nil do continue
		used_nodes = true
		world := gltf_node_world(&node)
		for &prim in node.mesh.primitives {
			tint := [4]f32{1, 1, 1, 1}
			if prim.material != nil && prim.material.has_pbr_metallic_roughness {
				tint = prim.material.pbr_metallic_roughness.base_color_factor
			}
			_ = append_gltf_primitive(&b, &prim, world, tint)
		}
	}
	if !used_nodes {
		for &mesh in data.meshes {
			for &prim in mesh.primitives {
				tint := [4]f32{1, 1, 1, 1}
				if prim.material != nil && prim.material.has_pbr_metallic_roughness {
					tint = prim.material.pbr_metallic_roughness.base_color_factor
				}
				_ = append_gltf_primitive(&b, &prim, linalg.MATRIX4F32_IDENTITY, tint)
			}
		}
	}
	if len(b.idx) == 0 {
		return loki.vm_fail(vm, .Invalid, "%s: glTF file has no triangle geometry", path)
	}
	return mesh_handle(vm, b)
}

@(private)
load_gltf_model :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if no_gpu(vm) do return {}
	path := loki.as_string(a[0])
	data, fail, ok := gltf_open(vm, a[0])
	if !ok do return fail
	defer cgltf.free(data)

	base_dir := dir_of(path)
	img_cache := make(map[^cgltf.image]loki.Value, 8, context.temp_allocator)
	defer for _, tv in img_cache do loki.vm_release(vm, tv)

	parts := make([dynamic]loki.Value, context.temp_allocator)

	add_mesh_parts :: proc(
		vm: ^loki.VM,
		mesh: ^cgltf.mesh,
		node_name: string,
		world: Mat4,
		base_dir: string,
		img_cache: ^map[^cgltf.image]loki.Value,
		parts: ^[dynamic]loki.Value,
		maps: bool,
	) {
		for &prim in mesh.primitives {
			b := builder()
			if !append_gltf_primitive(&b, &prim, world, {1, 1, 1, 1}) do continue
			part := loki.vm_new_struct(vm, "g3d.ModelPart")
			name := node_name
			if name == "" && mesh.name != nil do name = string(mesh.name)
			loki.struct_set(part, "name", loki.vm_string(vm, name))
			loki.struct_set(part, "mesh", mesh_handle(vm, b))
			loki.struct_set(part, "material", gltf_material_value(vm, prim.material, base_dir, img_cache, maps))
			append(parts, part)
		}
	}

	used_nodes := false
	for &node in data.nodes {
		if node.mesh == nil do continue
		used_nodes = true
		nname := string(node.name) if node.name != nil else ""
		add_mesh_parts(vm, node.mesh, nname, gltf_node_world(&node), base_dir, &img_cache, &parts, a[1].b)
	}
	if !used_nodes {
		for &mesh in data.meshes {
			add_mesh_parts(vm, &mesh, "", linalg.MATRIX4F32_IDENTITY, base_dir, &img_cache, &parts, a[1].b)
		}
	}

	if len(parts) == 0 {
		return loki.vm_fail(vm, .Invalid, "%s: glTF file has no triangle geometry", path)
	}
	model := loki.vm_new_struct(vm, "g3d.Model")
	loki.struct_set(model, "parts", loki.vm_new_slice(vm, "g3d.ModelPart", parts[:]))
	return model
}

@(private)
draw_gltf_model :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if !in_g3d(vm) do return {}
	parts_v, ok := loki.struct_field(a[0], "parts")
	if !ok do return {}
	world := transform_matrix(a[1])
	for part in loki.as_slice(parts_v) {
		mv, mok := loki.struct_field(part, "mesh")
		matv, matok := loki.struct_field(part, "material")
		if !mok || !matok do continue
		id := handle_id(mv)
		if id >= 1 && id <= len(g3d.meshes) && g3d.meshes[id - 1].used {
			draw_mesh(vm, &g3d.meshes[id - 1], world, matv)
		}
	}
	return {}
}

@(private)
draw_gltf_model_matrix :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	if !in_g3d(vm) do return {}
	parts_v, ok := loki.struct_field(a[0], "parts")
	if !ok do return {}
	world, mok_mat := matrix_from_slice(vm, a[1])
	if !mok_mat do return {}
	for part in loki.as_slice(parts_v) {
		mv, mok := loki.struct_field(part, "mesh")
		matv, matok := loki.struct_field(part, "material")
		if !mok || !matok do continue
		id := handle_id(mv)
		if id >= 1 && id <= len(g3d.meshes) && g3d.meshes[id - 1].used {
			draw_mesh(vm, &g3d.meshes[id - 1], world, matv)
		}
	}
	return {}
}

@(private)
free_gltf_model :: proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
	parts_v, ok := loki.struct_field(a[0], "parts")
	if !ok do return {}
	for part in loki.as_slice(parts_v) {
		if mv, mok := loki.struct_field(part, "mesh"); mok {
			id := handle_id(mv)
			if id >= 1 && id <= len(g3d.meshes) && g3d.meshes[id - 1].used {
				free_mesh(&g3d.meshes[id - 1])
			}
		}
	}
	return {}
}
