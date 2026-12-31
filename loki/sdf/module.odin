// loki/sdf/module.odin:
// Loki module `import "loki:sdf";` exposing 3D Signed Distance Field sculpting,
// Surface Nets meshing with baked ambient occlusion & triplanar UVs, and fast
// native 4-bone Linear Blend Skinning (LBS) for seamless organic characters.
package loki_sdf

import "base:runtime"
import "core:math/linalg"
import "core:sync"
import loki ".."

MODULE :: `
// loki:sdf - 3D Signed Distance Fields, Surface Nets meshing & 4-bone skinning.

class Field {
    int id;
}

class MeshData {
    float[] vertices;     // 12 floats/vertex: x y z nx ny nz u v r g b a
    int[]   indices;
    int     vertex_count;
    int     triangle_count;
}

class Skin {
    int id;
    int vertex_count;
}

// Primitives
extern Field sphere(float radius);
extern Field ellipsoid(float rx, float ry, float rz);
extern Field box(float w, float h, float d, float round = 0.0);
extern Field capsule(float x1, float y1, float z1, float x2, float y2, float z2, float r1, float r2 = -1.0);
extern Field cylinder(float radius, float height, float round = 0.0);
extern Field torus(float radius, float tube);
extern Field plane(float nx, float ny, float nz, float offset = 0.0);

// Transforms & symmetry (pipeable with |>)
extern Field translate(Field f, float x, float y, float z);
extern Field rotate(Field f, float yaw, float pitch, float roll); // degrees, Ry*Rx*Rz
extern Field scale(Field f, float k);
extern Field mirror_x(Field f);
extern Field displace(Field f, float amp, float freq, int seed = 0);

// Booleans & blends (pipeable with |>)
extern Field unite(Field a, Field b);
extern Field subtract(Field a, Field b);
extern Field intersect(Field a, Field b);
extern Field smooth_union(Field a, Field b, float k = 0.1);
extern Field smooth_subtract(Field a, Field b, float k = 0.08);
extern Field smooth_intersect(Field a, Field b, float k = 0.08);
extern Field onion(Field f, float thickness);
extern Field grow(Field f, float by);        // everywhere thicker by so much: clothes over a body. Below 0: thinner

// Colouring
extern Field paint(Field f, int r, int g, int b);
extern Field paint_grad(Field f, int top_r, int top_g, int top_b, int bot_r, int bot_g, int bot_b, float y_lo, float y_hi);

// Query & Surface Nets extraction
extern float    eval(Field f, float x, float y, float z);
extern MeshData mesh(Field f, float min_x, float min_y, float min_z, float max_x, float max_y, float max_z, int res = 40, float ao = 0.45, float uv_scale = 2.5);

// 4-bone Linear Blend Skinning
extern Skin    bind_skin(MeshData m, float[] bones, float smoothness = 0.14);
extern float[] deform(Skin s, float[] skin_matrices);

extern void free_field(Field f);
extern void free_skin(Skin s);
extern void clear();
`

@(private)
Skin_Entry :: struct {
	data:   Skin_Data,
	used:   bool,
	owner:  loki.Owner,
	thread: int,
}

@(private)
Registry :: struct {
	lock:   sync.Mutex,
	store:  Field_Store,
	skins:  [dynamic]^Skin_Entry,
}

@(private)
reg: ^Registry

ensure_reg :: proc() -> ^Registry {
	if reg == nil {
		r := new(Registry, runtime.heap_allocator())
		r.store.nodes = make([dynamic]Node, runtime.heap_allocator())
		append(&r.store.nodes, Node{}) // slot 0 = null
		r.skins = make([dynamic]^Skin_Entry, runtime.heap_allocator())
		append(&r.skins, nil) // slot 0 = null
		reg = r
	}
	return reg
}

shutdown :: proc() {
	if reg == nil do return
	r := reg
	sync.mutex_lock(&r.lock)
	delete(r.store.nodes)
	for e in r.skins {
		if e != nil {
			delete(e.data.rest_verts)
			delete(e.data.bones)
			delete(e.data.weights)
			free(e, runtime.heap_allocator())
		}
	}
	delete(r.skins)
	sync.mutex_unlock(&r.lock)
	free(r, runtime.heap_allocator())
	reg = nil
}

@(private)
handle_id :: proc(v: loki.Value) -> i32 {
	x, ok := loki.struct_field(v, "id")
	return i32(loki.as_int(x)) if ok else 0
}

@(private)
wrap_field :: proc(vm: ^loki.VM, id: i32) -> loki.Value {
	v := loki.vm_new_struct(vm, "loki_sdf.Field")
	loki.struct_set(v, "id", loki.int_value(i64(id)))
	return v
}

@(private)
add_node :: proc(vm: ^loki.VM, n: Node) -> loki.Value {
	r := ensure_reg()
	sync.mutex_lock(&r.lock)
	id := field_add(&r.store, n)
	sync.mutex_unlock(&r.lock)
	return wrap_field(vm, id)
}

@(private)
num :: proc(v: loki.Value) -> f32 { return f32(loki.as_float(v)) }

@(private)
floats_of :: proc(v: loki.Value) -> []f32 {
	items := loki.as_slice(v)
	out := make([]f32, len(items), context.temp_allocator)
	for x, i in items do out[i] = f32(loki.as_float(x))
	return out
}

@(private)
make_float_slice :: proc(vm: ^loki.VM, data: []f32) -> loki.Value {
	vals := make([]loki.Value, len(data), context.temp_allocator)
	for x, i in data do vals[i] = loki.float_value(f64(x))
	return loki.vm_new_slice(vm, "float", vals)
}

@(private)
make_int_slice :: proc(vm: ^loki.VM, data: []i32) -> loki.Value {
	vals := make([]loki.Value, len(data), context.temp_allocator)
	for x, i in data do vals[i] = loki.int_value(i64(x))
	return loki.vm_new_slice(vm, "int", vals)
}

@(private)
get_skin :: proc(vm: ^loki.VM, v: loki.Value) -> ^Skin_Entry {
	if reg == nil do return nil
	id := int(handle_id(v))
	sync.mutex_lock(&reg.lock)
	defer sync.mutex_unlock(&reg.lock)
	if id <= 0 || id >= len(reg.skins) do return nil
	e := reg.skins[id]
	if e == nil || !e.used || !loki.vm_may_use(vm, e.owner) do return nil
	return e
}

register :: proc(vm: ^loki.VM) {
	ensure_reg()
	loki.vm_add_module(vm, "loki:sdf", MODULE, "loki_sdf")

	// Primitives
	loki.vm_bind(vm, "loki_sdf.sphere", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Sphere, f0 = max(num(a[0]), 1e-4)})
	})
	loki.vm_bind(vm, "loki_sdf.ellipsoid", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Ellipsoid, v0 = {max(num(a[0]), 1e-4), max(num(a[1]), 1e-4), max(num(a[2]), 1e-4)}})
	})
	loki.vm_bind(vm, "loki_sdf.box", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		rnd := max(num(a[3]), 0.0)
		hx := max(num(a[0]) * 0.5 - rnd, 1e-4)
		hy := max(num(a[1]) * 0.5 - rnd, 1e-4)
		hz := max(num(a[2]) * 0.5 - rnd, 1e-4)
		return add_node(vm, Node{kind = .Box, v0 = {hx, hy, hz}, f0 = rnd})
	})
	loki.vm_bind(vm, "loki_sdf.capsule", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r1 := max(num(a[6]), 1e-4)
		r2 := num(a[7])
		if r2 < 0.0 do r2 = r1
		r2 = max(r2, 1e-4)
		return add_node(vm, Node{
			kind = .Capsule,
			v0   = {num(a[0]), num(a[1]), num(a[2])},
			v1   = {num(a[3]), num(a[4]), num(a[5])},
			f0   = r1,
			f1   = r2,
		})
	})
	loki.vm_bind(vm, "loki_sdf.cylinder", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		rnd := max(num(a[2]), 0.0)
		return add_node(vm, Node{kind = .Cylinder, f0 = max(num(a[0]) - rnd, 1e-4), f1 = max(num(a[1]) * 0.5 - rnd, 1e-4), f2 = rnd})
	})
	loki.vm_bind(vm, "loki_sdf.torus", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Torus, f0 = max(num(a[0]), 1e-4), f1 = max(num(a[1]), 1e-4)})
	})
	loki.vm_bind(vm, "loki_sdf.plane", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		nv := linalg.normalize0(Vec3{num(a[0]), num(a[1]), num(a[2])})
		if nv == {} do nv = {0, 1, 0}
		return add_node(vm, Node{kind = .Plane, v0 = nv, f0 = num(a[3])})
	})

	// Transforms
	loki.vm_bind(vm, "loki_sdf.translate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Translate, a = handle_id(a[0]), v0 = {num(a[1]), num(a[2]), num(a[3])}})
	})
	loki.vm_bind(vm, "loki_sdf.rotate", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Rotate, a = handle_id(a[0]), rot = euler_inv_rot(num(a[1]), num(a[2]), num(a[3]))})
	})
	loki.vm_bind(vm, "loki_sdf.scale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Scale, a = handle_id(a[0]), f0 = max(num(a[1]), 1e-4)})
	})
	loki.vm_bind(vm, "loki_sdf.mirror_x", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Mirror_X, a = handle_id(a[0])})
	})
	loki.vm_bind(vm, "loki_sdf.displace", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Displace, a = handle_id(a[0]), f0 = num(a[1]), f1 = num(a[2]), seed = i32(loki.as_int(a[3]))})
	})

	// Booleans & blends
	loki.vm_bind(vm, "loki_sdf.unite", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Unite, a = handle_id(a[0]), b = handle_id(a[1])})
	})
	loki.vm_bind(vm, "loki_sdf.subtract", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Subtract, a = handle_id(a[0]), b = handle_id(a[1])})
	})
	loki.vm_bind(vm, "loki_sdf.intersect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Intersect, a = handle_id(a[0]), b = handle_id(a[1])})
	})
	loki.vm_bind(vm, "loki_sdf.smooth_union", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Smooth_Union, a = handle_id(a[0]), b = handle_id(a[1]), f0 = max(num(a[2]), 0.0)})
	})
	loki.vm_bind(vm, "loki_sdf.smooth_subtract", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Smooth_Subtract, a = handle_id(a[0]), b = handle_id(a[1]), f0 = max(num(a[2]), 0.0)})
	})
	loki.vm_bind(vm, "loki_sdf.smooth_intersect", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Smooth_Intersect, a = handle_id(a[0]), b = handle_id(a[1]), f0 = max(num(a[2]), 0.0)})
	})
	loki.vm_bind(vm, "loki_sdf.onion", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Onion, a = handle_id(a[0]), f0 = max(num(a[1]), 1e-4)})
	})
	loki.vm_bind(vm, "loki_sdf.grow", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return add_node(vm, Node{kind = .Grow, a = handle_id(a[0]), f0 = num(a[1])})
	})

	// Paint
	loki.vm_bind(vm, "loki_sdf.paint", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		c := Vec3{
			clamp(f32(loki.as_int(a[1])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[2])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[3])) / 255.0, 0, 1),
		}
		return add_node(vm, Node{kind = .Paint, a = handle_id(a[0]), v0 = c})
	})
	loki.vm_bind(vm, "loki_sdf.paint_grad", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		top := Vec3{
			clamp(f32(loki.as_int(a[1])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[2])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[3])) / 255.0, 0, 1),
		}
		bot := Vec3{
			clamp(f32(loki.as_int(a[4])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[5])) / 255.0, 0, 1),
			clamp(f32(loki.as_int(a[6])) / 255.0, 0, 1),
		}
		return add_node(vm, Node{kind = .Paint_Grad, a = handle_id(a[0]), v0 = top, v1 = bot, f0 = num(a[7]), f1 = num(a[8])})
	})

	// Eval & mesh
	loki.vm_bind(vm, "loki_sdf.eval", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := ensure_reg()
		id := handle_id(a[0])
		p := Vec3{num(a[1]), num(a[2]), num(a[3])}
		sync.mutex_lock(&r.lock)
		d := eval_dist(&r.store, id, p)
		sync.mutex_unlock(&r.lock)
		return loki.float_value(f64(d))
	})
	loki.vm_bind(vm, "loki_sdf.mesh", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := ensure_reg()
		id := handle_id(a[0])
		bmin := Vec3{num(a[1]), num(a[2]), num(a[3])}
		bmax := Vec3{num(a[4]), num(a[5]), num(a[6])}
		res := int(loki.as_int(a[7]))
		ao := num(a[8])
		uv_scale := num(a[9])
		sync.mutex_lock(&r.lock)
		md := extract_surface_nets(&r.store, id, bmin, bmax, res, ao, uv_scale, context.temp_allocator)
		sync.mutex_unlock(&r.lock)

		v := loki.vm_new_struct(vm, "loki_sdf.MeshData")
		loki.struct_set(v, "vertices", make_float_slice(vm, md.vertices[:]))
		loki.struct_set(v, "indices", make_int_slice(vm, md.indices[:]))
		loki.struct_set(v, "vertex_count", loki.int_value(i64(md.vertex_count)))
		loki.struct_set(v, "triangle_count", loki.int_value(i64(md.triangle_count)))
		return v
	})

	// Skinning
	loki.vm_bind(vm, "loki_sdf.bind_skin", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		r := ensure_reg()
		vv, ok := loki.struct_field(a[0], "vertices")
		if !ok do return {}
		verts := floats_of(vv)
		bones := floats_of(a[1])
		sm := num(a[2])
		sd := build_skin(verts, bones, sm, runtime.heap_allocator())
		entry := new_clone(Skin_Entry{
			data   = sd,
			used   = true,
			owner  = loki.owner_make(vm),
			thread = sync.current_thread_id(),
		}, runtime.heap_allocator())

		sync.mutex_lock(&r.lock)
		id := 0
		for slot, i in r.skins {
			if i > 0 && (slot == nil || !slot.used) {
				if slot != nil {
					delete(slot.data.rest_verts)
					delete(slot.data.bones)
					delete(slot.data.weights)
					slot^ = entry^
					free(entry, runtime.heap_allocator())
				} else {
					r.skins[i] = entry
				}
				id = i
				break
			}
		}
		if id == 0 {
			id = len(r.skins)
			append(&r.skins, entry)
		}
		sync.mutex_unlock(&r.lock)

		sv := loki.vm_new_struct(vm, "loki_sdf.Skin")
		loki.struct_set(sv, "id", loki.int_value(i64(id)))
		loki.struct_set(sv, "vertex_count", loki.int_value(i64(sd.vcount)))
		return sv
	})
	loki.vm_bind(vm, "loki_sdf.deform", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		e := get_skin(vm, a[0])
		if e == nil do return loki.vm_new_slice(vm, "float", nil)
		mats := floats_of(a[1])
		out := make([]f32, len(e.data.rest_verts), context.temp_allocator)
		deform_skin(&e.data, mats, out)
		return make_float_slice(vm, out)
	})

	loki.vm_bind(vm, "loki_sdf.free_field", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return {} // fields are lightweight POD nodes; reclaimed via clear() or shutdown()
	})
	loki.vm_bind(vm, "loki_sdf.free_skin", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if reg == nil do return {}
		id := int(handle_id(a[0]))
		sync.mutex_lock(&reg.lock)
		if id > 0 && id < len(reg.skins) && reg.skins[id] != nil && reg.skins[id].used {
			e := reg.skins[id]
			if loki.vm_may_use(vm, e.owner) {
				delete(e.data.rest_verts)
				delete(e.data.bones)
				delete(e.data.weights)
				e.data = {}
				e.used = false
			}
		}
		sync.mutex_unlock(&reg.lock)
		return {}
	})
	loki.vm_bind(vm, "loki_sdf.clear", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if reg == nil do return {}
		sync.mutex_lock(&reg.lock)
		clear(&reg.store.nodes)
		append(&reg.store.nodes, Node{})
		sync.mutex_unlock(&reg.lock)
		return {}
	})
}
