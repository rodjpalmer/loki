// loki/csg/module.odin:
// Loki module `import "loki:csg";` exposing:
// - OpenSCAD-inspired CSG modeling (primitives, 2D->3D extrude/revolve, pipeable
//   transforms, f64 BSP booleans, 3D convex hull)
// - Quake / TrenchBroom .map loader (Valve 220 & Standard Quake, tool textures,
//   optional CSG brush union, entities & brush solids)
// - Direct g3d-ready MeshData extraction (`g3d.mesh(p.vertices, p.indices)`)
// - Wavefront .obj and binary .stl exporters
// - Exact raycasting (Solid & Map), convex-brush sphere collision, Quake-style
//   capsule move_and_slide with stair step-up, and trigger volume queries
package loki_csg

import "base:runtime"
import "core:math"
import "core:strings"
import "core:sync"
import loki ".."

MODULE :: `
// loki:csg - OpenSCAD-inspired CSG modeling + Quake/TrenchBroom .map loader,
// raycasting, Quake-style slide collision, and .obj / binary .stl export.

class Solid {
    int   id;
    int   polygons;
    float min_x;
    float min_y;
    float min_z;
    float max_x;
    float max_y;
    float max_z;
}

// g3d-ready mesh part: pass vertices & indices straight into g3d.mesh(p.vertices, p.indices).
class MeshData {
    string  material;
    float[] vertices;     // 12 floats per vertex: x y z nx ny nz u v r g b a
    int[]   indices;
    int     vertex_count;
    int     triangle_count;
}

class Map {
    int   id;
    int   entity_count;
    int   brush_count;
    float scale;
    float min_x;
    float min_y;
    float min_z;
    float max_x;
    float max_y;
    float max_z;
}

class Entity {
    int               index;
    string            classname;
    float             x;
    float             y;
    float             z;
    float             angle;
    bool              has_brushes;
    int               brush_count;
    float             min_x;
    float             min_y;
    float             min_z;
    float             max_x;
    float             max_y;
    float             max_z;
    map[string]string props;
}

class Hit {
    bool   hit;
    float  t;
    float  x;
    float  y;
    float  z;
    float  nx;
    float  ny;
    float  nz;
    string material;
    int    entity_index;
    int    brush_index;
}

class Slide {
    float  x;
    float  y;
    float  z;
    float  vx;
    float  vy;
    float  vz;
    bool   on_ground;
    bool   on_wall;
    bool   on_ceiling;
    float  nx;
    float  ny;
    float  nz;
    string hit_material;
}

// --- OpenSCAD 3D Primitives ---
extern Solid   box(float w, float h, float d, string material = "default");
extern Solid   cube(float size, string material = "default");
extern Solid   sphere(float radius, int segments = 16, string material = "default");
extern Solid   cylinder(float radius, float height, int segments = 20, string material = "default");
extern Solid   frustum(float r_bottom, float r_top, float height, int segments = 20, string material = "default");
extern Solid   cone(float radius, float height, int segments = 20, string material = "default");
extern Solid   torus(float radius, float tube, int segments = 20, int sides = 12, string material = "default");
extern Solid   prism(float radius, float height, int sides = 6, string material = "default");
extern Solid   polyhedron(float[] points, int[] faces, int[] face_sizes, string material = "default");
extern Solid   from_planes(float[] planes, string material = "default", float uv_scale = 1.0);

// --- 2D Shapes & Extrude / Revolve ---
extern float[] circle(float radius, int segments = 24);
extern float[] rect(float w, float h);
extern Solid   linear_extrude(float[] points2d, float height, float twist = 0.0, float scale_top = 1.0, int slices = 1, string material = "default");
extern Solid   rotate_extrude(float[] points2d, float angle = 360.0, int segments = 24, string material = "default");

// --- Pipeable Transforms ---
extern Solid   translate(Solid s, float x, float y, float z);
extern Solid   rotate(Solid s, float pitch, float yaw, float roll);
extern Solid   scale(Solid s, float k);
extern Solid   scale_xyz(Solid s, float sx, float sy, float sz);
extern Solid   mirror(Solid s, float nx, float ny, float nz);
extern Solid   paint(Solid s, string material, int r = 255, int g = 255, int b = 255, int a = 255);
extern Solid   box_uv(Solid s, float scale = 1.0);

// --- CSG Booleans & Convex Hull ---
extern Solid   shape_union(Solid a, Solid b);
extern Solid   difference(Solid a, Solid b);
extern Solid   intersection(Solid a, Solid b);
extern Solid   shape_union_all(Solid[] solids);
extern Solid   hull(Solid[] solids);
extern Solid   simplify(Solid s);
extern void    free_solid(Solid s);

// --- g3d MeshData Extraction & .obj / Binary .stl Export ---
extern MeshData[] to_parts(Solid s);
extern MeshData   to_mesh_data(Solid s);
extern void!      export_obj(Solid s, string path);
extern void!      export_stl(Solid s, string path);

// --- Quake / TrenchBroom .map Loader ---
extern Map!       load_map(string path, float scale = 0.03125, float tex_size = 64.0, bool csg_merge = false);
extern Map!       parse_map(string text, float scale = 0.03125, float tex_size = 64.0, bool csg_merge = false);
extern void       free_map(Map m);
extern Entity[]   map_entities(Map m, string classname = "");
extern MeshData[] map_parts(Map m, int entity_index = 0);
extern Solid      map_entity_solid(Map m, int entity_index = 0);
extern void!      export_map_obj(Map m, string path, int entity_index = -1);
extern void!      export_map_stl(Map m, string path, int entity_index = -1);

// --- Raycast & Collision Physics ---
extern Hit        raycast_solid(Solid s, float ox, float oy, float oz, float dx, float dy, float dz, float max_dist = 1000.0);
extern Hit        collide_solid(Solid s, float x, float y, float z, float radius);
extern Slide      slide_solid(Solid s, float x, float y, float z, float vx, float vy, float vz, float radius, float height, float dt, float step_height = 0.5);
extern bool       contains(Solid s, float x, float y, float z);
extern Hit        raycast_map(Map m, float ox, float oy, float oz, float dx, float dy, float dz, float max_dist = 1000.0, bool include_triggers = false);
extern Hit        collide_sphere(Map m, float x, float y, float z, float radius);
extern Slide      move_and_slide(Map m, float x, float y, float z, float vx, float vy, float vz, float radius, float height, float dt, float step_height = 0.5);
extern int[]      triggers_at(Map m, float x, float y, float z, float radius);
`

// --- Registry State ---------------------------------------------------------

@(private)
Registry :: struct {
	lock:   sync.Mutex,
	// Each stays where it is: another thread may add one while this one is in use
	solids: [dynamic]^Solid_Data,
	maps:   [dynamic]^Map_Data,
}

@(private) reg: ^Registry
@(private) reg_making: sync.Mutex

@(private)
ensure_reg :: proc() -> ^Registry {
	sync.mutex_lock(&reg_making)
	defer sync.mutex_unlock(&reg_making)
	if reg != nil do return reg
	a := runtime.heap_allocator()
	r := new(Registry, a)
	r.solids = make([dynamic]^Solid_Data, 1, 32, a) // 1-indexed so id 0 is invalid
	r.maps   = make([dynamic]^Map_Data, 1, 8, a)
	reg = r
	return r
}

register :: proc(vm: ^loki.VM) {
	ensure_reg()
	loki.vm_add_module(vm, "loki:csg", MODULE, "loki_csg")
	bind_natives(vm)
}

shutdown :: proc() {
	if reg == nil do return
	a := runtime.heap_allocator()
	for sd in reg.solids {
		if sd == nil do continue
		if sd.used {
			solid_destroy(sd)
			loki.owner_free(sd.owner)
		}
		free(sd, a)
	}
	delete(reg.solids)
	for md in reg.maps {
		if md == nil do continue
		if md.used do map_data_destroy(md)
		free(md, a)
	}
	delete(reg.maps)
	free(reg, a)
	reg = nil
}

@(private)
alloc_solid :: proc(vm: ^loki.VM, polys: [dynamic]Polygon) -> (id: int, mn, mx: Vec3) {
	r := ensure_reg()
	mn, mx = compute_aabb(polys[:])
	sd := Solid_Data{
		used     = true,
		polys    = polys,
		aabb_min = mn,
		aabb_max = mx,
		owner    = loki.owner_make(vm),
		thread   = sync.current_thread_id(),
	}
	sync.mutex_lock(&r.lock)
	defer sync.mutex_unlock(&r.lock)
	for slot, i in r.solids {
		if slot != nil && !slot.used {
			slot^ = sd
			return i, mn, mx
		}
	}
	id = len(r.solids)
	append(&r.solids, new_clone(sd, runtime.heap_allocator()))
	return id, mn, mx
}

@(private)
handle_id :: proc(v: loki.Value) -> int {
	x, ok := loki.struct_field(v, "id")
	return int(loki.as_int(x)) if ok else 0
}

// A solid may be used while the lock is free, so only the thread that made it can
// use it: another could free it meanwhile.
@(private)
same_thread :: proc(vm: ^loki.VM, thread: int) -> bool {
	if thread == sync.current_thread_id() do return true
	loki.vm_raise(vm, "a solid or map of loki:csg can only be used by the function that made it, spawned or not: send its MeshData instead")
	return false
}

@(private)
get_solid :: proc(vm: ^loki.VM, v: loki.Value) -> ^Solid_Data {
	if reg == nil do return nil
	id := handle_id(v)
	sync.mutex_lock(&reg.lock)
	defer sync.mutex_unlock(&reg.lock)
	if id <= 0 || id >= len(reg.solids) do return nil
	sd := reg.solids[id]
	if !sd.used || !loki.vm_may_use(vm, sd.owner) || !same_thread(vm, sd.thread) do return nil
	return sd
}

@(private)
get_map :: proc(vm: ^loki.VM, v: loki.Value) -> ^Map_Data {
	if reg == nil do return nil
	id := handle_id(v)
	sync.mutex_lock(&reg.lock)
	defer sync.mutex_unlock(&reg.lock)
	if id <= 0 || id >= len(reg.maps) do return nil
	md := reg.maps[id]
	if !md.used || !loki.vm_may_use(vm, md.owner) || !same_thread(vm, md.thread) do return nil
	return md
}

@(private)
make_solid_val :: proc(vm: ^loki.VM, id, npolys: int, mn, mx: Vec3) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_csg.Solid")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	loki.struct_set(v, "polygons", loki.int_value(i64(npolys)))
	loki.struct_set(v, "min_x", loki.float_value(mn.x))
	loki.struct_set(v, "min_y", loki.float_value(mn.y))
	loki.struct_set(v, "min_z", loki.float_value(mn.z))
	loki.struct_set(v, "max_x", loki.float_value(mx.x))
	loki.struct_set(v, "max_y", loki.float_value(mx.y))
	loki.struct_set(v, "max_z", loki.float_value(mx.z))
	return v
}

@(private)
wrap_solid :: proc(vm: ^loki.VM, polys: [dynamic]Polygon) -> loki.Value {
	n := len(polys)
	id, mn, mx := alloc_solid(vm, polys)
	return make_solid_val(vm, id, n, mn, mx)
}

@(private)
make_mesh_data_val :: proc(vm: ^loki.VM, mp: Mesh_Part) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_csg.MeshData")
	loki.struct_set(v, "material", loki.vm_string(vm, mp.material))
	fv := make([]loki.Value, len(mp.vertices), context.temp_allocator)
	for x, i in mp.vertices do fv[i] = loki.float_value(f64(x))
	iv := make([]loki.Value, len(mp.indices), context.temp_allocator)
	for x, i in mp.indices do iv[i] = loki.int_value(i64(x))
	loki.struct_set(v, "vertices", loki.vm_new_slice(vm, "float", fv))
	loki.struct_set(v, "indices", loki.vm_new_slice(vm, "int", iv))
	loki.struct_set(v, "vertex_count", loki.int_value(i64(mp.verts)))
	loki.struct_set(v, "triangle_count", loki.int_value(i64(mp.triangles)))
	return v
}

@(private)
make_parts_slice_val :: proc(vm: ^loki.VM, parts: []Mesh_Part) -> loki.Value {
	vals := make([]loki.Value, len(parts), context.temp_allocator)
	for p, i in parts do vals[i] = make_mesh_data_val(vm, p)
	return loki.vm_new_slice(vm, "loki_csg.MeshData", vals)
}

@(private)
make_map_val :: proc(vm: ^loki.VM, id: int, m: ^Map_Data) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_csg.Map")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	loki.struct_set(v, "entity_count", loki.int_value(i64(len(m.entities))))
	loki.struct_set(v, "brush_count", loki.int_value(i64(len(m.brushes))))
	loki.struct_set(v, "scale", loki.float_value(m.scale))
	loki.struct_set(v, "min_x", loki.float_value(m.aabb_min.x))
	loki.struct_set(v, "min_y", loki.float_value(m.aabb_min.y))
	loki.struct_set(v, "min_z", loki.float_value(m.aabb_min.z))
	loki.struct_set(v, "max_x", loki.float_value(m.aabb_max.x))
	loki.struct_set(v, "max_y", loki.float_value(m.aabb_max.y))
	loki.struct_set(v, "max_z", loki.float_value(m.aabb_max.z))
	return v
}

@(private)
make_hit_val :: proc(vm: ^loki.VM, h: Ray_Hit) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_csg.Hit")
	loki.struct_set(v, "hit", loki.bool_value(h.hit))
	loki.struct_set(v, "t", loki.float_value(h.t))
	loki.struct_set(v, "x", loki.float_value(h.pos.x))
	loki.struct_set(v, "y", loki.float_value(h.pos.y))
	loki.struct_set(v, "z", loki.float_value(h.pos.z))
	loki.struct_set(v, "nx", loki.float_value(h.normal.x))
	loki.struct_set(v, "ny", loki.float_value(h.normal.y))
	loki.struct_set(v, "nz", loki.float_value(h.normal.z))
	loki.struct_set(v, "material", loki.vm_string(vm, h.material))
	loki.struct_set(v, "entity_index", loki.int_value(i64(h.entity_index)))
	loki.struct_set(v, "brush_index", loki.int_value(i64(h.brush_index)))
	return v
}

@(private)
make_slide_val :: proc(vm: ^loki.VM, sl: Slide_Result) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_csg.Slide")
	loki.struct_set(v, "x", loki.float_value(sl.pos.x))
	loki.struct_set(v, "y", loki.float_value(sl.pos.y))
	loki.struct_set(v, "z", loki.float_value(sl.pos.z))
	loki.struct_set(v, "vx", loki.float_value(sl.vel.x))
	loki.struct_set(v, "vy", loki.float_value(sl.vel.y))
	loki.struct_set(v, "vz", loki.float_value(sl.vel.z))
	loki.struct_set(v, "on_ground", loki.bool_value(sl.on_ground))
	loki.struct_set(v, "on_wall", loki.bool_value(sl.on_wall))
	loki.struct_set(v, "on_ceiling", loki.bool_value(sl.on_ceiling))
	loki.struct_set(v, "nx", loki.float_value(sl.hit_normal.x))
	loki.struct_set(v, "ny", loki.float_value(sl.hit_normal.y))
	loki.struct_set(v, "nz", loki.float_value(sl.hit_normal.z))
	loki.struct_set(v, "hit_material", loki.vm_string(vm, sl.hit_material))
	return v
}

@(private)
alloc_map :: proc(m: Map_Data) -> (int, ^Map_Data) {
	m := m
	m.thread = sync.current_thread_id()
	r := ensure_reg()
	sync.mutex_lock(&r.lock)
	defer sync.mutex_unlock(&r.lock)
	for slot, i in r.maps {
		if slot != nil && !slot.used {
			slot^ = m
			return i, slot
		}
	}
	id := len(r.maps)
	append(&r.maps, new_clone(m, runtime.heap_allocator()))
	return id, r.maps[id]
}

@(private)
collect_map_polys :: proc(m: ^Map_Data, entity_index: int, alloc := context.temp_allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, 64, alloc)
	if entity_index < 0 {
		for &e in m.entities {
			for p in e.vis_polys do append(&out, poly_clone(p, alloc))
		}
	} else if entity_index < len(m.entities) {
		for p in m.entities[entity_index].vis_polys do append(&out, poly_clone(p, alloc))
	}
	return out
}

@(private)
parse_2d_points :: proc(val: loki.Value) -> []Vec2 {
	sl := loki.as_slice(val)
	n := len(sl) / 2
	pts := make([]Vec2, n, context.temp_allocator)
	for i in 0 ..< n {
		pts[i] = {loki.as_float(sl[i * 2]), loki.as_float(sl[i * 2 + 1])}
	}
	return pts
}

// --- Native Bindings --------------------------------------------------------

@(private)
bind_natives :: proc(vm: ^loki.VM) {
	f :: proc(v: loki.Value) -> f64 { return loki.as_float(v) }
	bind :: proc(vm: ^loki.VM, name: string, p: loki.Native_Proc) {
		loki.vm_bind(vm, name, p)
	}

	// --- 3D Primitives ---
	bind(vm, "loki_csg.box", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return wrap_solid(vm, prim_box(f(a[0]), f(a[1]), f(a[2]), loki.as_string(a[3])))
	})
	bind(vm, "loki_csg.cube", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := f(a[0])
		return wrap_solid(vm, prim_box(s, s, s, loki.as_string(a[1])))
	})
	bind(vm, "loki_csg.sphere", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return wrap_solid(vm, prim_sphere(f(a[0]), int(a[1].i), loki.as_string(a[2])))
	})
	bind(vm, "loki_csg.cylinder", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := f(a[0])
		return wrap_solid(vm, prim_cylinder(r, r, f(a[1]), int(a[2].i), loki.as_string(a[3])))
	})
	bind(vm, "loki_csg.frustum", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return wrap_solid(vm, prim_cylinder(f(a[0]), f(a[1]), f(a[2]), int(a[3].i), loki.as_string(a[4])))
	})
	bind(vm, "loki_csg.cone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return wrap_solid(vm, prim_cylinder(f(a[0]), 0.0, f(a[1]), int(a[2].i), loki.as_string(a[3])))
	})
	bind(vm, "loki_csg.torus", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return wrap_solid(vm, prim_torus(f(a[0]), f(a[1]), int(a[2].i), int(a[3].i), loki.as_string(a[4])))
	})
	bind(vm, "loki_csg.prism", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := f(a[0])
		return wrap_solid(vm, prim_cylinder(r, r, f(a[1]), int(a[2].i), loki.as_string(a[3])))
	})
	bind(vm, "loki_csg.polyhedron", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		pts_sl := loki.as_slice(a[0])
		f_sl := loki.as_slice(a[1])
		sz_sl := loki.as_slice(a[2])
		mat := loki.as_string(a[3])
		npts := len(pts_sl) / 3
		pts := make([]Vec3, npts, context.temp_allocator)
		for i in 0 ..< npts {
			pts[i] = {loki.as_float(pts_sl[i*3]), loki.as_float(pts_sl[i*3+1]), loki.as_float(pts_sl[i*3+2])}
		}
		alloc := runtime.heap_allocator()
		out := make([dynamic]Polygon, 0, len(sz_sl), alloc)
		cursor := 0
		for szv in sz_sl {
			cnt := int(loki.as_int(szv))
			if cnt < 3 || cursor + cnt > len(f_sl) {
				cursor += max(cnt, 0)
				continue
			}
			vs := make([dynamic]Vertex, 0, cnt, context.temp_allocator)
			valid := true
			for k in 0 ..< cnt {
				idx := int(loki.as_int(f_sl[cursor + k]))
				if idx < 0 || idx >= npts { valid = false; break }
				append(&vs, Vertex{pos = pts[idx], color = {1, 1, 1, 1}})
			}
			cursor += cnt
			if valid && len(vs) >= 3 {
				if pl, ok := plane_from_points(vs[0].pos, vs[1].pos, vs[2].pos); ok {
					for &v in vs {
						v.normal = pl.n
						v.uv = box_uv_for(v.pos, pl.n)
					}
					if p, pok := poly_make(vs[:], mat, alloc); pok do append(&out, p)
				}
			}
		}
		return wrap_solid(vm, out)
	})
	bind(vm, "loki_csg.from_planes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sl := loki.as_slice(a[0])
		n := len(sl) / 4
		planes := make([]Plane, n, context.temp_allocator)
		for i in 0 ..< n {
			nv := Vec3{loki.as_float(sl[i*4]), loki.as_float(sl[i*4+1]), loki.as_float(sl[i*4+2])}
			w := loki.as_float(sl[i*4+3])
			l := v3_len(nv)
			if l > 1e-12 {
				planes[i] = Plane{n = nv / l, w = w / l}
			} else {
				planes[i] = Plane{n = {0, 1, 0}, w = w}
			}
		}
		uv_sc := f(a[2])
		if uv_sc <= 0 do uv_sc = 1.0
		return wrap_solid(vm, build_solid_from_planes(planes, loki.as_string(a[1]), uv_sc))
	})

	// --- 2D Shapes & Extrude / Revolve ---
	bind(vm, "loki_csg.circle", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := abs(f(a[0]))
		segs := clamp(int(a[1].i), 3, 128)
		vals := make([]loki.Value, segs * 2, context.temp_allocator)
		for i in 0 ..< segs {
			ang := f64(i) / f64(segs) * 2.0 * math.PI
			vals[i * 2] = loki.float_value(math.cos(ang) * r)
			vals[i * 2 + 1] = loki.float_value(math.sin(ang) * r)
		}
		return loki.vm_new_slice(vm, "float", vals)
	})
	bind(vm, "loki_csg.rect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		hx := abs(f(a[0])) * 0.5
		hy := abs(f(a[1])) * 0.5
		vals := [8]loki.Value{
			loki.float_value(-hx), loki.float_value(-hy),
			loki.float_value( hx), loki.float_value(-hy),
			loki.float_value( hx), loki.float_value( hy),
			loki.float_value(-hx), loki.float_value( hy),
		}
		return loki.vm_new_slice(vm, "float", vals[:])
	})
	bind(vm, "loki_csg.linear_extrude", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		pts := parse_2d_points(a[0])
		return wrap_solid(vm, prim_linear_extrude(pts, f(a[1]), f(a[2]), f(a[3]), int(a[4].i), loki.as_string(a[5])))
	})
	bind(vm, "loki_csg.rotate_extrude", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		pts := parse_2d_points(a[0])
		return wrap_solid(vm, prim_rotate_extrude(pts, f(a[1]), int(a[2].i), loki.as_string(a[3])))
	})

	// --- Pipeable Transforms ---
	bind(vm, "loki_csg.translate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		return wrap_solid(vm, transform_polys(sd.polys[:], mat4_translate(f(a[1]), f(a[2]), f(a[3]))))
	})
	bind(vm, "loki_csg.rotate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		return wrap_solid(vm, transform_polys(sd.polys[:], mat4_rotate_deg(f(a[1]), f(a[2]), f(a[3]))))
	})
	bind(vm, "loki_csg.scale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		k := f(a[1])
		return wrap_solid(vm, transform_polys(sd.polys[:], mat4_scale(k, k, k)))
	})
	bind(vm, "loki_csg.scale_xyz", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		return wrap_solid(vm, transform_polys(sd.polys[:], mat4_scale(f(a[1]), f(a[2]), f(a[3]))))
	})
	bind(vm, "loki_csg.mirror", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		return wrap_solid(vm, transform_polys(sd.polys[:], mat4_mirror(f(a[1]), f(a[2]), f(a[3]))))
	})
	bind(vm, "loki_csg.paint", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		alloc := runtime.heap_allocator()
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, alloc))
		mat := loki.as_string(a[1])
		col := [4]f32{
			f32(clamp(a[2].i, 0, 255)) / 255.0,
			f32(clamp(a[3].i, 0, 255)) / 255.0,
			f32(clamp(a[4].i, 0, 255)) / 255.0,
			f32(clamp(a[5].i, 0, 255)) / 255.0,
		}
		out := make([dynamic]Polygon, 0, len(sd.polys), alloc)
		for p in sd.polys {
			np := poly_clone(p, alloc)
			if mat != "" {
				delete(np.material, alloc)
				np.material = strings.clone(mat, alloc)
			}
			for &v in np.verts do v.color = col
			append(&out, np)
		}
		return wrap_solid(vm, out)
	})
	bind(vm, "loki_csg.box_uv", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		alloc := runtime.heap_allocator()
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, alloc))
		sc := f(a[1])
		if sc <= 0 do sc = 1.0
		out := make([dynamic]Polygon, 0, len(sd.polys), alloc)
		for p in sd.polys {
			np := poly_clone(p, alloc)
			for &v in np.verts do v.uv = box_uv_for(v.pos, np.plane.n, sc)
			append(&out, np)
		}
		return wrap_solid(vm, out)
	})

	// --- CSG Booleans & Convex Hull ---
	bind(vm, "loki_csg.shape_union", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sa, sb := get_solid(vm, a[0]), get_solid(vm, a[1])
		ap := sa.polys[:] if sa != nil else nil
		bp := sb.polys[:] if sb != nil else nil
		return wrap_solid(vm, csg_boolean(ap, bp, .Union, runtime.heap_allocator()))
	})
	bind(vm, "loki_csg.difference", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sa, sb := get_solid(vm, a[0]), get_solid(vm, a[1])
		ap := sa.polys[:] if sa != nil else nil
		bp := sb.polys[:] if sb != nil else nil
		return wrap_solid(vm, csg_boolean(ap, bp, .Difference, runtime.heap_allocator()))
	})
	bind(vm, "loki_csg.intersection", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sa, sb := get_solid(vm, a[0]), get_solid(vm, a[1])
		ap := sa.polys[:] if sa != nil else nil
		bp := sb.polys[:] if sb != nil else nil
		return wrap_solid(vm, csg_boolean(ap, bp, .Intersection, runtime.heap_allocator()))
	})
	bind(vm, "loki_csg.shape_union_all", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sl := loki.as_slice(a[0])
		alloc := runtime.heap_allocator()
		acc := make([dynamic]Polygon, 0, 32, alloc)
		for item in sl {
			sd := get_solid(vm, item)
			if sd == nil || len(sd.polys) == 0 do continue
			if len(acc) == 0 {
				for p in sd.polys do append(&acc, poly_clone(p, alloc))
			} else {
				merged := csg_boolean(acc[:], sd.polys[:], .Union, alloc)
				polys_destroy(&acc, alloc)
				acc = merged
			}
		}
		return wrap_solid(vm, acc)
	})
	bind(vm, "loki_csg.hull", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sl := loki.as_slice(a[0])
		pts := make([dynamic]Vec3, 0, 64, context.temp_allocator)
		mat := "default"
		for item in sl {
			sd := get_solid(vm, item)
			if sd == nil do continue
			for p in sd.polys {
				if mat == "default" && p.material != "" do mat = p.material
				for v in p.verts do append(&pts, v.pos)
			}
		}
		return wrap_solid(vm, csg_convex_hull(pts[:], mat))
	})
	bind(vm, "loki_csg.simplify", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, runtime.heap_allocator()))
		return wrap_solid(vm, simplify(sd.polys[:], runtime.heap_allocator()))
	})
	bind(vm, "loki_csg.free_solid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if reg == nil do return {}
		id := handle_id(a[0])
		sync.mutex_lock(&reg.lock)
		defer sync.mutex_unlock(&reg.lock)
		if id > 0 && id < len(reg.solids) && reg.solids[id].used && loki.vm_may_use(vm, reg.solids[id].owner) && same_thread(vm, reg.solids[id].thread) {
			solid_destroy(reg.solids[id])
			loki.owner_free(reg.solids[id].owner)
			reg.solids[id]^ = {}
		}
		return {}
	})

	// --- g3d MeshData & Exports ---
	bind(vm, "loki_csg.to_parts", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return make_parts_slice_val(vm, nil)
		parts := build_mesh_parts(seal(sd.polys[:]), context.temp_allocator)
		return make_parts_slice_val(vm, parts[:])
	})
	bind(vm, "loki_csg.to_mesh_data", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return make_mesh_data_val(vm, Mesh_Part{material = "default"})
		mp := build_flat_mesh(seal(sd.polys[:]), context.temp_allocator)
		return make_mesh_data_val(vm, mp)
	})
	bind(vm, "loki_csg.export_obj", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return loki.vm_fail(vm, .Invalid, "export_obj: invalid solid")
		path := loki.as_string(a[1])
		real, ok := loki.vm_path(vm, path, .Fs_Mutate)
		if !ok do return loki.vm_path_denied(vm, path)
		if err := export_obj_file(seal(sd.polys[:]), real); err != "" {
			return loki.vm_fail(vm, .Failed, "export_obj: %s", err)
		}
		return {}
	})
	bind(vm, "loki_csg.export_stl", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return loki.vm_fail(vm, .Invalid, "export_stl: invalid solid")
		path := loki.as_string(a[1])
		real, ok := loki.vm_path(vm, path, .Fs_Mutate)
		if !ok do return loki.vm_path_denied(vm, path)
		if err := export_stl_file(seal(sd.polys[:]), real); err != "" {
			return loki.vm_fail(vm, .Failed, "export_stl: %s", err)
		}
		return {}
	})

	// --- Quake / TrenchBroom .map Loader ---
	bind(vm, "loki_csg.load_map", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		path := loki.as_string(a[0])
		real, ok := loki.vm_path(vm, path, .Fs_Open)
		if !ok do return loki.vm_path_denied(vm, path)
		bytes, rerr := loki.vm_file_read(vm, real, context.temp_allocator)
		if rerr != nil {
			return loki.vm_fail(vm, .NotFound, "load_map: cannot read %s", path)
		}
		m, perr := parse_map_text(string(bytes), f(a[1]), f(a[2]), a[3].b, loki.owner_make(vm))
		if perr != "" do return loki.vm_fail(vm, .Invalid, "%s", perr)
		id, md := alloc_map(m)
		return make_map_val(vm, id, md)
	})
	bind(vm, "loki_csg.parse_map", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m, perr := parse_map_text(loki.as_string(a[0]), f(a[1]), f(a[2]), a[3].b, loki.owner_make(vm))
		if perr != "" do return loki.vm_fail(vm, .Invalid, "%s", perr)
		id, md := alloc_map(m)
		return make_map_val(vm, id, md)
	})
	bind(vm, "loki_csg.free_map", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if reg == nil do return {}
		id := handle_id(a[0])
		sync.mutex_lock(&reg.lock)
		defer sync.mutex_unlock(&reg.lock)
		if id > 0 && id < len(reg.maps) && reg.maps[id].used && loki.vm_may_use(vm, reg.maps[id].owner) && same_thread(vm, reg.maps[id].thread) {
			map_data_destroy(reg.maps[id])
		}
		return {}
	})
	bind(vm, "loki_csg.map_entities", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		filter := loki.as_string(a[1])
		vals := make([dynamic]loki.Value, 0, 16, context.temp_allocator)
		if m != nil {
			for &e in m.entities {
				if filter != "" && e.classname != filter do continue
				ev := loki.vm_new_struct(vm, "loki_csg.Entity")
				loki.struct_set(ev, "index", loki.int_value(i64(e.index)))
				loki.struct_set(ev, "classname", loki.vm_string(vm, e.classname))
				loki.struct_set(ev, "x", loki.float_value(e.origin.x))
				loki.struct_set(ev, "y", loki.float_value(e.origin.y))
				loki.struct_set(ev, "z", loki.float_value(e.origin.z))
				loki.struct_set(ev, "angle", loki.float_value(e.angle))
				loki.struct_set(ev, "has_brushes", loki.bool_value(len(e.brushes) > 0))
				loki.struct_set(ev, "brush_count", loki.int_value(i64(len(e.brushes))))
				loki.struct_set(ev, "min_x", loki.float_value(e.aabb_min.x))
				loki.struct_set(ev, "min_y", loki.float_value(e.aabb_min.y))
				loki.struct_set(ev, "min_z", loki.float_value(e.aabb_min.z))
				loki.struct_set(ev, "max_x", loki.float_value(e.aabb_max.x))
				loki.struct_set(ev, "max_y", loki.float_value(e.aabb_max.y))
				loki.struct_set(ev, "max_z", loki.float_value(e.aabb_max.z))
				pm := loki.vm_new_map(vm, "map[string]string")
				for k, pv in e.props {
					loki.map_set(vm, pm, loki.vm_string(vm, k), loki.vm_string(vm, pv))
				}
				loki.struct_set(ev, "props", pm)
				append(&vals, ev)
			}
		}
		return loki.vm_new_slice(vm, "loki_csg.Entity", vals[:])
	})
	bind(vm, "loki_csg.map_parts", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		if m == nil do return make_parts_slice_val(vm, nil)
		polys := collect_map_polys(m, int(a[1].i), context.temp_allocator)
		parts := build_mesh_parts(polys[:], context.temp_allocator)
		return make_parts_slice_val(vm, parts[:])
	})
	bind(vm, "loki_csg.map_entity_solid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		alloc := runtime.heap_allocator()
		if m == nil do return wrap_solid(vm, make([dynamic]Polygon, 0, alloc))
		polys := collect_map_polys(m, int(a[1].i), alloc)
		return wrap_solid(vm, polys)
	})
	bind(vm, "loki_csg.export_map_obj", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		if m == nil do return loki.vm_fail(vm, .Invalid, "export_map_obj: invalid map")
		path := loki.as_string(a[1])
		real, ok := loki.vm_path(vm, path, .Fs_Mutate)
		if !ok do return loki.vm_path_denied(vm, path)
		polys := collect_map_polys(m, int(a[2].i), context.temp_allocator)
		if err := export_obj_file(polys[:], real); err != "" {
			return loki.vm_fail(vm, .Failed, "export_map_obj: %s", err)
		}
		return {}
	})
	bind(vm, "loki_csg.export_map_stl", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		if m == nil do return loki.vm_fail(vm, .Invalid, "export_map_stl: invalid map")
		path := loki.as_string(a[1])
		real, ok := loki.vm_path(vm, path, .Fs_Mutate)
		if !ok do return loki.vm_path_denied(vm, path)
		polys := collect_map_polys(m, int(a[2].i), context.temp_allocator)
		if err := export_stl_file(polys[:], real); err != "" {
			return loki.vm_fail(vm, .Failed, "export_map_stl: %s", err)
		}
		return {}
	})

	// --- Raycast & Collision Physics ---
	bind(vm, "loki_csg.raycast_solid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		if sd == nil do return make_hit_val(vm, Ray_Hit{entity_index = -1, brush_index = -1})
		h := ray_vs_solid(sd, {f(a[1]), f(a[2]), f(a[3])}, {f(a[4]), f(a[5]), f(a[6])}, max(f(a[7]), 0.0))
		return make_hit_val(vm, h)
	})
	bind(vm, "loki_csg.collide_solid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		c := Vec3{f(a[1]), f(a[2]), f(a[3])}
		if sd == nil do return make_hit_val(vm, Ray_Hit{pos = c, entity_index = -1, brush_index = -1})
		np, hit, n, mat := resolve_sphere_solid(sd, c, max(f(a[4]), 0.0))
		return make_hit_val(vm, Ray_Hit{hit = hit, pos = np, normal = n, material = mat, entity_index = -1, brush_index = -1})
	})
	bind(vm, "loki_csg.slide_solid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		feet := Vec3{f(a[1]), f(a[2]), f(a[3])}
		vel := Vec3{f(a[4]), f(a[5]), f(a[6])}
		if sd == nil do return make_slide_val(vm, Slide_Result{pos = feet + vel * f(a[9]), vel = vel})
		return make_slide_val(vm, slide_vs_solid(sd, feet, vel, f(a[7]), f(a[8]), f(a[9]), f(a[10])))
	})
	bind(vm, "loki_csg.contains", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		sd := get_solid(vm, a[0])
		return loki.bool_value(sd != nil && is_inside(sd, {f(a[1]), f(a[2]), f(a[3])}))
	})
	bind(vm, "loki_csg.raycast_map", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		if m == nil do return make_hit_val(vm, Ray_Hit{entity_index = -1, brush_index = -1})
		h := raycast_map(m, {f(a[1]), f(a[2]), f(a[3])}, {f(a[4]), f(a[5]), f(a[6])}, max(f(a[7]), 0.0), a[8].b)
		return make_hit_val(vm, h)
	})
	bind(vm, "loki_csg.collide_sphere", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		c := Vec3{f(a[1]), f(a[2]), f(a[3])}
		if m == nil do return make_hit_val(vm, Ray_Hit{pos = c, entity_index = -1, brush_index = -1})
		np, hit, n, mat := resolve_sphere_map(m, c, max(f(a[4]), 0.01))
		return make_hit_val(vm, Ray_Hit{hit = hit, pos = np, normal = n, material = mat, entity_index = -1, brush_index = -1})
	})
	bind(vm, "loki_csg.move_and_slide", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		feet := Vec3{f(a[1]), f(a[2]), f(a[3])}
		vel := Vec3{f(a[4]), f(a[5]), f(a[6])}
		if m == nil do return make_slide_val(vm, Slide_Result{pos = feet, vel = vel})
		sl := move_and_slide_map(m, feet, vel, f(a[7]), f(a[8]), f(a[9]), f(a[10]))
		return make_slide_val(vm, sl)
	})
	bind(vm, "loki_csg.triggers_at", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		m := get_map(vm, a[0])
		if m == nil do return loki.vm_new_slice(vm, "int", nil)
		hits := triggers_at_map(m, {f(a[1]), f(a[2]), f(a[3])}, max(f(a[4]), 0.01))
		vals := make([]loki.Value, len(hits), context.temp_allocator)
		for idx, i in hits do vals[i] = loki.int_value(i64(idx))
		return loki.vm_new_slice(vm, "int", vals)
	})
}