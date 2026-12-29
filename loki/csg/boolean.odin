// loki/csg/boolean.odin:
// union, difference and intersection. Each solid becomes a BSP tree that only answers "inside or
// outside?", and the faces of the other solid are cut by it. What is left is put together again:
// - a face of which every piece survives comes back as it was
// - pieces that lie side by side in one plane, with the same material, colour and texture
//   mapping, are joined while the result stays convex (simplify)
// Joining takes away corners in the middle of straight edges, where a neighbour may still have
// one. seal puts them back when a mesh is made, so that there are no cracks.
package loki_csg

import "base:runtime"
import "core:math"
import "core:mem/virtual"
import "core:slice"
import "core:strings"

@(private) WELD :: 3e-5          // corners nearer than this are the same corner
@(private) STRAIGHT :: 1e-6      // a corner this near to the line between its neighbours isn't one

@(private)
Op :: enum { Union, Difference, Intersection }

// A face, or a piece of one. Its memory belongs to the arena of the operation.
@(private)
Cut :: struct {
	verts:    []Vertex,
	plane:    Plane,
	material: string,
	src:      int,           // the face it was cut from
}

// --- The tree -----------------------------------------------------------------

@(private) COPLANAR :: 0
@(private) FRONT    :: 1
@(private) BACK     :: 2
@(private) SPANNING :: 3

@(private) OUTSIDE :: -1
@(private) INSIDE  :: -2

@(private)
Tree_Node :: struct {
	plane:       Plane,
	front, back: int,        // a node, or OUTSIDE or INSIDE
}

// A convex solid gives a chain as long as it has faces, so nothing here recurses by depth.
@(private)
tree_build :: proc(faces: []Cut) -> []Tree_Node {
	Job :: struct { faces: []Cut, parent: int, front: bool }
	nodes := make([dynamic]Tree_Node, 0, len(faces) * 2)
	jobs := make([dynamic]Job, 0, 64)
	append(&jobs, Job{faces, -1, false})
	for len(jobs) > 0 {
		job := pop(&jobs)
		id := len(nodes)
		if job.parent >= 0 {
			if job.front do nodes[job.parent].front = id
			else do nodes[job.parent].back = id
		}
		pl := job.faces[choose_plane(job.faces)].plane
		append(&nodes, Tree_Node{pl, OUTSIDE, INSIDE})
		front := make([dynamic]Cut, 0, len(job.faces) / 2)
		back := make([dynamic]Cut, 0, len(job.faces))
		for c in job.faces {
			switch side_of(pl, c.verts) {
			case COPLANAR:
			case FRONT: append(&front, c)
			case BACK:  append(&back, c)
			case SPANNING:
				f, b := cut_in_two(pl, c)
				if len(f.verts) >= 3 do append(&front, f)
				if len(b.verts) >= 3 do append(&back, b)
			}
		}
		if len(front) > 0 do append(&jobs, Job{front[:], id, true})
		if len(back) > 0 do append(&jobs, Job{back[:], id, false})
	}
	return nodes[:]
}

// Of a few candidates, the plane that cuts the fewest faces and has as many on each side
@(private)
choose_plane :: proc(faces: []Cut) -> int {
	n := len(faces)
	if n <= 4 do return 0
	samples := min(n, 12)
	best, best_score := 0, max(int)
	step := max(n / 24, 1)
	for s in 0 ..< samples {
		i := s * n / samples
		fc, bc, sc := 0, 0, 0
		for k := 0; k < n; k += step {
			switch side_of(faces[i].plane, faces[k].verts) {
			case FRONT:    fc += 1
			case BACK:     bc += 1
			case SPANNING: sc += 1
			}
		}
		score := abs(fc - bc) + sc * 4
		if score < best_score { best_score = score; best = i }
	}
	return best
}

@(private)
side_of :: proc(pl: Plane, verts: []Vertex) -> int {
	kind := COPLANAR
	for v in verts {
		t := v3_dot(pl.n, v.pos) - pl.w
		if t > CSG_EPS do kind |= FRONT
		else if t < -CSG_EPS do kind |= BACK
	}
	return kind
}

@(private)
cut_in_two :: proc(pl: Plane, c: Cut) -> (front, back: Cut) {
	n := len(c.verts)
	f := make([dynamic]Vertex, 0, n + 1)
	b := make([dynamic]Vertex, 0, n + 1)
	for i in 0 ..< n {
		vi, vj := c.verts[i], c.verts[(i + 1) % n]
		di, dj := v3_dot(pl.n, vi.pos) - pl.w, v3_dot(pl.n, vj.pos) - pl.w
		if di >= -CSG_EPS do append(&f, vi)
		if di <= CSG_EPS do append(&b, vi)
		if (di > CSG_EPS && dj < -CSG_EPS) || (di < -CSG_EPS && dj > CSG_EPS) {
			v := vert_lerp(vi, vj, di / (di - dj))
			append(&f, v)
			append(&b, v)
		}
	}
	front, back = c, c
	front.verts, back.verts = f[:], b[:]
	return
}

// What to keep of a face: the parts outside or inside the other solid. Where it lies in the
// surface of the other solid it counts as being in front of it, or behind it.
@(private)
Rule :: struct {
	outside:         bool,
	same, opposed:   int,   // FRONT or BACK, when both look the same way, or at each other
}

@(private)
sift :: proc(nodes: []Tree_Node, start: int, c: Cut, rule: Rule, out: ^[dynamic]Cut) {
	c := c
	at := start
	for {
		if at < 0 {
			if (at == OUTSIDE) == rule.outside do append(out, c)
			return
		}
		nd := nodes[at]
		switch side_of(nd.plane, c.verts) {
		case COPLANAR:
			way := rule.same if v3_dot(nd.plane.n, c.plane.n) > 0 else rule.opposed
			at = nd.front if way == FRONT else nd.back
		case FRONT: at = nd.front
		case BACK:  at = nd.back
		case SPANNING:
			f, b := cut_in_two(nd.plane, c)
			if len(f.verts) >= 3 do sift(nodes, nd.front, f, rule, out)
			if len(b.verts) < 3 do return
			c = b
			at = nd.back
		}
	}
}

@(private)
csg_boolean :: proc(a_polys, b_polys: []Polygon, op: Op, out_alloc: runtime.Allocator) -> [dynamic]Polygon {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil do return make([dynamic]Polygon, 0, out_alloc)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	// where they have the same direction, only a's face stays; where they look at each other, neither
	rule_a, rule_b: Rule
	switch op {
	case .Union:
		rule_a = {true, FRONT, BACK}
		rule_b = {true, BACK, BACK}
	case .Difference:
		rule_a = {true, BACK, FRONT}
		rule_b = {false, FRONT, FRONT}
	case .Intersection:
		rule_a = {false, BACK, FRONT}
		rule_b = {false, FRONT, FRONT}
	}
	kept := make([dynamic]Cut, 0, len(a_polys) + len(b_polys))
	sift_all(a_polys, b_polys, rule_a, 0, &kept)
	from_b := len(kept)
	sift_all(b_polys, a_polys, rule_b, len(a_polys), &kept)
	if op == .Difference {
		for &c in kept[from_b:] {
			turned := make([]Vertex, len(c.verts))
			for v, i in c.verts {
				turned[len(turned) - 1 - i] = v
				turned[len(turned) - 1 - i].normal = -v.normal
			}
			c.verts = turned
			c.plane = plane_flip(c.plane)
		}
	}
	join(&kept)
	return to_polygons(kept[:], out_alloc)
}

// Appends what the rule keeps of `polys`, whose other solid is `others`.
@(private)
sift_all :: proc(polys, others: []Polygon, rule: Rule, first_src: int, out: ^[dynamic]Cut) {
	mn, mx := compute_aabb(others)
	nodes: []Tree_Node
	for p, i in polys {
		c := Cut{p.verts[:], p.plane, p.material, first_src + i}
		pmn, pmx := bounds(c.verts)
		if len(others) == 0 || apart(pmn, pmx, mn, mx) {
			if rule.outside do append(out, c)
			continue
		}
		if nodes == nil do nodes = tree_build(as_cuts(others))
		from := len(out)
		sift(nodes, 0, c, rule, out)
		if len(out) - from < 2 do continue
		// cut, but nothing was taken away: the face as it was
		left := 0.0
		for piece in out[from:] do left += area(piece.verts)
		whole := area(c.verts)
		if left >= whole * (1 - 1e-9) {
			resize(out, from)
			append(out, c)
		}
	}
}

@(private)
as_cuts :: proc(polys: []Polygon) -> []Cut {
	out := make([]Cut, len(polys))
	for p, i in polys do out[i] = Cut{p.verts[:], p.plane, p.material, -1}
	return out
}

@(private)
to_polygons :: proc(cuts: []Cut, alloc: runtime.Allocator) -> [dynamic]Polygon {
	out := make([dynamic]Polygon, 0, len(cuts), alloc)
	for c in cuts {
		p := Polygon{
			verts    = make([dynamic]Vertex, len(c.verts), alloc),
			plane    = c.plane,
			material = strings.clone(c.material, alloc),
		}
		copy(p.verts[:], c.verts)
		append(&out, p)
	}
	return out
}

@(private)
bounds :: proc(verts: []Vertex) -> (mn, mx: Vec3) {
	mn, mx = verts[0].pos, verts[0].pos
	for v in verts[1:] do for k in 0 ..< 3 {
		mn[k] = min(mn[k], v.pos[k])
		mx[k] = max(mx[k], v.pos[k])
	}
	return
}

@(private)
apart :: proc(amn, amx, bmn, bmx: Vec3) -> bool {
	for k in 0 ..< 3 do if amx[k] < bmn[k] - CSG_EPS || bmx[k] < amn[k] - CSG_EPS do return true
	return false
}

@(private)
area :: proc(verts: []Vertex) -> f64 {
	sum: Vec3
	for k in 1 ..< len(verts) - 1 do sum += v3_cross(verts[k].pos - verts[0].pos, verts[k + 1].pos - verts[0].pos)
	return v3_len(sum) * 0.5
}

// --- Joining pieces -------------------------------------------------------------

// The same faces in fewer polygons.
@(private)
simplify :: proc(polys: []Polygon, out_alloc: runtime.Allocator) -> [dynamic]Polygon {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil do return make([dynamic]Polygon, 0, out_alloc)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	cuts := make([dynamic]Cut, 0, len(polys))
	for p, i in polys do append(&cuts, Cut{p.verts[:], p.plane, p.material, i})
	join(&cuts)
	return to_polygons(cuts[:], out_alloc)
}

@(private)
join :: proc(cuts: ^[dynamic]Cut) {
	// faces in one plane, by the direction and place of the plane
	order := make([]int, len(cuts))
	for &o, i in order do o = i
	context.user_ptr = cuts
	slice.sort_by(order, proc(i, j: int) -> bool {
		cs := (^[dynamic]Cut)(context.user_ptr)
		a, b := cs[i], cs[j]
		ka, kb := math.round(a.plane.w * 1e4), math.round(b.plane.w * 1e4)
		if ka != kb do return ka < kb
		return i < j
	})
	dead := make([]bool, len(cuts))
	for oi in 0 ..< len(order) {
		i := order[oi]
		if dead[i] do continue
		cuts[i].verts = without_straight(cuts[i].verts)
		for changed := true; changed; {
			changed = false
			for oj := oi + 1; oj < len(order); oj += 1 {
				j := order[oj]
				if cuts[j].plane.w - cuts[i].plane.w > 3e-4 do break
				if dead[j] || !same_plane(cuts[i].plane, cuts[j].plane) || cuts[i].material != cuts[j].material do continue
				if merged, ok := join_two(cuts[i], cuts[j]); ok {
					cuts[i].verts = merged
					if cuts[i].src != cuts[j].src do cuts[i].src = -1 - i       // of more than one face
					dead[j] = true
					changed = true
				}
			}
		}
	}
	n := 0
	for c, i in cuts {
		if dead[i] || len(c.verts) < 3 do continue
		cuts[n] = c
		n += 1
	}
	resize(cuts, n)
}

@(private)
same_plane :: proc(a, b: Plane) -> bool {
	return abs(a.w - b.w) < CSG_EPS * 2 && v3_dot(a.n, b.n) > 1 - 1e-10
}

@(private)
join_two :: proc(a, b: Cut) -> (merged: []Vertex, ok: bool) {
	na, nb := len(a.verts), len(b.verts)
	for i in 0 ..< na {
		p, q := a.verts[i], a.verts[(i + 1) % na]
		for k in 0 ..< nb {
			if !near(q.pos, b.verts[k].pos) do continue
			r, s := b.verts[k], b.verts[(k + 1) % nb]
			if !near(p.pos, s.pos) do continue
			if !alike(q, r) || !alike(p, s) do return nil, false
			if a.src != b.src && !(is_flat(a) && is_flat(b) && same_mapping(a.verts, b.verts)) do return nil, false
			ring := make([dynamic]Vertex, 0, na + nb - 2)
			for m in 0 ..< na do append(&ring, a.verts[(i + 1 + m) % na])
			for m in 2 ..< nb do append(&ring, b.verts[(k + m) % nb])
			if !convex(ring[:], a.plane.n) do return nil, false
			return without_straight(ring[:]), true
		}
	}
	return nil, false
}

@(private)
near :: #force_inline proc(a, b: Vec3) -> bool {
	d := a - b
	return v3_dot(d, d) < WELD * WELD
}

@(private)
alike :: proc(a, b: Vertex) -> bool {
	if abs(a.uv.x - b.uv.x) > 1e-4 || abs(a.uv.y - b.uv.y) > 1e-4 || v3_dot(a.normal, b.normal) < 0.999999 do return false
	for k in 0 ..< 4 do if abs(a.color[k] - b.color[k]) > 1e-3 do return false
	return true
}

// Lit as a flat face, and of one colour
@(private)
is_flat :: proc(c: Cut) -> bool {
	for v in c.verts {
		if v3_dot(v.normal, c.plane.n) < 0.999999 do return false
		for k in 0 ..< 4 do if abs(v.color[k] - c.verts[0].color[k]) > 1e-3 do return false
	}
	return true
}

// Would the texture of a, carried on, be the texture of b?
@(private)
same_mapping :: proc(a, b: []Vertex) -> bool {
	o := a[0]
	// the widest triangle at a[0]
	e1, e2: Vec3
	d1, d2: Vec2
	best := 0.0
	for k in 1 ..< len(a) - 1 {
		u, v := a[k].pos - o.pos, a[k + 1].pos - o.pos
		size := v3_len(v3_cross(u, v))
		if size > best {
			best = size
			e1, e2 = u, v
			d1, d2 = a[k].uv - o.uv, a[k + 1].uv - o.uv
		}
	}
	if best < 1e-12 do return false
	g11, g12, g22 := v3_dot(e1, e1), v3_dot(e1, e2), v3_dot(e2, e2)
	det := g11 * g22 - g12 * g12
	for v in b {
		d := v.pos - o.pos
		x, y := v3_dot(d, e1), v3_dot(d, e2)
		s, t := (x * g22 - y * g12) / det, (y * g11 - x * g12) / det
		uv := o.uv + d1 * s + d2 * t
		if abs(uv.x - v.uv.x) > 1e-3 || abs(uv.y - v.uv.y) > 1e-3 do return false
	}
	return true
}

@(private)
convex :: proc(verts: []Vertex, n: Vec3) -> bool {
	count := len(verts)
	for i in 0 ..< count {
		a, b, c := verts[i].pos, verts[(i + 1) % count].pos, verts[(i + 2) % count].pos
		if v3_dot(v3_cross(b - a, c - b), n) < -STRAIGHT * v3_len(c - a) do return false
	}
	return true
}

@(private)
without_straight :: proc(verts: []Vertex) -> []Vertex {
	straight := false
	for i in 0 ..< len(verts) do if on_line(verts, i) { straight = true; break }
	if !straight do return verts
	out := make([dynamic]Vertex, 0, len(verts))
	append(&out, ..verts)
	for i := 0; i < len(out) && len(out) > 3; {
		if on_line(out[:], i) do ordered_remove(&out, i)
		else do i += 1
	}
	return out[:]
}

@(private)
on_line :: proc(verts: []Vertex, i: int) -> bool {
	n := len(verts)
	a, p, b := verts[(i + n - 1) % n].pos, verts[i].pos, verts[(i + 1) % n].pos
	l := v3_len(b - a)
	if l < WELD do return true
	return v3_len(v3_cross(p - a, b - a)) / l < STRAIGHT
}

// --- Closing cracks ---------------------------------------------------------------

// The polygons for a mesh: corners that are nearly in one place are moved together, and an
// edge gets a corner wherever another polygon has one on it.
@(private)
seal :: proc(polys: []Polygon) -> []Polygon {
	context.allocator = context.temp_allocator
	Key :: [3]i64
	cell :: proc(p: Vec3) -> Key { return {i64(math.floor(p.x / 1e-3)), i64(math.floor(p.y / 1e-3)), i64(math.floor(p.z / 1e-3))} }
	corners := make([dynamic]Vec3, 0, len(polys) * 2)
	grid := make(map[Key][dynamic]int)

	out := make([]Polygon, len(polys))
	for p, pi in polys {
		out[pi] = p
		out[pi].verts = make([dynamic]Vertex, 0, len(p.verts) + 2)
		for v in p.verts {
			v := v
			found := -1
			lo, hi := cell(v.pos - WELD), cell(v.pos + WELD)
			search: for x in lo.x ..= hi.x do for y in lo.y ..= hi.y do for z in lo.z ..= hi.z {
				for c in grid[Key{x, y, z}] do if near(corners[c], v.pos) { found = c; break search }
			}
			if found < 0 {
				found = len(corners)
				append(&corners, v.pos)
				k := cell(v.pos)
				list := grid[k]
				append(&list, found)
				grid[k] = list
			}
			v.pos = corners[found]
			n := len(out[pi].verts)
			if n > 0 && out[pi].verts[n - 1].pos == v.pos do continue
			append(&out[pi].verts, v)
		}
		for len(out[pi].verts) > 1 && out[pi].verts[0].pos == out[pi].verts[len(out[pi].verts) - 1].pos do pop(&out[pi].verts)
	}

	// the corners by each axis: an edge looks along the one that it is shortest on
	sorted: [3][]Vec3
	for &list, axis in sorted {
		list = slice.clone(corners[:])
		context.user_index = axis
		slice.sort_by(list, proc(a, b: Vec3) -> bool { return a[context.user_index] < b[context.user_index] })
	}
	On :: struct { t: f64, pos: Vec3 }
	found := make([dynamic]On)
	for &p in out {
		verts := make([dynamic]Vertex, 0, len(p.verts) + 2)
		n := len(p.verts)
		for i in 0 ..< n {
			a, b := p.verts[i], p.verts[(i + 1) % n]
			append(&verts, a)
			d := b.pos - a.pos
			l2 := v3_dot(d, d)
			if l2 == 0 do continue
			axis := 0
			for k in 1 ..< 3 do if abs(d[k]) < abs(d[axis]) do axis = k
			lo := min(a.pos[axis], b.pos[axis]) - WELD
			hi := max(a.pos[axis], b.pos[axis]) + WELD
			clear(&found)
			first, last := 0, len(corners)
			for first < last {
				mid := (first + last) / 2
				if sorted[axis][mid][axis] < lo do first = mid + 1
				else do last = mid
			}
			for c in sorted[axis][first:] {
				if c[axis] > hi do break
				t := v3_dot(c - a.pos, d) / l2
				if t <= 0 || t >= 1 || c == a.pos || c == b.pos do continue
				off := c - (a.pos + d * t)
				if v3_dot(off, off) < WELD * WELD do append(&found, On{t, c})
			}
			slice.sort_by(found[:], proc(x, y: On) -> bool { return x.t < y.t })
			for o in found {
				v := vert_lerp(a, b, o.t)
				v.pos = o.pos
				append(&verts, v)
			}
		}
		p.verts = verts
	}
	return out
}

// Triangles of a convex polygon that may have corners in the middle of its edges. None of them is
// flat, unless the whole polygon is.
@(private)
triangulate :: proc(verts: []Vertex, out: ^[dynamic][3]int) {
	n := len(verts)
	if n < 3 do return
	double_area :: proc(verts: []Vertex, a, b, c: int) -> f64 {
		return v3_len(v3_cross(verts[b].pos - verts[a].pos, verts[c].pos - verts[a].pos))
	}
	straight := false
	if n > 3 do for i in 0 ..< n do if on_line(verts, i) { straight = true; break }
	if !straight {
		for k in 1 ..< n - 1 do append(out, [3]int{0, k, k + 1})
		return
	}
	left := make([dynamic]int, n, context.temp_allocator)
	for &l, i in left do l = i
	whole := 2 * area(verts)
	for len(left) > 3 {
		m := len(left)
		best, best_shape := -1, 0.0
		for i in 0 ..< m {
			a, b, c := left[(i + m - 1) % m], left[i], left[(i + 1) % m]
			size := double_area(verts, a, b, c)
			// what remains must not be a line
			if whole - size < 1e-9 * whole do continue
			e1, e2, e3 := verts[b].pos - verts[a].pos, verts[c].pos - verts[b].pos, verts[a].pos - verts[c].pos
			longest := max(v3_dot(e1, e1), v3_dot(e2, e2), v3_dot(e3, e3))
			if longest == 0 do continue
			shape := size / longest
			if shape > best_shape { best_shape = shape; best = i }
		}
		if best < 0 do break
		a, b, c := left[(best + m - 1) % m], left[best], left[(best + 1) % m]
		append(out, [3]int{a, b, c})
		whole -= double_area(verts, a, b, c)
		ordered_remove(&left, best)
	}
	for k in 1 ..< len(left) - 1 do append(out, [3]int{left[0], left[k], left[k + 1]})
}
