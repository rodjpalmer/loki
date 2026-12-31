// loki/sdf/core.odin:
// 3D Signed Distance Field (SDF) DAG evaluator, Surface Nets isosurface mesher
// with Newton projection, tetrahedron gradient normals, baked SDF ambient
// occlusion, triplanar UVs, and native 4-bone Linear Blend Skinning (LBS).
package loki_sdf

import "core:math"
import "core:math/linalg"

Vec3 :: [3]f32

Node_Kind :: enum u8 {
	Sphere,
	Ellipsoid,
	Box,
	Capsule,
	Cylinder,
	Torus,
	Plane,

	Translate,
	Rotate,
	Scale,
	Mirror_X,
	Displace,

	Unite,
	Subtract,
	Intersect,
	Smooth_Union,
	Smooth_Subtract,
	Smooth_Intersect,
	Onion,
	Grow,

	Paint,
	Paint_Grad,
}

Node :: struct {
	kind:   Node_Kind,
	a, b:   i32,    // child indices (0 = none)
	v0:     Vec3,   // primary vec (half-extents, point a, normal, translate, color)
	v1:     Vec3,   // secondary vec (point b, top color)
	f0, f1: f32,    // scalars (radius, r1, smooth k, y_lo, scale, amp)
	f2, f3: f32,    // scalars (r2, round, y_hi, freq)
	seed:   i32,
	rot:    matrix[3, 3]f32, // inverse rotation matrix for Rotate node
}

Field_Store :: struct {
	nodes: [dynamic]Node,
}

Mesh_Data :: struct {
	vertices:       [dynamic]f32, // 12 floats/vert: x y z nx ny nz u v r g b a
	indices:        [dynamic]i32,
	vertex_count:   int,
	triangle_count: int,
}

Skin_Data :: struct {
	rest_verts: []f32,      // 12 floats/vert
	bones:      [][4]u16,   // top 4 bone indices per vertex
	weights:    [][4]f32,   // normalized weights per vertex (sum == 1.0)
	vcount:     int,
}

field_add :: proc(s: ^Field_Store, n: Node) -> i32 {
	if len(s.nodes) == 0 do append(&s.nodes, Node{}) // slot 0 reserved as null
	id := i32(len(s.nodes))
	append(&s.nodes, n)
	return id
}

@(private)
smin :: proc(a, b, k: f32) -> (d: f32, h: f32) {
	if k <= 1e-6 {
		if a <= b do return a, 1.0
		return b, 0.0
	}
	h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
	d = b + (a - b) * h - k * h * (1.0 - h)
	return d, h
}

@(private)
smax :: proc(a, b, k: f32) -> f32 {
	if k <= 1e-6 do return max(a, b)
	h := clamp(0.5 - 0.5 * (a - b) / k, 0.0, 1.0)
	return a + (b - a) * h + k * h * (1.0 - h)
}

// Fast exact tapered round-cone / capsule SDF (Inigo Quilez formulation).
@(private)
sd_round_cone :: proc(p, a, b: Vec3, r1, r2: f32) -> f32 {
	ba := b - a
	l2 := linalg.dot(ba, ba)
	if l2 < 1e-10 {
		return linalg.length(p - a) - max(r1, r2)
	}
	rr := r1 - r2
	a2 := l2 - rr * rr
	if a2 <= 1e-8 {
		// Degenerate cone (one sphere completely inside the other)
		da := linalg.length(p - a) - r1
		db := linalg.length(p - b) - r2
		return min(da, db)
	}
	il2 := 1.0 / l2
	pa := p - a
	y := linalg.dot(pa, ba)
	z := y - l2
	xv := pa * l2 - ba * y
	x2 := linalg.dot(xv, xv)
	y2 := y * y * l2
	z2 := z * z * l2
	k := math.sign(rr) * rr * rr * x2
	if math.sign(z) * a2 * z2 > k do return math.sqrt(x2 + z2) * il2 - r2
	if math.sign(y) * a2 * y2 < k do return math.sqrt(x2 + y2) * il2 - r1
	return (math.sqrt(x2 * a2 * il2) + y * rr) * il2 - r1
}

// Fast approximate ellipsoid SDF (exact along axes, smooth elsewhere).
@(private)
sd_ellipsoid :: proc(p, r: Vec3) -> f32 {
	rr := Vec3{max(r.x, 1e-4), max(r.y, 1e-4), max(r.z, 1e-4)}
	k0 := linalg.length(p / rr)
	k1 := linalg.length(p / (rr * rr))
	if k1 < 1e-6 do return -min(rr.x, min(rr.y, rr.z))
	return k0 * (k0 - 1.0) / k1
}

@(private)
sd_box :: proc(p, b: Vec3, rnd: f32) -> f32 {
	q := linalg.abs(p) - b
	return linalg.length(linalg.max(q, Vec3(0))) + min(max(q.x, max(q.y, q.z)), 0.0) - rnd
}

@(private)
sd_cylinder :: proc(p: Vec3, r, hh, rnd: f32) -> f32 {
	dx := math.sqrt(p.x * p.x + p.z * p.z) - r
	dy := abs(p.y) - hh
	return min(max(dx, dy), 0.0) + linalg.length(Vec3{max(dx, 0.0), max(dy, 0.0), 0.0}) - rnd
}

@(private)
sd_torus :: proc(p: Vec3, big_r, small_r: f32) -> f32 {
	qx := math.sqrt(p.x * p.x + p.z * p.z) - big_r
	return math.sqrt(qx * qx + p.y * p.y) - small_r
}

@(private)
trig_displace :: proc(p: Vec3, amp, freq: f32, seed: i32) -> f32 {
	fs := f32(seed) * 0.731
	s1 := math.sin(p.x * freq + fs) * math.sin(p.y * freq * 1.13 - fs * 0.7) * math.sin(p.z * freq * 0.91 + fs * 1.3)
	s2 := math.sin((p.x + p.z) * freq * 2.1 - fs) * math.cos((p.y - p.x) * freq * 1.9 + fs) * 0.4
	return (s1 + s2) * amp
}

// Distance-only fast evaluation (normals & AO taps).
eval_dist :: proc(s: ^Field_Store, id: i32, p: Vec3) -> f32 {
	if id <= 0 || int(id) >= len(s.nodes) do return 1e6
	n := &s.nodes[id]
	switch n.kind {
	case .Sphere:    return linalg.length(p) - n.f0
	case .Ellipsoid: return sd_ellipsoid(p, n.v0)
	case .Box:       return sd_box(p, n.v0, n.f0)
	case .Capsule:   return sd_round_cone(p, n.v0, n.v1, n.f0, n.f1)
	case .Cylinder:  return sd_cylinder(p, n.f0, n.f1, n.f2)
	case .Torus:     return sd_torus(p, n.f0, n.f1)
	case .Plane:     return linalg.dot(p, n.v0) - n.f0

	case .Translate: return eval_dist(s, n.a, p - n.v0)
	case .Rotate:    return eval_dist(s, n.a, n.rot * p)
	case .Scale:
		k := max(n.f0, 1e-4)
		return eval_dist(s, n.a, p / k) * k
	case .Mirror_X:  return eval_dist(s, n.a, Vec3{abs(p.x), p.y, p.z})
	case .Displace:  return eval_dist(s, n.a, p) + trig_displace(p, n.f0, n.f1, n.seed)

	case .Unite:            return min(eval_dist(s, n.a, p), eval_dist(s, n.b, p))
	case .Subtract:         return max(eval_dist(s, n.a, p), -eval_dist(s, n.b, p))
	case .Intersect:        return max(eval_dist(s, n.a, p), eval_dist(s, n.b, p))
	case .Smooth_Union:
		d, _ := smin(eval_dist(s, n.a, p), eval_dist(s, n.b, p), n.f0)
		return d
	case .Smooth_Subtract:  return smax(eval_dist(s, n.a, p), -eval_dist(s, n.b, p), n.f0)
	case .Smooth_Intersect: return smax(eval_dist(s, n.a, p), eval_dist(s, n.b, p), n.f0)
	case .Onion:            return abs(eval_dist(s, n.a, p)) - n.f0
	case .Grow:             return eval_dist(s, n.a, p) - n.f0

	case .Paint, .Paint_Grad: return eval_dist(s, n.a, p)
	}
	return 1e6
}

// Distance + blended RGB colour evaluation.
eval_sdf :: proc(s: ^Field_Store, id: i32, p: Vec3) -> (dist: f32, col: Vec3, has_col: bool) {
	if id <= 0 || int(id) >= len(s.nodes) do return 1e6, {0.8, 0.8, 0.8}, false
	n := &s.nodes[id]
	switch n.kind {
	case .Sphere:    return linalg.length(p) - n.f0, {0.8, 0.8, 0.8}, false
	case .Ellipsoid: return sd_ellipsoid(p, n.v0), {0.8, 0.8, 0.8}, false
	case .Box:       return sd_box(p, n.v0, n.f0), {0.8, 0.8, 0.8}, false
	case .Capsule:   return sd_round_cone(p, n.v0, n.v1, n.f0, n.f1), {0.8, 0.8, 0.8}, false
	case .Cylinder:  return sd_cylinder(p, n.f0, n.f1, n.f2), {0.8, 0.8, 0.8}, false
	case .Torus:     return sd_torus(p, n.f0, n.f1), {0.8, 0.8, 0.8}, false
	case .Plane:     return linalg.dot(p, n.v0) - n.f0, {0.8, 0.8, 0.8}, false

	case .Translate: return eval_sdf(s, n.a, p - n.v0)
	case .Rotate:    return eval_sdf(s, n.a, n.rot * p)
	case .Scale:
		k := max(n.f0, 1e-4)
		d, c, hc := eval_sdf(s, n.a, p / k)
		return d * k, c, hc
	case .Mirror_X:  return eval_sdf(s, n.a, Vec3{abs(p.x), p.y, p.z})
	case .Displace:
		d, c, hc := eval_sdf(s, n.a, p)
		return d + trig_displace(p, n.f0, n.f1, n.seed), c, hc

	case .Unite:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		if da <= db do return da, ca, ha
		return db, cb, hb
	case .Subtract:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		if da >= -db do return da, ca, ha
		return -db, cb if hb else ca, ha || hb
	case .Intersect:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		if da >= db do return da, ca, ha
		return db, cb, hb
	case .Smooth_Union:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		d, h := smin(da, db, n.f0)
		if ha && hb do return d, cb + (ca - cb) * h, true
		if ha do return d, ca, true
		if hb do return d, cb, true
		return d, {0.8, 0.8, 0.8}, false
	case .Smooth_Subtract:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		d := smax(da, -db, n.f0)
		if hb && ha {
			t := clamp(0.5 - 0.5 * (da + db) / max(n.f0, 1e-4), 0.0, 1.0)
			return d, ca + (cb - ca) * t, true
		}
		return d, ca, ha
	case .Smooth_Intersect:
		da, ca, ha := eval_sdf(s, n.a, p)
		db, cb, hb := eval_sdf(s, n.b, p)
		d := smax(da, db, n.f0)
		if ha && hb {
			t := clamp(0.5 + 0.5 * (da - db) / max(n.f0, 1e-4), 0.0, 1.0)
			return d, ca + (cb - ca) * t, true
		}
		return d, ca if da >= db else cb, ha || hb
	case .Onion:
		d, c, hc := eval_sdf(s, n.a, p)
		return abs(d) - n.f0, c, hc
	case .Grow:
		d, c, hc := eval_sdf(s, n.a, p)
		return d - n.f0, c, hc

	case .Paint:
		d, _, _ := eval_sdf(s, n.a, p)
		return d, n.v0, true
	case .Paint_Grad:
		d, _, _ := eval_sdf(s, n.a, p)
		span := n.f1 - n.f0
		t := clamp((p.y - n.f0) / span, 0.0, 1.0) if abs(span) > 1e-6 else 0.5
		return d, n.v1 + (n.v0 - n.v1) * t, true
	}
	return 1e6, {0.8, 0.8, 0.8}, false
}

// 4-tap tetrahedron gradient normal (smooth, fast, avoids axis bias).
eval_normal :: proc(s: ^Field_Store, id: i32, p: Vec3, eps: f32) -> Vec3 {
	e := max(eps, 1e-4)
	k0 := Vec3{1, -1, -1}
	k1 := Vec3{-1, -1, 1}
	k2 := Vec3{-1, 1, -1}
	k3 := Vec3{1, 1, 1}
	g := k0 * eval_dist(s, id, p + k0 * e) +
	     k1 * eval_dist(s, id, p + k1 * e) +
	     k2 * eval_dist(s, id, p + k2 * e) +
	     k3 * eval_dist(s, id, p + k3 * e)
	ln := linalg.length(g)
	if ln < 1e-8 do return {0, 1, 0}
	return g / ln
}

// 3-tap SDF ambient occlusion along normal.
eval_ao :: proc(s: ^Field_Store, id: i32, p, n: Vec3, strength: f32, step_scale: f32) -> f32 {
	if strength <= 0.0 do return 1.0
	occ: f32 = 0.0
	w: f32 = 1.0
	for i in 1 ..= 3 {
		h := step_scale * (f32(i) * 1.15)
		d := eval_dist(s, id, p + n * h)
		occ += (h - d) * w
		w *= 0.65
	}
	return clamp(1.0 - occ * strength * 2.1, clamp(1.0 - strength, 0.05, 1.0), 1.0)
}

euler_inv_rot :: proc(yaw_deg, pitch_deg, roll_deg: f32) -> matrix[3, 3]f32 {
	cy, sy := math.cos(math.to_radians(yaw_deg)), math.sin(math.to_radians(yaw_deg))
	cp, sp := math.cos(math.to_radians(pitch_deg)), math.sin(math.to_radians(pitch_deg))
	cr, sr := math.cos(math.to_radians(roll_deg)), math.sin(math.to_radians(roll_deg))
	ry := matrix[3, 3]f32{cy, 0, sy,  0, 1, 0,  -sy, 0, cy}
	rx := matrix[3, 3]f32{1, 0, 0,  0, cp, -sp,  0, sp, cp}
	rz := matrix[3, 3]f32{cr, -sr, 0,  sr, cr, 0,  0, 0, 1}
	return linalg.transpose(ry * rx * rz)
}

// ---------------------------------------------------------------------------
// Surface Nets Isosurface Mesher
// ---------------------------------------------------------------------------

@(private)
CUBE_EDGES :: [12][2]int{
	{0, 1}, {2, 3}, {4, 5}, {6, 7},
	{0, 2}, {1, 3}, {4, 6}, {5, 7},
	{0, 4}, {1, 5}, {2, 6}, {3, 7},
}

@(private)
CORNER_OFFSETS :: [8][3]int{
	{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {1, 1, 0},
	{0, 0, 1}, {1, 0, 1}, {0, 1, 1}, {1, 1, 1},
}

extract_surface_nets :: proc(
	s: ^Field_Store, id: i32,
	bmin, bmax: Vec3,
	res: int,
	ao_strength: f32,
	uv_scale: f32,
	allocator := context.allocator,
) -> Mesh_Data {
	md := Mesh_Data{
		vertices = make([dynamic]f32, allocator),
		indices  = make([dynamic]i32, allocator),
	}
	ext := bmax - bmin
	max_ext := max(ext.x, max(ext.y, ext.z))
	if max_ext < 1e-5 do return md

	r := clamp(res, 8, 96)
	cell := max_ext / f32(r)
	// Pad all 6 faces and force outer shell > 0 so Surface Nets never clips open holes.
	pad := cell * 1.6
	bmin2 := bmin - pad
	bmax2 := bmax + pad
	ext2 := bmax2 - bmin2
	nx := clamp(int(math.ceil(ext2.x / cell)), 4, 96)
	ny := clamp(int(math.ceil(ext2.y / cell)), 4, 96)
	nz := clamp(int(math.ceil(ext2.z / cell)), 4, 96)
	step := Vec3{ext2.x / f32(nx), ext2.y / f32(ny), ext2.z / f32(nz)}

	// 1. Sample scalar field at all grid corners.
	sx := nx + 1
	sy := ny + 1
	grid := make([]f32, sx * sy * (nz + 1), context.temp_allocator)
	gidx :: #force_inline proc(x, y, z, sx, sy: int) -> int { return x + sx * (y + sy * z) }

	// Blocks that are far from the surface need one sample, and most blocks are. Twice the reach of a block, because
	// an ellipsoid's distance is only about right.
	BLOCK :: 4
	bx, by := nx / BLOCK + 1, ny / BLOCK + 1
	far := make([]f32, bx * by * (nz / BLOCK + 1), context.temp_allocator)
	reach := linalg.length(step) * f32(BLOCK - 1) * 0.5
	for &f, i in far {
		o := [3]int{i % bx, i / bx % by, i / (bx * by)} * BLOCK
		mid := Vec3{f32(o.x), f32(o.y), f32(o.z)} + f32(BLOCK - 1) * 0.5
		d := eval_dist(s, id, bmin2 + mid * step)
		f = d if abs(d) > reach * 2.0 else 0.0
	}

	shell_min := cell * 0.05
	for z in 0 ..= nz {
		pz := bmin2.z + f32(z) * step.z
		on_z := z == 0 || z == nz
		for y in 0 ..= ny {
			py := bmin2.y + f32(y) * step.y
			on_yz := on_z || y == 0 || y == ny
			for x in 0 ..= nx {
				px := bmin2.x + f32(x) * step.x
				d := far[x / BLOCK + bx * (y / BLOCK + by * (z / BLOCK))]
				if d == 0.0 do d = eval_dist(s, id, {px, py, pz})
				if on_yz || x == 0 || x == nx {
					d = max(d, shell_min)
				}
				grid[gidx(x, y, z, sx, sy)] = d
			}
		}
	}

	// 2. For every sign-changing cell, compute smooth Surface Nets vertex + Newton snap.
	cell_vert := make([]i32, nx * ny * nz, context.temp_allocator)
	for i in 0 ..< len(cell_vert) do cell_vert[i] = -1
	cidx :: #force_inline proc(x, y, z, nx, ny: int) -> int { return x + nx * (y + ny * z) }
	normal_eps := cell * 0.25
	ao_step := cell * 1.1
	corners := CORNER_OFFSETS

	for z in 0 ..< nz {
		for y in 0 ..< ny {
			for x in 0 ..< nx {
				vals: [8]f32
				mask: u8 = 0
				for c in 0 ..< 8 {
					co := corners[c]
					v := grid[gidx(x + co[0], y + co[1], z + co[2], sx, sy)]
					vals[c] = v
					if v < 0.0 do mask |= 1 << u8(c)
				}
				if mask == 0 || mask == 255 do continue

				sum := Vec3(0)
				crossings: f32 = 0.0
				for e in CUBE_EDGES {
					v0 := vals[e[0]]
					v1 := vals[e[1]]
					if (v0 < 0.0) == (v1 < 0.0) do continue
					denom := v0 - v1
					t := clamp(v0 / denom, 0.0, 1.0) if abs(denom) > 1e-8 else 0.5
					c0 := corners[e[0]]
					c1 := corners[e[1]]
					sum.x += f32(c0[0]) + (f32(c1[0]) - f32(c0[0])) * t
					sum.y += f32(c0[1]) + (f32(c1[1]) - f32(c0[1])) * t
					sum.z += f32(c0[2]) + (f32(c1[2]) - f32(c0[2])) * t
					crossings += 1.0
				}
				avg := sum / max(crossings, 1.0)
				p := Vec3{
					bmin2.x + (f32(x) + avg.x) * step.x,
					bmin2.y + (f32(y) + avg.y) * step.y,
					bmin2.z + (f32(z) + avg.z) * step.z,
				}

				// 2 Newton projection steps onto exact smooth isosurface.
				for _ in 0 ..< 2 {
					d := eval_dist(s, id, p)
					n := eval_normal(s, id, p, normal_eps)
					p -= n * clamp(d, -cell * 0.55, cell * 0.55)
				}

				_, col, hc := eval_sdf(s, id, p)
				if !hc do col = {0.82, 0.82, 0.84}
				norm := eval_normal(s, id, p, normal_eps)
				ao := eval_ao(s, id, p, norm, ao_strength, ao_step)
				col *= ao

				// Triplanar box-projected UVs (no polar pinch).
				ax, ay, az := abs(norm.x), abs(norm.y), abs(norm.z)
				u, v: f32
				if ax >= ay && ax >= az {
					u = p.z * uv_scale
					v = p.y * uv_scale
				} else if ay >= ax && ay >= az {
					u = p.x * uv_scale
					v = p.z * uv_scale
				} else {
					u = p.x * uv_scale
					v = p.y * uv_scale
				}

				vid := i32(md.vertex_count)
				cell_vert[cidx(x, y, z, nx, ny)] = vid
				append(&md.vertices, p.x, p.y, p.z, norm.x, norm.y, norm.z, u, v, clamp(col.r, 0, 1), clamp(col.g, 0, 1), clamp(col.b, 0, 1), 1.0)
				md.vertex_count += 1
			}
		}
	}

	// Helper: triangulate quad along shorter diagonal for smoother curved surfaces.
	emit_quad :: proc(md: ^Mesh_Data, v00, v10, v11, v01: i32, flip: bool) {
		if v00 < 0 || v10 < 0 || v11 < 0 || v01 < 0 do return
		p00 := Vec3{md.vertices[v00 * 12], md.vertices[v00 * 12 + 1], md.vertices[v00 * 12 + 2]}
		p10 := Vec3{md.vertices[v10 * 12], md.vertices[v10 * 12 + 1], md.vertices[v10 * 12 + 2]}
		p11 := Vec3{md.vertices[v11 * 12], md.vertices[v11 * 12 + 1], md.vertices[v11 * 12 + 2]}
		p01 := Vec3{md.vertices[v01 * 12], md.vertices[v01 * 12 + 1], md.vertices[v01 * 12 + 2]}
		d0 := linalg.dot(p11 - p00, p11 - p00)
		d1 := linalg.dot(p01 - p10, p01 - p10)
		if !flip {
			if d0 <= d1 {
				append(&md.indices, v00, v10, v11, v00, v11, v01)
			} else {
				append(&md.indices, v00, v10, v01, v10, v11, v01)
			}
		} else {
			if d0 <= d1 {
				append(&md.indices, v00, v11, v10, v00, v01, v11)
			} else {
				append(&md.indices, v00, v01, v10, v10, v01, v11)
			}
		}
		md.triangle_count += 2
	}

	// 3. Emit one quad per sign-changing interior grid edge.
	// X-axis edges: u=+Y, v=+Z -> u x v = +X
	for z in 1 ..< nz {
		for y in 1 ..< ny {
			for x in 0 ..< nx {
				d0 := grid[gidx(x, y, z, sx, sy)]
				d1 := grid[gidx(x + 1, y, z, sx, sy)]
				if (d0 < 0.0) == (d1 < 0.0) do continue
				emit_quad(&md,
					cell_vert[cidx(x, y - 1, z - 1, nx, ny)],
					cell_vert[cidx(x, y,     z - 1, nx, ny)],
					cell_vert[cidx(x, y,     z,     nx, ny)],
					cell_vert[cidx(x, y - 1, z,     nx, ny)],
					d0 >= 0.0,
				)
			}
		}
	}
	// Y-axis edges: u=+Z, v=+X -> u x v = +Y
	for z in 1 ..< nz {
		for y in 0 ..< ny {
			for x in 1 ..< nx {
				d0 := grid[gidx(x, y, z, sx, sy)]
				d1 := grid[gidx(x, y + 1, z, sx, sy)]
				if (d0 < 0.0) == (d1 < 0.0) do continue
				emit_quad(&md,
					cell_vert[cidx(x - 1, y, z - 1, nx, ny)],
					cell_vert[cidx(x - 1, y, z,     nx, ny)],
					cell_vert[cidx(x,     y, z,     nx, ny)],
					cell_vert[cidx(x,     y, z - 1, nx, ny)],
					d0 >= 0.0,
				)
			}
		}
	}
	// Z-axis edges: u=+X, v=+Y -> u x v = +Z
	for z in 0 ..< nz {
		for y in 1 ..< ny {
			for x in 1 ..< nx {
				d0 := grid[gidx(x, y, z, sx, sy)]
				d1 := grid[gidx(x, y, z + 1, sx, sy)]
				if (d0 < 0.0) == (d1 < 0.0) do continue
				emit_quad(&md,
					cell_vert[cidx(x - 1, y - 1, z, nx, ny)],
					cell_vert[cidx(x,     y - 1, z, nx, ny)],
					cell_vert[cidx(x,     y,     z, nx, ny)],
					cell_vert[cidx(x - 1, y,     z, nx, ny)],
					d0 >= 0.0,
				)
			}
		}
	}

	return md
}

// ---------------------------------------------------------------------------
// Fast Native 4-Bone Linear Blend Skinning (LBS)
// ---------------------------------------------------------------------------

build_skin :: proc(verts: []f32, bone_capsules: []f32, smoothness: f32, allocator := context.allocator) -> Skin_Data {
	vcount := len(verts) / 12
	n_bones := len(bone_capsules) / 8
	rest := make([]f32, len(verts), allocator)
	copy(rest, verts)
	b_idx := make([][4]u16, vcount, allocator)
	b_w := make([][4]f32, vcount, allocator)
	if n_bones <= 0 || vcount <= 0 do return Skin_Data{rest_verts = rest, bones = b_idx, weights = b_w, vcount = vcount}

	sm := max(smoothness, 0.005)
	for vi in 0 ..< vcount {
		o := vi * 12
		p := Vec3{verts[o], verts[o + 1], verts[o + 2]}

		top_i: [4]u16
		top_d: [4]f32 = {1e30, 1e30, 1e30, 1e30}
		for bi in 0 ..< n_bones {
			bo := bi * 8
			bone := u16(max(0, int(bone_capsules[bo])))
			a := Vec3{bone_capsules[bo + 1], bone_capsules[bo + 2], bone_capsules[bo + 3]}
			b := Vec3{bone_capsules[bo + 4], bone_capsules[bo + 5], bone_capsules[bo + 6]}
			r := bone_capsules[bo + 7]
			ba := b - a
			l2 := linalg.dot(ba, ba)
			t: f32 = 0.0
			if l2 > 1e-8 do t = clamp(linalg.dot(p - a, ba) / l2, 0.0, 1.0)
			closest := a + ba * t
			d := max(0.0, linalg.length(p - closest) - r)

			// Insertion into sorted top-4 list
			if d < top_d[3] {
				pos := 3
				for pos > 0 && d < top_d[pos - 1] {
					top_d[pos] = top_d[pos - 1]
					top_i[pos] = top_i[pos - 1]
					pos -= 1
				}
				top_d[pos] = d
				top_i[pos] = bone
			}
		}

		// Relative exponential falloff keeps weights sharp and avoids underflow.
		min_d := top_d[0]
		ws: [4]f32
		sum: f32 = 0.0
		for k in 0 ..< 4 {
			if top_d[k] >= 1e29 do continue
			w := math.exp(-(top_d[k] - min_d) / sm)
			ws[k] = w
			sum += w
		}
		if sum > 1e-8 {
			inv := 1.0 / sum
			for k in 0 ..< 4 do ws[k] *= inv
		} else {
			ws[0] = 1.0
		}
		b_idx[vi] = top_i
		b_w[vi] = ws
	}

	return Skin_Data{rest_verts = rest, bones = b_idx, weights = b_w, vcount = vcount}
}

deform_skin :: proc(skin: ^Skin_Data, skin_matrices: []f32, out: []f32) {
	n_mats := len(skin_matrices) / 16
	if n_mats <= 0 {
		copy(out, skin.rest_verts)
		return
	}
	for vi in 0 ..< skin.vcount {
		o := vi * 12
		px := skin.rest_verts[o]
		py := skin.rest_verts[o + 1]
		pz := skin.rest_verts[o + 2]
		nx := skin.rest_verts[o + 3]
		ny := skin.rest_verts[o + 4]
		nz := skin.rest_verts[o + 5]

		rx, ry, rz: f32 = 0, 0, 0
		rnx, rny, rnz: f32 = 0, 0, 0
		bi := skin.bones[vi]
		bw := skin.weights[vi]
		for k in 0 ..< 4 {
			w := bw[k]
			if w <= 1e-5 do continue
			idx := int(bi[k])
			if idx >= n_mats do continue
			m := idx * 16
			// Column-major matrix[col * 4 + row]
			rx  += w * (skin_matrices[m + 0] * px + skin_matrices[m + 4] * py + skin_matrices[m + 8]  * pz + skin_matrices[m + 12])
			ry  += w * (skin_matrices[m + 1] * px + skin_matrices[m + 5] * py + skin_matrices[m + 9]  * pz + skin_matrices[m + 13])
			rz  += w * (skin_matrices[m + 2] * px + skin_matrices[m + 6] * py + skin_matrices[m + 10] * pz + skin_matrices[m + 14])
			rnx += w * (skin_matrices[m + 0] * nx + skin_matrices[m + 4] * ny + skin_matrices[m + 8]  * nz)
			rny += w * (skin_matrices[m + 1] * nx + skin_matrices[m + 5] * ny + skin_matrices[m + 9]  * nz)
			rnz += w * (skin_matrices[m + 2] * nx + skin_matrices[m + 6] * ny + skin_matrices[m + 10] * nz)
		}
		nl := math.sqrt(rnx * rnx + rny * rny + rnz * rnz)
		if nl > 1e-8 {
			inv := 1.0 / nl
			rnx *= inv
			rny *= inv
			rnz *= inv
		} else {
			rnx = nx
			rny = ny
			rnz = nz
		}
		out[o]      = rx
		out[o + 1]  = ry
		out[o + 2]  = rz
		out[o + 3]  = rnx
		out[o + 4]  = rny
		out[o + 5]  = rnz
		out[o + 6]  = skin.rest_verts[o + 6]
		out[o + 7]  = skin.rest_verts[o + 7]
		out[o + 8]  = skin.rest_verts[o + 8]
		out[o + 9]  = skin.rest_verts[o + 9]
		out[o + 10] = skin.rest_verts[o + 10]
		out[o + 11] = skin.rest_verts[o + 11]
	}
}
