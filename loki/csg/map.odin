// loki/csg/map.odin:
// Quake / TrenchBroom .map loader (Valve 220 & Standard Quake formats),
// exact half-space brush reconstruction, raycasting (Map & Solid), exact
// convex-brush sphere collision, Quake-style capsule move_and_slide with
// stair step-up, and trigger volume queries.
package loki_csg

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import loki ".."

Tex_Role :: enum u8 {
	Normal,
	Skip,
	Clip,
	Trigger,
	Origin,
}

Map_Brush :: struct {
	entity_index: int,
	brush_index:  int,
	solid:        bool,
	is_trigger:   bool,
	aabb_min:     Vec3,
	aabb_max:     Vec3,
	planes:       [dynamic]Plane,      // outward planes in Loki Y-up world space
	plane_mats:   [dynamic]string,     // texture name per plane (owned)
	coll_polys:   [dynamic]Polygon,    // all convex faces for exact edge/corner sphere collision
	vis_polys:    [dynamic]Polygon,    // visible textured faces (excludes skip/clip/trigger/origin)
}

Map_Entity :: struct {
	index:      int,
	classname:  string,
	props:      map[string]string,
	origin:     Vec3,                  // converted to Loki Y-up space
	has_origin: bool,
	angle:      f64,                   // raw Quake angle (degrees)
	aabb_min:   Vec3,
	aabb_max:   Vec3,
	brushes:    [dynamic]int,          // indices into Map_Data.brushes
	vis_polys:  [dynamic]Polygon,      // combined (or CSG-merged) visible polygons for this entity
}

Map_Data :: struct {
	used:     bool,
	scale:    f64,
	tex_size: f64,
	entities: [dynamic]Map_Entity,
	brushes:  [dynamic]Map_Brush,
	aabb_min: Vec3,
	aabb_max: Vec3,
	owner:    loki.Owner,
	thread:   int, // that made it, the only one that may use it
}

Ray_Hit :: struct {
	hit:          bool,
	t:            f64,
	pos:          Vec3,
	normal:       Vec3,
	material:     string,
	entity_index: int,
	brush_index:  int,
}

Slide_Result :: struct {
	pos:          Vec3,
	vel:          Vec3,
	on_ground:    bool,
	on_wall:      bool,
	on_ceiling:   bool,
	hit_normal:   Vec3,
	hit_material: string,
}

@(private)
map_brush_destroy :: proc(b: ^Map_Brush, alloc: runtime.Allocator) {
	delete(b.planes)
	for m in b.plane_mats do delete(m, alloc)
	delete(b.plane_mats)
	polys_destroy(&b.coll_polys, alloc)
	polys_destroy(&b.vis_polys, alloc)
}

@(private)
map_data_destroy :: proc(m: ^Map_Data) {
	if !m.used do return
	alloc := runtime.heap_allocator()
	for &b in m.brushes do map_brush_destroy(&b, alloc)
	delete(m.brushes)
	for &e in m.entities {
		delete(e.classname, alloc)
		for k, v in e.props {
			delete(k, alloc)
			delete(v, alloc)
		}
		delete(e.props)
		delete(e.brushes)
		polys_destroy(&e.vis_polys, alloc)
	}
	delete(m.entities)
	loki.owner_free(m.owner)
	m^ = {}
}

// --- Coordinate Conversion & Texture Classification -------------------------

// Proper rigid rotation (+1 determinant): Quake (X right, Y forward, Z up) -> Loki (X right, Y up, -Z forward)
@(private)
quake_to_loki :: #force_inline proc(q: Vec3, scale: f64) -> Vec3 {
	return {q.x * scale, q.z * scale, -q.y * scale}
}

@(private)
quake_dir_to_loki :: #force_inline proc(q: Vec3) -> Vec3 {
	return {q.x, q.z, -q.y}
}

@(private)
classify_texture :: proc(tex: string) -> Tex_Role {
	base := tex
	if sl := strings.last_index_any(base, "/\\"); sl >= 0 {
		base = base[sl + 1:]
	}
	low := strings.to_lower(base, context.temp_allocator)
	switch low {
	case "skip", "nodraw", "toolsnodraw", "caulk", "hint", "toolshint", "toolsskip", "areaportal", "null":
		return .Skip
	case "clip", "playerclip", "monsterclip", "toolsclip", "toolsplayerclip", "npcclip":
		return .Clip
	case "trigger", "toolstrigger":
		return .Trigger
	case "origin", "toolsorigin":
		return .Origin
	}
	return .Normal
}

// --- .map Text Lexer & Parser (Valve 220 + Standard Quake) ------------------

@(private)
Map_Face_Raw :: struct {
	p0, p1, p2: Vec3,
	tex:        string,
	valve220:   bool,
	u_axis:     Vec3,
	u_off:      f64,
	v_axis:     Vec3,
	v_off:      f64,
	rot:        f64,
	sx, sy:     f64,
}

@(private)
Map_Lexer :: struct {
	src:  string,
	pos:  int,
	line: int,
}

@(private)
lex_skip_ws :: proc(l: ^Map_Lexer, stop_nl := false) {
	for l.pos < len(l.src) {
		c := l.src[l.pos]
		if c == '\n' {
			if stop_nl do return
			l.line += 1
			l.pos += 1
			continue
		}
		if c == ' ' || c == '\t' || c == '\r' {
			l.pos += 1
			continue
		}
		if c == '/' && l.pos + 1 < len(l.src) && l.src[l.pos + 1] == '/' {
			for l.pos < len(l.src) && l.src[l.pos] != '\n' do l.pos += 1
			continue
		}
		break
	}
}

@(private)
lex_skip_line :: proc(l: ^Map_Lexer) {
	for l.pos < len(l.src) && l.src[l.pos] != '\n' do l.pos += 1
	if l.pos < len(l.src) && l.src[l.pos] == '\n' {
		l.pos += 1
		l.line += 1
	}
}

@(private)
lex_peek :: proc(l: ^Map_Lexer, stop_nl := false) -> byte {
	lex_skip_ws(l, stop_nl)
	if l.pos >= len(l.src) do return 0
	return l.src[l.pos]
}

@(private)
lex_token :: proc(l: ^Map_Lexer, stop_nl := false) -> (tok: string, quoted: bool, ok: bool) {
	lex_skip_ws(l, stop_nl)
	if l.pos >= len(l.src) do return "", false, false
	c := l.src[l.pos]
	if stop_nl && c == '\n' do return "", false, false
	if c == '"' {
		l.pos += 1
		start := l.pos
		for l.pos < len(l.src) && l.src[l.pos] != '"' {
			if l.src[l.pos] == '\n' do l.line += 1
			l.pos += 1
		}
		tok = l.src[start:l.pos]
		if l.pos < len(l.src) && l.src[l.pos] == '"' do l.pos += 1
		return tok, true, true
	}
	if c == '{' || c == '}' || c == '(' || c == ')' || c == '[' || c == ']' {
		start := l.pos
		l.pos += 1
		return l.src[start:l.pos], false, true
	}
	start := l.pos
	for l.pos < len(l.src) {
		ch := l.src[l.pos]
		if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' ||
		   ch == '{' || ch == '}' || ch == '(' || ch == ')' || ch == '[' || ch == ']' || ch == '"' {
			break
		}
		l.pos += 1
	}
	return l.src[start:l.pos], false, true
}

@(private)
lex_f64 :: proc(l: ^Map_Lexer, stop_nl := false) -> (f64, bool) {
	t, _, ok := lex_token(l, stop_nl)
	if !ok do return 0, false
	return strconv.parse_f64(t)
}

@(private)
lex_vec3_parens :: proc(l: ^Map_Lexer) -> (Vec3, bool) {
	t, _, ok := lex_token(l)
	if !ok || t != "(" do return {}, false
	x, okx := lex_f64(l)
	y, oky := lex_f64(l)
	z, okz := lex_f64(l)
	t2, _, ok2 := lex_token(l)
	if !okx || !oky || !okz || !ok2 || t2 != ")" do return {}, false
	return {x, y, z}, true
}

@(private)
lex_axis_brackets :: proc(l: ^Map_Lexer) -> (axis: Vec3, off: f64, ok: bool) {
	t, _, ok1 := lex_token(l, true)
	if !ok1 || t != "[" do return {}, 0, false
	x, okx := lex_f64(l, true)
	y, oky := lex_f64(l, true)
	z, okz := lex_f64(l, true)
	o, oko := lex_f64(l, true)
	t2, _, ok2 := lex_token(l, true)
	if !okx || !oky || !okz || !oko || !ok2 || t2 != "]" do return {}, 0, false
	return {x, y, z}, o, true
}

@(private)
parse_vec3_str :: proc(s: string) -> (Vec3, bool) {
	fields := strings.fields(s, context.temp_allocator)
	if len(fields) < 3 do return {}, false
	x, okx := strconv.parse_f64(fields[0])
	y, oky := strconv.parse_f64(fields[1])
	z, okz := strconv.parse_f64(fields[2])
	if !okx || !oky || !okz do return {}, false
	return {x, y, z}, true
}

// Compute Standard Quake UV axes from face normal when file isn't Valve 220.
@(private)
standard_quake_uv_axes :: proc(n: Vec3, rot_deg: f64) -> (u, v: Vec3) {
	ax, ay, az := abs(n.x), abs(n.y), abs(n.z)
	// Standard Quake base axes
	if az >= ax && az >= ay {
		u = {1, 0, 0}
		v = {0, -1, 0}
	} else if ax >= ay {
		u = {0, 1, 0}
		v = {0, 0, -1}
	} else {
		u = {1, 0, 0}
		v = {0, 0, -1}
	}
	if abs(rot_deg) > 1e-6 {
		rad := rot_deg * math.PI / 180.0
		c, s := math.cos(rad), math.sin(rad)
		nu := u * c - v * s
		nv := u * s + v * c
		u, v = nu, nv
	}
	return u, v
}

// Builds a single convex Map_Brush from parsed Quake face planes.
@(private)
build_map_brush :: proc(
	faces: []Map_Face_Raw,
	scale, tex_size: f64,
	entity_index, brush_index: int,
	entity_is_trigger, entity_is_illusionary: bool,
	alloc: runtime.Allocator,
) -> (brush: Map_Brush, is_origin_brush: bool, origin_center: Vec3, ok: bool) {
	if len(faces) < 4 do return {}, false, {}, false

	// 1. Build Quake-space outward planes (Quake 3-point order is CW viewed from outside -> cross(p2-p0, p1-p0) is outward!)
	qplanes := make([]Plane, len(faces), context.temp_allocator)
	qok := make([]bool, len(faces), context.temp_allocator)
	all_trigger := entity_is_trigger
	all_origin := true
	any_trigger := false
	for f, i in faces {
		pl, pok := plane_from_points(f.p0, f.p2, f.p1)
		qplanes[i] = pl
		qok[i] = pok
		role := classify_texture(f.tex)
		if role != .Origin do all_origin = false
		if role == .Trigger do any_trigger = true
	}
	if any_trigger do all_trigger = true

	brush = Map_Brush{
		entity_index = entity_index,
		brush_index  = brush_index,
		solid        = !all_trigger && !all_origin && !entity_is_illusionary,
		is_trigger   = all_trigger,
		planes       = make([dynamic]Plane, 0, len(faces), alloc),
		plane_mats   = make([dynamic]string, 0, len(faces), alloc),
		coll_polys   = make([dynamic]Polygon, 0, len(faces), alloc),
		vis_polys    = make([dynamic]Polygon, 0, len(faces), alloc),
	}

	cur := make([dynamic]Vec3, 0, 16, context.temp_allocator)
	nxt := make([dynamic]Vec3, 0, 16, context.temp_allocator)
	ts := max(tex_size, 1.0)

	for fi, i in faces {
		if !qok[i] do continue
		pi := qplanes[i]
		quad := make_large_quad_on_plane(pi, 65536.0)
		clear(&cur)
		for q in quad do append(&cur, q)
		for j in 0 ..< len(faces) {
			if i == j || !qok[j] do continue
			clip_poly_points_by_plane(cur[:], qplanes[j], &nxt)
			clear(&cur)
			for p in nxt do append(&cur, p)
			if len(cur) < 3 do break
		}
		if len(cur) < 3 do continue

		// Compute UV axes in Quake space
		u_ax, v_ax: Vec3
		if fi.valve220 {
			u_ax = fi.u_axis
			v_ax = fi.v_axis
		} else {
			u_ax, v_ax = standard_quake_uv_axes(pi.n, fi.rot)
		}
		sx := fi.sx if abs(fi.sx) > 1e-6 else 1.0
		sy := fi.sy if abs(fi.sy) > 1e-6 else 1.0

		// Convert polygon vertices to Loki Y-up space, deduplicating near-identical corners
		loki_n := v3_norm(quake_dir_to_loki(pi.n))
		verts := make([dynamic]Vertex, 0, len(cur), context.temp_allocator)
		for k in 0 ..< len(cur) {
			prev := cur[(k + len(cur) - 1) % len(cur)]
			if v3_len(cur[k] - prev) < 1e-4 do continue
			qp := cur[k]
			lp := quake_to_loki(qp, scale)
			u := (v3_dot(qp, u_ax) / sx + fi.u_off) / ts
			v := (v3_dot(qp, v_ax) / sy + fi.v_off) / ts
			append(&verts, Vertex{
				pos    = lp,
				normal = loki_n,
				uv     = {u, v},
				color  = {1, 1, 1, 1},
			})
		}
		if len(verts) < 3 do continue

		loki_pl := Plane{n = loki_n, w = v3_dot(loki_n, verts[0].pos)}
		append(&brush.planes, loki_pl)
		append(&brush.plane_mats, strings.clone(fi.tex, alloc))

		if cp, cpok := poly_make(verts[:], fi.tex, alloc); cpok {
			cp.plane = loki_pl
			append(&brush.coll_polys, cp)
		}

		role := classify_texture(fi.tex)
		if !all_trigger && !all_origin && role == .Normal {
			if vp, vpok := poly_make(verts[:], fi.tex, alloc); vpok {
				vp.plane = loki_pl
				append(&brush.vis_polys, vp)
			}
		}
	}

	if len(brush.coll_polys) < 4 {
		map_brush_destroy(&brush, alloc)
		return {}, false, {}, false
	}

	brush.aabb_min, brush.aabb_max = compute_aabb(brush.coll_polys[:])
	if all_origin {
		center := (brush.aabb_min + brush.aabb_max) * 0.5
		map_brush_destroy(&brush, alloc)
		return {}, true, center, true
	}
	return brush, false, {}, true
}

// Parses a full TrenchBroom / Quake .map string into a Map_Data ready for rendering & physics.
@(private)
parse_map_text :: proc(text: string, scale: f64, tex_size: f64, csg_merge: bool, owner: loki.Owner) -> (m: Map_Data, err: string) {
	alloc := runtime.heap_allocator()
	sc := scale if scale > 0 else (1.0 / 32.0)
	ts := tex_size if tex_size > 0 else 64.0
	m = Map_Data{
		used     = true,
		scale    = sc,
		tex_size = ts,
		entities = make([dynamic]Map_Entity, 0, 16, alloc),
		brushes  = make([dynamic]Map_Brush, 0, 64, alloc),
		owner    = owner,
	}

	lex := Map_Lexer{src = text, pos = 0, line = 1}
	faces := make([dynamic]Map_Face_Raw, 0, 16, context.temp_allocator)

	for {
		tok, _, ok := lex_token(&lex)
		if !ok do break
		if tok != "{" {
			map_data_destroy(&m)
			return {}, fmt.tprintf("map parse error at line %d: expected '{', got '%s'", lex.line, tok)
		}

		ent_idx := len(m.entities)
		ent := Map_Entity{
			index     = ent_idx,
			props     = make(map[string]string, 8, alloc),
			brushes   = make([dynamic]int, 0, 8, alloc),
			vis_polys = make([dynamic]Polygon, 0, 16, alloc),
		}
		raw_brushes := make([dynamic][]Map_Face_Raw, 0, 8, context.temp_allocator)

		for {
			pk := lex_peek(&lex)
			if pk == 0 {
				map_data_destroy(&m)
				return {}, fmt.tprintf("map parse error at line %d: unexpected EOF inside entity", lex.line)
			}
			if pk == '}' {
				_, _, _ = lex_token(&lex)
				break
			}
			if pk == '{' {
				_, _, _ = lex_token(&lex)
				// Check for Quake 3 brushDef / patchDef2 skip
				next_pk := lex_peek(&lex)
				if next_pk != '(' && next_pk != '}' {
					// Skip unsupported patchDef/brushDef block cleanly
					depth := 1
					for depth > 0 {
						tk, _, tok_ok := lex_token(&lex)
						if !tok_ok do break
						if tk == "{" do depth += 1
						else if tk == "}" do depth -= 1
					}
					continue
				}
				clear(&faces)
				for {
					fpk := lex_peek(&lex)
					if fpk == 0 || fpk == '}' {
						if fpk == '}' do _, _, _ = lex_token(&lex)
						break
					}
					p0, ok0 := lex_vec3_parens(&lex)
					p1, ok1 := lex_vec3_parens(&lex)
					p2, ok2 := lex_vec3_parens(&lex)
					tex, _, okt := lex_token(&lex, true)
					if !ok0 || !ok1 || !ok2 || !okt {
						map_data_destroy(&m)
						return {}, fmt.tprintf("map parse error at line %d: malformed brush face", lex.line)
					}
					rf := Map_Face_Raw{p0 = p0, p1 = p1, p2 = p2, tex = tex, sx = 1, sy = 1}
					if lex_peek(&lex, true) == '[' {
						rf.valve220 = true
						uax, uo, oku := lex_axis_brackets(&lex)
						vax, vo, okv := lex_axis_brackets(&lex)
						rot, _ := lex_f64(&lex, true)
						sx, _ := lex_f64(&lex, true)
						sy, _ := lex_f64(&lex, true)
						if !oku || !okv {
							map_data_destroy(&m)
							return {}, fmt.tprintf("map parse error at line %d: malformed Valve 220 UV axis", lex.line)
						}
						rf.u_axis, rf.u_off = uax, uo
						rf.v_axis, rf.v_off = vax, vo
						rf.rot, rf.sx, rf.sy = rot, sx, sy
					} else {
						uo, _ := lex_f64(&lex, true)
						vo, _ := lex_f64(&lex, true)
						rot, _ := lex_f64(&lex, true)
						sx, _ := lex_f64(&lex, true)
						sy, _ := lex_f64(&lex, true)
						rf.u_off, rf.v_off, rf.rot, rf.sx, rf.sy = uo, vo, rot, sx, sy
					}
					lex_skip_line(&lex)
					append(&faces, rf)
				}
				if len(faces) >= 4 {
					copied := make([]Map_Face_Raw, len(faces), context.temp_allocator)
					copy(copied, faces[:])
					append(&raw_brushes, copied)
				}
			} else {
				// Key-value property
				k, _, okk := lex_token(&lex)
				v, _, okv := lex_token(&lex)
				if !okk || !okv {
					map_data_destroy(&m)
					return {}, fmt.tprintf("map parse error at line %d: expected key/value pair", lex.line)
				}
				// Replace existing key if duplicate
				if old_v, exists := ent.props[k]; exists {
					delete(old_v, alloc)
					ent.props[k] = strings.clone(v, alloc)
				} else {
					ent.props[strings.clone(k, alloc)] = strings.clone(v, alloc)
				}
			}
		}

		cn := ent.props["classname"] if "classname" in ent.props else ""
		ent.classname = strings.clone(cn, alloc)
		if orig_s, has_o := ent.props["origin"]; has_o {
			if qo, ook := parse_vec3_str(orig_s); ook {
				ent.origin = quake_to_loki(qo, sc)
				ent.has_origin = true
			}
		}
		if ang_s, has_a := ent.props["angle"]; has_a {
			if ang, aok := strconv.parse_f64(ang_s); aok {
				ent.angle = ang
			}
		}

		ent_is_trigger := strings.has_prefix(strings.to_lower(cn, context.temp_allocator), "trigger_")
		ent_is_illusionary := strings.to_lower(cn, context.temp_allocator) == "func_illusionary"

		// Reconstruct all brushes belonging to this entity
		for rb in raw_brushes {
			bidx := len(m.brushes)
			brush, is_orig, orig_c, bok := build_map_brush(rb, sc, ts, ent_idx, bidx, ent_is_trigger, ent_is_illusionary, alloc)
			if !bok do continue
			if is_orig {
				ent.origin = orig_c
				ent.has_origin = true
				continue
			}
			append(&m.brushes, brush)
			append(&ent.brushes, bidx)
		}

		// Combine entity visual polygons (with optional CSG union cleanup!)
		if len(ent.brushes) > 0 {
			if csg_merge && len(ent.brushes) > 1 {
				acc := make([dynamic]Polygon, 0, 64, alloc)
				for bi in ent.brushes {
					vp := m.brushes[bi].vis_polys[:]
					if len(vp) == 0 do continue
					if len(acc) == 0 {
						for p in vp do append(&acc, poly_clone(p, alloc))
					} else {
						merged := csg_boolean(acc[:], vp, .Union, alloc)
						polys_destroy(&acc, alloc)
						acc = merged
					}
				}
				ent.vis_polys = acc
			} else {
				for bi in ent.brushes {
					for p in m.brushes[bi].vis_polys {
						append(&ent.vis_polys, poly_clone(p, alloc))
					}
				}
			}
			// Compute entity AABB from all its brushes (including clip/trigger brushes)
			emn := Vec3{1e30, 1e30, 1e30}
			emx := Vec3{-1e30, -1e30, -1e30}
			for bi in ent.brushes {
				b := &m.brushes[bi]
				emn.x = min(emn.x, b.aabb_min.x); emn.y = min(emn.y, b.aabb_min.y); emn.z = min(emn.z, b.aabb_min.z)
				emx.x = max(emx.x, b.aabb_max.x); emx.y = max(emx.y, b.aabb_max.y); emx.z = max(emx.z, b.aabb_max.z)
			}
			ent.aabb_min, ent.aabb_max = emn, emx
			if !ent.has_origin {
				ent.origin = (emn + emx) * 0.5
			}
		}

		append(&m.entities, ent)
	}

	// Global map AABB
	if len(m.brushes) > 0 {
		mn := Vec3{1e30, 1e30, 1e30}
		mx := Vec3{-1e30, -1e30, -1e30}
		for &b in m.brushes {
			mn.x = min(mn.x, b.aabb_min.x); mn.y = min(mn.y, b.aabb_min.y); mn.z = min(mn.z, b.aabb_min.z)
			mx.x = max(mx.x, b.aabb_max.x); mx.y = max(mx.y, b.aabb_max.y); mx.z = max(mx.z, b.aabb_max.z)
		}
		m.aabb_min, m.aabb_max = mn, mx
	}
	return m, ""
}

// --- Raycasting (Exact Brush Slab Clipping & Triangle Möller-Trumbore) ------

@(private)
ray_aabb_test :: #force_inline proc(o, d, mn, mx: Vec3, max_t: f64) -> bool {
	tmin: f64 = 0.0
	tmax: f64 = max_t
	for ax in 0 ..< 3 {
		if abs(d[ax]) < 1e-12 {
			if o[ax] < mn[ax] || o[ax] > mx[ax] do return false
		} else {
			inv := 1.0 / d[ax]
			t1 := (mn[ax] - o[ax]) * inv
			t2 := (mx[ax] - o[ax]) * inv
			if t1 > t2 do t1, t2 = t2, t1
			tmin = max(tmin, t1)
			tmax = min(tmax, t2)
			if tmin > tmax do return false
		}
	}
	return true
}

@(private)
ray_vs_brush :: proc(o, d: Vec3, max_t: f64, b: ^Map_Brush) -> (hit: bool, t: f64, n: Vec3, mat: string) {
	if !ray_aabb_test(o, d, b.aabb_min, b.aabb_max, max_t) do return false, 0, {}, ""
	t_enter: f64 = 0.0
	t_exit: f64 = max_t
	hit_n := Vec3{0, 1, 0}
	hit_mat := ""
	started_inside := true

	for pl, i in b.planes {
		num := pl.w - v3_dot(pl.n, o)
		denom := v3_dot(pl.n, d)
		if num < 0 do started_inside = false
		if abs(denom) < 1e-12 {
			if num < 0 do return false, 0, {}, ""
			continue
		}
		ti := num / denom
		if denom < 0 {
			// Entering half-space (moving against outward normal)
			if ti > t_enter {
				t_enter = ti
				hit_n = pl.n
				hit_mat = b.plane_mats[i]
			}
		} else {
			// Exiting half-space
			if ti < t_exit do t_exit = ti
		}
		if t_enter > t_exit do return false, 0, {}, ""
	}
	if started_inside {
		return true, 0.0, hit_n, hit_mat
	}
	if t_enter >= 0 && t_enter <= max_t {
		return true, t_enter, hit_n, hit_mat
	}
	return false, 0, {}, ""
}

@(private)
raycast_map :: proc(m: ^Map_Data, origin, dir: Vec3, max_dist: f64, include_triggers := false) -> Ray_Hit {
	d := v3_norm(dir)
	best := Ray_Hit{t = max_dist, entity_index = -1, brush_index = -1}
	for &b in m.brushes {
		if !b.solid && !(include_triggers && b.is_trigger) do continue
		ok, t, n, mat := ray_vs_brush(origin, d, best.t, &b)
		if ok && (!best.hit || t < best.t) {
			best = Ray_Hit{
				hit          = true,
				t            = t,
				pos          = origin + d * t,
				normal       = n,
				material     = mat,
				entity_index = b.entity_index,
				brush_index  = b.brush_index,
			}
		}
	}
	return best
}

// Möller-Trumbore ray-triangle intersection for arbitrary CSG Solids.
@(private)
raycast_solid :: proc(s: ^Solid_Data, origin, dir: Vec3, max_dist: f64) -> Ray_Hit {
	d := v3_norm(dir)
	best := Ray_Hit{t = max_dist, entity_index = -1, brush_index = -1}
	if len(s.polys) == 0 || !ray_aabb_test(origin, d, s.aabb_min, s.aabb_max, max_dist) {
		return best
	}
	for p in s.polys {
		n := len(p.verts)
		if n < 3 do continue
		v0 := p.verts[0].pos
		for k in 1 ..< n - 1 {
			v1 := p.verts[k].pos
			v2 := p.verts[k + 1].pos
			e1 := v1 - v0
			e2 := v2 - v0
			h := v3_cross(d, e2)
			a := v3_dot(e1, h)
			if abs(a) < 1e-10 do continue
			f := 1.0 / a
			sv := origin - v0
			u := f * v3_dot(sv, h)
			if u < -1e-6 || u > 1.0 + 1e-6 do continue
			q := v3_cross(sv, e1)
			v := f * v3_dot(d, q)
			if v < -1e-6 || u + v > 1.0 + 1e-6 do continue
			t := f * v3_dot(e2, q)
			if t >= 0.0 && t < best.t {
				fn := v3_norm(v3_cross(e1, e2))
				best = Ray_Hit{
					hit          = true,
					t            = t,
					pos          = origin + d * t,
					normal       = fn,
					material     = p.material,
					entity_index = -1,
					brush_index  = -1,
				}
			}
		}
	}
	return best
}

// --- Exact Convex-Brush Sphere Collision & Quake Move-and-Slide -------------

// Closest point on a 3D convex polygon to point p.
@(private)
closest_point_on_polygon :: proc(p: Vec3, poly: Polygon) -> Vec3 {
	// 1. Project p onto polygon plane
	dist := v3_dot(poly.plane.n, p) - poly.plane.w
	proj := p - poly.plane.n * dist

	// 2. Check if proj is inside every edge of the CCW polygon
	n := len(poly.verts)
	inside := true
	for i in 0 ..< n {
		j := (i + 1) % n
		a := poly.verts[i].pos
		b := poly.verts[j].pos
		edge := b - a
		inward := v3_cross(poly.plane.n, edge)
		if v3_dot(proj - a, inward) < -1e-8 {
			inside = false
			break
		}
	}
	if inside do return proj

	// 3. Outside polygon: find closest point on its perimeter edges
	best_pt := poly.verts[0].pos
	best_d2: f64 = 1e30
	for i in 0 ..< n {
		j := (i + 1) % n
		a := poly.verts[i].pos
		b := poly.verts[j].pos
		ab := b - a
		ab2 := v3_dot(ab, ab)
		t: f64 = 0
		if ab2 > 1e-12 {
			t = clamp(v3_dot(p - a, ab) / ab2, 0.0, 1.0)
		}
		q := a + ab * t
		d2 := v3_dot(p - q, p - q)
		if d2 < best_d2 {
			best_d2 = d2
			best_pt = q
		}
	}
	return best_pt
}

// Exact sphere vs convex brush collision (handles faces, edges, and corners with zero snagging).
@(private)
sphere_vs_brush :: proc(c: Vec3, r: f64, b: ^Map_Brush) -> (hit: bool, push: Vec3, normal: Vec3, mat: string) {
	if c.x + r < b.aabb_min.x || c.x - r > b.aabb_max.x ||
	   c.y + r < b.aabb_min.y || c.y - r > b.aabb_max.y ||
	   c.z + r < b.aabb_min.z || c.z - r > b.aabb_max.z {
		return false, {}, {}, ""
	}

	// Quick separating-plane check + track shallowest plane if center is strictly inside
	max_sd: f64 = -1e30
	best_plane := 0
	for pl, i in b.planes {
		sd := v3_dot(pl.n, c) - pl.w
		if sd > r do return false, {}, {}, ""
		if sd > max_sd {
			max_sd = sd
			best_plane = i
		}
	}

	if max_sd <= 0.0 {
		// Sphere center is strictly inside the brush: push out along shallowest face
		n := b.planes[best_plane].n
		depth := r - max_sd
		return true, n * depth, n, b.plane_mats[best_plane]
	}

	// Sphere center is outside: compute exact closest point across all convex faces
	best_d2 := r * r
	best_q: Vec3
	best_mat := ""
	found := false
	for poly in b.coll_polys {
		q := closest_point_on_polygon(c, poly)
		diff := c - q
		d2 := v3_dot(diff, diff)
		if d2 < best_d2 {
			best_d2 = d2
			best_q = q
			best_mat = poly.material
			found = true
		}
	}
	if !found do return false, {}, {}, ""

	dist := math.sqrt(best_d2)
	n := v3_norm(c - best_q) if dist > 1e-8 else b.planes[best_plane].n
	depth := r - dist
	return true, n * depth, n, best_mat
}

@(private)
resolve_sphere_map :: proc(m: ^Map_Data, center: Vec3, radius: f64) -> (new_pos: Vec3, hit: bool, normal: Vec3, mat: string) {
	pos := center
	for _ in 0 ..< 4 {
		moved := false
		for &b in m.brushes {
			if !b.solid do continue
			h, push, n, bmat := sphere_vs_brush(pos, radius, &b)
			if h {
				pos += push
				hit = true
				normal = n
				mat = bmat
				moved = true
			}
		}
		if !moved do break
	}
	return pos, hit, normal, mat
}

// Capsule (vertical, feet at pos.y, total height `height`, radius `radius`) depenetration against Map.
@(private)
resolve_capsule_map :: proc(m: ^Map_Data, feet: Vec3, radius, height: f64) -> (
	new_feet: Vec3,
	on_ground: bool,
	on_wall: bool,
	on_ceiling: bool,
	hit_normal: Vec3,
	hit_mat: string,
	any_hit: bool,
) {
	pos := feet
	r := max(radius, 0.05)
	h := max(height, r * 2.0)
	// Sample 2..3 spheres along the capsule axis (bottom, middle if tall, top)
	n_spheres := 3 if h > r * 3.2 else 2
	offsets := [3]f64{r, h * 0.5, h - r}
	if n_spheres == 2 {
		offsets[1] = h - r
	}

	for _ in 0 ..< 4 {
		moved := false
		for si in 0 ..< n_spheres {
			sc := Vec3{pos.x, pos.y + offsets[si], pos.z}
			for &b in m.brushes {
				if !b.solid do continue
				ok, push, n, mat := sphere_vs_brush(sc, r, &b)
				if ok {
					pos += push
					sc += push
					any_hit = true
					hit_normal = n
					hit_mat = mat
					if n.y > 0.65 {
						on_ground = true
					} else if n.y < -0.65 {
						on_ceiling = true
					} else {
						on_wall = true
					}
					moved = true
				}
			}
		}
		if !moved do break
	}
	return pos, on_ground, on_wall, on_ceiling, hit_normal, hit_mat, any_hit
}

// Quake-style player capsule move-and-slide with sub-stepping & automatic stair step-up!
@(private)
move_and_slide_map :: proc(m: ^Map_Data, feet, vel: Vec3, radius, height, dt, step_height: f64) -> Slide_Result {
	res := Slide_Result{pos = feet, vel = vel}
	if dt <= 0 do return res

	r := max(radius, 0.05)
	h := max(height, r * 2.0)
	disp := vel * dt
	total_dist := v3_len(disp)
	// Sub-step so fast movement never tunnels through thin walls
	steps := clamp(int(math.ceil(total_dist / max(r * 0.45, 0.05))), 1, 16)
	sub_dt := dt / f64(steps)

	for _ in 0 ..< steps {
		cur_pos := res.pos
		cand := cur_pos + res.vel * sub_dt
		np, og, ow, oc, hn, hm, ah := resolve_capsule_map(m, cand, r, h)

		// Automatic stair step-up when hitting a wall with horizontal speed
		horiz_speed := math.sqrt(res.vel.x * res.vel.x + res.vel.z * res.vel.z)
		if ow && step_height > 0.01 && horiz_speed > 0.05 {
			up_start := Vec3{cur_pos.x, cur_pos.y + step_height, cur_pos.z}
			up_cand := up_start + Vec3{res.vel.x * sub_dt, 0, res.vel.z * sub_dt}
			up_pos, _, _, up_ceil, _, _, _ := resolve_capsule_map(m, up_cand, r, h)
			// Only accept step if we actually made more horizontal progress and didn't bonk ceiling
			orig_prog := v3_len({np.x - cur_pos.x, 0, np.z - cur_pos.z})
			step_prog := v3_len({up_pos.x - cur_pos.x, 0, up_pos.z - cur_pos.z})
			if !up_ceil && step_prog > orig_prog + 1e-4 {
				// Sweep downward smoothly from up_pos.y toward cur_pos.y so the
				// capsule lands cleanly on top of the step instead of hitting its riser.
				best_p := up_pos
				landed := false
				land_n := Vec3{0, 1, 0}
				land_m := ""
				DOWN_STEPS :: 6
				for ds in 1 ..= DOWN_STEPS {
					ty := up_pos.y - step_height * (f64(ds) / f64(DOWN_STEPS))
					dp, dog, _, _, dhn, dhm, dah := resolve_capsule_map(m, {up_pos.x, ty, up_pos.z}, r, h)
					if dog || (dah && dhn.y > 0.25) {
						best_p = dp
						landed = true
						land_n = dhn
						land_m = dhm
						break
					}
					best_p = dp
				}
				if landed {
					np, og, ow, oc, hn, hm, ah = best_p, true, false, false, land_n, land_m, true
				}
			}
		}

		res.pos = np
		if ah {
			res.hit_normal = hn
			res.hit_material = hm
			if og do res.on_ground = true
			if ow do res.on_wall = true
			if oc do res.on_ceiling = true
			// Clip velocity against the collision normal (classic Quake PM_ClipVelocity)
			into := v3_dot(res.vel, hn)
			if into < 0 {
				res.vel -= hn * into
			}
		}
	}
	return res
}

// Returns all unique entity indices whose trigger brushes overlap the sphere (x, y, z, radius).
@(private)
triggers_at_map :: proc(m: ^Map_Data, center: Vec3, radius: f64, alloc := context.temp_allocator) -> [dynamic]int {
	hits := make([dynamic]int, 0, 4, alloc)
	for &b in m.brushes {
		if !b.is_trigger do continue
		ok, _, _, _ := sphere_vs_brush(center, radius, &b)
		if ok {
			dup := false
			for existing in hits {
				if existing == b.entity_index { dup = true; break }
			}
			if !dup do append(&hits, b.entity_index)
		}
	}
	return hits
}
