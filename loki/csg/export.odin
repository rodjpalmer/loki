// loki/csg/export.odin:
// Mesh batching for sdl:g3d (12-float interleaved vertex arrays + indices,
// grouped by material name) plus Wavefront .obj and binary .stl exporters.
package loki_csg

import "base:runtime"
import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

Mesh_Part :: struct {
	material:  string,
	vertices:  [dynamic]f32, // 12 floats per vertex: x y z nx ny nz u v r g b a
	indices:   [dynamic]i32,
	verts:     int,
	triangles: int,
}

@(private)
mesh_part_destroy :: proc(p: ^Mesh_Part) {
	delete(p.vertices)
	delete(p.indices)
}

@(private)
mesh_parts_destroy :: proc(parts: ^[dynamic]Mesh_Part) {
	for &p in parts^ do mesh_part_destroy(&p)
	delete(parts^)
}

// Emits a polygon as fan triangles into a Mesh_Part (all CSG / clipped polygons are convex).
@(private)
append_poly_to_part :: proc(mp: ^Mesh_Part, p: Polygon) {
	n := len(p.verts)
	if n < 3 do return
	base := i32(mp.verts)
	for v in p.verts {
		append(&mp.vertices,
			f32(v.pos.x), f32(v.pos.y), f32(v.pos.z),
			f32(v.normal.x), f32(v.normal.y), f32(v.normal.z),
			f32(v.uv.x), f32(v.uv.y),
			v.color[0], v.color[1], v.color[2], v.color[3],
		)
		mp.verts += 1
	}
	tris := make([dynamic][3]int, 0, n, context.temp_allocator)
	triangulate(p.verts[:], &tris)
	for t in tris {
		append(&mp.indices, base + i32(t[0]), base + i32(t[1]), base + i32(t[2]))
		mp.triangles += 1
	}
}

// Groups polygons by material name into g3d-ready Mesh_Parts (sorted deterministically by material).
@(private)
build_mesh_parts :: proc(polys: []Polygon, alloc := context.temp_allocator) -> [dynamic]Mesh_Part {
	by_mat := make(map[string]int, 8, context.temp_allocator)
	parts := make([dynamic]Mesh_Part, 0, 8, alloc)
	for p in polys {
		mat := p.material if p.material != "" else "default"
		idx, ok := by_mat[mat]
		if !ok {
			idx = len(parts)
			by_mat[mat] = idx
			append(&parts, Mesh_Part{
				material = mat,
				vertices = make([dynamic]f32, 0, 128, alloc),
				indices  = make([dynamic]i32, 0, 64, alloc),
			})
		}
		append_poly_to_part(&parts[idx], p)
	}
	slice.sort_by(parts[:], proc(a, b: Mesh_Part) -> bool {
		return a.material < b.material
	})
	return parts
}

// Flattens all polygons into one single g3d-ready Mesh_Part.
@(private)
build_flat_mesh :: proc(polys: []Polygon, alloc := context.temp_allocator) -> Mesh_Part {
	mp := Mesh_Part{
		material = "default",
		vertices = make([dynamic]f32, 0, len(polys) * 48, alloc),
		indices  = make([dynamic]i32, 0, len(polys) * 6, alloc),
	}
	for p in polys do append_poly_to_part(&mp, p)
	return mp
}

// Writes polygons to a Wavefront .obj file with material groups (`g` / `usemtl`).
@(private)
export_obj_file :: proc(polys: []Polygon, path: string) -> string {
	parts := build_mesh_parts(polys, context.temp_allocator)
	sb := strings.builder_make(0, 4096, context.temp_allocator)
	strings.write_string(&sb, "# Exported by loki:csg\n")

	// Emit all vertex positions, UVs, and normals first, then material-grouped faces
	v_off := 1
	for part in parts {
		if part.triangles == 0 do continue
		fmt.sbprintf(&sb, "\ng %s\nusemtl %s\n", part.material, part.material)
		for k in 0 ..< part.verts {
			b := k * 12
			fmt.sbprintf(&sb, "v %.6f %.6f %.6f\n", part.vertices[b + 0], part.vertices[b + 1], part.vertices[b + 2])
			fmt.sbprintf(&sb, "vn %.6f %.6f %.6f\n", part.vertices[b + 3], part.vertices[b + 4], part.vertices[b + 5])
			fmt.sbprintf(&sb, "vt %.6f %.6f\n", part.vertices[b + 6], part.vertices[b + 7])
		}
		for t := 0; t < len(part.indices); t += 3 {
			i0 := int(part.indices[t + 0]) + v_off
			i1 := int(part.indices[t + 1]) + v_off
			i2 := int(part.indices[t + 2]) + v_off
			fmt.sbprintf(&sb, "f %d/%d/%d %d/%d/%d %d/%d/%d\n", i0, i0, i0, i1, i1, i1, i2, i2, i2)
		}
		v_off += part.verts
	}

	if err := os.write_entire_file(path, transmute([]u8)strings.to_string(sb)); err != nil {
		return fmt.tprintf("failed to write %s", path)
	}
	return ""
}

// Writes polygons to a standard Binary STL file (ready for 3D printing slicers & CAD tools).
@(private)
export_stl_file :: proc(polys: []Polygon, path: string) -> string {
	mp := build_flat_mesh(polys, context.temp_allocator)
	tri_count := u32(mp.triangles)
	total_bytes := 84 + int(tri_count) * 50
	buf := make([]u8, total_bytes, context.temp_allocator)

	header := "loki:csg binary STL export"
	copy(buf[:len(header)], header)
	endian.put_u32(buf[80:84], .Little, tri_count)

	put_f32 :: #force_inline proc(dst: []u8, x: f32) {
		endian.put_u32(dst, .Little, transmute(u32)x)
	}

	off := 84
	{
		corner :: proc(mp: ^Mesh_Part, i: int) -> Vec3 {
			at := int(mp.indices[i]) * 12
			return {f64(mp.vertices[at]), f64(mp.vertices[at + 1]), f64(mp.vertices[at + 2])}
		}
		for k := 0; k < len(mp.indices); k += 3 {
			v0, v1, v2 := corner(&mp, k), corner(&mp, k + 1), corner(&mp, k + 2)
			fn := v3_norm(v3_cross(v1 - v0, v2 - v0))
			put_f32(buf[off + 0  : off + 4],  f32(fn.x))
			put_f32(buf[off + 4  : off + 8],  f32(fn.y))
			put_f32(buf[off + 8  : off + 12], f32(fn.z))
			put_f32(buf[off + 12 : off + 16], f32(v0.x))
			put_f32(buf[off + 16 : off + 20], f32(v0.y))
			put_f32(buf[off + 20 : off + 24], f32(v0.z))
			put_f32(buf[off + 24 : off + 28], f32(v1.x))
			put_f32(buf[off + 28 : off + 32], f32(v1.y))
			put_f32(buf[off + 32 : off + 36], f32(v1.z))
			put_f32(buf[off + 36 : off + 40], f32(v2.x))
			put_f32(buf[off + 40 : off + 44], f32(v2.y))
			put_f32(buf[off + 44 : off + 48], f32(v2.z))
			buf[off + 48] = 0
			buf[off + 49] = 0
			off += 50
		}
	}

	if err := os.write_entire_file(path, buf); err != nil {
		return fmt.tprintf("failed to write %s", path)
	}
	return ""
}
