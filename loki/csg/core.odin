// loki/csg/core.odin:
// OpenSCAD-inspired f64 Constructive Solid Geometry (CSG) kernel:
// - Double-precision plane & polygon math with balanced BSP trees
// - Exact booleans: union, difference, intersection, union_all
// - 3D Convex Hull (incremental horizon-expansion hull)
// - Primitives: box, cube, sphere, cylinder, cone, torus, prism, polyhedron, from_planes
// - 2D shapes + generators: circle, rect, linear_extrude (with twist/taper + ear-clipping caps),
//   rotate_extrude (lathe/revolve)
// - Pipeable affine transforms: translate, rotate, scale, mirror, paint, box_uv
package loki_csg

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:strings"
import loki ".."

Vec2 :: [2]f64
Vec3 :: [3]f64
Mat4 :: matrix[4, 4]f64

CSG_EPS :: 1e-5

Plane :: struct {
	n: Vec3,
	w: f64, // dot(n, p) == w
}

Vertex :: struct {
	pos:    Vec3,
	normal: Vec3,
	uv:     Vec2,
	color:  [4]f32, // r, g, b, a in 0..1
}

Polygon :: struct {
	verts:    [dynamic]Vertex,
	plane:    Plane,
	material: string, // owned heap string
}

Solid_Data :: struct {
	used:     bool,
	polys:    [dynamic]Polygon,
	aabb_min: Vec3,
	aabb_max: Vec3,
	owner:    loki.Owner,
}

// --- Vector & Plane Helpers -------------------------------------------------

@(private)
v3_dot :: #force_inline proc(a, b: Vec3) -> f64 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private)
v3_cross :: #force_inline proc(a, b: Vec3) -> Vec3 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

@(private)
v3_len :: #force_inline proc(a: Vec3) -> f64 {
	return math.sqrt(v3_dot(a, a))
}

@(private)
v3_norm :: #force_inline proc(a: Vec3) -> Vec3 {
	l := v3_len(a)
	if l < 1e-12 do return {0, 1, 0}
	return a / l
}

@(private)
v3_lerp :: #force_inline proc(a, b: Vec3, t: f64) -> Vec3 {
	return a + (b - a) * t
}

@(private)
plane_from_points :: proc(a, b, c: Vec3) -> (Plane, bool) {
	cr := v3_cross(b - a, c - a)
	l := v3_len(cr)
	if l < 1e-12 do return {}, false
	n := cr / l
	return Plane{n = n, w = v3_dot(n, a)}, true
}

@(private)
plane_flip :: #force_inline proc(p: Plane) -> Plane {
	return Plane{n = -p.n, w = -p.w}
}

@(private)
vert_lerp :: proc(a, b: Vertex, t: f64) -> Vertex {
	tf := f32(t)
	return Vertex{
		pos    = v3_lerp(a.pos, b.pos, t),
		normal = v3_norm(v3_lerp(a.normal, b.normal, t)),
		uv     = a.uv + (b.uv - a.uv) * t,
		color  = a.color + (b.color - a.color) * tf,
	}
}

// Compute automatic planar/box UVs from a vertex position & face normal.
@(private)
box_uv_for :: proc(pos, n: Vec3, scale: f64 = 1.0) -> Vec2 {
	ax, ay, az := abs(n.x), abs(n.y), abs(n.z)
	if ay >= ax && ay >= az {
		return {pos.x * scale, pos.z * scale}
	} else if ax >= az {
		return {pos.z * scale, pos.y * scale}
	}
	return {pos.x * scale, pos.y * scale}
}

@(private)
poly_make :: proc(verts: []Vertex, mat: string, alloc := context.allocator) -> (Polygon, bool) {
	if len(verts) < 3 do return {}, false
	// Find 3 non-collinear vertices for a reliable plane
	pl: Plane
	ok := false
	for i in 1 ..< len(verts) - 1 {
		pl, ok = plane_from_points(verts[0].pos, verts[i].pos, verts[i + 1].pos)
		if ok do break
	}
	if !ok do return {}, false
	p := Polygon{
		verts    = make([dynamic]Vertex, len(verts), alloc),
		plane    = pl,
		material = strings.clone(mat, alloc),
	}
	copy(p.verts[:], verts)
	return p, true
}

@(private)
poly_clone :: proc(src: Polygon, alloc := context.allocator) -> Polygon {
	dst := Polygon{
		verts    = make([dynamic]Vertex, len(src.verts), alloc),
		plane    = src.plane,
		material = strings.clone(src.material, alloc),
	}
	copy(dst.verts[:], src.verts[:])
	return dst
}

@(private)
poly_destroy :: proc(p: ^Polygon, alloc := context.allocator) {
	delete(p.verts)
	delete(p.material, alloc)
	p.verts = nil
	p.material = ""
}

@(private)
polys_destroy :: proc(polys: ^[dynamic]Polygon, alloc := context.allocator) {
	for &p in polys^ do poly_destroy(&p, alloc)
	delete(polys^)
	polys^ = nil
}

@(private)
poly_flip :: proc(p: ^Polygon) {
	n := len(p.verts)
	for i in 0 ..< n / 2 {
		p.verts[i], p.verts[n - 1 - i] = p.verts[n - 1 - i], p.verts[i]
	}
	for &v in p.verts {
		v.normal = -v.normal
	}
	p.plane = plane_flip(p.plane)
}

@(private)
compute_aabb :: proc(polys: []Polygon) -> (mn, mx: Vec3) {
	if len(polys) == 0 do return {}, {}
	mn = {1e30, 1e30, 1e30}
	mx = {-1e30, -1e30, -1e30}
	for p in polys {
		for v in p.verts {
			mn.x = min(mn.x, v.pos.x); mn.y = min(mn.y, v.pos.y); mn.z = min(mn.z, v.pos.z)
			mx.x = max(mx.x, v.pos.x); mx.y = max(mx.y, v.pos.y); mx.z = max(mx.z, v.pos.z)
		}
	}
	return mn, mx
}

// --- Balanced BSP Tree & Polygonal Boolean Engine ---------------------------

@(private)
BSP_Node :: struct {
	plane:     Plane,
	has_plane: bool,
	front:     ^BSP_Node,
	back:      ^BSP_Node,
	polys:     [dynamic]Polygon,
}

@(private)
COPLANAR :: 0
@(private)
FRONT    :: 1
@(private)
BACK     :: 2
@(private)
SPANNING :: 3

@(private)
plane_split_polygon :: proc(
	pl: Plane,
	poly: Polygon,
	coplanar_front, coplanar_back, front, back: ^[dynamic]Polygon,
	alloc: runtime.Allocator,
) {
	poly_type := 0
	types := make([]int, len(poly.verts), context.temp_allocator)
	for v, i in poly.verts {
		t := v3_dot(pl.n, v.pos) - pl.w
		tp := BACK if t < -CSG_EPS else (FRONT if t > CSG_EPS else COPLANAR)
		poly_type |= tp
		types[i] = tp
	}

	switch poly_type {
	case COPLANAR:
		if v3_dot(pl.n, poly.plane.n) > 0 {
			append(coplanar_front, poly_clone(poly, alloc))
		} else {
			append(coplanar_back, poly_clone(poly, alloc))
		}
	case FRONT:
		append(front, poly_clone(poly, alloc))
	case BACK:
		append(back, poly_clone(poly, alloc))
	case SPANNING:
		f := make([dynamic]Vertex, 0, len(poly.verts) + 1, context.temp_allocator)
		b := make([dynamic]Vertex, 0, len(poly.verts) + 1, context.temp_allocator)
		n := len(poly.verts)
		for i in 0 ..< n {
			j := (i + 1) % n
			ti, tj := types[i], types[j]
			vi, vj := poly.verts[i], poly.verts[j]
			if ti != BACK do append(&f, vi)
			if ti != FRONT do append(&b, vi)
			if (ti | tj) == SPANNING {
				denom := v3_dot(pl.n, vj.pos - vi.pos)
				t: f64 = 0.5
				if abs(denom) > 1e-14 {
					t = clamp((pl.w - v3_dot(pl.n, vi.pos)) / denom, 0.0, 1.0)
				}
				v := vert_lerp(vi, vj, t)
				append(&f, v)
				append(&b, v)
			}
		}
		if len(f) >= 3 {
			if fp, ok := poly_make(f[:], poly.material, alloc); ok {
				fp.plane = poly.plane
				append(front, fp)
			}
		}
		if len(b) >= 3 {
			if bp, ok := poly_make(b[:], poly.material, alloc); ok {
				bp.plane = poly.plane
				append(back, bp)
			}
		}
	}
}

@(private)
bsp_new :: proc(alloc: runtime.Allocator) -> ^BSP_Node {
	n := new(BSP_Node, alloc)
	n.polys = make([dynamic]Polygon, 0, 4, alloc)
	return n
}

@(private)
bsp_destroy :: proc(n: ^BSP_Node, alloc: runtime.Allocator) {
	if n == nil do return
	bsp_destroy(n.front, alloc)
	bsp_destroy(n.back, alloc)
	polys_destroy(&n.polys, alloc)
	free(n, alloc)
}

@(private)
bsp_choose_splitter :: proc(polys: []Polygon) -> int {
	// Evaluate up to 12 evenly spaced candidates to keep the BSP tree balanced
	// (prevents O(N) stack depth on spheres/cylinders).
	n := len(polys)
	if n <= 4 do return 0
	samples := min(n, 12)
	best_idx := 0
	best_score := max(int)
	for s in 0 ..< samples {
		idx := (s * n) / samples
		pl := polys[idx].plane
		fc, bc, sc := 0, 0, 0
		check_step := max(n / 24, 1)
		for k := 0; k < n; k += check_step {
			p := polys[k]
			has_f, has_b := false, false
			for v in p.verts {
				d := v3_dot(pl.n, v.pos) - pl.w
				if d > CSG_EPS do has_f = true
				else if d < -CSG_EPS do has_b = true
			}
			if has_f && has_b do sc += 1
			else if has_f do fc += 1
			else if has_b do bc += 1
		}
		score := abs(fc - bc) + sc * 4
		if score < best_score {
			best_score = score
			best_idx = idx
		}
	}
	return best_idx
}

@(private)
bsp_build :: proc(node: ^BSP_Node, polys: []Polygon, alloc: runtime.Allocator, depth := 0) {
	if len(polys) == 0 do return
	if !node.has_plane {
		idx := bsp_choose_splitter(polys)
		node.plane = polys[idx].plane
		node.has_plane = true
	}
	front := make([dynamic]Polygon, 0, len(polys) / 2, alloc)
	back  := make([dynamic]Polygon, 0, len(polys) / 2, alloc)
	defer {
		polys_destroy(&front, alloc)
		polys_destroy(&back, alloc)
	}

	for p in polys {
		plane_split_polygon(node.plane, p, &node.polys, &node.polys, &front, &back, alloc)
	}
	if len(front) > 0 {
		if node.front == nil do node.front = bsp_new(alloc)
		if depth < 96 {
			bsp_build(node.front, front[:], alloc, depth + 1)
		} else {
			for fp in front do append(&node.front.polys, poly_clone(fp, alloc))
		}
	}
	if len(back) > 0 {
		if node.back == nil do node.back = bsp_new(alloc)
		if depth < 96 {
			bsp_build(node.back, back[:], alloc, depth + 1)
		} else {
			for bp in back do append(&node.back.polys, poly_clone(bp, alloc))
		}
	}
}

@(private)
bsp_invert :: proc(n: ^BSP_Node) {
	if n == nil do return
	for &p in n.polys do poly_flip(&p)
	n.plane = plane_flip(n.plane)
	bsp_invert(n.front)
	bsp_invert(n.back)
	n.front, n.back = n.back, n.front
}

@(private)
bsp_clip_polygons :: proc(n: ^BSP_Node, polys: []Polygon, alloc: runtime.Allocator) -> [dynamic]Polygon {
	if n == nil || !n.has_plane {
		out := make([dynamic]Polygon, 0, len(polys), alloc)
		for p in polys do append(&out, poly_clone(p, alloc))
		return out
	}
	front := make([dynamic]Polygon, 0, len(polys), alloc)
	back  := make([dynamic]Polygon, 0, len(polys), alloc)
	for p in polys {
		plane_split_polygon(n.plane, p, &front, &back, &front, &back, alloc)
	}
	if n.front != nil {
		clipped := bsp_clip_polygons(n.front, front[:], alloc)
		polys_destroy(&front, alloc)
		front = clipped
	}
	if n.back != nil {
		clipped := bsp_clip_polygons(n.back, back[:], alloc)
		polys_destroy(&back, alloc)
		back = clipped
	} else {
		polys_destroy(&back, alloc)
		back = make([dynamic]Polygon, 0, alloc)
	}
	for bp in back do append(&front, bp)
	delete(back)
	return front
}

@(private)
bsp_clip_to :: proc(n, other: ^BSP_Node, alloc: runtime.Allocator) {
	if n == nil do return
	clipped := bsp_clip_polygons(other, n.polys[:], alloc)
	polys_destroy(&n.polys, alloc)
	n.polys = clipped
	if n.front != nil do bsp_clip_to(n.front, other, alloc)
	if n.back != nil do bsp_clip_to(n.back, other, alloc)
}

@(private)
bsp_collect :: proc(n: ^BSP_Node, out: ^[dynamic]Polygon, alloc: runtime.Allocator) {
	if n == nil do return
	for p in n.polys do append(out, poly_clone(p, alloc))
	bsp_collect(n.front, out, alloc)
	bsp_collect(n.back, out, alloc)
}

@(private)
csg_boolean :: proc(a_polys, b_polys: []Polygon, op: enum { Union, Difference, Intersection }, out_alloc: runtime.Allocator) -> [dynamic]Polygon {
	// Fast AABB disjoint check avoids building BSP trees when solids don't overlap!
	if len(a_polys) == 0 && len(b_polys) == 0 {
		return make([dynamic]Polygon, 0, out_alloc)
	}
	amin, amax := compute_aabb(a_polys)
	bmin, bmax := compute_aabb(b_polys)
	disjoint := (len(a_polys) == 0 || len(b_polys) == 0) ||
		(amax.x < bmin.x - CSG_EPS || bmax.x < amin.x - CSG_EPS ||
		 amax.y < bmin.y - CSG_EPS || bmax.y < amin.y - CSG_EPS ||
		 amax.z < bmin.z - CSG_EPS || bmax.z < amin.z - CSG_EPS)
	if disjoint {
		res := make([dynamic]Polygon, 0, len(a_polys) + len(b_polys), out_alloc)
		switch op {
		case .Union:
			for p in a_polys do append(&res, poly_clone(p, out_alloc))
			for p in b_polys do append(&res, poly_clone(p, out_alloc))
		case .Difference:
			for p in a_polys do append(&res, poly_clone(p, out_alloc))
		case .Intersection:
			// empty
		}
		return res
	}

	work := runtime.heap_allocator()
	a := bsp_new(work)
	b := bsp_new(work)
	defer {
		bsp_destroy(a, work)
		bsp_destroy(b, work)
	}
	bsp_build(a, a_polys, work)
	bsp_build(b, b_polys, work)

	switch op {
	case .Union:
		bsp_clip_to(a, b, work)
		bsp_clip_to(b, a, work)
		bsp_invert(b)
		bsp_clip_to(b, a, work)
		bsp_invert(b)
		all_b := make([dynamic]Polygon, 0, 32, work)
		defer polys_destroy(&all_b, work)
		bsp_collect(b, &all_b, work)
		bsp_build(a, all_b[:], work)
	case .Difference:
		bsp_invert(a)
		bsp_clip_to(a, b, work)
		bsp_clip_to(b, a, work)
		bsp_invert(b)
		bsp_clip_to(b, a, work)
		bsp_invert(b)
		all_b := make([dynamic]Polygon, 0, 32, work)
		defer polys_destroy(&all_b, work)
		bsp_collect(b, &all_b, work)
		bsp_build(a, all_b[:], work)
		bsp_invert(a)
	case .Intersection:
		bsp_invert(a)
		bsp_clip_to(b, a, work)
		bsp_invert(b)
		bsp_clip_to(a, b, work)
		bsp_clip_to(b, a, work)
		all_b := make([dynamic]Polygon, 0, 32, work)
		defer polys_destroy(&all_b, work)
		bsp_collect(b, &all_b, work)
		bsp_build(a, all_b[:], work)
		bsp_invert(a)
	}

	res := make([dynamic]Polygon, 0, 64, out_alloc)
	bsp_collect(a, &res, out_alloc)
	return res
}

// --- Half-Space Convex Solid Reconstruction (shared by CSG & .map loader!) ---

@(private)
make_large_quad_on_plane :: proc(pl: Plane, extent: f64 = 65536.0) -> [4]Vec3 {
	n := v3_norm(pl.n)
	ref := Vec3{0, 1, 0} if abs(n.y) < 0.9 else Vec3{1, 0, 0}
	u := v3_norm(v3_cross(ref, n))
	v := v3_cross(n, u)
	c := n * pl.w
	// CCW when viewed from +n
	return {
		c - u * extent - v * extent,
		c + u * extent - v * extent,
		c + u * extent + v * extent,
		c - u * extent + v * extent,
	}
}

// Clips a 3D convex polygon to the half-space dot(pl.n, p) <= pl.w (inside).
@(private)
clip_poly_points_by_plane :: proc(pts: []Vec3, pl: Plane, out: ^[dynamic]Vec3) {
	clear(out)
	n := len(pts)
	if n < 3 do return
	for i in 0 ..< n {
		j := (i + 1) % n
		a := pts[i]
		b := pts[j]
		da := v3_dot(pl.n, a) - pl.w
		db := v3_dot(pl.n, b) - pl.w
		a_in := da <= CSG_EPS
		b_in := db <= CSG_EPS
		if a_in do append(out, a)
		if a_in != b_in {
			denom := da - db
			if abs(denom) > 1e-14 {
				t := clamp(da / denom, 0.0, 1.0)
				append(out, v3_lerp(a, b, t))
			}
		}
	}
}

// Constructs a watertight convex solid from a set of outward-facing half-space planes.
@(private)
build_solid_from_planes :: proc(planes: []Plane, mat: string, uv_scale: f64 = 1.0, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, len(planes), alloc)
	cur := make([dynamic]Vec3, 0, 16, context.temp_allocator)
	nxt := make([dynamic]Vec3, 0, 16, context.temp_allocator)
	for pi, i in planes {
		quad := make_large_quad_on_plane(pi, 65536.0)
		clear(&cur)
		for q in quad do append(&cur, q)
		for pj, j in planes {
			if i == j do continue
			clip_poly_points_by_plane(cur[:], pj, &nxt)
			clear(&cur)
			for p in nxt do append(&cur, p)
			if len(cur) < 3 do break
		}
		if len(cur) < 3 do continue
		// Deduplicate near-identical consecutive vertices
		verts := make([dynamic]Vertex, 0, len(cur), context.temp_allocator)
		for k in 0 ..< len(cur) {
			prev := cur[(k + len(cur) - 1) % len(cur)]
			if v3_len(cur[k] - prev) < 1e-6 do continue
			append(&verts, Vertex{
				pos    = cur[k],
				normal = pi.n,
				uv     = box_uv_for(cur[k], pi.n, uv_scale),
				color  = {1, 1, 1, 1},
			})
		}
		if len(verts) >= 3 {
			if p, ok := poly_make(verts[:], mat, alloc); ok {
				p.plane = pi
				append(&out, p)
			}
		}
	}
	return out
}

// --- 3D Convex Hull (OpenSCAD hull()) ---------------------------------------

@(private)
Hull_Face :: struct {
	a, b, c: int,
	n:       Vec3,
	w:       f64,
	alive:   bool,
}

@(private)
csg_convex_hull :: proc(points_in: []Vec3, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, 32, alloc)
	// Deduplicate points
	pts := make([dynamic]Vec3, 0, len(points_in), context.temp_allocator)
	for p in points_in {
		dup := false
		for q in pts {
			if v3_len(p - q) < 1e-5 { dup = true; break }
		}
		if !dup do append(&pts, p)
	}
	if len(pts) < 4 do return out

	// 1. Find initial non-degenerate tetrahedron (4 non-coplanar points)
	i0, i1 := 0, 1
	for i in 0 ..< len(pts) {
		if pts[i].x < pts[i0].x do i0 = i
		if pts[i].x > pts[i1].x do i1 = i
	}
	if i0 == i1 {
		for i in 1 ..< len(pts) {
			if v3_len(pts[i] - pts[i0]) > 1e-5 { i1 = i; break }
		}
	}
	if i0 == i1 do return out

	// Furthest from line (i0, i1)
	i2 := -1
	best_d2: f64 = 1e-9
	line_dir := v3_norm(pts[i1] - pts[i0])
	for i in 0 ..< len(pts) {
		if i == i0 || i == i1 do continue
		d := v3_len(v3_cross(pts[i] - pts[i0], line_dir))
		if d > best_d2 { best_d2 = d; i2 = i }
	}
	if i2 < 0 do return out

	// Furthest from plane (i0, i1, i2)
	base_pl, ok := plane_from_points(pts[i0], pts[i1], pts[i2])
	if !ok do return out
	i3 := -1
	best_d3: f64 = 1e-8
	for i in 0 ..< len(pts) {
		if i == i0 || i == i1 || i == i2 do continue
		d := abs(v3_dot(base_pl.n, pts[i]) - base_pl.w)
		if d > best_d3 { best_d3 = d; i3 = i }
	}
	if i3 < 0 do return out

	// Orient tetrahedron faces outward
	if v3_dot(base_pl.n, pts[i3]) - base_pl.w > 0 {
		i1, i2 = i2, i1
	}

	make_hface :: proc(pts: []Vec3, a, b, c: int) -> Hull_Face {
		pl, _ := plane_from_points(pts[a], pts[b], pts[c])
		return Hull_Face{a = a, b = b, c = c, n = pl.n, w = pl.w, alive = true}
	}

	faces := make([dynamic]Hull_Face, 0, len(pts) * 2, context.temp_allocator)
	append(&faces, make_hface(pts[:], i0, i1, i2))
	append(&faces, make_hface(pts[:], i0, i3, i1))
	append(&faces, make_hface(pts[:], i1, i3, i2))
	append(&faces, make_hface(pts[:], i2, i3, i0))

	// 2. Incremental expansion: for each point outside the current hull, remove visible
	//    faces and connect their directed horizon edges to the new point.
	Edge :: struct { u, v: int }
	horizon := make([dynamic]Edge, 0, 64, context.temp_allocator)
	vis := make([dynamic]int, 0, 64, context.temp_allocator)

	for pi in 0 ..< len(pts) {
		if pi == i0 || pi == i1 || pi == i2 || pi == i3 do continue
		p := pts[pi]
		clear(&vis)
		for f, fi in faces {
			if !f.alive do continue
			if v3_dot(f.n, p) - f.w > CSG_EPS {
				append(&vis, fi)
			}
		}
		if len(vis) == 0 do continue

		// Mark visible faces dead
		for fi in vis do faces[fi].alive = false

		// Collect boundary edges (edges whose reverse is not also on a visible face)
		clear(&horizon)
		for fi in vis {
			f := faces[fi]
			f_edges := [3]Edge{{f.a, f.b}, {f.b, f.c}, {f.c, f.a}}
			for e in f_edges {
				shared := false
				for fj in vis {
					if fj == fi do continue
					g := faces[fj]
					if (g.a == e.v && g.b == e.u) || (g.b == e.v && g.c == e.u) || (g.c == e.v && g.a == e.u) {
						shared = true
						break
					}
				}
				if !shared do append(&horizon, e)
			}
		}
		for e in horizon {
			append(&faces, make_hface(pts[:], e.u, e.v, pi))
		}
	}

	// Emit outward polygons with automatic box UVs
	for f in faces {
		if !f.alive do continue
		vs := [3]Vertex{
			{pos = pts[f.a], normal = f.n, uv = box_uv_for(pts[f.a], f.n), color = {1, 1, 1, 1}},
			{pos = pts[f.b], normal = f.n, uv = box_uv_for(pts[f.b], f.n), color = {1, 1, 1, 1}},
			{pos = pts[f.c], normal = f.n, uv = box_uv_for(pts[f.c], f.n), color = {1, 1, 1, 1}},
		}
		if poly, pok := poly_make(vs[:], mat, alloc); pok {
			append(&out, poly)
		}
	}
	return out
}

// --- 3D Primitives ----------------------------------------------------------

@(private)
add_quad_poly :: proc(out: ^[dynamic]Polygon, p0, p1, p2, p3: Vec3, n: Vec3, mat: string, alloc: runtime.Allocator) {
	// Project UVs cleanly on the quad
	vs := [4]Vertex{
		{pos = p0, normal = n, uv = box_uv_for(p0, n), color = {1, 1, 1, 1}},
		{pos = p1, normal = n, uv = box_uv_for(p1, n), color = {1, 1, 1, 1}},
		{pos = p2, normal = n, uv = box_uv_for(p2, n), color = {1, 1, 1, 1}},
		{pos = p3, normal = n, uv = box_uv_for(p3, n), color = {1, 1, 1, 1}},
	}
	if p, ok := poly_make(vs[:], mat, alloc); ok do append(out, p)
}

@(private)
prim_box :: proc(w, h, d: f64, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, 6, alloc)
	hx, hy, hz := abs(w) * 0.5, abs(h) * 0.5, abs(d) * 0.5
	if hx < 1e-6 || hy < 1e-6 || hz < 1e-6 do return out
	// Right-handed Y-up, CCW outward faces
	add_quad_poly(&out, {-hx, -hy,  hz}, { hx, -hy,  hz}, { hx,  hy,  hz}, {-hx,  hy,  hz}, { 0,  0,  1}, mat, alloc) // +Z
	add_quad_poly(&out, { hx, -hy, -hz}, {-hx, -hy, -hz}, {-hx,  hy, -hz}, { hx,  hy, -hz}, { 0,  0, -1}, mat, alloc) // -Z
	add_quad_poly(&out, { hx, -hy,  hz}, { hx, -hy, -hz}, { hx,  hy, -hz}, { hx,  hy,  hz}, { 1,  0,  0}, mat, alloc) // +X
	add_quad_poly(&out, {-hx, -hy, -hz}, {-hx, -hy,  hz}, {-hx,  hy,  hz}, {-hx,  hy, -hz}, {-1,  0,  0}, mat, alloc) // -X
	add_quad_poly(&out, {-hx,  hy,  hz}, { hx,  hy,  hz}, { hx,  hy, -hz}, {-hx,  hy, -hz}, { 0,  1,  0}, mat, alloc) // +Y
	add_quad_poly(&out, {-hx, -hy, -hz}, { hx, -hy, -hz}, { hx, -hy,  hz}, {-hx, -hy,  hz}, { 0, -1,  0}, mat, alloc) // -Y
	return out
}

@(private)
prim_sphere :: proc(radius: f64, segments: int, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	r := abs(radius)
	slices := clamp(segments, 6, 64)
	stacks := max(slices / 2, 4)
	out := make([dynamic]Polygon, 0, slices * stacks, alloc)
	if r < 1e-6 do return out

	pt :: proc(r: f64, theta, phi: f64) -> Vertex {
		sp, cp := math.sin(phi), math.cos(phi)
		st, ct := math.sin(theta), math.cos(theta)
		n := Vec3{sp * ct, cp, sp * st}
		return Vertex{
			pos    = n * r,
			normal = n,
			uv     = {theta / (2 * math.PI), phi / math.PI},
			color  = {1, 1, 1, 1},
		}
	}

	for j in 0 ..< stacks {
		p0 := f64(j) / f64(stacks) * math.PI
		p1 := f64(j + 1) / f64(stacks) * math.PI
		for i in 0 ..< slices {
			t0 := f64(i) / f64(slices) * 2 * math.PI
			t1 := f64(i + 1) / f64(slices) * 2 * math.PI
			v00 := pt(r, t0, p0)
			v10 := pt(r, t1, p0)
			v11 := pt(r, t1, p1)
			v01 := pt(r, t0, p1)
			// CCW outward: since theta goes +X -> +Z (clockwise from +Y), reverse (t1, t0) order
			if j == 0 {
				tri := [3]Vertex{v00, v11, v01}
				if p, ok := poly_make(tri[:], mat, alloc); ok do append(&out, p)
			} else if j == stacks - 1 {
				tri := [3]Vertex{v00, v10, v01}
				if p, ok := poly_make(tri[:], mat, alloc); ok do append(&out, p)
			} else {
				quad := [4]Vertex{v00, v10, v11, v01}
				if p, ok := poly_make(quad[:], mat, alloc); ok do append(&out, p)
			}
		}
	}
	return out
}

// Cylinder or frustum/cone along Y axis centered at origin.
@(private)
prim_cylinder :: proc(r_bottom, r_top, height: f64, segments: int, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	rb := max(r_bottom, 0)
	rt := max(r_top, 0)
	h := abs(height)
	segs := clamp(segments, 3, 96)
	out := make([dynamic]Polygon, 0, segs * 3, alloc)
	if h < 1e-6 || (rb < 1e-6 && rt < 1e-6) do return out

	hy := h * 0.5
	slope := (rb - rt) / h

	for i in 0 ..< segs {
		a0 := f64(i) / f64(segs) * 2 * math.PI
		a1 := f64(i + 1) / f64(segs) * 2 * math.PI
		c0, s0 := math.cos(a0), math.sin(a0)
		c1, s1 := math.cos(a1), math.sin(a1)

		// Outward CCW when viewed from outside: angle decreases (a1 -> a0) along +X/+Z circle
		b0 := Vec3{c0 * rb, -hy, s0 * rb}
		b1 := Vec3{c1 * rb, -hy, s1 * rb}
		t0 := Vec3{c0 * rt,  hy, s0 * rt}
		t1 := Vec3{c1 * rt,  hy, s1 * rt}

		n0 := v3_norm(Vec3{c0, slope, s0})
		n1 := v3_norm(Vec3{c1, slope, s1})
		u0 := f64(i) / f64(segs)
		u1 := f64(i + 1) / f64(segs)

		if rb > 1e-6 && rt > 1e-6 {
			vs := [4]Vertex{
				{pos = b1, normal = n1, uv = {u1, 0}, color = {1, 1, 1, 1}},
				{pos = b0, normal = n0, uv = {u0, 0}, color = {1, 1, 1, 1}},
				{pos = t0, normal = n0, uv = {u0, 1}, color = {1, 1, 1, 1}},
				{pos = t1, normal = n1, uv = {u1, 1}, color = {1, 1, 1, 1}},
			}
			if p, ok := poly_make(vs[:], mat, alloc); ok do append(&out, p)
		} else if rb > 1e-6 {
			// Cone pointing up
			apex := Vec3{0, hy, 0}
			nm := v3_norm(n0 + n1)
			vs := [3]Vertex{
				{pos = b1, normal = n1, uv = {u1, 0}, color = {1, 1, 1, 1}},
				{pos = b0, normal = n0, uv = {u0, 0}, color = {1, 1, 1, 1}},
				{pos = apex, normal = nm, uv = {(u0 + u1) * 0.5, 1}, color = {1, 1, 1, 1}},
			}
			if p, ok := poly_make(vs[:], mat, alloc); ok do append(&out, p)
		} else {
			// Inverted cone pointing down
			apex := Vec3{0, -hy, 0}
			nm := v3_norm(n0 + n1)
			vs := [3]Vertex{
				{pos = apex, normal = nm, uv = {(u0 + u1) * 0.5, 0}, color = {1, 1, 1, 1}},
				{pos = t0, normal = n0, uv = {u0, 1}, color = {1, 1, 1, 1}},
				{pos = t1, normal = n1, uv = {u1, 1}, color = {1, 1, 1, 1}},
			}
			if p, ok := poly_make(vs[:], mat, alloc); ok do append(&out, p)
		}
	}

	// Top cap (+Y normal)
	if rt > 1e-6 {
		cap_v := make([dynamic]Vertex, 0, segs, context.temp_allocator)
		for i := segs - 1; i >= 0; i -= 1 {
			a := f64(i) / f64(segs) * 2 * math.PI
			p := Vec3{math.cos(a) * rt, hy, math.sin(a) * rt}
			append(&cap_v, Vertex{pos = p, normal = {0, 1, 0}, uv = {0.5 + math.cos(a) * 0.5, 0.5 + math.sin(a) * 0.5}, color = {1, 1, 1, 1}})
		}
		if p, ok := poly_make(cap_v[:], mat, alloc); ok do append(&out, p)
	}
	// Bottom cap (-Y normal)
	if rb > 1e-6 {
		cap_v := make([dynamic]Vertex, 0, segs, context.temp_allocator)
		for i in 0 ..< segs {
			a := f64(i) / f64(segs) * 2 * math.PI
			p := Vec3{math.cos(a) * rb, -hy, math.sin(a) * rb}
			append(&cap_v, Vertex{pos = p, normal = {0, -1, 0}, uv = {0.5 + math.cos(a) * 0.5, 0.5 + math.sin(a) * 0.5}, color = {1, 1, 1, 1}})
		}
		if p, ok := poly_make(cap_v[:], mat, alloc); ok do append(&out, p)
	}
	return out
}

@(private)
prim_torus :: proc(major_r, minor_r: f64, segs, sides: int, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	R := abs(major_r)
	r := abs(minor_r)
	u_n := clamp(segs, 6, 64)
	v_n := clamp(sides, 4, 32)
	out := make([dynamic]Polygon, 0, u_n * v_n, alloc)
	if R < 1e-6 || r < 1e-6 do return out

	tpt :: proc(R, r, u, v: f64) -> Vertex {
		cu, su := math.cos(u), math.sin(u)
		cv, sv := math.cos(v), math.sin(v)
		pos := Vec3{(R + r * cv) * cu, r * sv, (R + r * cv) * su}
		n := v3_norm(Vec3{cv * cu, sv, cv * su})
		return Vertex{pos = pos, normal = n, uv = {u / (2 * math.PI), v / (2 * math.PI)}, color = {1, 1, 1, 1}}
	}

	for i in 0 ..< u_n {
		u0 := f64(i) / f64(u_n) * 2 * math.PI
		u1 := f64(i + 1) / f64(u_n) * 2 * math.PI
		for j in 0 ..< v_n {
			v0 := f64(j) / f64(v_n) * 2 * math.PI
			v1 := f64(j + 1) / f64(v_n) * 2 * math.PI
			p00 := tpt(R, r, u0, v0)
			p10 := tpt(R, r, u1, v0)
			p11 := tpt(R, r, u1, v1)
			p01 := tpt(R, r, u0, v1)
			vs := [4]Vertex{p10, p00, p01, p11}
			if p, ok := poly_make(vs[:], mat, alloc); ok do append(&out, p)
		}
	}
	return out
}

// --- 2D Ear-Clipping + Linear & Rotate Extrude ------------------------------

@(private)
poly2_signed_area :: proc(pts: []Vec2) -> f64 {
	a: f64 = 0
	n := len(pts)
	for i in 0 ..< n {
		j := (i + 1) % n
		a += pts[i].x * pts[j].y - pts[j].x * pts[i].y
	}
	return a * 0.5
}

@(private)
pt_in_tri2 :: proc(p, a, b, c: Vec2) -> bool {
	c1 := (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
	c2 := (c.x - b.x) * (p.y - b.y) - (c.y - b.y) * (p.x - b.x)
	c3 := (a.x - c.x) * (p.y - c.y) - (a.y - c.y) * (p.x - c.x)
	return c1 >= -1e-9 && c2 >= -1e-9 && c3 >= -1e-9
}

// Triangulates a simple 2D CCW polygon into index triples [i0, i1, i2, ...].
@(private)
ear_clip_2d :: proc(pts: []Vec2, alloc := context.temp_allocator) -> [dynamic][3]int {
	tris := make([dynamic][3]int, 0, max(len(pts) - 2, 0), alloc)
	n := len(pts)
	if n < 3 do return tris
	idx := make([dynamic]int, n, context.temp_allocator)
	for i in 0 ..< n do idx[i] = i

	guard := n * n + 16
	for len(idx) > 3 && guard > 0 {
		guard -= 1
		found := false
		m := len(idx)
		for k in 0 ..< m {
			ia := idx[(k + m - 1) % m]
			ib := idx[k]
			ic := idx[(k + 1) % m]
			a, b, c := pts[ia], pts[ib], pts[ic]
			cross := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
			if cross <= 1e-9 do continue
			contains := false
			for j in 0 ..< m {
				ij := idx[j]
				if ij == ia || ij == ib || ij == ic do continue
				if pt_in_tri2(pts[ij], a, b, c) { contains = true; break }
			}
			if !contains {
				append(&tris, [3]int{ia, ib, ic})
				ordered_remove(&idx, k)
				found = true
				break
			}
		}
		if !found do break
	}
	if len(idx) == 3 {
		append(&tris, [3]int{idx[0], idx[1], idx[2]})
	}
	return tris
}

// Extrudes a 2D polygon along Y (from -height/2 to +height/2) with optional twist & top scale.
@(private)
prim_linear_extrude :: proc(pts_in: []Vec2, height, twist_deg, scale_top: f64, slices: int, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, len(pts_in) * max(slices, 1) + len(pts_in) * 2, alloc)
	if len(pts_in) < 3 || abs(height) < 1e-6 do return out

	// Ensure CCW in 2D (x, y)
	pts := make([]Vec2, len(pts_in), context.temp_allocator)
	copy(pts, pts_in)
	if poly2_signed_area(pts) < 0 {
		for i in 0 ..< len(pts) / 2 {
			pts[i], pts[len(pts) - 1 - i] = pts[len(pts) - 1 - i], pts[i]
		}
	}

	sl := clamp(slices, 1, 64)
	if abs(twist_deg) < 1e-4 && sl < 1 do sl = 1
	sc_top := max(scale_top, 0.001)
	h := abs(height)
	hy := h * 0.5
	twist_rad := twist_deg * math.PI / 180.0

	// Map 2D (x, z_2d) -> 3D (x, y, -z_2d) so 2D CCW maps to +Y top cap!
	xform :: proc(p: Vec2, t, h, hy, twist, sc_top: f64) -> Vec3 {
		s := 1.0 + (sc_top - 1.0) * t
		ang := twist * t
		c, sn := math.cos(ang), math.sin(ang)
		rx := (p.x * c - p.y * sn) * s
		rz := (p.x * sn + p.y * c) * s
		return {rx, -hy + h * t, -rz}
	}

	n := len(pts)
	// Side walls
	for s in 0 ..< sl {
		t0 := f64(s) / f64(sl)
		t1 := f64(s + 1) / f64(sl)
		for i in 0 ..< n {
			j := (i + 1) % n
			a0 := xform(pts[i], t0, h, hy, twist_rad, sc_top)
			b0 := xform(pts[j], t0, h, hy, twist_rad, sc_top)
			b1 := xform(pts[j], t1, h, hy, twist_rad, sc_top)
			a1 := xform(pts[i], t1, h, hy, twist_rad, sc_top)
			// Split into 2 triangles when twisted (non-planar quad), or 1 quad when flat
			if abs(twist_deg) > 1e-4 {
				if pl1, ok := plane_from_points(a0, b0, b1); ok {
					v1 := [3]Vertex{
						{pos = a0, normal = pl1.n, uv = box_uv_for(a0, pl1.n), color = {1, 1, 1, 1}},
						{pos = b0, normal = pl1.n, uv = box_uv_for(b0, pl1.n), color = {1, 1, 1, 1}},
						{pos = b1, normal = pl1.n, uv = box_uv_for(b1, pl1.n), color = {1, 1, 1, 1}},
					}
					if p, pok := poly_make(v1[:], mat, alloc); pok do append(&out, p)
				}
				if pl2, ok := plane_from_points(a0, b1, a1); ok {
					v2 := [3]Vertex{
						{pos = a0, normal = pl2.n, uv = box_uv_for(a0, pl2.n), color = {1, 1, 1, 1}},
						{pos = b1, normal = pl2.n, uv = box_uv_for(b1, pl2.n), color = {1, 1, 1, 1}},
						{pos = a1, normal = pl2.n, uv = box_uv_for(a1, pl2.n), color = {1, 1, 1, 1}},
					}
					if p, pok := poly_make(v2[:], mat, alloc); pok do append(&out, p)
				}
			} else if pl, ok := plane_from_points(a0, b0, b1); ok {
				add_quad_poly(&out, a0, b0, b1, a1, pl.n, mat, alloc)
			}
		}
	}

	// Ear-clipped bottom & top caps (works for both convex & concave 2D shapes!)
	tris := ear_clip_2d(pts)
	for tri in tris {
		// Top cap (+Y normal)
		p0 := xform(pts[tri[0]], 1, h, hy, twist_rad, sc_top)
		p1 := xform(pts[tri[1]], 1, h, hy, twist_rad, sc_top)
		p2 := xform(pts[tri[2]], 1, h, hy, twist_rad, sc_top)
		tv := [3]Vertex{
			{pos = p0, normal = {0, 1, 0}, uv = {p0.x, p0.z}, color = {1, 1, 1, 1}},
			{pos = p1, normal = {0, 1, 0}, uv = {p1.x, p1.z}, color = {1, 1, 1, 1}},
			{pos = p2, normal = {0, 1, 0}, uv = {p2.x, p2.z}, color = {1, 1, 1, 1}},
		}
		if p, ok := poly_make(tv[:], mat, alloc); ok do append(&out, p)

		// Bottom cap (-Y normal, reversed winding)
		b0 := xform(pts[tri[0]], 0, h, hy, twist_rad, sc_top)
		b1 := xform(pts[tri[2]], 0, h, hy, twist_rad, sc_top)
		b2 := xform(pts[tri[1]], 0, h, hy, twist_rad, sc_top)
		bv := [3]Vertex{
			{pos = b0, normal = {0, -1, 0}, uv = {b0.x, b0.z}, color = {1, 1, 1, 1}},
			{pos = b1, normal = {0, -1, 0}, uv = {b1.x, b1.z}, color = {1, 1, 1, 1}},
			{pos = b2, normal = {0, -1, 0}, uv = {b2.x, b2.z}, color = {1, 1, 1, 1}},
		}
		if p, ok := poly_make(bv[:], mat, alloc); ok do append(&out, p)
	}
	return out
}

// Revolves a 2D profile (x >= 0 radius, y = height) around the Y axis.
@(private)
prim_rotate_extrude :: proc(pts_in: []Vec2, angle_deg: f64, segments: int, mat: string, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, len(pts_in) * max(segments, 3), alloc)
	if len(pts_in) < 3 do return out
	pts := make([]Vec2, len(pts_in), context.temp_allocator)
	copy(pts, pts_in)
	if poly2_signed_area(pts) < 0 {
		for i in 0 ..< len(pts) / 2 {
			pts[i], pts[len(pts) - 1 - i] = pts[len(pts) - 1 - i], pts[i]
		}
	}
	ang_deg := clamp(angle_deg, 1.0, 360.0)
	full := ang_deg >= 359.99
	segs := clamp(segments, 3, 96)
	ang_rad := (2.0 * math.PI) if full else (ang_deg * math.PI / 180.0)

	rev_pt :: proc(p: Vec2, a: f64) -> Vec3 {
		r := max(p.x, 0.0)
		return {r * math.cos(a), p.y, -r * math.sin(a)}
	}

	n := len(pts)
	for s in 0 ..< segs {
		a0 := f64(s) / f64(segs) * ang_rad
		a1 := f64(s + 1) / f64(segs) * ang_rad
		if full && s == segs - 1 do a1 = 0
		for i in 0 ..< n {
			j := (i + 1) % n
			p00 := rev_pt(pts[i], a0)
			p10 := rev_pt(pts[j], a0)
			p11 := rev_pt(pts[j], a1)
			p01 := rev_pt(pts[i], a1)
			// Skip zero-area edge on Y axis
			if v3_len(p00 - p01) < 1e-7 && v3_len(p10 - p11) < 1e-7 do continue
			if pl, ok := plane_from_points(p00, p10, p11); ok {
				add_quad_poly(&out, p00, p10, p11, p01, pl.n, mat, alloc)
			} else if pl2, ok2 := plane_from_points(p00, p10, p01); ok2 {
				vs := [3]Vertex{
					{pos = p00, normal = pl2.n, uv = box_uv_for(p00, pl2.n), color = {1, 1, 1, 1}},
					{pos = p10, normal = pl2.n, uv = box_uv_for(p10, pl2.n), color = {1, 1, 1, 1}},
					{pos = p01, normal = pl2.n, uv = box_uv_for(p01, pl2.n), color = {1, 1, 1, 1}},
				}
				if p, pok := poly_make(vs[:], mat, alloc); pok do append(&out, p)
			}
		}
	}

	// Start & end caps when partial revolution (< 360 deg)
	if !full {
		tris := ear_clip_2d(pts)
		n_start := Vec3{0, 0, 1}
		n_end := Vec3{-math.sin(ang_rad), 0, -math.cos(ang_rad)}
		for tri in tris {
			s0, s1, s2 := rev_pt(pts[tri[0]], 0), rev_pt(pts[tri[2]], 0), rev_pt(pts[tri[1]], 0)
			sv := [3]Vertex{
				{pos = s0, normal = n_start, uv = {pts[tri[0]].x, pts[tri[0]].y}, color = {1, 1, 1, 1}},
				{pos = s1, normal = n_start, uv = {pts[tri[2]].x, pts[tri[2]].y}, color = {1, 1, 1, 1}},
				{pos = s2, normal = n_start, uv = {pts[tri[1]].x, pts[tri[1]].y}, color = {1, 1, 1, 1}},
			}
			if p, ok := poly_make(sv[:], mat, alloc); ok do append(&out, p)

			e0, e1, e2 := rev_pt(pts[tri[0]], ang_rad), rev_pt(pts[tri[1]], ang_rad), rev_pt(pts[tri[2]], ang_rad)
			ev := [3]Vertex{
				{pos = e0, normal = n_end, uv = {pts[tri[0]].x, pts[tri[0]].y}, color = {1, 1, 1, 1}},
				{pos = e1, normal = n_end, uv = {pts[tri[1]].x, pts[tri[1]].y}, color = {1, 1, 1, 1}},
				{pos = e2, normal = n_end, uv = {pts[tri[2]].x, pts[tri[2]].y}, color = {1, 1, 1, 1}},
			}
			if p, ok := poly_make(ev[:], mat, alloc); ok do append(&out, p)
		}
	}
	return out
}

// --- Affine Transforms ------------------------------------------------------

@(private)
transform_polys :: proc(src: []Polygon, m: Mat4, alloc := context.allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, len(src), alloc)
	// Extract 3x3 upper-left and compute determinant + inverse-transpose for normals
	m3 := matrix[3, 3]f64{
		m[0, 0], m[0, 1], m[0, 2],
		m[1, 0], m[1, 1], m[1, 2],
		m[2, 0], m[2, 1], m[2, 2],
	}
	det := linalg.determinant(m3)
	if abs(det) < 1e-12 do return out
	inv_t := linalg.transpose(linalg.inverse(m3))
	flipped := det < 0

	for p in src {
		dst := poly_clone(p, alloc)
		for &v in dst.verts {
			hp := m * [4]f64{v.pos.x, v.pos.y, v.pos.z, 1.0}
			v.pos = {hp.x, hp.y, hp.z}
			nn := inv_t * v.normal
			v.normal = v3_norm(nn)
		}
		if flipped {
			// Reversing winding preserves outward CCW orientation after mirror/negative scale
			nv := len(dst.verts)
			for i in 0 ..< nv / 2 {
				dst.verts[i], dst.verts[nv - 1 - i] = dst.verts[nv - 1 - i], dst.verts[i]
			}
		}
		if len(dst.verts) >= 3 {
			if pl, ok := plane_from_points(dst.verts[0].pos, dst.verts[1].pos, dst.verts[2].pos); ok {
				dst.plane = pl
			}
		}
		append(&out, dst)
	}
	return out
}

@(private)
mat4_translate :: proc(x, y, z: f64) -> Mat4 {
	return Mat4{
		1, 0, 0, x,
		0, 1, 0, y,
		0, 0, 1, z,
		0, 0, 0, 1,
	}
}

@(private)
mat4_scale :: proc(sx, sy, sz: f64) -> Mat4 {
	return Mat4{
		sx, 0,  0,  0,
		0,  sy, 0,  0,
		0,  0,  sz, 0,
		0,  0,  0,  1,
	}
}

// Euler rotation in degrees: yaw (Y), pitch (X), roll (Z) matching sdl:g3d conventions
@(private)
mat4_rotate_deg :: proc(pitch_x, yaw_y, roll_z: f64) -> Mat4 {
	rx := pitch_x * math.PI / 180.0
	ry := yaw_y * math.PI / 180.0
	rz := roll_z * math.PI / 180.0
	cx, sx := math.cos(rx), math.sin(rx)
	cy, sy := math.cos(ry), math.sin(ry)
	cz, sz := math.cos(rz), math.sin(rz)
	mx := Mat4{
		1, 0,  0, 0,
		0, cx, -sx, 0,
		0, sx,  cx, 0,
		0, 0,  0, 1,
	}
	my := Mat4{
		 cy, 0, sy, 0,
		 0,  1, 0,  0,
		-sy, 0, cy, 0,
		 0,  0, 0,  1,
	}
	mz := Mat4{
		cz, -sz, 0, 0,
		sz,  cz, 0, 0,
		0,   0,  1, 0,
		0,   0,  0, 1,
	}
	return my * mx * mz
}

@(private)
mat4_mirror :: proc(nx, ny, nz: f64) -> Mat4 {
	n := v3_norm({nx, ny, nz})
	return Mat4{
		1 - 2*n.x*n.x, -2*n.x*n.y,    -2*n.x*n.z,    0,
		-2*n.y*n.x,    1 - 2*n.y*n.y, -2*n.y*n.z,    0,
		-2*n.z*n.x,    -2*n.z*n.y,    1 - 2*n.z*n.z, 0,
		0,             0,             0,             1,
	}
}
