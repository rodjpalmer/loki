// loki/csg/collide.odin:
// Rays, spheres and walking against a Solid of any shape, hollow ones too. The polygons are kept
// in a tree of boxes, made when it is first needed.
package loki_csg

import "base:runtime"
import "core:math"
import "core:slice"

@(private)
Box_Node :: struct {
	mn, mx: Vec3,
	next:   int,            // the first of its two children, which lie side by side; 0 for a leaf
	first:  int,            // of its polygons, in Solid_Data.order
	count:  int,
}

@(private)
solid_destroy :: proc(s: ^Solid_Data) {
	polys_destroy(&s.polys, runtime.heap_allocator())
	delete(s.boxes)
	delete(s.order)
	s.boxes, s.order = nil, nil
}

@(private)
ensure_boxes :: proc(s: ^Solid_Data) {
	if s.boxes != nil || len(s.polys) == 0 do return
	alloc := runtime.heap_allocator()
	n := len(s.polys)
	s.boxes = make([dynamic]Box_Node, 0, n, alloc)
	s.order = make([dynamic]int, n, alloc)
	for &o, i in s.order do o = i
	mns := make([]Vec3, n, context.temp_allocator)
	mxs := make([]Vec3, n, context.temp_allocator)
	for p, i in s.polys do mns[i], mxs[i] = bounds(p.verts[:])
	append(&s.boxes, Box_Node{first = 0, count = n})
	for at := 0; at < len(s.boxes); at += 1 {
		nd := s.boxes[at]
		list := s.order[nd.first:][:nd.count]
		nd.mn, nd.mx = mns[list[0]], mxs[list[0]]
		for i in list do for k in 0 ..< 3 {
			nd.mn[k] = min(nd.mn[k], mns[i][k])
			nd.mx[k] = max(nd.mx[k], mxs[i][k])
		}
		if nd.count > 4 {
			size := nd.mx - nd.mn
			Sorter :: struct { mns, mxs: []Vec3, axis: int }
			by := Sorter{mns, mxs, 0}
			for k in 1 ..< 3 do if size[k] > size[by.axis] do by.axis = k
			context.user_ptr = &by
			slice.sort_by(list, proc(a, b: int) -> bool {
				by := (^Sorter)(context.user_ptr)
				return by.mns[a][by.axis] + by.mxs[a][by.axis] < by.mns[b][by.axis] + by.mxs[b][by.axis]
			})
			half := nd.count / 2
			nd.next = len(s.boxes)
			append(&s.boxes, Box_Node{first = nd.first, count = half})
			append(&s.boxes, Box_Node{first = nd.first + half, count = nd.count - half})
		}
		s.boxes[at] = nd
	}
}

@(private)
ray_vs_solid :: proc(s: ^Solid_Data, origin, dir: Vec3, max_dist: f64) -> Ray_Hit {
	best := Ray_Hit{t = max_dist, entity_index = -1, brush_index = -1}
	d := v3_norm(dir)
	if len(s.polys) == 0 || v3_dot(d, d) < 0.5 do return best
	ensure_boxes(s)
	stack: [96]int
	top := 1
	for top > 0 {
		top -= 1
		nd := s.boxes[stack[top]]
		if !ray_aabb_test(origin, d, nd.mn - 1e-7, nd.mx + 1e-7, best.t) do continue
		if nd.next > 0 {
			stack[top], stack[top + 1] = nd.next, nd.next + 1
			top += 2
			continue
		}
		for i in s.order[nd.first:][:nd.count] {
			p := s.polys[i]
			slope := v3_dot(p.plane.n, d)
			if abs(slope) < 1e-12 do continue
			t := (p.plane.w - v3_dot(p.plane.n, origin)) / slope
			if t < 0 || t >= best.t do continue
			at := origin + d * t
			if !over_polygon(at, p, 1e-7) do continue
			best = Ray_Hit{hit = true, t = t, pos = at, normal = p.plane.n, material = p.material, entity_index = -1, brush_index = -1}
		}
	}
	return best
}

@(private)
over_polygon :: proc(at: Vec3, p: Polygon, slack: f64) -> bool {
	n := len(p.verts)
	for i in 0 ..< n {
		a := p.verts[i].pos
		e := p.verts[(i + 1) % n].pos - a
		if v3_dot(at - a, v3_cross(p.plane.n, e)) < -slack * v3_len(e) do return false
	}
	return true
}

// Whichever way you look from inside, you see the back of the surface first. Three crooked
// directions vote, in case one of them runs along an edge.
@(private)
is_inside :: proc(s: ^Solid_Data, p: Vec3) -> bool {
	for k in 0 ..< 3 do if p[k] < s.aabb_min[k] || p[k] > s.aabb_max[k] do return false
	far := v3_len(s.aabb_max - s.aabb_min) * 2 + 1
	looks := [3]Vec3{{0.5377, 0.7213, 0.4367}, {-0.6581, 0.2239, 0.7189}, {0.1931, -0.8627, -0.4673}}
	votes := 0
	for d, i in looks {
		h := ray_vs_solid(s, p, d, far)
		if h.hit && v3_dot(h.normal, d) > 0 do votes += 1
		if votes == 2 || i + 1 - votes == 2 do break
	}
	return votes >= 2
}

// The nearest place on the surface, if it is nearer than `limit`
@(private)
nearest_on_solid :: proc(s: ^Solid_Data, c: Vec3, limit: f64) -> (at: Vec3, dist: f64, poly: int) {
	poly = -1
	best := limit * limit
	if len(s.polys) == 0 do return {}, limit, -1
	ensure_boxes(s)
	gap :: proc(c, mn, mx: Vec3) -> f64 {
		sum := 0.0
		for k in 0 ..< 3 {
			d := max(mn[k] - c[k], 0, c[k] - mx[k])
			sum += d * d
		}
		return sum
	}
	stack: [96]int
	top := 1
	for top > 0 {
		top -= 1
		nd := s.boxes[stack[top]]
		if gap(c, nd.mn, nd.mx) >= best do continue
		if nd.next > 0 {
			l, r := nd.next, nd.next + 1
			if gap(c, s.boxes[l].mn, s.boxes[l].mx) < gap(c, s.boxes[r].mn, s.boxes[r].mx) do l, r = r, l
			stack[top], stack[top + 1] = l, r       // the nearer one first
			top += 2
			continue
		}
		for i in s.order[nd.first:][:nd.count] {
			q := closest_point_on_polygon(c, s.polys[i])
			d := v3_dot(c - q, c - q)
			if d < best { best = d; at = q; poly = i }
		}
	}
	return at, math.sqrt(best), poly
}

// Is the sphere in the solid, and which is the shortest way out?
@(private)
sphere_vs_solid :: proc(s: ^Solid_Data, c: Vec3, r: f64) -> (hit: bool, push, normal: Vec3, mat: string) {
	for k in 0 ..< 3 do if c[k] + r < s.aabb_min[k] || c[k] - r > s.aabb_max[k] do return
	inside := is_inside(s, c)
	at, dist, i := nearest_on_solid(s, c, 1e30 if inside else r)
	if i < 0 do return
	p := s.polys[i]
	normal = p.plane.n
	if dist > 1e-9 do normal = (at - c) / dist if inside else (c - at) / dist
	return true, normal * (r + dist if inside else r - dist), normal, p.material
}

@(private)
resolve_sphere_solid :: proc(s: ^Solid_Data, center: Vec3, radius: f64) -> (pos: Vec3, hit: bool, normal: Vec3, mat: string) {
	pos = center
	for _ in 0 ..< 8 {
		h, push, n, m := sphere_vs_solid(s, pos, radius)
		if !h || v3_len(push) < 1e-7 do break
		pos += push
		hit, normal, mat = true, n, m
	}
	return
}

@(private)
Stand :: struct {
	feet:                 Vec3,
	hit:                  bool,
	ground, wall, ceiling: bool,
	normal:               Vec3,
	material:             string,
}

// A capsule that stands up, as two or three spheres
@(private)
resolve_capsule_solid :: proc(s: ^Solid_Data, feet: Vec3, r, h: f64) -> Stand {
	st := Stand{feet = feet}
	at := [3]f64{r, h - r, h * 0.5}
	count := 3 if h > r * 3.2 else 2
	for _ in 0 ..< 6 {
		moved := false
		for k in 0 ..< count {
			ok, push, n, mat := sphere_vs_solid(s, st.feet + {0, at[k], 0}, r)
			if !ok || v3_len(push) < 1e-7 do continue
			st.feet += push
			st.hit, st.normal, st.material = true, n, mat
			if n.y > 0.65 do st.ground = true
			else if n.y < -0.65 do st.ceiling = true
			else do st.wall = true
			moved = true
		}
		if !moved do break
	}
	return st
}

// Like move_and_slide_map, against a solid
@(private)
slide_vs_solid :: proc(s: ^Solid_Data, feet, vel: Vec3, radius, height, dt, step_height: f64) -> Slide_Result {
	res := Slide_Result{pos = feet, vel = vel}
	if dt <= 0 do return res
	r := max(radius, 0.05)
	h := max(height, r * 2)
	steps := clamp(int(math.ceil(v3_len(vel * dt) / (r * 0.45))), 1, 64)
	sub := dt / f64(steps)
	for _ in 0 ..< steps {
		from := res.pos
		st := resolve_capsule_solid(s, from + res.vel * sub, r, h)
		along := Vec3{res.vel.x, 0, res.vel.z} * sub
		if st.wall && step_height > 0.01 && v3_len(along) > 0.05 * sub {
			// over a step: up, forward, and down until there is something to stand on
			up := resolve_capsule_solid(s, from + along + {0, step_height, 0}, r, h)
			flat :: proc(d: Vec3) -> f64 { return math.sqrt(d.x * d.x + d.z * d.z) }
			if !up.ceiling && flat(up.feet - from) > flat(st.feet - from) + 1e-4 {
				for k in 1 ..= 6 {
					down := resolve_capsule_solid(s, up.feet - {0, step_height * f64(k) / 6, 0}, r, h)
					if !down.ground && !(down.hit && down.normal.y > 0.25) do continue
					st = down
					st.ground, st.wall, st.ceiling = true, false, false
					break
				}
			}
		}
		res.pos = st.feet
		if !st.hit do continue
		res.hit_normal, res.hit_material = st.normal, st.material
		res.on_ground |= st.ground
		res.on_wall |= st.wall
		res.on_ceiling |= st.ceiling
		if into := v3_dot(res.vel, st.normal); into < 0 {
			rising := res.vel.y > 0
			res.vel -= st.normal * into
			// walking against an edge or a slope lifts the feet, but doesn't throw them up
			if !rising do res.vel.y = min(res.vel.y, 0)
		}
	}
	return res
}
